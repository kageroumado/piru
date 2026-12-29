import SwiftData
import SwiftUI

/// Owns the Usage screen's derived state.
///
/// Two stages, split by what each one is allowed to touch:
///
/// 1. **On the main actor** — walk the `@Query` results once and reduce every
///    `DoseEntry` to a `Sendable` ``UsageEntrySnapshot``. This is where the
///    `SubstanceLibrary` lookups happen (category, dose ladder), because both
///    the façade and the `@Model` accessors are main-isolated. It's bounded by
///    the number of *distinct* substances, not entries — the per-substance
///    resolution is memoized in ``resolve(entries:)``.
/// 2. **Off the main actor** — ``UsageAnalytics/compute(entries:substances:range:calendar:now:)``
///    does the heavy part: heatmap cells, rolling windows over every bucket,
///    the O(days × k²) co-occurrence pass, periodicity. On a multi-year history
///    that is far too much to do inside `body`.
///
/// Both stages are memoized. Stage 1 re-runs only when the entries' content
/// fingerprint changes; stage 2 only when the fingerprint, the selected range,
/// the substance filter, the left-out classes or the shown sections change.
/// Scrolling recomputes nothing.
@Observable
@MainActor
final class UsageAnalyticsModel {
    /// The finished aggregation, or `nil` before the first pass completes.
    private(set) var result: UsageAnalyticsResult?
    /// The statistics of the shown sections that read the journal index,
    /// published with ``result``.
    private(set) var insights = UsageInsights()
    /// `true` while a recompute is in flight and no previous result is showing.
    private(set) var isLoading = false
    /// Lowercased substance name → assigned color.
    private(set) var colorMap: [String: Color] = [:]

    /// Every substance seen across all logged entries — the full list, unaffected
    /// by the active substance filter — so the toolbar filter menu can always
    /// offer every substance to re-add.
    var allSubstances: [UsageSubstanceRef] {
        journal.substances
    }

    /// Stage-1 output, kept so a range change doesn't re-walk SwiftData.
    private var journal = UsageJournalSnapshot()

    /// Each dose's substance row on this screen, by the dose's id.
    var rowIndices: [UUID: Int] {
        var rows: [UUID: Int] = [:]
        rows.reserveCapacity(journal.entries.count)
        for entry in journal.entries {
            if let id = entry.entryID { rows[id] = entry.substanceIndex }
        }
        return rows
    }
    /// The journal's first entry, whatever the substance filter narrows to.
    private var journalStart: Date?
    private var snapshotFingerprint: Int?
    private var resultKey: Int?

    // MARK: - Refresh

    /// Recompute if the entries or the range changed. Safe (and cheap) to call
    /// on every `task(id:)` fire.
    ///
    /// `leftOut` is the classes Usage counts nowhere: the heatmap and the hour
    /// histogram chart them only under their own category. `sections` is the
    /// sections shown: a hidden one's statistic is never computed. `context`
    /// is where the check-in notes are read from; without one there are none.
    func refresh(
        entries: [DoseEntry],
        colors: [SubstanceColor],
        range: UsageTimeRange,
        substanceFilter: Set<String> = [],
        leavingOut leftOut: Set<SubstanceCategory> = [],
        sections: Set<UsageSectionID> = Set(UsageSectionID.allCases),
        context: ModelContext? = nil,
        now: Date = .now,
    ) async {
        var fpHasher = Hasher()
        fpHasher.combine(DoseLogService.shared.shownRevision)
        fpHasher.combine(ColorsFingerprint.make(colors))
        let fingerprint = fpHasher.finalize()
        if snapshotFingerprint != fingerprint {
            colorMap = colors.colorMap
            journal = Self.resolve(entries: entries, context: context)
            journalStart = journal.entries.map(\.timestamp).min()
            snapshotFingerprint = fingerprint
        }

        var hasher = Hasher()
        hasher.combine(fingerprint)
        hasher.combine(range)
        hasher.combine(substanceFilter.sorted().joined(separator: "\u{1}"))
        hasher.combine(leftOut)
        hasher.combine(sections)
        let key = hasher.finalize()
        guard resultKey != key else { return }

        isLoading = result == nil
        // Narrow the stage-1 snapshots to the chosen substances (empty = all),
        // but always hand `compute` the FULL substance list: `result.substances`
        // is what populates the filter menu, so it must keep every substance even
        // when the charts are showing a subset.
        let allowed: Set<Int>? = substanceFilter.isEmpty ? nil
            : Set(journal.substances.enumerated().compactMap {
                substanceFilter.contains($0.element.name) ? $0.offset : nil
            })
        var payload = journal
        if let allowed {
            payload.entries = journal.entries.filter { allowed.contains($0.substanceIndex) }
        }
        let calendar = Calendar.current
        let journalStart = journalStart
        let leftOutIndices = Set(SubstanceCategory.allCases.enumerated().compactMap {
            leftOut.contains($0.element) ? $0.offset : nil
        })
        let computed = await Self.aggregate(
            payload, sections: sections, range: range, calendar: calendar,
            now: now, journalStart: journalStart, leftOut: leftOutIndices,
        )
        // The key is committed only once the result is actually published: a
        // pass cancelled mid-flight (the user flicked through ranges) must not
        // leave its key behind, or coming back to that range would short-circuit
        // to a result that never landed.
        guard !Task.isCancelled else { return }
        resultKey = key
        insights = computed.insights
        result = computed.result
        isLoading = false
    }

