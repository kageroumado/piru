import SwiftData
import SwiftUI

/// A cigarette or a vape, logged the way it would be said: how many, or how
/// much next to usual, and when. Each word that can change is a menu.
struct OnboardingSpokenScreen: View {
    @Environment(OnboardingFlow.self) private var flow
    @Environment(\.modelContext) private var modelContext
    @State private var dose: SpokenDose

    init(form: EverydayForm) {
        _dose = State(initialValue: SpokenDose(form: form))
    }

    var body: some View {
        OnboardingPage(Text(dose.form.logTitle)) {
            OnboardingCard {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    if dose.form.substances.count > 1 {
                        SpokenSubstanceMenu(dose: dose)
                    }
                    if dose.form.measure == .count {
                        SpokenCountMenu(dose: dose)
                    }
                    SpokenTimeMenu(dose: dose)
                }
                .padding(.vertical, Spacing.md)
                .onboardingRow(isFirst: true)
                if dose.time != nil {
                    LogTimeRow(time: $dose.time)
                        .onboardingRow()
                }
                DayStrip(
                    marks: [ClockTime.minutes(of: dose.time ?? .now)], now: ClockTime.minutes(of: .now),
                    tint: SubstanceColorStore.defaultTint(for: dose.substance),
                )
                .padding(.vertical, Spacing.xs)
                .onboardingRow()
            }
            if dose.form.measure == .level {
                OnboardingCard {
                    RelativeAmountDial(amount: $dose.level)
                        .padding(.vertical, Spacing.md)
                        .onboardingRow(isFirst: true)
                }
            }
        } footer: {
            GlassPillButton(title: "Log") { flow.didLog(dose.log(in: modelContext)) }
        }
    }
}

private struct SpokenSubstanceMenu: View {
    @Bindable var dose: SpokenDose

    var body: some View {
        SpokenMenu(value: dose.substanceTitle) {
            Picker("Substance", selection: $dose.substance) {
                ForEach(dose.form.substances, id: \.self) { name in
                    Text(verbatim: SubstanceLibrary.lookup(name)?.displayTitle ?? name).tag(name)
                }
            }
        }
    }
}

private struct SpokenCountMenu: View {
    @Bindable var dose: SpokenDose

    /// Halves and singles as the quick log offers them, then up to a pack's row.
    private var counts: [Double] {
        EverydayForm.countChoices + [4, 5, 6, 8, 10]
    }

    var body: some View {
        SpokenMenu(value: dose.amountLabel) {
            Picker("How much", selection: $dose.count) {
                ForEach(counts, id: \.self) { count in
                    Text(verbatim: SpokenDose.countLabel(count, form: dose.form)).tag(count)
                }
            }
        }
    }
}

private struct SpokenTimeMenu: View {
    let dose: SpokenDose

    var body: some View {
        SpokenMenu(value: dose.time.map { $0.formatted(date: .omitted, time: .shortened) } ?? String(localized: "just now")) {
            Button("Just Now") { set(nil) }
            Button("An Hour Ago") { set(-1) }
            Button("2 Hours Ago") { set(-2) }
            Button("Another Time") { set(0) }
        }
    }

    private func set(_ hours: Double?) {
        withAnimation(.snappy) { dose.time = hours.map { Date.now.addingTimeInterval($0 * 3_600) } }
    }
}

/// One word of the sentence, large, with the arrows that say it can change.
private struct SpokenMenu<Items: View>: View {
    let value: String
    @ViewBuilder let items: Items

    var body: some View {
        Menu {
            items
        } label: {
            HStack(spacing: Spacing.sm) {
                Text(verbatim: value)
                    .font(.piru(.title2, weight: .bold))
                    .multilineTextAlignment(.leading)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote.weight(.bold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, Spacing.xl)
            .frame(minHeight: IconSize.touchTarget)
            .background(Theme.accent.opacity(Theme.Opacity.tint), in: .rect(cornerRadius: Theme.CornerRadius.input))
        }
        .buttonStyle(.plain)
    }
}
