import Foundation
import Observation
import os

/// What the Shortcuts actions may read: the same scopes and lookback a grant
/// carries, chosen once for every shortcut on this device. It never writes
/// through this layer; the write actions keep their own App Intents.
nonisolated struct AgentShortcutsPolicy: Codable, Equatable, Sendable {
    var isEnabled: Bool
    var scopes: Set<AgentScope>
    var maxLookbackDays: Int?

    init(
        isEnabled: Bool = true,
        scopes: Set<AgentScope> = [.reference, .active, .history, .tolerance, .insights, .inventory],
        maxLookbackDays: Int? = 30,
    ) {
        self.isEnabled = isEnabled
        self.scopes = scopes
        self.maxLookbackDays = maxLookbackDays
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case scopes
        case maxLookbackDays
    }

    /// A member a stored policy lacks takes its default, so a file written
    /// before the member existed still reads.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AgentShortcutsPolicy()
        isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? fallback.isEnabled
        scopes = try values.decodeIfPresent(Set<AgentScope>.self, forKey: .scopes) ?? fallback.scopes
        if values.contains(.maxLookbackDays) {
            maxLookbackDays = try values.decodeIfPresent(Int.self, forKey: .maxLookbackDays)
        } else {
            maxLookbackDays = fallback.maxLookbackDays
        }
    }

    /// "All time" is written as an explicit null, so it reads back as all
    /// time and never as the default a missing member takes.
    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(isEnabled, forKey: .isEnabled)
        try values.encode(scopes, forKey: .scopes)
        try values.encode(maxLookbackDays, forKey: .maxLookbackDays)
    }

    /// The id every Shortcuts call is recorded under.
    static let grantID = UUID(uuid: (0x50, 0x49, 0x52, 0x55, 0x53, 0x48, 0x4F, 0x52, 0x54, 0x43, 0x55, 0x54, 0x53, 0x00, 0x00, 0x01))
    /// The name the activity log files Shortcuts calls under. A screen that
    /// lists it shows its own localized label for ``grantID``.
    static let grantName = "Shortcuts"

    /// The policy as the grant the pipeline checks a call against.
    var grant: AgentGrant {
        AgentGrant(
            id: Self.grantID, name: Self.grantName, tokenPrefix: "", tokenHash: Data(),
            scopes: scopes, maxLookbackDays: maxLookbackDays, writeMode: .disabled, writePolicy: nil,
            allowWhileLocked: false, expiresAt: nil, createdAt: .distantPast, lastUsedAt: nil, revokedAt: nil,
        )
    }
}

/// The grants of one journal lens, the Shortcuts policy, and the switch that
/// pauses every agent. One JSON file in the lens's folder (``AgentFiles``): a
/// handful of grants read whole at first use and written whole on a change,
/// which a database would add nothing to.
@MainActor
@Observable
final class AgentGrantStore {
    private struct File: Codable {
        var version = 1
        var grants: [AgentGrant]
        var isPaused: Bool
        var shortcuts: AgentShortcutsPolicy
        /// Grants in the file that did not decode and were left out.
        var droppedGrants = 0

        init(grants: [AgentGrant] = [], isPaused: Bool = false, shortcuts: AgentShortcutsPolicy = AgentShortcutsPolicy()) {
            self.grants = grants
            self.isPaused = isPaused
            self.shortcuts = shortcuts
        }

        private enum CodingKeys: String, CodingKey {
            case version
            case grants
            case isPaused
            case shortcuts
        }

        /// One grant, or nothing when it does not decode: a damaged grant
        /// drops itself and leaves the rest standing.
        private struct Lenient: Decodable {
            let grant: AgentGrant?

            init(from decoder: any Decoder) throws {
                grant = try? AgentGrant(from: decoder)
            }
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let read = try values.decodeIfPresent([Lenient].self, forKey: .grants) ?? []
            grants = read.compactMap(\.grant)
            droppedGrants = read.count - grants.count
            isPaused = try values.decodeIfPresent(Bool.self, forKey: .isPaused) ?? false
            shortcuts = try values.decodeIfPresent(AgentShortcutsPolicy.self, forKey: .shortcuts) ?? AgentShortcutsPolicy()
        }
    }

