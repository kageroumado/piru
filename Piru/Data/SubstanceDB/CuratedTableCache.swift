import Foundation
import GRDB

/// The small curated tables ``SubstanceStore`` reads whole and holds: equivalence converters,
/// enzyme rules, kinetics tables, interaction classes.
///
/// Most are facts of the bundled file and are read once for the life of the process. The three
/// ranked by source priority (the benzodiazepine and opioid equivalences and the zero-order
/// profiles) are dropped by ``dropSourceRanked()``, which the store calls whenever its source order
/// reloads. A ranked read takes the order as a closure, read only on a miss, so a warm hit
/// registers no observation of the store's source order.
final class CuratedTableCache {
    private let db: DatabaseQueue

    init(db: DatabaseQueue) {
        self.db = db
    }

    // MARK: - Ranked by source priority

    /// Benzodiazepine diazepam-equivalences for the converter tool.
    private var benzoEquivalenceCache: [BenzoEquivalence]?
    /// Opioid MME rows for the converter tool, invalidated with ``benzoEquivalenceCache``.
    private var opioidEquivalenceCache: [OpioidEquivalence]?
    /// `zero_order_kinetics` in full, keyed by canonical name and alias. Source-derived (both the
    /// row and the bioavailability it is paired with resolve by source priority).
    private var zeroOrderKineticsCache: [String: ZeroOrderProfile]?

    /// Drops every table ranked by source priority.
    func dropSourceRanked() {
        benzoEquivalenceCache = nil
        opioidEquivalenceCache = nil
        zeroOrderKineticsCache = nil
    }

