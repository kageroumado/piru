import Foundation

/// Where remote mode's authorization server makes, issues and ends grants.
/// ``AgentPolicyEnforcer`` is the one implementation in the app, so a remote
/// grant lives in the same file, and is checked by the same admission, as
/// every grant made in Settings.
@MainActor
protocol AgentRemoteGrantIssuer: AnyObject {
    /// Make the grant the person approved, in the journal that shows.
    func approveRemote(_ draft: AgentGrantDraft, client: AgentRemoteClient, now: Date) -> AgentRemoteGrantRef?
    /// The grant's first tokens, for the authorization code it was approved under.
    func issueRemoteTokens(_ ref: AgentRemoteGrantRef, now: Date) -> AgentRemoteTokens?
    func refreshRemote(_ token: String, clientID: String, resource: String, now: Date) -> AgentRemoteRefresh
    /// Stop a grant whose code or refresh token was presented again. Returns
    /// whether the grants file says so; when it does not, the grant is still
    /// refused everywhere until it does.
    @discardableResult
    func revokeRemote(_ ref: AgentRemoteGrantRef) -> Bool
    /// Remove a grant whose code lapsed unexchanged: no token of it ever worked.
    func discardRemote(_ ref: AgentRemoteGrantRef)
}

extension AgentPolicyEnforcer: AgentRemoteGrantIssuer {
    func approveRemote(_ draft: AgentGrantDraft, client: AgentRemoteClient, now: Date) -> AgentRemoteGrantRef? {
        let lens = environment.lens()
        guard let stores = stores(for: lens), !stores.grants.isUnreadable else { return nil }
        let grant = stores.grants.createRemote(draft, client: client, now: now)
        return AgentRemoteGrantRef(id: grant.id, lens: lens)
    }

    func issueRemoteTokens(_ ref: AgentRemoteGrantRef, now: Date) -> AgentRemoteTokens? {
        applyRemoteRevocations()
        guard !remoteRevocations.contains(ref) else { return nil }
        return stores(for: ref.lens)?.grants.issueRemoteTokens(of: ref.id, now: now)
    }

    func refreshRemote(_ token: String, clientID: String, resource: String, now: Date) -> AgentRemoteRefresh {
        guard environment.filesAreReadable() else { return .refused }
        applyRemoteRevocations()
        var outcome = AgentRemoteRefresh.refused
        for lens in lensesInReach {
            guard let stores = stores(for: lens), !stores.grants.isUnreadable else { continue }
            let refusing = Set(remoteRevocations.filter { $0.lens == lens }.map(\.id))
            let result = stores.grants.refreshRemote(token, clientID: clientID, resource: resource, refusing: refusing, now: now)
            switch result {
            case .refused:
                continue
            case let .replayed(id):
                revokeRemote(AgentRemoteGrantRef(id: id, lens: lens))
                outcome = result
            case .issued, .retry:
                outcome = result
            }
        }
        return outcome
    }

    @discardableResult
    func revokeRemote(_ ref: AgentRemoteGrantRef) -> Bool {
        pending.discard(grant: ref.id)
        remoteRevocations.insert(ref)
        applyRemoteRevocations()
        return !remoteRevocations.contains(ref)
    }

    func discardRemote(_ ref: AgentRemoteGrantRef) {
        guard let grants = stores(for: ref.lens)?.grants,
              let grant = grants.grants.first(where: { $0.id == ref.id }), grant.lastUsedAt == nil
        else { return }
        grants.remove(ref.id)
    }
}
