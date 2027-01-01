#if DEBUG
    import SwiftUI

    extension ScreenshotTour {
        // MARK: - Hosted Overlays

        /// SwiftUI-hosted covers and sheets for screens outside `AppNavigator`
        /// (first-run onboarding and Settings sub-screens), sharing the root's
        /// skin, model container, and appearance on both iOS and macOS.
        @Observable
        @MainActor
        final class HostState {
            static let shared = HostState()

            struct OnboardingPresentation: Identifiable {
                let id = UUID()
                let flow: OnboardingFlow
            }

            enum SettingsDetail {
                case notifications
                case journal
                case privacy
                case tabs
                case yourBody
                case about
                case mutedInteractions
                case entryTimes
                case hiddenTimeline
                case decoyJournal
                case syncServer
                case yourDevices
                case substanceDatabase
                case customSubstanceNew
                case medFormNew
                case reconstitutionBPC157
            }

            struct SettingsPresentation: Identifiable {
                let id = UUID()
                let screen: SettingsDetail
            }

            var onboarding: OnboardingPresentation?
            var settings: SettingsPresentation?
        }

        /// Attached to `ContentView` in `PiruApp` (DEBUG only) so `Stage` can
        /// present onboarding and Settings sub-screens in the live environment.
        struct HostModifier: ViewModifier {
            @State private var host = HostState.shared

            func body(content: Content) -> some View {
                #if os(iOS)
                    content
                        .fullScreenCover(item: $host.onboarding) { presentation in
                            OnboardingView(stagedFlow: presentation.flow)
                        }
                        .sheet(item: $host.settings) { presentation in
                            settingsSheet(presentation.screen)
                        }
                #else
                    content
                        .sheet(item: $host.onboarding) { presentation in
                            OnboardingView(stagedFlow: presentation.flow)
                        }
                        .sheet(item: $host.settings) { presentation in
                            settingsSheet(presentation.screen)
                        }
                #endif
            }

            @ViewBuilder
            private func settingsSheet(_ screen: HostState.SettingsDetail) -> some View {
                switch screen {
                case .customSubstanceNew:
                    CustomSubstanceFormView()
                case .medFormNew:
                    MedFormView()
                case .reconstitutionBPC157:
                    ReconstitutionCalculatorSheet(
                        defaults: SubstanceLibrary.lookup("BPC-157").map {
                            ReconstitutionDefaults.forSubstance($0)
                        } ?? .standard,
                    )
                default:
                    NavigationStack {
                        switch screen {
                        case .notifications: NotificationSettingsView()
                        case .journal: JournalSettingsView()
                        case .privacy: PrivacySettingsView()
                        case .tabs: TabsSettingsView()
                        case .yourBody: YourBodyView()
                        case .about: AboutView()
                        case .mutedInteractions: MutedInteractionsSettingsView()
                        case .entryTimes: EntryTimesSettingsView()
                        case .hiddenTimeline: HiddenTimelineSubstancesView()
                        case .decoyJournal: DecoyJournalView()
                        case .syncServer: SyncServerView()
                        case .yourDevices: YourDevicesView()
                        case .substanceDatabase: SubstanceDatabaseView()
                        case .customSubstanceNew, .medFormNew, .reconstitutionBPC157: EmptyView()
                        }
                    }
                }
            }
        }

        // MARK: - Wallpaper

        /// The root under `-piruWallpapers`: the skin's backdrop and nothing
        /// else. Decorations are forced on by naming the skin, and the home
        /// indicator is hidden so the capture is the scene alone. The status
        /// bar is hidden by the app root, outside the view `SkinnedRoot`
        /// re-creates per skin: re-registering the preference on every skin
        /// change left the simulator's Dynamic Island painted black in one
        /// capture out of eight.
        struct WallpaperCanvas: View {
            @State private var skins = SkinStore.shared

            var body: some View {
                SkinBackdrop(skin: skins.current)
                    .ignoresSafeArea()
                    .persistentSystemOverlays(.hidden)
            }
        }
    }
#endif
