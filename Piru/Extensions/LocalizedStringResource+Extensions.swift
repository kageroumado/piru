import Foundation

extension LocalizedStringResource {
    /// The Library's list of widely known substances. Its own key: "Common" names the
    /// dose tier, which several languages word differently.
    static var commonSubstances: LocalizedStringResource {
        LocalizedStringResource("library.common", defaultValue: "Common", comment: "Library: the list of widely known substances")
    }
}
