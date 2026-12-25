import Foundation

/// Settings ▸ Journal ▸ Hidden Classes: whole substance classes kept out of
/// the Journal's history (Days, Timeline, Grouped, the pushed timeline screen,
/// and Jump to Date). The entries stay recorded — Search, Insights, My Meds,
/// Active Now and exports read the full log, though Insights ▸ Usage never
/// counts supplements or a Quiet med's doses, and leaves hidden meds out of
/// its counts. A Quiet med is grouped under Supplements in My Meds, so the
/// Supplements switch also hides the doses logged from one, whatever their
/// class. The rule follows the dose, not the med: it is the dose's own
/// ``DoseEntry/isBackgroundMed``, stamped when it was logged, the same flag
/// the curves read. A med made Quiet later leaves its earlier doses showing,
/// and a med made not Quiet leaves its earlier doses hidden.
enum JournalVisibility {
    static let suite = AppIdentity.appGroup
    static let hidesSupplementsKey = "journalHidesSupplements"
    static let hidesMedsKey = "journalHidesMeds"

    /// The Library families each switch covers, by ``LibraryFamily/id``. Read
    /// from the taxonomy so a class that moves between families moves here too.
    private static let supplementFamilies: Set<String> = ["supplement"]
    private static let medFamilies: Set<String> = ["peptide", "mind", "pharmaceutical", "other"]

    static func hiddenCategories(supplements: Bool, meds: Bool) -> Set<SubstanceCategory> {
        var families = Set<String>()
        if supplements { families.formUnion(supplementFamilies) }
        if meds { families.formUnion(medFamilies) }
        guard !families.isEmpty else { return [] }
        return Set(LibraryFamily.all.filter { families.contains($0.id) }.flatMap(\.categories))
    }

    /// The classes Insights ▸ Usage and its card count nowhere: Supplements,
    /// whatever the switch says, and the med classes while the Journal hides
    /// them. Usage's Activity still charts each under its own pill.
    static func leftOutOfUsage(hidingMeds: Bool) -> Set<SubstanceCategory> {
        hiddenCategories(supplements: true, meds: hidingMeds)
    }

    /// Whether `entry`, in `category`, is kept out of the Journal. `.supplement`
    /// is in `hidden` exactly when the Supplements switch is on, and a dose
    /// logged from a Quiet med counts as a supplement there.
    static func hides(_ entry: DoseEntry, category: SubstanceCategory, hiding hidden: Set<SubstanceCategory>) -> Bool {
        hidden.contains(category) || (hidden.contains(.supplement) && entry.isBackgroundMed)
    }

    /// `entries` without the hidden classes, each resolved the way the Journal
    /// resolves a category (an unknown substance is `.other`). A dict hit per
    /// distinct substance over the batch projection, so the caller awaits
    /// `SubstanceStore.shared.ensureAllLoaded()` first.
    static func visible(_ entries: [DoseEntry], hiding hidden: Set<SubstanceCategory>) -> [DoseEntry] {
        guard !hidden.isEmpty else { return entries }
        var categories: [String: SubstanceCategory] = [:]
        return entries.filter { entry in
            let category: SubstanceCategory
            if let known = categories[entry.substance] {
                category = known
            } else {
                category = SubstanceLibrary.lookup(entry.substance)?.category ?? .other
                categories[entry.substance] = category
            }
            return !hides(entry, category: category, hiding: hidden)
        }
    }
}

/// Settings ▸ Journal ▸ Timeline ▸ Hide From Timelines: specific substances
/// whose curves stay off the vertical timeline and session graphs while their
/// entries remain visible in the Journal log, Search, exports, and Insights.
enum TimelineVisibility {
    static let suite = AppIdentity.appGroup
    static let hiddenSubstancesKey = "timelineHiddenSubstances"

    /// Decodes the persisted newline-separated list into a normalized
    /// (lowercased) set of canonical substance keys. Newlines keep commas in
    /// chemical names (`2,5-DMA`, `1,4-Butanediol`) intact.
    nonisolated static func decode(_ raw: String) -> Set<String> {
        Set(
            raw.split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty },
        )
    }

    /// Encodes a set of substance keys into a stable, sorted newline-separated
    /// string for `@AppStorage` and Piru-native backups.
    nonisolated static func encode(_ keys: Set<String>) -> String {
        keys
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
            .sorted()
            .joined(separator: "\n")
    }

    /// Resolves a substance name or alias to its lowercased canonical key so
    /// aliases (`Ethanol`) and regional names (`Paracetamol`) share one key
    /// with their canonical catalog entry (`Alcohol`, `Acetaminophen`).
    @MainActor
    static func canonicalKey(for name: String) -> String {
        (SubstanceLibrary.lookup(name)?.name ?? name)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    /// Toggles `name` (normalized to its canonical key) inside `raw` and
    /// returns the updated encoded string.
    @MainActor
    static func toggling(_ name: String, in raw: String) -> String {
        let target = canonicalKey(for: name)
        guard !target.isEmpty else { return raw }
        var keys = decode(raw)
        let matching = keys.filter { $0 == target || canonicalKey(for: $0) == target }
        if matching.isEmpty {
            keys.insert(target)
        } else {
            keys.subtract(matching)
        }
        return encode(keys)
    }

    /// Whether `name` (canonical name, alias, or custom name) has its timeline
    /// curve hidden by `hidden` (the lowercased set returned by ``decode(_:)``).
    @MainActor
    static func hides(substanceName name: String, hidden: Set<String>) -> Bool {
        guard !hidden.isEmpty else { return false }
        let raw = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if hidden.contains(raw) { return true }
        if let canonical = SubstanceLibrary.lookup(name)?.name.lowercased(),
           hidden.contains(canonical) {
            return true
        }
        return false
    }

    @MainActor
    static func hides(entry: DoseEntry, hidden: Set<String>) -> Bool {
        hides(substanceName: entry.substance, hidden: hidden)
    }

    @MainActor
    static func hides(state: ActiveSubstanceState, hidden: Set<String>) -> Bool {
        guard !hidden.isEmpty else { return false }
        if hides(substanceName: state.canonicalName, hidden: hidden) { return true }
        return state.substanceName.caseInsensitiveCompare(state.canonicalName) != .orderedSame
            && hides(substanceName: state.substanceName, hidden: hidden)
    }
}
