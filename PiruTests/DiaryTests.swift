import Foundation
import PDFKit
import SwiftData
import Testing
@testable import Piru

/// The Diary's rules: a page a day, the same for every answer, nothing for a dose.
@MainActor
struct DiaryTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private func moment(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func makeContext() throws -> ModelContext {
        try ModelContext(ModelContainer(
            for: Schema(PiruSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        ))
    }

    // MARK: Days

    @Test
    func `A page belongs to the journal day, not the clock's`() {
        #expect(Diary.dayKey(for: moment(23, 2), calendar: calendar, boundaryHour: 4) == "2026-12-22")
        #expect(Diary.dayKey(for: moment(23, 5), calendar: calendar, boundaryHour: 4) == "2026-12-23")
    }

    @Test
    func `A day key reads back as the same day, in any calendar`() throws {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        let day = try #require(Diary.day(for: "2026-12-23", calendar: buddhist))
        #expect(Diary.key(ofDay: day, calendar: buddhist) == "2026-12-23")
        #expect(Diary.day(for: "soon") == nil)
    }

    @Test
    func `A page can be written a week late, and never early`() {
        let now = Date.now, today = Calendar.current.journalDay(for: now)
        func key(_ offset: Int) -> String {
            Diary.key(ofDay: Calendar.current.date(byAdding: .day, value: offset, to: today)!)
        }
        #expect(Diary.canWrite(key(0), now: now))
        #expect(Diary.canWrite(key(-7), now: now))
        #expect(!Diary.canWrite(key(-8), now: now))
        #expect(!Diary.canWrite(key(1), now: now))
    }

    // MARK: Pages

    @Test
    func `A day has one page, however often it is changed`() throws {
        let context = try makeContext(), key = Diary.dayKey()
        DiaryPages.write(key, in: context) { $0.focus = 2 }
        DiaryPages.write(key, in: context) { $0.focus = 4 }
        DiaryPages.write(key, in: context) { $0.note = "Fine" }
        let pages = try context.fetch(FetchDescriptor<DiaryPage>())
        #expect(pages.count == 1)
        #expect(pages.first?.focus == 4)
    }

    @Test
    func `Routine accuracy toggle updates an existing page cleanly`() throws {
        let context = try makeContext(), key = Diary.dayKey()
        DiaryPages.write(key, in: context) { $0.mood = 4 }
        DiaryPages.write(key, in: context) { $0.routineReviewed = true }
        #expect(DiaryPages.page(for: key, in: context)?.routineReviewed == true)
        DiaryPages.write(key, in: context) { $0.routineReviewed = false }
        #expect(DiaryPages.page(for: key, in: context)?.routineReviewed == false)
        #expect(DiaryPages.page(for: key, in: context)?.mood == 4)
    }

    @Test
    func `Routine accuracy toggle creates a page when none exists and round-trips cleanly`() throws {
        let context = try makeContext(), key = Diary.dayKey()
        #expect(DiaryPages.page(for: key, in: context) == nil)

        let created = DiaryPages.write(key, in: context) { $0.routineReviewed = true }
        #expect(created?.routineReviewed == true)
        #expect(created?.isWritten == true)
        #expect(try context.fetchCount(FetchDescriptor<DiaryPage>()) == 1)

        DiaryPages.write(key, in: context) { $0.routineReviewed = false }
        let cleared = DiaryPages.page(for: key, in: context)
        #expect(cleared?.routineReviewed == false)
        #expect(cleared?.isWritten == false)

        DiaryPages.write(key, in: context) { $0.routineReviewed = true }
        #expect(DiaryPages.page(for: key, in: context)?.routineReviewed == true)
        #expect(try context.fetchCount(FetchDescriptor<DiaryPage>()) == 1)
    }

    @Test
    func `An empty page is not a page`() throws {
        let context = try makeContext()
        #expect(DiaryPages.write(Diary.dayKey(), in: context) { $0.note = "  " } == nil)
        #expect(try context.fetchCount(FetchDescriptor<DiaryPage>()) == 0)
    }

    @Test
    func `The worst day counts the same as the best`() {
        let hard = DiaryPage(dayKey: "a"), good = DiaryPage(dayKey: "b"), missed = DiaryPage(dayKey: "c")
        hard.mood = 1
        good.mood = 5
        missed.routineReviewed = true
        let written = [hard, good, missed].filter(\.isWritten)
        #expect(written.count == 3)
    }

    @Test
    func `Doses earn nothing`() throws {
        let context = try makeContext()
        for _ in 0 ..< 5 {
            context.insert(DoseEntry(substance: "Methylphenidate", amount: 36))
        }
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<DiaryPage>()) == 0)
    }

    // MARK: Track

    private let prizes = [
        DiaryTrack.Prize(id: "ribbon", pages: 0), DiaryTrack.Prize(id: "sprout", pages: 5), DiaryTrack.Prize(id: "crown", pages: 9),
    ]

    @Test
    func `Pages open the track's pieces, and what was earned stays`() {
        let track = DiaryTrack(pages: 7, earned: [])
        #expect(prizes.filter(track.isEarned).map(\.id) == ["ribbon", "sprout"])
        #expect(track.next(in: prizes)?.id == "crown")
        #expect(track.pagesToGo(prizes[2]) == 2)
        #expect(DiaryTrack(pages: 0, earned: ["crown"]).isEarned(prizes[2]))
    }

    @Test
    func `Everyone can earn a wardrobe, and has something on the first day`() {
        let track = DiaryTrack(pages: 0, earned: [])
        #expect(!WardrobeCatalog.trackPrizes.filter(track.isEarned).isEmpty)
        #expect(WardrobeCatalog.trackPrizes.count == 16)
        #expect(Outfit.first.pieces.allSatisfy { piece in WardrobeCatalog.trackPrizes.contains { $0.id == piece && $0.pages == 0 } })
    }

    /// The crown and the halo are what pages alone give: no collection may hold them.
    @Test
    func `Money never buys the earned track`() throws {
        let track = Set(WardrobeCatalog.trackPrizes.map(\.id))
        #expect(track.isSuperset(of: ["crown", "halo"]))
        let collected = WardrobeCatalog.shared.collections.flatMap(\.pieces)
        #expect(Set(collected).count == collected.count, "a piece is in two collections")
        #expect(track.isDisjoint(with: collected))
        let crown = try #require(WardrobeCatalog.byID["crown"])
        let bought = WardrobeAccess(track: DiaryTrack(pages: 0, earned: []), isProOpen: true, hasEverything: true)
        #expect(bought.lock(on: crown) == .pages(crown.pages))
        for piece in WardrobeCatalog.shared.pieces {
            #expect((piece.collection == nil) == track.contains(piece.id), "\(piece.id)")
            if let collection = piece.collection { #expect(try #require(WardrobeCatalog.collectionByID[collection]).pieces.contains(piece.id)) }
        }
    }

    private func access(pages: Int = 0, earned: Set<String> = [], pro: Bool = false, everything: Bool = false) -> WardrobeAccess {
        WardrobeAccess(track: DiaryTrack(pages: pages, earned: earned), isProOpen: pro, hasEverything: everything)
    }

    private func piece(_ id: String) throws -> WardrobeCatalog.Piece {
        try #require(WardrobeCatalog.byID[id])
    }

    @Test
    func `Pro opens its collections and no page count does`() throws {
        let nurseCap = try piece("nursecap")
        #expect(access(pages: 1_000).lock(on: nurseCap) == .pro)
        #expect(access(pro: true).lock(on: nurseCap) == nil)
        #expect(try access(pages: 3).lock(on: piece("beanie")) == .pages(7))
        #expect(try access(pro: true).lock(on: piece("beanie")) == .pages(10))
    }

    /// A collection not on sale yet is on no shelf, except for whoever has it.
    @Test
    func `A collection off sale shows only to Everything, Forever and to what was earned`() throws {
        let tophat = try piece("tophat")
        #expect(!access(pro: true).shows(tophat))
        #expect(access(pro: true).lock(on: tophat) == .unsold)
        #expect(access(everything: true).shows(tophat))
        #expect(access(everything: true).lock(on: tophat) == nil)
        #expect(access(earned: ["tophat"]).lock(on: tophat) == nil)
        #expect(try access().shows(piece("nursecap")))
    }

    @Test
    func `A closed collection's piece rests on Piru and comes back`() {
        var outfit = Outfit(pieces: ["ribbon", "stethoscope", "monocle"])
        outfit.scenery = MascotScenery.rain.rawValue
        let closed = access().drawn(outfit)
        #expect(closed.pieces == ["ribbon"])
        #expect(closed.scenery == Outfit.sceneryDefault)
        #expect(access(pro: true).drawn(outfit).pieces == ["ribbon", "stethoscope"])
        #expect(access(pro: true).drawn(outfit).scenery == MascotScenery.rain.rawValue)
        #expect(access(everything: true).drawn(outfit) == outfit)
    }

    @Test
    func `A look waits for the piece furthest away`() {
        #expect(access(pages: 12).furthest(of: ["beanie", "nursecap", "crown"])?.id == "nursecap")
        #expect(access(pages: 12, pro: true).furthest(of: ["beanie", "crown", "catears"])?.id == "crown")
        #expect(access(pages: 400).furthest(of: ["beanie", "crown"]) == nil)
    }

    // MARK: Piru Pro

    @Test
    func `Piru Pro is on sale and enforces standing rules`() {
        #expect(PiruClub.isOnSale)
        PiruClub.$testingStanding.withValue(.visitor) {
            #expect(!PiruClub.isOpen)
            #expect(!PiruClub.isPaidMember)
        }
        PiruClub.$testingStanding.withValue(.grace(daysLeft: 14)) {
            #expect(PiruClub.isOpen)
            #expect(!PiruClub.isPaidMember)
        }
        PiruClub.$testingStanding.withValue(.member) {
            #expect(PiruClub.isOpen)
            #expect(PiruClub.isPaidMember)
        }
        PiruClub.$testingStanding.withValue(.open) {
            #expect(PiruClub.isOpen)
            #expect(!PiruClub.isPaidMember)
        }
    }

    @Test
    func `A subscription, Pro bought once, or Everything, forever is a membership; a skin is not`() {
        #expect(PiruClub.isMember(owning: [ClubProducts.monthly]))
        #expect(PiruClub.isMember(owning: [ClubProducts.annual]))
        #expect(PiruClub.isMember(owning: [ClubProducts.forever]))
        #expect(PiruClub.isMember(owning: [SkinProducts.everything]))
        #expect(!PiruClub.isMember(owning: [SkinProducts.skinPrefix + "tsuki"]))
        #expect(!PiruClub.isMember(owning: []))
    }

    // MARK: Questions

    @Test
    func `Chosen questions keep their order and pass over unknown ones`() {
        #expect(Diary.questions(in: "mood,focus,telepathy") == [.focus, .mood])
        #expect(Diary.questions(in: Diary.questionsDefault) == DiaryQuestion.asked)
        #expect(Diary.questions(in: "").isEmpty)
    }

    // MARK: Focus

    @Test
    func `The timer runs by the clock and forgets a session long over`() throws {
        let suite = "DiaryTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Date.now.addingTimeInterval(-60), forKey: "focusEndsAt")
        #expect(FocusTimer(defaults: defaults).endsAt == nil)
        defaults.set(Date.now.addingTimeInterval(600), forKey: "focusEndsAt")
        defaults.set(15, forKey: "focusMinutes")
        let timer = FocusTimer(defaults: defaults)
        #expect(timer.endsAt != nil)
        #expect(abs(timer.progress(at: .now) - 1.0 / 3) < 0.01)
    }

    @Test
    func `The page to bring is one sheet, and leaves names out when asked`() throws {
        let keys = Diary.recentKeys(28)
        let review = DiaryReview(
            now: Array(keys.suffix(14)), before: Array(keys.prefix(14)),
            days: keys.enumerated().map { DiaryReview.Day(key: $1, answers: [.focus: $0 < 14 ? 2 : 4, .mood: 3], note: $0 == 20 ? "Slept badly" : "") },
            routine: keys.suffix(10).map { ($0, .logged) },
            doses: keys.enumerated().map { DiaryReview.Dose(substance: "Methylphenidate", amount: $0 < 18 ? 36 : 54, unit: "mg", key: $1) },
        )
        let visit = Appointment(date: .now, who: "Dr. Example", questions: ["Afternoons are still harder. What else should we track?"])
        var options = AppointmentPageOptions()
        func text() throws -> String {
            let page = AppointmentPage(appointment: AppointmentPage.Visit(visit), since: nil, review: review, options: options)
            let url = try #require(page.pdf())
            let document = try #require(PDFDocument(url: url))
            #expect(document.pageCount == 1)
            return document.string ?? ""
        }
        #expect(try text().contains("Methylphenidate"))
        options.names = false
        let bare = try text()
        #expect(!bare.contains("Methylphenidate"))
        #expect(bare.contains("Afternoons"))
    }

    #if os(iOS)
        @Test
        func `Every icon in the picker has a picture`() {
            for icon in PiruAppIcon.allCases {
                #expect(PlatformImage(named: icon.previewName) != nil, "\(icon)")
            }
        }
    #endif

    @Test
    func `Piru in the Journal toolbar defaults to off`() {
        #expect(!DefaultsKey<Bool>.piruInJournal.defaultValue)
    }

    @Test
    func `Widget picture stamp ignores earned and saved sets and tracks worn outfit and scenery`() throws {
        var first = Outfit.first
        var withEarned = first
        withEarned.earned.insert("crown")
        #expect(MascotWidgetPictures.stamp(for: first) == MascotWidgetPictures.stamp(for: withEarned))

        first.scenery = MascotScenery.stars.rawValue
        PiruClub.$testingHasEverything.withValue(true) {
            #expect(MascotWidgetPictures.stamp(for: first) != MascotWidgetPictures.stamp(for: withEarned))
        }
        // A scene that comes with Everything, Forever is drawn plain for anyone
        // without it, subscribers included, so the pictures on disk are still current.
        PiruClub.$testingHasEverything.withValue(false) {
            PiruClub.$testingStanding.withValue(.member) {
                #expect(MascotWidgetPictures.stamp(for: first) == MascotWidgetPictures.stamp(for: withEarned))
            }
        }

        let suite = "DiaryTests.widgetStamp.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(MascotWidgetPictures.needsWrite(for: first, in: defaults))
    }
}

