import SwiftUI

/// The first entry, listed back, with one offer: the next morning, once.
struct OnboardingLoggedScreen: View {
    @Environment(OnboardingFlow.self) private var flow

    var body: some View {
        OnboardingPage(Text("Logged")) {
            OnboardingCard {
                ForEach(flow.logged) { line in
                    HStack {
                        OnboardingRowLabel(title: line.title, detail: line.detail, tint: line.tint)
                        Spacer(minLength: Spacing.md)
                        Text(line.time, format: .dateTime.hour().minute())
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    .onboardingRow(isFirst: line.id == flow.logged.first?.id)
                }
                OnboardingAddRow(title: "Add Another") { flow.logAnother() }
            }
            MorningReminderCard()
        } footer: {
            GlassPillButton(title: "Open My Journal") { flow.finish() }
        }
    }
}

/// Tomorrow's one notification as it will look, and the button that asks for it.
private struct MorningReminderCard: View {
    private enum Offer {
        case open
        case asking
        case set
        case refused
    }

    @State private var offer = Offer.open

    var body: some View {
        OnboardingCard {
            ReminderPreview(
                title: "Piru", message: MorningReminder.title,
                time: MorningReminder.fireDate().formatted(.dateTime.weekday().hour().minute()),
            )
            .onboardingRow(isFirst: true)
            switch offer {
            case .open, .asking:
                Button {
                    offer = .asking
                    Task(name: "Schedule the first morning's reminder") {
                        offer = await MorningReminder.schedule() ? .set : .refused
                    }
                } label: {
                    Text("Remind Me Once")
                        .fontWeight(.medium)
                        .foregroundStyle(Theme.accent)
                        .onboardingRow()
                }
                .buttonStyle(PressableCardStyle(scale: 1))
                .disabled(offer == .asking)
            case .set:
                Label("Set for tomorrow, once", systemImage: "checkmark")
                    .foregroundStyle(Color.successText)
                    .onboardingRow()
            case .refused:
                Text("Notifications are off for Piru. You can turn them on in Settings.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .onboardingRow()
            }
        }
        .animation(.snappy, value: offer)
    }
}