    /// See ``SubstanceStore/benzoEquivalences()``.
    func benzoEquivalences(order: () -> [String]) -> [BenzoEquivalence] {
        if let cached = benzoEquivalenceCache { return cached }
        let order = order()
        guard !order.isEmpty else { return [] }
        let priorityCaseSQL = SubstanceReadModel.priorityCaseSQL(order)
        let enabledSourceListSQL = SubstanceReadModel.enabledSourceListSQL(order)
        let result: [BenzoEquivalence] = (try? db.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT s.canonical_name AS name, s.display_name AS display_name,
                       d.dose_mg AS dose_mg, d.equivalent_diazepam_mg AS eq_mg,
                       d.display_text AS display_text, d.citation_id AS citation_id
                  FROM (
                    SELECT de.*, ROW_NUMBER() OVER (
                        PARTITION BY de.substance_id
                        ORDER BY \(priorityCaseSQL) ASC) AS rn
                      FROM diazepam_equivalents de
                      JOIN sources src ON src.id = de.source_id
                     WHERE src.slug IN (\(enabledSourceListSQL))
                  ) d
                  JOIN substances s ON s.id = d.substance_id
                 WHERE d.rn = 1
                 ORDER BY s.canonical_name COLLATE NOCASE
            """)
            return rows.map { row in
                BenzoEquivalence(
                    name: row["name"],
                    displayName: (row["display_name"] as String?) ?? row["name"],
                    equivalent: DiazepamEquivalent(
                        doseMg: row["dose_mg"],
                        equivalentDiazepamMg: row["eq_mg"],
                        displayText: row["display_text"],
                        isCited: (row["citation_id"] as Int64?) != nil,
                    ),
                )
            }
        }) ?? []
        benzoEquivalenceCache = result
        return result
    }

    /// See ``SubstanceStore/opioidEquivalences()``.
    func opioidEquivalences(order: () -> [String]) -> [OpioidEquivalence] {
        if let cached = opioidEquivalenceCache { return cached }
        let order = order()
        guard !order.isEmpty else { return [] }
        let priorityCaseSQL = SubstanceReadModel.priorityCaseSQL(order)
        let enabledSourceListSQL = SubstanceReadModel.enabledSourceListSQL(order)
        let result: [OpioidEquivalence] = (try? db.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT s.canonical_name AS name, s.display_name AS display_name,
                       o.mme_per_mg AS mme_per_mg, o.convertibility AS convertibility
                  FROM (
                    SELECT om.*, ROW_NUMBER() OVER (
                        PARTITION BY om.substance_id
                        ORDER BY \(priorityCaseSQL) ASC) AS rn
                      FROM opioid_mme om
                      JOIN sources src ON src.id = om.source_id
                     WHERE src.slug IN (\(enabledSourceListSQL))
                  ) o
                  JOIN substances s ON s.id = o.substance_id
                 WHERE o.rn = 1
                 ORDER BY o.rank ASC
            """)
            return rows.compactMap { row -> OpioidEquivalence? in
                guard let raw: String = row["convertibility"],
                      let convertibility = OpioidEquivalence.Convertibility(rawValue: raw)
                else { return nil }
                let name: String = row["name"]
                return OpioidEquivalence(
                    // Lowercased so the identity the converter's picker persists is stable
                    // against a canonical-name recapitalization in the data.
                    name: name.lowercased(),
                    displayName: (row["display_name"] as String?) ?? name,
                    convertibility: convertibility,
                    // Read the factor only for a linear row, so a stray number on an
                    // un-convertible one can never reach the converter's arithmetic.
                    mmePerMg: convertibility == .linear ? row["mme_per_mg"] : nil,
                )
            }
        }) ?? []
        opioidEquivalenceCache = result
        return result
    }

    /// See ``SubstanceStore/zeroOrderProfiles()``. `bioavailability` answers a canonical name's
    /// resolved bioavailability fraction.
    func zeroOrderProfiles(order: () -> [String], bioavailability: (String) -> Double?) -> [String: ZeroOrderProfile] {
        if let cached = zeroOrderKineticsCache { return cached }
        var out: [String: ZeroOrderProfile] = [:]
        for entry in Self.zeroOrderKinetics(db: db, order: order()) {
            let profile = ZeroOrderProfile(
                row: entry.row,
                bioavailability: bioavailability(entry.canonicalName) ?? 1,
            )
            for key in entry.lookupKeys {
                out[key] = profile
            }
        }
        zeroOrderKineticsCache = out
        return out
    }

    // MARK: - Facts of the file

    /// `class_representatives` in full: substance id → the tolerance classes it stands in for.
    private var classRepresentativeCache: [Int64: Set<ReceptorClasses.ReceptorClass>]?
    /// `substances.drug_class` for every substance carrying one.
    private var drugClassCache: [String: CuratedDrugClass]?
    /// The benzodiazepine duration ladder's rungs, in curated order. An empty result is not
    /// held, since a ladder with no reference compounds is six facts missing rather than a ladder.
    private var benzoLadderReferenceCache: [String]?
    /// `substance_interaction_classes` expanded across every alias, and the per-category fallbacks.
    private var interactionClassCache: [String: [DrugClass]]?
    private var categoryInteractionClassCache: [String: DrugClass]?
    /// `enzyme_modulators`, `combination_metabolites` and the tag-derived enzyme interactions.
    private var enzymeModulatorCache: [MetabolicModulation.Modulator]?
    private var combinationMetaboliteCache: [CombinationMetabolite.Definition]?
    private var tagEnzymeInteractionCache: [String: [String: TagEnzymeInteraction]]?
    /// Lowercased canonical names of substances carrying an active metabolite.
    private var activeMetaboliteNamesCache: Set<String>?
    /// `food_effects` in full.
    private var foodEffectsCache: FoodEffectTable?
    /// `saturable_kinetics` in full.
    private var saturableKineticsCache: [SaturableKineticsRow]?
    /// `bioavailability_by_dose` in full, keyed by lowercased canonical name.
    private var bioavailabilityByDoseCache: [String: [BioavailabilityPoint]]?

    func enzymeModulators() -> [MetabolicModulation.Modulator] {
        if let cached = enzymeModulatorCache { return cached }
        let loaded = SubstanceReadModel.enzymeModulators(db: db)
        enzymeModulatorCache = loaded
        return loaded
    }

    func tagEnzymeInteractions() -> [String: [String: TagEnzymeInteraction]] {
        if let cached = tagEnzymeInteractionCache { return cached }
        let loaded = SubstanceReadModel.tagEnzymeInteractions(db: db)
        tagEnzymeInteractionCache = loaded
        return loaded
    }

    func combinationMetabolites() -> [CombinationMetabolite.Definition] {
        if let cached = combinationMetaboliteCache { return cached }
        let loaded = SubstanceReadModel.combinationMetabolites(db: db)
        combinationMetaboliteCache = loaded
        return loaded
    }

    func hasActiveMetabolite(_ canonicalName: String) -> Bool {
        if activeMetaboliteNamesCache == nil {
            let names: Set<String> = (try? db.read { db in
                let rows = try String.fetchAll(db, sql: """
                    SELECT DISTINCT lower(s.canonical_name)
                      FROM metabolism m
                      JOIN substances s ON s.id = m.substance_id
                     WHERE m.metabolite_active = 1
                """)
                return Set(rows)
            }) ?? []
            activeMetaboliteNamesCache = names
        }
        return activeMetaboliteNamesCache?.contains(canonicalName.lowercased()) == true
    }

    func foodEffects() -> FoodEffectTable {
        if foodEffectsCache == nil { foodEffectsCache = Self.foodEffects(db: db) }
        return foodEffectsCache ?? .empty
    }

    func drugClass(forName name: String) -> CuratedDrugClass? {
        if drugClassCache == nil {
            let loaded = Self.drugClasses(db: db)
            if !loaded.isEmpty { drugClassCache = loaded }
            return loaded[name.lowercased()]
        }
        return drugClassCache?[name.lowercased()]
    }

    func benzoLadderReferenceNames() -> [String] {
        if let cached = benzoLadderReferenceCache { return cached }
        let loaded = Self.referenceCompounds(db: db, family: "benzodiazepine")
        if !loaded.isEmpty { benzoLadderReferenceCache = loaded }
        return loaded
    }

    func classRepresentativeClasses() -> [Int64: Set<ReceptorClasses.ReceptorClass>] {
        if let cached = classRepresentativeCache { return cached }
        let loaded = Self.classRepresentatives(db: db)
        classRepresentativeCache = loaded
        return loaded
    }

    /// An empty result is not held: see ``SubstanceStore/interactionClasses()``.
    func interactionClasses(reader: () -> SubstanceReadModel) -> [String: [DrugClass]] {
        if let cached = interactionClassCache { return cached }
        let loaded = reader().substanceInteractionClasses()
        if !loaded.isEmpty { interactionClassCache = loaded }
        return loaded
    }

    /// An empty result is not held, for the same reason as ``interactionClasses(reader:)``.
    func categoryInteractionClasses(reader: () -> SubstanceReadModel) -> [String: DrugClass] {
        if let cached = categoryInteractionClassCache { return cached }
        let loaded = reader().categoryInteractionClasses()
        if !loaded.isEmpty { categoryInteractionClassCache = loaded }
        return loaded
    }

    func saturableKinetics() -> [SaturableKineticsRow] {
        if let cached = saturableKineticsCache { return cached }
        let loaded = Self.saturableKinetics(db: db)
        saturableKineticsCache = loaded
        return loaded
    }

    func bioavailabilityByDose() -> [String: [BioavailabilityPoint]] {
        if let cached = bioavailabilityByDoseCache { return cached }
        let loaded = Self.bioavailabilityByDose(db: db)
        bioavailabilityByDoseCache = loaded
        return loaded
    }
}

