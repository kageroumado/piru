import Foundation
import os
import SwiftData

/// Who is calling: an agent holding a token, or one of Piru's own Shortcuts
/// actions, which run under the Shortcuts policy of the lens that shows.
nonisolated enum AgentCaller: Equatable, Sendable {
    /// A token presented on this Mac: the socket or the loopback HTTP port.
    case token(String)
    /// An OAuth access token presented at `resource`, the public MCP endpoint
    /// remote mode answers at. Only a remote grant bound to that endpoint,
    /// with its access token unexpired, is admitted.
    case remote(String, resource: String)
    case shortcuts
}

/// The grants, activity log and write ledger of one journal lens.
@MainActor
final class AgentLensStores {
    let lens: JournalLens
    let folder: URL
    let grants: AgentGrantStore
    let audit: AgentAuditLog
    let ledger: AgentWriteLedger

    init(lens: JournalLens, folder: URL) {
        self.lens = lens
        self.folder = folder
        grants = AgentGrantStore(folder: folder)
        audit = AgentAuditLog(folder: folder)
        ledger = AgentWriteLedger(folder: folder)
    }
}

/// The one way into the journal for an agent. Every tool call and resource
/// read, from every transport, runs through ``call(_:arguments:caller:)`` or
/// ``read(resource:caller:)``, in this order:
///
/// 1. the caller is authenticated against the grants of the lens that shows;
/// 2. the pause switch;
/// 3. Piru's lock, which only a grant that answers while locked passes, and
///    only for reads;
/// 4. the per-grant rate limit;
/// 5. the tool is looked up, the grant's scopes and write permission are
///    checked, and the arguments are checked against the tool's schema, all
///    before anything is read;
/// 6. the journal is resolved (never a sealed or stand-in store) and made
///    ready;
/// 7. the handler runs, reading only what the grant allows;
/// 8. `_meta` is added and the call is logged with its argument names.
@MainActor
final class AgentPolicyEnforcer {
    static let shared = AgentPolicyEnforcer()

    let environment: AgentEnvironment
    let registry: AgentToolRegistry
    /// The writes waiting for the person's yes.
    let pending = AgentPendingActions()

    private let limiter = AgentRateLimiter()
    private var storesByFolder: [URL: AgentLensStores] = [:]
    /// Write calls each grant has under way: counted against its quota from
    /// the moment the call is admitted until the write lands in the ledger or
    /// the proposals, or the call ends without one.
    private var writesInFlight: [UUID: Int] = [:]
    /// Remote grants to revoke that the grants file does not say are revoked
    /// yet: it could not be read or written when the revocation came. Every
    /// admission, issue and refresh refuses them, and each tries to write
    /// them again (``applyRemoteRevocations()``).
    var remoteRevocations: Set<AgentRemoteGrantRef> = []

    init(environment: AgentEnvironment = AgentEnvironment(), registry: AgentToolRegistry = .standard) {
        self.environment = environment
        self.registry = registry
    }

    // MARK: Stores

    /// The stores of `lens`, or `nil` when the lens has no journal here or
    /// this device's files cannot be read yet.
    func stores(for lens: JournalLens) -> AgentLensStores? {
        guard environment.filesAreReadable(), let folder = environment.folder(lens) else { return nil }
        if let stores = storesByFolder[folder] {
            stores.grants.retryIfUnreadable()
            return stores
        }
        let stores = AgentLensStores(lens: lens, folder: folder)
        storesByFolder[folder] = stores
        return stores
    }

    /// The stores of the lens that shows: what Settings lists and edits.
    var showingStores: AgentLensStores? {
        stores(for: environment.lens())
    }

    /// Forget everything kept for the lens owned by profile `owner`: its
    /// journal was deleted.
    func forgetJournal(owner: UUID) {
        let folder = AgentFiles.folder(forOwner: owner)
        if let stores = storesByFolder.removeValue(forKey: folder) {
            pending.discard(lens: stores.lens)
        }
        AgentFiles.forget(owner: owner)
    }

    /// Stop grant `id` of the lens that shows, and drop what it had waiting.
    func revoke(_ id: UUID) {
        showingStores?.grants.revoke(id, now: environment.now())
        pending.discard(grant: id)
    }

    /// Delete grant `id` of the lens that shows, and drop what it had waiting.
    func remove(_ id: UUID) {
        showingStores?.grants.remove(id)
        pending.discard(grant: id)
    }

    // MARK: Listing

