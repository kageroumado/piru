import Foundation
import SwiftData
import Testing
@testable import Piru

/// A pipeline over journals of the test's own: an in-memory store per lens, a
/// folder per lens for the agent files, a clock, and a lock the test holds.
@MainActor
final class AgentTestBench {
    /// Held for the bench's lifetime: a `ModelContext` does not retain its container.
    let container: ModelContainer
    let decoyContainer: ModelContainer
    let root: URL
    let realID = UUID()
    let decoyID = UUID()
    let lockFixture: AppLockFixture
    var lock: AppLockStore

    /// The wall clock at the bench's start, to the second: the session
    /// engine reads `DebugClock.now`, so a pinned date would disagree with it.
    var now = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
    var lens = JournalLens.real
    var isStandIn = false
    var filesAreReadable = true
    /// The custom stores an agent call reads in place of the shared ones, as
    /// the app binds the owner's while a linked profile shows.
    var customStores: (substances: CustomSubstanceStore, units: CustomUnitStore)?
    /// The journal a write lands in, when it is not the one that shows.
    var writeJournal: ModelContainer?
    /// Runs while a call makes its journal ready, inside the await.
    var onPrepare: (@MainActor () -> Void)?
    /// Whether a custom scope was bound at each resolution of the write
    /// journal, which in the app may leave a linked profile.
    private(set) var writeJournalScopes: [Bool] = []
    /// Runs at each resolution of the write journal.
    var onWriteJournal: (@MainActor () -> Void)?
    private(set) var prepareCount = 0

    private(set) lazy var enforcer = AgentPolicyEnforcer(environment: environment)

    init() throws {
        container = try Self.makeContainer()
        decoyContainer = try Self.makeContainer()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(ProfileRegistry.deviceOnlyFolderName, isDirectory: true)
            .appendingPathComponent(AgentFiles.folderName, isDirectory: true)
        lockFixture = try AppLockFixture()
        lock = lockFixture.launch()
    }

