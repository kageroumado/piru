import SwiftData

nonisolated extension PersistentModel {
    /// Whether the model was deleted, before or after the deletion was saved.
    ///
    /// `isDeleted` is `true` only until the save. The save detaches the model:
    /// `isDeleted` reads `false` again, `modelContext` is `nil`, plain attributes
    /// still answer from a snapshot, and reading an enum or array attribute
    /// (`DoseEntry.route`, `SessionNote.descriptors`) traps with "detached from a
    /// context without resolving attribute faults". A model that was never
    /// inserted has no context either and reads normally: its identifier names
    /// no store.
    ///
    /// Anything that keeps a model across a save checks this before reading it:
    /// a view's stored property, an array handed to a child view, a deleted
    /// parent's relationship, which still returns its deleted children.
    var isGone: Bool {
        #if os(Android)
            // PortableData keeps a deleted model marked after the save.
            isDeleted
        #else
            isDeleted || (modelContext == nil && persistentModelID.storeIdentifier != nil)
        #endif
    }
}
