import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("Privacy — the decoy routine")
struct DecoyRoutineTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }

    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    @Test
    func `The same seed and day always give the same doses`() {
        let a = DecoyRoutine.doses(on: now, seed: 42, calendar: calendar)
        let b = DecoyRoutine.doses(on: now, seed: 42, calendar: calendar)
        #expect(a == b)
        let week = (0 ..< 7).map { DecoyRoutine.doses(on: now.addingTimeInterval(Double($0) * -86_400), seed: 42, calendar: calendar) }
        #expect(Set(week.map { $0.map(\.timestamp.timeIntervalSince1970).map { Int($0) % 86_400 } }).count > 1)
    }

    @Test
    func `Nine weeks read as an everyday routine: coffee and vitamins often, the rest now and then`() {
        let doses = DecoyRoutine.doses(after: nil, upTo: now, seed: 7, calendar: calendar)
        let days = Double(DecoyRoutine.daysOfHistory + 1)
        func perDay(_ name: String) -> Double {
            Double(Set(doses.filter { $0.substance == name }.map { calendar.startOfDay(for: $0.timestamp) }).count) / days
        }
        #expect(Set(doses.map(\.substance)) == ["Caffeine", "Vitamin D3", "Magnesium", "Melatonin", "Ibuprofen"])
        #expect((0.7 ... 0.97).contains(perDay("Caffeine")))
        #expect((0.8 ... 1.0).contains(perDay("Vitamin D3")))
        #expect((0.75 ... 1.0).contains(perDay("Magnesium")))
        #expect((0.08 ... 0.45).contains(perDay("Melatonin")))
        #expect((0.02 ... 0.3).contains(perDay("Ibuprofen")))
        #expect(doses == doses.sorted { $0.timestamp < $1.timestamp })
        #expect(doses.allSatisfy { $0.timestamp <= now })
        #expect(doses.first.map { now.timeIntervalSince($0.timestamp) > 62 * 86_400 } == true)
        // The times move from day to day.
        let coffeeMinutes = Set(doses.filter { $0.substance == "Caffeine" }.map {
            calendar.component(.hour, from: $0.timestamp) * 60 + calendar.component(.minute, from: $0.timestamp)
        })
        #expect(coffeeMinutes.count > 20)
    }

    @Test
    func `Filling the days away continues the routine with no gap and no repeat`() {
        let start = now.addingTimeInterval(-20 * 86_400)
        let middle = now.addingTimeInterval(-6 * 86_400 - 5_000)
        let first = DecoyRoutine.doses(after: nil, upTo: start, seed: 9, calendar: calendar)
        let second = DecoyRoutine.doses(after: start, upTo: middle, seed: 9, calendar: calendar)
        let third = DecoyRoutine.doses(after: middle, upTo: now, seed: 9, calendar: calendar)
        let whole = DecoyRoutine.doses(after: nil, upTo: now, seed: 9, calendar: calendar)
        // The history reaches back from the day it is made, so the pieces
        // equal the part of the whole they cover.
        let covered = whole.filter { $0.timestamp >= first.first!.timestamp }
        #expect((first + second + third).suffix(covered.count).map(\.timestamp) == covered.map(\.timestamp))
        #expect(second.allSatisfy { $0.timestamp > start && $0.timestamp <= middle })
        #expect(third.allSatisfy { $0.timestamp > middle && $0.timestamp <= now })
        #expect(DecoyRoutine.doses(after: now, upTo: now, seed: 9, calendar: calendar).isEmpty)
    }
}

/// A decoy journal over a scratch directory and an in-memory vault. Switching
/// profiles activates the store and nothing else: no singleton is rebound.
@MainActor
final class DecoyFixture {
    let lens: LensFixture
    let storage = InMemorySecretStorage()
    let vault: PasscodeVault
    var clock = Date(timeIntervalSince1970: 1_795_000_000)
    /// How many times a journal ended every Live Activity.
    var endedLiveActivities = 0
    /// The journals a journal forgot once it deleted them.
    var forgottenJournals: [UUID] = []

    init() throws {
        lens = try LensFixture()
        vault = PasscodeVault(storage: storage, rounds: 1_000)
    }

