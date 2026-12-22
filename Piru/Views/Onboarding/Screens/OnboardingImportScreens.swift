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
            if let message = arrival.errorMessage {
                Label { Text(verbatim: message) } icon: { Image(systemName: "exclamationmark.circle") }
                    .font(.subheadline)
                    .foregroundStyle(Color.Semantic.Danger.text)
                    .padding(.horizontal, Spacing.xs)
            }
        } footer: {
            GlassPillButton(title: arrival.isWorking ? "Importing…" : "Choose the File") { picking = true }
                .disabled(arrival.isWorking)
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: JournalArrival.fileTypes) { result in
            Task(name: "Import a picked journal") { await arrival.open(result, in: modelContext) }
        }
    }
}

/// What came in, counted from the journal itself.
struct OnboardingArrivedScreen: View {
    @Environment(OnboardingFlow.self) private var flow
    @Environment(\.modelContext) private var modelContext
    @State private var census: JournalCensus?

    var body: some View {
        let isEmpty = census?.isEmpty == true
        OnboardingPage(Text(isEmpty ? "No entries in that file" : "All Here"), artwork: .journal) {
            if let census {
                if !isEmpty {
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
            GlassPillButton(title: "Open My Journal", prominence: isEmpty ? .neutral : .prominent) { flow.finish() }
        }
        .navigationBarBackButtonHidden()
        .task { census = await JournalCensus.take(container: modelContext.container) }
    }
}

private struct JournalCensusCard: View {
    let census: JournalCensus

    var body: some View {
        OnboardingCard {
            row(Text("^[\(census.doses) dose](inflect: true)"), isFirst: true)
            if census.notes > 0 {
                row(Text("^[\(census.notes) note](inflect: true)"))
            }
            if census.substances > 0 {
                row(Text("^[\(census.substances) substance](inflect: true)"))
            }
            if let since = census.since {
                row(Text("Since \(since.formatted(.dateTime.month(.wide).year()))"))
            }
        }
    }

    private func row(_ text: Text, isFirst: Bool = false) -> some View {
        Label { text } icon: {
            Image(systemName: "checkmark")
                .fontWeight(.semibold)
                .foregroundStyle(Color.successText)
        }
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
                    Text("^[\(names.count) name](inflect: true) Piru doesn't know")
                        .foregroundStyle(.primary)
                    Text("Kept as you wrote them")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
            .onboardingRow(isFirst: true)
        }
    }
}