/// Two stretches of days beside each other, and nothing claimed about why.
struct DiaryReviewTests {
    private let now = (15 ... 21).map { "2026-12-\($0)" }
    private let before = (10 ... 14).map { "2026-12-\($0)" } + ["2026-12-08", "2026-12-09"]

    private func review(focus: [String: Int], doses: [DiaryReview.Dose] = [], routine: [(key: String, state: RoutineOccurrence.State)] = []) -> DiaryReview {
        DiaryReview(
            now: now, before: before.sorted(),
            days: focus.map { DiaryReview.Day(key: $0.key, answers: [.focus: $0.value], note: "") }, routine: routine, doses: doses,
        )
    }

    private func answers(_ keys: some Sequence<String>, _ value: Int) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: keys.map { ($0, value) })
    }

    @Test
    func `A step of the scale is a change, less is not`() {
        let higher = review(focus: answers(before, 2).merging(answers(now, 3)) { a, _ in a })
        #expect(higher.rows.first?.change == .higher)
        let same = review(focus: answers(before, 3).merging(answers(now, 3)) { a, _ in a })
        #expect(same.rows.first?.change == .same)
        let lower = review(focus: answers(before, 4).merging(answers(now, 2)) { a, _ in a })
        #expect(lower.rows.first?.change == .lower)
    }

    @Test
    func `Three days are not enough to call it anything`() {
        let few = review(focus: answers(before, 1).merging(answers(now.prefix(3), 5)) { a, _ in a })
        #expect(few.rows.first?.change == .tooFew)
    }

    @Test
    func `A question nobody answered is not on the page`() {
        #expect(review(focus: answers(now, 3)).rows.map(\.question) == [.focus])
        #expect(review(focus: [:]).rows.isEmpty)
    }

    @Test
    func `A new dose is a change once it holds, and one odd day is not`() {
        func dose(_ key: String, _ amount: Double) -> DiaryReview.Dose {
            DiaryReview.Dose(substance: "Methylphenidate", amount: amount, unit: "mg", key: key)
        }
        let odd = [dose("2026-12-10", 36), dose("2026-12-11", 54), dose("2026-12-12", 36), dose("2026-12-13", 36)]
        #expect(review(focus: [:], doses: odd).doseChanges.isEmpty)
        let moved = [dose("2026-12-10", 36), dose("2026-12-15", 54), dose("2026-12-16", 54)]
        let change = review(focus: [:], doses: moved).doseChanges.first
        #expect(change?.key == "2026-12-15")
        #expect(change?.from == "36 mg")
        #expect(change?.to == "54 mg")
    }

    @Test
    func `The routine is counted, missed doses like any other`() {
        let counted = review(focus: [:], routine: [
            (now[0], .logged), (now[1], .missed), (now[2], .skipped), (now[3], .pending), (before[0], .logged), ("2025-01-01", .logged),
        ])
        #expect(counted.routineNow == DiaryReview.Routine(taken: 1, skipped: 1, missed: 1))
        #expect(counted.routineBefore == DiaryReview.Routine(taken: 1, skipped: 0, missed: 0))
    }

    @Test
    func `The two spans meet and do not overlap`() {
        let spans = DiaryReview.spans(days: 7)
        #expect(spans.now.count == 7)
        #expect(spans.before.count == 7)
        #expect(Set(spans.now).isDisjoint(with: spans.before))
        #expect(spans.now.last == Diary.dayKey())
    }
}
