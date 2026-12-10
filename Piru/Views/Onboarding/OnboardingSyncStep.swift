import SwiftUI

/// Your other devices, offered once. It comes before import, so a second device can bring the
/// journal over before anything else is added. Shown only in a build that sends and receives
/// (``SyncCoordinator/isConfigured``); Settings ▸ Devices & Backup ▸ Your Devices has it later.
///
/// When the Apple Account already has the journal on other devices, the step says on how many,
/// and its button adds this one and stays here until one answers; after 30 s it says it is
/// waiting and offers a code. Otherwise it offers the code alone.
struct OnboardingSyncStep: View {
    @Environment(\.onboardingNav) private var nav
    @AppStorage(SyncCoordinator.enabledKey) private var isOn = false
    @State private var connecting = false
    /// This device holds entries and the account has a journal: the merge question is up.
    @State private var askingMerge = false
    /// The button is adding this device to the account's journal: the wait is written when it
    /// returns, so the footer shows no button until then.
    @State private var turningOn = false
    @State private var model = SyncDevicesModel.shared
    @AppStorage(SyncCoordinator.sameAccountSinceKey) private var since: Double = 0
    @State private var waitedFor: Double = 0

    private var hasWaited: Bool {
        since > 0 && waitedFor == since
    }

    private var onAccount: Bool {
        model.accountDevices > 0
    }

    var body: some View {
        OnboardingLayout(
            title: onAccount ? "Your journal is on your other devices" : "Have Piru on another device?",
            subtitle: onAccount
                ? "This device is signed in to the same Apple Account."
                : "Bring your journal over with a code from that device.",
        ) {
            OnboardingIconHero(symbol: "laptopcomputer.and.iphone")
        } mid: {
            VStack(spacing: 18) {
                if onAccount, !isOn {
                    SyncAccountDevicesLine(count: model.accountDevices)
                        .font(.headline)
                        .padding(.horizontal, Spacing.xxxl)
                }
                OnboardingBulletRow(
                    symbol: "lock.shield",
                    title: "Encrypted end to end",
                    detail: "Only your devices and the people you share with can read your journal.",
                )
                OnboardingBulletRow(
                    symbol: "person.2",
                    title: "You choose who",
                    detail: "A person sees your journal only after you share it with them.",
                )
            }
            .onboardingGroupedCard()
            .padding(.horizontal, Spacing.xxxl)
            .padding(.top, 28)
        } footer: {
            if turningOn {
                ProgressView()
            } else if isOn, since > 0, !hasWaited {
                HStack(spacing: Spacing.md) {
                    ProgressView()
                    Text("Getting your journal…")
                }
                .foregroundStyle(Theme.secondaryLabel)
            } else if isOn {
                if hasWaited {
                    Text("Waiting for your other device. Open Piru there.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.secondaryLabel)
                    GlassPillButton(title: "Connect with a Code", prominence: .neutral) { connecting = true }
                }
                GlassPillButton(title: "Continue", action: nav.advance)
            } else if onAccount {
                GlassPillButton(title: ThisDevice.add) {
                    turningOn = true
                    isOn = true
                    Task(name: "Add this device to the account's journal") {
                        await SyncCoordinator.shared.applySwitch()
                        // A journal restored on the way here: nothing is sent until the question
                        // is answered.
                        askingMerge = await SyncCoordinator.shared.accountMerge != nil
                        turningOn = false
                    }
                }
                GlassPillButton(title: "Connect with a Code", prominence: .neutral) { connecting = true }
                GlassPillButton(title: "Not Now", prominence: .neutral, action: nav.advance)
            } else {
                GlassPillButton(title: "Connect with a Code") { connecting = true }
                GlassPillButton(title: "Not Now", prominence: .neutral, action: nav.advance)
            }
        }
        .task { await model.loadAccount() }
        .task(id: since) { waitedFor = await SyncSameAccountWait.waited(since: since) }
        // A welcome answered: the journal is on its way, so onboarding goes on.
        .onChange(of: since) { old, new in
            if old > 0, new == 0, isOn {
                nav.advance()
            }
        }
        // A code connected this device: the same.
        .onChange(of: connecting) { _, open in
            if !open, isOn, since == 0 {
                nav.advance()
            }
        }
        // Onboarding covers the app's own sheets, so it presents the code screen and the merge
        // question itself. A Mac sheet sizes to its content and a List has none, so it takes the
        // frame the app's other sheets get from SheetStackPresenter.
        .sheet(isPresented: $connecting) {
            NavigationStack {
                SyncJoinView()
            }
            #if os(macOS)
            .frame(minWidth: 520, idealWidth: 640, minHeight: 480, idealHeight: 720)
            #endif
        }
        .sheet(isPresented: $askingMerge) {
            NavigationStack {
                SyncAccountMergeView()
            }
            #if os(macOS)
            .frame(minWidth: 520, idealWidth: 640, minHeight: 480, idealHeight: 720)
            #endif
        }
    }
}
