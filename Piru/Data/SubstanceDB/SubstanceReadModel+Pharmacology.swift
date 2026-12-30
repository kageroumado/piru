import Foundation
import GRDB
import os

extension SubstanceReadModel {
    /// The raw `bindings` read for one substance id. `nonisolated static` so the off-main tolerance
    /// resolve can run it on the dedicated batch connection without hopping to the main actor.
    nonisolated static func bindingRows(substanceID: Int64, db queue: DatabaseQueue) -> [BindingHit] {
        do {
            return try queue.read { db in
                let rows = try Row.fetchAll(db, sql: """
                    SELECT b.id, b.target, b.target_base, b.action, b.ki_nm, b.ec50_nm, b.ic50_nm, b.species, b.confidence,
                           b.affinity_tier,
                           s.canonical_name AS substance_name,
                           src.slug AS source_slug,
                           c.doi, c.pmid, c.url, c.title AS citation_title
                      FROM bindings b
                      JOIN substances s ON s.id = b.substance_id
                      JOIN sources    src ON src.id = b.source_id
                      LEFT JOIN citations c ON c.id = b.citation_id
                     WHERE b.substance_id = ?
                     ORDER BY b.ki_nm ASC NULLS LAST, b.ec50_nm ASC NULLS LAST
                """, arguments: [substanceID])
                return rows.map { row in
                    BindingHit(
                        id: row["id"],
                        substanceName: row["substance_name"],
                        target: row["target"],
                        targetBase: row["target_base"],
                        action: row["action"],
                        kiNm: row["ki_nm"],
                        ec50Nm: row["ec50_nm"],
                        ic50Nm: row["ic50_nm"],
                        species: row["species"],
                        sourceSlug: row["source_slug"],
                        doi: row["doi"],
                        pmid: row["pmid"],
                        url: row["url"],
                        confidence: ConfidenceTier(grade: row["confidence"]),
                        affinityTier: row["affinity_tier"],
                        citationTitle: row["citation_title"],
                    )
                }
            }
        } catch {
            Logger.substanceStore.error("bindingRows failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// The substance's therapeutic-range rows (`concentration_effects.kind = 'therapeutic_range'`),
    /// lowest threshold first. `nonisolated static` for the same reason as ``bindingRows(substanceID:db:)``.
    nonisolated static func therapeuticRangeRows(substanceID: Int64, db queue: DatabaseQueue) -> [TherapeuticRangeHit] {
        do {
            return try queue.read { db in
                let rows = try Row.fetchAll(db, sql: """
                    SELECT e.concentration_unit, e.threshold,
                           src.slug AS source_slug, c.doi, c.pmid, c.url
                      FROM concentration_effects e
                      JOIN sources src ON src.id = e.source_id
                      LEFT JOIN citations c ON c.id = e.citation_id
                     WHERE e.substance_id = ? AND e.kind = 'therapeutic_range' AND e.threshold > 0
                     ORDER BY e.threshold ASC
                """, arguments: [substanceID])
                return rows.map { row in
                    TherapeuticRangeHit(
                        concentrationUnit: row["concentration_unit"],
                        thresholdValue: row["threshold"],
                        sourceSlug: row["source_slug"],
                        doi: row["doi"],
                        pmid: row["pmid"],
                        url: row["url"],
                    )
                }
            }
        } catch {
            Logger.substanceStore.error("therapeuticRangeRows failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// Returns every binding row matching the predicate, *across all sources*
    /// (including disabled) so readers can see the literature even
    /// for sources they've deprioritised. UI labels which source supplied each
    /// row so users can apply their own trust filter.
    func bindings(
        target: String? = nil,
        kiNmAtMost: Double? = nil,
        substanceContains: String? = nil,
        orNamed names: [String] = [],
        limit: Int = 200,
    ) -> [BindingHit] {
        do {
            return try db.read { db in
                var sql = """
                    SELECT b.id, b.target, b.target_base, b.action, b.ki_nm, b.ec50_nm, b.ic50_nm, b.species, b.confidence,
                           b.affinity_tier,
                           s.canonical_name AS substance_name,
                           src.slug AS source_slug,
                           c.doi, c.pmid, c.url, c.title AS citation_title
                      FROM bindings b
                      JOIN substances s ON s.id = b.substance_id
                      JOIN sources    src ON src.id = b.source_id
                      LEFT JOIN citations c ON c.id = b.citation_id
                     WHERE 1=1
                """
                var args: [any DatabaseValueConvertible?] = []
                if let target {
                    sql += " AND b.target = ?"
                    args.append(target)
                }
                if let kiNmAtMost {
                    sql += " AND b.ki_nm IS NOT NULL AND b.ki_nm <= ?"
                    args.append(kiNmAtMost)
                }
                if let substanceContains, !substanceContains.isEmpty {
                    var clauses = ["s.canonical_name LIKE ?"]
                    args.append("%\(substanceContains)%")
                    if !names.isEmpty {
                        clauses.append("s.canonical_name IN (\(names.map { _ in "?" }.joined(separator: ", ")))")
                        args.append(contentsOf: names.map { $0 as (any DatabaseValueConvertible)? })
                    }
                    sql += " AND (\(clauses.joined(separator: " OR ")))"
                }
                sql += " ORDER BY b.ki_nm ASC NULLS LAST LIMIT ?"
                args.append(limit)

                let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
                return rows.map { row in
                    BindingHit(
                        id: row["id"],
                        substanceName: row["substance_name"],
                        target: row["target"],
                        targetBase: row["target_base"],
                        action: row["action"],
                        kiNm: row["ki_nm"],
                        ec50Nm: row["ec50_nm"],
                        ic50Nm: row["ic50_nm"],
                        species: row["species"],
                        sourceSlug: row["source_slug"],
                        doi: row["doi"],
                        pmid: row["pmid"],
                        url: row["url"],
                        confidence: ConfidenceTier(grade: row["confidence"]),
                        affinityTier: row["affinity_tier"],
                        citationTitle: row["citation_title"],
                    )
                }
            }
        } catch {
            Logger.substanceStore.error("bindings query failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// Distinct binding targets sorted by how many substances hit them.
    /// Powers an autocomplete / chip picker in the advanced-search UI.
    func availableBindingTargets() -> [(target: String, substanceCount: Int)] {
        do {
            return try db.read { db in
                let rows = try Row.fetchAll(db, sql: """
                    SELECT target, COUNT(DISTINCT substance_id) AS n
                      FROM bindings
                     WHERE target IS NOT NULL AND target <> ''
                     GROUP BY target
                     ORDER BY n DESC, target ASC
                """)
                return rows.map { ($0["target"], $0["n"]) }
            }
        } catch { return [] }
    }

    /// The raw `pk_routes` read for one substance id, route-ranked (oral first). `nonisolated static`
    /// so the off-main tolerance resolve can run it on the dedicated batch connection.
    nonisolated static func pharmacokineticsRows(substanceID: Int64, db queue: DatabaseQueue) -> [PKRouteHit] {
        do {
            return try queue.read { db in
                let rows = try Row.fetchAll(db, sql: """
                    SELECT p.id, p.route, p.bioavailability_pct, p.cmax_ng_per_ml, p.tmax_min,
                           p.half_life_min, p.vd_l_per_kg, p.clearance_ml_per_min_per_kg,
                           p.protein_binding_pct, p.dose_in_study_mg, p.subject_n, p.demographics,
                           p.species, p.notes, p.confidence, src.slug AS source_slug, c.doi, c.pmid, c.url
                      FROM pk_routes p
                      JOIN sources src ON src.id = p.source_id
                      LEFT JOIN citations c ON c.id = p.citation_id
                     WHERE p.substance_id = ?
                """, arguments: [substanceID])
                return rows.map { row in
                    PKRouteHit(
                        id: row["id"],
                        route: row["route"],
                        bioavailabilityPct: row["bioavailability_pct"],
                        cmaxNgPerMl: row["cmax_ng_per_ml"],
                        tmaxMin: row["tmax_min"],
                        halfLifeMin: row["half_life_min"],
                        vdLPerKg: row["vd_l_per_kg"],
                        clearanceMlPerMinPerKg: row["clearance_ml_per_min_per_kg"],
                        proteinBindingPct: row["protein_binding_pct"],
                        doseInStudyMg: row["dose_in_study_mg"],
                        subjectN: (row["subject_n"] as Int64?).map(Int.init),
                        demographics: row["demographics"],
                        species: (row["species"] as String?)?.lowercased(),
                        sourceSlug: row["source_slug"],
                        doi: row["doi"],
                        pmid: (row["pmid"] as Int64?).map(Int.init),
                        url: row["url"],
                        notes: row["notes"],
                        confidence: ConfidenceTier(grade: row["confidence"]),
                    )
                }
                .sorted { SubstanceReadModel.routeRank(RouteOfAdministration.from(string: $0.route)) < SubstanceReadModel.routeRank(RouteOfAdministration.from(string: $1.route)) }
            }
        } catch {
            Logger.substanceStore.error("pharmacokineticsRows failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// The single-column molar-mass read for one substance id. `nonisolated static` (cacheless) so the
    /// off-main tolerance resolve can run it on the dedicated batch connection.
    nonisolated static func molarMass(substanceID id: Int64, db queue: DatabaseQueue) -> Double? {
        let resolved = try? queue.read { db in
            try Double.fetchOne(db, sql: "SELECT molecular_weight FROM substances WHERE id = ?", arguments: [id])
        }
        return resolved ?? nil
    }

    /// The tolerance classes a substance's **pharmacological categories** imply (benzodiazepine → GABA,
    /// opioid → μ, …): its priority-resolved category, ranked as `resolvedCategory` ranks it, plus its
    /// curated `browse_extra_categories`. `nonisolated static` so the off-main batch resolve can run it on
    /// the dedicated batch connection. Drives the category fallback that rescues categorized-but-untargeted
    /// RC substances.
    ///
    /// Only the resolved winner counts. The fallback models a substance AS its class representative, so a
    /// category a lower-priority source assigned (erowid-tihkal's Psychedelic on melatonin) would put the
    /// substance in a pool its pharmacology never enters.
    nonisolated static func toleranceCategoryClasses(
        substanceID id: Int64, db queue: DatabaseQueue, order: [String],
    ) -> Set<ReceptorClasses.ReceptorClass> {
        let enabled = enabledSourceListSQL(order)
        let priority = priorityCaseSQL(order)
        let raws: [String] = (try? queue.read { db in
            let primary = try String.fetchOne(db, sql: """
                SELECT c.category
                  FROM categories c
                  JOIN sources src ON src.id = c.source_id
                 WHERE c.substance_id = ?
                   AND src.slug IN (\(enabled))
                 ORDER BY (c.category = 'Other' AND src.slug != 'piru-curated') ASC,
                          \(priority) ASC
                 LIMIT 1
            """, arguments: [id])
            let extras = try String.fetchAll(
                db, sql: "SELECT category FROM browse_extra_categories WHERE substance_id = ?", arguments: [id],
            )
            return (primary.map { [$0] } ?? []) + extras
        }) ?? []
        var classes: Set<ReceptorClasses.ReceptorClass> = []
        for raw in raws {
            let category = SubstanceCategory(rawValue: raw) ?? SubstanceCategory.from(tripSitCategory: raw)
            if let cls = ReceptorClasses.toleranceClass(forCategory: category) { classes.insert(cls) }
        }
        return classes
    }

    /// Whether a substance carries one `substance_flags` flag. `nonisolated static` so the off-main
    /// batch resolve can run it on the dedicated batch connection. Flags are model gates, not display
    /// vocabulary — the app never renders one, so there is no source-priority resolution here: a flag
    /// is present or it is not.
    nonisolated static func hasFlag(_ flag: String, substanceID id: Int64, db queue: DatabaseQueue) -> Bool {
        let hit = try? queue.read { db in
            try Int64.fetchOne(
                db, sql: "SELECT 1 FROM substance_flags WHERE substance_id = ? AND flag = ? LIMIT 1",
                arguments: [id, flag],
            )
        }
        return (hit ?? nil) != nil
    }

    /// Every substance id carrying one `substance_flags` flag: the whole-table form of
    /// ``hasFlag(_:substanceID:db:)``, for a caller that holds the answer. `nil` when the read fails.
    nonisolated static func flaggedIDs(_ flag: String, db queue: DatabaseQueue) -> Set<Int64>? {
        guard let ids = try? queue.read({ db in
            try Int64.fetchAll(db, sql: "SELECT substance_id FROM substance_flags WHERE flag = ? AND substance_id IS NOT NULL", arguments: [flag])
        }) else { return nil }
        return Set(ids)
    }

    /// Diazepam-mg per 1 mg of this substance, from the highest-priority enabled `diazepam_equivalents`
    /// row **that carries a citation**. `nil` when the substance has no row, when its row carries only
    /// the "no validated equivalence" prose with no numbers (the designer benzos), or when its number
    /// has no source — in every case the caller falls through to the dose-fraction proxy rather than
    /// invent a factor.
    ///
    /// The citation gate is the point, not a nicety. The caller uses this ratio to model a PK-less
    /// benzodiazepine AS diazepam and *raises the result's confidence floor from `.unverified` to
    /// `.low`* on the strength of it — an upgrade only a validated clinical equivalence earns. The
    /// upstream `diazvalue` field carries no per-value source, so before this gate the upgrade applied
    /// to numbers of unknown origin. Five rows sit uncited today (brotizolam, etizolam, flutoprazepam,
    /// midazolam, phenazepam): absent from Ashton Table 1, and none the worse for saying so.
    nonisolated static func diazepamPerMg(substanceID id: Int64, db queue: DatabaseQueue, order: [String]) -> Double? {
        let enabled = enabledSourceListSQL(order)
        let priority = priorityCaseSQL(order)
        return (try? queue.read { db -> Double? in
            guard let row = try Row.fetchOne(db, sql: """
                SELECT dose_mg, equivalent_diazepam_mg
                  FROM diazepam_equivalents d
                  JOIN sources src ON src.id = d.source_id
                 WHERE d.substance_id = ?
                   AND src.slug IN (\(enabled))
                   AND d.citation_id IS NOT NULL
                 ORDER BY \(priority) ASC
                 LIMIT 1
            """, arguments: [id]) else { return nil }
            guard let doseMg: Double = row["dose_mg"], doseMg > 0,
                  let equivalent: Double = row["equivalent_diazepam_mg"] else { return nil }
            return equivalent / doseMg
        }) ?? nil
    }

    /// Morphine-mg per 1 mg of this opioid, from the highest-priority enabled `opioid_mme` row.
    /// `nil` when the substance has no row **or** its row is not `linear` — methadone, transdermal
    /// fentanyl and buprenorphine must fall through to the generic dose-fraction proxy rather than
    /// borrow a factor that does not exist for them.
    nonisolated static func opioidMMEPerMg(substanceID id: Int64, db queue: DatabaseQueue, order: [String]) -> Double? {
        let enabled = enabledSourceListSQL(order)
        let priority = priorityCaseSQL(order)
        return (try? queue.read { db -> Double? in
            guard let row = try Row.fetchOne(db, sql: """
                SELECT mme_per_mg, convertibility
                  FROM opioid_mme o
                  JOIN sources src ON src.id = o.source_id
                 WHERE o.substance_id = ?
                   AND src.slug IN (\(enabled))
                 ORDER BY \(priority) ASC
                 LIMIT 1
            """, arguments: [id]) else { return nil }
            guard row["convertibility"] == OpioidEquivalence.Convertibility.linear.rawValue else { return nil }
            return row["mme_per_mg"]
        }) ?? nil
    }

    /// Intrinsic efficacy at MOR relative to a full agonist, for the tolerance engine's
    /// occupancy-weighted drive. `nil` when the substance has no row — which is the common case and
    /// means the full-agonist default, not "unknown".
    ///
    /// The table is deliberately tiny: every row comes from one low-amplification assay, because
    /// measured efficacy tracks receptor reserve and readout amplification hard enough that mixing
    /// assays encodes an ordering that is an artifact of method. See the `intrinsic_efficacy` DDL.
    nonisolated static func intrinsicEfficacy(substanceID id: Int64, db queue: DatabaseQueue, order: [String]) -> Double? {
        let enabled = enabledSourceListSQL(order)
        let priority = priorityCaseSQL(order)
        return (try? queue.read { db -> Double? in
            try Row.fetchOne(db, sql: """
                SELECT efficacy
                  FROM intrinsic_efficacy e
                  JOIN sources src ON src.id = e.source_id
                 WHERE e.substance_id = ?
                   AND src.slug IN (\(enabled))
                 ORDER BY \(priority) ASC
                 LIMIT 1
            """, arguments: [id])?["efficacy"]
        }) ?? nil
    }

    /// The substance's **complete** `saturable_kinetics` elimination row, as the exposure path needs
    /// it: Km, a Vmax resolved to mg/min at a reference weight, the volume both were fitted against,
    /// and the absorption rate. `nil` for a substance with no such row, and for a row that states the
    /// mechanism without the constants (GHB's — no clean human Km or Vmax exists, and the in-vitro and
    /// animal estimates are grade D), because a partial set cannot be integrated.
    ///
    /// `vmax_basis` is honored rather than assumed: `whole_body_mg_per_min` is already the unit the
    /// engine wants, while `mg_per_kg_per_day` (phenytoin's convention) is converted against a 70 kg
    /// anchor so the per-kg scaling at the point of use reproduces the stated per-kg rate exactly.
    nonisolated static func saturableElimination(
        substanceID: Int64, db queue: DatabaseQueue,
    ) -> PharmacologyParameters.SaturableElimination? {
        let row = try? queue.read { db in
            try Row.fetchOne(db, sql: """
                SELECT km_mg_per_l, vmax, vmax_basis, vd_l_per_kg, ka_per_min, confidence
                  FROM saturable_kinetics
                 WHERE substance_id = ? AND mechanism = 'elimination'
                 ORDER BY rank ASC
                 LIMIT 1
            """, arguments: [substanceID])
        }
        guard let row, let km: Double = row["km_mg_per_l"], km > 0,
              let vmax: Double = row["vmax"], vmax > 0,
              let basis: String = row["vmax_basis"],
              let vdLPerKg: Double = row["vd_l_per_kg"], vdLPerKg > 0,
              let ka: Double = row["ka_per_min"], ka > 0
        else { return nil }
        let referenceWeightKg = PKModel.referenceBodyWeightKg
        let vmaxMgPerMin: Double
        switch basis {
        case "whole_body_mg_per_min": vmaxMgPerMin = vmax
        case "mg_per_kg_per_day": vmaxMgPerMin = vmax * referenceWeightKg / (24 * 60)
        default: return nil
        }
        return PharmacologyParameters.SaturableElimination(
            vmaxMgPerMin: vmaxMgPerMin,
            // A whole-body Vmax is quoted against the weight the app anchors its zero-order curve to,
            // so the two engines scale the same number the same way.
            referenceWeightKg: referenceWeightKg,
            kmMgPerL: km,
            vdLPerKg: vdLPerKg,
            kaPerMin: ka,
            confidence: ConfidenceTier(grade: row["confidence"]),
        )
    }

    /// The single-column name→id lookup on a given connection. `nonisolated static` so the off-main
    /// batch borrow can resolve a reference-substance name without hopping to the main actor's
    /// in-memory `nameIndex`. Canonical name first (case-insensitive), then alias.
    nonisolated static func substanceID(forNameOrAlias name: String, db queue: DatabaseQueue) -> Int64? {
        let key = name.lowercased()
        return (try? queue.read { db -> Int64? in
            if let id = try Int64.fetchOne(
                db, sql: "SELECT id FROM substances WHERE lower(canonical_name) = ? LIMIT 1", arguments: [key],
            ) {
                return id
            }
            return try Int64.fetchOne(
                db, sql: "SELECT substance_id FROM aliases WHERE lower(alias) = ? LIMIT 1", arguments: [key],
            )
        }) ?? nil
    }

    /// The pharmacokinetics **reference-substance** pointer for a substance (the derivation layer): the
    /// surrogate name, the set of borrowable field keys (`vd`/`bioavailability`/`tmax`/`half_life`), and
    /// the confidence ceiling every borrowed value is floored to. `nil` when the substance carries no
    /// `pk_reference`. Single-hop is enforced at build (`reject_transitive_pk_references`); the resolver
    /// additionally refuses a reference that itself carries a pointer.
    nonisolated static func pkReference(
        substanceID id: Int64, db queue: DatabaseQueue,
    ) -> (name: String, fields: Set<String>, confidence: ConfidenceTier)? {
        let maybeRow: Row? = (try? queue.read { db in
            try Row.fetchOne(
                db,
                sql: "SELECT pk_reference_name, pk_reference_fields, pk_reference_confidence FROM substances WHERE id = ?",
                arguments: [id],
            )
        }) ?? nil
        guard let row = maybeRow,
              let name = row["pk_reference_name"] as String?, !name.isEmpty else { return nil }
        let fieldsCSV = (row["pk_reference_fields"] as String?) ?? ""
        let fields = Set(
            fieldsCSV.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                .filter { !$0.isEmpty },
        )
        return (name, fields, ConfidenceTier(grade: row["pk_reference_confidence"] as String?))
    }

    /// Resolve a prodrug → primary active metabolite kinetic profile from the bundled DB's
    /// `substance_flags`, `half_lives`, `pk_routes`, and `metabolism` tables.
    ///
    /// Returns `nil` for non-prodrugs (substances lacking both a `prodrug` / `prodrug-cyp-activated`
    /// flag and a curated felt-duration prodrug half-life note) or when either parent or active
    /// metabolite half-life is absent.
    nonisolated static func prodrugKinetics(
        substanceID: Int64,
        db queue: DatabaseQueue,
        order: [String],
    ) -> ProdrugKinetics? {
        let enabledSourceListSQL = SubstanceReadModel.enabledSourceListSQL(order)
        let priorityCaseSQL = SubstanceReadModel.priorityCaseSQL(order)
        do {
            return try queue.read { db -> ProdrugKinetics? in
                guard let parentName = try String.fetchOne(
                    db,
                    sql: "SELECT canonical_name FROM substances WHERE id = ?",
                    arguments: [substanceID],
                ) else { return nil }

                let isProdrug = try Int64.fetchOne(db, sql: """
                    SELECT 1 FROM substance_flags
                     WHERE substance_id = ? AND flag IN ('prodrug', 'prodrug-cyp-activated')
                    UNION ALL
                    SELECT 1 FROM half_lives
                     WHERE substance_id = ? AND notes LIKE 'Felt-duration%'
                    LIMIT 1
                """, arguments: [substanceID, substanceID]) != nil
                guard isProdrug else { return nil }

                // Parent molecule's own half-life, excluding curated felt-duration overrides
                // that substitute the active metabolite's half-life for single-curve washout.
                let parentHalfLife: Double? = try Double.fetchOne(db, sql: """
                    SELECT h.half_life_minutes
                      FROM half_lives h
                      JOIN sources src ON src.id = h.source_id
                     WHERE h.substance_id = ?
                       AND h.half_life_minutes > 0
                       AND COALESCE(h.notes, '') NOT LIKE 'Felt-duration%'
                     ORDER BY (src.slug = 'peer-review-primary') DESC, \(priorityCaseSQL) ASC
                     LIMIT 1
                """, arguments: [substanceID]) ?? Double.fetchOne(db, sql: """
                    SELECT p.half_life_min
                      FROM pk_routes p
                     WHERE p.substance_id = ?
                       AND p.half_life_min > 0
                     ORDER BY (lower(p.route) = 'oral') DESC, p.id ASC
                     LIMIT 1
                """, arguments: [substanceID])
                guard let parentHalfLife, parentHalfLife > 0 else { return nil }

                guard let metRow = try Row.fetchOne(db, sql: """
                    SELECT m.enzyme,
                           m.metabolite_name,
                           ms.canonical_name AS metabolite_substance_name,
                           m.metabolite_half_life_min,
                           m.metabolite_tmax_min,
                           m.formation_fraction_pct,
                           (SELECT h.half_life_minutes
                              FROM half_lives h
                              JOIN sources src ON src.id = h.source_id
                             WHERE h.substance_id = m.metabolite_substance_id
                               AND h.half_life_minutes > 0
                               AND src.slug IN (\(enabledSourceListSQL))
                             ORDER BY \(priorityCaseSQL) ASC
                             LIMIT 1) AS metabolite_own_half_life_min
                      FROM metabolism m
                      LEFT JOIN substances ms ON ms.id = m.metabolite_substance_id
                     WHERE m.substance_id = ?
                       AND m.metabolite_active = 1
                       AND m.conditional_combination_id IS NULL
                       AND m.metabolite_name IS NOT NULL
                       AND LOWER(m.metabolite_name) NOT LIKE 'unchanged%'
                       AND COALESCE(m.metabolite_half_life_min, (
                           SELECT h.half_life_minutes
                             FROM half_lives h
                             JOIN sources src ON src.id = h.source_id
                            WHERE h.substance_id = m.metabolite_substance_id
                              AND h.half_life_minutes > 0
                              AND src.slug IN (\(enabledSourceListSQL))
                            ORDER BY \(priorityCaseSQL) ASC
                            LIMIT 1
                       )) > 0
                     ORDER BY (m.metabolite_tmax_min IS NOT NULL) DESC,
                              COALESCE(m.metabolite_half_life_min, metabolite_own_half_life_min) DESC,
                              (m.formation_fraction_pct IS NOT NULL) DESC,
                              m.id ASC
                     LIMIT 1
                """, arguments: [substanceID]) else { return nil }

                let metHalfLife: Double? = (metRow["metabolite_half_life_min"] as Double?)
                    ?? (metRow["metabolite_own_half_life_min"] as Double?)
                guard let metHalfLife, metHalfLife > 0,
                      let metName: String = metRow["metabolite_name"],
                      let enzyme: String = metRow["enzyme"]
                else { return nil }

                return ProdrugKinetics(
                    parentName: parentName,
                    metaboliteName: metName,
                    metaboliteSubstanceName: metRow["metabolite_substance_name"],
                    enzyme: enzyme,
                    parentHalfLifeMinutes: parentHalfLife,
                    metaboliteHalfLifeMinutes: metHalfLife,
                    reportedMetaboliteTmaxMinutes: metRow["metabolite_tmax_min"],
                    formationFractionPct: metRow["formation_fraction_pct"],
                )
            }
        } catch {
            Logger.substanceStore.error("prodrugKinetics failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Metabolism rows for one substance id on the given connection — `nonisolated static` so the
    /// off-main tolerance resolve reads them on the batch connection (mirrors ``bindingRows`` /
    /// ``pharmacokineticsRows``). The metabolite's own half-life is resolved by source priority from
    /// the linked substance's ``half_lives`` (falling back to the scalar column) exactly as the
    /// interactive read does.
    nonisolated static func metabolismRows(
        substanceID: Int64, db queue: DatabaseQueue, order: [String],
    ) -> [SubstanceStore.MetabolismHit] {
        let enabledSourceListSQL = SubstanceReadModel.enabledSourceListSQL(order)
        let priorityCaseSQL = SubstanceReadModel.priorityCaseSQL(order)
        do {
            return try queue.read { db in
                let rows = try Row.fetchAll(db, sql: """
                    SELECT m.id, m.enzyme, m.fraction_of_clearance_pct, m.metabolite_name,
                           ms.canonical_name AS metabolite_substance_name,
                           m.metabolite_active, m.metabolite_potency_vs_parent_pct,
                           m.metabolite_potency_basis, m.metabolite_potency_target,
                           m.metabolite_mechanism_vs_parent, m.metabolite_half_life_min,
                           m.formation_fraction_pct, m.route, m.conditional_combination_id,
                           src.slug AS source_slug, c.doi, c.pmid, c.url,
                           -- The metabolite's OWN sourced half-life, when we carry it as a
                           -- substance. Linking beats copying (see the `metabolite_substance_id`
                           -- comment in the schema). Do not drop this in favour of the scalar
                           -- `metabolite_half_life_min` beside it: that column holds whatever a
                           -- single paper reported, on whatever basis it used, and is not
                           -- comparable with the parent's own half-life: a *urinary* terminal
                           -- half-life (methamphetamine's is ~24 h) set against a *plasma* one
                           -- (~10 h) reads as a 2× difference where there is none. Same
                           -- mixed-basis trap the ternary's gate exists to catch, in a different
                           -- table.
                           -- The inner `src` alias deliberately shadows the outer one so the
                           -- shared source-priority CASE applies to the metabolite's own rows.
                           (SELECT h.half_life_minutes
                              FROM half_lives h
                              JOIN sources src ON src.id = h.source_id
                             WHERE h.substance_id = m.metabolite_substance_id
                               AND src.slug IN (\(enabledSourceListSQL))
                             ORDER BY \(priorityCaseSQL) ASC
                             LIMIT 1) AS metabolite_own_half_life_min
                      FROM metabolism m
                      JOIN sources src ON src.id = m.source_id
                      LEFT JOIN substances ms ON ms.id = m.metabolite_substance_id
                      LEFT JOIN citations c ON c.id = m.citation_id
                     WHERE m.substance_id = ?
                     ORDER BY m.fraction_of_clearance_pct DESC NULLS LAST, m.enzyme ASC
                """, arguments: [substanceID])
                return rows.map { row in
                    SubstanceStore.MetabolismHit(
                        id: row["id"],
                        enzyme: row["enzyme"],
                        fractionOfClearancePct: row["fraction_of_clearance_pct"],
                        metaboliteName: row["metabolite_name"],
                        metaboliteSubstanceName: row["metabolite_substance_name"],
                        metaboliteActive: (row["metabolite_active"] as Int64?).map { $0 != 0 },
                        metabolitePotencyVsParentPct: row["metabolite_potency_vs_parent_pct"],
                        metabolitePotencyBasis: (row["metabolite_potency_basis"] as String?)
                            .flatMap(SubstanceStore.MetabolitePotencyBasis.init(rawValue:)),
                        metabolitePotencyTarget: row["metabolite_potency_target"],
                        // Unrecognized or absent both mean "not established to be
                        // a scaled copy", which must never scale the parent's effect.
                        metaboliteMechanismVsParent: (row["metabolite_mechanism_vs_parent"] as String?)
                            .flatMap(SubstanceStore.MetaboliteMechanism.init(rawValue:)) ?? .unknown,
                        // Own record first, scalar column only when we don't carry the
                        // metabolite as a substance (norfluoxetine, cotinine, dextrorphan).
                        metaboliteHalfLifeMinutes: (row["metabolite_own_half_life_min"] as Double?)
                            ?? (row["metabolite_half_life_min"] as Double?),
                        formationFractionPct: row["formation_fraction_pct"],
                        route: row["route"],
                        conditionalCombinationID: (row["conditional_combination_id"] as String?)
                            .flatMap(CombinationMetabolite.CombinationID.init(rawValue:)),
                        sourceSlug: row["source_slug"],
                        doi: row["doi"],
                        pmid: (row["pmid"] as Int64?).map(Int.init),
                        url: row["url"],
                    )
                }
            }
        } catch {
            Logger.substanceStore.error("metabolismRows failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// The Mechanism-column label for every substance at once: the highest-priority enabled
    /// source's `mechanisms_summary` headline, resolved locale-first.
    ///
    /// One windowed query rather than a per-substance resolve, and `nonisolated static` so the
    /// Pharma table's off-main pass can run it on the batch connection. It reads the same table
    /// under the same priority and language rules as the detail card's mechanism, so the table and
    /// the card always agree.
    nonisolated static func mechanismLabelBySubstanceID(
        db queue: DatabaseQueue, order: [String], language: ContentLanguage,
    ) -> [Int64: String] {
        let lang = language.clauses(column: "m.language")
        var labels: [Int64: String] = [:]
        do {
            let rows = try queue.read { db in
                try Row.fetchAll(db, sql: """
                    SELECT substance_id, summary FROM (
                        SELECT m.substance_id, m.summary,
                               ROW_NUMBER() OVER (
                                 PARTITION BY m.substance_id
                                 ORDER BY \(lang.orderPrefix)\(priorityCaseSQL(order)) ASC
                               ) AS rn
                          FROM mechanisms_summary m
                          JOIN sources src ON src.id = m.source_id
                         WHERE src.slug IN (\(enabledSourceListSQL(order)))
                           \(lang.whereAnd)
                    )
                     WHERE rn = 1
                """)
            }
            for row in rows {
                let id: Int64 = row["substance_id"]
                let summary: String = row["summary"]
                if !summary.isEmpty { labels[id] = summary }
            }
        } catch {
            Logger.substanceStore.error("mechanismLabelBySubstanceID failed: \(error.localizedDescription, privacy: .public)")
        }
        return labels
    }

    /// The single windowed `pk_routes` pass behind the Pharma table: one preferred row per substance
    /// (oral first, else the row carrying the most PK fields, best confidence), keyed by substance id.
    /// `nonisolated static` so it runs entirely off the main actor on the batch connection —
    /// `ROW_NUMBER()` partitioned by substance picks the route in one query, so there is no
    /// per-substance read loop. The seed-merge that turns these into ``PharmaTableRow``s stays on
    /// ``SubstanceStore``.
    nonisolated static func preferredPKRowBySubstanceID(db queue: DatabaseQueue) -> [Int64: Row] {
        var pkByID: [Int64: Row] = [:]
        do {
            let rows = try queue.read { db in
                try Row.fetchAll(db, sql: """
                    SELECT substance_id, route, bioavailability_pct, cmax_ng_per_ml, tmax_min,
                           half_life_min, vd_l_per_kg, clearance_ml_per_min_per_kg, protein_binding_pct
                      FROM (
                        SELECT p.*,
                               ROW_NUMBER() OVER (
                                 PARTITION BY p.substance_id
                                 ORDER BY (lower(p.route) = 'oral') DESC,
                                          (lower(p.route) LIKE 'oral%') DESC,
                                          ((p.bioavailability_pct IS NOT NULL) + (p.cmax_ng_per_ml IS NOT NULL)
                                           + (p.tmax_min IS NOT NULL) + (p.half_life_min IS NOT NULL)
                                           + (p.vd_l_per_kg IS NOT NULL) + (p.clearance_ml_per_min_per_kg IS NOT NULL)
                                           + (p.protein_binding_pct IS NOT NULL)) DESC,
                                          CASE upper(COALESCE(p.confidence, ''))
                                              WHEN 'HIGH' THEN 0 WHEN 'MEDIUM' THEN 1 WHEN 'LOW' THEN 2 ELSE 3 END,
                                          p.id
                               ) AS rn
                          FROM pk_routes p
                      )
                     WHERE rn = 1
                """)
            }
            for row in rows {
                let substanceID: Int64 = row["substance_id"]
                pkByID[substanceID] = row
            }
        } catch {
            Logger.substanceStore.error("preferredPKRowBySubstanceID failed: \(error.localizedDescription, privacy: .public)")
        }
        return pkByID
    }
}
