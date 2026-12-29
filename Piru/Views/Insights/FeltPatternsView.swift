import SwiftData
import SwiftUI

/// What the "did it work?" answers line up with — the interpretive half of the
/// session note, kept here so the note itself stays a record.
///
/// Says plainly when there is not enough yet, and never turns an observation
/// into an instruction: *"your doses before 8:10 read 'about right' more often
/// than your later ones"*, never *"take it before 8."*
struct FeltPatternsView: View {
    @Query private var sessions: [Session]
    @Environment(\.modelContext) private var modelContext
    /// Every dose, newest first, current for the dose log's revision
    /// (``DoseLogEntries``), shared with every other screen that reads it.
    private var entries: [DoseEntry] {
        DoseLogEntries.shared.entries(in: modelContext)
    }

    @State private var model = FeltPatternsModel()

    var body: some View {
        List {
            Group {
                if !model.isLoaded {
                    Section { ProgressView().frame(maxWidth: .infinity) }
                } else if let step = model.nextStep {
                    NextStepSection(step: step)
                } else {
                    ForEach(model.notable) { SplitSection(split: $0, isNotable: true) }
                    ForEach(model.flat) { SplitSection(split: $0, isNotable: false) }
                    caveatSection
                }
            }
            .listRowBackground(CardBackground())
        }
        .insetGroupedListStyle()
        .themedPage()
        .task(id: DoseLogService.shared.shownRevision) {
            await SubstanceStore.shared.ensureAllLoaded()
            model.recompute(sessions: sessions, entries: entries)
        }
    }

    /// The method is a comparison of one person's own days; the badge and one
    /// line say so under the results.
    private var caveatSection: some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                Text("Your own days, with no control group. A difference is not a cause.")
                    .captionSecondary()
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ExperimentalTag()
            }
            .padding(.vertical, Spacing.xs)
        }
    }
}

// MARK: - Before the first comparison

/// What to do next, in digits, with the session to rate when there is one.
private struct NextStepSection: View {
    let step: FeltPatternsModel.NextStep
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text(title)
                    .sectionLabel()
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .captionSecondary()
                    .fixedSize(horizontal: false, vertical: true)
                if let sessionID = step.sessionID {
                    Button {
                        navigator.present(.sessionNoteEditor(sessionID: sessionID, checkIn: true))
                    } label: {
                        Text("Rate Your Latest Session")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .padding(.top, Spacing.xs)
                }
            }
            .padding(.vertical, Spacing.xs)
        }
    }

    private var title: String {
        switch (step.substance, step.daysNeeded) {
        case (nil, _):
            String(localized: "Nothing to rate yet")
        case let (substance?, 0):
            String(localized: "Keep rating \(substance)")
        case let (substance?, 1):
            String(localized: "Rate 1 more day of \(substance)")
        case let (substance?, days):
            String(localized: "Rate \(days) more days of \(substance)")
        }
    }

    private var detail: String {
        switch (step.substance, step.daysNeeded) {
        case (nil, _):
            String(localized: "Medications and stimulants ask \"Did it work?\" in a session check-in.")
        case (_, 0):
            String(localized: "A comparison needs \(FeltPatternsModel.minimumPerSide) rated days on each side, by time, amount, weekday or caffeine.")
        case (_, _):
            String(localized: "Answer \"Did it work?\" in a session check-in, once a day.")
        }
    }
}

// MARK: - One split

/// Two sides of one variable, each as a count and a bar. The sentence states
/// the comparison; it never states what to do about it.
private struct SplitSection: View {
    let split: FeltPatternsModel.Split
    let isNotable: Bool

    var body: some View {
        Section {
            SplitSideRow(label: split.lowLabel, tally: split.low, isNotable: isNotable)
            SplitSideRow(label: split.highLabel, tally: split.high, isNotable: isNotable)
        } header: {
            HStack {
                Label(split.variable.title, systemImage: split.variable.icon)
                Spacer()
                Text(split.substance)
                    .textCase(nil)
            }
        } footer: {
            if !isNotable {
                Text("Both groups have similar ratings.")
            }
        }
    }
}

private struct SplitSideRow: View {
    let label: String
    let tally: FeltPatternsModel.Tally
    let isNotable: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                Text(label)
                    .font(.subheadline)
                Spacer()
                Text("\(tally.asExpected) of \(tally.days)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.secondaryLabel)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.accent.opacity(Theme.Opacity.tint))
                    Capsule()
                        .fill(isNotable ? Theme.accent : Color.secondary)
                        .frame(width: max(2, geo.size.width * tally.fraction))
                }
            }
            .frame(height: 6)
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text("\(tally.asExpected) of \(tally.days) days about right or more"))
    }
}