    /// The tools the caller may call. A caller that cannot be admitted sees
    /// the refusal and no tool.
    func tools(for caller: AgentCaller) -> Result<[AgentToolDescriptor], AgentError> {
        var trace = Trace(tool: "tools/list", keys: [], now: environment.now())
        do {
            let admitted = try admit(caller, trace: &trace, forCall: false)
            return .success(registry.tools(for: admitted.grant).map(\.descriptor))
        } catch {
            return .failure(error as? AgentError ?? .internalError)
        }
    }

    /// The resources the caller may read.
    func resources(for caller: AgentCaller) -> Result<[AgentResourceDescriptor], AgentError> {
        var trace = Trace(tool: "resources/list", keys: [], now: environment.now())
        do {
            let admitted = try admit(caller, trace: &trace, forCall: false)
            return .success(registry.resources(for: admitted.grant).map(\.descriptor))
        } catch {
            return .failure(error as? AgentError ?? .internalError)
        }
    }

    // MARK: Calling

    /// Run tool `name` for `caller` and return its structured content or a
    /// coded refusal. Never throws: every outcome is a result and a log row.
    func call(_ name: String, arguments: AgentJSON = .object([:]), caller: AgentCaller) async -> AgentToolResult {
        let tool = registry.tool(named: name)
        var trace = Trace(
            tool: tool?.name ?? Constants.unknownToolLabel, keys: tool?.parameterKeys(in: arguments) ?? [],
            now: environment.now(),
        )
        let result: AgentToolResult
        do {
            let admitted = try admit(caller, trace: &trace)
            guard let tool else { throw AgentError.unknownTool(name) }
            if let refusal = tool.refusal(for: admitted.grant) { throw refusal }
            // A write waits for the unlock whatever the grant says.
            if tool.writeTool != nil, !admitted.journalIsOpen { throw AgentError.journalLocked }
            if let problem = tool.input.firstViolation(in: arguments) { throw AgentError.invalid(problem) }
            let writes = tool.writeTool != nil
            // Counted and reserved in one step on the main actor, before the
            // first await: two calls of one grant cannot both take the last write.
            let writesUsed = try writes ? reserveWrite(for: admitted, at: trace.now) : 0
            defer { if writes { releaseWrite(of: admitted.grant.id) } }
            let call = try await open(admitted, at: trace.now, writes: writes, writesUsed: writesUsed)
            let payload = try await tool.run(call, arguments)
            if !writes { try call.checkpoint() }
            if let written = call.written {
                admitted.stores.ledger.record(AgentWriteRecord(
                    id: UUID(), timestamp: trace.now, grantID: admitted.grant.id, grantName: admitted.grant.name,
                    tool: written.tool, entryIDs: written.entryIDs, journalID: environment.journalID(),
                ))
            }
            result = .success(withMeta(payload, for: call))
        } catch let error as AgentError {
            result = .failure(error)
        } catch {
            Logger.agent.error("An agent tool failed: \(error.localizedDescription, privacy: .public)")
            result = .failure(.internalError)
        }
        finish(trace, result)
        return result
    }

    /// Read the resource at `uri` for `caller`.
    func read(resource uri: String, caller: AgentCaller) async -> AgentResourceResult {
        let resource = registry.resource(at: uri)
        var trace = Trace(
            tool: Constants.resourceLabelPrefix + (resource?.name ?? Constants.unknownToolLabel), keys: [],
            now: environment.now(),
        )
        let result: AgentResourceResult
        do {
            var needsJournal = true
            if case .grant = resource?.reader { needsJournal = false }
            let admitted = try admit(caller, trace: &trace, passingLock: !needsJournal)
            guard let resource else { throw AgentError.notFound("There is no resource at that address.") }
            if let missing = resource.requiredScopes.subtracting(admitted.grant.scopes).min(by: { $0.rawValue < $1.rawValue }) {
                throw AgentError.scopeDenied(missing)
            }
            switch resource.reader {
            case let .grant(build):
                result = .success(build(admitted.grant, trace.now, registry))
            case let .journal(read):
                let call = try await open(admitted, at: trace.now)
                let content = try await read(call)
                try call.checkpoint()
                result = .success(withMeta(content, for: call))
            }
        } catch let error as AgentError {
            result = .failure(error)
        } catch {
            Logger.agent.error("An agent resource failed: \(error.localizedDescription, privacy: .public)")
            result = .failure(.internalError)
        }
        record(trace, outcome: result.error?.code.rawValue ?? AgentAuditEntry.successOutcome)
        return result
    }

    // MARK: Approval

