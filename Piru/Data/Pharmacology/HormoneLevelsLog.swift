import Foundation

/// Reads the dose log for the depot-ester curves. ``injections(from:analyte:volumeConcentrationMgPerML:)``
/// and ``dominantEsterID(from:analyte:)`` feed the prediction Tool, which collapses
/// the log to one dominant ester; ``grouped(from:analyte:volumeConcentrationMgPerML:)``
/// feeds the Hormone Levels insight, which keeps each ester distinct: a valerate →
/// cypionate switch, or a mix of two esters at different concentrations, is grouped by
/// the ester named on each dose's `saltForm` so the serum total can sum each ester's
/// own depot curve instead of flattening everything to one shape.
enum HormoneLevelsLog {
    /// The log grouped by resolved ester for one analyte.
    struct Grouped {
        /// One entry per **modelable** ester the user logged, each carrying that
        /// ester's own doses in mass (mg). The summed serum curve is built from these.
        var esterGroups: [(ester: EsterPKRecord, injections: [(date: Date, doseMg: Double)])] = []
        /// Doses of a catalog-only ester (no validated curve, e.g. Undecylate):
        /// drawn as a labeled marker, never a fabricated curve.
        var catalogOnlyMarkers: [(ester: EsterPKRecord, date: Date)] = []
        /// Injections logged in mL that await a vial strength before they can join.
        var volumeLoggedCount = 0

        /// Whether any modelable ester has a dose to draw.
        var hasModelableInjections: Bool {
            esterGroups.contains { !$0.injections.isEmpty }
        }

        /// Every modelable injection, flattened — the calibration set and the log-only
        /// span both read the whole history regardless of which ester each dose was.
        var allInjections: [(date: Date, doseMg: Double)] {
            esterGroups.flatMap(\.injections).sorted { $0.date < $1.date }
        }
    }

    /// One IM/SC dose of a hormone family, as the grouping reads it: the log is
    /// walked once for these, and every analyte then groups the few doses it finds.
    struct InjectedDose {
        /// The PSID family of the dose's substance.
        let uid: String
        /// The ester the dose names: its `saltForm`, or for a dose logged before
        /// esters moved there the one its substance string names ("Estradiol Enanthate").
        let label: String?
        let quantity: DoseQuantity?
        let date: Date
    }

    /// The PSID families of every analyte's modelable esters: the substances whose
    /// IM/SC doses the curves read.
    private static var injectableFamilyUIDs: Set<String> {
        let store = SubstanceStore.shared
        return Set(Analyte.allCases.flatMap { store.estersForAnalyte($0.key).compactMap(\.parentUID) })
    }

    /// Whether the log holds any injectable hormone dose at all — a cheap gate for
    /// whether to show the Hormone Levels card, without building every curve. True for
    /// any IM/SC dose in an analyte family that ships ester data (even an mL-only dose
    /// still awaiting a vial strength). Requires ``SubstanceStore`` loaded.
    static func hasInjectableHormone(in entries: [DoseEntry]) -> Bool {
        let store = SubstanceStore.shared
        let familyUIDs = injectableFamilyUIDs
        guard !familyUIDs.isEmpty else { return false }
        for entry in entries {
            guard let uid = entry.substanceUID ?? store.substanceUID(forNameOrAlias: entry.substance),
                  familyUIDs.contains(uid) else { continue }
            let route = entry.route
            if route == .intramuscular || route == .subcutaneous { return true }
        }
        return false
    }

    /// Every IM/SC dose of a hormone family in `entries`, in their order.
    ///
    /// The family is tested before the route: it is a stored string and a set
    /// lookup that turn away nearly every dose of a journal, where the route is
    /// decoded on each read.
    static func injectedDoses(in entries: [DoseEntry]) -> [InjectedDose] {
        let store = SubstanceStore.shared
        let familyUIDs = injectableFamilyUIDs
        guard !familyUIDs.isEmpty else { return [] }
        var doses: [InjectedDose] = []
        for entry in entries {
            guard let uid = entry.substanceUID ?? store.substanceUID(forNameOrAlias: entry.substance),
                  familyUIDs.contains(uid) else { continue }
            let route = entry.route
            guard route == .intramuscular || route == .subcutaneous else { continue }
            doses.append(InjectedDose(
                uid: uid,
                label: entry.saltForm ?? store.saltForm(forNameOrAlias: entry.substance),
                quantity: entry.quantity,
                date: entry.timestamp,
            ))
        }
        return doses
    }

