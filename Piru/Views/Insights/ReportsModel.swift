import os
import SwiftData
import SwiftUI

@Observable
@MainActor
final class ReportsModel {
    enum ExportMode: String, CaseIterable, Identifiable {
        case latest
        case byDate

        var id: Self { self }

        var displayName: LocalizedStringResource {
            switch self {
            case .latest: "Latest"
            case .byDate: "By Date"
            }
        }
    }

    // MARK: - Mode

    var mode: ExportMode = .byDate

    // MARK: - Latest mode

    var selectedSessions: Set<UUID> = []

    // MARK: - By Date mode

    var customStart: Date = Calendar.current.date(byAdding: .day, value: -30, to: DebugClock.now) ?? DebugClock.now
    var customEnd: Date = DebugClock.now

    // MARK: - Substance filter

    var substanceFilterExpanded = false
    /// Empty = all included (no filter). Non-empty = only those substances.
    var substanceFilter: Set<String> = []

    // MARK: - Export state

    var isExporting = false

    // MARK: - Derived state

    private(set) var substancesInScope: [String] = []
    private(set) var entryCountInScope = 0
    private(set) var sessionSummaries: [SessionSummary] = []
    /// Whether ``recompute(sessions:entries:)`` has run, so an empty list
    /// before the first pass is never shown as "no sessions".
    private(set) var hasComputed = false
    /// Whether Latest has been given its starting selection, the newest
    /// session, on its first pass. Set once, so clearing the selection by
    /// hand sticks.
    private var didSeedSelection = false

    struct SessionSummary: Identifiable, Equatable {
        let id: UUID
        let startDate: Date
        let timeLabel: String
        let title: String?
        let substanceSummary: String
        let doseCount: Int
    }

    // MARK: - Recompute

    func recompute(sessions: [Session], entries: [DoseEntry]) {
        rebuildSessionSummaries(sessions)
        if mode == .latest, !didSeedSelection, let newest = sessionSummaries.first {
            didSeedSelection = true
            if selectedSessions.isEmpty { selectedSessions = [newest.id] }
        }
        rebuildScope(sessions: sessions, entries: entries)
        hasComputed = true
    }

    private func rebuildSessionSummaries(_ sessions: [Session]) {
        let clock = Date.FormatStyle.dateTime.hour().minute()
        sessionSummaries = sessions.prefix(15).compactMap { session in
            let doses = session.orderedDoses
            guard !doses.isEmpty else { return nil }

            let start = doses[0].timestamp
            let end = doses[doses.count - 1].timestamp
            let timeLabel = end.timeIntervalSince(start) >= 60
                ? "\(start.formatted(clock)) – \(end.formatted(clock))"
                : start.formatted(clock)

            var displayNames: [String] = []
            var seenDisplay = Set<String>()
            for name in doses.map(\.substance) {
                let shown = SubstanceLibrary.lookup(name)?.displayTitle ?? name
                if seenDisplay.insert(shown.lowercased()).inserted { displayNames.append(shown) }
            }

            let summary: String
            if displayNames.count <= 3 {
                summary = displayNames.joined(separator: ", ")
            } else {
                let head = displayNames.prefix(3).joined(separator: ", ")
                summary = String(localized: "\(head) +\(displayNames.count - 3) more")
            }

            return SessionSummary(
                id: session.id,
                startDate: session.startDate,
                timeLabel: timeLabel,
                title: session.title,
                substanceSummary: summary,
                doseCount: doses.count,
            )
        }
    }

    private func rebuildScope(sessions: [Session], entries: [DoseEntry]) {
        let bounds = byDateBounds
        let scopeEntries: [DoseEntry] = switch mode {
        case .latest:
            if selectedSessions.isEmpty {
                []
            } else {
                sessions
                    .filter { selectedSessions.contains($0.id) }
                    .flatMap { $0.doses ?? [] }
            }
        case .byDate:
            entries.filter { $0.timestamp >= bounds.start && $0.timestamp <= bounds.end }
        }

        var seen = Set<String>()
        var subs: [String] = []
        for entry in scopeEntries {
            if seen.insert(entry.substance).inserted { subs.append(entry.substance) }
        }
        substancesInScope = subs.sorted()
        entryCountInScope = scopeEntries.count

        let currentFilter = substanceFilter
        if !currentFilter.isEmpty {
            substanceFilter = currentFilter.filter { substancesInScope.contains($0) }
            if substanceFilter.count == substancesInScope.count { substanceFilter = [] }
        }
    }

