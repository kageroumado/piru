import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("Privacy — links while the decoy shows")
@MainActor
struct DecoyDeepLinkTests {
    private func link(_ profile: UUID) throws -> URL {
        try DeepLink.tagging(#require(URL(string: "piru://day")), profile: profile)
    }

    @Test
    func `A link that names a hidden profile goes nowhere`() throws {
        let fixture = try LensFixture()
        let directory = fixture.directory
        let owner = directory.owner
        let alice = try directory.addProfile(name: "Alice")
        let friend = try directory.savePerson(
            personID: UUID(), name: "Friend", avatar: .monogram(for: "Friend"), publicKey: Data(repeating: 1, count: 32),
        )
        let decoy = try directory.addDecoyProfile()

        var routed: [URL] = []
        func open(_ url: URL) {
            ProfileSwitcher.open(url, directory: directory) { routed.append($0) }
        }

        // The user's own journal: its own links work, the decoy's do not exist.
        #expect(ProfileSwitcher.canOpen(alice.id, directory: directory))
        #expect(ProfileSwitcher.canOpen(friend.id, directory: directory))
        #expect(ProfileSwitcher.canOpen(PiruProfile.legacyOwnerID, directory: directory))
        #expect(!ProfileSwitcher.canOpen(decoy.id, directory: directory))
        try open(link(owner.id))
        try open(link(friend.id))
        try open(link(decoy.id))
        #expect(routed.count == 2)

        // The decoy journal: every real profile's link, and a paired
        // person's, is refused. A link that names nobody opens as it is.
        try fixture.show(.decoy)
        routed = []
        #expect(!ProfileSwitcher.canOpen(owner.id, directory: directory))
        #expect(!ProfileSwitcher.canOpen(alice.id, directory: directory))
        #expect(!ProfileSwitcher.canOpen(friend.id, directory: directory))
        #expect(ProfileSwitcher.canOpen(decoy.id, directory: directory))
        try open(link(owner.id))
        try open(link(alice.id))
        try open(link(friend.id))
        #expect(routed.isEmpty)
        try open(link(decoy.id))
        try open(#require(URL(string: "piru://day")))
        #expect(routed.count == 2)
        #expect(directory.activeProfileID == decoy.id)
    }

    @Test
    func `A link that arrives while Piru is locked waits for the unlock`() async throws {
        let fixture = try LensFixture()
        let lockFixture = try AppLockFixture()
        try await lockFixture.launch().enable(passcode: "111111")
        let lock = lockFixture.launch()
        #expect(lock.isLocked)

        var routed: [URL] = []
        let url = try #require(URL(string: "piru://day"))
        ProfileSwitcher.open(url, directory: fixture.directory, lock: lock) { routed.append($0) }
        #expect(routed.isEmpty)

        #expect(await lock.submit("111111") == .accepted)
        #expect(routed == [url])
        // It is followed once: the next unlock opens nothing.
        lock.lock(manual: true)
        #expect(await lock.submit("111111") == .accepted)
        #expect(routed == [url])
    }

    @Test
    func `A link that arrives past Lock After waits for the unlock`() async throws {
        let fixture = try LensFixture()
        let lockFixture = try AppLockFixture()
        let lock = lockFixture.launch()
        try await lock.enable(passcode: "111111")
        lock.setLockDelay(.oneMinute)
        lock.movedToBackground()
        lockFixture.wait(61)

        var routed: [URL] = []
        let url = try #require(URL(string: "piru://day"))
        ProfileSwitcher.open(url, directory: fixture.directory, lock: lock) { routed.append($0) }
        #expect(routed.isEmpty)
        #expect(lock.isLocked)

        #expect(await lock.submit("111111") == .accepted)
        #expect(routed == [url])
    }
}

/// The shortcuts that open Piru on a screen, run while Piru is locked: each
/// opens Piru and nothing else until the lock screen lifts.
@Suite("Privacy — shortcuts that open Piru while it is locked")
@MainActor
struct LockedOpeningIntentTests {
    private let lockFixture: AppLockFixture
    private let navigator: AppNavigator
    /// Two journals: the one showing when the shortcut ran, and the one the
    /// code typed at the lock screen opens.
    private let before: ModelContainer
    private let after: ModelContainer

    init() throws {
        lockFixture = try AppLockFixture()
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.locked-intents.\(UUID().uuidString)"))
        navigator = AppNavigator(selectedTab: .journal, storage: defaults, layout: TabLayoutStore(defaults: defaults))
        before = try Self.container()
        after = try Self.container()
    }

    private static func container() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    private func locked() async throws -> AppLockStore {
        try await lockFixture.launch().enable(passcode: "111111")
        let lock = lockFixture.launch()
        #expect(lock.isLocked)
        return lock
    }

    @Test
    func `Add Session Note answers the same with no session, and opens after the unlock`() async throws {
        let unlocked = lockFixture.launch()
        #expect(throws: AddSessionNoteIntent.Failure.self) {
            try AddSessionNoteIntent.open(.note, navigator: navigator, lock: unlocked) { before }
        }

        let lock = try await locked()
        let journal = ShownJournal(before)
        // No session in the journal showing: the shortcut still answers plainly.
        try AddSessionNoteIntent.open(.note, navigator: navigator, lock: lock) { journal.container }
        #expect(navigator.sheetStack.isEmpty)

        // The code typed opens a journal with a session: the note opens on it.
        let session = Session(startDate: .now.addingTimeInterval(-3_600))
        after.mainContext.insert(session)
        let dose = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: session.startDate)
        after.mainContext.insert(dose)
        dose.session = session
        try after.mainContext.save()
        journal.container = after
        #expect(await lock.submit("111111") == .accepted)
        guard case let .sessionNoteEditor(sessionID, _, _, _)? = navigator.sheetStack.last else {
            Issue.record("no note sheet: \(navigator.sheetStack)")
            return
        }
        #expect(sessionID == session.id)
    }

