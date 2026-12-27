import Foundation

/// What a transport asks of the app: whether a caller's token names a grant
/// that answers there, and the reply to one request. Both run on the main actor; a transport reads and
/// writes its connections off it and hops here only for these two.
nonisolated struct AgentTransportHandler: Sendable {
    let authenticate: @MainActor @Sendable (AgentCaller) -> AgentError?
    let handle: @MainActor @Sendable (MCPRequest, AgentCaller) async -> MCPReply

    init(
        authenticate: @escaping @MainActor @Sendable (AgentCaller) -> AgentError?,
        handle: @escaping @MainActor @Sendable (MCPRequest, AgentCaller) async -> MCPReply,
    ) {
        self.authenticate = authenticate
        self.handle = handle
    }

    /// The handler that answers through `dispatcher`.
    init(dispatcher: MCPDispatcher) {
        authenticate = { caller in dispatcher.backend.refusal(for: caller) }
        handle = { request, caller in await dispatcher.handle(request, caller: caller) }
    }
}
