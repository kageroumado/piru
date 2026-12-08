import SwiftUI

/// One of the journal's devices: when it was added and last synced, and Remove for any device
/// but this one.
struct SyncDeviceDetailView: View {
    let member: SyncMembershipRecord.Member
    let isThisDevice: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var removing = false
    @State private var model = SyncDevicesModel.shared

    var body: some View {
        List {
            Section {
                VStack(spacing: Spacing.md) {
                    OnboardingIconHero(symbol: member.symbol, size: 64)
                    Text(verbatim: member.displayName)
                        .font(.title3.weight(.semibold))
                    if isThisDevice {
                        Text("This Device")
                            .captionSecondary()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.md)
            }
            .listRowBackground(Color.clear)

            Section {
                LabeledContent("Added") {
                    Text(member.addedDate, format: .dateTime.day().month().year())
                }
                if let synced = isThisDevice ? SyncActivity.lastPass : SyncActivity.lastHeard(from: member.device) {
                    LabeledContent("Last Synced") {
                        Text(synced, format: .relative(presentation: .named))
                    }
                }
            }
            .listRowBackground(CardBackground())

            if !isThisDevice {
                Section {
                    Button("Remove", role: .destructive) { removing = true }
                        .frame(maxWidth: .infinity)
                        .disabled(model.isBusy)
                } footer: {
                    if model.actionFailed {
                        SyncFailureLine(text: "That didn't work. Check your connection and try again.")
                    }
                }
                .listRowBackground(CardBackground())
            }
        }
        .themedPage()
        .inlineNavigationTitle()
        .confirmationDialog(
            String(localized: "Remove \(member.displayName)?"), isPresented: $removing, titleVisibility: .visible,
        ) {
            Button("Remove", role: .destructive) {
                Task(name: "Remove a device") {
                    if await model.remove(member.device) {
                        dismiss()
                    }
                }
            }
        } message: {
            Text("It stops getting changes from this journal. What's already on it stays there.")
        }
    }
}
