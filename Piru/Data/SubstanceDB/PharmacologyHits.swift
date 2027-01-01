import Foundation

/// One `zero_order_kinetics` row: the parameters that put a substance on the dose-scaled
/// linear-decline curve instead of the fixed phase bell. Weight scaling happens at the point of use
/// (``PKModel/zeroOrderKinetics(vmaxMgPerMin:referenceWeightKg:kaPerMin:bioavailability:weightKg:)``),
/// so this stays the substance's stored answer rather than one person's.
nonisolated struct ZeroOrderRow: Equatable, Sendable {
    /// Maximal elimination rate, mg/min, at ``referenceWeightKg``.
    let vmaxMgPerMin: Double
    /// Body weight (kg) ``vmaxMgPerMin`` is anchored to.
    let referenceWeightKg: Double
    /// First-order absorption rate constant, per minute.
    let kaPerMin: Double
}

/// One zero-order substance as read from the database: its row, plus every name a logged dose could
/// carry it under (canonical name and aliases, lowercased).
nonisolated struct ZeroOrderEntry: Equatable, Sendable {
    let canonicalName: String
    let lookupKeys: [String]
    let row: ZeroOrderRow
}

/// A ``ZeroOrderRow`` paired with the substance's resolved oral bioavailability, which lives in
/// `pk_routes` rather than in the zero-order table — see ``SubstanceStore/zeroOrderProfiles()``.
nonisolated struct ZeroOrderProfile: Equatable, Sendable {
    let row: ZeroOrderRow
    /// Fraction in `(0, 1]`, from ``PharmacologyParameters/bioavailabilityFraction``.
    let bioavailability: Double
}

/// How a meal moves an oral dose's absorption: one `food_effects` row. See ``MealState``.
nonisolated struct FoodEffect: Equatable, Sendable {
    /// Fed Tmax minus fasted Tmax, minutes, for the study's full meal.
    let tmaxDelayMinutes: Double
    /// Whether this is the generic delay standing in for a substance with no row of its own.
    let isGeneric: Bool
}

/// The `food_effects` table as the store holds it, all keys lowercased: base-form rows under every
/// name a dose could carry the substance by, product rows under the product name alone (a brand is
/// an alias of more than one substance, so the substance can't be part of its key), and the generic row.
nonisolated struct FoodEffectTable: Equatable, Sendable {
    let bySubstance: [String: FoodEffect]
    let byProduct: [String: FoodEffect]
    let generic: FoodEffect?

    static let empty = FoodEffectTable(bySubstance: [:], byProduct: [:], generic: nil)
}

/// One representative-per-substance pharmacokinetic projection, built for the Pharma table tool
/// (`PharmaTableView`). Each substance contributes exactly one row — the preferred route (oral first,
/// otherwise the row carrying the most PK fields / best confidence) — so the tool renders a flat,
/// sortable spreadsheet across the whole library. `Sendable` so the resolve runs off the main actor.
///
/// Only substances that carry *some* PK signal (a half-life or any `pk_routes` field) are emitted;
/// half-life falls back to the substance's own top-level ``Substance/halfLifeMinutes`` when no
/// `pk_routes` row exists, so half-life-only substances still appear.
nonisolated struct PharmaTableRow: Identifiable {
    /// The canonical name: the row's identity and the key its receptor parameters resolve by.
    let name: String
    /// The name the table shows and sorts by, in the app's language.
    let title: String
    let category: SubstanceCategory?
    /// The substance's mechanism/class one-liner (e.g. "Selective Serotonin Reuptake Inhibitor (SSRI)"),
    /// resolved cheaply from ``MechanismOfActionDatabase`` (per-substance class template, else category
    /// fallback) on the main actor while seeding — the Pharma table's default **Mechanism** column. The
    /// richer receptor targets are layered on separately via ``PharmacologyParameters``.
    let mechanismLabel: String?
    let halfLifeMin: Double?
    let tmaxMin: Double?
    let bioavailabilityPct: Double?
    let cmaxNgPerMl: Double?
    let proteinBindingPct: Double?
    let vdLPerKg: Double?
    let clearanceMlPerMinPerKg: Double?

    var id: String {
        name
    }

    /// Whether a search for `query` finds this row, by the name it shows or its canonical one.
    func matches(_ query: String) -> Bool {
        title.localizedCaseInsensitiveContains(query) || name.localizedCaseInsensitiveContains(query)
    }

    /// True when at least one PK figure is present.
    var hasAnyPK: Bool {
        halfLifeMin != nil || tmaxMin != nil || bioavailabilityPct != nil || cmaxNgPerMl != nil
            || proteinBindingPct != nil || vdLPerKg != nil || clearanceMlPerMinPerKg != nil
    }

    /// The inclusion gate: a substance earns a row when it carries *some* PK signal **or** a resolvable
    /// mechanism/class label — the table leads with receptor/mechanism data, so a categorized drug
    /// with no PK study still belongs (its Mechanism/Targets columns carry the story).
    var hasAnyData: Bool {
        hasAnyPK || mechanismLabel != nil
    }
}