    private enum Constants {
        static let fileName = "grants.json"
        /// A grant's last use is written at most this often, so a burst of
        /// calls is one write.
        static let lastUsedWriteInterval: TimeInterval = 60
    }

    private(set) var grants: [AgentGrant]
    /// The pause switch the person set.
    private var pausedByPerson: Bool
    private var storedShortcuts: AgentShortcutsPolicy
    /// Set when the grants file is there and could not be read or decoded.
    /// Every agent is refused and Shortcuts are off, and nothing is written
    /// over the file until the person resets it (``resetUnreadable()``).
    /// Settings shows this.
    private(set) var isUnreadable = false

    /// While set, every call from every agent is refused: the person paused
    /// them, or the grants file could not be read.
    var isPaused: Bool {
        pausedByPerson || isUnreadable
    }

    /// What the Shortcuts actions may read; off while the grants file could
    /// not be read.
    var shortcuts: AgentShortcutsPolicy {
        guard isUnreadable else { return storedShortcuts }
        var off = storedShortcuts
        off.isEnabled = false
        return off
    }

    @ObservationIgnored private let file: URL
    @ObservationIgnored private var lastUsedWritten: [UUID: Date] = [:]

    init(folder: URL) {
        file = folder.appendingPathComponent(Constants.fileName)
        grants = []
        pausedByPerson = false
        storedShortcuts = AgentShortcutsPolicy()
        load()
    }

    /// Read the file again while it could not be read: a file sealed while
    /// the device was locked reads once it is unlocked. Writes nothing.
    func retryIfUnreadable() {
        guard isUnreadable else { return }
        load()
    }

    /// Start over from an empty grants file in place of one that could not be
    /// read: no grants, agents not paused, Shortcuts at their defaults. The
    /// person's answer to ``isUnreadable``; nothing else writes over that file.
    func resetUnreadable() {
        guard isUnreadable else { return }
        grants = []
        pausedByPerson = false
        storedShortcuts = AgentShortcutsPolicy()
        lastUsedWritten = [:]
        isUnreadable = false
        save()
    }

    private func load() {
        switch AgentFiles.load(File.self, from: file) {
        case .missing:
            isUnreadable = false
        case let .value(stored):
            grants = stored.grants
            pausedByPerson = stored.isPaused
            storedShortcuts = stored.shortcuts
            isUnreadable = false
            if stored.droppedGrants > 0 {
                Logger.agent.error("Left out \(stored.droppedGrants, privacy: .public) agent grants that did not decode")
            }
        case .unreadable:
            isUnreadable = true
        }
    }

    // MARK: Authentication

    /// The grant whose token hashes to `hash`, live or not. Every grant is
    /// compared, and each comparison runs over the whole digest, so the time
    /// taken says nothing about which grant matched or how nearly.
    func grant(matching hash: Data) -> AgentGrant? {
        var found: AgentGrant?
        for grant in grants where AgentToken.constantTimeEquals(grant.tokenHash, hash) {
            found = grant
        }
        return found
    }

    // MARK: Changing grants

    /// Make a grant from `draft`. The token is returned here once and kept
    /// nowhere: only its hash is stored.
    func create(_ draft: AgentGrantDraft, now: Date = .now) -> (grant: AgentGrant, token: String) {
        let draft = draft.normalized
        let token = AgentToken.mint()
        let grant = AgentGrant(
            id: UUID(), name: draft.name, tokenPrefix: AgentToken.visiblePrefix(of: token), tokenHash: AgentToken.hash(token),
            scopes: draft.scopes, maxLookbackDays: draft.maxLookbackDays, writeMode: draft.writeMode,
            writePolicy: draft.writePolicy, allowWhileLocked: draft.allowWhileLocked, expiresAt: draft.expiresAt,
            createdAt: now, lastUsedAt: nil, revokedAt: nil,
        )
        grants.append(grant)
        save()
        return (grant, token)
    }

