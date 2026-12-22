import SwiftUI

/// The journal on another device of yours. When the Apple Account already has
/// it, the button adds this device and stays here until one answers; after 30 s
/// it says it is waiting and offers a code. Otherwise it offers the code alone.
struct OnboardingSyncScreen: View {
    @Environment(OnboardingFlow.self) private var flow
    @AppStorage(SyncCoordinator.enabledKey) private var isOn = false
    @AppStorage(SyncCoordinator.sameAccountSinceKey) private var since: Double = 0
    @State private var model = SyncDevicesModel.shared
    @State private var waitedFor: Double = 0
    /// The button is adding this device to the account's journal: the wait is
    /// written when it returns, so the footer shows no button until then.
    @State private var turningOn = false
    @State private var sheet: SyncSheet?

    private enum SyncSheet: Identifiable {
        case code
        /// This device holds entries and the account has a journal.
        case merge

        var id: Self {
            self
        }
    }

    private var onAccount: Bool {
        model.accountDevices > 0
    }

    var body: some View {
        OnboardingPage(
            Text(onAccount ? "Your journal is on your other devices" : "Open Piru on your other device"),
            artwork: .devices,
        ) {
            if onAccount {
                SyncAccountDevicesLine(count: model.accountDevices)
                    .padding(.horizontal, Spacing.xs)
            } else {
                Text("Settings, Devices & Backup, Your Devices shows a code there.")
                    .padding(.horizontal, Spacing.xs)
            }
            Label {
                Text("Encrypted end to end")
            } icon: {
                Image(systemName: "lock.fill")
            }
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryLabel)
            .padding(.horizontal, Spacing.xs)
        } footer: {
            SyncFooter(
                stage: stage, onAdd: addThisDevice, onCode: { sheet = .code }, onContinue: { flow.finish() },
            )
        }
        .task { await model.loadAccount() }
        .task(id: since) { waitedFor = await SyncSameAccountWait.waited(since: since) }
        // Another device answered: the journal is on its way.
        .onChange(of: since) { old, new in
            if old > 0, new == 0, isOn { flow.finish() }
        }
        .sheet(item: $sheet) {
            // A code connected this device: the same.
            if isOn, since == 0 { flow.finish() }
        } content: { sheet in
            NavigationStack {
                switch sheet {
                case .code: SyncJoinView()
                case .merge: SyncAccountMergeView()
                }
            }
            #if os(macOS)
            .frame(minWidth: 520, idealWidth: 640, minHeight: 480, idealHeight: 720)
            #endif
        }
    }

    private var stage: SyncFooter.Stage {
        if turningOn { return .turningOn }
        guard isOn else { return onAccount ? .offersAccount : .offersCode }
        guard since > 0 else { return .connected }
        return waitedFor == since ? .stillWaiting : .waiting
    }

    private func addThisDevice() {
        turningOn = true
        isOn = true
        Task(name: "Add this device to the account's journal") {
            await SyncCoordinator.shared.applySwitch()
            // Nothing is sent until the merge question is answered.
            if await SyncCoordinator.shared.accountMerge != nil { sheet = .merge }
            turningOn = false
        }
    }
}

private struct SyncFooter: View {
    enum Stage {
        case offersCode
        case offersAccount
        case turningOn
        case waiting
        case stillWaiting
        case connected
    }

    let stage: Stage
    let onAdd: () -> Void
    let onCode: () -> Void
    let onContinue: () -> Void

    var body: some View {
        switch stage {
        case .offersCode:
            GlassPillButton(title: "Connect with a Code", action: onCode)
        case .offersAccount:
            GlassPillButton(title: ThisDevice.add, action: onAdd)
            OnboardingLinkButton(title: "Connect with a Code", action: onCode)
        case .turningOn, .waiting:
            HStack(spacing: Spacing.md) {
                ProgressView()
                Text("Getting your journal…")
            }
            .foregroundStyle(Theme.secondaryLabel)
            .frame(minHeight: IconSize.touchTarget)
        case .stillWaiting:
            Text("Waiting for your other device. Open Piru there.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryLabel)
            GlassPillButton(title: "Connect with a Code", prominence: .neutral, action: onCode)
            OnboardingLinkButton(title: "Continue", action: onContinue)
        case .connected:
            GlassPillButton(title: "Open My Journal", action: onContinue)
        }
    }
}
