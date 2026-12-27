import SwiftData
import SwiftUI

struct ReportsView: View {
    @Query(sort: \Session.startDate, order: .reverse) private var sessions: [Session]
    @Environment(\.modelContext) private var modelContext
    /// Every dose, newest first, current for the dose log's revision
    /// (``DoseLogEntries``), shared with every other screen that reads it.
    private var allEntries: [DoseEntry] {
        DoseLogEntries.shared.entries(in: modelContext)
    }
    @Query(sort: \DailyDoseItem.sortOrder) private var dailyItems: [DailyDoseItem]
    @Query private var substanceColors: [SubstanceColor]

    @Environment(\.colorScheme) private var colorScheme

    @State private var model = ReportsModel()
    @State private var showingSessionPicker = false

    private var scopeToken: Int {
        var hasher = Hasher()
        hasher.combine(model.mode)
        hasher.combine(model.selectedSessions)
        hasher.combine(model.customStart)
        hasher.combine(model.customEnd)
        hasher.combine(sessions.count)
        hasher.combine(DoseLogService.shared.shownRevision)
        return hasher.finalize()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                modePicker
                scopeSummary
                if model.hasScope {
                    exportCards
                    substanceFilter
                }
            }
            .padding(.horizontal)
            .padding(.top, Spacing.xs)
            .padding(.bottom, 80)
        }
        .skinBackdrop()
        .task(id: scopeToken) {
            await SubstanceStore.shared.ensureAllLoaded()
            model.recompute(sessions: sessions, entries: allEntries)
        }
        .sheet(isPresented: $showingSessionPicker) {
            SessionPickerSheet(model: model, sessions: model.sessionSummaries)
        }
    }

    // MARK: - Mode Picker

    private var modePicker: some View {
        Picker("Mode", selection: $model.mode) {
            ForEach(ReportsModel.ExportMode.allCases) { mode in
                Text(mode.displayName).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .padding(.vertical, Spacing.xs)
    }

    // MARK: - Scope Summary

    private var scopeSummary: some View {
        VStack(spacing: 0) {
            switch model.mode {
            case .latest:
                latestSummaryRow
            case .byDate:
                dateRangeRows
            }
        }
        .themeCard()
    }

    private var latestSummaryRow: some View {
        Button { showingSessionPicker = true } label: {
            HStack {
                Image(systemName: "calendar")
                    .foregroundStyle(Theme.accent)
                if model.selectedSessions.isEmpty {
                    Text("Select sessions")
                        .foregroundStyle(Theme.secondaryLabel)
                } else {
                    Text("\(model.selectedSessions.count) of \(model.sessionSummaries.count) sessions")
                        .foregroundStyle(.primary)
                    Text("· \(model.entryCountInScope) entries")
                        .foregroundStyle(Theme.secondaryLabel)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
            }
            .font(.subheadline)
            .padding(Spacing.xxl)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Select sessions"))
        .accessibilityValue(Text("\(model.selectedSessions.count) selected"))
    }

    private var dateRangeRows: some View {
        VStack(spacing: 0) {
            DatePicker("From", selection: $model.customStart, displayedComponents: .date)
                .padding(.horizontal, Spacing.xxl)
                .padding(.vertical, Spacing.lg)
            Divider().padding(.leading, Spacing.xxl)
            DatePicker("To", selection: $model.customEnd, displayedComponents: .date)
                .padding(.horizontal, Spacing.xxl)
                .padding(.vertical, Spacing.lg)
            if model.entryCountInScope > 0 {
                Divider().padding(.leading, Spacing.xxl)
                HStack {
                    Text("\(model.entryCountInScope) entries across \(model.substancesInScope.count) substances")
                        .captionSecondary()
                    Spacer()
                }
                .padding(.horizontal, Spacing.xxl)
                .padding(.vertical, Spacing.md)
            }
        }
    }

    // MARK: - Export Cards

    private var exportCards: some View {
        let notesCount = model.sessionsWithNotesCount(in: sessions)
        return VStack(spacing: 0) {
            #if canImport(UIKit)
                ExportCard(
                    icon: "doc.richtext",
                    tint: .red,
                    title: "Journal Summary",
                    description: "Your entries, your meds and dose trends, as one document",
                ) {
                    await exportJournalSummaryAction()
                }

                cardDivider
            #endif

            #if !os(Android)
                ExportCard(
                    icon: "photo.on.rectangle.angled",
                    tint: .blue,
                    title: "Session Images",
                    description: model.mode == .latest
                        ? "\(model.selectedSessions.count) sessions as individual images"
                        : "Sessions in this range as individual images",
                ) {
                    await exportImages(stitched: false)
                }

                cardDivider

                ExportCard(
                    icon: "rectangle.portrait.on.rectangle.portrait",
                    tint: .teal,
                    title: "Stitched Image",
                    description: "All selected sessions in one tall image",
                ) {
                    await exportImages(stitched: true)
                }

                cardDivider
            #endif

            ExportCard(
                icon: "doc.plaintext",
                tint: .orange,
                title: "Markdown",
                description: "Plain-text session data, for notes, AI, or records",
            ) {
                await exportMarkdownAction()
            }

            cardDivider

            ExportCard(
                icon: "quote.opening",
                tint: .purple,
                title: "Trip Report",
                description: tripReportDescription(notesCount: notesCount),
                isDisabled: notesCount == 0,
            ) {
                await exportTripReportsAction()
            }
        }
        .themeCard()
    }

    /// Says up front how many of the scoped sessions have notes, so a tap
    /// with nothing to export is never a surprise.
    private func tripReportDescription(notesCount: Int) -> LocalizedStringKey {
        switch notesCount {
        case 0: "Notes at their T+ offsets, descriptors by domain. None of the selected sessions has notes yet"
        case 1: "Notes at their T+ offsets, descriptors by domain. 1 session with notes"
        case let count: "Notes at their T+ offsets, descriptors by domain. \(count) sessions with notes"
        }
    }

    private var cardDivider: some View {
        Divider().padding(.leading, 58)
    }

    // MARK: - Substance Filter

    private var substanceFilter: some View {
        VStack(spacing: 0) {
            Button { model.substanceFilterExpanded.toggle() } label: {
                HStack {
                    Image(systemName: "line.3.horizontal.decrease")
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    Text("Substances")
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("\(model.filteredSubstanceCount) of \(model.substancesInScope.count)")
                        .foregroundStyle(Theme.secondaryLabel)
                    Image(systemName: model.substanceFilterExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                        .accessibilityHidden(true)
                }
                .font(.subheadline)
                .padding(Spacing.xxl)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(model.substanceFilterExpanded ? Text("Expanded") : Text("Collapsed"))

            if model.substanceFilterExpanded {
                Divider().padding(.leading, Spacing.xxl)

                HStack {
                    Spacer()
                    Button {
                        if model.substanceFilter.isEmpty {
                            model.deselectAllSubstances()
                        } else {
                            model.selectAllSubstances()
                        }
                    } label: {
                        Text(model.substanceFilter.isEmpty ? "Deselect All" : "Select All")
                            .font(.caption)
                            .foregroundStyle(Theme.accent)
                    }
                }
                .padding(.horizontal, Spacing.xxl)
                .padding(.top, Spacing.sm)

                ForEach(model.substancesInScope, id: \.self) { substance in
                    Button { model.toggleSubstance(substance) } label: {
                        HStack(spacing: Spacing.xl) {
                            let included = model.isSubstanceIncluded(substance)
                            Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(included ? Theme.accent : Theme.secondaryLabel)
                                .accessibilityHidden(true)
                            Text(SubstanceLibrary.lookup(substance)?.displayTitle ?? substance)
                                .foregroundStyle(.primary)
                                .font(.subheadline)
                            Spacer()
                        }
                        .padding(.horizontal, Spacing.xxl)
                        .padding(.vertical, Spacing.sm)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.isSubstanceIncluded(substance) ? .isSelected : [])
                }
                .padding(.bottom, Spacing.md)
            }
        }
        .themeCard()
    }

    // MARK: - Export actions

    #if canImport(UIKit)
        private func exportJournalSummaryAction() async {
            model.isExporting = true
            defer { model.isExporting = false }
            let url = await model.exportJournalSummary(
                entries: allEntries, dailyItems: dailyItems, colors: substanceColors,
            )
            ShareSheetPresenter.present([url])
        }
    #endif

    #if !os(Android)
        private func exportImages(stitched: Bool) async {
            model.isExporting = true
            defer { model.isExporting = false }

            let images = await model.exportSessionImages(
                sessions: sessions,
                colors: substanceColors,
                scheme: colorScheme,
            )
            guard !images.isEmpty else { return }

            if stitched, let composite = model.exportStitchedImage(images) {
                ShareSheetPresenter.present([composite])
            } else {
                ShareSheetPresenter.present(images)
            }
        }
    #endif

    private func exportMarkdownAction() async {
        model.isExporting = true
        defer { model.isExporting = false }

        let md = await model.exportMarkdown(sessions: sessions, colors: substanceColors)
        guard !md.isEmpty else { return }
        if let url = ReportsModel.writeMarkdownFile(md, stem: "piru-sessions") {
            ShareSheetPresenter.present([url])
        } else {
            ShareSheetPresenter.present([md])
        }
    }

    private func exportTripReportsAction() async {
        let md = model.exportTripReports(sessions: sessions)
        guard !md.isEmpty else { return }
        if let url = ReportsModel.writeMarkdownFile(md, stem: "piru-trip-reports") {
            ShareSheetPresenter.present([url])
        } else {
            ShareSheetPresenter.present([md])
        }
    }
}

// MARK: - Session Picker Sheet

private struct SessionPickerSheet: View {
    @Bindable var model: ReportsModel
    let sessions: [ReportsModel.SessionSummary]
    @Environment(\.dismiss) private var dismiss

    private static let dayFormat = Date.FormatStyle.dateTime
        .weekday(.abbreviated)
        .month(.abbreviated)
        .day()

    var body: some View {
        NavigationStack {
            List {
                ForEach(sessions) { summary in
                    Button { model.toggleSession(summary.id) } label: {
                        HStack(spacing: Spacing.xl) {
                            let selected = model.selectedSessions.contains(summary.id)
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? Theme.accent : Theme.secondaryLabel)
                                .imageScale(.large)
                                .animation(.default, value: selected)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    if let title = summary.title {
                                        Text(title)
                                            .sectionLabel()
                                    }
                                    Text(summary.startDate.formatted(Self.dayFormat))
                                        .font(.subheadline.weight(summary.title == nil ? .semibold : .regular))
                                        .foregroundStyle(summary.title == nil ? .primary : Theme.secondaryLabel)
                                }

                                HStack(spacing: Spacing.sm) {
                                    Text(summary.timeLabel)
                                        .captionSecondary()
                                    Middot()
                                        .captionSecondary()
                                    Text(summary.substanceSummary)
                                        .captionSecondary()
                                        .lineLimit(1)
                                }
                            }

                            Spacer()

                            Text(
                                summary.doseCount == 1
                                    ? String(localized: "1 entry")
                                    : String(localized: "\(summary.doseCount) entries"),
                            )
                            .captionSecondary()
                            .monospacedDigit()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(model.selectedSessions.contains(summary.id) ? .isSelected : [])
                }
            }
            .navigationTitle("Select Sessions")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.body.weight(.semibold))
                    }
                    .accessibilityLabel(Text("Close"))
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        if model.selectedSessions.count == sessions.count {
                            model.deselectAllSessions()
                        } else {
                            model.selectAllSessions()
                        }
                    } label: {
                        Text(
                            model.selectedSessions.count == sessions.count
                                ? "Deselect All" : "Select All",
                        )
                        .font(.subheadline)
                    }
                }
            }
        }
        #if os(Android)
        .presentationDetents([.large])
        #else
        .presentationDetents([.medium, .large])
        #endif
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Export Card

private struct ExportCard: View {
    let icon: String
    let tint: Color
    let title: LocalizedStringKey
    let description: LocalizedStringKey
    var isDisabled = false
    let action: () async -> Void

    @State private var isRunning = false

    var body: some View {
        Button {
            guard !isRunning, !isDisabled else { return }
            isRunning = true
            Task {
                defer { isRunning = false }
                await action()
            }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.piru(.title3))
                    .foregroundStyle(tint)
                    .frame(width: 28, alignment: .center)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                        .sectionLabel()
                        .foregroundStyle(.primary)
                    Text(description)
                        .captionSecondary()
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                if isRunning {
                    ProgressView()
                        .tint(tint)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                        .accessibilityHidden(true)
                }
            }
            .padding(Spacing.xxl)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isRunning)
        .opacity(isDisabled ? 0.45 : 1)
        .accessibilityElement(children: .combine)
    }
}