// MARK: - Table reads

extension CuratedTableCache {
    /// The tolerance mechanism classes each representative substance stands in for, keyed by substance
    /// id — the whole `class_representatives` table in one read. `nonisolated static` so the off-main
    /// batch resolve can run it once per recompute on the batch connection.
    nonisolated static func classRepresentatives(db queue: DatabaseQueue) -> [Int64: Set<ReceptorClasses.ReceptorClass>] {
        let rows = (try? queue.read { db in
            try Row.fetchAll(db, sql: "SELECT receptor_class, substance_id FROM class_representatives")
        }) ?? []
        var out: [Int64: Set<ReceptorClasses.ReceptorClass>] = [:]
        for row in rows {
            guard let raw: String = row["receptor_class"],
                  let cls = ReceptorClasses.ReceptorClass(rawValue: raw),
                  let id: Int64 = row["substance_id"] else { continue }
            out[id, default: []].insert(cls)
        }
        return out
    }

    /// `substances.drug_class` for every substance that carries one, keyed by lowercased canonical
    /// name — the normalized antidepressant-subclass axis, a few dozen rows.
    nonisolated static func drugClasses(db queue: DatabaseQueue) -> [String: CuratedDrugClass] {
        let rows = (try? queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT canonical_name, drug_class, drug_class_ambiguous
                  FROM substances WHERE drug_class IS NOT NULL
            """)
        }) ?? []
        return rows.reduce(into: [:]) { out, row in
            guard let name: String = row["canonical_name"], let value: String = row["drug_class"]
            else { return }
            out[name.lowercased()] = CuratedDrugClass(
                value: value,
                isContested: (row["drug_class_ambiguous"] as Int?) == 1,
            )
        }
    }

    /// The recognizable names one comparison family is drawn against, most prominent first.
    nonisolated static func referenceCompounds(db queue: DatabaseQueue, family: String) -> [String] {
        (try? queue.read { db in
            try String.fetchAll(db, sql: """
                SELECT s.canonical_name
                  FROM class_reference_compounds r
                  JOIN substances s ON s.id = r.substance_id
                 WHERE r.family = ?
                 ORDER BY r.rank
            """, arguments: [family])
        }) ?? []
    }

    /// The whole `saturable_kinetics` table in curated display order — every substance whose
    /// dose→exposure relationship is not proportional, with the Michaelis-Menten constants for the
    /// ones that have clean human values and nothing but a mechanism for the ones that do not.
    nonisolated static func saturableKinetics(db queue: DatabaseQueue) -> [SaturableKineticsRow] {
        let rows = (try? queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT s.canonical_name AS name, k.mechanism, k.confidence, k.km_mg_per_l,
                       k.vmax, k.vmax_basis, k.vd_l_per_kg, k.ka_per_min,
                       k.half_life_min, k.citation_text
                  FROM saturable_kinetics k
                  JOIN substances s ON s.id = k.substance_id
                 ORDER BY k.rank ASC
            """)
        }) ?? []
        return rows.compactMap { row in
            guard let name: String = row["name"], let mechanism: String = row["mechanism"],
                  let confidence: String = row["confidence"], let citation: String = row["citation_text"]
            else { return nil }
            return SaturableKineticsRow(
                substanceName: name,
                mechanism: mechanism,
                confidence: confidence,
                kmMgPerL: row["km_mg_per_l"],
                vmax: row["vmax"],
                vmaxBasis: row["vmax_basis"],
                vdLPerKg: row["vd_l_per_kg"],
                kaPerMin: row["ka_per_min"],
                halfLifeMinutes: row["half_life_min"],
                citation: citation,
            )
        }
    }

    /// Every `bioavailability_by_dose` series, keyed by lowercased canonical name, each ascending by
    /// dose — the ingester refuses a series that is not, so a consumer may interpolate between
    /// neighbouring points without re-sorting.
    nonisolated static func bioavailabilityByDose(db queue: DatabaseQueue) -> [String: [BioavailabilityPoint]] {
        let rows = (try? queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT s.canonical_name AS name, b.dose_mg, b.dose_basis, b.bioavailability_pct,
                       b.citation_text
                  FROM bioavailability_by_dose b
                  JOIN substances s ON s.id = b.substance_id
                 ORDER BY s.canonical_name COLLATE NOCASE, b.dose_mg ASC
            """)
        }) ?? []
        var out: [String: [BioavailabilityPoint]] = [:]
        for row in rows {
            guard let name: String = row["name"], let dose: Double = row["dose_mg"],
                  let basis: String = row["dose_basis"], let pct: Double = row["bioavailability_pct"],
                  let citation: String = row["citation_text"] else { continue }
            out[name.lowercased(), default: []].append(
                BioavailabilityPoint(
                    doseMg: dose, basis: basis, bioavailabilityPct: pct, citation: citation,
                ),
            )
        }
        return out
    }

    /// The whole `food_effects` table. Curated from a single source, so no priority resolution.
    nonisolated static func foodEffects(db queue: DatabaseQueue) -> FoodEffectTable {
        let (rows, aliasRows): ([Row], [Row]) = (try? queue.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT f.substance_id AS sid, s.canonical_name AS name, f.product,
                       f.tmax_delay_min
                  FROM food_effects f
                  LEFT JOIN substances s ON s.id = f.substance_id
            """)
            let aliasRows = try Row.fetchAll(db, sql: """
                SELECT a.substance_id AS sid, a.alias
                  FROM aliases a
                 WHERE a.substance_id IN (SELECT substance_id FROM food_effects WHERE product IS NULL)
            """)
            return (rows, aliasRows)
        }) ?? ([], [])

        var aliases: [Int64: [String]] = [:]
        for row in aliasRows {
            guard let sid: Int64 = row["sid"], let alias: String = row["alias"] else { continue }
            aliases[sid, default: []].append(alias)
        }
        var bySubstance: [String: FoodEffect] = [:]
        var byProduct: [String: FoodEffect] = [:]
        var generic: FoodEffect?
        for row in rows {
            guard let delay: Double = row["tmax_delay_min"], delay >= 0 else { continue }
            let sid: Int64? = row["sid"]
            let effect = FoodEffect(
                tmaxDelayMinutes: delay,
                isGeneric: sid == nil,
            )
            guard let sid, let name: String = row["name"] else {
                generic = effect
                continue
            }
            if let product: String = row["product"] {
                byProduct[product.lowercased()] = effect
                continue
            }
            for key in ([name] + (aliases[sid] ?? [])).map({ $0.lowercased() }) {
                bySubstance[key] = effect
            }
        }
        return FoodEffectTable(bySubstance: bySubstance, byProduct: byProduct, generic: generic)
    }

    /// The whole `zero_order_kinetics` table, as canonical name → the substance's saturable
    /// elimination parameters. Carries no bioavailability: F is the same quantity `pk_routes`
    /// already holds, and the caller pairs each row with the one
    /// ``PharmacologyParameters/bioavailabilityFraction`` resolved, so the timeline and the
    /// occupancy math can never read two different answers to it.
    nonisolated static func zeroOrderKinetics(db queue: DatabaseQueue, order: [String]) -> [ZeroOrderEntry] {
        let enabled = SourcePrioritySQL.enabledList(order)
        let priority = SourcePrioritySQL.priorityCase(order)
        let (rows, aliasRows): ([Row], [Row]) = (try? queue.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT z.substance_id AS sid, s.canonical_name AS name, z.vmax_mg_per_min,
                       z.vmax_reference_weight_kg, z.ka_per_min
                  FROM (
                    SELECT zo.*, ROW_NUMBER() OVER (
                        PARTITION BY zo.substance_id
                        ORDER BY \(priority) ASC) AS rn
                      FROM zero_order_kinetics zo
                      JOIN sources src ON src.id = zo.source_id
                     WHERE src.slug IN (\(enabled))
                  ) z
                  JOIN substances s ON s.id = z.substance_id
                 WHERE z.rn = 1
            """)
            let aliasRows = try Row.fetchAll(db, sql: """
                SELECT a.substance_id AS sid, a.alias
                  FROM aliases a
                 WHERE a.substance_id IN (SELECT substance_id FROM zero_order_kinetics)
            """)
            return (rows, aliasRows)
        }) ?? ([], [])

        var aliases: [Int64: [String]] = [:]
        for row in aliasRows {
            guard let sid: Int64 = row["sid"], let alias: String = row["alias"] else { continue }
            aliases[sid, default: []].append(alias)
        }
        return rows.compactMap { row in
            guard let sid: Int64 = row["sid"], let name: String = row["name"],
                  let vmax: Double = row["vmax_mg_per_min"], vmax > 0,
                  let referenceWeight: Double = row["vmax_reference_weight_kg"], referenceWeight > 0,
                  let ka: Double = row["ka_per_min"], ka > 0 else { return nil }
            return ZeroOrderEntry(
                canonicalName: name,
                lookupKeys: ([name] + (aliases[sid] ?? [])).map { $0.lowercased() },
                row: ZeroOrderRow(vmaxMgPerMin: vmax, referenceWeightKg: referenceWeight, kaPerMin: ka),
            )
        }
    }
}