    func journal(over directory: ProfileDirectory? = nil) -> DecoyJournal {
        DecoyJournal(
            directory: directory ?? lens.directory, vault: vault, defaults: lens.defaults,
            switchTo: { id, directory in _ = directory.activate(id) },
            endLiveActivities: { [unowned self] in endedLiveActivities += 1 },
            forgetJournal: { [unowned self] in forgottenJournals.append($0) },
            now: { [unowned self] in clock },
        )
    }

    func entries(in container: ModelContainer) throws -> [DoseEntry] {
        try container.mainContext.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp)]))
    }
}

@Suite("Privacy — the decoy journal", .serialized)
@MainActor
struct DecoyJournalTests {
    @Test
    func `Turning it on writes the routine into a journal that stays hidden`() async throws {
        let fixture = try DecoyFixture()
        let directory = fixture.lens.directory
        let journal = fixture.journal()
        #expect(!journal.isEnabled)
        try await journal.turnOn()

        #expect(journal.isEnabled)
        #expect(!journal.isShowing)
        #expect(directory.profiles.count == 1)
        let entries = try fixture.entries(in: #require(directory.decoyContainer()))
        #expect(entries.count > 150)
        #expect(entries.allSatisfy { $0.timestamp <= fixture.clock })
        #expect(Set(entries.map(\.substance)).isSuperset(of: ["Caffeine", "Vitamin D3", "Magnesium"]))
        // An entry of the routine is a plain entry: nothing marks it.
        #expect(entries.allSatisfy { $0.notes == nil && $0.tags.isEmpty })
        // The user's own journal holds none of it.
        #expect(try fixture.entries(in: directory.activeContainer).isEmpty)
    }

    @Test
    func `Showing it flips the lens, and only the real journal's passcode path brings it back`() async throws {
        let fixture = try DecoyFixture()
        let directory = fixture.lens.directory
        let alice = try directory.addProfile(name: "Alice")
        _ = directory.activate(alice.id)
        PrivacySettings.setAppLockEnabled(true, defaults: fixture.lens.defaults)
        let journal = fixture.journal()
        try await journal.turnOn()
        let decoy = try #require(directory.decoyProfile)

        await journal.opening(.decoy)
        #expect(journal.isShowing)
        #expect(directory.activeProfileID == decoy.id)
        #expect(directory.profiles.map(\.id) == [decoy.id])

        // Face ID opens whichever journal is showing: the decoy stays.
        await journal.opening(nil)
        #expect(journal.isShowing)
        // The shortcut only ever switches one way.
        await journal.shortcutRan()
        #expect(journal.isShowing)

        // The real passcode: back on the profile the journal was left on.
        await journal.opening(.real)
        #expect(!journal.isShowing)
        #expect(directory.activeProfileID == alice.id)
        #expect(directory.profiles.count == 2)
    }

    @Test
    func `The days away are filled in each time it shows`() async throws {
        let fixture = try DecoyFixture()
        let directory = fixture.lens.directory
        let journal = fixture.journal()
        try await journal.turnOn()
        let container = try #require(directory.decoyContainer())
        let before = try fixture.entries(in: container)

        fixture.clock += 5 * 86_400
        await journal.show()
        let after = try fixture.entries(in: container)
        let added = after.filter { $0.timestamp > before.last!.timestamp }
        #expect(added.count >= 8)
        #expect(after.count == before.count + added.count)
        // No day of the gap is empty-handed, and none is logged twice.
        let calendar = Calendar.current
        let gapDays = Set(added.map { calendar.startOfDay(for: $0.timestamp) })
        #expect(gapDays.count >= 5)
        #expect(Set(after.map { "\($0.substance)|\($0.timestamp.timeIntervalSince1970)" }).count == after.count)

        await journal.showReal()
        await journal.show()
        #expect(try fixture.entries(in: container).count == after.count)
    }

    @Test
    func `The shortcut works only while Back Tap and App Lock are on`() async throws {
        let fixture = try DecoyFixture()
        let journal = fixture.journal()
        await journal.shortcutRan()
        #expect(!journal.isShowing)

        try await journal.turnOn()
        // With App Lock off there is no way back: the shortcut does nothing.
        await journal.shortcutRan()
        #expect(!journal.isShowing)

        PrivacySettings.setAppLockEnabled(true, defaults: fixture.lens.defaults)
        journal.setAllowsShortcut(false)
        await journal.shortcutRan()
        #expect(!journal.isShowing)
        journal.setAllowsShortcut(true)
        await journal.shortcutRan()
        #expect(journal.isShowing)
    }

    @Test
    func `Every Launch opens the decoy on a cold launch and on every lock`() async throws {
        let fixture = try DecoyFixture()
        PrivacySettings.setAppLockEnabled(true, defaults: fixture.lens.defaults)
        let journal = fixture.journal()
        try await journal.turnOn()
        journal.setShowsEveryLaunch(true)
        let decoy = try #require(fixture.lens.directory.decoyProfile)

        // A cold launch: the lens is flipped before the store opens.
        let directory = ProfileDirectory(
            directory: fixture.lens.folder, defaults: fixture.lens.defaults,
            identities: ShareIdentityStore(storage: InMemoryShareIdentityStorage()),
        ) { _, url in StoreRecovery.openContainer(at: url).container }
        let launched = fixture.journal(over: directory)
        launched.prepareLaunch()
        directory.openActiveStore()
        #expect(launched.isShowing)
        #expect(directory.activeProfileID == decoy.id)
        #expect(directory.profiles.map(\.id) == [decoy.id])

        // The passcode brings the journal back; the next lock shows the decoy.
        await launched.showReal()
        #expect(!launched.isShowing)
        await launched.show()
        #expect(launched.isShowing)

        // With Every Launch off, a launch opens whatever was showing.
        await launched.showReal()
        launched.setShowsEveryLaunch(false)
        launched.prepareLaunch()
        #expect(!launched.isShowing)

        // With App Lock turned off there is no way back: Every Launch opens
        // nothing.
        launched.setShowsEveryLaunch(true)
        PrivacySettings.setAppLockEnabled(false, defaults: fixture.lens.defaults)
        launched.prepareLaunch()
        #expect(!launched.isShowing)
    }

    @Test
    func `A launch that finds the decoy showing with no real passcode opens the user's own journal`() async throws {
        let fixture = try DecoyFixture()
        let directory = fixture.lens.directory
        let alice = try directory.addProfile(name: "Alice")
        _ = directory.activate(alice.id)
        let lock = AppLockStore(
            vault: fixture.vault, biometrics: { _ in nil }, defaults: fixture.lens.defaults, answerDuration: .zero,
        )
        try await lock.enable(passcode: "111111")
        let journal = fixture.journal()
        try await journal.turnOn()
        await journal.opening(.decoy)

        // App Lock turned off from the decoy keeps the real passcode: the
        // decoy stays, and the way back is turning it on there again.
        try await lock.disable()
        let relaunched = fixture.lens.relaunched()
        let launched = fixture.journal(over: relaunched)
        var leaves = 0
        launched.left = { leaves += 1 }
        await lock.reconcile()
        await launched.finishLaunch()
        #expect(launched.isShowing)

        // App Lock that reads as off while the real passcode is still there
        // was lost, not turned off: the decoy stays.
        PrivacySettings.setAppLockEnabled(false, defaults: fixture.lens.defaults)
        await lock.reconcile()
        await launched.finishLaunch()
        #expect(launched.isShowing)

        // Nor does a Keychain that can't be read say the passcode is gone,
        // whatever App Lock reads as: the decoy stays.
        PrivacySettings.setAppLockEnabled(false, defaults: fixture.lens.defaults)
        fixture.storage.setDeviceLocked(true)
        await lock.reconcile()
        await launched.finishLaunch()
        #expect(launched.isShowing)
        fixture.storage.setDeviceLocked(false)

        // App Lock turned off from the user's own journal forgot the real
        // passcode, and nothing else brings that journal back: the launch does.
        try await fixture.vault.remove()
        await lock.reconcile()
        await launched.finishLaunch()
        #expect(!launched.isShowing)
        #expect(leaves == 1)
        #expect(relaunched.activeProfileID == alice.id)
        #expect(fixture.lens.relaunched().lens == .real)
    }

    @Test
    func `A launch that opens the decoy ends the Live Activity of the user's own journal`() async throws {
        let fixture = try DecoyFixture()
        PrivacySettings.setAppLockEnabled(true, defaults: fixture.lens.defaults)
        let journal = fixture.journal()
        try await journal.turnOn()

        // Every Launch off: the launch opens the user's own journal, whose
        // Live Activity its session recovery picks up again.
        journal.prepareLaunch()
        #expect(fixture.endedLiveActivities == 0)

        // Every Launch on: the activity goes before the decoy's store opens,
        // so nothing is left for the decoy's session recovery to adopt.
        journal.setShowsEveryLaunch(true)
        journal.prepareLaunch()
        #expect(journal.isShowing)
        #expect(fixture.endedLiveActivities == 1)

        // A launch with the decoy already showing has nothing of the user's
        // own journal on the Lock Screen.
        journal.prepareLaunch()
        #expect(fixture.endedLiveActivities == 1)
    }

    @Test
    func `Turning it off deletes the decoy, its passcode and its choices`() async throws {
        let fixture = try DecoyFixture()
        let directory = fixture.lens.directory
        try await fixture.vault.setPasscode("111111")
        let journal = fixture.journal()
        try await journal.turnOn()
        try await journal.setPasscode("000000")
        #expect(journal.usesPasscode)
        #expect(await fixture.vault.match("000000") == .decoy)
        let decoy = try #require(directory.decoyProfile)
        let store = directory.storeURL(for: decoy)

        // The decoy never offers the switch: turning off from it does nothing.
        await journal.show()
        try await journal.turnOff()
        #expect(journal.isEnabled)
        await journal.showReal()

        try await journal.turnOff()
        #expect(!journal.isEnabled)
        #expect(!journal.usesPasscode)
        #expect(directory.decoyProfile == nil)
        #expect(!FileManager.default.fileExists(atPath: store.path))
        #expect(fixture.forgottenJournals == [decoy.id])
        #expect(await fixture.vault.match("000000") == .none)
        #expect(await fixture.vault.match("111111") == .passcode)
        #expect(!fixture.journal().isEnabled)
    }
}

@Suite("Privacy — App Lock while the decoy shows")
@MainActor
struct AppLockDecoyTests {
    /// App Lock on with a passcode and a decoy passcode, relaunched under `lens`.
    private func locked(_ fixture: AppLockFixture, lens: JournalLens) async throws -> AppLockStore {
        try await fixture.launch().enable(passcode: "111111")
        try await fixture.vault.setDecoyPasscode("000000")
        PrivacySettings.setLens(lens, defaults: fixture.defaults)
        return fixture.launch()
    }

