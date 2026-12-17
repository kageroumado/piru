import CoreLocation
import Foundation
import Testing
@testable import Piru

/// The parts of "sessions together" that need no journal: the distance the Journal's question
/// weighs places by, the answers of No it keeps, and what the With chip hands to a log.
@Suite("Sessions together — distance, answers, the With chip")
@MainActor
struct SessionsTogetherTests {
    private func place(_ latitude: Double, _ longitude: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "piru.tests.together.\(UUID().uuidString)"))
    }

    // MARK: - Distance

    @Test
    func `A place is no distance from itself`() {
        #expect(TogetherQuestion.meters(from: place(48.8566, 2.3522), to: place(48.8566, 2.3522)) == 0)
    }

    @Test
    func `Paris to Lyon is about 392 km either way`() {
        let paris = place(48.8566, 2.3522), lyon = place(45.7640, 4.8357)
        let there = TogetherQuestion.meters(from: paris, to: lyon)
        #expect(abs(there - 392_000) < 3000)
        #expect(abs(there - TogetherQuestion.meters(from: lyon, to: paris)) < 0.001)
    }

    /// Two places a kilometer apart across the date line are near: the longitudes differ by 360°
    /// less a hundredth, and the haversine's sine of half the difference is what keeps it short.
    @Test
    func `Places either side of the date line are near`() {
        let meters = TogetherQuestion.meters(from: place(0, 179.995), to: place(0, -179.995))
        #expect(abs(meters - 1112) < 5)
        #expect(meters <= TogetherQuestion.nearby)
    }

    @Test
    func `Every longitude at a pole is one place`() {
        #expect(TogetherQuestion.meters(from: place(90, 0), to: place(90, 180)) < 0.001)
    }

    /// Antipodes put the haversine's argument at 1, where rounding can carry it past and make
    /// the arcsine NaN; the clamp keeps it half the circumference.
    @Test
    func `Antipodes are half the circumference, never NaN`() {
        let meters = TogetherQuestion.meters(from: place(0, 0), to: place(0, 180))
        #expect(!meters.isNaN)
        #expect(abs(meters - .pi * 6_371_000) < 1)
    }

    /// 0.0179° of latitude is about 1990 m and 0.0181° about 2013 m: the line between near and
    /// apart sits at ``TogetherQuestion/nearby``.
    @Test
    func `The line between near and apart is two kilometers`() {
        let origin = place(48.8566, 2.3522)
        #expect(TogetherQuestion.meters(from: origin, to: place(48.8566 + 0.0179, 2.3522)) <= TogetherQuestion.nearby)
        #expect(TogetherQuestion.meters(from: origin, to: place(48.8566 + 0.0181, 2.3522)) > TogetherQuestion.nearby)
    }

    // MARK: - Answers of No

    @Test
    func `Answering No twice keeps one answer, the newest`() throws {
        let defaults = try defaults()
        let first = (session: UUID(), person: UUID())
        let second = (session: UUID(), person: UUID())
        TogetherQuestion.decline(session: first.session, person: first.person, defaults: defaults)
        TogetherQuestion.decline(session: second.session, person: second.person, defaults: defaults)
        TogetherQuestion.decline(session: first.session, person: first.person, defaults: defaults)

        let stored = try #require(defaults.stringArray(forKey: "togetherQuestionDeclined"))
        #expect(stored == [
            TogetherQuestion.key(session: second.session, person: second.person),
            TogetherQuestion.key(session: first.session, person: first.person),
        ])
    }

    /// The device keeps the 64 newest answers; the oldest go first, so the question can come back
    /// for a session long over, never for the one on screen.
    @Test
    func `Only the newest 64 answers of No are kept`() throws {
        let defaults = try defaults()
        let person = UUID()
        let sessions = (0 ..< 70).map { _ in UUID() }
        for session in sessions {
            TogetherQuestion.decline(session: session, person: person, defaults: defaults)
        }
        let declined = TogetherQuestion.declined(defaults: defaults)
        #expect(declined.count == 64)
        #expect(!declined.contains(TogetherQuestion.key(session: sessions[5], person: person)))
        #expect(declined.contains(TogetherQuestion.key(session: sessions[6], person: person)))
        #expect(declined.contains(TogetherQuestion.key(session: sessions[69], person: person)))
    }

    @Test
    func `No about one person leaves the question about another`() throws {
        let defaults = try defaults()
        let session = UUID(), sam = UUID(), ely = UUID()
        TogetherQuestion.decline(session: session, person: sam, defaults: defaults)
        let declined = TogetherQuestion.declined(defaults: defaults)
        #expect(declined.contains(TogetherQuestion.key(session: session, person: sam)))
        #expect(!declined.contains(TogetherQuestion.key(session: session, person: ely)))
    }

    /// A split's later half inherits the answers of No about the session it came from, and only
    /// those.
    @Test
    func `Answers of No carry to the later half of a split`() throws {
        let defaults = try defaults()
        let old = UUID(), new = UUID(), other = UUID(), sam = UUID(), ely = UUID()
        TogetherQuestion.decline(session: old, person: sam, defaults: defaults)
        TogetherQuestion.decline(session: other, person: ely, defaults: defaults)

        TogetherQuestion.carryAnswers(from: old, to: new, defaults: defaults)
        let declined = TogetherQuestion.declined(defaults: defaults)
        #expect(declined.contains(TogetherQuestion.key(session: new, person: sam)))
        #expect(!declined.contains(TogetherQuestion.key(session: new, person: ely)))
        #expect(declined.count == 3)
    }

    @Test
    func `The question is on until switched off`() throws {
        let defaults = try defaults()
        #expect(TogetherQuestion.isEnabled(defaults))
        defaults.set(false, forKey: TogetherQuestion.enabledKey)
        #expect(!TogetherQuestion.isEnabled(defaults))
        defaults.set(true, forKey: TogetherQuestion.enabledKey)
        #expect(TogetherQuestion.isEnabled(defaults))
    }

    // MARK: - The With chip

    /// The log takes the people picked and the people already in the session; the pick lasts one
    /// log, and who is in the session is the session's, re-read when the time changes.
    @Test
    func `The With chip hands over the picked and the already marked, once`() {
        let tray = DoseTrayModel()
        let picked = UUID(), marked = UUID()
        tray.together = [picked]
        tray.inSession = [marked]

        #expect(tray.takeTogether() == [picked, marked])
        #expect(tray.together.isEmpty)
        #expect(tray.inSession == [marked])
        #expect(tray.takeTogether() == [marked])
    }

    @Test
    func `Nobody picked and nobody marked hands over nobody`() {
        #expect(DoseTrayModel().takeTogether().isEmpty)
    }
}
