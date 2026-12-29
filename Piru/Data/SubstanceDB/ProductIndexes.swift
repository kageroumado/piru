import Foundation
import GRDB
import os

/// The per-product and per-route tables ``SubstanceStore`` reads once when it opens: pill
/// strengths, release envelopes, effect courses, ester depots and cited Tmax values.
///
/// Each table is read on its own, so a bundled database that predates one degrades that one
/// feature (logged) and keeps the rest.
struct ProductIndexes {
    /// Lowercased product name → the strengths it ships in (`product_strengths`).
    /// Lets a logged brand ("concerta") be entered as a *pill* by tapping a real
    /// strength. Display/entry only — see ``ProductStrengths``. Built at load by a
    /// small separate read so its absence in an older bundled DB degrades to "no
    /// chips" rather than failing the whole index build.
    private(set) var strengths: [String: ProductStrengths] = [:]
    /// Lowercased product name → its duration-of-effect envelope
    /// (`product_durations`). Lets an extended-release brand ("concerta",
    /// "adderall xr") draw a curve of the labeled length instead of its parent's
    /// immediate-release curve. Keyed by the specific product, not the release-form
    /// umbrella. Built at load by a small separate read so its absence in an older
    /// bundled DB degrades to "base curve / marker" rather than failing the build.
    private(set) var durations: [String: DurationProfile] = [:]
    /// Lowercased product name → how it releases its dose (`product_release`): the
    /// inputs the body-load model sums for a dose logged under the product. Built at
    /// load by a small separate read so its absence in an older bundled DB leaves the
    /// product on the single absorption rate fitted to its effect envelope.
    private(set) var release: [String: ProductRelease] = [:]
    /// Lowercased product name → its measured time course of effect
    /// (`product_effect_course`): the points the timeline's effect curve passes for a
    /// dose logged under the product. Built at load by a small separate read so its
    /// absence in an older bundled DB leaves every product on its duration envelope.
    private(set) var effectCourses: [String: [EffectCourse.Point]] = [:]
    /// `ester_id` → depot PK parameters for an injectable hormone ester
    /// (`ester_pk`). Feeds the Injection Levels tool's three-compartment serum-level
    /// curve. Built at load by a small separate read so its absence in an older
    /// bundled DB degrades to "tool shows no esters" rather than failing the build.
    private(set) var esterPK: [String: EsterPKRecord] = [:]
    /// `(substance_id, route)` → cited time-to-peak in minutes from `pk_routes.tmax_min`,
    /// preferring human study rows. Used by `PKResolver` when a substance has no acute
    /// `DurationProfile` (weekly GLP-1 peptides, chronic medications).
    private(set) var pkRouteTmax: [SubstanceStore.PKRouteKey: Double] = [:]

    /// The index of a store that has read nothing.
    init() {}

    /// Reads every table from `db`, leaving a table that fails to read empty.
    init(db: DatabaseQueue) {
        // Per-product tablet/capsule strengths (`product_strengths`), read
        // separately: it's a small table used only when the pill editor opens, and
        // its own do/catch means an older bundled DB that predates the table
        // degrades to "no pill chips" instead of failing the whole index build.
        do {
            strengths = try db.read { db in try Self.readStrengths(db) }
        } catch {
            Logger.substanceStore.warning("buildIndexes: product_strengths unavailable (\(error.localizedDescription, privacy: .public)) — pill chips disabled")
        }

        // Per-product duration envelopes (`product_durations`), read separately for
        // the same reason: an older bundled DB predating the table degrades to the
        // base curve / timestamp marker rather than failing the whole index build.
        do {
            durations = try db.read { db in try Self.readDurations(db) }
        } catch {
            Logger.substanceStore.warning("buildIndexes: product_durations unavailable (\(error.localizedDescription, privacy: .public)) — extended-release curves fall back")
        }

        // Per-product release inputs (`product_release`), read separately for the same
        // degrade-gracefully reason: an older bundled DB predating the table leaves
        // every product on its envelope-fitted absorption.
        do {
            release = try db.read { db in try Self.readRelease(db) }
        } catch {
            Logger.substanceStore.warning("buildIndexes: product_release unavailable (\(error.localizedDescription, privacy: .public)) — extended-release body load uses the envelope fit")
        }

        // Per-product effect courses (`product_effect_course`), read separately for the
        // same reason: an older bundled DB predating the table leaves every product's
        // effect curve on its duration envelope.
        do {
            effectCourses = try db.read { db in try SubstanceStore.loadEffectCourses(db) }
        } catch {
            Logger.substanceStore.warning("buildIndexes: product_effect_course unavailable (\(error.localizedDescription, privacy: .public)) — extended-release effect curves use the envelope")
        }

        // Depot PK parameters for injectable hormone esters (`ester_pk`), read
        // separately for the same degrade-gracefully reason: a bundled DB predating
        // the table leaves the Injection Levels tool with no esters to offer rather
        // than failing the whole index build.
        do {
            esterPK = try db.read { db in try Self.readEsterPK(db) }
        } catch {
            Logger.substanceStore.warning("buildIndexes: ester_pk unavailable (\(error.localizedDescription, privacy: .public)) — Injection Levels tool has no ester data")
        }

        // Per-route cited Tmax values (`pk_routes.tmax_min`), read separately so an
        // older bundled DB degrades to `PKModel.defaultKa` without failing load.
        do {
            pkRouteTmax = try db.read { db in try SubstanceStore.loadPKRouteTmax(db) }
        } catch {
            Logger.substanceStore.warning("buildIndexes: pk_routes tmax unavailable (\(error.localizedDescription, privacy: .public))")
        }
    }

