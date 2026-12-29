import Foundation

/// The journal an engine envelope names, read without checking its signature: what routes it to
/// the owner's engine or a linked one, which then checks it.
nonisolated enum SyncEnvelopeJournal {
    static func journal(of envelope: Data) -> UUID? {
        guard let decoded = try? JSONDecoder().decode(SyncEnvelope.self, from: envelope) else { return nil }
        switch decoded {
        case let .batch(signed):
            return try? SyncBatch.decodePayload(signed.payload).journal
        case let .reconcile(signed):
            switch try? JSONDecoder().decode(SyncReconcile.Message.self, from: signed.payload) {
            case let .summary(summary): return summary.journal
            case let .prints(prints): return prints.journal
            case let .state(state): return state.journal
            case nil: return nil
            }
        }
    }
}
