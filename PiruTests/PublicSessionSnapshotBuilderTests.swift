import Foundation
import SwiftData
import Testing
@testable import Piru

/// What a public link publishes. A snapshot holds what the owner chose and nothing beside it:
/// every toggle that is off leaves its text out of the bytes, and nothing the journal keeps
/// about a dose (its note, tags, place, ids) is ever in them.
@Suite("Public links: what a snapshot holds")
@MainActor
struct PublicSessionSnapshotBuilderTests {
    /// The journal a test reads, with the container that keeps its context alive.
    @MainActor
    private struct Journal {
        let container: ModelContainer
        let now: Date

        var context: ModelContext {
            container.mainContext
        }

        func session(titled title: String) throws -> Session {
            try #require(try context.fetch(FetchDescriptor<Session>()).first { $0.title == title })
        }

        var colors: [SubstanceColor] {
            (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        }

        func snapshot(_ session: Session, _ options: PublicSessionSnapshotBuilder.Options = .init()) throws -> PublicSessionSnapshot {
            try #require(PublicSessionSnapshotBuilder.build(session: session, options: options, colors: colors, now: now))
        }

        func json(_ session: Session, _ options: PublicSessionSnapshotBuilder.Options = .init()) throws -> String {
            try #require(String(bytes: snapshot(session, options).encoded(), encoding: .utf8))
        }
    }

    private enum Secret {
        static let backgroundMed = "Sertraline"
        static let doseNote = "dose note about the neighbors"
        static let medNote = "med note about the pharmacy"
        static let tag = "tagfromthejournal"
        static let place = "Harbor Lane Studio"
        static let medPlace = "Riverside Flat Seven"
        static let latitude = 48.856_712
        static let heartNote = "pulse check by the window"
        static let heartRate = 131.4
        static let summary = "gentle and warm, would repeat"
    }

    private static func container() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    /// The trip journal persona, with tonight's session given everything a snapshot must leave
    /// out unless asked: a background medication with a note and a place, a dose note, a tag, a
    /// place, a heart rate and a summary.
    private static func tripJournal() async throws -> Journal {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try container()
        let context = container.mainContext
        let now = Date.now
        DemoData.seedTripJournal(context: context, now: now)
        try context.save()
        let journal = Journal(container: container, now: now)
        let tonight = try journal.session(titled: "Candyflip at home")

        let lsd = try #require(tonight.orderedDoses.first { $0.substance == "LSD" })
        lsd.notes = Secret.doseNote
        lsd.tags += [Secret.tag]
        lsd.locationName = Secret.place
        lsd.latitude = Secret.latitude
        lsd.longitude = 2.352_222

        let med = DoseEntry(
            substance: Secret.backgroundMed, amount: 50, timestamp: tonight.startDate.addingTimeInterval(10 * 60),
            notes: Secret.medNote, tags: [Secret.tag], isBackgroundMed: true, locationName: Secret.medPlace,
            latitude: Secret.latitude, longitude: 2.352_222,
        )
        med.session = tonight
        context.insert(med)
        _ = SessionNoteService.add(
            to: tonight, timestamp: tonight.startDate.addingTimeInterval(150 * 60), text: Secret.heartNote,
            heartRate: Secret.heartRate,
        )
        SessionNoteService.setSummary(Secret.summary, for: tonight)
        tonight.refreshDoseBounds()
        try context.save()
        return journal
    }

    // MARK: Privacy

