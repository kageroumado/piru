import Foundation
import Testing
@testable import Piru

@Suite("Live Timeline widget — the session file")
@MainActor
struct TimelineWidgetCacheTests {
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let pink = P3Color(red: 0.95, green: 0.68, blue: 0.80)

    private func dose(_ name: String = "Caffeine", startingAt minutes: Double = 0) -> ActiveSubstanceState {
        ActiveSubstanceState(
            substanceName: name,
            tint: pink,
            doseTimestamp: base.addingTimeInterval(minutes * 60),
            amount: 100,
            unit: "mg",
            route: "oral",
            onsetEndMinutes: 15,
            comeupEndMinutes: 45,
            peakEndMinutes: 150,
            offsetEndMinutes: 300,
            afterglowEndMinutes: nil,
            totalMinutes: 300,
        )
    }

    private func cache(for profile: UUID, states: [ActiveSubstanceState]? = nil, stackRedoses: Bool = true) -> TimelineWidgetCache {
        TimelineWidgetCache(profileID: profile, generatedAt: base, states: states ?? [dose()], stackRedoses: stackRedoses)
    }

    private func makeContainer() throws -> URL {
        let container = FileManager.default.backedUpTemporaryDirectory.appendingPathComponent("timeline-widget-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        return container
    }

    // MARK: - Round trip

    @Test
    func `A written session reads back unchanged, from the folder device backups leave out`() throws {
        let container = try makeContainer()
        defer { try? FileManager.default.removeItem(at: container) }
        let profile = UUID()
        let written = cache(for: profile, states: [dose(), dose("Theanine", startingAt: 30)], stackRedoses: false)

        #expect(TimelineWidgetCache.read(for: profile, in: container) == .nothing)
        try written.write(to: container, sealed: false)
        #expect(TimelineWidgetCache.read(for: profile, in: container) == .session(written))

        let folder = ProfileRegistry.deviceOnlyFolder(in: container)
        #expect(TimelineWidgetCache.file(in: container) == folder.appendingPathComponent(TimelineWidgetCache.fileName))
        #expect(DeviceBackupExclusion.isExcluded(folder))
    }

    @Test
    func `Two writes of the same session differ only in when they were written`() {
        let profile = UUID()
        let first = cache(for: profile)
        let later = TimelineWidgetCache(
            profileID: profile, generatedAt: base.addingTimeInterval(60), states: first.states, stackRedoses: first.stackRedoses,
        )
        #expect(first != later)
        #expect(first.showsSame(as: later))
        #expect(!first.showsSame(as: cache(for: profile, stackRedoses: false)))
        #expect(!first.showsSame(as: cache(for: profile, states: [dose(startingAt: 5)])))
        #expect(!first.showsSame(as: cache(for: UUID())))
    }

    // MARK: - Per profile

    @Test
    func `A session is read only for the profile it was written for`() throws {
        let container = try makeContainer()
        defer { try? FileManager.default.removeItem(at: container) }
        let alice = UUID()
        let bob = UUID()

        try cache(for: alice).write(to: container, sealed: false)
        #expect(TimelineWidgetCache.read(for: bob, in: container) == .nothing)

        // One file: the next profile's session replaces it.
        let bobs = cache(for: bob, states: [dose("Theanine")])
        try bobs.write(to: container, sealed: false)
        #expect(TimelineWidgetCache.read(for: alice, in: container) == .nothing)
        #expect(TimelineWidgetCache.read(for: bob, in: container) == .session(bobs))
    }

    @Test
    func `Clearing deletes the file, and says whether there was one`() throws {
        let container = try makeContainer()
        defer { try? FileManager.default.removeItem(at: container) }
        let profile = UUID()
        #expect(try !TimelineWidgetCache.clear(in: container))

        try cache(for: profile).write(to: container, sealed: false)
        #expect(try TimelineWidgetCache.clear(in: container))
        #expect(!FileManager.default.fileExists(atPath: TimelineWidgetCache.file(in: container).path))
        #expect(TimelineWidgetCache.read(for: profile, in: container) == .nothing)
        #expect(try !TimelineWidgetCache.clear(in: container))
    }

    @Test
    func `While the decoy journal shows, the widget reads the decoy's session or none`() throws {
        let fixture = try LensFixture()
        let directory = fixture.directory
        let owner = directory.owner
        let decoy = try directory.addDecoyProfile()
        // What the widget does: the session of the profile that shows.
        func read() -> TimelineWidgetCache.Reading {
            TimelineWidgetCache.read(
                for: ProfileRegistry.activeProfileID(defaults: fixture.defaults, directory: fixture.folder), in: fixture.folder,
            )
        }

        let own = cache(for: owner.id)
        try own.write(to: fixture.folder, sealed: false)
        #expect(read() == .session(own))

        // The lens turns before anything rewrites the file.
        directory.setLens(.decoy)
        #expect(read() == .nothing)
        let cover = cache(for: decoy.id, states: [dose("Theanine")])
        try cover.write(to: fixture.folder, sealed: false)
        #expect(read() == .session(cover))

        directory.setLens(.real)
        #expect(read() == .nothing)

        // The same one file under either lens: its name says nothing of a second journal.
        let names = try FileManager.default.contentsOfDirectory(atPath: ProfileRegistry.deviceOnlyFolder(in: fixture.folder).path)
        #expect(names.filter { $0.contains("widget") } == [TimelineWidgetCache.fileName])
    }

    // MARK: - Sealed with the store

    @Test
    func `The seal covers the session file and leaves the device-only settings open`() throws {
        let container = try makeContainer()
        defer { try? FileManager.default.removeItem(at: container) }
        try cache(for: UUID()).write(to: container, sealed: false)
        let settings = DeviceOnlyDefaults.file(in: container)
        try Data("{}".utf8).write(to: settings)

        let sealed = Set(StoreSeal.journalFiles(container: container, caches: nil).map(\.standardizedFileURL))
        #expect(sealed == [TimelineWidgetCache.file(in: container).standardizedFileURL])
    }

    @Test
    func `A file iOS refuses to open reads as sealed, never as no session`() throws {
        let container = try makeContainer()
        defer { try? FileManager.default.removeItem(at: container) }
        let profile = UUID()
        try cache(for: profile).write(to: container, sealed: false)
        let file = TimelineWidgetCache.file(in: container)

        // As iOS does for a sealed file on a locked phone, stood in for here
        // by taking the read permission away.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        #expect(TimelineWidgetCache.read(for: profile, in: container) == .sealed)
    }

    // MARK: - A file that is not a session

    @Test
    func `Garbage, an older shape and another version each read as no session`() throws {
        let container = try makeContainer()
        defer { try? FileManager.default.removeItem(at: container) }
        let profile = UUID()
        let file = TimelineWidgetCache.file(in: container)
        try ProfileRegistry.prepareDeviceOnlyFolder(for: file)

        let olderShape = #"{"version":1,"profileID":"\#(profile.uuidString)","substances":[]}"#
        for bytes in [Data(), Data([0xFF, 0x00, 0x7B]), Data("not json".utf8), Data("[]".utf8), Data(olderShape.utf8)] {
            try bytes.write(to: file)
            #expect(TimelineWidgetCache.read(for: profile, in: container) == .nothing)
        }

        var newer = cache(for: profile)
        newer.version = TimelineWidgetCache.formatVersion + 1
        try newer.write(to: container, sealed: false)
        #expect(TimelineWidgetCache.read(for: profile, in: container) == .nothing)

        // What the widget makes of no session: one entry, and no reload.
        #expect(TimelineWidgetSchedule.plan(for: [], from: base) == .init(dates: [base], isCutShort: false))
    }
}

@Suite("Live Timeline widget — when it is drawn")
struct TimelineWidgetScheduleTests {
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let pink = P3Color(red: 0.95, green: 0.68, blue: 0.80)

