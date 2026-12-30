import Foundation
import Testing
@testable import Piru

/// What the public link screens say and offer: how long a link has left, what each lifetime
/// asks the server for, how a failure reads, and when the offline link and the line to
/// Settings appear.
@Suite("Public links: what the screens say and offer")
struct PublicLinkRulesTests {
    private static let now = Date(timeIntervalSince1970: 1_766_696_400)
    private static let hour: TimeInterval = 3_600
    private static let ownServer = PublicShareServer(host: RelayHost(canonicalizing: "shares.example.org")!)

    // MARK: Expiry

    @Test
    func `A link with no end stays while viewed`() {
        #expect(PublicLinkExpiry.of(expiresAt: nil, now: Self.now) == .whileViewed)
    }

    @Test
    func `Days left round down, so a fresh 30-day link reads 29 days`() {
        let end = Self.now.addingTimeInterval(30 * 24 * Self.hour - 60)
        #expect(PublicLinkExpiry.of(expiresAt: end, now: Self.now) == .days(29))
        #expect(PublicLinkExpiry.of(expiresAt: Self.now.addingTimeInterval(24 * Self.hour), now: Self.now) == .days(1))
    }

    @Test
    func `Under a day reads in hours, under an hour as within the hour`() {
        #expect(PublicLinkExpiry.of(expiresAt: Self.now.addingTimeInterval(23 * Self.hour + 59 * 60), now: Self.now) == .hours(23))
        #expect(PublicLinkExpiry.of(expiresAt: Self.now.addingTimeInterval(Self.hour), now: Self.now) == .hours(1))
        #expect(PublicLinkExpiry.of(expiresAt: Self.now.addingTimeInterval(59 * 60), now: Self.now) == .underAnHour)
    }

    @Test
    func `A link whose end has come reads as ended`() {
        #expect(PublicLinkExpiry.of(expiresAt: Self.now, now: Self.now) == .ended)
        #expect(PublicLinkExpiry.of(expiresAt: Self.now.addingTimeInterval(-Self.hour), now: Self.now) == .ended)
    }

    // MARK: Lifetime

    @Test
    func `Each lifetime asks the server for its own length`() {
        #expect(PublicLinkLifetime.untilIdle.lifetime == .untilIdle)
        #expect(PublicLinkLifetime.day.lifetime == .seconds(86_400))
        #expect(PublicLinkLifetime.week.lifetime == .seconds(604_800))
        #expect(PublicLinkLifetime.month.lifetime == .seconds(2_592_000))
    }

    // MARK: Failures

    @Test
    func `Every server failure reads as its own problem`() {
        let cases: [(PublicShareError, PublicLinkProblem)] = [
            (.gone, .linkGone),
            (.unauthorized, .unauthorized),
            (.tooLarge, .serverTakesLess),
            (.idTaken, .noFreeID),
            (.proofOfWork, .needsNewerPiru),
            (.notShareServer, .notShareServer),
            (.certificate, .certificate),
            (.noAnswer, .unreachable),
            (.refused(status: 418), .refused(status: 418)),
        ]
        for (error, problem) in cases {
            #expect(PublicLinkProblem(PublicShareFailure.server(error)) == problem)
        }
    }

    @Test
    func `A wait the server asks for reads in whole minutes, rounded up`() {
        #expect(PublicLinkProblem(PublicShareFailure.server(.rateLimited(retryAfterSeconds: 61))) == .rateLimited(minutes: 2))
        #expect(PublicLinkProblem(PublicShareFailure.server(.rateLimited(retryAfterSeconds: 0))) == .rateLimited(minutes: 1))
        #expect(PublicLinkProblem(PublicShareFailure.server(.rateLimited(retryAfterSeconds: nil))) == .rateLimited(minutes: nil))
        #expect(PublicLinkProblem(PublicShareFailure.server(.unavailable(retryAfterSeconds: 3_600))) == .serverBusy(minutes: 60))
    }

    @Test
    func `No share server reads differently for an own relay and a lost address`() {
        #expect(PublicLinkProblem(PublicShareFailure.noServer(.unnamed)) == .noShareServer)
        #expect(PublicLinkProblem(PublicShareFailure.noServer(.unknown)) == .serverAddressUnknown)
    }

