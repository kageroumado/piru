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
                } else if model.ratedDayCount == 0 {
                    emptySection
                } else {
                    headerSection
                    countSection
                    if model.notable.isEmpty, model.flat.isEmpty {
                        notEnoughSection
                    }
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

    // MARK: - Sections

    /// Tagged like Effect Estimates: the method is a comparison of one
    /// person's own days, and the badge says so before the first number does.
    private var headerSection: some View {
        Section {
            HStack(alignment: .top, spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Compare your rated days")
                        .sectionLabel()
                    Text("Each comparison runs per substance over distinct rated days, grouping by one factor at a time and counting how often you rated the dose \"about right\" or more. These describe your entries; they don't show that a substance, dose, or timing caused a difference.")
                        .captionSecondary()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                ExperimentalTag()
            }
            .padding(.vertical, Spacing.xs)
        }
    }

    private var emptySection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Nothing rated yet")
                    .sectionLabel()
                Text("Rate whether a dose worked as usual during a check-in. After a few ratings, compare results by dose, time of day, weekday, and prior caffeine.")
                    .captionSecondary()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, Spacing.xs)
        }
    }

    private var countSection: some View {
        Section {
            LabeledContent("Distinct rated days") {
                Text("\(model.ratedDayCount)")
                    .monospacedDigit()
            }
            LabeledContent("Substances") {
                Text("\(model.substanceCount)")
                    .monospacedDigit()
            }
            if let top = model.topSubstanceProgress {
                LabeledContent("Most rated") {
                    if model.notable.isEmpty, model.flat.isEmpty,
                       top.ratedDays < FeltPatternsModel.minimumDaysPerSubstance {
                        Text("\(top.ratedDays) / \(FeltPatternsModel.minimumDaysPerSubstance) rated days for \(top.substance)")
                            .monospacedDigit()
                            .foregroundStyle(Theme.secondaryLabel)
                            .multilineTextAlignment(.trailing)
                    } else {
                        Text("\(top.ratedDays) rated days for \(top.substance)")
                            .monospacedDigit()
                            .foregroundStyle(Theme.secondaryLabel)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
        }
    }

    private var notEnoughSection: some View {
        Section {
            Text("Not enough distinct rated days for one substance yet. Comparisons run per substance and need at least \(FeltPatternsModel.minimumPerSide) distinct rated days in each group (\(FeltPatternsModel.minimumDaysPerSubstance) total for the same substance). With fewer days, one bad week can skew the results.")
                .captionSecondary()
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, Spacing.xs)
        }
    }

    private var caveatSection: some View {
        Section {
            Text("These comparisons use only your own recorded days, with no control group. A difference does not establish a cause.")
                .captionSecondary()
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, Spacing.xs)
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
