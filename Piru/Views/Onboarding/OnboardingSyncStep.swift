import SwiftUI

/// Sync, offered once and left off unless the user turns it on. It comes before import, so a second
/// device can bring the journal over before anything else is added. Shown only in a build that
/// syncs (``SyncCoordinator/isConfigured``); Settings ▸ Sharing turns it on and off later.
struct OnboardingSyncStep: View {
    @Environment(\.onboardingNav) private var nav
    @AppStorage(SyncCoordinator.enabledKey) private var syncOn = false
    @State private var joining = false

    var body: some View {
        OnboardingLayout(
            title: "Sync your journal",
            subtitle: "Keep your journal on your other devices, and share it with people you choose. Sync stays off until you turn it on.",
        ) {
            OnboardingIconHero(symbol: "arrow.triangle.2.circlepath")
        } mid: {
            VStack(spacing: 18) {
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
            if syncOn {
                GlassPillButton(title: "Continue", action: nav.advance)
            } else {
                GlassPillButton(title: "Turn On Sync") {
                    syncOn = true
                    Task(name: "Turn on sync") { await SyncCoordinator.shared.applySwitch() }
                    nav.advance()
                }
                GlassPillButton(title: "Join with a Code", prominence: .neutral) { joining = true }
                GlassPillButton(title: "Not Now", prominence: .neutral, action: nav.advance)
            }
        }
        // Onboarding covers the app's own sheets, so it presents the join screen itself.
        .sheet(isPresented: $joining) {
            NavigationStack {
                SyncJoinView()
            }
        }
    }
}
