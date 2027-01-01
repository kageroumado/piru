import Foundation
import SwiftData

/// Something a new build has to tell the people already using the app: a
/// change that needs a decision, a migration, what's new. The App Store has no
/// TestFlight-style "what to test" sheet and its release notes go unread, so
/// the app says it itself — once, at launch, through ``LaunchSheetModifier``,
/// or once a day for a notice that ``repeatsDaily``.
///
/// To add one: a case, its ``introducedInBuild``, its ``isEligible(in:)`` rule,
/// and a page in ``UpdateNoticeView``. Declaration order is priority.
enum UpdateNotice: String, CaseIterable, Identifiable {
    /// Substance colors follow class; existing colors can move or stay.
    case classColors
    /// A TestFlight build: Piru is on the App Store, updates come mainly
    /// through it, and TestFlight skins stay in TestFlight. Shown every day the
    /// app is opened until the person moves.
    case appStoreRelease
    /// An App Store install that replaced a TestFlight one, which left its
    /// skins behind.
    case testFlightSkins
    /// A TestFlight build, which sells no skins, took off the paid skins an
    /// earlier one had.
    case skinsLeftTestFlight
    /// Piru Pro launch gift for existing pre-1.20 users: 30 days of Piru Pro
    /// and permanent access to the Founder app icon.
    case piruProLaunch
    /// The 30-day gift ran out without a purchase: what stays, and what Pro held.
    case piruProGiftEnded

    var id: String { rawValue }

    /// The first build carrying the change. An install that began at or after
    /// it has nothing to be told. `nil` for a notice about which app this is,
    /// which every install is owed however new.
    var introducedInBuild: Int? {
        switch self {
        case .appStoreRelease, .testFlightSkins, .skinsLeftTestFlight: nil
        case .classColors: 53
        case .piruProLaunch, .piruProGiftEnded: PiruClub.proLaunchBuild
        }
    }

    @MainActor
    func isEligible(in context: ModelContext) -> Bool {
        switch self {
        case .classColors: SubstanceColorStore.legacyRowCount(in: context) > 0
        case .appStoreRelease: SkinShop.shared.handover.channel == .testFlight
        case .testFlightSkins: SkinShop.shared.handover.channel == .appStore && !SkinShop.shared.handover.stranded.isEmpty
        case .skinsLeftTestFlight: SkinShop.shared.handover.channel == .testFlight && !SkinShop.shared.handover.stranded.isEmpty
        case .piruProLaunch:
            #if os(Android)
                false
            #else
                !DemoJournal.shared.isShowing && PiruClub.isPreProInstall && !PiruClub.isPaidMember
            #endif
        case .piruProGiftEnded:
            #if os(Android)
                false
            #else
                !DemoJournal.shared.isShowing && PiruClub.isPreProInstall && PiruClub.giftHasEnded
            #endif
        }
    }

    /// A gift notice is owed by the App Store receipt as well as the install record: a
    /// reinstall on 1.20 starts a new record and still predates Piru Pro.
    private var isAboutTheGift: Bool {
        self == .piruProLaunch || self == .piruProGiftEnded
    }

    /// Whether the notice comes back on the first open of each day for as long
    /// as it is eligible, instead of once.
    var repeatsDaily: Bool {
        self == .appStoreRelease
    }

    // MARK: - Bookkeeping

    /// Seen at all for a one-time notice; seen today for one that repeats daily.
    var hasBeenSeen: Bool {
        guard repeatsDaily else { return Defaults[.updateNoticeSeen(rawValue)] }
        guard let lastSeen = Defaults[.updateNoticeLastSeen(rawValue)] else { return false }
        return Calendar.current.isDateInToday(lastSeen)
    }

    func markSeen() {
        if repeatsDaily {
            Defaults[.updateNoticeLastSeen(rawValue)] = Date.now
        } else {
            Defaults[.updateNoticeSeen(rawValue)] = true
        }
    }

    /// The first notice this install is owed, in declaration order.
    @MainActor
    static func next(in context: ModelContext) -> UpdateNotice? {
        let firstBuild = InstallRecord.firstBuild
        return allCases.first { notice in
            let isNewToInstall: Bool = if let introduced = notice.introducedInBuild {
                firstBuild < introduced || (notice.isAboutTheGift && PiruClub.isPreProAppTransaction)
            } else {
                true
            }
            return !notice.hasBeenSeen && isNewToInstall && notice.isEligible(in: context)
        }
    }

    /// The daily notice owed today, for an app brought back to the front
    /// after the launch has had its turn.
    @MainActor
    static func nextDaily(in context: ModelContext) -> UpdateNotice? {
        allCases.first { $0.repeatsDaily && !$0.hasBeenSeen && $0.isEligible(in: context) }
    }
}

/// The build this install first ran, so a fresh install is never walked
/// through changes to an app it has only just met.
enum InstallRecord {
    /// Records the first build when none is on file. An install that has
    /// already finished onboarding predates the record and counts as build 0.
    /// A fresh install also starts with ``freshInstallSettings``, and with
    /// device backups that carry its settings and no journal
    /// (``DeviceBackups/startFreshInstall()``).
    static func recordIfNeeded(hasCompletedOnboarding: Bool) {
        guard !Defaults.contains(.installFirstBuild) else { return }
        let current = max(Int(LaunchCacheInputs.appBuild) ?? 0, PiruClub.proLaunchBuild)
        Defaults[.installFirstBuild] = hasCompletedOnboarding ? 0 : current
        guard !hasCompletedOnboarding else { return }
        for (setting, value) in freshInstallSettings where !Defaults.contains(setting) {
            Defaults[setting] = value
        }
        BackupManager.shared.deviceBackups.startFreshInstall()
    }

    /// Settings whose starting value differs between a fresh install and an
    /// existing one. The code's fallback for each key stays the value existing
    /// installs have always had, so an install that never chose keeps its
    /// behavior, and a choice the user made is never overwritten.
    ///
    /// - `liveActivityEnabled`: Automatic Live Activity starts on.
    private static let freshInstallSettings: [(DefaultsKey<Bool>, Bool)] = [
        (.liveActivityEnabled, true),
    ]

    static var firstBuild: Int {
        Defaults[.installFirstBuild]
    }
}
