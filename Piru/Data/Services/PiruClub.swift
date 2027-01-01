import Foundation

/// Piru Pro: entitlements, pre-Pro 30-day grace, Founder status, and StoreKit product IDs.
///
/// Membership is granted by an active Piru Pro subscription (`annual` or `monthly`) or the
/// one-time "Everything, Forever" purchase; both are read through ``SkinShop``.
/// Core logging, curves, interactions, tolerance, Sleep Horizon, reminders, sync, and backups
/// stay free for everyone.
@MainActor
enum PiruClub {
    /// Whether Piru Pro is sold in App Store builds.
    nonisolated static let isOnSale = true

    /// First iOS build number carrying Piru Pro (v1.19 shipped as build 105).
    nonisolated static let proLaunchBuild = 106

    /// First macOS marketing version carrying Piru Pro.
    nonisolated static let proLaunchVersion = (major: 1, minor: 20)

    /// Automatic 30-day gift window for pre-1.20 installs.
    nonisolated static let graceDuration: TimeInterval = 30 * 86_400

    nonisolated enum Standing: Equatable, Sendable {
        /// Non-billing Apple distribution (TestFlight or direct Mac download) or debug override.
        case open
        /// Active Piru Pro subscription or Everything, Forever purchase.
        case member
        /// Automatic 30-day gift for pre-1.20 existing installs; no billing trial started.
        case grace(daysLeft: Int)
        /// Free tier.
        case visitor
    }

    #if DEBUG
        /// Scoped task-local standing override for parallel unit tests.
        @TaskLocal nonisolated static var testingStanding: Standing?
        /// Scoped task-local Founder override for parallel unit tests.
        @TaskLocal nonisolated static var testingIsFounder: Bool?
        /// Scoped task-local Everything, Forever override for parallel unit tests.
        @TaskLocal nonisolated static var testingHasEverything: Bool?
    #endif

    static var standing: Standing {
        #if DEBUG
            if let override = debugStandingOverride { return override }
        #endif
        #if os(Android)
            return .visitor
        #else
            guard isOnSale, SkinShop.shared.sellsSkins else { return .open }
            if isMember(owning: SkinShop.shared.owned) { return .member }
            syncPreProGrantIfNeeded()
            if let daysLeft = currentGraceDaysRemaining() {
                return .grace(daysLeft: daysLeft)
            }
            return .visitor
        #endif
    }

    /// Whether Piru Pro features are currently open for the active UI session.
    ///
    /// True for `.open`, `.member`, `.grace`, and while the guided-tour demo journal is active
    /// (unless `#if DEBUG` explicitly forced `.visitor`). Always `false` on Android.
    static var isOpen: Bool {
        #if DEBUG
            if let override = debugStandingOverride { return override != .visitor }
        #endif
        #if os(Android)
            return false
        #else
            if DemoJournal.shared.isShowing { return true }
            return standing != .visitor
        #endif
    }

    /// Whether the cosmetics sold only with Everything, Forever are open: the scenes behind
    /// Piru and the recolored app icons. A subscription and the 30-day gift leave them closed.
    static var hasEverything: Bool {
        #if DEBUG
            if let testingHasEverything { return testingHasEverything }
            if debugStandingOverride == .open { return true }
        #endif
        #if os(Android)
            return false
        #else
            if DemoJournal.shared.isShowing { return true }
            return standing == .open || SkinShop.shared.ownsEverything
        #endif
    }

    /// Whether the user holds a paid Piru Pro subscription or Everything, Forever.
    static var isPaidMember: Bool {
        #if DEBUG
            if let override = debugStandingOverride { return override == .member }
        #endif
        #if os(Android)
            return false
        #else
            return isMember(owning: SkinShop.shared.owned)
        #endif
    }

    /// Whether this install qualifies as a pre-1.20 Founder (keeps the Founder app icon forever).
    static var isFounder: Bool {
        #if DEBUG
            if let testingIsFounder { return testingIsFounder }
            if ProcessInfo.processInfo.arguments.contains("-piruFounder") { return true }
        #endif
        #if os(Android)
            return false
        #else
            if Defaults[.proIsFounder] { return true }
            if isPreProInstall {
                Defaults[.proIsFounder] = true
                return true
            }
            return false
        #endif
    }

    /// Whether this install predates Piru Pro (v1.20 / build 106).
    static var isPreProInstall: Bool {
        #if os(Android)
            false
        #else
            isPreProInstall(
                originalAppVersion: effectiveOriginalAppVersion,
                firstBuild: InstallRecord.firstBuild,
                hasRecordedInstall: Defaults.contains(.installFirstBuild),
                hasCompletedOnboarding: Defaults[.hasCompletedOnboarding],
            )
        #endif
    }

    /// Whether the verified App Store receipt itself proves a pre-1.20 acquisition.
    static var isPreProAppTransaction: Bool {
        #if os(Android)
            false
        #else
            isPreProVersion(effectiveOriginalAppVersion)
        #endif
    }

    /// Persists Founder status and anchors the 30-day grace clock on a pre-Pro user's first
    /// 1.20 launch. Safe to call repeatedly.
    static func syncPreProGrantIfNeeded(now: Date = .now, defaults: UserDefaults = .standard) {
        #if !os(Android)
            guard isPreProInstall else { return }
            syncPreProGrant(isPrePro: true, now: now, defaults: defaults)
        #endif
    }