    @Test
    func `The lock screen names the journal each code opens`() async throws {
        let fixture = try AppLockFixture()
        let lock = try await locked(fixture, lens: .real)
        var opened: [JournalLens?] = []
        lock.opening = { opened.append($0) }
        #expect(await lock.submit("000000") == .accepted)
        lock.lock(manual: true)
        #expect(await lock.submit("111111") == .accepted)
        lock.lock(manual: true)
        await lock.unlockWithBiometrics()
        #expect(opened == [.decoy, .real, nil])
    }

    @Test
    func `From the decoy, the Privacy page only ever reaches the decoy passcode`() async throws {
        let fixture = try AppLockFixture()
        let lock = try await locked(fixture, lens: .decoy)
        #expect(await lock.submit("000000") == .accepted)

        // Confirming takes the decoy passcode, never the real one.
        #expect(await lock.confirm("111111") == .wrong)
        #expect(await lock.confirm("000000") == .accepted)

        try await lock.changePasscode(to: "222222")
        #expect(await fixture.vault.match("222222") == .decoy)
        #expect(await fixture.vault.match("000000") == .none)
        #expect(await fixture.vault.match("111111") == .passcode)

        // Changing it to the real passcode is not refused, and confirms nothing.
        try await lock.changePasscode(to: "111111")
        #expect(await fixture.vault.match("111111") == .passcode)
    }