    @Test
    func `Start Dose Log raises its quick log only after the unlock`() async throws {
        let lock = try await locked()
        let sheet = SheetRoute.quickLog(routine: nil, prefillSubstance: "Caffeine", prefillDose: nil, prefillRoute: nil)
        try StartDoseLogIntent.open(sheet, navigator: navigator, lock: lock)
        #expect(navigator.sheetStack.isEmpty)

        #expect(await lock.submit("111111") == .accepted)
        #expect(navigator.sheetStack.last == sheet)
    }

    @Test
    func `Open Screen leaves the journal as it is until the unlock`() async throws {
        let lock = try await locked()
        let sheet = SheetRoute.quickLog(routine: nil, prefillSubstance: nil, prefillDose: nil, prefillRoute: nil)
        navigator.present(sheet)
        try OpenScreenIntent.open(.inventory, navigator: navigator, lock: lock) { before }
        #expect(navigator.sheetStack == [sheet])
        #expect(navigator.selectedTab == .journal)
        #expect(navigator.path(for: .tools).isEmpty)

        #expect(await lock.submit("111111") == .accepted)
        #expect(navigator.sheetStack.isEmpty)
        #expect(navigator.selectedTab == .tools)
        #expect(navigator.path(for: .tools) == [.tool(.inventory)])
    }

    @Test
    func `Only the last shortcut held runs`() async throws {
        let lock = try await locked()
        try OpenScreenIntent.open(.inventory, navigator: navigator, lock: lock) { before }
        let sheet = SheetRoute.quickLog(routine: nil, prefillSubstance: "Caffeine", prefillDose: nil, prefillRoute: nil)
        try StartDoseLogIntent.open(sheet, navigator: navigator, lock: lock)

        #expect(await lock.submit("111111") == .accepted)
        #expect(navigator.path(for: .tools).isEmpty)
        #expect(navigator.sheetStack == [sheet])
    }
}

/// The journal the unlock code shows, which the intent reads only once the code is typed.
private final class ShownJournal {
    var container: ModelContainer

    init(_ container: ModelContainer) {
        self.container = container
    }
}