    /// Stage 2: the aggregation and the shown sections' statistics, off the
    /// main actor.
    @concurrent
    private nonisolated static func aggregate(
        _ journal: UsageJournalSnapshot,
        sections: Set<UsageSectionID>,
        range: UsageTimeRange,
        calendar: Calendar,
        now: Date,
        journalStart: Date?,
        leftOut: Set<Int>,
    ) async -> (result: UsageAnalyticsResult, insights: UsageInsights) {
        (
            result: UsageAnalytics.compute(
                entries: journal.entries, substances: journal.substances, range: range,
                calendar: calendar, now: now, journalStart: journalStart, leftOut: leftOut,
            ),
            insights: UsageAnalytics.insights(
                sections, journal: journal, range: range,
                calendar: calendar, now: now, journalStart: journalStart, leftOut: leftOut,
            ),
        )
    }

    // MARK: - Stage 1: SwiftData → Sendable snapshots

    /// Reduce logged doses to plain values, resolving each one's category and
    /// dose level through the ``SubstanceLibrary`` façade (never the raw store —
    /// the façade is what overlays the user's own duration/relabel edits).
    ///
    /// The library lookup is memoized per distinct substance name and the dose
    /// ladder per (name, route, salt, isomer), so a thousand caffeine doses cost
    /// one lookup.
    ///
    /// The check-in notes come from `context`, each tied to its session by the
    /// index that session's doses carry.
    static func resolve(entries: [DoseEntry], context: ModelContext? = nil) -> UsageJournalSnapshot {
        let categoryIndices = Dictionary(
            SubstanceCategory.allCases.enumerated().map { ($1, $0) },
            uniquingKeysWith: { first, _ in first },
        )
        let routeIndices = Dictionary(
            RouteOfAdministration.allCases.enumerated().map { ($1, $0) },
            uniquingKeysWith: { first, _ in first },
        )
        let otherCategoryIndex = categoryIndices[.other] ?? 0
        let supplementCategoryIndex = categoryIndices[.supplement] ?? 0

        var substanceIndices: [String: Int] = [:]
        var moleculeIndices: [String: Int] = [:]
        var substances: [UsageSubstanceRef] = []
        var resolvedSubstances: [String: Substance?] = [:]
        var titles: [TitleKey: String] = [:]
        /// A molecule's plain title by its canonical name, shared by its brand rows.
        var moleculeNames: [String: String] = [:]
        var ladders: [LadderKey: DoseLadder?] = [:]
        var sessionIndices: [PersistentIdentifier: Int] = [:]
        var labels = LabelTables()

        var snapshots: [UsageEntrySnapshot] = []
        snapshots.reserveCapacity(entries.count)

        for entry in entries {
            let key = entry.substance.lowercased()
            var substance: Substance?
            if let cached = resolvedSubstances[key] {
                substance = cached
            } else {
                substance = SubstanceLibrary.lookup(entry.substance)
                resolvedSubstances[key] = substance
            }

            // A row per dose title, so a branded med ("Concerta") is its own row.
            let titleKey = TitleKey(
                substance: key, productName: entry.productName, namesForm: entry.namesAForm,
                isomer: entry.isomer, releaseForm: entry.releaseForm, saltForm: entry.saltForm,
            )
            let title: String
            if let cached = titles[titleKey] {
                title = cached
            } else {
                title = DoseTitle.resolve(for: entry)
                titles[titleKey] = title
            }

            let categoryIndex = substance.flatMap { categoryIndices[$0.category] } ?? otherCategoryIndex
            // The molecule is the library's canonical substance, which a brand row shares.
            let canonical = substance?.name ?? entry.substance
            let moleculeKey = canonical.lowercased()
            let rowKey = title.lowercased()
            let substanceIndex: Int
            if let existing = substanceIndices[rowKey] {
                substanceIndex = existing
            } else {
                substanceIndex = substances.count
                substanceIndices[rowKey] = substanceIndex
                let moleculeName: String
                if let cached = moleculeNames[canonical] {
                    moleculeName = cached
                } else {
                    moleculeName = DoseTitle.resolve(
                        substance: canonical, productName: nil, namesForm: false,
                        isomer: nil, releaseForm: nil, saltForm: nil,
                    )
                    moleculeNames[canonical] = moleculeName
                }
                substances.append(UsageSubstanceRef(
                    name: title,
                    displayName: title,
                    categoryIndex: categoryIndex,
                    colorKey: entry.substance,
                    moleculeName: moleculeName,
                ))
            }

            let moleculeIndex: Int
            if let existing = moleculeIndices[moleculeKey] {
                moleculeIndex = existing
            } else {
                moleculeIndex = moleculeIndices.count
                moleculeIndices[moleculeKey] = moleculeIndex
            }

            let ladderKey = LadderKey(
                substance: key, route: entry.route,
                saltForm: entry.saltForm, isomer: entry.isomer, releaseForm: entry.releaseForm,
            )
            var ladder: DoseLadder?
            if let cached = ladders[ladderKey] {
                ladder = cached
            } else {
                ladder = substance?.tierLadder(
                    for: entry.route, saltForm: entry.saltForm, isomer: entry.isomer, releaseForm: entry.releaseForm,
                )
                ladders[ladderKey] = ladder
            }
            // An unknown dose is counted but has no tier and no common-dose
            // multiple — a 0 would read as the lowest tier.
            let dose = substance?.quantity(of: entry) ?? entry.quantity

            var sessionIndex: Int?
            if let session = entry.session?.persistentModelID {
                if let known = sessionIndices[session] {
                    sessionIndex = known
                } else {
                    sessionIndex = sessionIndices.count
                    sessionIndices[session] = sessionIndex
                }
            }

            snapshots.append(UsageEntrySnapshot(
                substanceIndex: substanceIndex,
                moleculeIndex: moleculeIndex,
                // A Quiet med's dose is a supplement's, as under My Meds and
                // the Journal's Supplements switch; its row keeps its class.
                categoryIndex: entry.isBackgroundMed ? supplementCategoryIndex : categoryIndex,
                routeIndex: routeIndices[entry.route] ?? 0,
                doseLevelIndex: dose.flatMap { ladder?.level(of: $0) }.map(Self.index(of:)),
                commonDoses: dose.flatMap { ladder?.commonDoses(of: $0) },
                timestamp: entry.timestamp,
                amount: dose?.value,
                unitIndex: dose.map { labels.unit(of: $0) },
                sessionIndex: sessionIndex,
                isBackground: entry.isBackgroundMed,
                context: labels.context(of: entry),
                entryID: entry.id,
            ))
        }

        return UsageJournalSnapshot(
            entries: snapshots,
            substances: substances,
            notes: context.map { notes(in: $0, sessionIndices: sessionIndices) } ?? [],
            labels: labels.tables,
        )
    }

