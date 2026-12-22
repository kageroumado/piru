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
    /// The successor: the journal came over from the legacy app.
    case journalArrived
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

    var id: String { rawValue }

    /// The first build carrying the change. An install that began at or after
    /// it has nothing to be told. `nil` for a notice about which app this is,
    /// which every install is owed however new.
    var introducedInBuild: Int? {
        switch self {
        case .journalArrived, .appStoreRelease, .testFlightSkins, .skinsLeftTestFlight: nil
        case .classColors: 53
        }
    }

    @MainActor
    func isEligible(in context: ModelContext) -> Bool {
        switch self {
        case .journalArrived: !AppIdentity.isLegacy && LegacyHandoff.importedJournalEntries > 0
        case .classColors: SubstanceColorStore.legacyRowCount(in: context) > 0
        case .appStoreRelease: SkinShop.shared.handover.channel == .testFlight
        case .testFlightSkins: SkinShop.shared.handover.channel == .appStore && !SkinShop.shared.handover.stranded.isEmpty
        case .skinsLeftTestFlight: SkinShop.shared.handover.channel == .testFlight && !SkinShop.shared.handover.stranded.isEmpty
        }
    }

    /// Whether the notice comes back on the first open of each day for as long
    /// as it is eligible, instead of once.
    var repeatsDaily: Bool {
        self == .appStoreRelease
    }

    // MARK: - Bookkeeping

    private var seenKey: String { "updateNotice.\(rawValue).seen" }
    private var lastSeenKey: String { "updateNotice.\(rawValue).lastSeen" }

    /// Seen at all for a one-time notice; seen today for one that repeats daily.
    var hasBeenSeen: Bool {
        let defaults = UserDefaults.standard
        guard repeatsDaily else { return defaults.bool(forKey: seenKey) }
        guard let lastSeen = defaults.object(forKey: lastSeenKey) as? Date else { return false }
        return Calendar.current.isDateInToday(lastSeen)
    }

    func markSeen() {
        if repeatsDaily {
            UserDefaults.standard.set(Date.now, forKey: lastSeenKey)
        } else {
            UserDefaults.standard.set(true, forKey: seenKey)
        }
    }

    /// The first notice this install is owed, in declaration order.
    @MainActor
    static func next(in context: ModelContext) -> UpdateNotice? {
        let firstBuild = InstallRecord.firstBuild
        return allCases.first { notice in
            let isNewToInstall = notice.introducedInBuild.map { firstBuild < $0 } ?? true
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
    private static let key = "install.firstBuild"

    /// Records the first build when none is on file. An install that has
    /// already finished onboarding predates the record and counts as build 0.
    /// A fresh install also starts with ``freshInstallSettings``, and with
    /// device backups that carry its settings and no journal
    /// (``BackupManager/startFreshInstall()``).
    static func recordIfNeeded(hasCompletedOnboarding: Bool) {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: key) == nil else { return }
        let current = Int(LaunchCacheInputs.appBuild) ?? 0
        defaults.set(hasCompletedOnboarding ? 0 : current, forKey: key)
        guard !hasCompletedOnboarding else { return }
        for (setting, value) in freshInstallSettings where defaults.object(forKey: setting) == nil {
            defaults.set(value, forKey: setting)
        }
        BackupManager.shared.startFreshInstall()
    }

    /// Settings whose starting value differs between a fresh install and an
    /// existing one. The code's fallback for each key stays the value existing
    /// installs have always had, so an install that never chose keeps its
    /// behavior, and a choice the user made is never overwritten.
    ///
    /// - `liveActivityEnabled`: Automatic Live Activity starts on.
    private static let freshInstallSettings: [String: Bool] = [
        "liveActivityEnabled": true,
    ]

    static var firstBuild: Int {
        UserDefaults.standard.integer(forKey: key)
    }
}
