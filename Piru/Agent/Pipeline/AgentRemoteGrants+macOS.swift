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
    /// Stop a grant whose code was presented twice.
    func revokeRemote(_ ref: AgentRemoteGrantRef)
    /// Remove a grant whose code lapsed unexchanged: no token of it ever worked.
    func discardRemote(_ ref: AgentRemoteGrantRef)
}

/// A remote grant and the journal lens it was made in.
nonisolated struct AgentRemoteGrantRef: Equatable, Sendable {
    let id: UUID
    let lens: JournalLens
}

extension AgentPolicyEnforcer: AgentRemoteGrantIssuer {
    func approveRemote(_ draft: AgentGrantDraft, client: AgentRemoteClient, now: Date) -> AgentRemoteGrantRef? {
        let lens = environment.lens()
        guard let stores = stores(for: lens), !stores.grants.isUnreadable else { return nil }
        let grant = stores.grants.createRemote(draft, client: client, now: now)
        return AgentRemoteGrantRef(id: grant.id, lens: lens)
    }

    func issueRemoteTokens(_ ref: AgentRemoteGrantRef, now: Date) -> AgentRemoteTokens? {
        stores(for: ref.lens)?.grants.issueRemoteTokens(of: ref.id, now: now)
    }

    func refreshRemote(_ token: String, clientID: String, resource: String, now: Date) -> AgentRemoteRefresh {
        var outcome = AgentRemoteRefresh.refused
        for lens in lensesInReach {
            guard let stores = stores(for: lens), !stores.grants.isUnreadable else { continue }
            let result = stores.grants.refreshRemote(token, clientID: clientID, resource: resource, now: now)
            switch result {
            case .refused:
                continue
            case let .replayed(id):
                pending.discard(grant: id)
                outcome = result
            case .issued:
                outcome = result
            }
        }
        return outcome
    }

    func revokeRemote(_ ref: AgentRemoteGrantRef) {
        stores(for: ref.lens)?.grants.revoke(ref.id, now: environment.now())
        pending.discard(grant: ref.id)
    }

    func discardRemote(_ ref: AgentRemoteGrantRef) {
        guard let grants = stores(for: ref.lens)?.grants,
              let grant = grants.grants.first(where: { $0.id == ref.id }), grant.lastUsedAt == nil
        else { return }
        grants.remove(ref.id)
    }
}