    @Test
    func `Guessing the real passcode through the decoy's Change Passcode runs into the delay`() async throws {
        let fixture = try AppLockFixture()
        let lock = try await locked(fixture, lens: .decoy)
        #expect(await lock.submit("000000") == .accepted)

        // Each change is a guess that could be tried at the lock screen, and
        // opening with the decoy passcode does not wipe the count.
        var current = "000000"
        for guess in ["100000", "200000", "300000", "400000"] {
            #expect(await lock.confirm(current) == .accepted)
            try await lock.changePasscode(to: guess)
            lock.lock(manual: true)
            #expect(await lock.submit(guess) == .accepted)
            current = guess
        }
        #expect(await lock.confirm(current) == .accepted)
        try await lock.changePasscode(to: "500000")
        // The fifth change in a row starts the delay; nothing is checked now.
        lock.lock(manual: true)
        #expect(await lock.submit("500000") == .delayed(until: fixture.clock.addingTimeInterval(60)))
        #expect(await lock.confirm("500000") == .delayed(until: fixture.clock.addingTimeInterval(60)))

        // The real passcode, typed after the delay, clears the count.
        fixture.wait(61)
        #expect(await lock.submit("111111") == .accepted)
        #expect(lock.retryAfter == nil)
    }

    @Test
    func `A wrong code stops counting after a day of running`() async throws {
        let fixture = try AppLockFixture()
        try await fixture.launch().enable(passcode: "111111")
        let lock = fixture.launch()
        for _ in 0 ..< 4 {
            #expect(await lock.submit("999999") == .wrong)
        }
        fixture.wait(AppLockStore.failureLifetime + 1)
        // Four typos a day ago and one now: no delay.
        #expect(await lock.submit("999999") == .wrong)
        #expect(lock.retryAfter == nil)
    }