    /// Replace what grant `id` allows with `draft`. Its token stays the same.
    func update(_ id: UUID, with draft: AgentGrantDraft) {
        guard let index = grants.firstIndex(where: { $0.id == id }) else { return }
        let draft = draft.normalized
        grants[index].name = draft.name
        grants[index].scopes = draft.scopes
        grants[index].maxLookbackDays = draft.maxLookbackDays
        grants[index].writeMode = draft.writeMode
        grants[index].writePolicy = draft.writePolicy
        grants[index].allowWhileLocked = draft.allowWhileLocked
        grants[index].expiresAt = draft.expiresAt
        save()
    }

    /// Give grant `id` a new token; the old one stops working at once. A
    /// remote grant's tokens are its client's, renewed by its refresh token,
    /// so it gets none: removing the grant is what signs that client out.
    func rotateToken(of id: UUID) -> String? {
        guard let index = grants.firstIndex(where: { $0.id == id }), grants[index].remote == nil else { return nil }
        let token = AgentToken.mint()
        grants[index].tokenPrefix = AgentToken.visiblePrefix(of: token)
        grants[index].tokenHash = AgentToken.hash(token)
        save()
        return token
    }

    /// Stop grant `id` from authenticating. The grant stays listed, so its
    /// past calls keep their name in the activity log. Returns whether the
    /// file now says so: `false` while it cannot be read or written, and the
    /// revocation then holds only in memory. A grant that is not here has
    /// nothing to stop.
    @discardableResult
    func revoke(_ id: UUID, now: Date = .now) -> Bool {
        guard let index = grants.firstIndex(where: { $0.id == id }) else { return !isUnreadable }
        if grants[index].revokedAt == nil { grants[index].revokedAt = now }
        return save()
    }

    func remove(_ id: UUID) {
        grants.removeAll { $0.id == id }
        lastUsedWritten[id] = nil
        save()
    }

    func setPaused(_ paused: Bool) {
        guard pausedByPerson != paused else { return }
        pausedByPerson = paused
        save()
    }

    func setShortcuts(_ policy: AgentShortcutsPolicy) {
        guard storedShortcuts != policy else { return }
        var policy = policy
        policy.maxLookbackDays = policy.maxLookbackDays.map {
            min(max($0, AgentGrant.lookbackDaysRange.lowerBound), AgentGrant.lookbackDaysRange.upperBound)
        }
        storedShortcuts = policy
        save()
    }

    /// Record that grant `id` was used at `now`.
    func markUsed(_ id: UUID, at now: Date) {
        guard let index = grants.firstIndex(where: { $0.id == id }) else { return }
        grants[index].lastUsedAt = now
        if let written = lastUsedWritten[id], now.timeIntervalSince(written) < Constants.lastUsedWriteInterval, now >= written {
            return
        }
        lastUsedWritten[id] = now
        save()
    }

    // MARK: Remote grants

    /// Make a grant for a remote agent the person approved on the consent
    /// sheet. It authenticates nothing until ``issueRemoteTokens(of:now:)``.
    func createRemote(_ draft: AgentGrantDraft, client: AgentRemoteClient, now: Date = .now) -> AgentGrant {
        let draft = draft.normalized
        let token = AgentToken.mint()
        let grant = AgentGrant(
            id: UUID(), name: draft.name, tokenPrefix: AgentToken.visiblePrefix(of: token), tokenHash: AgentToken.hash(token),
            scopes: draft.scopes, maxLookbackDays: draft.maxLookbackDays, writeMode: draft.writeMode,
            writePolicy: draft.writePolicy, allowWhileLocked: draft.allowWhileLocked, expiresAt: draft.expiresAt,
            createdAt: now, lastUsedAt: nil, revokedAt: nil, remote: .unissued(client, now: now),
        )
        grants.append(grant)
        save()
        return grant
    }

    /// New access and refresh tokens for remote grant `id`, in a new family,
    /// replacing any it had. `nil` when it is not a live remote grant.
    func issueRemoteTokens(of id: UUID, now: Date = .now) -> AgentRemoteTokens? {
        guard let index = grants.firstIndex(where: { $0.id == id }), grants[index].isLive(at: now),
              var binding = grants[index].remote
        else { return nil }
        binding.family = AgentToken.randomBytes(AgentRemoteBinding.familyByteCount)
        binding.familyExpiresAt = now.addingTimeInterval(AgentRemoteBinding.Lifetime.family)
        binding.previousRefreshHash = nil
        binding.rotatedAt = nil
        let tokens = replaceRemoteTokens(at: index, binding: binding, now: now)
        save()
        return tokens
    }

