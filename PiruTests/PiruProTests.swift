import Foundation
import SwiftData
import Testing
@testable import Piru

/// Verifies Piru Pro billing switches, pre-1.20 grace & Founder detection,
/// StoreKit catalog alignment, personalization split, paywall placements,
/// What Changed? first-week free comparison, and hosted link gating.
@MainActor
@Suite("Piru Pro")
struct PiruProTests {
    private func freshDefaults() -> (UserDefaults, String) {
        let name = "test.pirupro.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    // MARK: - Billing Switches & StoreKit Catalog

    @Test
    func `Billing switches are enabled and preserve live ASC subscription identifiers`() throws {
        #expect(PiruClub.isOnSale)
        #expect(EffectInsightsEntitlement.enforcesGate)
        #expect(ClubProducts.monthly == "\(AppIdentity.bundleID).club.monthly")
        #expect(ClubProducts.annual == "\(AppIdentity.bundleID).club.annual")
        #expect(ClubProducts.forever == "\(AppIdentity.bundleID).pro.forever")
        #expect(ClubProducts.all == [ClubProducts.annual, ClubProducts.monthly, ClubProducts.forever])

        struct Catalog: Decodable {
            struct Product: Decodable {
                let productID: String
                let displayPrice: String
                let familyShareable: Bool?
            }

            struct IntroOffer: Decodable {
                let paymentMode: String
                let subscriptionPeriod: String
            }

            struct Subscription: Decodable {
                let productID: String
                let displayPrice: String
                let introductoryOffer: IntroOffer?
            }

            struct Group: Decodable {
                let name: String
                let subscriptions: [Subscription]
            }

            let products: [Product]
            let subscriptionGroups: [Group]
        }

        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "StoreKit/Skins.storekit")
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))

        let forever = try #require(catalog.products.first { $0.productID == "glass.kagerou.piru.everything.forever" })
        #expect(forever.displayPrice == "79.99")
        #expect(forever.familyShareable == true)

        let group = try #require(catalog.subscriptionGroups.first { $0.name == "Piru Pro" })
        let annual = try #require(group.subscriptions.first { $0.productID == "glass.kagerou.piru.club.annual" })
        let monthly = try #require(group.subscriptions.first { $0.productID == "glass.kagerou.piru.club.monthly" })
        #expect(annual.introductoryOffer?.paymentMode == "free")
        #expect(annual.introductoryOffer?.subscriptionPeriod == "P2W")
        #expect(monthly.introductoryOffer == nil)
    }

    // MARK: - Pre-Pro Existing-User Detection

    @Test
    func `Pre-Pro version check handles iOS build integers and macOS dotted semver`() {
        // iOS CFBundleVersion format (v1.19 shipped as build 105; Pro starts at build 106)
        #expect(PiruClub.isPreProVersion("1"))
        #expect(PiruClub.isPreProVersion("53"))
        #expect(PiruClub.isPreProVersion("105"))
        #expect(!PiruClub.isPreProVersion("106"))
        #expect(!PiruClub.isPreProVersion("108"))
        #expect(!PiruClub.isPreProVersion("120"))

        // macOS CFBundleShortVersionString format (Pro starts at 1.20)
        #expect(PiruClub.isPreProVersion("1.0"))
        #expect(PiruClub.isPreProVersion("1.18"))
        #expect(PiruClub.isPreProVersion("1.19"))
        #expect(PiruClub.isPreProVersion("1.19.4"))
        #expect(PiruClub.isPreProVersion("0.9"))
        #expect(!PiruClub.isPreProVersion("1.20"))
        #expect(!PiruClub.isPreProVersion("1.20.0"))
        #expect(!PiruClub.isPreProVersion("1.21"))
        #expect(!PiruClub.isPreProVersion("2.0"))

        // Malformed or empty inputs never grant pre-Pro status
        #expect(!PiruClub.isPreProVersion(nil))
        #expect(!PiruClub.isPreProVersion(""))
        #expect(!PiruClub.isPreProVersion("   "))
        #expect(!PiruClub.isPreProVersion("0"))
        #expect(!PiruClub.isPreProVersion("-5"))
        #expect(!PiruClub.isPreProVersion("abc"))
        #expect(!PiruClub.isPreProVersion("1.beta"))
    }

    @Test
    func `Pre-Pro install detection uses AppTransaction first and falls back to InstallRecord`() {
        // Verified AppTransaction takes precedence in both directions
        #expect(PiruClub.isPreProInstall(
            originalAppVersion: "105", firstBuild: 109, hasRecordedInstall: true, hasCompletedOnboarding: false,
        ))
        #expect(PiruClub.isPreProInstall(
            originalAppVersion: "1.19", firstBuild: 109, hasRecordedInstall: true, hasCompletedOnboarding: false,
        ))
        #expect(!PiruClub.isPreProInstall(
            originalAppVersion: "106", firstBuild: 100, hasRecordedInstall: true, hasCompletedOnboarding: true,
        ))
        #expect(!PiruClub.isPreProInstall(
            originalAppVersion: "1.20", firstBuild: 100, hasRecordedInstall: true, hasCompletedOnboarding: true,
        ))

        // Fallback when AppTransaction originalAppVersion is nil
        #expect(PiruClub.isPreProInstall(
            originalAppVersion: nil, firstBuild: 105, hasRecordedInstall: true, hasCompletedOnboarding: true,
        ))
        #expect(!PiruClub.isPreProInstall(
            originalAppVersion: nil, firstBuild: 106, hasRecordedInstall: true, hasCompletedOnboarding: false,
        ))
        #expect(!PiruClub.isPreProInstall(
            originalAppVersion: nil, firstBuild: 109, hasRecordedInstall: true, hasCompletedOnboarding: true,
        ))
        // Pre-InstallRecord install (recorded firstBuild = 0 with completed onboarding) vs brand-new unrecorded install
        #expect(PiruClub.isPreProInstall(
            originalAppVersion: nil, firstBuild: 0, hasRecordedInstall: true, hasCompletedOnboarding: true,
        ))
        #expect(!PiruClub.isPreProInstall(
            originalAppVersion: nil, firstBuild: 0, hasRecordedInstall: false, hasCompletedOnboarding: false,
        ))
    }

    // MARK: - 30-Day Automatic Grace & Permanent Founder Status

    @Test
    func `Pre-Pro grant anchors 30-day grace once and persists Founder permanently`() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        let launch1 = Date(timeIntervalSince1970: 1_800_000_000)
        PiruClub.syncPreProGrant(isPrePro: false, now: launch1, defaults: defaults)
        #expect(!defaults[.proIsFounder])
        #expect(defaults[.proGraceStartedAt] == nil)

        PiruClub.syncPreProGrant(isPrePro: true, now: launch1, defaults: defaults)
        #expect(defaults[.proIsFounder])
        #expect(defaults[.proGraceStartedAt] == launch1)

        // Later launches never reset the grace anchor
        let launch2 = launch1.addingTimeInterval(5 * 86_400)
        PiruClub.syncPreProGrant(isPrePro: true, now: launch2, defaults: defaults)
        #expect(defaults[.proGraceStartedAt] == launch1)

        // Grace countdown rounds up to whole remaining days and expires at 30 days
        #expect(PiruClub.graceDaysRemaining(startedAt: launch1, now: launch1) == 30)
        #expect(PiruClub.graceDaysRemaining(startedAt: launch1, now: launch1.addingTimeInterval(1)) == 30)
        #expect(PiruClub.graceDaysRemaining(startedAt: launch1, now: launch1.addingTimeInterval(10 * 86_400)) == 20)
        #expect(PiruClub.graceDaysRemaining(startedAt: launch1, now: launch1.addingTimeInterval(29.5 * 86_400)) == 1)
        #expect(PiruClub.graceDaysRemaining(startedAt: launch1, now: launch1.addingTimeInterval(30 * 86_400)) == nil)
        #expect(PiruClub.graceDaysRemaining(startedAt: launch1, now: launch1.addingTimeInterval(45 * 86_400)) == nil)

        // Founder flag remains persisted after grace expires
        #expect(defaults[.proIsFounder])
    }

    // MARK: - Exclusive Founder Icon

    @Test
    func `Founder icon appears only for Founders and remains selectable after grace expires`() {
        #expect(!PiruAppIcon.visibleCases(isFounder: false, hasEverything: true).contains(.founder))
        #expect(!PiruAppIcon.founder.isUnlocked(isProOpen: true, hasEverything: true, isFounder: false))
        #expect(PiruAppIcon.visibleCases(isFounder: true, hasEverything: false).contains(.founder))
        #expect(PiruAppIcon.founder.isUnlocked(isProOpen: false, hasEverything: false, isFounder: true))
    }

    /// At most five icons in front of anyone: Original, Pro's two, Founder, and a season's.
    @Test
    func `Pro opens two icons and Everything, Forever keeps the rest`() {
        #expect(PiruAppIcon.visibleCases(isFounder: false, hasEverything: false) == [.piru, .midnight, .snow])
        #expect(PiruAppIcon.visibleCases(isFounder: true, hasEverything: true) == PiruAppIcon.allCases)
        #expect(PiruAppIcon.piru.isUnlocked(isProOpen: false, hasEverything: false, isFounder: false))
        #expect(!PiruAppIcon.midnight.isUnlocked(isProOpen: false, hasEverything: false, isFounder: true))
        #expect(PiruAppIcon.midnight.isUnlocked(isProOpen: true, hasEverything: false, isFounder: false))
        #expect(!PiruAppIcon.coral.isUnlocked(isProOpen: true, hasEverything: false, isFounder: true))
        #expect(PiruAppIcon.coral.isUnlocked(isProOpen: false, hasEverything: true, isFounder: false))
        #expect(PiruAppIcon(iconName: "Piru-snow") == .snow)
    }

    // MARK: - Everything, Forever

    @Test
    func `Pro opens its own scenes and no scene of a collection off sale`() {
        var outfit = Outfit(pieces: [])
        outfit.scenery = MascotScenery.stars.rawValue
        PiruClub.$testingStanding.withValue(.member) {
            PiruClub.$testingHasEverything.withValue(false) {
                #expect(PiruClub.isOpen)
                #expect(outfit.background == .plain)
                outfit.scenery = MascotScenery.rain.rawValue
                #expect(outfit.background == .rain)
                outfit.scenery = MascotScenery.stars.rawValue
            }
            PiruClub.$testingHasEverything.withValue(true) {
                #expect(outfit.background == .stars)
            }
        }
        let open = WardrobeAccess(track: DiaryTrack(pages: 0, earned: []), isProOpen: false, hasEverything: false)
        #expect(MascotScenery.allCases.filter(open.opens) == [.plain, .window])
        #expect(MascotScenery.allCases.filter(open.shows) == [.plain, .window, .rain, .library])
    }

    // MARK: - First Automatic Offer

    @Test
    func `The one automatic Pro sheet waits for a visitor's first compared week, and shows once`() {
        func owes(
            _ standing: PiruClub.Standing, shown: Bool = false, compared: Bool = true, demo: Bool = false, tour: Bool = false,
        ) -> Bool {
            DiaryReviewAccess.owesFirstOffer(
                standing: standing, alreadyShown: shown, hasComparison: compared, isDemo: demo, isScreenshotTour: tour,
            )
        }
        #expect(owes(.visitor))
        #expect(!owes(.visitor, compared: false))
        #expect(!owes(.visitor, shown: true))
        #expect(!owes(.visitor, demo: true))
        #expect(!owes(.visitor, tour: true))
        #expect(!owes(.member))
        #expect(!owes(.grace(daysLeft: 30)))
        #expect(!owes(.open))
    }

    @Test
    func `The gift has ended only once its 30 days are over and nothing was bought`() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let day: TimeInterval = 86_400
        #expect(!PiruClub.giftHasEnded(startedAt: nil, isPaidMember: false, now: start))
        #expect(!PiruClub.giftHasEnded(startedAt: start, isPaidMember: false, now: start + 29 * day))
        #expect(PiruClub.giftHasEnded(startedAt: start, isPaidMember: false, now: start + 30 * day))
        #expect(!PiruClub.giftHasEnded(startedAt: start, isPaidMember: true, now: start + 31 * day))
    }

    // MARK: - Update Notice

    @Test
    func `Piru Pro launch update notice targets pre-Pro builds and skips paid members`() throws {
        #expect(UpdateNotice.piruProLaunch.introducedInBuild == PiruClub.proLaunchBuild)

        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        PiruClub.$testingStanding.withValue(.member) {
            #expect(!UpdateNotice.piruProLaunch.isEligible(in: container.mainContext))
        }
    }

    // MARK: - What Changed? First Comparison Free

    @Test
    func `What Changed allows the first populated week free and gates later weeks and multi-week ranges`() {
        let week1 = "2026-W53"
        let week2 = "2027-W01"

        // Unrecorded first week or revisit during the same week → unlocked for visitors
        #expect(DiaryReviewAccess.allowsComparison(
            range: .week, isClubOpen: false, recordedFirstWeekKey: nil, currentWeekKey: week1,
        ))
        #expect(DiaryReviewAccess.allowsComparison(
            range: .week, isClubOpen: false, recordedFirstWeekKey: week1, currentWeekKey: week1,
        ))

        // Later week → locked for visitors, unlocked for Pro
        #expect(!DiaryReviewAccess.allowsComparison(
            range: .week, isClubOpen: false, recordedFirstWeekKey: week1, currentWeekKey: week2,
        ))
        #expect(DiaryReviewAccess.allowsComparison(
            range: .week, isClubOpen: true, recordedFirstWeekKey: week1, currentWeekKey: week2,
        ))

        // 4 Weeks and Since Appointment always require Pro
        for gatedRange in [DiaryReviewRange.month, .appointment] {
            #expect(!DiaryReviewAccess.allowsComparison(
                range: gatedRange, isClubOpen: false, recordedFirstWeekKey: nil, currentWeekKey: week1,
            ))
            #expect(DiaryReviewAccess.allowsComparison(
                range: gatedRange, isClubOpen: true, recordedFirstWeekKey: week1, currentWeekKey: week2,
            ))
        }

        // Populated comparison detection requires ratings in both stretches
        let nowKeys = ["2026-12-25", "2026-12-26", "2026-12-27"]
        let beforeKeys = ["2026-12-18", "2026-12-19", "2026-12-20"]
        let onlyNow = DiaryReview(
            now: nowKeys, before: beforeKeys,
            days: [DiaryReview.Day(key: "2026-12-25", answers: [.mood: 4], note: "")],
            routine: [], doses: [],
        )
        #expect(!DiaryReviewAccess.hasPopulatedComparison(onlyNow))

        let bothSides = DiaryReview(
            now: nowKeys, before: beforeKeys,
            days: [
                DiaryReview.Day(key: "2026-12-19", answers: [.mood: 3], note: ""),
                DiaryReview.Day(key: "2026-12-26", answers: [.mood: 4], note: ""),
            ],
            routine: [], doses: [],
        )
        #expect(DiaryReviewAccess.hasPopulatedComparison(bothSides))
    }

    // MARK: - Hosted Public Web Link Gate

    @Test
    func `Hosted Piru links require Piru Pro while custom relays and offline links stay free`() throws {
        let hosted = PublicShareHost.Resolution.server(.piru)
        #expect(hosted.isHostedByPiru)
        #expect(hosted.requiresPro(isClubOpen: false))
        #expect(!hosted.requiresPro(isClubOpen: true))

        let custom = try PublicShareHost.Resolution.server(PublicShareHost.parse("https://share.example.com").get())
        #expect(!custom.isHostedByPiru)
        #expect(!custom.requiresPro(isClubOpen: false))
        #expect(!custom.requiresPro(isClubOpen: true))

        #expect(!PublicShareHost.Resolution.unnamed.isHostedByPiru)
        #expect(!PublicShareHost.Resolution.unnamed.requiresPro(isClubOpen: false))
        #expect(!PublicShareHost.Resolution.unknown.requiresPro(isClubOpen: false))
    }
}
