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
        for entry in SubstanceReadModel.zeroOrderKinetics(db: db, order: order()) {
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
        if foodEffectsCache == nil { foodEffectsCache = SubstanceReadModel.foodEffects(db: db) }
        return foodEffectsCache ?? .empty
    }

    func drugClass(forName name: String) -> CuratedDrugClass? {
        if drugClassCache == nil {
            let loaded = SubstanceReadModel.drugClasses(db: db)
            if !loaded.isEmpty { drugClassCache = loaded }
            return loaded[name.lowercased()]
        }
        return drugClassCache?[name.lowercased()]
    }

    func benzoLadderReferenceNames() -> [String] {
        if let cached = benzoLadderReferenceCache { return cached }
        let loaded = SubstanceReadModel.referenceCompounds(db: db, family: "benzodiazepine")
        if !loaded.isEmpty { benzoLadderReferenceCache = loaded }
        return loaded
    }

    func classRepresentativeClasses() -> [Int64: Set<ReceptorClasses.ReceptorClass>] {
        if let cached = classRepresentativeCache { return cached }
        let loaded = SubstanceReadModel.classRepresentatives(db: db)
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
        let loaded = SubstanceReadModel.saturableKinetics(db: db)
        saturableKineticsCache = loaded
        return loaded
    }

    func bioavailabilityByDose() -> [String: [BioavailabilityPoint]] {
        if let cached = bioavailabilityByDoseCache { return cached }
        let loaded = SubstanceReadModel.bioavailabilityByDose(db: db)
        bioavailabilityByDoseCache = loaded
        return loaded
    }
}
