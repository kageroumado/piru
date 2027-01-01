import Foundation
import SwiftData
import Testing
@testable import Piru

/// Journal Tools: which doses each tool finds, what each changes, and what Split Out writes.
@MainActor
@Suite("Journal Tools")
struct JournalToolsTests {
    /// An in-memory store with the full current schema. A `ModelContext` holds its container
    /// weakly, so the store carries both for the test's duration.
    private struct Store {
        let container: ModelContainer
        let context: ModelContext
    }

    private func makeStore() throws -> Store {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return Store(container: container, context: ModelContext(container))
    }

    /// Absent from the substance library, so the tests are independent of bundled data.
    private let unknown = "ZZJournalToolsTestSubstance"
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    private func time(_ seconds: TimeInterval) -> Date {
        base.addingTimeInterval(seconds)
    }

    /// A dose as the tools read it, keyed the way the import keys it.
    private func dose(
        _ substance: String? = nil, amount: Double = 100, unit: String = "mg", at seconds: TimeInterval = 0,
        endTime: Date? = nil, unknownDose: Bool = false, byVolume: Bool = false, session: UUID? = nil, editable: Bool = true,
        form: String = "",
    ) -> JournalDose {
        let name = substance ?? unknown
        let timestamp = time(seconds)
        return JournalDose(
            id: UUID(), substance: name, amount: amount, unit: unit, route: .oral, routeKey: RouteOfAdministration.oral.rawValue,
            timestamp: timestamp, endTime: endTime, isUnknownDose: unknownDose, isByVolume: byVolume, sessionID: session,
            dedupKey: DataExportImport.doseDedupKey(
                substance: name, timestamp: timestamp, amount: unknownDose ? nil : amount, unit: unit, route: .oral,
            ),
            isEditable: editable, title: name, form: form,
        )
    }

    // MARK: - Duplicates

    @Test
    func `Exact duplicates group by the import key and keep the copy in the larger session`() {
        let big = UUID()
        let small = UUID()
        let first = dose(session: small)
        let second = dose(session: big)
        let third = dose(session: small)
        let other = dose(amount: 200)

        let groups = JournalDuplicates.exactGroups([first, second, third, other], sessionSizes: [big: 5, small: 3])

        #expect(groups.count == 1)
        #expect(groups[0].keep.id == second.id)
        #expect(Set(groups[0].copies.map(\.id)) == [first.id, third.id])
    }

    @Test
    func `The copy this device can't change is the one that stays`() {
        let mine = dose()
        let theirs = dose(editable: false)

        let groups = JournalDuplicates.exactGroups([mine, theirs], sessionSizes: [:])

        #expect(groups.first?.keep.id == theirs.id)
        #expect(groups.first?.copies.map(\.id) == [mine.id])
    }

    @Test
    func `Near duplicates chain within 60 seconds of the one before and fold the micro signs`() {
        let first = dose(amount: 50, unit: "\u{00B5}g", at: 0)
        let second = dose(amount: 50, unit: "\u{03BC}g", at: 40)
        let third = dose(amount: 50, unit: "\u{00B5}g", at: 90)
        let apart = dose(amount: 50, unit: "\u{00B5}g", at: 300)
        let unknownDose = dose(amount: 0, at: 20, unknownDose: true)

        let groups = JournalDuplicates.nearGroups([first, second, third, apart, unknownDose], sessionSizes: [:])

        #expect(groups.count == 1)
        #expect(groups[0].keep.id == first.id)
        #expect(groups[0].copies.map(\.id) == [second.id, third.id])
        #expect(groups[0].isNear)
    }

    @Test
    func `An exact group and the near group holding its kept copy are one group`() throws {
        let original = dose(at: 0)
        let exactCopy = dose(at: 0)
        let nearCopy = dose(at: 30)

        let groups = JournalDuplicates.groups([original, exactCopy, nearCopy], includingNear: true, sessionSizes: [:])

        #expect(groups.count == 1)
        let group = try #require(groups.first)
        #expect([original.id, exactCopy.id].contains(group.keep.id))
        #expect(Set(group.copies.map(\.id)) == Set([original.id, exactCopy.id, nearCopy.id]).subtracting([group.keep.id]))
    }