    /// The grouping of each analyte that ships ester data, from one walk of `entries`.
    /// `volumeConcentrationMgPerML` answers the vial strength set for an analyte.
    static func groupedByAnalyte(
        from entries: [DoseEntry],
        volumeConcentrationMgPerML: (Analyte) -> Double?,
    ) -> [(analyte: Analyte, grouped: Grouped)] {
        let withEsterData = SubstanceStore.shared.analytesWithEsterData()
        let doses = injectedDoses(in: entries)
        return Analyte.allCases.filter { withEsterData.contains($0.key) }.map { analyte in
            (analyte, grouped(doses: doses, analyte: analyte, volumeConcentrationMgPerML: volumeConcentrationMgPerML(analyte)))
        }
    }

    /// Bucket the log's qualifying IM/SC doses for `analyte` by their own ester. A dose
    /// that names no ester falls back to the analyte's default (the ester the user logs
    /// most, else the first modelable one) — the same default the Tool opens on.
    static func grouped(
        from entries: [DoseEntry],
        analyte: Analyte,
        volumeConcentrationMgPerML: Double?,
    ) -> Grouped {
        grouped(doses: injectedDoses(in: entries), analyte: analyte, volumeConcentrationMgPerML: volumeConcentrationMgPerML)
    }

    /// ``grouped(from:analyte:volumeConcentrationMgPerML:)`` over doses already read
    /// off the log (``injectedDoses(in:)``).
    static func grouped(
        doses: [InjectedDose],
        analyte: Analyte,
        volumeConcentrationMgPerML: Double?,
    ) -> Grouped {
        let store = SubstanceStore.shared
        let modelable = store.estersForAnalyte(analyte.key) // modelable only, ester-id-ordered
        let familyUIDs = Set(modelable.compactMap(\.parentUID))
        var result = Grouped()
        guard !familyUIDs.isEmpty else { return result }

        let defaultEsterID = dominantEsterID(among: doses, esters: modelable)
            ?? modelable.first?.esterID

        var buckets: [String: [(date: Date, doseMg: Double)]] = [:]
        var markers: [(ester: EsterPKRecord, date: Date)] = []

        for dose in doses where familyUIDs.contains(dose.uid) {
            // Resolve this dose's ester from the one it names, falling back to the
            // analyte default.
            let record: EsterPKRecord? = if let label = dose.label,
                                            let match = store.esters(forParentUID: dose.uid).first(where: { $0.label == label }) {
                match
            } else {
                defaultEsterID.flatMap { store.esterPK(forEsterID: $0) }
            }

            let mass = doseMassMg(dose.quantity, volumeConcentrationMgPerML: volumeConcentrationMgPerML)
            if mass.isVolumeUnit { result.volumeLoggedCount += 1 }
            guard let record else { continue }
            if record.isModelable {
                guard let mg = mass.mg else { continue }
                buckets[record.esterID, default: []].append((dose.date, mg))
            } else {
                markers.append((ester: record, date: dose.date))
            }
        }

        result.esterGroups = buckets
            .sorted { $0.key < $1.key }
            .compactMap { id, injections in
                store.esterPK(forEsterID: id).map { (ester: $0, injections: injections.sorted { $0.date < $1.date }) }
            }
        result.catalogOnlyMarkers = markers.sorted { $0.date < $1.date }
        return result
    }

    /// What the dose log holds for an analyte: the injections the curve can use, how
    /// many more were logged in mL and await a vial concentration, and the
    /// concentration the user most recently logged a volumetric dose at.
    struct LogInjections {
        var injections: [(date: Date, doseMg: Double)] = []
        var volumeLoggedCount = 0
        var latestLoggedConcentration: Double?
    }

