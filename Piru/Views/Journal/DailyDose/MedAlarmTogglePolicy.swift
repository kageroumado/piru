import Foundation

/// Pure state transition for the Alarm toggle shared by `MedDetailView` and
/// `MedFormView`. Keeps `useAlarm` enabled when authorization is `.denied` so
/// the fallback footer explains regular notifications will fire until Alarms
/// are re-enabled in Settings, and reverts `useAlarm` only when AlarmKit
/// reports `.unsupported`.
nonisolated enum MedAlarmTogglePolicy {
    struct Resolution: Equatable, Sendable {
        let useAlarm: Bool
        let authStatus: MedAlarmAuthorizationStatus
        let needsAuthorizationRequest: Bool
    }

    static func resolve(
        requestedOn: Bool,
        currentStatus: MedAlarmAuthorizationStatus,
    ) -> Resolution {
        guard requestedOn else {
            return Resolution(useAlarm: false, authStatus: currentStatus, needsAuthorizationRequest: false)
        }
        switch currentStatus {
        case .authorized, .denied:
            return Resolution(useAlarm: true, authStatus: currentStatus, needsAuthorizationRequest: false)
        case .unsupported:
            return Resolution(useAlarm: false, authStatus: .unsupported, needsAuthorizationRequest: false)
        case .notDetermined:
            return Resolution(useAlarm: true, authStatus: .notDetermined, needsAuthorizationRequest: true)
        }
    }

    static func applyAuthorizationResult(
        currentUseAlarm: Bool,
        granted: MedAlarmAuthorizationStatus,
    ) -> Bool {
        granted == .unsupported ? false : currentUseAlarm
    }
}