    /// Every check-in that rated something, in a session one of the doses belongs to.
    private static func notes(in context: ModelContext, sessionIndices: [PersistentIdentifier: Int]) -> [UsageNoteSnapshot] {
        let notes = (try? context.fetch(FetchDescriptor<SessionNote>())) ?? []
        return notes.compactMap { note in
            guard !note.isDeleted, note.mood != nil || note.energy != nil || note.shulgin != nil,
                  let session = note.session, let index = sessionIndices[session.persistentModelID] else { return nil }
            return UsageNoteSnapshot(
                sessionIndex: index, timestamp: note.timestamp,
                mood: note.mood, energy: note.energy, shulgin: note.shulgin,
            )
        }
    }

    /// The label tables under construction: each distinct unit, meal, site,
    /// place and tag gets an index the first time a dose carries it.
    private struct LabelTables {
        var tables = UsageJournalLabels()
        private var units: [String: Int] = [:]
        private var meals: [String: Int] = [:]
        private var sites: [String: Int] = [:]
        private var places: [String: Int] = [:]
        private var tags: [String: Int] = [:]

        mutating func unit(of dose: DoseQuantity) -> Int {
            let symbol = dose.unitSymbol
            if let known = units[symbol] { return known }
            let milligrams = dose.milligrams.flatMap { dose.value > 0 ? $0 / dose.value : nil }
            tables.units.append(UsageUnit(symbol: symbol, milligrams: milligrams))
            units[symbol] = tables.units.count - 1
            return tables.units.count - 1
        }

