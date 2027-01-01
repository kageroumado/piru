import Foundation
import Observation

/// The device's power posture, for the decoration layer's frame cadence:
/// Low Power Mode halves the scene's frame rate, and a serious thermal state
/// stops it. Both are the user's or the system's explicit request to spend
/// less, and an animated wallpaper is the first thing that should comply.
@Observable
@MainActor
final class SkinPower {
    static let shared = SkinPower()

    private(set) var isLowPower: Bool
    /// The thermal state is `.serious` or `.critical`.
    private(set) var isThermallyConstrained: Bool
    /// The center removes an observer once its token is released.
    @ObservationIgnored private var observers: [NotificationCenter.ObservationToken] = []

    private init() {
        let info = ProcessInfo.processInfo
        isLowPower = info.isLowPowerModeEnabled
        isThermallyConstrained = Self.constrained(info.thermalState)
        let center = NotificationCenter.default
        observers = [
            center.addObserver(of: ProcessInfo.self, for: .powerStateDidChange) { _ in
                await SkinPower.shared.refresh()
            },
            center.addObserver(of: ProcessInfo.self, for: .thermalStateDidChange) { _ in
                await SkinPower.shared.refresh()
            },
        ]
    }

    private func refresh() {
        let info = ProcessInfo.processInfo
        isLowPower = info.isLowPowerModeEnabled
        isThermallyConstrained = Self.constrained(info.thermalState)
    }

    nonisolated static func constrained(_ state: ProcessInfo.ThermalState) -> Bool {
        state == .serious || state == .critical
    }
}
