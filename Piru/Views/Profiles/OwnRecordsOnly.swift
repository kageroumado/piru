import SwiftUI

extension View {
    /// Shows the view only while a journal of this device's is on screen: meds, inventory,
    /// backups and the settings that edit the owner's own data are no part of a linked profile,
    /// whose store mirrors someone else's journal (``ProfileDirectory/activeLinkedPerson``).
    func ownRecordsOnly() -> some View {
        modifier(OwnRecordsOnly())
    }
}

private struct OwnRecordsOnly: ViewModifier {
    @Environment(\.profileDirectory) private var directory

    func body(content: Content) -> some View {
        if directory.activeLinkedPerson == nil {
            content
        }
    }
}
