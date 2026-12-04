#if !os(Android)
    import Foundation
    import StoreKit
    import SwiftData
    import SwiftUI
    #if os(iOS)
        import UIKit
    #else
        import AppKit
    #endif

    /// When Piru asks for an App Store rating. The ask is the system's own review
    /// prompt (App Review allows no other), raised a moment after a dose is logged.
    /// It asks twice at most: four days after the first launch, then a month
    /// later, then never again. Only App Store builds ask, never on a launch that
    /// already raised a sheet, and the system may still decline to show either ask.
    @MainActor
    enum ReviewPrompt {
        private enum Key {
            static let firstSeen = "reviewPrompt.firstSeen"
            static let lastAsked = "reviewPrompt.lastAsked"
            static let askCount = "reviewPrompt.askCount"
        }

        private enum Threshold {
            static let daysInUse = 4.0
            static let doses = 5
            static let daysBetweenAsks = 30.0
            static let asks = 2
        }

        /// Where Settings sends someone who wants to rate on their own.
        static let writeReviewURL = URL(string: "\(AppIdentity.appStoreURL.absoluteString)?action=write-review")!

        /// Dates the install's first launch with this prompt in it, so the wait
        /// counts from when the app was in use.
        static func recordFirstLaunch() {
            let defaults = UserDefaults.standard
            if defaults.object(forKey: Key.firstSeen) == nil {
                defaults.set(Date.now, forKey: Key.firstSeen)
            }
        }

        static func isDue(in context: ModelContext, now: Date = .now) -> Bool {
            let defaults = UserDefaults.standard
            #if DEBUG
                // Debug builds raise it only on request, like the launch sheets.
                guard defaults.bool(forKey: "piruShowTips"), !ScreenshotTour.isRequested else { return false }
            #endif
            #if !DEBUG
                // TestFlight shows no prompt, and an ask there would still count.
                guard SkinShop.shared.handover.channel == .appStore else { return false }
            #endif
            guard !LaunchPick.shared.raisedSheet else { return false }
            guard let firstSeen = defaults.object(forKey: Key.firstSeen) as? Date,
                  now.timeIntervalSince(firstSeen) >= Threshold.daysInUse * 86400 else { return false }
            guard defaults.integer(forKey: Key.askCount) < Threshold.asks else { return false }
            if let lastAsked = defaults.object(forKey: Key.lastAsked) as? Date,
               now.timeIntervalSince(lastAsked) < Threshold.daysBetweenAsks * 86400 { return false }
            return ((try? context.fetchCount(FetchDescriptor<DoseEntry>())) ?? 0) >= Threshold.doses
        }

        static func markAsked(now: Date = .now) {
            let defaults = UserDefaults.standard
            defaults.set(now, forKey: Key.lastAsked)
            defaults.set(defaults.integer(forKey: Key.askCount) + 1, forKey: Key.askCount)
        }
    }

    /// Raises the review prompt after a dose is logged, once the quick-log sheet
    /// is gone and only while the app is in front with nothing else presented.
    struct ReviewPromptModifier: ViewModifier {
        @Environment(\.modelContext) private var modelContext
        @Environment(\.appNavigator) private var navigator
        @Environment(\.requestReview) private var requestReview

        /// Read when the sleep ends: a captured `scenePhase` still says what it was when the task began.
        private static var appIsInFront: Bool {
            #if os(iOS)
                UIApplication.shared.applicationState == .active
            #else
                NSApplication.shared.isActive
            #endif
        }

        /// Long enough for the quick-log sheet to slide away and the journal to settle.
        private static let afterLogDelay: Duration = .seconds(2)

        func body(content: Content) -> some View {
            content
                .task(id: DoseLogService.shared.dosesLogged) {
                    guard DoseLogService.shared.dosesLogged > 0 else { return }
                    try? await Task.sleep(for: Self.afterLogDelay)
                    guard !Task.isCancelled, Self.appIsInFront, navigator.sheetStack.isEmpty else { return }
                    guard ReviewPrompt.isDue(in: modelContext) else { return }
                    ReviewPrompt.markAsked()
                    requestReview()
                }
        }
    }
#endif