        mutating func context(of entry: DoseEntry) -> UsageEntryContext {
            var context = UsageEntryContext()
            if let raw = entry.mealRaw, let meal = entry.meal {
                context.meal = Self.index(of: raw, label: meal.label, in: &meals, table: &tables.meals)
            }
            if let raw = entry.injectionSiteRaw, let site = entry.injectionSite {
                context.site = Self.index(of: raw, label: site.label, in: &sites, table: &tables.sites)
            }
            if let place = entry.locationName, !place.isEmpty {
                context.place = Self.index(of: place, label: place, in: &places, table: &tables.places)
            }
            if entry.tagsRaw != nil {
                context.tags = entry.tags.filter { !$0.isEmpty }.map { tag in
                    Self.index(of: tag.lowercased(), label: tag, in: &tags, table: &tables.tags)
                }
            }
            return context
        }

        private static func index(of key: String, label: String, in indices: inout [String: Int], table: inout [String]) -> Int {
            if let known = indices[key] { return known }
            table.append(label)
            indices[key] = table.count - 1
            return table.count - 1
        }
    }

    /// Every field ``DoseTitle/resolve(for:)`` reads, so a thousand Concerta
    /// doses resolve their title once.
    private struct TitleKey: Hashable {
        let substance: String
        let productName: String?
        let namesForm: Bool
        let isomer: String?
        let releaseForm: String?
        let saltForm: String?
    }

    /// Identity of one dose ladder: a substance's tiers for a route, narrowed to
    /// the logged salt/isomer (the salt overload matters — a magnesium glycinate
    /// dose must not be read against the default form's numbers) and release
    /// form (an extended-release product has no ladder).
    private struct LadderKey: Hashable {
        let substance: String
        let route: RouteOfAdministration
        let saltForm: String?
        let isomer: String?
        let releaseForm: String?
    }

    /// `DoseLevel` → its position in `DoseLevel.allCases`. Written out rather
    /// than derived from `allCases` so it is a compile-time total switch: a new
    /// tier would break the build here instead of silently shifting dose-level bands.
    static func index(of level: DoseLevel) -> Int {
        switch level {
        case .sub: 0
        case .threshold: 1
        case .light: 2
        case .common: 3
        case .strong: 4
        case .heavy: 5
        }
    }
}