    private func dose(
        _ name: String = "Caffeine", startingAt minutes: Double = 0, peak: Double = 150, total: Double = 300,
    ) -> ActiveSubstanceState {
        ActiveSubstanceState(
            substanceName: name,
            tint: pink,
            doseTimestamp: base.addingTimeInterval(minutes * 60),
            amount: 100,
            unit: "mg",
            route: "oral",
            onsetEndMinutes: 15,
            comeupEndMinutes: 45,
            peakEndMinutes: peak,
            offsetEndMinutes: total,
            afterglowEndMinutes: nil,
            totalMinutes: total,
        )
    }

    private func after(_ minutes: Double) -> Date {
        base.addingTimeInterval(minutes * 60)
    }

    /// The gaps between consecutive dates, in seconds.
    private func gaps(_ dates: [Date]) -> [TimeInterval] {
        zip(dates.dropFirst(), dates).map { $0.timeIntervalSince($1) }
    }

    @Test
    func `Nothing active is the present alone, with no reload`() {
        let now = after(10)
        #expect(TimelineWidgetSchedule.plan(for: [], from: now) == .init(dates: [now], isCutShort: false))
        // A dose that has run out is nothing active.
        let ended = dose(startingAt: -400)
        #expect(ended.endDate < now)
        #expect(TimelineWidgetSchedule.plan(for: [ended], from: now) == .init(dates: [now], isCutShort: false))
    }