    @Test
    func `Turning App Lock off from the decoy keeps the real passcode and the way back`() async throws {
        let fixture = try AppLockFixture()
        let lock = try await locked(fixture, lens: .decoy)
        var decoyPasscode: [Bool] = []
        lock.decoyPasscodeChanged = { decoyPasscode.append($0) }
        #expect(await lock.submit("000000") == .accepted)

        try await lock.disable()
        #expect(!lock.isEnabled)
        #expect(decoyPasscode == [false])
        #expect(await fixture.vault.match("000000") == .none)
        #expect(await fixture.vault.match("111111") == .passcode)
        #expect(PrivacySettings.appLockEnabled(defaults: fixture.defaults))
        // The decoy opens without a lock screen while it shows.
        #expect(!fixture.launch().isLocked)

        // Turning it back on there sets a decoy passcode and brings back the
        // lock screen, where the real passcode still opens the real journal.
        try await lock.enable(passcode: "333333")
        #expect(lock.isEnabled)
        #expect(await fixture.vault.match("333333") == .decoy)
        lock.lock(manual: true)
        var opened: [JournalLens?] = []
        lock.opening = { opened.append($0) }
        #expect(await lock.submit("111111") == .accepted)
        #expect(opened == [.real])

        // In the user's own journal App Lock was on all along.
        PrivacySettings.setLens(.real, defaults: fixture.defaults)
        #expect(fixture.launch().isEnabled)
        #expect(fixture.launch().isLocked)
    }

    @Test
    func `A launch after turning App Lock off from the decoy keeps the real passcode`() async throws {
        let fixture = try AppLockFixture()
        let lock = try await locked(fixture, lens: .decoy)
        #expect(await lock.submit("000000") == .accepted)
        try await lock.disable()

        // The next launch reads App Lock as off and the passcode item as there,
        // which is also what a reinstall looks like.
        let relaunched = fixture.launch()
        #expect(!relaunched.isEnabled)
        await relaunched.reconcile()
        #expect(await fixture.vault.match("111111") == .passcode)

        // Turning it back on from the decoy still finds the real passcode.
        try await relaunched.enable(passcode: "333333")
        PrivacySettings.setLens(.real, defaults: fixture.defaults)
        let real = fixture.launch()
        #expect(real.isLocked)
        #expect(await real.submit("111111") == .accepted)
    }
}
