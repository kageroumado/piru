import Foundation

/// Capability gate for Effect Engine v3.2 advanced features (7-Day Effects Insights,
/// on-device EB-MAP calibration, Apple Health calibration, and Sleep Horizon).
///
/// Population Sleep Horizon is free on every platform. Multi-day effects and personal
/// calibration gate through ``PiruClub/isOpen`` on Apple platforms and remain off on Android.
@MainActor
enum EffectInsightsEntitlement {
    /// Individual Effect Engine v3.2 capabilities.
    enum Capability: String, CaseIterable, Sendable {
        case multiDayEffects
        case personalCalibration
        case healthKitCalibration
        case sleepHorizon
    }

    /// Whether Pro capabilities enforce the ``PiruClub`` gate.
    nonisolated static let enforcesGate = true

    /// Whether `capability` is unlocked for the current user.
    static func isUnlocked(_ capability: Capability) -> Bool {
        switch capability {
        case .sleepHorizon:
            return true
        case .multiDayEffects, .personalCalibration, .healthKitCalibration:
            #if os(Android)
                return false
            #else
                guard enforcesGate else { return true }
                return PiruClub.isOpen
            #endif
        }
    }
}