    /// The proposals the journal on screen may show and approve.
    var pendingActions: [AgentPendingAction] {
        pending.live(in: environment.lens(), journalID: environment.journalID(), at: environment.now())
    }

    /// Commit proposal `id`: the person said yes. Refused when the proposal
    /// expired, its grant no longer writes, it belongs to another lens or
    /// journal than the one on screen, Piru is locked, or it would now save
    /// something other than what was shown (``AgentError/proposalChanged``).
    @discardableResult
    func approve(_ id: UUID) async -> Result<AgentWriteReceipt, AgentError> {
        let now = environment.now()
        var trace = Trace(tool: Constants.approvalLabel, keys: [], now: now)
        let result: Result<AgentWriteReceipt, AgentError>
        do {
            guard let action = pending.action(id), action.grantLens == environment.lens(),
                  action.journalID == environment.journalID(), let stores = stores(for: action.grantLens)
            else { throw AgentError.notFound("That proposal is gone.") }
            trace.stores = stores
            trace.grantID = action.grantID
            trace.grantName = action.grantName
            trace.tool = Constants.approvalLabel + ":" + AgentWrites.toolName(for: action.write.tool)
            guard DoseIntentLogger.journalIsOpen(lock: environment.lock) else { throw AgentError.journalLocked }
            guard pending.take(id, at: now) != nil else { throw AgentError.notFound("That proposal expired.") }
            // The proposal left the waiting list and is not in the ledger yet:
            // it stays counted against the quota until it lands or fails.
            writesInFlight[action.grantID, default: 0] += 1
            defer { releaseWrite(of: action.grantID) }
            guard let grant = stores.grants.grants.first(where: { $0.id == action.grantID }), grant.isLive(at: now),
                  grant.allowsWrite(action.write.tool)
            else { throw AgentError.writeDenied(action.write.tool) }
            guard let container = environment.writeJournal(), !environment.journalIsStandIn(container) else {
                throw AgentError.journalLocked
            }
            await environment.prepare(container)
            // The screen can change across the wait: another lens, another
            // journal, the lock.
            guard action.grantLens == environment.lens(), action.journalID == environment.journalID() else {
                throw AgentError.notFound("That proposal is gone.")
            }
            let call = AgentCall(grant: grant, now: now, container: container, environment: environment, isApproval: true)
            try call.checkpoint()
            // The commit must save what the person was shown, or nothing: the
            // proposal is already out of the waiting list either way.
            let receipt = try await AgentWrites.commit(action.write, call: call, proposedAt: action.createdAt, shown: action.shown)
            stores.ledger.record(AgentWriteRecord(
                id: UUID(), timestamp: now, grantID: grant.id, grantName: grant.name, tool: action.write.tool,
                entryIDs: receipt.entryIDs, journalID: action.journalID,
            ))
            result = .success(receipt)
        } catch let error as AgentError {
            result = .failure(error)
        } catch {
            Logger.agent.error("An agent's write could not be committed: \(error.localizedDescription, privacy: .public)")
            result = .failure(.internalError)
        }
        switch result {
        case .success: record(trace, outcome: AgentAuditEntry.successOutcome)
        case let .failure(error): record(trace, outcome: error.code.rawValue)
        }
        return result
    }

    /// Drop proposal `id`: the person said no. Nothing was written.
    func reject(_ id: UUID) {
        let now = environment.now()
        guard let action = pending.action(id), action.grantLens == environment.lens(),
              action.journalID == environment.journalID(), pending.take(id, at: now) != nil
        else { return }
        var trace = Trace(tool: Constants.rejectionLabel + ":" + AgentWrites.toolName(for: action.write.tool), keys: [], now: now)
        trace.stores = stores(for: action.grantLens)
        trace.grantID = action.grantID
        trace.grantName = action.grantName
        record(trace, outcome: AgentAuditEntry.successOutcome)
    }

    // MARK: Steps

    private enum Constants {
        static let unknownToolLabel = "unknown"
        static let resourceLabelPrefix = "resource:"
        static let approvalLabel = "approve"
        static let rejectionLabel = "reject"
        /// The throttle key of logged refusals that named no grant.
        static let anonymousCaller = "anonymous"
    }

    /// A caller that passed authentication, the pause switch, the lock and
    /// the rate limit.
    private struct Admitted {
        let grant: AgentGrant
        let stores: AgentLensStores
        /// Whether Piru was unlocked when the call came in.
        let journalIsOpen: Bool
    }

    /// What the activity log will say of a call, filled in as it proceeds.
    private struct Trace {
        var tool: String
        let keys: [String]
        let now: Date
        let started = ContinuousClock.now
        var stores: AgentLensStores?
        var grantID: UUID?
        var grantName: String?
    }

