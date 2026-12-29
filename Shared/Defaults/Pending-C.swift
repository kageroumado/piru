import Foundation

nonisolated extension ChoiceKey {
    /// The decoy journal's open profile, kept in the device-only file alone under the name
    /// `activeProfileID` has in the App Group, which keeps the user's own journal's.
    static var deviceOnlyActiveProfileID: ChoiceKey<String?> {
        .init("activeProfileID", default: nil)
    }
}
