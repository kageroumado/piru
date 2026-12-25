import Foundation

// App-only: `ByVolumeDosing` also compiles into the watch target, which has no
// `RouteOfAdministration`.
extension ByVolumeDosing {
    /// Whether the volume input applies to a dose on `route`. Injectable esters
    /// draw from a vial only on IM/SC routes; coffee and tea presets apply on
    /// oral dosing; alcohol applies on every route.
    func offersVolumeInput(on route: RouteOfAdministration) -> Bool {
        guard isMassPerVolume else { return true }
        if hasDrinkPresets { return route == .oral }
        return route == .intramuscular || route == .subcutaneous
    }
}