    /// Pure persistence helper for Founder status and 30-day grace anchoring.
    nonisolated static func syncPreProGrant(isPrePro: Bool, now: Date = .now, defaults: UserDefaults) {
        guard isPrePro else { return }
        if !defaults[.proIsFounder] {
            defaults[.proIsFounder] = true
        }
        if defaults[.proGraceStartedAt] == nil {
            defaults[.proGraceStartedAt] = now
        }
    }

    /// Parses an Apple `AppTransaction.originalAppVersion` value in either format:
    /// - iOS integer `CFBundleVersion` (`< proLaunchBuild`, positive integers only)
    /// - macOS dotted `CFBundleShortVersionString` (`(major, minor) < (1, 20)`)
    nonisolated static func isPreProVersion(_ version: String?) -> Bool {
        guard let raw = version?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        if raw.contains(".") {
            let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count >= 2,
                  let major = Int(parts[0]), major >= 0,
                  let minor = Int(parts[1]), minor >= 0
            else { return false }
            return major < proLaunchVersion.major
                || (major == proLaunchVersion.major && minor < proLaunchVersion.minor)
        }
        guard let build = Int(raw), build > 0 else { return false }
        return build < proLaunchBuild
    }

    /// Determines whether an install predates Piru Pro from verified receipt metadata with
    /// local `InstallRecord` fallback when `originalAppVersion` is unavailable.
    nonisolated static func isPreProInstall(
        originalAppVersion: String?,
        firstBuild: Int,
        hasRecordedInstall: Bool = true,
        hasCompletedOnboarding: Bool = false,
    ) -> Bool {
        if let originalAppVersion,
           !originalAppVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return isPreProVersion(originalAppVersion)
        }
        if firstBuild > 0 {
            return firstBuild < proLaunchBuild
        }
        // Installs predating InstallRecord stored firstBuild = 0 when onboarding was already done.
        return hasRecordedInstall && hasCompletedOnboarding
    }

    /// The day the 30-day gift ends, once its clock has started.
    static var giftEndDate: Date? {
        Defaults[.proGraceStartedAt]?.addingTimeInterval(graceDuration)
    }

    /// Whether this install had the 30-day gift and it has run out without a purchase.
    static var giftHasEnded: Bool {
        #if os(Android)
            false
        #else
            giftHasEnded(startedAt: Defaults[.proGraceStartedAt], isPaidMember: isPaidMember)
        #endif
    }

    nonisolated static func giftHasEnded(startedAt: Date?, isPaidMember: Bool, now: Date = .now) -> Bool {
        guard let startedAt, !isPaidMember else { return false }
        return graceDaysRemaining(startedAt: startedAt, now: now) == nil
    }

    /// Remaining whole days (rounded up, minimum 1) in a 30-day grace window, or `nil` once expired.
    nonisolated static func graceDaysRemaining(startedAt: Date, now: Date = .now) -> Int? {
        let elapsed = max(0, now.timeIntervalSince(startedAt))
        let remaining = graceDuration - elapsed
        guard remaining > 0 else { return nil }
        return max(1, Int(ceil(remaining / 86_400)))
    }

    nonisolated static func isMember(owning products: Set<String>) -> Bool {
        !products.isDisjoint(with: ClubProducts.all) || products.contains(SkinProducts.everything)
    }

    // MARK: - Helpers

    /// Original app version from ``SkinShop``, filtering Xcode StoreKit's synthetic `"1.0"`
    /// placeholder in local development builds unless explicitly overridden via launch argument.
    private static var effectiveOriginalAppVersion: String? {
        let shop = SkinShop.shared
        guard let version = shop.originalAppVersion else { return nil }
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-piruOriginalAppVersion") {
                return version
            }
            if shop.handover.channel == .development, version == "1.0" {
                return nil
            }
        #endif
        return version
    }

    private static func currentGraceDaysRemaining(now: Date = .now) -> Int? {
        #if DEBUG
            // When QA explicitly overrides `-piruOriginalAppVersion` to a post-Pro version, ignore
            // any previously persisted grace timestamp on this simulator.
            if ProcessInfo.processInfo.arguments.contains("-piruOriginalAppVersion"), !isPreProInstall {
                return nil
            }
        #endif
        guard let startedAt = Defaults[.proGraceStartedAt] else { return nil }
        return graceDaysRemaining(startedAt: startedAt, now: now)
    }

    #if DEBUG
        private static var debugStandingOverride: Standing? {
            if let testingStanding { return testingStanding }
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-piruClub"), args.indices.contains(i + 1) {
                switch args[i + 1] {
                case "open": return .open
                case "member": return .member
                case "grace": return .grace(daysLeft: 30)
                case "visitor": return .visitor
                default: break
                }
            }
            return nil
        }
    #endif
}

/// The feature someone was on when the Piru Pro sheet opened. The sheet leads with it.
nonisolated enum ClubLead: String, Codable, Hashable, Sendable {
    case calibration
    case weekEffects
    case comparisons
    case appointmentSummary
    case publicLink
    case wardrobe
    case scenery
    case appIcons
    /// Raised by the app itself, once, after the first compared week in What Changed?.
    case firstWeek

    /// Whether the feature comes only with Everything, Forever, so the sheet offers that alone.
    var comesWithEverything: Bool {
        self == .scenery || self == .appIcons
    }
}

/// App Store product identifiers of the two Piru Pro subscriptions.
/// Identifiers retain `.club.` to match live App Store Connect products.
nonisolated enum ClubProducts {
    static let monthly = "\(AppIdentity.bundleID).club.monthly"
    static let annual = "\(AppIdentity.bundleID).club.annual"
    static let all = [annual, monthly]
}