    /// Pull qualifying injections from the dose log for an analyte: IM/SC route and a
    /// substance in the analyte's PSID family. A dose in mg (or µg) joins as is; a
    /// dose logged in mL joins at `volumeConcentrationMgPerML`, and is only counted
    /// while that is unset.
    static func injections(
        from entries: [DoseEntry],
        analyte: Analyte,
        volumeConcentrationMgPerML: Double? = nil,
    ) -> LogInjections {
        let store = SubstanceStore.shared
        let familyUIDs = Set(store.estersForAnalyte(analyte.key).compactMap(\.parentUID))
        guard !familyUIDs.isEmpty else { return LogInjections() }
        var log = LogInjections()
        for entry in entries {
            guard let uid = entry.substanceUID ?? store.substanceUID(forNameOrAlias: entry.substance),
                  familyUIDs.contains(uid) else { continue }
            let route = entry.route
            guard route == .intramuscular || route == .subcutaneous else { continue }
            // A dose logged by volume × concentration keeps its mass in `amount`;
            // its concentration is the best default for the mL-only doses.
            if entry.volumeML != nil, let concentration = entry.abv, concentration > 0 {
                log.latestLoggedConcentration = concentration
            }
            let mass = doseMassMg(entry.quantity, volumeConcentrationMgPerML: volumeConcentrationMgPerML)
            if mass.isVolumeUnit { log.volumeLoggedCount += 1 }
            guard let mg = mass.mg else { continue }
            log.injections.append((entry.timestamp, mg))
        }
        return log
    }

    /// The injectable mass one logged dose contributes (canonical mg), and whether it
    /// was logged in a volume unit. A dose in µg/mg/g converts to mg; a dose
    /// in mL joins at `volumeConcentrationMgPerML` (its `mg` is `nil` until a vial
    /// strength is known, but it is still counted as volume-logged). Anything else
    /// (a non-mass, non-volume unit, or a dose of unknown amount) contributes nothing.
    static func doseMassMg(
        _ quantity: DoseQuantity?, volumeConcentrationMgPerML: Double?,
    ) -> (mg: Double?, isVolumeUnit: Bool) {
        switch quantity {
        case let .mass(mass)?:
            let mg = mass.value(in: .milligrams)
            return (mg > 0 ? mg : nil, false)
        case let .volume(volume)?:
            guard let concentration = volumeConcentrationMgPerML, concentration > 0 else { return (nil, true) }
            let mg = volume.converted(to: .milliliters).value * concentration
            return (mg > 0 ? mg : nil, true)
        case .count?, nil:
            return (nil, false)
        }
    }

    /// The modelable ester the user logs most for `analyte`, from the ester named on
    /// their qualifying doses' `saltForm` — the log-first default ester. `nil` when
    /// no logged dose names a modelable ester (→ fall back to the first ester).
    static func dominantEsterID(from entries: [DoseEntry], analyte: Analyte) -> String? {
        dominantEsterID(among: injectedDoses(in: entries), esters: SubstanceStore.shared.estersForAnalyte(analyte.key))
    }

    /// The ester of `esters` that the most `doses` name. A dose of another family
    /// names none of them.
    private static func dominantEsterID(among doses: [InjectedDose], esters: [EsterPKRecord]) -> String? {
        var counts: [String: Int] = [:] // esterID → times logged
        for dose in doses {
            guard let label = dose.label,
                  let esterID = esters.first(where: { $0.label == label && $0.parentUID == dose.uid })?.esterID else { continue }
            counts[esterID, default: 0] += 1
        }
        // Most-logged wins; ties break on esterID for a stable default.
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.first?.key
    }

    /// The median gap between consecutive injection dates, in days — the cycle a
    /// chart projects past the last dose. `dates` must be sorted ascending; `nil`
    /// with fewer than two distinct dates.
    static func medianIntervalDays(_ dates: [Date]) -> Double? {
        guard dates.count >= 2 else { return nil }
        let gaps = zip(dates.dropFirst(), dates).map { $0.timeIntervalSince($1) / PKModel.secondsPerDay }
            .filter { $0 > 0 }.sorted()
        guard !gaps.isEmpty else { return nil }
        return gaps[gaps.count / 2]
    }
}