    @Test
    func `With every toggle off, no note, medication, heart rate, place, tag or id is published`() async throws {
        let journal = try await Self.tripJournal()
        let tonight = try journal.session(titled: "Candyflip at home")
        let json = try journal.json(tonight, .init(title: .omitted))

        let noteTexts = tonight.orderedNotes.map(\.text).filter { !$0.isEmpty }
        #expect(noteTexts.count >= 4)
        for text in noteTexts + [Secret.summary, Secret.heartNote] {
            #expect(!json.contains(text), "note text \(text)")
        }
        for secret in [Secret.backgroundMed, Secret.doseNote, Secret.medNote, Secret.tag, Secret.place, Secret.medPlace, "48.856", "Candyflip"] {
            #expect(!json.contains(secret), "\(secret)")
        }
        var ids = [tonight.id] + tonight.orderedDoses.map(\.id) + tonight.orderedNotes.map(\.id)
        if let summary = SessionNoteService.summaryNote(of: tonight) { ids.append(summary.id) }
        for id in ids {
            #expect(!json.contains(id.uuidString) && !json.contains(id.uuidString.lowercased()), "id \(id)")
        }
        // Relative time: no date but the hour it was published in.
        #expect(!json.contains(String(Int(tonight.startDate.timeIntervalSince1970))))

        let snapshot = try journal.snapshot(tonight, .init(title: .omitted))
        #expect(snapshot.title == nil)
        #expect(snapshot.summary == nil)
        #expect(snapshot.notes.isEmpty)
        #expect(snapshot.startEpoch == nil)
        #expect(!snapshot.doses.contains { $0.background })
        #expect(Set(snapshot.doses.map(\.name)).isDisjoint(with: [Secret.backgroundMed]))
        #expect(snapshot.eliminations.allSatisfy { $0.name != Secret.backgroundMed })
    }

