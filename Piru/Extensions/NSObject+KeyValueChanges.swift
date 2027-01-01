import Foundation

nonisolated extension _KeyValueCodingAndObserving where Self: NSObject {
    /// A signal each time `keyPath` changes, for a property the framework reports only through
    /// key-value observing. A change that comes while the last one is unread folds into it, and
    /// the observation ends with the stream: when its reader stops or its task is cancelled.
    ///
    /// ```swift
    /// for await _ in window.layer.changes(of: \.sublayers) {
    ///     relayout()
    /// }
    /// ```
    func changes(of keyPath: KeyPath<Self, some Any>) -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let observation = observe(keyPath) { _, _ in continuation.yield() }
        continuation.onTermination = { _ in observation.invalidate() }
        return stream
    }
}