    @Test
    func `A near copy in a larger session keeps it for the exact copies as well`() {
        let small = UUID()
        let big = UUID()
        let first = dose(at: 0, session: small)
        let second = dose(at: 0, session: small)
        let later = dose(at: 30, session: big)

        let groups = JournalDuplicates.groups([first, second, later], includingNear: true, sessionSizes: [small: 2, big: 4])

        #expect(groups.count == 1)
        #expect(groups[0].keep.id == later.id)
        #expect(Set(groups[0].copies.map(\.id)) == [first.id, second.id])
        let removed = groups.flatMap(\.copies).map(\.id)
        #expect(Set(removed).count == removed.count)
        #expect(!removed.contains(groups[0].keep.id))
    }

    @Test
    func `Doses of two salt forms at one moment are not copies`() {
        let valerate = dose(at: 0, form: "valerate||")
        let cypionate = dose(at: 0, form: "cypionate||")
        let nearValerate = dose(at: 30, form: "valerate||")

        #expect(JournalDuplicates.exactGroups([valerate, cypionate], sessionSizes: [:]).isEmpty)
        let groups = JournalDuplicates.groups([valerate, cypionate, nearValerate], includingNear: true, sessionSizes: [:])
        #expect(groups.count == 1)
        #expect(groups[0].keep.id == valerate.id)
        #expect(groups[0].copies.map(\.id) == [nearValerate.id])
    }

    @Test
    func `A change that lands on another entry's key is counted once`() {
        let kept = dose(amount: 100, at: 0)
        let moved = dose(amount: 100, at: 3600)
        let unaffected = dose(amount: 100, at: 7200)

        let count = JournalCollisions.count(newKeys: [moved.id: kept.dedupKey], among: [kept, moved, unaffected])

        #expect(count == 1)
        #expect(JournalCollisions.count(newKeys: [moved.id: "elsewhere"], among: [kept, moved, unaffected]) == 0)
    }

    // MARK: - Units

    @Test
    func `Converting stays inside a family and skips what it can't convert`() {
        let grams = dose(amount: 0.25, unit: "g")
        let micrograms = dose(amount: 1500, unit: "\u{00B5}g")
        let milligrams = dose(amount: 30, unit: "mg")
        let volume = dose(amount: 2, unit: "mL")
        let tabs = dose(amount: 2, unit: "tabs")
        let unknownDose = dose(amount: 0, unknownDose: true)
        let drink = dose(amount: 14, unit: "g", byVolume: true)
        let locked = dose(amount: 1, unit: "g", editable: false)

        let plan = JournalUnitFix.plan(
            [grams, micrograms, milligrams, volume, tabs, unknownDose, drink, locked], mode: .convert(to: "mg"),
        )

        let byID = Dictionary(uniqueKeysWithValues: plan.changes.map { ($0.dose.id, $0) })
        #expect(byID[grams.id]?.amount == 250)
        #expect(byID[grams.id]?.factor == 1000)
        #expect(byID[micrograms.id]?.amount == 1.5)
        #expect(byID[micrograms.id]?.unit == "mg")
        #expect(plan.changes.count == 2)
        #expect(plan.unchanged == 1)
        #expect(plan.otherFamily == 1)
        #expect(plan.unknownUnit == 1)
        #expect(plan.unknownDose == 1)
        #expect(plan.byVolume == 1)
        #expect(plan.notEditable == 1)
    }

    @Test
    func `Renaming a unit writes it and multiplies by the factor`() {
        let tabs = dose(amount: 2, unit: "tabs")
        let plan = JournalUnitFix.plan([tabs], mode: .relabel(to: " tablets ", factor: 0.5))

        #expect(plan.changes.map(\.unit) == ["tablets"])
        #expect(plan.changes.map(\.amount) == [1])
    }

    @Test
    func `Tidying drops floating-point noise and nothing more`() {
        #expect(JournalUnitFix.tidy(0.1 + 0.2) == 0.3)
        #expect(JournalUnitFix.tidy(1234.5678) == 1234.5678)
        #expect(JournalUnitFix.tidy(0) == 0)
    }

    // MARK: - Times