    private static func readStrengths(_ db: Database) throws -> [String: ProductStrengths] {
        let rows = try Row.fetchAll(db, sql: "SELECT product_normalized, form, strengths_mg FROM product_strengths")
        var index: [String: ProductStrengths] = [:]
        for row in rows {
            let strengths = (row["strengths_mg"] as String)
                .split(separator: ",")
                .compactMap { Double($0) }
            guard !strengths.isEmpty else { continue }
            index[row["product_normalized"] as String] = ProductStrengths(
                strengths: strengths, form: row["form"] as String,
            )
        }
        return index
    }

    private static func readDurations(_ db: Database) throws -> [String: DurationProfile] {
        let rows = try Row.fetchAll(db, sql: """
        SELECT product_normalized, route,
               onset_min, onset_max, comeup_min, comeup_max,
               peak_min, peak_max, offset_min, offset_max,
               afterglow_min, afterglow_max, total_min, total_max
          FROM product_durations
        """)
        func range(_ row: Row, _ phase: String) -> DurationRange? {
            guard let lo = row["\(phase)_min"] as Double?,
                  let hi = row["\(phase)_max"] as Double? else { return nil }
            return DurationRange(min: lo, max: hi)
        }
        var index: [String: DurationProfile] = [:]
        for row in rows {
            index[row["product_normalized"] as String] = DurationProfile(
                onset: range(row, "onset"), comeup: range(row, "comeup"),
                peak: range(row, "peak"), offset: range(row, "offset"),
                afterglow: range(row, "afterglow"), total: range(row, "total"),
            )
        }
        return index
    }

    /// `SELECT *` because a DB built before `absorption_half_life_min` or
    /// `relative_bioavailability` lacks that column, and the read takes its absence as NULL
    /// rather than losing every product's release.
    private static func readRelease(_ db: Database) throws -> [String: ProductRelease] {
        let rows = try Row.fetchAll(db, sql: """
        SELECT *
          FROM product_release
         ORDER BY product_normalized, input_index
        """)
        var inputs: [String: [ProductRelease.Input]] = [:]
        var bioavailability: [String: Double] = [:]
        for row in rows {
            let kind: ProductRelease.Input.Kind
            switch row["kind"] as String {
            case "zero_order":
                guard let minutes = row["duration_min"] as Double?, minutes > 0 else { continue }
                kind = .zeroOrder(minutes: minutes)
            default:
                if let minutes = row["absorption_half_life_min"] as Double?, minutes > 0 {
                    kind = .firstOrderHalfLife(minutes: minutes)
                } else {
                    kind = .firstOrder(timeToPeakMinutes: row["tmax_min"] as Double?)
                }
            }
            let product = row["product_normalized"] as String
            inputs[product, default: []].append(ProductRelease.Input(
                fraction: row["fraction"] as Double,
                lagMinutes: row["lag_min"] as Double? ?? 0,
                kind: kind,
            ))
            if let value = row["relative_bioavailability"] as Double?, value > 0 {
                bioavailability[product] = value
            }
        }
        return Dictionary(uniqueKeysWithValues: inputs.map { product, inputs in
            (product, ProductRelease(inputs: inputs, relativeBioavailability: bioavailability[product] ?? 1))
        })
    }

    private static func readEsterPK(_ db: Database) throws -> [String: EsterPKRecord] {
        let rows = try Row.fetchAll(db, sql: """
        SELECT ester_id, analyte, parent, parent_uid, ester_label,
               modelable, d, k1, k2, k3, confidence, provenance, routes, caution
          FROM ester_pk
        """)
        var index: [String: EsterPKRecord] = [:]
        for row in rows {
            let routes = ((try? JSONDecoder().decode(
                [String].self,
                from: Data((row["routes"] as String).utf8),
            )) ?? ["IM"])
            // A catalog-only ester (modelable=0) carries NULL rates — loggable,
            // but the tool draws no curve for it.
            let params: PKModel.DepotParameters? = if (row["modelable"] as Int) != 0,
                                                      let d = row["d"] as Double?, let k1 = row["k1"] as Double?,
                                                      let k2 = row["k2"] as Double?, let k3 = row["k3"] as Double? {
                PKModel.DepotParameters(d: d, k1: k1, k2: k2, k3: k3)
            } else {
                nil
            }
            index[row["ester_id"] as String] = EsterPKRecord(
                esterID: row["ester_id"] as String,
                analyte: row["analyte"] as String,
                parent: row["parent"] as String,
                parentUID: row["parent_uid"] as String?,
                label: row["ester_label"] as String,
                parameters: params,
                confidence: row["confidence"] as String,
                provenance: row["provenance"] as String,
                routes: routes,
                caution: row["caution"] as String?,
            )
        }
        return index
    }
}