    isolated deinit {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent().deletingLastPathComponent())
    }

    static func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    private var environment: AgentEnvironment {
        var environment = AgentEnvironment()
        environment.now = { [unowned self] in now }
        environment.lens = { [unowned self] in lens }
        environment.folder = { [unowned self] in folder(for: $0) }
        environment.filesAreReadable = { [unowned self] in filesAreReadable }
        environment.lock = lock
        environment.readJournal = { [unowned self] in shownContainer }
        environment.writeJournal = { [unowned self] in
            writeJournalScopes.append(CustomsScope.isBound)
            onWriteJournal?()
            return writeJournal ?? shownContainer
        }
        environment.journalIsStandIn = { [unowned self] _ in isStandIn }
        environment.journalID = { [unowned self] in lens == .decoy ? decoyID : realID }
        environment.customs = { [] }
        environment.customStores = { [unowned self] in customStores }
        environment.weightKg = { _ in 70 }
        environment.profileLabel = { [unowned self] in lens == .decoy ? "Decoy" : "Me" }
        environment.prepare = { [unowned self] _ in
            prepareCount += 1
            await SubstanceStore.shared.ensureAllLoaded()
            // A real journal's preparation suspends; so does this one, so
            // calls of one grant interleave as they would in the app.
            await Task.yield()
            onPrepare?()
        }
        return environment
    }

    /// The journal that shows.
    var shownContainer: ModelContainer {
        lens == .decoy ? decoyContainer : container
    }

    var context: ModelContext {
        container.mainContext
    }

    func folder(for lens: JournalLens) -> URL {
        root.appendingPathComponent((lens == .decoy ? decoyID : realID).uuidString, isDirectory: true)
    }

    func stores(_ lens: JournalLens = .real) throws -> AgentLensStores {
        try #require(enforcer.stores(for: lens))
    }

    // MARK: Lock

    /// Turn Piru's lock on and come back locked, as a launch would. Call it
    /// before the first use of ``enforcer``.
    func lockPiru() async throws {
        try await lock.enable(passcode: "111111")
        lock = lockFixture.launch()
        #expect(lock.isLocked)
    }

    // MARK: Grants

    /// Make a grant in `lens` and return its token.
    @discardableResult
    func grant(
        _ scopes: Set<AgentScope>,
        lookbackDays: Int? = nil,
        writeMode: AgentWriteMode = .disabled,
        policy: AgentWritePolicy? = nil,
        allowWhileLocked: Bool = false,
        expiresAt: Date? = nil,
        name: String = "Test agent",
        in lens: JournalLens = .real,
    ) throws -> (grant: AgentGrant, token: String) {
        try stores(lens).grants.create(
            AgentGrantDraft(
                name: name, scopes: scopes, maxLookbackDays: lookbackDays, writeMode: writeMode, writePolicy: policy,
                allowWhileLocked: allowWhileLocked, expiresAt: expiresAt,
            ),
            now: now,
        )
    }

    /// A grant that may call every write tool.
    func writingGrant(
        _ mode: AgentWriteMode = .direct,
        scopes: Set<AgentScope> = [.reference, .active],
        maxWritesPerDay: Int = 10,
        allowedSubstances: [String]? = nil,
        maxBackdateHours: Int = 24,
        requireDryRunCheck: Bool = false,
        lookbackDays: Int? = nil,
    ) throws -> (grant: AgentGrant, token: String) {
        try grant(scopes, lookbackDays: lookbackDays, writeMode: mode, policy: AgentWritePolicy(
            allowedTools: Set(AgentWriteTool.allCases), maxWritesPerDay: maxWritesPerDay, allowedSubstances: allowedSubstances,
            maxBackdateHours: maxBackdateHours, requireDryRunCheck: requireDryRunCheck,
        ))
    }

    // MARK: Calling

    func call(_ tool: String, _ arguments: [String: AgentJSON] = [:], token: String) async -> AgentToolResult {
        await enforcer.call(tool, arguments: .object(arguments), caller: .token(token))
    }

    /// The structured content of a call that must succeed.
    func answer(_ tool: String, _ arguments: [String: AgentJSON] = [:], token: String) async throws -> AgentJSON {
        let result = await call(tool, arguments, token: token)
        if let error = result.error {
            Issue.record("\(tool) was refused: \(error.code.rawValue): \(error.message)")
        }
        return result.structuredContent
    }

    /// The code a call is refused with, or `nil` when it is answered.
    func refusal(_ tool: String, _ arguments: [String: AgentJSON] = [:], token: String) async -> AgentErrorCode? {
        await call(tool, arguments, token: token).error?.code
    }

    // MARK: Journal

    /// Log a dose `hoursAgo` hours before the bench's clock, in a session of its own.
    @discardableResult
    func dose(
        _ substance: String,
        _ amount: Double,
        unit: String = "mg",
        route: RouteOfAdministration = .oral,
        hoursAgo: Double,
        notes: String? = nil,
        tags: [String] = [],
        place: String? = nil,
        in lens: JournalLens = .real,
    ) -> DoseEntry {
        let context = (lens == .decoy ? decoyContainer : container).mainContext
        let time = now.addingTimeInterval(-hoursAgo * 3_600)
        let entry = DoseEntry(
            substance: substance, amount: amount, unit: unit, route: route,
            substanceUID: SubstanceLibrary.lookup(substance)?.substanceUID, timestamp: time, notes: notes, tags: tags,
            locationName: place, latitude: place == nil ? nil : 48.8566, longitude: place == nil ? nil : 2.3522,
        )
        let session = Session(startDate: time)
        context.insert(session)
        context.insert(entry)
        entry.session = session
        return entry
    }

    func save() throws {
        try container.mainContext.save()
        try decoyContainer.mainContext.save()
    }

    func doseCount(in lens: JournalLens = .real) throws -> Int {
        try (lens == .decoy ? decoyContainer : container).mainContext.fetchCount(FetchDescriptor<DoseEntry>())
    }
}

extension AgentJSON {
    /// The elements of an array, or none for any other value.
    var items: [AgentJSON] {
        arrayValue ?? []
    }

    /// What `_meta.redactionsApplied` lists.
    var redactions: [String] {
        self[AgentTool.metaKey]?["redactionsApplied"]?.items.compactMap(\.stringValue) ?? []
    }

    /// The refusal's code, for a failed call's structured content.
    var errorCode: String? {
        self["error"]?["code"]?.stringValue
    }
}

extension Result where Failure == AgentError {
    /// The refusal, or `nil` for a success.
    var error: AgentError? {
        if case let .failure(error) = self { return error }
        return nil
    }
}
