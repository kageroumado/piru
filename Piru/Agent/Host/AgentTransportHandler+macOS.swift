import Foundation

/// What a transport asks of the app: whether a token names a grant, and the
/// reply to one request. Both run on the main actor; a transport reads and
/// writes its connections off it and hops here only for these two.
nonisolated struct AgentTransportHandler: Sendable {
    let authenticate: @MainActor @Sendable (String) -> AgentError?
    let handle: @MainActor @Sendable (MCPRequest, AgentCaller) async -> MCPReply

    init(
        authenticate: @escaping @MainActor @Sendable (String) -> AgentError?,
        handle: @escaping @MainActor @Sendable (MCPRequest, AgentCaller) async -> MCPReply,
    ) {
        self.authenticate = authenticate
        self.handle = handle
    }

    /// The handler that answers through `dispatcher`.
    init(dispatcher: MCPDispatcher) {
        authenticate = { token in dispatcher.backend.refusal(forToken: token) }
        handle = { request, caller in await dispatcher.handle(request, caller: caller) }
    }
}
