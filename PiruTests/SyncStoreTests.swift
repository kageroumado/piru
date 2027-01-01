import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("Sync engine: SwiftData records")
struct SyncStoreTests {
    private let journal = UUID()
    private let owner = UUID()
    private let deviceA = SyncDeviceID()
    private let deviceB = SyncDeviceID()
    private let now: Int64 = 1_800_000_000_000

    private var membership: SyncMembership {
        var membership = SyncMembership(owner: owner)
        for device in [deviceA, deviceB] {
            membership.devices[device] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        }
        return membership
    }

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return ModelContext(container)
    }

    @Test
    func `Scalar adapters enforce representability and rating ranges`() throws {
        let note = SessionNote()
        let invalid: [String: SyncValue] = [
            "shulgin": .int(5), "mood": .int(.min), "energy": .int(4),
            "social": .int(-4), "worked": .int(2), "heartRate": .double(1e300),
        ]
        for field in SessionNote.syncFields {
            guard let value = invalid[field.name] else { continue }
            #expect(!field.write(note, value), "\(field.name) accepted \(value)")
            #expect(field.read(note) == .null)
            #expect(field.write(note, .null))
        }
        let dose = DoseEntry(substance: "Caffeine", amount: 100)
        let amount = try #require(DoseEntry.syncFields.first { $0.name == "amount" })
        for value in [Double.greatestFiniteMagnitude, -Double.greatestFiniteMagnitude, Double(Int64.max)] {
            #expect(!amount.write(dose, .double(value)))
            #expect(dose.amount == 100)
        }
        for value in [0.0, 0.125, 100.0] {
            #expect(amount.write(dose, .double(value)))
            #expect(dose.amount == value)
        }
        let mood = try #require(SessionNote.syncFields.first { $0.name == "mood" })
        for value in -3 ... 3 {
            #expect(mood.write(note, .int(Int64(value))))
            #expect(note.mood == value)
        }
    }

    @Test
    func `Every PiruSchema model is either synced or explicitly excluded`() {
        let schemaNames = Set(PiruSchema.models.map { String(describing: $0) })
        let syncedNames = Set(SyncStore.recordTypes.map { String(describing: $0) })
        let excludedNames = Set(SyncStore.excludedRecordTypes.map { String(describing: $0) })
        #expect(syncedNames.isDisjoint(with: excludedNames), "Overlap: \(syncedNames.intersection(excludedNames))")
        let unaccounted = schemaNames.subtracting(syncedNames).subtracting(excludedNames)
        #expect(unaccounted.isEmpty, "Models missing from SyncStore.recordTypes or excludedRecordTypes: \(unaccounted)")
        let extra = syncedNames.union(excludedNames).subtracting(schemaNames)
        #expect(extra.isEmpty, "Unknown models listed in SyncStore: \(extra)")
    }

    @Test
    func `Every stored attribute and to-one relationship of a synced model is synced`() throws {
        let schema = Schema(PiruSchema.models)
        for type in SyncStore.recordTypes {
            let entity = try #require(schema.entitiesByName[String(describing: type)])
            let stored = Set(entity.attributes.map(\.name)).subtracting(type.syncIdentityAttributeNames)
                .subtracting(type.syncLocalAttributeNames)
                .union(entity.relationships.filter(\.isToOneRelationship).map(\.name))
            let synced = Set(type.syncFieldNames)
            #expect(stored == synced, "\(type): unsynced \(stored.subtracting(synced)), unknown \(synced.subtracting(stored))")
        }
    }

    @Test
    func `Every non-journal user model round-trips across stores unchanged`() throws {
        let contextA = try makeContext(), contextB = try makeContext()
        let day = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let med = DailyDoseItem(
            substance: "Methylphenidate", amount: 18, unit: "mg", route: .oral, sortOrder: 1, category: "Morning",
            frequency: .specificDays, frequencyDays: [2, 3, 4], frequencyIntervalDays: 3, startDate: day,
            isBackgroundMed: true, substanceUID: "mph", isomer: "d", releaseForm: "XR", saltForm: "HCl",
            productName: "Concerta", reminderTimesMinutes: [480, 780], remind: true, isQuiet: false, isAsNeeded: false,
            maxPerDay: 2, windowStartMinutes: 420, cutoffMinutes: 660, preCutoffReminderMinutes: 30,
            intervalHours: 8, shiftsFromLastDose: true,
        )
        let routine = DoseRoutine(name: "Morning", sortOrder: 1, timeMinutes: 480, remind: true)
        routine.followUpMinutes = [15, 30]
        let occurrence = RoutineOccurrence(
            routineName: "Morning", substance: "Methylphenidate", substanceUID: "mph", route: .oral, dueDay: day,
            slotMinutes: 480,
        )
        occurrence.state = .skipped
        let inventory = InventoryItem(
            substance: "Caffeine", saltForm: nil, isomer: nil, productName: nil, displayNameSnapshot: nil, unit: "mg",
            trackingStart: day, lowStockThreshold: 500, baselineQuantity: 5000, doseSize: 100, unitStrengthMG: 100,
            packSize: 30,
            manualEvents: [ManualEvent(kind: .initial, amount: 5000, date: day, note: "Bottle", setsBaseline: true)],
            createdAt: day, sortOrder: 2,
        )
        let custom = CustomSubstanceRecord(
            name: "Noopept", displayName: "Noopept", categoryRaw: "Nootropic", defaultRouteRaw: "sublingual",
            unit: "mg", notes: "test", halfLifeMinutes: 60,
            routeOverridesData: Data(#"{"oral":{"doses":{"heavy":30}}}"#.utf8),
            interactionClassesData: Data(#"["maoi","stimulant"]"#.utf8),
            createdAt: day,
        )
        let lab = LabMeasurement(
            date: day, analyteKey: "estradiol", value: 180, inputUnit: "pg/mL", esterID: "ev",
            excludedFromCalibration: false, note: "trough", createdAt: day,
        )
        let profile = UserProfileRecord(
            disclosureTierRaw: "harm-reduction", bodyWeightKg: 62.5, weightSourceRaw: "user",
            grapefruitLoggingEnabled: true, aldh2Deficient: true,
            cyp2d6StatusRaw: MetabolizerStatus.poor.rawValue,
            cyp2c19StatusRaw: MetabolizerStatus.ultrarapid.rawValue,
            cyp2c9StatusRaw: MetabolizerStatus.intermediate.rawValue,
            bedtimeMinutes: 22 * 60 + 30,
            wakeMinutes: 6 * 60 + 15,
            sleepScheduleSourceRaw: "manual",
        )
        let prefs = NotificationPreferences()
        prefs.masterEnabled = true
        prefs.quietHoursEnabled = true
        prefs.quietHoursStartMinutes = 1380
        prefs.quietHoursEndMinutes = 420
        prefs.askAgainDefaultMinutes = [10, 20]
        let color = SubstanceColor(substance: "MDMA", tint: P3Color(red: 0.9, green: 0.3, blue: 0.5), usesDefault: false)
        let favorite = FavoriteSubstance(substance: "Caffeine", sortOrder: 1, substanceUID: "caf")
        let chip = QuickLogDose(
            substance: "Caffeine", route: .oral, amount: 100, unit: "mg", sortOrder: 1, lastUsedAt: day,
            substanceUID: "caf",
        )
        let drink = CustomDrinkPreset(
            name: "IPA", emoji: "🍺", strengthABV: 6.5, volumeML: 330, substanceName: "alcohol", sortOrder: 1,
            createdAt: day,
        )
        let unit = CustomUnitPreset(
            substanceName: "Caffeine", label: "pill", amountPerUnit: 200, unit: "mg", sortOrder: 1, createdAt: day,
        )
        let page = DiaryPage(dayKey: "2026-09-14", writtenAt: day)
        page.focus = 4
        page.note = "Quiet"
        let appointment = Appointment(date: day, who: "Dr. Example", questions: ["Afternoons?"], createdAt: day)
        let published = PublishedShare(
            sessionID: UUID(), shareID: "AAECAwQFBgcICQoL", host: "shares.example",
            keyData: Data(repeating: 1, count: 32), manageTokenData: Data(repeating: 2, count: 32),
            createdAt: day, updatedAt: day, expiresAt: day.addingTimeInterval(86400), timeMode: .clock,
            includeNotes: true, includeBackgroundMeds: true, includeHeartRate: true, autoUpdateWhileLive: true,
            titleMode: .custom, customTitle: "A night in", contentDigest: Data(repeating: 3, count: 32),
            shownSnapshot: Data(repeating: 4, count: 16),
        )
        published.removalOwed = true
        for model in [med, routine, occurrence, inventory, custom, lab, page, appointment, published, profile, prefs, color, favorite, chip, drink, unit] as [any PersistentModel] {
            contextA.insert(model)
        }
        try contextA.save()

        var replicaA = SyncReplica(journal: journal, device: deviceA)
        var replicaB = SyncReplica(journal: journal, device: deviceB)
        let storeA = SyncStore(context: contextA), storeB = SyncStore(context: contextB)
        try send(&replicaA, storeA, to: &replicaB, storeB, now: now)

        let syncedMed = try DailyDoseItem.fetchAllForSync(in: contextB).first
        #expect(syncedMed?.productName == "Concerta")
        #expect(syncedMed?.windowStartMinutes == 420)
        #expect(syncedMed?.cutoffMinutes == 660)
        #expect(syncedMed?.preCutoffReminderMinutes == 30)
        #expect(syncedMed?.intervalHours == 8)
        #expect(syncedMed?.shiftsFromLastDose == true)
        #expect(try DoseRoutine.fetchAllForSync(in: contextB).first?.followUpMinutes == [15, 30])
        #expect(try RoutineOccurrence.fetchAllForSync(in: contextB).first?.state == .skipped)
        let syncedInventory = try InventoryItem.fetchAllForSync(in: contextB).first
        #expect(syncedInventory?.baselineQuantity == 5000)
        #expect(syncedInventory?.packSize == 30)
        let syncedCustom = try CustomSubstanceRecord.fetchAllForSync(in: contextB).first
        #expect(syncedCustom?.name == "Noopept")
        #expect(syncedCustom?.routeOverridesData == Data(#"{"oral":{"doses":{"heavy":30}}}"#.utf8))
        #expect(syncedCustom?.interactionClassesData == Data(#"["maoi","stimulant"]"#.utf8))
        #expect(try LabMeasurement.fetchAllForSync(in: contextB).first?.value == 180)
        #expect(try DiaryPage.fetchAllForSync(in: contextB).first?.focus == 4)
        #expect(try DiaryPage.fetchAllForSync(in: contextB).first?.dayKey == "2026-09-14")
        #expect(try Appointment.fetchAllForSync(in: contextB).first?.questions == ["Afternoons?"])
        let syncedShare = try #require(try PublishedShare.fetchAllForSync(in: contextB).first)
        #expect(syncedShare.id == published.id)
        #expect(syncedShare.sessionID == published.sessionID)
        #expect(syncedShare.shareID == "AAECAwQFBgcICQoL")
        #expect(syncedShare.host == "shares.example")
        #expect(syncedShare.keyData == Data(repeating: 1, count: 32))
        #expect(syncedShare.manageTokenData == Data(repeating: 2, count: 32))
        #expect(syncedShare.state == .live)
        #expect(syncedShare.expiresAt == day.addingTimeInterval(86400))
        #expect(syncedShare.timeMode == .clock)
        #expect(syncedShare.includeNotes && syncedShare.includeBackgroundMeds && syncedShare.includeHeartRate)
        #expect(syncedShare.autoUpdateWhileLive)
        #expect(syncedShare.titleMode == .custom)
        #expect(syncedShare.customTitle == "A night in")
        #expect(syncedShare.contentDigest == Data(repeating: 3, count: 32))
        #expect(syncedShare.shownSnapshot == Data(repeating: 4, count: 16))
        // A removal still to be sent is the sending device's alone.
        #expect(!syncedShare.removalOwed)
        #expect(try UserProfileRecord.fetchAllForSync(in: contextB).first?.bodyWeightKg == 62.5)
        #expect(try UserProfileRecord.fetchAllForSync(in: contextB).first?.aldh2Deficient == true)
        #expect(try UserProfileRecord.fetchAllForSync(in: contextB).first?.cyp2d6StatusRaw == "poor")
        #expect(try UserProfileRecord.fetchAllForSync(in: contextB).first?.cyp2c19StatusRaw == "ultrarapid")
        #expect(try UserProfileRecord.fetchAllForSync(in: contextB).first?.cyp2c9StatusRaw == "intermediate")
        #expect(try UserProfileRecord.fetchAllForSync(in: contextB).first?.bedtimeMinutes == 22 * 60 + 30)
        #expect(try UserProfileRecord.fetchAllForSync(in: contextB).first?.wakeMinutes == 6 * 60 + 15)
        #expect(try UserProfileRecord.fetchAllForSync(in: contextB).first?.sleepScheduleSourceRaw == "manual")
        #expect(try NotificationPreferences.fetchAllForSync(in: contextB).first?.askAgainDefaultMinutes == [10, 20])
        #expect(try SubstanceColor.fetchAllForSync(in: contextB).first?.usesDefault == false)
        #expect(try FavoriteSubstance.fetchAllForSync(in: contextB).first?.substance == "Caffeine")
        #expect(try QuickLogDose.fetchAllForSync(in: contextB).first?.amount == 100)
        #expect(try CustomDrinkPreset.fetchAllForSync(in: contextB).first?.strengthABV == 6.5)
        #expect(try CustomUnitPreset.fetchAllForSync(in: contextB).first?.label == "pill")
        #expect(try replicaB.capture(storeB.observeAll(ledger: replicaB.ledger), membership: membership, now: now + 1).batch == nil)
    }

    @Test
    func `Negative dose amounts are rejected by scalar adapters`() throws {
        let dose = DoseEntry(substance: "Caffeine", amount: 100)
        let amount = try #require(DoseEntry.syncFields.first { $0.name == "amount" })
        #expect(!amount.write(dose, .double(-5)))
        #expect(dose.amount == 100)
    }

    @Test
    func `Every field reads its own property and crosses to another store unchanged`() throws {
        let contextA = try makeContext(), contextB = try makeContext()
        let fixture = Fixture()
        contextA.insert(fixture.session)
        contextA.insert(fixture.entry)
        contextA.insert(fixture.note)
        try contextA.save()
        #expect(fixture.session.syncValues == fixture.sessionValues)
        #expect(fixture.entry.syncValues == fixture.entryValues)
        #expect(fixture.note.syncValues == fixture.noteValues)

        var replicaA = SyncReplica(journal: journal, device: deviceA)
        var replicaB = SyncReplica(journal: journal, device: deviceB)
        let storeA = SyncStore(context: contextA), storeB = SyncStore(context: contextB)
        try send(&replicaA, storeA, to: &replicaB, storeB, now: now)

        #expect(try storeB.observe([fixture.session.syncKey]).values.first == fixture.sessionValues)
        #expect(try storeB.observe([fixture.entry.syncKey]).values.first == fixture.entryValues)
        #expect(try storeB.observe([fixture.note.syncKey]).values.first == fixture.noteValues)
        #expect(try replicaB.capture(storeB.observeAll(ledger: replicaB.ledger), membership: membership, now: now + 1).batch == nil)
    }

    @Test
    func `A dose that arrives before its session links once the session does`() throws {
        let contextA = try makeContext(), contextB = try makeContext()
        let session = Session(startDate: .now)
        let entry = DoseEntry(substance: "Caffeine", amount: 100)
        entry.session = session
        contextA.insert(session)
        contextA.insert(entry)
        try contextA.save()

        var replicaA = SyncReplica(journal: journal, device: deviceA)
        var replicaB = SyncReplica(journal: journal, device: deviceB)
        let storeA = SyncStore(context: contextA), storeB = SyncStore(context: contextB)
        let doseBatch = try #require(replicaA.capture(storeA.observe([entry.syncKey]), membership: membership, now: now).batch)
        let sessionBatch = try #require(
            replicaA.capture(storeA.observe([session.syncKey]), membership: membership, now: now + 1).batch,
        )

        _ = try storeB.merge(doseBatch, into: &replicaB, membership: membership, now: now + 10)
        let early = try #require(DoseEntry.fetchForSync([entry.id], in: contextB).first)
        #expect(early.session == nil)
        #expect(try replicaB.capture(storeB.observeAll(ledger: replicaB.ledger), membership: membership, now: now + 2).batch == nil)

        _ = try storeB.merge(sessionBatch, into: &replicaB, membership: membership, now: now + 10)
        let linked = try #require(DoseEntry.fetchForSync([entry.id], in: contextB).first)
        #expect(linked.session?.id == session.id)
        #expect(try replicaB.capture(storeB.observeAll(ledger: replicaB.ledger), membership: membership, now: now + 3).batch == nil)
    }

    /// B files a dose under a session that A then deletes, and C later moves the dose to another
    /// session. B's store clears the dose's session as a side effect of A's deletion; that write
    /// carries the deletion's reading, so C's later move still wins everywhere.
    @Test
    func `A cleared reference from a deletion loses to a later move`() throws {
        let deviceC = SyncDeviceID()
        var membership = membership
        membership.devices[deviceC] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        let contexts = try (0 ..< 3).map { _ in try makeContext() }
        let stores = contexts.map(SyncStore.init)
        var replicas = [deviceA, deviceB, deviceC].map { SyncReplica(journal: journal, device: $0) }
        let first = Session(startDate: .now), second = Session(startDate: .now)
        contexts[0].insert(first)
        contexts[0].insert(second)
        try contexts[0].save()
        let setup = try #require(replicas[0].capture(stores[0].observeAll(ledger: replicas[0].ledger), membership: membership, now: now).batch)
        for index in 1 ... 2 {
            _ = try stores[index].merge(setup, into: &replicas[index], membership: membership, now: now)
        }

        let dose = DoseEntry(substance: "Caffeine", amount: 100)
        dose.session = try Session.fetchForSync([first.id], in: contexts[1]).first
        contexts[1].insert(dose)
        try contexts[1].save()
        let filed = try #require(replicas[1].capture(stores[1].observeAll(ledger: replicas[1].ledger), membership: membership, now: now + 5).batch)
        _ = try stores[2].merge(filed, into: &replicas[2], membership: membership, now: now + 6)

        contexts[0].delete(first)
        try contexts[0].save()
        let deletion = try #require(replicas[0].capture(stores[0].observeAll(ledger: replicas[0].ledger), membership: membership, now: now + 10).batch)

        let moved = try #require(DoseEntry.fetchForSync([dose.id], in: contexts[2]).first)
        moved.session = try Session.fetchForSync([second.id], in: contexts[2]).first
        try contexts[2].save()
        let move = try #require(replicas[2].capture(stores[2].observeAll(ledger: replicas[2].ledger), membership: membership, now: now + 30).batch)

        dose.notes = "edited on B"
        try contexts[1].save()
        let (_, outgoing) = try stores[1].merge(deletion, into: &replicas[1], membership: membership, now: now + 40)
        let followUp = outgoing.last
        let change = try #require(followUp?.changes.first { $0.record == dose.syncKey })
        #expect(change.fields["session"]?.value == .null && change.fields["session"]?.stamp.millis == now + 10)
        #expect(change.fields["notes"]?.value == .string("edited on B") && change.fields["notes"]?.stamp.millis == now + 40)

        _ = try stores[1].merge(move, into: &replicas[1], membership: membership, now: now + 41)
        for batch in try [filed, #require(followUp), move] {
            _ = try stores[0].merge(batch, into: &replicas[0], membership: membership, now: now + 42)
        }
        for batch in try [deletion, #require(followUp)] {
            _ = try stores[2].merge(batch, into: &replicas[2], membership: membership, now: now + 42)
        }
        for context in contexts {
            #expect(try DoseEntry.fetchForSync([dose.id], in: context).first?.session?.id == second.id)
        }
    }

    /// Sam deletes a session Sam created that holds a note Kiri wrote. Kiri's device removes the
    /// session and keeps the note: Sam may delete Sam's own records only.
    @Test
    func `A linked person deleting their session keeps the owner's notes in it`() throws {
        let samPhone = SyncDeviceID(), sam = UUID()
        var membership = membership
        membership.devices[samPhone] = .init(person: sam, signingKey: Data(), agreementKey: Data())
        membership.writers = [sam]
        let samContext = try makeContext(), kiriContext = try makeContext()
        var samReplica = SyncReplica(journal: journal, device: samPhone)
        var kiriReplica = SyncReplica(journal: journal, device: deviceA)
        let samStore = SyncStore(context: samContext), kiriStore = SyncStore(context: kiriContext)

        let session = Session(startDate: .now, title: "Sam's night")
        session.id = SyncAuthorship.id(for: sam)
        samContext.insert(session)
        try samContext.save()
        let created = try #require(samReplica.capture(samStore.observeAll(ledger: samReplica.ledger), membership: membership, now: now).batch)
        _ = try kiriStore.merge(created, into: &kiriReplica, membership: membership, now: now + 1)

        let note = try SessionNote(text: "Kiri's note", session: Session.fetchForSync([session.id], in: kiriContext).first)
        kiriContext.insert(note)
        try kiriContext.save()
        let written = try #require(kiriReplica.capture(kiriStore.observeAll(ledger: kiriReplica.ledger), membership: membership, now: now + 2).batch)
        _ = try samStore.merge(written, into: &samReplica, membership: membership, now: now + 3)

        try samContext.delete(#require(Session.fetchForSync([session.id], in: samContext).first))
        try samContext.save()
        let deletion = try #require(samReplica.capture(samStore.observeAll(ledger: samReplica.ledger), membership: membership, now: now + 4).batch)
        let (_, outgoing) = try kiriStore.merge(deletion, into: &kiriReplica, membership: membership, now: now + 5)

        #expect(try Session.fetchAllForSync(in: kiriContext).isEmpty)
        let kept = try #require(SessionNote.fetchForSync([note.id], in: kiriContext).first)
        #expect(kept.session == nil)
        #expect(outgoing.flatMap(\.changes).allSatisfy { $0.deleted == nil })
    }

    @Test
    func `A deletion on one device removes the record on the other`() throws {
        let contextA = try makeContext(), contextB = try makeContext()
        let entry = DoseEntry(substance: "Caffeine", amount: 100)
        contextA.insert(entry)
        try contextA.save()
        var replicaA = SyncReplica(journal: journal, device: deviceA)
        var replicaB = SyncReplica(journal: journal, device: deviceB)
        let storeA = SyncStore(context: contextA), storeB = SyncStore(context: contextB)
        try send(&replicaA, storeA, to: &replicaB, storeB, now: now)

        contextA.delete(entry)
        try contextA.save()
        try send(&replicaA, storeA, to: &replicaB, storeB, now: now + 1)
        #expect(try DoseEntry.fetchAllForSync(in: contextB).isEmpty)
    }

    private func send(
        _ sender: inout SyncReplica, _ from: SyncStore, to receiver: inout SyncReplica, _ into: SyncStore, now: Int64,
    ) throws {
        let batch = try #require(sender.capture(from.observeAll(ledger: sender.ledger), membership: membership, now: now).batch)
        let (outcome, _) = try into.merge(batch, into: &receiver, membership: membership, now: now + 10)
        guard case .applied(_, refused: 0) = outcome else {
            Issue.record("Batch \(batch.sequence): \(outcome)")
            return
        }
    }

    @Test
    func `A record of a type this build does not sync is never sent as deleted`() throws {
        let context = try makeContext()
        var replica = SyncReplica(journal: journal, device: deviceA)
        let store = SyncStore(context: context)
        let key = SyncRecordKey(type: "a-type-from-a-newer-build", id: UUID())
        let created = HybridTimestamp(millis: now, counter: 0, device: deviceB)
        let edited = HybridTimestamp(millis: now + 1, counter: 0, device: deviceB)
        let changes = [
            SyncChange(record: key, fields: ["name": .init(value: .string("first"), stamp: created)], created: created),
            SyncChange(record: key, fields: ["name": .init(value: .string("second"), stamp: edited)]),
        ]
        var outgoing: [SyncBatch] = []
        for (index, change) in changes.enumerated() {
            let batch = SyncBatch(journal: journal, device: deviceB, sequence: UInt64(index + 1), changes: [change])
            outgoing += try store.merge(batch, into: &replica, membership: membership, now: now + 10).outgoing
        }
        #expect(outgoing.isEmpty)
        #expect(replica.ledger[key]?.isLive == true)
    }

    /// The app turns dose times into integers (notification ids, timeline keys), which traps on
    /// a value that is not finite or lies past any calendar.
    @Test
    func `A number that is not finite and a date past any calendar never reach the store`() throws {
        let context = try makeContext()
        var replica = SyncReplica(journal: journal, device: deviceA)
        let store = SyncStore(context: context)
        let dose = SyncRecordKey(type: DoseEntry.syncType, id: UUID())
        let session = SyncRecordKey(type: Session.syncType, id: UUID())
        var doseValues = DoseEntry(substance: "Caffeine", amount: 100).syncValues
        doseValues["amount"] = .double(.nan)
        doseValues["latitude"] = .double(.infinity)
        doseValues["timestamp"] = .date(Date(timeIntervalSinceReferenceDate: 1e300))
        var sessionValues = Session(startDate: .now).syncValues
        sessionValues["startDate"] = .date(Date(timeIntervalSinceReferenceDate: .infinity))
        let stamp = HybridTimestamp(millis: now, counter: 0, device: deviceB)
        let changes = [(dose, doseValues), (session, sessionValues)].map { key, values in
            SyncChange(record: key, fields: values.mapValues { .init(value: $0, stamp: stamp) }, created: stamp)
        }
        let batch = SyncBatch(journal: journal, device: deviceB, sequence: 1, changes: changes)
        _ = try store.merge(batch, into: &replica, membership: membership, now: now + 10)

        let entry = try #require(DoseEntry.fetchForSync([dose.id], in: context).first)
        #expect(entry.amount.isFinite)
        #expect(entry.latitude?.isFinite != false)
        #expect((Date.distantPast ... Date.distantFuture).contains(entry.timestamp))
        let held = try #require(Session.fetchForSync([session.id], in: context).first)
        #expect((Date.distantPast ... Date.distantFuture).contains(held.startDate))
        #expect(try replica.capture(store.observeAll(ledger: replica.ledger), membership: membership, now: now + 20).batch == nil)
    }

    /// Sam claims a session Kiri made on another device, before that device's creation reaches
    /// this one, and deletes it. This device files Kiri's dose under the session meanwhile. The
    /// deletion stands only until Kiri's creation arrives, so it leaves no write of Kiri's
    /// behind: sent as one, the cleared session would outlive the claim on every device.
    @Test
    func `A linked person's claim on the owner's session never unfiles the owner's doses`() throws {
        let samPhone = SyncDeviceID(), sam = UUID(), deviceC = SyncDeviceID()
        var membership = membership
        membership.devices[deviceC] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        membership.devices[samPhone] = .init(person: sam, signingKey: Data(), agreementKey: Data())
        membership.writers = [sam]
        let context = try makeContext()
        var replica = SyncReplica(journal: journal, device: deviceA)
        let store = SyncStore(context: context)

        let session = SyncRecordKey(type: Session.syncType, id: SyncAuthorship.id(for: sam))
        let dose = SyncRecordKey(type: DoseEntry.syncType, id: UUID())
        let sessionValues = Session(startDate: Date(timeIntervalSinceReferenceDate: 800_000_000), title: "Friday").syncValues
        var doseValues = DoseEntry(
            substance: "Caffeine", amount: 100, timestamp: Date(timeIntervalSinceReferenceDate: 800_000_100),
        ).syncValues
        doseValues["session"] = .uuid(session.id)
        let real = creation(session, sessionValues, at: now, by: deviceC)
        let claim = creation(session, sessionValues.merging(["title": .string("Sam's")]) { $1 }, at: now - 1000, by: samPhone)
        let filed = creation(dose, doseValues, at: now + 1, by: deviceB)
        let removal = SyncBatch(journal: journal, device: samPhone, sequence: 2, changes: [
            SyncChange(record: session, deleted: .init(millis: now + 60000, counter: 0, device: samPhone)),
        ])

        var outgoing: [SyncBatch] = []
        for batch in [claim, filed, removal, real] {
            outgoing += try store.merge(batch, into: &replica, membership: membership, now: now + 10).outgoing
        }
        #expect(outgoing.isEmpty)
        let entry = try #require(DoseEntry.fetchForSync([dose.id], in: context).first)
        #expect(entry.session?.id == session.id)
        #expect(entry.session?.title == "Friday")
        #expect(try replica.capture(store.observeAll(ledger: replica.ledger), membership: membership, now: now + 20).batch == nil)
    }

    /// A device's first batch: one record created with every field stamped alike.
    private func creation(
        _ key: SyncRecordKey, _ values: [String: SyncValue], at millis: Int64, by device: SyncDeviceID,
    ) -> SyncBatch {
        let stamp = HybridTimestamp(millis: millis, counter: 0, device: device)
        let change = SyncChange(record: key, fields: values.mapValues { .init(value: $0, stamp: stamp) }, created: stamp)
        return SyncBatch(journal: journal, device: device, sequence: 1, changes: [change])
    }
}

/// A session, a dose and a note with every synced field set to a value no other field of its
/// kind shares, and the values each should read as. A field read from the wrong property, or
/// left out, shows as a mismatch.
private struct Fixture {
    let session: Session
    let entry: DoseEntry
    let note: SessionNote
    let sessionValues: [String: SyncValue]
    let entryValues: [String: SyncValue]
    let noteValues: [String: SyncValue]

    init() {
        let started = Date(timeIntervalSinceReferenceDate: 800_000_000.25)
        let lastDose = Date(timeIntervalSinceReferenceDate: 800_003_600.5)
        let experience = UUID()
        session = Session(startDate: started, title: "Friday", note: "the session note")
        session.lastDoseDate = lastDose
        session.checkInIntervalMinutes = 45
        session.checkInOffsetsData = Data([1, 2, 3])
        session.checkInOffered = true
        session.checkInFollowsDoses = true
        session.sharedExperienceID = experience
        sessionValues = [
            "startDate": .date(started), "title": .string("Friday"),
            "note": .string("the session note"), "checkInIntervalMinutes": .double(45),
            "checkInOffsetsData": .data(Data([1, 2, 3])), "checkInOffered": .bool(true),
            "checkInFollowsDoses": .bool(true), "sharedExperienceID": .uuid(experience),
        ]

        let taken = Date(timeIntervalSinceReferenceDate: 800_000_123.456)
        let finished = taken.addingTimeInterval(1_800)
        let meal = MealState.allCases[0]
        entry = DoseEntry(
            substance: "MDMA", amount: 87.5, unit: "mg", route: .insufflation, saltForm: "HCl", isomer: "R",
            releaseForm: "IR", productName: "Product", substanceUID: "uid-1", displayNameSnapshot: "MDMA HCl",
            timestamp: taken, endTime: finished, timeZoneIdentifier: "Europe/Paris", medSlotMinutes: 480, notes: "dose note",
            tags: ["a", "b"], isBackgroundMed: true, locationName: "Home", latitude: 48.85, longitude: 2.35,
            hadGrapefruit: false, meal: meal, amountDeviation: 0.2, volumeML: 330, abv: 5.2, drinkName: "Beer",
            combinationName: "Combo",
        )
        entry.isUnknownDose = true
        entry.isExcludedFromInventory = true
        entry.relativeAmountRaw = 4
        entry.injectionSiteRaw = "thigh.left"
        entry.session = session
        entryValues = [
            "substance": .string("MDMA"), "amount": .double(87.5), "unit": .string("mg"), "route": .string("insufflation"),
            "saltForm": .string("HCl"), "isomer": .string("R"), "releaseForm": .string("IR"),
            "substanceUID": .string("uid-1"), "productName": .string("Product"),
            "displayNameSnapshot": .string("MDMA HCl"), "timestamp": .date(taken), "endTime": .date(finished),
            "timeZoneIdentifier": .string("Europe/Paris"), "medSlotMinutes": .int(480), "notes": .string("dose note"),
            "tagsRaw": .string("a,b"), "isBackgroundMed": .bool(true), "locationName": .string("Home"),
            "latitude": .double(48.85), "longitude": .double(2.35), "hadGrapefruit": .bool(false),
            "mealRaw": .string(meal.rawValue), "isApproximate": .bool(true), "amountDeviation": .double(0.2),
            "isUnknownDose": .bool(true), "isExcludedFromInventory": .bool(true), "relativeAmountRaw": .int(4), "volumeML": .double(330), "abv": .double(5.2), "drinkName": .string("Beer"),
            "combinationName": .string("Combo"), "injectionSiteRaw": .string("thigh.left"), "session": .uuid(session.id),
        ]

        let written = Date(timeIntervalSinceReferenceDate: 800_000_200.75)
        note = SessionNote(
            timestamp: written, text: "warm", shulgin: 4, mood: -3, energy: 2, social: 3, worked: -1,
            descriptors: ["c1", "c2"], heartRate: 88.5, kind: .checkIn, session: session,
        )
        noteValues = [
            "timestamp": .date(written), "text": .string("warm"), "shulgin": .int(4), "mood": .int(-3), "energy": .int(2),
            "social": .int(3), "worked": .int(-1), "descriptors": .strings(["c1", "c2"]), "heartRate": .double(88.5),
            "kindRaw": .string("checkIn"), "session": .uuid(session.id),
        ]
    }
}

private extension SyncRecord {
    static var syncFieldNames: [String] {
        syncFields.map(\.name) + syncReferences.map(\.name)
    }
}

private extension SyncStore {
    /// Merges a batch and writes the result, the way a receiving device does: local edits to
    /// the records the batch touches are captured first, the merge is applied and saved
    /// (rolled back on failure, so pending edits survive for the next capture), and the
    /// references a merged deletion clears are captured after the save. `outgoing` holds what
    /// to send, in order.
    func merge(
        _ batch: SyncBatch, into replica: inout SyncReplica, membership: SyncMembership, now: Int64,
    ) throws -> (outcome: SyncReplica.ReceiveOutcome, outgoing: [SyncBatch]) {
        if context.hasChanges { try context.save() }
        var outgoing: [SyncBatch] = []
        var next = replica
        let touched = Set(batch.changes.map(\.record))
        if let pending = try next.capture(observe(touched), membership: membership, now: now).batch {
            outgoing += next.split(pending)
        }
        let outcome = next.merge(batch, membership: membership, now: now)
        guard case let .applied(applications, _) = outcome else {
            replica = next
            return (outcome, outgoing)
        }
        let causes: [SyncRecordKey: SyncCause]
        do {
            causes = try applyWithoutSaving(applications, to: &next)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        replica = next
        let observed = try observe(Set(causes.keys))
        if let followUp = replica.capture(observed, membership: membership, now: now, causes: causes).batch {
            outgoing += replica.split(followUp)
        }
        return (outcome, outgoing)
    }
}