    /// Exchange refresh token `token` of `clientID` at `resource` for new
    /// tokens. The family the token names finds its grant; every grant's
    /// family and current token are compared over the whole digest, so the
    /// time taken says nothing about a match. The token the last refresh
    /// replaced, presented within ``AgentRemoteBinding/Lifetime/retryGrace``
    /// while neither new token has been used, is a retry. Any other token of
    /// a family that is not the family's current one is a replay, which the
    /// caller answers by revoking the grant. A grant in `refusing` is being
    /// revoked and gets nothing.
    func refreshRemote(
        _ token: String, clientID: String, resource: String, refusing: Set<UUID> = [], now: Date = .now,
    ) -> AgentRemoteRefresh {
        guard let family = AgentRemoteBinding.family(of: token) else { return .refused }
        let hash = AgentToken.hash(token)
        var match: (index: Int, current: Bool, previous: Bool)?
        for index in grants.indices {
            guard let binding = grants[index].remote, binding.family.count == AgentRemoteBinding.familyByteCount else { continue }
            let sameFamily = AgentToken.constantTimeEquals(binding.family, family)
            let current = AgentToken.constantTimeEquals(binding.refreshTokenHash, hash)
            let previous = AgentToken.constantTimeEquals(binding.previousRefreshHash ?? Data(), hash)
            if sameFamily { match = (index, current, previous) }
        }
        guard let match, let binding = grants[match.index].remote else { return .refused }
        let grant = grants[match.index]
        let id = grant.id
        let answerable = !refusing.contains(id) && grant.isLive(at: now) && binding.familyExpiresAt > now
            && binding.client.clientID == clientID && binding.client.resource == resource
        guard match.current else {
            guard match.previous, answerable, let rotatedAt = binding.rotatedAt,
                  now >= rotatedAt, now.timeIntervalSince(rotatedAt) <= AgentRemoteBinding.Lifetime.retryGrace,
                  grant.lastUsedAt.map({ $0 < rotatedAt }) ?? true
            else { return .replayed(grantID: id) }
            return .retry(grantID: id)
        }
        guard answerable, binding.refreshExpiresAt > now else { return .refused }
        var rotated = binding
        rotated.previousRefreshHash = hash
        rotated.rotatedAt = now
        let tokens = replaceRemoteTokens(at: match.index, binding: rotated, now: now)
        save()
        return .issued(tokens)
    }

    private func replaceRemoteTokens(at index: Int, binding: AgentRemoteBinding, now: Date) -> AgentRemoteTokens {
        let access = AgentToken.mint()
        let refresh = AgentRemoteBinding.mintRefresh(family: binding.family)
        var binding = binding
        binding.accessExpiresAt = now.addingTimeInterval(AgentRemoteBinding.Lifetime.access)
        binding.refreshTokenHash = AgentToken.hash(refresh)
        binding.refreshExpiresAt = min(now.addingTimeInterval(AgentRemoteBinding.Lifetime.refresh), binding.familyExpiresAt)
        grants[index].tokenPrefix = AgentToken.visiblePrefix(of: access)
        grants[index].tokenHash = AgentToken.hash(access)
        grants[index].remote = binding
        return AgentRemoteTokens(
            accessToken: access, refreshToken: refresh, expiresIn: Int(AgentRemoteBinding.Lifetime.access),
            scopes: grants[index].scopes, grantID: grants[index].id,
        )
    }

    /// Write the file whole. Never while it could not be read: what is in
    /// memory then is not what the file holds.
    @discardableResult
    private func save() -> Bool {
        guard !isUnreadable else {
            Logger.agent.error("Left an unreadable agent grants file as it is")
            return false
        }
        return AgentFiles.write(File(grants: grants, isPaused: pausedByPerson, shortcuts: storedShortcuts), to: file)
    }
}
