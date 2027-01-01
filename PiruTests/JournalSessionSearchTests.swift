import Foundation
import SwiftData
import Testing
@testable import Piru

/// The Search tab's journal search: a session is found by any of its doses,
/// its title, its summary, its notes or its day, and comes back whole. The
/// Journal tab's own search still matches dose by dose.
@MainActor
@Suite("Journal search by session")
struct JournalSessionSearchTests {
    /// Names absent from the substance library, so nothing here hangs on
    /// bundled data.
    private let alpha = "ZZSearchAlphaNotInLibrary"
    private let beta = "ZZSearchBetaNotInLibrary"
    private let gamma = "ZZSearchGammaNotInLibrary"

    private struct Journal {
        let context: ModelContext
        let container: ModelContainer
        let entries: [DoseEntry]
        /// "Went to Colorado" on 3 December 2025: an alpha dose tagged
        /// "roadtrip" and a beta dose, the summary "Long drive", and a note.
        let colorado: Session
        let alpha: DoseEntry
        let beta: DoseEntry
        /// An untitled session on 14 March 2026: one gamma dose.
        let show: Session
        let gamma: DoseEntry
        /// A beta dose in no session on 20 November 2025, noted "March madness bracket".
        let orphan: DoseEntry
    }

    private func makeJournal() async throws -> Journal {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let context = ModelContext(container)
        let calendar = Calendar.current
        let drive = try #require(calendar.date(from: DateComponents(year: 2_025, month: 12, day: 3, hour: 20)))
        let show = try #require(calendar.date(from: DateComponents(year: 2_026, month: 3, day: 14, hour: 21)))
        let pharmacy = try #require(calendar.date(from: DateComponents(year: 2_025, month: 11, day: 20, hour: 12)))

        let colorado = Session(startDate: drive, title: "Went to Colorado", note: "Long drive")
        let concert = Session(startDate: show)
        context.insert(colorado)
        context.insert(concert)
        let first = DoseEntry(substance: alpha, amount: 10, timestamp: drive, tags: ["roadtrip"])
        let second = DoseEntry(substance: beta, amount: 20, timestamp: drive.addingTimeInterval(40 * 60))
        let third = DoseEntry(substance: gamma, amount: 30, timestamp: show)
        let orphan = DoseEntry(substance: beta, amount: 5, timestamp: pharmacy, notes: "March madness bracket")
        for entry in [first, second, third, orphan] {
            context.insert(entry)
        }
        first.session = colorado
        second.session = colorado
        third.session = concert
        context.insert(SessionNote(timestamp: drive.addingTimeInterval(3_600), text: "Saw the mountains", session: colorado))
        colorado.refreshDoseBounds()
        concert.refreshDoseBounds()
        try context.save()

        let entries = try context.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))
        return Journal(
            context: context, container: container, entries: entries,
            colorado: colorado, alpha: first, beta: second, show: concert, gamma: third, orphan: orphan,
        )
    }

    private func makeModel(for journal: Journal) async -> JournalModel {
        let model = JournalModel()
        model.refreshColorMap([])
        await model.rebuildDerived(entries: journal.entries, colors: [])
        return model
    }

    /// The ids of the doses `text` finds, on the Search tab or, with
    /// `sessions` off, the Journal tab.
    @discardableResult
    private func search(
        _ model: JournalModel, _ journal: Journal, _ text: String, sessions: Bool = true, revision: Int = 0,
    ) -> Set<UUID> {
        model.rebuildGroups(
            entries: journal.entries, grouping: .byDay, searchText: text,
            filterTags: [], filterCategories: [], filterRoutes: [],
            stackRedoses: true, revision: revision, dayBoundaryHour: 4, searchesSessions: sessions,
        )
        return Set(model.filtered.map(\.id))
    }

    private func ids(_ entries: DoseEntry...) -> Set<UUID> {
        Set(entries.map(\.id))
    }

    @Test
    func `A title match brings its whole session`() async throws {
        let journal = try await makeJournal()
        let model = await makeModel(for: journal)

        #expect(search(model, journal, "colorado") == ids(journal.alpha, journal.beta))
        let cards = model.sessionDays.flatMap(\.sessions)
        #expect(cards.count == 1)
        #expect(cards.first?.sessionID == journal.colorado.id)
        #expect(cards.first?.entries.count == 2)

        // The Journal tab's search reads doses alone.
        #expect(search(model, journal, "colorado", sessions: false).isEmpty)
        withExtendedLifetime(journal.container) {}
    }

    @Test
    func `A substance match brings its whole session`() async throws {
        let journal = try await makeJournal()
        let model = await makeModel(for: journal)

        #expect(search(model, journal, "zzsearchalpha") == ids(journal.alpha, journal.beta))
        let card = try #require(model.sessionDays.flatMap(\.sessions).first)
        #expect(card.uniqueSubstances == [alpha, beta])
        #expect(card.doseCount == 2)

        #expect(search(model, journal, "zzsearchalpha", sessions: false) == ids(journal.alpha))
        withExtendedLifetime(journal.container) {}
    }

    @Test
    func `A summary or a note brings its whole session`() async throws {
        let journal = try await makeJournal()
        let model = await makeModel(for: journal)

        #expect(search(model, journal, "long drive") == ids(journal.alpha, journal.beta))
        #expect(search(model, journal, "Mountains") == ids(journal.alpha, journal.beta))

        // A note written later is found at the next revision.
        #expect(search(model, journal, "encore").isEmpty)
        journal.context.insert(SessionNote(timestamp: journal.gamma.timestamp, text: "Stayed for the encore", session: journal.show))
        try journal.context.save()
        #expect(search(model, journal, "encore", revision: 1) == ids(journal.gamma))
        withExtendedLifetime(journal.container) {}
    }

    @Test
    func `A title, summary or note edited in the app is found at the revision the edit leaves`() async throws {
        let journal = try await makeJournal()
        let model = await makeModel(for: journal)
        var revision = DoseLogService.shared.shownRevision
        #expect(search(model, journal, "encore", revision: revision).isEmpty)

        /// The search at the revision `edit` moved to; the same revision means the
        /// list never regroups, so the edit counts as unseen.
        func found(after edit: () -> Void, _ text: String) -> Set<UUID> {
            edit()
            let moved = DoseLogService.shared.shownRevision
            guard moved != revision else { return [] }
            revision = moved
            return search(model, journal, text, revision: revision)
        }

        #expect(found(after: { SessionService.setTitle("Encore night", for: journal.show) }, "encore night") == ids(journal.gamma))
        #expect(found(after: { SessionService.setNote("Front row", for: journal.show) }, "front row") == ids(journal.gamma))
        var note: SessionNote?
        #expect(found(after: {
            note = SessionNoteService.add(to: journal.show, timestamp: journal.gamma.timestamp, text: "Lost my voice")
        }, "lost my voice") == ids(journal.gamma))
        let added = try #require(note)
        #expect(found(after: {
            SessionNoteService.update(
                added, timestamp: added.timestamp, text: "Found my voice", shulgin: nil, mood: nil, energy: nil,
                social: nil, worked: nil, descriptors: [], heartRate: nil,
            )
        }, "found my voice") == ids(journal.gamma))
        #expect(search(model, journal, "lost my voice", revision: revision).isEmpty)
        withExtendedLifetime(journal.container) {}
    }

    @Test
    func `A dose in no session matches on its own`() async throws {
        let journal = try await makeJournal()
        let model = await makeModel(for: journal)

        #expect(search(model, journal, "zzsearchbeta") == ids(journal.alpha, journal.beta, journal.orphan))
        let cards = model.sessionDays.flatMap(\.sessions)
        #expect(cards.count == 2)
        let lone = try #require(cards.first { $0.sessionID == nil })
        #expect(lone.entries.map(\.id) == [journal.orphan.id])

        // Its notes find it, and nothing else with it.
        #expect(search(model, journal, "march madness") == ids(journal.orphan))
        withExtendedLifetime(journal.container) {}
    }

    @Test
    func `A tag finds its whole session and reads no title`() async throws {
        let journal = try await makeJournal()
        let model = await makeModel(for: journal)

        #expect(search(model, journal, "#road") == ids(journal.alpha, journal.beta))
        #expect(search(model, journal, "#colorado").isEmpty)
        withExtendedLifetime(journal.container) {}
    }

    @Test
    func `A month or a year finds the sessions that began then`() async throws {
        let journal = try await makeJournal()
        let model = await makeModel(for: journal)

        #expect(search(model, journal, "December") == ids(journal.alpha, journal.beta))
        #expect(search(model, journal, "dec 2025") == ids(journal.alpha, journal.beta))
        #expect(search(model, journal, "2025") == ids(journal.alpha, journal.beta, journal.orphan))
        #expect(search(model, journal, "2026") == ids(journal.gamma))
        #expect(search(model, journal, "December 2024").isEmpty)
        // A date adds to what the words find: the March session, and the
        // November dose whose note says March.
        #expect(search(model, journal, "March") == ids(journal.gamma, journal.orphan))
        withExtendedLifetime(journal.container) {}
    }

    @Test
    func `A query that matches nothing shows nothing`() async throws {
        let journal = try await makeJournal()
        let model = await makeModel(for: journal)

        #expect(search(model, journal, "went to a music show").isEmpty)
        #expect(model.sessionDays.isEmpty)
        withExtendedLifetime(journal.container) {}
    }

    // MARK: - Reading a query as dates

    private let gregorian = Calendar(identifier: .gregorian)

    private func dates(_ text: String, _ locale: String = "en_US") -> JournalDateQuery? {
        JournalDateQuery(text, locale: Locale(identifier: locale), calendar: gregorian)
    }

    @Test
    func `Month names, years and printed dates read as dates`() {
        #expect(dates("December") == JournalDateQuery(month: 12))
        #expect(dates("dec") == JournalDateQuery(month: 12))
        #expect(dates("sept") == JournalDateQuery(month: 9))
        #expect(dates("Dec 2025") == JournalDateQuery(year: 2_025, month: 12))
        #expect(dates("2025 december") == JournalDateQuery(year: 2_025, month: 12))
        #expect(dates("2025") == JournalDateQuery(year: 2_025))
        #expect(dates("December 25, 2025") == JournalDateQuery(year: 2_025, month: 12, day: 25))
        #expect(dates("12/25/2025") == JournalDateQuery(year: 2_025, month: 12, day: 25))
        #expect(dates("dec 25") == JournalDateQuery(month: 12, day: 25))
        #expect(dates("déc. 2025", "fr_FR") == JournalDateQuery(year: 2_025, month: 12))
        #expect(dates("25/12/2025", "fr_FR") == JournalDateQuery(year: 2_025, month: 12, day: 25))
        // English names are read in every language.
        #expect(dates("December", "fr_FR") == JournalDateQuery(month: 12))
    }

    @Test
    func `Words and numbers that are no date stay words`() {
        for text in ["ketamine", "Colorado", "5 mg", "1/2", "10", "100", "ma", "2c-b", "12/25/25"] {
            #expect(dates(text) == nil, "\(text)")
        }
    }

    @Test
    func `A query names the journal days on its dates`() throws {
        let day = try #require(gregorian.date(from: DateComponents(year: 2_025, month: 12, day: 25)))
        #expect(JournalDateQuery(month: 12).contains(journalDay: day, in: gregorian))
        #expect(JournalDateQuery(year: 2_025, month: 12, day: 25).contains(journalDay: day, in: gregorian))
        #expect(!JournalDateQuery(year: 2_024, month: 12).contains(journalDay: day, in: gregorian))
        #expect(!JournalDateQuery(month: 12, day: 24).contains(journalDay: day, in: gregorian))
    }
}