    @Test
    func `One dose is drawn now, at each phase change, every 15 minutes, and at its end`() {
        let state = dose()
        let now = after(5)
        let plan = TimelineWidgetSchedule.plan(for: [state], from: now)

        #expect(!plan.isCutShort)
        #expect(plan.dates.first == now)
        #expect(plan.dates.last == state.endDate)
        #expect(gaps(plan.dates).allSatisfy { $0 > 0 })
        for change in state.phaseChangeDates where change > now {
            #expect(plan.dates.contains(change))
        }
        // No stretch of the dose goes longer than the interval without a drawing.
        #expect(gaps(plan.dates).allSatisfy { $0 <= TimelineWidgetSchedule.interval })
        // Three changes ahead, a tick every 15 minutes from 0:20 to 4:50, now and the end.
        #expect(plan.dates.count == 3 + 19 + 2)
        #expect(plan.dates.count <= TimelineWidgetSchedule.entryLimit)
    }

    @Test
    func `A tick beside a phase change is left to the change`() {
        let state = dose()
        // Every tick falls 30 seconds after a quarter hour, and the onset ends on one.
        let now = base.addingTimeInterval(30)
        let plan = TimelineWidgetSchedule.plan(for: [state], from: now)
        let onsetEnd = after(state.onsetEndMinutes)

        #expect(plan.dates.contains(onsetEnd))
        #expect(!plan.dates.contains(onsetEnd.addingTimeInterval(30)))
        #expect(gaps(plan.dates).allSatisfy { $0 >= 60 })
    }

    @Test
    func `Overlapping doses run to the last end, with a drawing where the first one stops`() {
        let first = dose()
        let second = dose("Theanine", startingAt: 120)
        let now = after(130)
        let cache = TimelineWidgetCache(profileID: UUID(), generatedAt: now, states: [first, second], stackRedoses: true)
        let plan = TimelineWidgetSchedule.plan(for: cache.states, from: now)

        #expect(!plan.isCutShort)
        #expect(plan.dates.first == now)
        #expect(plan.dates.last == second.endDate)
        #expect(plan.dates.contains(first.endDate))
        for change in second.phaseChangeDates where change > now {
            #expect(plan.dates.contains(change))
        }
        #expect(gaps(plan.dates).allSatisfy { $0 > 0 && $0 <= TimelineWidgetSchedule.interval })

        // Each entry draws the doses short of their end at its date.
        #expect(cache.states(at: now) == [first, second])
        #expect(cache.states(at: first.endDate) == [second])
        #expect(cache.states(at: second.endDate).isEmpty)
    }

    @Test
    func `A dose that ends between two ticks ends the timeline at its end`() {
        let state = dose()
        let now = after(290)
        let plan = TimelineWidgetSchedule.plan(for: [state], from: now)

        // The next tick would fall five minutes after the dose has run out.
        #expect(plan == .init(dates: [now, state.endDate], isCutShort: false))
        let cache = TimelineWidgetCache(profileID: UUID(), generatedAt: now, states: [state], stackRedoses: true)
        #expect(cache.states(at: now) == [state])
        #expect(cache.states(at: state.endDate).isEmpty)
    }

    @Test
    func `A dose logged for later shows at once, and is drawn again when it starts`() {
        let state = dose()
        let now = after(-60)
        let plan = TimelineWidgetSchedule.plan(for: [state], from: now)

        #expect(Array(plan.dates.prefix(2)) == [now, state.doseTimestamp])
        #expect(plan.dates.last == state.endDate)
        let cache = TimelineWidgetCache(profileID: UUID(), generatedAt: now, states: [state], stackRedoses: true)
        #expect(cache.states(at: now) == [state])
        #expect(cache.states(at: state.endDate).isEmpty)
    }

    @Test
    func `A session longer than the limit is cut there and asked for again`() {
        let long = dose(peak: 600, total: 24 * 60)
        let now = after(5)
        let plan = TimelineWidgetSchedule.plan(for: [long], from: now)

        #expect(plan.isCutShort)
        #expect(plan.dates.count == TimelineWidgetSchedule.entryLimit)
        #expect(plan.dates.first == now)
        #expect(plan.dates.last.map { $0 < long.endDate } == true)
        #expect(gaps(plan.dates).allSatisfy { $0 > 0 && $0 <= TimelineWidgetSchedule.interval })
    }

    @Test
    func `Dates far out of range make a plan, never a trap`() {
        let far = ActiveSubstanceState(
            substanceName: "Caffeine",
            tint: pink,
            doseTimestamp: base,
            amount: 100,
            unit: "mg",
            route: "oral",
            onsetEndMinutes: 15,
            comeupEndMinutes: 45,
            peakEndMinutes: 150,
            offsetEndMinutes: 1e15,
            afterglowEndMinutes: nil,
            totalMinutes: 1e15,
        )
        let later = dose(startingAt: 1e13)
        let plan = TimelineWidgetSchedule.plan(for: [far, later], from: after(5))
        #expect(plan.isCutShort)
        #expect(plan.dates.count == TimelineWidgetSchedule.entryLimit)
    }
}
