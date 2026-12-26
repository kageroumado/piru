import SwiftData
import SwiftUI

/// Where the journal is now, by the name of the app that has it.
struct OnboardingSourcesScreen: View {
    @Environment(OnboardingFlow.self) private var flow

    private let sources = ImportSource.available(syncs: SyncCoordinator.isConfigured)

    var body: some View {
        OnboardingPage(Text("Where is your journal?")) {
            OnboardingCard {
                ForEach(sources) { source in
                    OnboardingLinkRow(title: String(localized: source.title), isFirst: source == sources.first) {
                        flow.path.append(source == .piruDevice ? .sync : .steps(source))
                    }
                }
            }
        }
    }
}

/// How to get the file out of that app, then the button that takes it.
struct OnboardingStepsScreen: View {
    @Environment(OnboardingFlow.self) private var flow
    @Environment(\.modelContext) private var modelContext
    let source: ImportSource
    @State private var picking = false
    @State private var connectingHealth = false
    @AppStorage(HealthKitVitals.overlayKey, store: HealthKitVitals.settingsStore)
    private var showSessionVitals = false

    private var offersDirectHealthConnect: Bool {
        source == .appleHealth && HealthKitVitals.shared.isAvailable
    }

    var body: some View {
        let arrival = flow.arrival
        OnboardingPage(Text(source.pageTitle)) {
            OnboardingCard {
                ForEach(Array(source.steps.enumerated()), id: \.offset) { index, step in
                    HStack(spacing: Spacing.xl) {
                        if source.isStepByStep {
                            Text(verbatim: "\(index + 1)")
                                .font(.footnote.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(Theme.secondaryLabel)
                                .frame(minWidth: 26, minHeight: 26)
                                .background(Color.platformTertiarySystemFill, in: .circle)
                        }
                        Text(step)
                    }
                    .accessibilityElement(children: .combine)
                    .onboardingRow(isFirst: index == 0)
                }
            }
            if let hint = source.expectedFilenameHint {
                Text("Look for a file like “\(hint)” in Recents.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(.horizontal, Spacing.xs)
            }
            if let message = arrival.errorMessage {
                Label { Text(verbatim: message) } icon: { Image(systemName: "exclamationmark.circle") }
                    .font(.subheadline)
                    .foregroundStyle(Color.Semantic.Danger.text)
                    .padding(.horizontal, Spacing.xs)
            }
        } footer: {
            if offersDirectHealthConnect {
                GlassPillButton(title: connectingHealth ? "Connecting…" : "Connect Apple Health") {
                    connectAppleHealth()
                }
                .disabled(connectingHealth)
                OnboardingLinkButton(title: "Choose CSV File Instead") { picking = true }
                    .disabled(arrival.isWorking || connectingHealth)
            } else {
                GlassPillButton(title: arrival.isWorking ? "Importing…" : "Choose File") { picking = true }
                    .disabled(arrival.isWorking)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: JournalArrival.fileTypes) { result in
            Task(name: "Import a picked journal") { await arrival.open(result, in: modelContext) }
        }
    }

    private func connectAppleHealth() {
        guard !connectingHealth else { return }
        connectingHealth = true
        Task(name: "Connect Apple Health from import guide") {
            await HealthKitVitals.shared.requestFullAccess()
            _ = await HealthKitBodyMass.shared.syncLatest()
            _ = await HealthKitVitals.shared.syncHabitualSleepSchedule()
            showSessionVitals = true
            connectingHealth = false
            flow.finish()
        }
    }
}

/// What came in, counted from the importer's structured summary (with a live
/// census fallback for spreadsheet imports).
struct OnboardingArrivedScreen: View {
    @Environment(OnboardingFlow.self) private var flow
    @Environment(\.modelContext) private var modelContext
    @State private var census: JournalCensus?

    var body: some View {
        let summary = flow.arrival.lastSummary
        let isEmpty = summary.map(\.isEmpty) ?? (census?.isEmpty == true)
        let unknownNames = summary?.unrecognizedSubstances ?? census?.unknownNames ?? []
        OnboardingPage(Text(isEmpty ? "No Entries Found" : "Journal Imported"), artwork: .journal) {
            if let summary {
                if !summary.isEmpty || summary.totalSkipped > 0 {
                    ImportSummaryCard(summary: summary)
                }
                if !unknownNames.isEmpty {
                    UnknownNamesCard(names: unknownNames)
                }
            } else if let census {
                if !census.isEmpty {
                    JournalCensusCard(census: census)
                    if !census.unknownNames.isEmpty {
                        UnknownNamesCard(names: census.unknownNames)
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        } footer: {
            if isEmpty {
                GlassPillButton(title: "Choose Another File") { flow.path.removeLast() }
            }
            GlassPillButton(title: "Open Journal", prominence: isEmpty ? .neutral : .prominent) { flow.finish() }
        }
        .navigationBarBackButtonHidden()
        .task {
            if flow.arrival.lastSummary == nil {
                census = await JournalCensus.take(container: modelContext.container)
            }
        }
    }
}

private struct ImportSummaryCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let summary: ImportSummary

    var body: some View {
        OnboardingCard {
            row(title: "Doses Imported", value: summary.dosesImported.formatted(), isFirst: true)
            if summary.notesImported > 0 {
                row(title: "Notes", value: summary.notesImported.formatted())
            }
            if summary.distinctSubstances > 0 {
                row(title: "Substances", value: summary.distinctSubstances.formatted())
            }
            if summary.dailyMedsImported > 0 {
                row(title: "Scheduled Meds", value: summary.dailyMedsImported.formatted())
            }
            if let span = summary.dateRangeText {
                row(title: "Date Range", value: span)
            }
            if summary.totalSkipped > 0 {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    HStack {
                        Text("Skipped")
                        Spacer(minLength: Spacing.md)
                        Text(verbatim: summary.totalSkipped.formatted())
                            .monospacedDigit()
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    if !summary.skippedReasons.isEmpty {
                        Text(verbatim: summary.skippedReasons.joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                .onboardingRow()
            }
        }
    }

    private func row(title: LocalizedStringKey, value: String, isFirst: Bool = false) -> some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                    Text(verbatim: value)
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryLabel)
                }
            } else {
                HStack {
                    Text(title)
                    Spacer(minLength: Spacing.md)
                    Text(verbatim: value)
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .onboardingRow(isFirst: isFirst)
    }
}

private struct JournalCensusCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let census: JournalCensus

    var body: some View {
        OnboardingCard {
            row(title: "Doses", value: census.doses.formatted(), isFirst: true)
            if census.notes > 0 {
                row(title: "Notes", value: census.notes.formatted())
            }
            if census.substances > 0 {
                row(title: "Substances", value: census.substances.formatted())
            }
            if let since = census.since {
                row(title: "Since", value: since.formatted(.dateTime.month(.wide).year()))
            }
        }
    }

    private func row(title: LocalizedStringKey, value: String, isFirst: Bool = false) -> some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                    Text(verbatim: value)
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryLabel)
                }
            } else {
                HStack {
                    Text(title)
                    Spacer(minLength: Spacing.md)
                    Text(verbatim: value)
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .onboardingRow(isFirst: isFirst)
    }
}

/// The names the catalog has no page for, so nobody wonders whether they were
/// lost.
private struct UnknownNamesCard: View {
    let names: [String]

    var body: some View {
        OnboardingCard {
            DisclosureGroup {
                Text(verbatim: names.formatted(.list(type: .and)))
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, Spacing.md)
            } label: {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("^[\(names.count) unrecognized substance](inflect: true)")
                        .foregroundStyle(.primary)
                    Text("Kept as written")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
            .onboardingRow(isFirst: true)
        }
    }
}