/// One per-route pharmacokinetic row joined to its source + citation.
/// Surfaced in the detail view's Pharmacokinetics disclosure.
/// Every numeric is from primary literature with explicit attribution;
/// fields are optional because most rows populate only a subset.
nonisolated struct PKRouteHit: Identifiable, Hashable {
    let id: Int64
    let route: String
    let bioavailabilityPct: Double?
    let cmaxNgPerMl: Double?
    let tmaxMin: Double?
    let halfLifeMin: Double?
    let vdLPerKg: Double?
    let clearanceMlPerMinPerKg: Double?
    let proteinBindingPct: Double?
    let doseInStudyMg: Double?
    let subjectN: Int?
    let demographics: String?
    /// Study species (`human`, `rat`, `pig`, …), lowercased, or `nil` when unstated. Drives the
    /// resolver's interspecies allometric scaling (``SubstanceStore/scaledToHuman(_:)``): a
    /// non-human row keeps its species-invariant Vd/kg but has its confidence floored and its
    /// clearance/half-life allometrically scaled to a 70 kg human when no human value exists.
    let species: String?
    let sourceSlug: String
    let doi: String?
    let pmid: Int?
    /// A citation that is a page rather than a paper: an encyclopedia article, a label.
    var url: String?
    let notes: String?
    /// Citation-verification grade for this route's values (`.unverified` when un-graded).
    var confidence: ConfidenceTier = .unverified
}

/// One `concentration_effects` row of kind `therapeutic_range`: the TDM reference range whose
/// lower bound is the concentration at which the drug acts. The tolerance resolver reads it as the
/// occupancy half-max for classes flagged
/// ``ReceptorClasses/Parameters/occupancyHalfMaxFromTherapeuticRange``.
nonisolated struct TherapeuticRangeHit: Hashable, Sendable {
    let concentrationUnit: String
    let thresholdValue: Double
    let sourceSlug: String
    let doi: String?
    let pmid: Int?
    /// A citation that is a page rather than a paper: an encyclopedia article, a label.
    var url: String?
}

/// One row from the bindings table joined to its substance + source +
/// citation. Used by advanced-search results.
nonisolated struct BindingHit: Identifiable, Hashable {
    let id: Int64
    let substanceName: String
    let target: String
    /// The receptor with every spelling and assay qualifier folded away (`bindings.target_base`,
    /// written by the pipeline's `normalize_target`): `α2δ-1 (recombinant human)`, `α2δ-1` and
    /// `alpha2delta-1 (CACNA2D1)` all read `alpha-2-delta-1`. What two rows must share to be
    /// measurements of one receptor.
    let targetBase: String?
    let action: String
    let kiNm: Double?
    let ec50Nm: Double?
    let ic50Nm: Double?
    let species: String?
    let sourceSlug: String
    let doi: String?
    let pmid: Int?
    /// A citation that is a page rather than a paper: an encyclopedia article, a label.
    var url: String?
    /// Citation-verification grade for this binding (`.unverified` when un-graded).
    var confidence: ConfidenceTier = .unverified
    /// The curated ordinal tier (1 weak … 3 primary) for a row that carries no
    /// measured value. NULL on measured rows, which rank by their own
    /// concentration through ``ReceptorStrength/tier(kiNm:ec50Nm:ic50Nm:)``.
    /// Read it only as a fallback for that call, never instead of it.
    var affinityTier: Int?
    /// The paper title from `citations.title`, when the row's citation carries one.
    var citationTitle: String?
}

/// The pharmacology / pharmacokinetics query layer: the per-substance binding,
/// PK, molar-mass, and metabolism reads. Every function here is a plain read —
/// the derivation/assembly layer (interspecies scaling, the reference-substance
/// borrow, `PharmacologyParameters` assembly, caches, and the off-main batch
/// orchestration) lives on ``SubstanceStore``, in `SubstanceStore+Pharmacology`.