    @Test
    func `The service's own failures each read as a problem`() {
        #expect(PublicLinkProblem(PublicShareFailure.notOffered) == .notOffered)
        #expect(PublicLinkProblem(PublicShareFailure.nothingToPublish) == .nothingToPublish)
        #expect(PublicLinkProblem(PublicShareFailure.busy) == .busy)
        #expect(PublicLinkProblem(PublicShareFailure.linkGone) == .linkGone)
        #expect(PublicLinkProblem(PublicShareFailure.storage) == .notSaved)
    }

    @Test
    func `A session too long for a link names the first option whose removal fits it`() {
        let detail = PublicShareTooLarge(bytesOver: 900, savings: [
            .init(option: .notes, bytes: 800, fits: false),
            .init(option: .backgroundMeds, bytes: 600, fits: true),
            .init(option: .heartRate, bytes: 950, fits: true),
        ])
        #expect(PublicLinkProblem(PublicShareFailure.tooLarge(detail)) == .tooLarge(fitsWithout: .backgroundMeds))
        let hopeless = PublicShareTooLarge(bytesOver: 9_000, savings: [.init(option: .notes, bytes: 800, fits: false)])
        #expect(PublicLinkProblem(PublicShareFailure.tooLarge(hopeless)) == .tooLarge(fitsWithout: nil))
    }

    @Test
    func `A cancellation is no problem, and an unknown error is a generic one`() {
        struct Other: Error {}
        #expect(PublicLinkProblem(CancellationError() as any Error) == nil)
        #expect(PublicLinkProblem(Other() as any Error) == .unexpected)
        #expect(PublicLinkProblem(PublicShareFailure.busy as any Error) == .busy)
    }

    // MARK: Offer

    @Test
    func `Piru's server offers Create Link and nothing else while all is well`() {
        let offer = PublicLinkOffer.make(resolution: .server(.piru), problem: nil, offlineLinkFits: true)
        #expect(offer == PublicLinkOffer(canCreate: true, offersOfflineLink: false, pointsToSettings: false))
    }

    @Test
    func `An own relay with no share server offers the offline link and Settings`() {
        let offer = PublicLinkOffer.make(resolution: .unnamed, problem: nil, offlineLinkFits: true)
        #expect(offer == PublicLinkOffer(canCreate: false, offersOfflineLink: true, pointsToSettings: true))
    }

    @Test
    func `The offline link is offered only when the session fits one`() {
        let offer = PublicLinkOffer.make(resolution: .unnamed, problem: nil, offlineLinkFits: false)
        #expect(!offer.offersOfflineLink)
        #expect(offer.pointsToSettings)
    }

    @Test
    func `A device that lost its server address offers no link, only Settings`() {
        let offer = PublicLinkOffer.make(resolution: .unknown, problem: nil, offlineLinkFits: true)
        #expect(offer == PublicLinkOffer(canCreate: false, offersOfflineLink: false, pointsToSettings: true))
    }

    @Test
    func `A failed publish to Piru's server offers the offline link, and Settings has nothing to change`() {
        let offer = PublicLinkOffer.make(resolution: .server(.piru), problem: .unreachable, offlineLinkFits: true)
        #expect(offer == PublicLinkOffer(canCreate: true, offersOfflineLink: true, pointsToSettings: false))
    }

    @Test
    func `A failed publish to an own share server also points to Settings`() {
        let offer = PublicLinkOffer.make(resolution: .server(Self.ownServer), problem: .certificate, offlineLinkFits: true)
        #expect(offer == PublicLinkOffer(canCreate: true, offersOfflineLink: true, pointsToSettings: true))
    }

    @Test
    func `A problem with the session itself offers no way around it`() {
        for problem: PublicLinkProblem in [.nothingToPublish, .tooLarge(fitsWithout: .notes), .busy, .notOffered] {
            let offer = PublicLinkOffer.make(resolution: .server(Self.ownServer), problem: problem, offlineLinkFits: true)
            #expect(!offer.offersOfflineLink)
            #expect(!offer.pointsToSettings)
        }
    }
}
