import Foundation

/// Capability hook for Effect Engine v3.2 advanced features (7-Day Effects Insights,
/// on-device EB-MAP calibration, Apple Health calibration, and Sleep Horizon).
///
/// Mirrors ``PiruClub``: while ``PiruClub/isOnSale`` is `false` (no App Store Connect
/// subscription products live yet) and ``enforcesGate`` is `false`, every capability
/// stays unlocked so no user is gated behind an unlaunched subscription. Once Club
/// subscriptions exist in App Store Connect and ``PiruClub/isOnSale`` + ``enforcesGate``
/// are enabled, callers automatically gate through ``PiruClub/isOpen``.
@MainActor
enum EffectInsightsEntitlement {
    /// Individual Effect Engine v3.2 capabilities that may be tied to Piru Club once live.
    enum Capability: String, CaseIterable, Sendable {
        case multiDayEffects
        case personalCalibration
        case healthKitCalibration
        case sleepHorizon
    }

    /// Flip alongside ``PiruClub/isOnSale`` once the subscription group (`club.monthly` /
    /// `club.annual`) is configured in App Store Connect.
    nonisolated static let enforcesGate = false

    /// Whether `capability` is unlocked for the current user.
    static func isUnlocked(_ capability: Capability) -> Bool {
        _ = capability
        guard enforcesGate else { return true }
        return PiruClub.isOpen
    }
}