    // MARK: - Scope queries

    var hasScope: Bool {
        switch mode {
        case .latest: !selectedSessions.isEmpty
        case .byDate: entryCountInScope > 0
        }
    }

    var filteredSubstanceCount: Int {
        substanceFilter.isEmpty ? substancesInScope.count : substanceFilter.count
    }

    // MARK: - Selection

    func toggleSession(_ id: UUID) {
        if selectedSessions.contains(id) {
            selectedSessions.remove(id)
        } else {
            selectedSessions.insert(id)
        }
    }

    func selectAllSessions() {
        selectedSessions = Set(sessionSummaries.map(\.id))
    }

    func deselectAllSessions() {
        selectedSessions.removeAll()
    }

    // MARK: - Substance filter

    func isSubstanceIncluded(_ substance: String) -> Bool {
        substanceFilter.isEmpty || substanceFilter.contains(substance)
    }

    func toggleSubstance(_ substance: String) {
        if substanceFilter.isEmpty {
            substanceFilter = Set(substancesInScope)
            substanceFilter.remove(substance)
        } else if substanceFilter.contains(substance) {
            substanceFilter.remove(substance)
            if substanceFilter.isEmpty { substanceFilter = [] }
        } else {
            substanceFilter.insert(substance)
            if substanceFilter.count == substancesInScope.count { substanceFilter = [] }
        }
    }

    func selectAllSubstances() {
        substanceFilter = []
    }

    func deselectAllSubstances() {
        substanceFilter = Set([""])
    }

    // MARK: - Date range for clinical report

