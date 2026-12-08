import SwiftUI

/// Sync, offered once and left off unless the user turns it on. It comes before import, so a second
/// device can bring the journal over before anything else is added. Shown only in a build that
/// syncs (``SyncCoordinator/isConfigured``); Settings ▸ Sharing turns it on and off later.
///
/// When sync is on elsewhere on this account, the step says on how many devices, and Turn On Sync
/// joins them and stays here until one answers; after 30 s it says it is waiting and offers a code.
struct OnboardingSyncStep: View {
    @Environment(\.onboardingNav) private var nav
    @AppStorage(SyncCoordinator.enabledKey) private var syncOn = false
    @State private var joining = false
    /// Turn On Sync is joining the account's journal: the wait is written when it returns, so the
    /// footer shows no button until then.
    @State private var turningOn = false
    @State private var model = SyncDevicesModel.shared
    @AppStorage(SyncCoordinator.sameAccountSinceKey) private var since: Double = 0
    @State private var waitedFor: Double = 0

    private var hasWaited: Bool {
        since > 0 && waitedFor == since
    }

    var body: some View {
        OnboardingLayout(
            title: "Sync your journal",
            subtitle: "Keep your journal on your other devices, and share it with people you choose. Sync stays off until you turn it on.",
        ) {
            OnboardingIconHero(symbol: "arrow.triangle.2.circlepath")
        } mid: {
            VStack(spacing: 18) {
                if model.accountDevices > 0, !syncOn {
                    SyncAccountDevicesLine(count: model.accountDevices)
                        .font(.headline)
                        .padding(.horizontal, Spacing.xxxl)
                }
                OnboardingBulletRow(
                    symbol: "lock.shield",
                    title: "Sealed on this device",
                    detail: "Each change is encrypted here and sealed to your other devices and the people you share with.",
                )
                OnboardingBulletRow(
                    symbol: "tray.and.arrow.down",
                    title: "Deleted once delivered",
                    detail: "Piru's relay only passes sealed changes along and deletes each one once it's delivered, so neither Piru nor anyone in between can read or change them.",
                )
                OnboardingBulletRow(
                    symbol: "person.2",
                    title: "You choose who",
                    detail: "Your other devices join once sync is on there too. A person sees your journal only after you share it with them.",
                )
            }
            .onboardingGroupedCard()
            .padding(.horizontal, Spacing.xxxl)
            .padding(.top, 28)
        } footer: {
            if turningOn {
                ProgressView()
            } else if syncOn, since > 0, !hasWaited {
                HStack(spacing: Spacing.md) {
                    ProgressView()
                    Text("Joining your journal…")
                }
                .foregroundStyle(Theme.secondaryLabel)
            } else if syncOn {
                if hasWaited {
                    Text("Waiting for your other device. Open Piru there.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.secondaryLabel)
                    GlassPillButton(title: "Join with a Code", prominence: .neutral) { joining = true }
                }
                GlassPillButton(title: "Continue", action: nav.advance)
            } else {
                GlassPillButton(title: "Turn On Sync") {
                    let joinsAccount = model.accountDevices > 0
                    turningOn = joinsAccount
                    syncOn = true
                    Task(name: "Turn on sync") {
                        await SyncCoordinator.shared.applySwitch()
                        turningOn = false
                    }
                    if !joinsAccount {
                        nav.advance()
                    }
                }
                GlassPillButton(title: "Join with a Code", prominence: .neutral) { joining = true }
                GlassPillButton(title: "Not Now", prominence: .neutral, action: nav.advance)
            }
        }
        .task { await model.loadAccount() }
        .task(id: since) { waitedFor = await SyncSameAccountWait.waited(since: since) }
        // A welcome answered the join: the journal is on its way, so onboarding goes on.
        .onChange(of: since) { old, new in
            if old > 0, new == 0, syncOn {
                nav.advance()
            }
        }
        // Onboarding covers the app's own sheets, so it presents the join screen itself. A Mac
        // sheet sizes to its content and a List has none, so it takes the frame the app's other
        // sheets get from SheetStackPresenter.
        .sheet(isPresented: $joining) {
            NavigationStack {
                SyncJoinView()
            }
            #if os(macOS)
            .frame(minWidth: 520, idealWidth: 640, minHeight: 480, idealHeight: 720)
            #endif
        }
    }
}