    /// `forCall` is false for a listing, which reads nothing of the journal:
    /// it passes the lock and is not counted against the rate limit.
    /// `passingLock` lets a counted call that reads nothing of the journal
    /// through while Piru is locked.
    private func admit(
        _ caller: AgentCaller, trace: inout Trace, forCall: Bool = true, passingLock: Bool = false,
    ) throws -> Admitted {
        guard environment.filesAreReadable() else { throw AgentError.journalLocked }
        applyRemoteRevocations()
        let showing = environment.lens()
        let grant: AgentGrant
        let stores: AgentLensStores
        switch caller {
        case .shortcuts:
            guard let shown = self.stores(for: showing) else { throw AgentError.unauthorized }
            stores = shown
            grant = shown.grants.shortcuts.grant
            trace.stores = shown
            trace.grantID = grant.id
            trace.grantName = grant.name
            guard shown.grants.shortcuts.isEnabled else { throw AgentError.shortcutsOff }
        case let .token(token), let .remote(token, _):
            trace.stores = self.stores(for: showing)
            guard AgentToken.isWellFormed(token) else { throw AgentError.unauthorized }
            let hash = AgentToken.hash(token)
            // A grant of the real journal works whichever journal shows; a
            // grant made in the decoy works while the decoy shows. Every lens
            // in reach is searched, so the time taken does not say which matched.
            var match: (AgentGrant, AgentLensStores)?
            var unreadable = false
            for lens in lensesInReach {
                guard let candidate = self.stores(for: lens) else { continue }
                unreadable = unreadable || candidate.grants.isUnreadable
                guard let found = candidate.grants.grant(matching: hash) else { continue }
                match = (found, candidate)
            }
            // A grants file that cannot be read pauses every agent until the
            // person resets it; its grants are not known, so none is matched.
            if unreadable { throw AgentError.paused }
            guard let match else { throw AgentError.unauthorized }
            grant = match.0
            stores = match.1
            trace.stores = stores
            trace.grantID = grant.id
            trace.grantName = grant.name
            guard grant.isLive(at: trace.now), Self.audienceMatches(grant, caller: caller, at: trace.now),
                  !remoteRevocations.contains(AgentRemoteGrantRef(id: grant.id, lens: stores.lens))
            else {
                throw AgentError.unauthorized
            }
            if stores.grants.isPaused { throw AgentError.paused }
        }
        let isOpen = DoseIntentLogger.journalIsOpen(lock: environment.lock)
        // A remote client's token counts as used from its first request, a
        // listing included: a refresh it then retries got its answer
        // (``AgentRemoteRefresh/retry(grantID:)``).
        if !forCall, case .remote = caller { stores.grants.markUsed(grant.id, at: trace.now) }
        guard forCall else { return Admitted(grant: grant, stores: stores, journalIsOpen: isOpen) }
        if !isOpen, !grant.allowWhileLocked, !passingLock { throw AgentError.journalLocked }
        guard limiter.admit(grant.id, at: trace.now) else { throw AgentError.rateLimited }
        if caller != .shortcuts { stores.grants.markUsed(grant.id, at: trace.now) }
        return Admitted(grant: grant, stores: stores, journalIsOpen: isOpen)
    }

    /// Write the held remote revocations to the grants files that can be
    /// written now, and keep the rest.
    func applyRemoteRevocations() {
        guard !remoteRevocations.isEmpty, environment.filesAreReadable() else { return }
        for ref in remoteRevocations {
            guard let stores = stores(for: ref.lens), !stores.grants.isUnreadable,
                  stores.grants.revoke(ref.id, now: environment.now())
            else { continue }
            remoteRevocations.remove(ref)
        }
    }

    /// The lenses whose grants a token may name: the real journal's always,
    /// the decoy's while the decoy shows.
    var lensesInReach: [JournalLens] {
        environment.lens() == .decoy ? [.real, .decoy] : [.real]
    }

    /// Whether `grant` answers where `caller` presented its token. A token of
    /// a grant made in Settings works only on this Mac; a remote grant's
    /// access token works only at the endpoint it was issued for, and only
    /// until it expires.
    nonisolated static func audienceMatches(_ grant: AgentGrant, caller: AgentCaller, at now: Date) -> Bool {
        switch caller {
        case .shortcuts:
            true
        case .token:
            grant.remote == nil
        case let .remote(_, resource):
            if let remote = grant.remote {
                remote.client.resource == resource && remote.accessExpiresAt > now
            } else {
                false
            }
        }
    }

