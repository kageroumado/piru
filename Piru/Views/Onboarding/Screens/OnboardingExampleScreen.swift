import SwiftUI

/// What the Journal looks like with this in it, before anything is asked.
struct OnboardingExampleScreen: View {
    @Environment(OnboardingFlow.self) private var flow
    let subject: OnboardingSubject
    @State private var day: ExampleDay?

    var body: some View {
        OnboardingPage(Text(verbatim: subject.title), subtitle: Text("Example data. Not medical advice.")) {
            if let day {
                ExampleDayCard(day: day)
                if let reminder = day.reminder {
                    ExampleReminderCard(reminder: reminder)
                }
            }
        } footer: {
            GlassPillButton(title: subject.startTitle) { flow.start(subject) }
            OnboardingLinkButton(title: "Just Look Around") { flow.finish() }
        }
        .onAppear { if day == nil { day = ExampleDay(subject, region: .firstRunRegion) } }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Label("Example", systemImage: "eye")
                    .labelStyle(.titleAndIcon)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
    }
}

private extension OnboardingSubject {
    @MainActor var title: String {
        switch self {
        case let .medication(choice, _): choice.title
        case let .cup(family): String(localized: family == .hot ? LogKind.hotDrinks.title : LogKind.drinks.title)
        case let .form(form): String(localized: form.pluralTitle)
        }
    }

    @MainActor var startTitle: LocalizedStringResource {
        switch self {
        case let .medication(choice, _) where choice.rhythm == .asNeeded: "Log \(choice.title)"
        case let .medication(choice, _): "Set Up \(choice.title)"
        case .cup(.hot): "Log a Cup"
        case .cup(.alcohol): "Log a Drink"
        case let .form(form): form.logTitle
        }
    }
}

// MARK: - The day

/// The example day: a checklist to try, or a strip with a dot for each.
private struct ExampleDayCard: View {
    let day: ExampleDay

    /// More rows than this say less than the strip already does.
    private static let maximumRows = 3

    var body: some View {
        OnboardingCard {
            Text(day.title)
                .cardTitle()
                .accessibilityAddTraits(.isHeader)
                .onboardingRow(isFirst: true)
            if day.isChecklist {
                ExampleChecklist(items: day.items)
            } else {
                if let tint = day.items.first?.tint {
                    DayStrip(marks: day.items.map(\.minutes), tint: tint)
                        .padding(.horizontal, Spacing.xxl)
                        .padding(.bottom, Spacing.xl)
                }
                ForEach(day.items.prefix(Self.maximumRows)) { item in
                    HStack {
                        OnboardingRowLabel(title: item.title, detail: item.detail)
                        Spacer(minLength: Spacing.md)
                        Text(verbatim: ClockTime.text(item.minutes))
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    .onboardingRow()
                }
                if day.items.count > Self.maximumRows {
                    Text("\(day.items.count - Self.maximumRows) more")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                        .onboardingRow()
                }
            }
        }
    }
}

/// Rows that check off with a tap, as My Meds does in the Journal.
private struct ExampleChecklist: View {
    let items: [ExampleDay.Item]
    @State private var taken: Set<Int> = [0]

    var body: some View {
        ForEach(items) { item in
            let isTaken = taken.contains(item.id)
            Button {
                withAnimation(.snappy) { taken.formSymmetricDifference([item.id]) }
            } label: {
                HStack(spacing: Spacing.xl) {
                    MedSlotCheck(state: isTaken ? .taken : .pending, due: true)
                    OnboardingRowLabel(title: item.title, detail: item.detail)
                    Spacer(minLength: Spacing.md)
                    Text(verbatim: ClockTime.text(item.minutes))
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                }
                .onboardingRow()
            }
            .buttonStyle(PressableCardStyle(scale: 1))
            .accessibilityAddTraits(isTaken ? [.isSelected] : [])
        }
        .sensoryFeedback(.success, trigger: taken.count) { $1 > $0 }
    }
}

private struct ExampleReminderCard: View {
    let reminder: ExampleDay.Reminder

    var body: some View {
        OnboardingCard {
            Text("A reminder, if you want one")
                .cardTitle()
                .accessibilityAddTraits(.isHeader)
                .onboardingRow(isFirst: true)
            ReminderPreview(title: reminder.title, message: reminder.message, time: reminder.time)
                .onboardingRow()
        }
    }
}
