import os
import SwiftData

nonisolated extension ModelContext {
    /// Saves the pending changes and logs a failure under ``Logger/persistence``.
    ///
    /// Returns whether the save went through. A caller that tells the user an
    /// action happened (a logged dose, a widget's Take button) branches on it; the
    /// rest record the failure so a lost write leaves a trace in Console.
    @discardableResult
    func saveOrLog(_ what: StaticString) -> Bool {
        do {
            try save()
            return true
        } catch {
            Logger.persistence.error(
                "Save failed (\(what.description, privacy: .public)): \(error.localizedDescription, privacy: .public)",
            )
            return false
        }
    }
}