    @Test
    func `The snapshot's keys are the format's and no others`() async throws {
        let journal = try await Self.tripJournal()
        let tonight = try journal.session(titled: "Candyflip at home")
        let data = try journal.snapshot(tonight, .init(includeNotes: true, includeBackgroundMeds: true, includeHeartRate: true)).encoded()
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == [
            "v", "kind", "app", "lang", "timeMode", "startEpoch", "publishedHourEpoch", "isLive", "autoUpdate", "title",
            "summary", "doses", "lanes", "eliminations", "classWarnings", "pkFindings", "notes",
        ])
        let dose = try #require((object["doses"] as? [[String: Any]])?.first)
        #expect(Set(dose.keys) == [
            "name", "amount", "unit", "amountText", "unknown", "approximate", "route", "routeText", "tSec", "endSec",
            "color", "background", "endsInSleep", "phases", "curve",
        ])
        let note = try #require((object["notes"] as? [[String: Any]])?.first)
        #expect(Set(note.keys) == [
            "tSec", "kind", "text", "shulgin", "mood", "energy", "social", "worked", "descriptors", "heartRate",
        ])
        // Keys are sorted, so one snapshot is the same bytes on every device.
        let text = try #require(String(bytes: data, encoding: .utf8))
        #expect(text.hasPrefix(#"{"app":"#))
    }

    @Test
    func `Each toggle publishes what it names and nothing more`() async throws {
        let journal = try await Self.tripJournal()
        let tonight = try journal.session(titled: "Candyflip at home")

        let notes = try journal.snapshot(tonight, .init(includeNotes: true))
        #expect(notes.summary == Secret.summary)
        #expect(notes.notes.contains { $0.text == Secret.heartNote })
        #expect(notes.notes.allSatisfy { $0.heartRate == nil })
        #expect(notes.notes.allSatisfy { $0.kind != SessionNote.Kind.summary.rawValue })
        #expect(notes.notes.contains { !$0.descriptors.isEmpty })
        let notesJSON = try journal.json(tonight, .init(includeNotes: true))
        for secret in [Secret.backgroundMed, Secret.doseNote, Secret.medNote, Secret.tag, Secret.place] {
            #expect(!notesJSON.contains(secret), "\(secret)")
        }

        let pulse = try journal.snapshot(tonight, .init(includeNotes: true, includeHeartRate: true))
        #expect(pulse.notes.contains { $0.heartRate == 131 })
        // A heart rate rides on a note: without notes there is nothing to carry it.
        #expect(try journal.snapshot(tonight, .init(includeHeartRate: true)).notes.isEmpty)

        let meds = try journal.snapshot(tonight, .init(includeBackgroundMeds: true))
        #expect(meds.doses.contains { $0.background })
        let medsJSON = try journal.json(tonight, .init(includeBackgroundMeds: true))
        for secret in [Secret.medNote, Secret.medPlace, Secret.tag, Secret.heartNote] {
            #expect(!medsJSON.contains(secret), "\(secret)")
        }

        let clock = try journal.snapshot(tonight, .init(timeMode: .clock))
        #expect(clock.startEpoch == Int(tonight.orderedDoses.filter { !$0.isBackgroundMed }[0].timestamp.timeIntervalSince1970))

        #expect(try journal.snapshot(tonight).title == "Candyflip at home")
        #expect(try journal.snapshot(tonight, .init(title: .custom("A night in"))).title == "A night in")
    }

    @Test
    func `A note's descriptors are published in the app's language, with their group`() async throws {
        let journal = try await Self.tripJournal()
        let tonight = try journal.session(titled: "Candyflip at home")
        let snapshot = try journal.snapshot(tonight, .init(includeNotes: true))
        let ontology = SubjectiveEffectOntology.shared
        let expected = tonight.orderedNotes.flatMap(\.descriptors).compactMap(ontology.concept(id:))
            .map { PublicSessionSnapshot.Note.Descriptor(name: $0.localizedName, domain: $0.localizedDomain) }
        #expect(!expected.isEmpty)
        #expect(snapshot.notes.flatMap(\.descriptors) == expected)
    }

    // MARK: Doses and curves

    @Test
    func `A live session keeps the doses that have worn off`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try Self.container()
        let now = Date.now
        DemoData.seedCrowdedSession(context: container.mainContext, now: now)
        try container.mainContext.save()
        let journal = Journal(container: container, now: now)
        let warehouse = try journal.session(titled: "Warehouse night")
        let snapshot = try journal.snapshot(warehouse)

        #expect(snapshot.isLive)
        #expect(snapshot.doses.count == warehouse.orderedDoses.count)
        let worn = warehouse.orderedDoses.filter { entry in
            guard let state = ActiveSubstanceState.from(entry: entry, tint: .neutral) else { return false }
            return now.timeIntervalSince(entry.timestamp) / 60 > state.totalMinutes
        }
        #expect(!worn.isEmpty, "the persona has a dose that has worn off")
        #expect(snapshot.doses.filter { $0.curve != nil }.count >= worn.count)
        #expect(snapshot.lanes.allSatisfy { $0.samples.allSatisfy { (0 ... 255).contains($0) } })
        #expect(snapshot.doses.compactMap(\.curve).allSatisfy { $0.samples.count <= PublicSessionSnapshot.Limit.samples })
        // The tallest curve reaches near the top of the one y-axis; a sample can fall beside
        // its peak.
        let tallest = (snapshot.lanes.flatMap(\.samples) + snapshot.doses.compactMap(\.curve).flatMap(\.samples)).max() ?? 0
        #expect(tallest >= 192)
    }

    @Test
    func `A dose the app has no curve for is published with a null curve`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let session = Session(startDate: now.addingTimeInterval(-1800), title: "Tea")
        context.insert(session)
        let known = DoseEntry(substance: "Caffeine", amount: 100, timestamp: now.addingTimeInterval(-1800))
        let unknown = DoseEntry(substance: "Zzyzx Tincture", amount: 2, unit: "mL", timestamp: now.addingTimeInterval(-1500))
        for entry in [known, unknown] {
            entry.session = session
            context.insert(entry)
        }
        try context.save()
        let journal = Journal(container: container, now: now)
        let snapshot = try journal.snapshot(session)
        let tincture = try #require(snapshot.doses.first { $0.name.contains("Zzyzx") })
        #expect(tincture.curve == nil)
        #expect(tincture.phases == nil)
        #expect(snapshot.doses.first { $0.name.contains("Caffeine") }?.curve != nil)

        let object = try #require(try JSONSerialization.jsonObject(with: snapshot.encoded()) as? [String: Any])
        let row = try #require((object["doses"] as? [[String: Any]])?.first { ($0["name"] as? String)?.contains("Zzyzx") == true })
        #expect(row["curve"] is NSNull)
        #expect(row["phases"] is NSNull)
    }

    @Test
    func `A session left with only background medication publishes nothing unless they are asked for`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try Self.container()
        let context = container.mainContext
        let session = Session(startDate: .now.addingTimeInterval(-600))
        context.insert(session)
        let med = DoseEntry(substance: Secret.backgroundMed, amount: 50, timestamp: .now.addingTimeInterval(-600), isBackgroundMed: true)
        med.session = session
        context.insert(med)
        try context.save()
        #expect(PublicSessionSnapshotBuilder.build(session: session, options: .init(), colors: []) == nil)
        #expect(PublicSessionSnapshotBuilder.build(session: session, options: .init(includeBackgroundMeds: true), colors: []) != nil)
    }

    // MARK: Interactions

    @Test
    func `Class warnings leave out every pharmacokinetic and enzyme finding`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try Self.container()
        let now = Date.now
        DemoData.seedCrowdedSession(context: container.mainContext, now: now)
        try container.mainContext.save()
        let journal = Journal(container: container, now: now)
        let warehouse = try journal.session(titled: "Warehouse night")
        let snapshot = try journal.snapshot(warehouse)

        #expect(!snapshot.classWarnings.isEmpty)
        #expect(snapshot.classWarnings.allSatisfy { ["caution", "unsafe", "dangerous"].contains($0.severity) })
        let entries = warehouse.orderedDoses
        let names = Array(Set(entries.map(\.substance)))
        let measured = InteractionChecker.checkBatch(names, against: entries, policy: .explore, at: now)
            .filter { $0.ruleKey.hasPrefix("pk:") || $0.ruleKey.hasPrefix("enzyme:") }
            .map { SessionStateExport.cleanDescription($0.description) }
        let details = Set(snapshot.classWarnings.map(\.detail))
        for text in measured where !text.isEmpty {
            #expect(!details.contains(text), "\(text)")
        }
    }

    @Test
    func `A renamed substance takes no class warning and no clearance curve onto the link`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try Self.container()
        let now = Date.now
        DemoData.seedCrowdedSession(context: container.mainContext, now: now)
        try container.mainContext.save()
        let journal = Journal(container: container, now: now)
        let warehouse = try journal.session(titled: "Warehouse night")
        let plain = try journal.snapshot(warehouse)
        let warned = try #require(plain.classWarnings.first)
        let entries = warehouse.orderedDoses
        let renamed = Set(entries.filter { [warned.a, warned.b].contains(DoseTitle.resolve(for: $0)) }.map(\.substance))
        #expect(!renamed.isEmpty)

        let snapshot = try #require(PublicSessionSnapshotBuilder.build(
            session: warehouse, options: .init(), colors: [], now: now, relabeled: { renamed.contains($0) },
        ))
        #expect(snapshot.classWarnings.allSatisfy { ![warned.a, warned.b].contains($0.a) && ![warned.a, warned.b].contains($0.b) })
        #expect(snapshot.eliminations.allSatisfy { ![warned.a, warned.b].contains($0.name) })
        #expect(snapshot.doses.count == plain.doses.count)
    }

    @Test
    func `A measured interaction between two published substances carries no severity`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try Self.container()
        let context = container.mainContext
        let now = Date.now
        let session = Session(startDate: now.addingTimeInterval(-3600))
        context.insert(session)
        for (offset, name, amount) in [(-3600.0, "Clarithromycin", 500.0), (-1800, "Ketamine", 40)] {
            let entry = DoseEntry(substance: name, amount: amount, timestamp: now.addingTimeInterval(offset))
            entry.session = session
            context.insert(entry)
        }
        try context.save()
        let journal = Journal(container: container, now: now)
        let snapshot = try journal.snapshot(session)
        let finding = try #require(snapshot.pkFindings.first)
        #expect(!finding.effect.isEmpty)
        #expect(finding.source.map { !$0.label.isEmpty } ?? true)
        #expect(finding.source?.url.map { $0.hasPrefix("https://") } ?? true)

        let object = try #require(try JSONSerialization.jsonObject(with: snapshot.encoded()) as? [String: Any])
        let rows = try #require(object["pkFindings"] as? [[String: Any]])
        for row in rows {
            #expect(Set(row.keys) == ["subject", "with", "mechanism", "effect", "source"])
        }
        // A session with only one of the two names no finding.
        let alone = Session(startDate: now.addingTimeInterval(-600))
        context.insert(alone)
        let ketamine = DoseEntry(substance: "Ketamine", amount: 40, timestamp: now.addingTimeInterval(-600))
        ketamine.session = alone
        context.insert(ketamine)
        try context.save()
        #expect(try journal.snapshot(alone).pkFindings.isEmpty)
    }

    // MARK: Clearance

    @Test
    func `Clearance times fall in order inside the elimination's span`() async throws {
        let journal = try await Self.tripJournal()
        let tonight = try journal.session(titled: "Candyflip at home")
        let snapshot = try journal.snapshot(tonight)
        let modeled = snapshot.eliminations.filter { $0.model != .unknown }
        #expect(!modeled.isEmpty)
        for elimination in modeled {
            let t50 = try #require(elimination.t50Sec)
            let t90 = try #require(elimination.t90Sec)
            let cleared = try #require(elimination.clearedSec)
            #expect(t50 <= t90 && t90 <= cleared, "\(elimination.name)")
            #expect(t50 >= elimination.startSec, "\(elimination.name)")
            #expect(cleared <= elimination.startSec + elimination.durSec + 1, "\(elimination.name)")
            #expect((elimination.samples ?? []).allSatisfy { (0 ... 255).contains($0) })
        }
    }

    // MARK: Hidden names

    @Test
    func `A short hidden name is replaced only where it stands as a word`() {
        let hidden = PublicShareHiddenNames(["MET", "THC", "Ketamine"])
        #expect(hidden.redacted("The method held; MET, thc-free gummies and THCA") == "The method held; •••, •••-free gummies and THCA")
        #expect(hidden.redacted("two ketamínes") == "two •••s")
        #expect(!hidden.mentions("a method", nil))
        #expect(hidden.mentions(nil, "some MET"))
        // A digit beside a name that ends in a letter starts no word of its own.
        #expect(hidden.redacted("THC2 and 2THC") == "•••2 and 2•••")
    }

    @Test
    func `A hidden name escaped in a source link is found in the link as read`() {
        let source = PublicSessionSnapshot.PKFinding.Source(
            label: "pmid:1", url: "https://example.org/search?q=%E3%82%B1%E3%82%BF%E3%83%9F%E3%83%B3",
        )
        let hidden = PublicShareHiddenNames(["ケタミン"])
        #expect(!hidden.mentions(source.url))
        #expect(hidden.mentions(source.readableURL))
    }

    @Test
    func `A short hidden name is found in Chinese, Japanese and Korean text`() {
        let hidden = PublicShareHiddenNames(["THC", "MET"])
        #expect(hidden.redacted("我昨天吃了THC") == "我昨天吃了•••")
        #expect(hidden.redacted("THCを少し") == "•••を少し")
        #expect(hidden.redacted("어제THC를 먹었다") == "어제•••를 먹었다")
        #expect(hidden.redacted("ＴＨＣを") == "•••を")
        #expect(hidden.redacted("METで眠れた、methodではない") == "•••で眠れた、methodではない")
        #expect(hidden.mentions("服用了THC。"))
    }

    @Test
    func `A name in another script is a word boundary, and one in the same script continues it`() {
        let hidden = PublicShareHiddenNames(["ЛСД", "THC"])
        #expect(hidden.redacted("ЛСДшка") == "ЛСДшка")
        #expect(hidden.redacted("ЛСДx and THCд") == "•••x and •••д")
    }

    @Test
    func `A hidden name written in Chinese, Japanese or Korean is replaced wherever it stands, however short`() {
        let hidden = PublicShareHiddenNames(["氯胺酮", "ケタミン", "대마", "酒"])
        #expect(hidden.redacted("昨晚用了氯胺酮之后") == "昨晚用了•••之后")
        #expect(hidden.redacted("ケタミンを飲んだ") == "•••を飲んだ")
        #expect(hidden.redacted("대마를 피웠다") == "•••를 피웠다")
        #expect(hidden.redacted("喝酒了") == "喝•••了")
        #expect(hidden.redacted("酒and THC") == "•••and THC")
    }

    @Test
    func `A short name that starts or ends with a digit is held apart only by a digit`() {
        let hidden = PublicShareHiddenNames(["2CB", "5F"])
        #expect(hidden.redacted("12CB and x2CB, 2CB.") == "12CB and x•••, •••.")
        #expect(hidden.redacted("15F and 5Fs, 5F55, 5F-ADB") == "15F and 5Fs, •••55, •••-ADB")
    }

    @Test
    func `The owner's text is published without the name of the medication left out`() async throws {
        let journal = try await Self.tripJournal()
        let tonight = try journal.session(titled: "Candyflip at home")
        let thc = DoseEntry(substance: "THC", amount: 5, timestamp: tonight.startDate.addingTimeInterval(20 * 60), isBackgroundMed: true)
        thc.session = tonight
        journal.context.insert(thc)
        let note = "THC first, then a method to breathe"
        _ = SessionNoteService.add(to: tonight, timestamp: tonight.startDate.addingTimeInterval(30 * 60), text: note)
        tonight.refreshDoseBounds()
        try journal.context.save()

        let left = try journal.snapshot(tonight, .init(includeNotes: true, title: .custom("THC and a walk")))
        #expect(left.notes.contains { $0.text == "••• first, then a method to breathe" })
        #expect(!left.notes.contains { $0.text == note })
        #expect(left.title == "••• and a walk")
        // Published with the medication, the name is the reader's to see.
        let shown = try journal.snapshot(tonight, .init(includeNotes: true, includeBackgroundMeds: true))
        #expect(shown.notes.contains { $0.text == note })
    }

    @Test
    func `A relabel hides the catalog's names for the substance and never the owner's own word`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let dose = DoseEntry(substance: "THC", amount: 5, timestamp: .now)
        let hidden = PublicShareHiddenNames.of(published: [(entry: dose, title: "my tea")], left: [], relabel: { _ in "my tea" })
        #expect(hidden.names.contains { $0.caseInsensitiveCompare("THC") == .orderedSame })
        #expect(!hidden.names.contains("my tea"))
        #expect(hidden.redacted("THC again, with my tea and a method") == "••• again, with my tea and a method")
    }

    // MARK: Digest

    @Test
    func `The digest ignores the hour a snapshot was sealed in`() async throws {
        let journal = try await Self.tripJournal()
        let tonight = try journal.session(titled: "Candyflip at home")
        var one = try journal.snapshot(tonight)
        var two = one
        one.publishedHourEpoch = 0
        two.publishedHourEpoch = 3_600
        #expect(try one.contentDigest() == two.contentDigest())
        two.title = "Another"
        #expect(try one.contentDigest() != two.contentDigest())
        #expect(try PublicSessionSnapshot.decode(one.encoded()) == one)
    }
}