    /// Inclusive date bounds for `.byDate` mode: start of the earlier chosen day
    /// through the end of the later chosen day, so a date-only picker includes
    /// entries logged at any time on the end date.
    var byDateBounds: (start: Date, end: Date) {
        let cal = Calendar.current
        let lower = min(customStart, customEnd)
        let upper = max(customStart, customEnd)
        let start = cal.startOfDay(for: lower)
        let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: upper))?.addingTimeInterval(-0.001) ?? upper
        return (start, end)
    }

    /// The sessions belonging to the active scope (`.latest` selection or
    /// `.byDate` range). A session deleted while Reports holds it (from
    /// another screen, or by sync) is left out before any of it is read.
    func scopedSessions(from sessions: [Session]) -> [Session] {
        let live = sessions.filter { !$0.isGone }
        switch mode {
        case .latest:
            return live.filter { selectedSessions.contains($0.id) }
        case .byDate:
            let bounds = byDateBounds
            // Never `orderedDoses` here: whether a live dose falls in the range
            // needs no order, and its sort reads every timestamp several times.
            return live.filter { session in
                (session.doses ?? []).contains { dose in
                    guard !dose.isGone else { return false }
                    let timestamp = dose.timestamp
                    return timestamp >= bounds.start && timestamp <= bounds.end
                }
            }
        }
    }

    var reportDateRange: (start: Date, end: Date) {
        switch mode {
        case .latest:
            guard !selectedSessions.isEmpty else { return (.now, .now) }
            let selected = sessionSummaries.filter { selectedSessions.contains($0.id) }
            let start = selected.map(\.startDate).min() ?? .now
            let end = Date.now
            return (start, end)
        case .byDate:
            return byDateBounds
        }
    }

    // MARK: - Export actions

    #if canImport(UIKit)
        /// The Journal Summary PDF for the scope: the entries in range that pass the
        /// substance filter, the daily meds, and the interactions among them, written
        /// to a temporary file whose URL is returned, or `nil` when the write fails.
        func exportJournalSummary(
            entries: [DoseEntry], dailyItems: [DailyDoseItem], colors: [SubstanceColor],
        ) async -> URL? {
            let range = reportDateRange
            let filteredEntries = entries.filter {
                $0.timestamp >= range.start && $0.timestamp <= range.end
                    && isSubstanceIncluded($0.substance)
            }

            let entrySnapshots = filteredEntries.map { entry in
                let resolvedSubstance = SubstanceLibrary.lookup(entry.substance)
                let modeled = entry.modeledKinetics(substance: resolvedSubstance)
                return PDFReportGenerator.EntrySnapshot(
                    substance: entry.substance,
                    displayName: DoseTitle.resolve(for: entry),
                    substanceDisplayName: CustomSubstanceStore.shared.displayName(
                        for: entry.substance,
                        fallback: resolvedSubstance?.displayTitle,
                    ),
                    amount: entry.amount,
                    unit: entry.unit,
                    route: entry.route.displayName,
                    timestamp: entry.timestamp,
                    notes: entry.notes,
                    isUnknownDose: entry.isUnknownDose,
                    identityKey: entry.identityKey,
                    routeRaw: entry.route.rawValue,
                    substanceID: SubstanceStore.shared.substanceID(forNameOrAlias: entry.substance),
                    halfLifeMinutes: modeled?.halfLifeMinutes ?? resolvedSubstance?.halfLifeMinutes,
                    kinetics: modeled?.kinetics,
                    combinationName: entry.combinationName,
                )
            }

            let products = CustomSubstanceStore.shared.productMeds
            let doseSnapshots = dailyItems.map { item in
                PDFReportGenerator.DailyDoseSnapshot(
                    substance: item.substance,
                    displayName: item.productName ?? CustomSubstanceStore.shared.displayName(for: item.substance),
                    amount: item.amount,
                    unit: item.unit,
                    route: item.route.displayName,
                    sortOrder: item.sortOrder,
                    identityKey: item.identityKey,
                    routeRaw: item.route.rawValue,
                    product: products[item.substance.lowercased()],
                )
            }

            let substances = Array(Set(filteredEntries.map(\.substance)))
            let interactions = InteractionChecker.checkBatch(substances, against: filteredEntries, policy: .warn)
            let interactionSnapshots = interactions.map { i in
                PDFReportGenerator.InteractionSnapshot(
                    severity: i.severity,
                    substanceA: i.titleA,
                    substanceB: i.titleB,
                    description: i.description,
                    drugClassesA: InteractionChecker.drugClasses(for: i.substanceA),
                    drugClassesB: InteractionChecker.drugClasses(for: i.substanceB),
                )
            }

            let tintMap = colors.tintMap
            let journalSummary = SummaryStatsResolver.report(
                entries: filteredEntries, tintMap: tintMap, start: range.start, end: range.end,
                journalStart: entries.map(\.timestamp).min(),
            )

            let compressedRaw = interactionSnapshots.map {
                (
                    severity: $0.severity,
                    substanceA: $0.substanceA,
                    substanceB: $0.substanceB,
                    description: $0.description,
                    drugClassesA: $0.drugClassesA,
                    drugClassesB: $0.drugClassesB,
                )
            }
            let compressed = SummaryStats.compressInteractions(compressedRaw)
            let findings = SummaryStats.findings(report: journalSummary, interactions: compressed)

            var data = PDFReportGenerator.ReportData(
                entries: entrySnapshots,
                dailyDoseItems: doseSnapshots,
                interactions: interactionSnapshots,
                startDate: range.start,
                endDate: range.end,
                notes: "",
                patientName: "",
            )
            data.clinical = journalSummary
            data.findings = findings
            data.compressedInteractions = compressed

            let dayStamp = Date.VerbatimFormatStyle(
                format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)",
                locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian),
            )
            let filename = "Piru Report \(dayStamp.format(.now)).pdf"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)

            do {
                try await Self.writePDF(data, to: url)
                return url
            } catch {
                Logger.app.error("Journal Summary PDF write failed: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }

        @concurrent
        private nonisolated static func writePDF(_ data: PDFReportGenerator.ReportData, to url: URL) async throws {
            try PDFReportGenerator.generate(from: data).write(to: url)
        }
    #endif

    func exportSessionImages(
        sessions: [Session], colors: [SubstanceColor], scheme: ColorScheme,
    ) async -> [PlatformImage] {
        var images: [PlatformImage] = []
        let stackRedoses = Defaults[.stackRedoses]
        for session in scopedSessions(from: sessions) {
            let entries = session.orderedDoses.filter { isSubstanceIncluded($0.substance) }
            guard !entries.isEmpty else { continue }
            let dateText = session.startDate.formatted(date: .abbreviated, time: .omitted)
            if let image = SessionShareImage.render(
                title: session.title ?? "",
                dateText: dateText,
                entries: entries,
                colors: colors,
                stackRedoses: stackRedoses,
                scheme: scheme,
            ) {
                images.append(image)
            }
        }
        return images
    }

    func exportStitchedImage(_ images: [PlatformImage]) -> PlatformImage? {
        guard !images.isEmpty else { return nil }
        #if canImport(UIKit)
            let spacing: CGFloat = 24
            let totalHeight = images.reduce(CGFloat(0)) { $0 + $1.size.height } + spacing * CGFloat(images.count - 1)
            let maxWidth = images.reduce(CGFloat(0)) { max($0, $1.size.width) }

            let renderer = UIGraphicsImageRenderer(size: CGSize(width: maxWidth, height: totalHeight))
            return renderer.image { _ in
                var y: CGFloat = 0
                for image in images {
                    let x = (maxWidth - image.size.width) / 2
                    image.draw(at: CGPoint(x: x, y: y))
                    y += image.size.height + spacing
                }
            }
        #else
            return images.first
        #endif
    }

    /// The scoped sessions as one Markdown document, each session built in its
    /// own turn of the main actor: between two of them the tapped card draws
    /// its spinner and the screen answers touches. The scope, the substance
    /// filter and the clock are read before the first suspension, so the
    /// document is the one the tap asked for whatever changes while it builds.
    func exportMarkdown(sessions: [Session], colors: [SubstanceColor]) async -> String {
        let scoped = scopedSessions(from: sessions)
        let filter = substanceFilter
        let now = Date.now
        var parts: [String] = []
        for session in scoped {
            await Task.yield()
            // A commit during the yield (a wipe, a restore, a sync pass) can
            // delete a session still to be read.
            guard !session.isGone else { continue }
            let entries = session.orderedDoses.filter { filter.isEmpty || filter.contains($0.substance) }
            guard !entries.isEmpty else { continue }
            if let export = SessionStateExport.build(from: entries, colors: colors, notes: session.orderedNotes, now: now) {
                parts.append(export.markdown())
            }
        }
        return parts.joined(separator: "\n\n---\n\n")
    }

    /// The sessions in scope that have at least one timeline note — the ones
    /// a trip report exists for.
    func sessionsWithNotes(in sessions: [Session]) -> [Session] {
        scopedSessions(from: sessions).filter { TripReport.hasNotes($0) }
    }

    /// One answer of ``sessionsWithNotesCount(in:)`` with everything it was
    /// counted from: the scope, the sessions themselves, and the dose log's
    /// revision, which every write to a dose, a session or a session note moves.
    private struct NotesCount {
        let mode: ExportMode
        let selectedSessions: Set<UUID>
        let start: Date
        let end: Date
        let revision: Int
        let sessions: [Session]
        let count: Int
    }

    /// The last count. Not observed: the Reports body fills it, and a fill
    /// must leave that body valid.
    @ObservationIgnored private var notesCount: NotesCount?

    /// How many sessions in scope have a trip report: the count of
    /// ``sessionsWithNotes(in:)``, taken once per change of the scope, the
    /// sessions or the dose log. The Reports body asks on every pass, and a
    /// count reads the doses and notes of every session.
    func sessionsWithNotesCount(in sessions: [Session]) -> Int {
        let bounds = byDateBounds
        let revision = DoseLogService.shared.shownRevision
        if let last = notesCount, last.mode == mode, last.selectedSessions == selectedSessions,
           last.start == bounds.start, last.end == bounds.end, last.revision == revision,
           last.sessions.elementsEqual(sessions, by: { $0 === $1 }) {
            return last.count
        }
        let count = sessionsWithNotes(in: sessions).count
        notesCount = NotesCount(
            mode: mode, selectedSessions: selectedSessions, start: bounds.start, end: bounds.end,
            revision: revision, sessions: sessions, count: count,
        )
        return count
    }

    /// One trip report per scoped session with notes, oldest first, joined
    /// as a single Markdown document. Empty when no scoped session has notes.
    func exportTripReports(sessions: [Session]) -> String {
        sessionsWithNotes(in: sessions)
            .sorted { $0.startDate < $1.startDate }
            .map { TripReport.build(session: $0).markdown() }
            .joined(separator: "\n\n---\n\n")
    }

    /// Writes a Markdown export into the temporary directory so both Apple
    /// share sheets and Android's FileProvider share it as a `.md` file.
    static func writeMarkdownFile(_ markdown: String, stem: String) -> URL? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(stem)-\(Date.now.fileStamp).md")
        do {
            try Data(markdown.utf8).write(to: url)
            return url
        } catch {
            return nil
        }
    }
}