    /// Resolve the journal the call is answered from and make it ready.
    /// `writes` is true for a write tool, which needs Piru unlocked whatever
    /// the grant says; `writesUsed` is what ``reserveWrite(for:at:)`` counted.
    private func open(_ admitted: Admitted, at now: Date, writes: Bool = false, writesUsed: Int = 0) async throws -> AgentCall {
        guard let container = environment.readJournal(), !environment.journalIsStandIn(container) else {
            throw AgentError.journalLocked
        }
        let grant = admitted.grant
        let stores = admitted.stores
        let call = AgentCall(
            grant: grant, now: now, container: container, environment: environment,
            writesUsed: writesUsed, proposedDoses: writes ? pending.proposedDoses(of: grant.id, journalID: environment.journalID(), at: now) : [],
            requiresOpenJournal: writes || !grant.allowWhileLocked,
            stage: { [pending, environment] write, summary, shown in
                pending.stage(
                    write, summary: summary, shown: shown, grant: grant, lens: stores.lens,
                    journalID: environment.journalID(), at: now,
                )
            },
        )
        await environment.prepare(container)
        // The journal can change hands while the catalog loads: a profile
        // switch, the decoy passcode, a seal, the lock.
        try call.checkpoint()
        return call
    }

    /// Count the writes the admitted grant has used (the ledger's last day,
    /// its waiting proposals and its calls under way) and take one more for
    /// this call, refusing when none is left. Synchronous, so nothing runs
    /// between the count and the reservation. Every reservation is given
    /// back with ``releaseWrite(of:)``.
    private func reserveWrite(for admitted: Admitted, at now: Date) throws -> Int {
        let id = admitted.grant.id
        let used = admitted.stores.ledger.writeCount(for: id, inDayBefore: now) + pending.liveCount(for: id, at: now)
            + writesInFlight[id, default: 0]
        if let policy = admitted.grant.writePolicy, used >= policy.maxWritesPerDay {
            throw AgentWrites.quotaExceeded(policy.maxWritesPerDay)
        }
        writesInFlight[id, default: 0] += 1
        return used
    }

    private func releaseWrite(of id: UUID) {
        let left = (writesInFlight[id] ?? 1) - 1
        writesInFlight[id] = left > 0 ? left : nil
    }

    private func withMeta(_ payload: AgentJSON, for call: AgentCall) -> AgentJSON {
        guard case var .object(members) = payload else { return payload }
        let meta = AgentMeta(
            generatedAt: call.now, dataFreshnessSec: 0, profileLabel: environment.profileLabel(),
            modelDisclaimer: AgentMeta.disclaimer, redactionsApplied: call.redactions.sorted(),
        )
        members[AgentTool.metaMember] = (try? AgentJSON.encoding(meta)) ?? .null
        return .object(members)
    }

    /// A Markdown page ends with the disclaimer and what the grant withheld;
    /// a JSON document carries them in `_meta`.
    private func withMeta(_ content: AgentResourceContent, for call: AgentCall) -> AgentResourceContent {
        switch content {
        case let .json(payload):
            return .json(withMeta(payload, for: call))
        case let .markdown(page):
            var footer = "\n\n---\n\(AgentMeta.disclaimer)"
            if !call.redactions.isEmpty {
                footer += " Withheld by this grant: \(call.redactions.sorted().map(\.rawValue).joined(separator: ", "))."
            }
            return .markdown(page + footer)
        }
    }

    private func finish(_ trace: Trace, _ result: AgentToolResult) {
        record(trace, outcome: result.error?.code.rawValue ?? AgentAuditEntry.successOutcome)
    }

    private func record(_ trace: Trace, outcome: String) {
        guard let stores = trace.stores else { return }
        let elapsed = ContinuousClock.now - trace.started
        let entry = AgentAuditEntry(
            id: UUID(), timestamp: trace.now, grantID: trace.grantID, grantName: trace.grantName, tool: trace.tool,
            parameterKeys: trace.keys, outcome: outcome,
            durationMs: Int(elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000),
        )
        // The refusals a caller can repeat without end, or without a grant,
        // each take one row a minute.
        switch AgentErrorCode(rawValue: outcome) {
        case .unauthorized, .rateLimited, .journalLocked, .agentsPaused:
            let who = trace.grantID?.uuidString ?? Constants.anonymousCaller
            stores.audit.recordThrottled(entry, key: who + ":" + outcome)
        default:
            stores.audit.record(entry)
        }
    }
}