    private var newYork: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    @Test
    func `Moving to a date keeps the time on the clock across a daylight-saving change`() throws {
        let calendar = newYork
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 21, minute: 30)))
        let entry = JournalDose(
            id: UUID(), substance: unknown, amount: 100, unit: "mg", route: .oral, routeKey: "oral", timestamp: start,
            endTime: start.addingTimeInterval(2 * 3600), isUnknownDose: false, isByVolume: false, sessionID: nil,
            dedupKey: "a", isEditable: true, title: unknown,
        )
        let target = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 8)))

        let plan = JournalTimeShift.plan([entry], mode: .toDay(target), sessionSizes: [:], calendar: calendar, now: start)

        #expect(plan.dayOffset == 2)
        let change = try #require(plan.changes.first)
        let moved = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: change.timestamp)
        #expect(moved.day == 9)
        #expect(moved.hour == 21)
        #expect(moved.minute == 30)
        #expect(change.timestamp.timeIntervalSince(start) == 47 * 3600)
        #expect(change.endTime == change.timestamp.addingTimeInterval(2 * 3600))
    }

    @Test
    func `Shifting by an amount moves the end time with it and counts results ahead of now`() throws {
        let entry = dose(at: 0, endTime: time(1800))
        let plan = JournalTimeShift.plan([entry], mode: .by(seconds: 3 * 3600), sessionSizes: [:], now: time(0))

        let change = try #require(plan.changes.first)
        #expect(change.timestamp == time(3 * 3600))
        #expect(change.endTime == time(3 * 3600 + 1800))
        #expect(plan.intoFuture == 1)
        #expect(plan.canApply)
    }

    @Test
    func `A shift past 2100 or before 1970 blocks the plan`() {
        let late = dose(at: 0)
        let plan = JournalTimeShift.plan([late], mode: .by(seconds: 100 * 365 * 24 * 3600), sessionSizes: [:], now: time(0))

        #expect(plan.outOfRange == 1)
        #expect(plan.changes.isEmpty)
        #expect(!plan.canApply)

        let early = JournalTimeShift.plan([late], mode: .by(seconds: -60 * 365 * 24 * 3600), sessionSizes: [:], now: time(0))
        #expect(early.outOfRange == 1)
    }

    @Test
    func `A session moves whole only when every one of its doses moves`() {
        let whole = UUID()
        let part = UUID()
        let doses = [dose(at: 0, session: whole), dose(at: 60, session: whole), dose(at: 120, session: part)]

        let plan = JournalTimeShift.plan(doses, mode: .by(seconds: 600), sessionSizes: [whole: 2, part: 3], now: time(0))

        #expect(plan.wholeSessions == [whole])
    }

    // MARK: - Selection and checks

    @Test
    func `Selection takes a substance, a unit and whole days at both ends`() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let inRange = dose(unit: "mg", at: 0)
        let otherUnit = dose(unit: "g", at: 60)
        let lateSameDay = dose(unit: "mg", at: 3600)
        let nextDay = dose(unit: "mg", at: 3600 * 24 * 2)
        let otherSubstance = dose("Other", unit: "mg", at: 0)

        let selection = JournalSelection(substanceKey: unknown.lowercased(), unit: "mg", days: base ... base)
        let picked = selection.filter([inRange, otherUnit, lateSameDay, nextDay, otherSubstance], calendar: calendar)

        #expect(picked.map(\.id) == [inRange.id, lateSameDay.id])
    }

    @Test
    func `Check Journal counts duplicates, future and zero amounts, and rare units`() {
        let doses = [
            dose(at: 0), dose(at: 0),
            dose(amount: 0, at: 100),
            dose(amount: 5, unit: "mg", at: 200), dose(amount: 5, unit: "mg", at: 300),
            dose(amount: 5, unit: "mg", at: 400), dose(amount: 5, unit: "mg", at: 500),
            dose(amount: 5, unit: "mg", at: 600), dose(amount: 5, unit: "mg", at: 700),
            dose(amount: 5, unit: "mg", at: 800), dose(amount: 5, unit: "mg", at: 900),
            dose(amount: 5, unit: "mg", at: 1000), dose(amount: 5, unit: "mg", at: 1100),
            dose(amount: 1, unit: "tabs", at: 1200),
            dose(amount: 5, at: 10 * 24 * 3600),
        ]
        let snapshot = JournalSnapshot(doses: doses, sessions: [:], unresolvedNames: [])

        let report = JournalCheck.report(snapshot, now: time(0))
        let counts = Dictionary(uniqueKeysWithValues: report.problems.map { ($0.kind, $0.count) })

        #expect(counts[.exactDuplicates] == 1)
        #expect(counts[.zeroAmount] == 1)
        #expect(counts[.future] == 1)
        #expect(counts[.unusualUnits] == 1)
        #expect(report.entryCount == doses.count)
    }

    // MARK: - Writes

    @Test
    func `Moving to another substance rewrites the identity Quick Log would write`() async throws {
        await SubstanceStore.loaded()
        let store = try makeStore()
        let entry = DoseEntry(
            substance: unknown, amount: 10, saltForm: "hydrochloride", isomer: "R", releaseForm: "XR",
            productName: "Brandname", substanceUID: "PS-OLD", displayNameSnapshot: "Old Title", timestamp: time(0),
        )
        let untouched = DoseEntry(substance: unknown, amount: 20, timestamp: time(3600))
        store.context.insert(entry)
        store.context.insert(untouched)
        try store.context.save()
        let target = JournalToolsWriter.MoveTarget(name: "ZZJournalToolsTarget", substanceUID: nil, title: "ZZJournalToolsTarget")

        let outcome = JournalToolsWriter.moveSubstance(
            [entry.id], from: unknown.lowercased(), to: target, extras: [], in: store.context,
        )

        #expect(outcome.doses == 1)
        #expect(entry.substance == "ZZJournalToolsTarget")
        #expect(entry.substanceUID == nil)
        #expect(entry.isomer == nil)
        #expect(entry.releaseForm == nil)
        #expect(entry.saltForm == nil)
        #expect(entry.productName == nil)
        #expect(entry.displayNameSnapshot == DoseTitle.snapshot(canonicalName: "ZZJournalToolsTarget", isomer: nil, releaseForm: nil))
        #expect(entry.amount == 10)
        #expect(untouched.substance == unknown)
    }

    @Test
    func `Removing a duplicate relinks what it satisfied and deletes the session it leaves empty`() async throws {
        await SubstanceStore.loaded()
        let store = try makeStore()
        let context = store.context
        let keptSession = Session(startDate: time(0))
        let copySession = Session(startDate: time(0))
        let kept = DoseEntry(substance: unknown, amount: 100, timestamp: time(0))
        let copy = DoseEntry(substance: unknown, amount: 100, timestamp: time(0))
        context.insert(keptSession)
        context.insert(copySession)
        context.insert(kept)
        context.insert(copy)
        kept.session = keptSession
        copy.session = copySession
        let occurrence = RoutineOccurrence(substance: unknown, route: .oral, dueDay: time(0))
        occurrence.satisfyingEntryID = copy.id
        context.insert(occurrence)
        try context.save()
        let copySessionID = copySession.id

        let outcome = JournalToolsWriter.removeDoses(
            [copy.id], relinking: [copy.id: kept.id], emptied: .remove(mergeInto: [copySessionID: keptSession.id]), in: context,
        )

        #expect(outcome.doses == 1)
        #expect(outcome.sessions == 1)
        let doses = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(doses.map(\.id) == [kept.id])
        let sessions = try context.fetch(FetchDescriptor<Session>())
        #expect(sessions.map(\.id) == [keptSession.id])
        #expect(occurrence.satisfyingEntryID == kept.id)
    }

    @Test
    func `A removed copy hands its notes, tags and place to the copy that stays`() async throws {
        await SubstanceStore.loaded()
        let store = try makeStore()
        let context = store.context
        let kept = DoseEntry(substance: unknown, amount: 100, timestamp: time(0))
        kept.notes = "With breakfast"
        kept.tags = ["morning"]
        let copy = DoseEntry(substance: unknown, amount: 100, timestamp: time(0))
        copy.notes = "Felt it at 9"
        copy.tags = ["morning", "work"]
        copy.locationName = "Home"
        context.insert(kept)
        context.insert(copy)
        try context.save()

        let outcome = JournalToolsWriter.removeDoses([copy.id], relinking: [copy.id: kept.id], emptied: .keep, in: context)

        #expect(outcome.doses == 1)
        #expect(try context.fetch(FetchDescriptor<DoseEntry>()).map(\.id) == [kept.id])
        #expect(kept.notes == "With breakfast\n\nFelt it at 9")
        #expect(kept.tags == ["morning", "work"])
        #expect(kept.locationName == "Home")
    }

    @Test
    func `A copy whose kept dose is gone is the last one and stays`() async throws {
        await SubstanceStore.loaded()
        let store = try makeStore()
        let context = store.context
        let kept = DoseEntry(substance: unknown, amount: 100, timestamp: time(0))
        let copy = DoseEntry(substance: unknown, amount: 100, timestamp: time(0))
        context.insert(kept)
        context.insert(copy)
        try context.save()
        let keptID = kept.id
        context.delete(kept)
        try context.save()

        let outcome = JournalToolsWriter.removeDoses([copy.id], relinking: [copy.id: keptID], emptied: .keep, in: context)

        #expect(outcome.doses == 0)
        #expect(try context.fetch(FetchDescriptor<DoseEntry>()).map(\.id) == [copy.id])
    }

    @Test
    func `A session left empty that has a title merges into the kept copy's session, which takes the title`() async throws {
        await SubstanceStore.loaded()
        let store = try makeStore()
        let context = store.context
        let keptSession = Session(startDate: time(0))
        let copySession = Session(startDate: time(0), title: "Saturday")
        let kept = DoseEntry(substance: unknown, amount: 100, timestamp: time(0))
        let copy = DoseEntry(substance: unknown, amount: 100, timestamp: time(0))
        context.insert(keptSession)
        context.insert(copySession)
        context.insert(kept)
        context.insert(copy)
        kept.session = keptSession
        copy.session = copySession
        try context.save()

        JournalToolsWriter.removeDoses([copy.id], emptied: .remove(mergeInto: [copySession.id: keptSession.id]), in: context)

        let sessions = try context.fetch(FetchDescriptor<Session>())
        #expect(sessions.map(\.id) == [keptSession.id])
        #expect(keptSession.title == "Saturday")
        #expect(try context.fetch(FetchDescriptor<DoseEntry>()).map(\.id) == [kept.id])
    }

    @Test
    func `Fixing units writes the amount, the unit and a scaled deviation`() async throws {
        await SubstanceStore.loaded()
        let store = try makeStore()
        let entry = DoseEntry(substance: unknown, amount: 0.5, unit: "g", timestamp: time(0), isApproximate: true, amountDeviation: 0.1)
        store.context.insert(entry)
        try store.context.save()
        let journalDose = JournalDose(entry, title: unknown, editor: .everything)
        let plan = JournalUnitFix.plan([journalDose], mode: .convert(to: "mg"))

        JournalToolsWriter.fixUnits(plan.changes, in: store.context)

        #expect(entry.amount == 500)
        #expect(entry.unit == "mg")
        #expect(entry.amountDeviation == 100)
    }

    @Test
    func `A dose edited after the preview keeps its edit`() async throws {
        await SubstanceStore.loaded()
        let store = try makeStore()
        let entry = DoseEntry(substance: unknown, amount: 250, unit: "mg", timestamp: time(0), endTime: time(600))
        store.context.insert(entry)
        try store.context.save()
        let journalDose = JournalDose(entry, title: unknown, editor: .everything)
        let units = JournalUnitFix.plan([journalDose], mode: .convert(to: "g"))
        let times = JournalTimeShift.plan([journalDose], mode: .by(seconds: 3600), sessionSizes: [:], now: time(0))
        entry.amount = 300
        entry.endTime = time(900)

        #expect(JournalToolsWriter.fixUnits(units.changes, in: store.context).doses == 0)
        #expect(JournalToolsWriter.shiftTimes(times, mode: .by(seconds: 3600), movingNotes: false, in: store.context).doses == 0)
        #expect(entry.amount == 300)
        #expect(entry.unit == "mg")
        #expect(entry.timestamp == time(0))
        #expect(entry.endTime == time(900))
    }

    @Test
    func `Shifting times moves the dose, its end and the session's bounds without re-clustering`() async throws {
        await SubstanceStore.loaded()
        let store = try makeStore()
        let session = Session(startDate: time(0))
        let first = DoseEntry(substance: unknown, amount: 100, timestamp: time(0), endTime: time(600))
        let second = DoseEntry(substance: unknown, amount: 100, timestamp: time(3600))
        store.context.insert(session)
        store.context.insert(first)
        store.context.insert(second)
        first.session = session
        second.session = session
        session.refreshDoseBounds()
        try store.context.save()
        let doses = [first, second].map { JournalDose($0, title: unknown, editor: .everything) }
        let plan = JournalTimeShift.plan(
            doses, mode: .by(seconds: 24 * 3600), sessionSizes: [session.id: 2], now: time(0),
        )

        JournalToolsWriter.shiftTimes(plan, mode: .by(seconds: 24 * 3600), movingNotes: true, in: store.context)

        #expect(first.timestamp == time(24 * 3600))
        #expect(first.endTime == time(24 * 3600 + 600))
        #expect(second.timestamp == time(25 * 3600))
        #expect(first.session?.id == session.id)
        #expect(session.startDate == time(24 * 3600))
    }

    // MARK: - Split Out

    @Test
    func `Split Out copies a whole session whole and a partial one without its title or notes`() async throws {
        await SubstanceStore.loaded()
        let store = try makeStore()
        let context = store.context
        let whole = Session(startDate: time(0), title: "Whole", note: "Summary")
        let partial = Session(startDate: time(86400), title: "Partial", note: "Kept here")
        context.insert(whole)
        context.insert(partial)
        let a = DoseEntry(substance: unknown, amount: 1, timestamp: time(0))
        let b = DoseEntry(substance: unknown, amount: 2, timestamp: time(60))
        let c = DoseEntry(substance: unknown, amount: 3, timestamp: time(86400))
        let d = DoseEntry(substance: unknown, amount: 4, timestamp: time(86460))
        for entry in [a, b, c, d] {
            context.insert(entry)
        }
        a.session = whole
        b.session = whole
        c.session = partial
        d.session = partial
        partial.checkInIntervalMinutes = 60
        try context.save()
        let customStore = CustomSubstanceStore.forTesting(context: context)

        let (file, contents) = JournalSplitOut.file(
            for: [a.id, b.id, c.id], includingCustomSubstances: true, in: context, customStore: customStore,
        )

        #expect(contents == JournalSplitOut.Contents(doses: 3, wholeSessions: 1, partialSessions: 1, customSubstances: 0))
        #expect(file.sessions.count == 2)
        let wholeData = try #require(file.sessions.first { $0.id == whole.id })
        #expect(wholeData.title == "Whole")
        #expect(wholeData.note == "Summary")
        #expect(wholeData.doses.map(\.amount) == [1, 2])
        let partialData = try #require(file.sessions.first { $0.id == partial.id })
        #expect(partialData.title == nil)
        #expect(partialData.note == nil)
        #expect(partialData.notes == nil)
        #expect(partialData.checkInIntervalMinutes == nil)
        #expect(partialData.doses.map(\.amount) == [3])
        #expect(partialData.startDate == time(86400).msSince1970)
        #expect(file.orphanDoses.isEmpty)
        #expect(file.dailyDoseItems.isEmpty)
        #expect(file.favorites.isEmpty)
        #expect(file.piruExportVersion == DataExportImport.piruExportVersion)
    }

    // MARK: - Saved copies

    @Test
    func `Delete Everything deletes the copies of the journal it deletes and leaves the owner's to the owner`() {
        let folder = URL(fileURLWithPath: "/journals", isDirectory: true)
        let owner = folder.appending(path: "default.store")
        let profile = folder.appending(path: PiruProfile.storeFileName(for: UUID()))

        #expect(AllDataDeletion.storesWithCopiesToDelete(owner: owner, active: owner, behindDecoy: false) == [owner])
        #expect(AllDataDeletion.storesWithCopiesToDelete(owner: owner, active: profile, behindDecoy: false) == [profile])
        // The decoy's Delete Everything deletes the decoy's copies and leaves the owner's.
        #expect(AllDataDeletion.storesWithCopiesToDelete(owner: owner, active: profile, behindDecoy: true) == [profile])
        #expect(AllDataDeletion.storesWithCopiesToDelete(owner: owner, active: owner, behindDecoy: true).isEmpty)
    }

    @Test
    func `Journal Tools write only where Saved Copies can list the copy they save first`() {
        let owner = StoreRecovery.ownerStoreURL()
        let profile = owner.deletingLastPathComponent().appending(path: PiruProfile.storeFileName(for: UUID()))

        #expect(JournalToolsWriter.isOwnersStore(owner))
        #expect(!JournalToolsWriter.isOwnersStore(profile))
    }
}
