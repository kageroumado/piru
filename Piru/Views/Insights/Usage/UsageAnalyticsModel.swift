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
///    resolution is memoized in ``UsageJournalSnapshot/resolve(entries:context:places:tags:)``.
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
            journal = UsageJournalSnapshot.resolve(entries: entries, context: context)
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
}
