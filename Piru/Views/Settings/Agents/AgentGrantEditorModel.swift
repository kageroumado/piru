import Foundation
import Observation

/// Add Agent and Edit Agent: the form, saving it, and the token, which is
/// shown once after a grant is made or its token replaced and then forgotten.
@MainActor
@Observable
final class AgentGrantEditorModel {
    var form: AgentGrantForm {
        didSet { if case .editing = state, form != oldValue { saveEdits() } }
    }

    /// Whether the grant exists yet. An edit is saved as it is made; a new
    /// agent is made by ``create()``.
    enum State: Equatable {
        case adding
        case editing(UUID)
    }

    private(set) var state: State
    /// The token just made, until the person says they have it
    /// (``acknowledgeToken()``). The grant store keeps only its hash.
    private(set) var revealedToken: String?

    @ObservationIgnored private let stores: AgentLensStores
    @ObservationIgnored private let enforcer: AgentPolicyEnforcer

    /// Add Agent.
    init(adding stores: AgentLensStores, enforcer: AgentPolicyEnforcer = .shared) {
        self.stores = stores
        self.enforcer = enforcer
        form = .newAgent
        state = .adding
    }

    /// Edit Agent for `grant`.
    init(editing grant: AgentGrant, in stores: AgentLensStores, enforcer: AgentPolicyEnforcer = .shared) {
        self.stores = stores
        self.enforcer = enforcer
        form = AgentGrantForm(grant: grant)
        state = .editing(grant.id)
    }

    /// Make the grant. The screen goes on as its edit screen with the token shown.
    func create() {
        guard case .adding = state, form.canSave else { return }
        let made = stores.grants.create(form.draft)
        form = AgentGrantForm(grant: made.grant)
        state = .editing(made.grant.id)
        revealedToken = made.token
    }

    /// The host a remote grant's client signed in from, or `nil` for a grant
    /// made here. A remote grant's token can't be replaced, only removed.
    var remoteClientHost: String? {
        guard case let .editing(id) = state else { return nil }
        return stores.grants.grants.first { $0.id == id }?.remote?.client.clientHost
    }

    /// Give the grant a new token; the old one stops working at once.
    func replaceToken() {
        guard case let .editing(id) = state, let token = stores.grants.rotateToken(of: id) else { return }
        revealedToken = token
    }

    /// The person has the token: it leaves memory and is never shown again.
    func acknowledgeToken() {
        revealedToken = nil
    }

    /// Delete the grant and drop the changes it has waiting.
    func remove() {
        guard case let .editing(id) = state else { return }
        revealedToken = nil
        #if os(macOS)
            // A remote client holds a refresh token: it is refused from now
            // on even when the file below can't be written.
            if remoteClientHost != nil {
                enforcer.revokeRemote(AgentRemoteGrantRef(id: id, lens: stores.lens))
            }
        #endif
        stores.grants.remove(id)
        enforcer.pending.discard(grant: id)
    }

    /// Save what the form allows. A blank name keeps the stored one: what the
    /// agent may read and write never waits on the name.
    private func saveEdits() {
        guard case let .editing(id) = state, let stored = stores.grants.grants.first(where: { $0.id == id }) else { return }
        var draft = form.draft
        if !form.canSave { draft.name = stored.name }
        stores.grants.update(id, with: draft)
    }
}
