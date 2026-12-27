import Foundation
import Observation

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
    init(from decoder: Decoder) throws {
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
    func encode(to encoder: Encoder) throws {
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

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            grants = try values.decodeIfPresent([AgentGrant].self, forKey: .grants) ?? []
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
    /// While set, every call from every agent is refused.
    private(set) var isPaused: Bool
    private(set) var shortcuts: AgentShortcutsPolicy

    @ObservationIgnored private let file: URL
    @ObservationIgnored private var lastUsedWritten: [UUID: Date] = [:]

    init(folder: URL) {
        file = folder.appendingPathComponent(Constants.fileName)
        let stored = AgentFiles.read(File.self, from: file) ?? File()
        grants = stored.grants
        isPaused = stored.isPaused
        shortcuts = stored.shortcuts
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

    /// Give grant `id` a new token; the old one stops working at once.
    func rotateToken(of id: UUID) -> String? {
        guard let index = grants.firstIndex(where: { $0.id == id }) else { return nil }
        let token = AgentToken.mint()
        grants[index].tokenPrefix = AgentToken.visiblePrefix(of: token)
        grants[index].tokenHash = AgentToken.hash(token)
        save()
        return token
    }

    /// Stop grant `id` from authenticating. The grant stays listed, so its
    /// past calls keep their name in the activity log.
    func revoke(_ id: UUID, now: Date = .now) {
        guard let index = grants.firstIndex(where: { $0.id == id }), grants[index].revokedAt == nil else { return }
        grants[index].revokedAt = now
        save()
    }

    func remove(_ id: UUID) {
        grants.removeAll { $0.id == id }
        lastUsedWritten[id] = nil
        save()
    }

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        save()
    }

    func setShortcuts(_ policy: AgentShortcutsPolicy) {
        guard shortcuts != policy else { return }
        var policy = policy
        policy.maxLookbackDays = policy.maxLookbackDays.map {
            min(max($0, AgentGrant.lookbackDaysRange.lowerBound), AgentGrant.lookbackDaysRange.upperBound)
        }
        shortcuts = policy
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

    private func save() {
        AgentFiles.write(File(grants: grants, isPaused: isPaused, shortcuts: shortcuts), to: file)
    }
}
