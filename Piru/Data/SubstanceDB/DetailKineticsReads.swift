import Foundation
import GRDB

/// The kinetics half of a substance detail page: whether clearance saturates, the formulation
/// timelines, food shifts, the per-route PK rows and the half-life the page leads with. Every read
/// runs inside the caller's GRDB transaction.
enum DetailKineticsReads {
    static func isNonlinearKinetics(db: Database, substanceID: Int, substanceName: String) -> Bool {
        if substanceName.caseInsensitiveCompare("MDMA") == .orderedSame { return true }
        let satCount = (try? Int.fetchOne(
            db,
            sql: "SELECT count(*) FROM saturable_kinetics WHERE substance_id = ?",
            arguments: [substanceID],
        )) ?? 0
        let zeroCount = (try? Int.fetchOne(
            db,
            sql: "SELECT count(*) FROM zero_order_kinetics WHERE substance_id = ?",
            arguments: [substanceID],
        )) ?? 0
        return satCount > 0 || zeroCount > 0
    }

    static func loadFormulations(db: Database, substanceID: Int) -> [FormulationTimelineProfile] {
        let durRows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT product, product_normalized, onset_min, onset_max, total_min, total_max
            FROM product_durations
            WHERE substance_id = ?
            ORDER BY COALESCE(total_max, total_min, 0) ASC, product ASC
            """,
            arguments: [substanceID],
        )) ?? []
        guard !durRows.isEmpty else { return [] }

        let relRows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT product_normalized, input_index, fraction
            FROM product_release
            WHERE substance_id = ?
            ORDER BY product_normalized, input_index
            """,
            arguments: [substanceID],
        )) ?? []
        var groupedRel: [String: [Row]] = [:]
        for row in relRows { groupedRel[row["product_normalized"], default: []].append(row) }

        let strRows = (try? Row.fetchAll(
            db,
            sql: "SELECT product_normalized, strengths_mg FROM product_strengths WHERE substance_id = ?",
            arguments: [substanceID],
        )) ?? []
        var strengthByProduct: [String: String] = [:]
        for row in strRows {
            if let s: String = row["strengths_mg"], !s.isEmpty {
                strengthByProduct[row["product_normalized"]] = s
            }
        }

        let curveRows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT product_normalized, minutes, effect
            FROM product_effect_course
            WHERE substance_id = ?
            ORDER BY product_normalized, point_index
            """,
            arguments: [substanceID],
        )) ?? []
        var curvesByProduct: [String: [EffectCourseSample]] = [:]
        for row in curveRows {
            curvesByProduct[row["product_normalized"], default: []].append(
                EffectCourseSample(minutes: row["minutes"], effect: row["effect"]),
            )
        }

        let flagshipOrder = [
            "concerta", "ritalin la", "medikinet xl", "focalin xr", "azstarys",
            "foquest", "adderall xr", "mydayis", "daytrana", "metadate cd",
        ]

        let profiles = durRows.map { row -> FormulationTimelineProfile in
            let name: String = row["product"]
            let norm: String = row["product_normalized"]
            let onsetMin: Double = row["onset_min"] ?? 30
            let onsetMax: Double = row["onset_max"] ?? onsetMin
            let totalMin: Double = row["total_min"] ?? 240
            let totalMax: Double = row["total_max"] ?? totalMin
            let rels = groupedRel[norm] ?? []
            let firstFrac: Double? = rels.first?["fraction"]
            let isER = (totalMax >= 420) || (rels.count > 1)
            return FormulationTimelineProfile(
                name: name,
                normalizedName: norm,
                isExtendedRelease: isER,
                onsetMin: onsetMin,
                onsetMax: onsetMax,
                totalMin: totalMin,
                totalMax: totalMax,
                irFraction: firstFrac,
                strengthsMg: strengthByProduct[norm],
                measuredCourse: curvesByProduct[norm] ?? [],
            )
        }

        return profiles.sorted { lhs, rhs in
            let lIdx = flagshipOrder.firstIndex(of: lhs.normalizedName.lowercased()) ?? 99
            let rIdx = flagshipOrder.firstIndex(of: rhs.normalizedName.lowercased()) ?? 99
            if lIdx != rIdx { return lIdx < rIdx }
            return lhs.totalMax < rhs.totalMax
        }
    }

    static func loadFoodEffects(db: Database, substanceID: Int) -> [FoodShiftInsight] {
        let rows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT product, tmax_delay_min, tmax_fasted_min, tmax_fed_min, cmax_ratio, auc_ratio, meal
            FROM food_effects
            WHERE substance_id = ?
            ORDER BY CASE WHEN product IS NULL THEN 0 ELSE 1 END, product ASC
            """,
            arguments: [substanceID],
        )) ?? []

        return rows.compactMap { row in
            let delay: Double? = row["tmax_delay_min"]
            let cmax: Double? = row["cmax_ratio"]
            let auc: Double? = row["auc_ratio"]
            let hasShift = (delay ?? 0) >= 15 || abs((auc ?? 1.0) - 1.0) >= 0.12 || abs((cmax ?? 1.0) - 1.0) >= 0.12
            guard hasShift else { return nil }
            return FoodShiftInsight(
                product: row["product"],
                delayMinutes: delay,
                fastedTmaxMin: row["tmax_fasted_min"],
                fedTmaxMin: row["tmax_fed_min"],
                cmaxRatio: cmax,
                aucRatio: auc,
                meal: row["meal"],
            )
        }
    }

    // MARK: - Cross-Route PK & Metabolites

    static func loadPKRoutes(db: Database, substanceID: Int) -> [DetailPKRouteInsight] {
        let rows = (try? Row.fetchAll(
            db,
            sql: """
            SELECT route, bioavailability_pct, tmax_min, half_life_min, protein_binding_pct, demographics, notes
            FROM pk_routes
            WHERE substance_id = ?
              AND (bioavailability_pct IS NOT NULL OR tmax_min IS NOT NULL OR half_life_min IS NOT NULL)
            ORDER BY COALESCE(bioavailability_pct, -1) DESC, route ASC
            """,
            arguments: [substanceID],
        )) ?? []

        var out: [DetailPKRouteInsight] = []
        var seenKey: Set<String> = []
        for row in rows {
            let route: String = row["route"]
            let contextTag = extractPhenotypeTag(demographics: row["demographics"], notes: row["notes"])
            let dedupKey = "\(route.lowercased())|\(contextTag ?? "")"
            guard seenKey.insert(dedupKey).inserted else { continue }
            out.append(
                DetailPKRouteInsight(
                    route: route,
                    phenotypeTag: contextTag,
                    bioavailabilityPct: row["bioavailability_pct"],
                    tmaxMinutes: row["tmax_min"],
                    halfLifeMinutes: row["half_life_min"],
                    proteinBindingPct: row["protein_binding_pct"],
                ),
            )
        }
        return out
    }

    private static func extractPhenotypeTag(demographics: String?, notes: String?) -> String? {
        let text = ((demographics ?? "") + " " + (notes ?? "")).lowercased()
        if text.contains("poor metabol") || text.contains("cyp2d6 pm") || text.contains(" pm ") || text.hasSuffix(" pm") {
            return "Slow CYP2D6"
        }
        if text.contains("extensive metabol") || text.contains("cyp2d6 em") || text.contains(" em ") || text.hasSuffix(" em") {
            return "Typical CYP2D6"
        }
        return nil
    }

    static func loadPrimaryHalfLifeMinutes(
        db: Database,
        substanceID: Int,
        pkRoutes: [DetailPKRouteInsight],
    ) -> Double? {
        if let hl = try? Double.fetchOne(
            db,
            sql: """
            SELECT h.half_life_minutes
            FROM half_lives h
            JOIN sources s ON s.id = h.source_id
            WHERE h.substance_id = ? AND h.half_life_minutes IS NOT NULL
            ORDER BY s.default_priority ASC
            LIMIT 1
            """,
            arguments: [substanceID],
        ) {
            return hl
        }
        return pkRoutes.compactMap(\.halfLifeMinutes).first
    }
}
