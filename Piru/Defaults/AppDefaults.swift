import Foundation

// Every key only the app reads, with what it holds. A key the widgets, the Live Activity or
// the watch read lives in `Shared/Defaults/`. Never rename a shipped key: what was stored
// under the old name is lost. `.perProfile` keeps a key once per profile.

extension JournalGrouping: DefaultsValue {}
extension JournalGroupKey: DefaultsValue {}
extension TimelineBubbleStyle: DefaultsValue {}
extension TimelineCurveScale: DefaultsValue {}
extension InventorySort: DefaultsValue {}
extension MedAlarmSound: DefaultsValue {}
extension SkinGridLayout: DefaultsValue {}
extension BackupManager.PendingRestore: DefaultsValue {}
extension SyncCoordinator.Replacement: DefaultsValue {}
extension AppLockStore.LockDelay: ChoiceValue {}

// MARK: - Launch and prompts

nonisolated extension DefaultsKey {
    /// How many times the app has launched, which gates the Skins picker and the Discord
    /// invite.
    static var appLaunchCount: DefaultsKey<Int> {
        .init("appLaunchCount", default: 0)
    }

    /// Whether onboarding finished; tips and the profile-restore prompt wait for it.
    static var hasCompletedOnboarding: DefaultsKey<Bool> {
        .init("hasCompletedOnboarding", default: false)
    }

    /// The build number this install first ran, 0 for installs that predate the record;
    /// update notices older than the install are skipped.
    static var installFirstBuild: DefaultsKey<Int> {
        .init("install.firstBuild", default: 0)
    }

    /// Whether a one-time update notice has been shown.
    static func updateNoticeSeen(_ notice: String) -> DefaultsKey<Bool> {
        .init("updateNotice.\(notice).seen", default: false)
    }

    /// The last time a daily update notice was shown, so it returns once a day while
    /// eligible.
    static func updateNoticeLastSeen(_ notice: String) -> DefaultsKey<Date?> {
        .init("updateNotice.\(notice).lastSeen", default: nil)
    }

    /// Whether the Discord invite has been raised once.
    static var discordPromptShown: DefaultsKey<Bool> {
        .init("discordPromptShown", default: false)
    }

    /// Whether the person chose never to see the Discord invite again.
    static var discordPromptDismissedForever: DefaultsKey<Bool> {
        .init("discordPromptDismissedForever", default: false)
    }

    /// Whether this person has had the Skins picker in front of them, so the launch sheet
    /// raises it only once.
    static var skinsPickerSeen: DefaultsKey<Bool> {
        .init("skinsPickerSeen", default: false)
    }

    /// When the install first launched with the rating prompt in it, so the four-day wait
    /// counts from then.
    static var reviewPromptFirstSeen: DefaultsKey<Date?> {
        .init("reviewPrompt.firstSeen", default: nil)
    }

    /// When the system rating prompt was last requested, so the second ask waits a month.
    static var reviewPromptLastAsked: DefaultsKey<Date?> {
        .init("reviewPrompt.lastAsked", default: nil)
    }

    /// How many times the system rating prompt has been requested; it stops at two.
    static var reviewPromptAskCount: DefaultsKey<Int> {
        .init("reviewPrompt.askCount", default: 0)
    }

    /// Whether a one-time contextual tip was dismissed, one key per `ContextualTipKind`.
    static func contextualTipDismissed(_ kind: String) -> DefaultsKey<Bool> {
        .init("contextualTip.dismissed.\(kind)", default: false)
    }

    /// Whether the Tolerance tool has been opened once, which retires its tip.
    static var contextualTipVisitedTolerance: DefaultsKey<Bool> {
        .init("contextualTip.visitedTolerance", default: false)
    }

    /// Whether the session detail has already offered to turn on Apple Health heart data.
    static var didOfferSessionVitals: DefaultsKey<Bool> {
        .init("didOfferSessionVitals", default: false)
    }

    /// Permanent Founder grant for installs predating Piru Pro (1.20), unlocking the Founder app icon.
    static var proIsFounder: DefaultsKey<Bool> {
        .init("pro.isFounder", default: false)
    }

    /// When a pre-Pro existing install started its automatic 30-day Piru Pro gift window.
    static var proGraceStartedAt: DefaultsKey<Date?> {
        .init("pro.graceStartedAt", default: nil)
    }

    /// Whether the Piru Pro offer has already been shown after leaving the first-run demo journal.
    static var proDemoOfferShown: DefaultsKey<Bool> {
        .init("pro.demoOfferShown", default: false)
    }

    /// Whether the one-time contextual Piru Pro offer has been shown in What Changed?.
    static var proContextualOfferShown: DefaultsKey<Bool> {
        .init("pro.contextualOfferShown", default: false)
    }

    /// ISO week key (e.g. "2026-W53") of the first populated free comparison in What Changed?.
    static var proFirstComparisonWeekKey: DefaultsKey<String?> {
        .init("pro.firstComparisonWeekKey", default: nil)
    }
}

// MARK: - Debug launch arguments

nonisolated extension DefaultsKey {
    /// `-piruShowTips YES` lets a debug build raise tips, launch sheets and the rating prompt.
    static var debugShowTips: DefaultsKey<Bool> {
        .init("piruShowTips", default: false)
    }

    /// `-piruShowUpdateNotice <notice>` raises that update notice whatever its eligibility.
    static var debugShowUpdateNotice: DefaultsKey<String?> {
        .init("piruShowUpdateNotice", default: nil)
    }

    /// `-piruShowSkinsPicker YES` raises the Skins picker whatever its eligibility.
    static var debugShowSkinsPicker: DefaultsKey<Bool> {
        .init("piruShowSkinsPicker", default: false)
    }

    /// `-piruSpreadsheetFile <path>`: an absolute path the spreadsheet import opens already
    /// read.
    static var debugSpreadsheetFile: DefaultsKey<String?> {
        .init("piruSpreadsheetFile", default: nil)
    }

    /// `-piruImportFile <path>`: a file `DemoData` imports into a wiped store at launch.
    static var debugImportFile: DefaultsKey<String?> {
        .init("piruImportFile", default: nil)
    }

    /// `-piruPersona <name>`: the demo persona `DemoData` seeds at launch.
    static var debugPersona: DefaultsKey<String?> {
        .init("piruPersona", default: nil)
    }

    /// `-piruNow <ISO date | HH:mm>` pins `DebugClock`'s present.
    static var debugNow: DefaultsKey<String?> {
        .init("piruNow", default: nil)
    }

    /// `-piruPerfFixture <fixture>`: the perf tour's seed fixture.
    static var debugPerfFixture: DefaultsKey<String?> {
        .init("piruPerfFixture", default: nil)
    }

    /// `-piruScanFixture <name>`: a canned box reading for the scanner.
    static var debugScanFixture: DefaultsKey<String?> {
        .init("piruScanFixture", default: nil)
    }
}

// MARK: - Navigation and layout

nonisolated extension DefaultsKey {
    /// The storage key of the tab last selected, restored at launch while that tab is still
    /// in the bar.
    static var selectedTab: DefaultsKey<String?> {
        .init("AppNavigator.selectedTab", default: nil)
    }

    /// The tab bar as an ordered list of tab storage keys; absent is `TabLayout.default`.
    static var tabLayout: DefaultsKey<[String]?> {
        .init("tabLayout", default: nil)
    }

    /// The names the user gave tabs, JSON keyed by tab storage key.
    static var tabNames: DefaultsKey<Data?> {
        .init("tabNames", default: nil)
    }

    /// The order of the Usage screen's sections as raw values; absent is the default layout.
    static var usageSectionOrder: DefaultsKey<[String]?> {
        .init("usageSectionOrder", default: nil)
    }

    /// The raw values of the Usage sections the user hid, sorted.
    static var usageSectionsHidden: DefaultsKey<[String]> {
        .init("usageSectionsHidden", default: [])
    }

    /// Whether one collapsible Usage section is expanded; `expandedByDefault` is that
    /// section's own default.
    static func usageSectionExpanded(_ section: String, expandedByDefault: Bool) -> DefaultsKey<Bool> {
        .init("usageSection.\(section)", default: expandedByDefault)
    }

    /// The dock's leading shortcut slots as JSON of `[DockShortcut]`; absent is
    /// `DockShortcut.defaultShortcuts`.
    static var dockShortcuts: DefaultsKey<Data?> {
        .init("dockShortcuts", default: nil, in: .appGroup)
    }

    /// The dock's label fallback list as JSON of `[DockLabel]`; absent is
    /// `DockLabel.defaultLabels`.
    static var dockLabels: DefaultsKey<Data?> {
        .init("dockLabels", default: nil, in: .appGroup)
    }

    /// Whether Piru, dressed in today's outfit, stands in the Journal's bar as the way into
    /// the Diary.
    static var piruInJournal: DefaultsKey<Bool> {
        .init("piruInJournal", default: false)
    }
}

// MARK: - Journal and timeline

nonisolated extension DefaultsKey {
    /// Which Journal view is chosen: Timeline, Grouped or Days.
    static var journalGrouping: DefaultsKey<JournalGrouping> {
        .init("journalGrouping", default: .timeline, in: .appGroup)
    }

    /// `journalGrouping` read as text, so a value from the five-thumbnail picker
    /// ("Recent", "Substance", "Category") can be rewritten before `journalGrouping` reads it.
    static var journalGroupingStoredName: DefaultsKey<String?> {
        .init("journalGrouping", default: nil, in: .appGroup)
    }

    /// What the Grouped Journal view groups entries by: substance or category.
    static var journalGroupKey: DefaultsKey<JournalGroupKey> {
        .init("journalGroupKey", default: .substance, in: .appGroup)
    }

    /// Whether the Journal keeps medications out of its list and timeline.
    static var journalHidesMeds: DefaultsKey<Bool> {
        .init("journalHidesMeds", default: false, in: .appGroup)
    }

    /// Whether the Journal keeps supplements out of its list and timeline.
    static var journalHidesSupplements: DefaultsKey<Bool> {
        .init("journalHidesSupplements", default: false, in: .appGroup)
    }

    /// Whether the Timeline view draws its hour axis.
    static var timelineShowsAxis: DefaultsKey<Bool> {
        .init("timelineShowsAxis", default: true, in: .appGroup)
    }

    /// How much of a dose each timeline bubble spells out.
    static var timelineBubbleStyle: DefaultsKey<TimelineBubbleStyle> {
        .init("timelineBubbleStyle", default: .full, in: .appGroup)
    }

    /// Whether the vertical timeline collapses the empty stretches between clusters.
    static var timelineCompression: DefaultsKey<Bool> {
        .init("timelineCompression", default: true, in: .appGroup)
    }

    /// What an effect curve's width on the timeline is measured against.
    static var timelineCurveScale: DefaultsKey<TimelineCurveScale> {
        .init("timelineCurveScale", default: .doseStrength, in: .appGroup)
    }

    /// The substances kept off the timeline curves, in `TimelineVisibility`'s encoding.
    static var timelineHiddenSubstances: DefaultsKey<String> {
        .init("timelineHiddenSubstances", default: "", in: .appGroup)
    }

    /// Whether the timeline draws each dose's modeled concentration curve behind its bubbles.
    static var timelinePKCurves: DefaultsKey<Bool> {
        .init("timelinePKCurves", default: false, in: .appGroup)
    }

    /// The vertical timeline's points-per-hour multiplier.
    static var timelineZoom: DefaultsKey<Double> {
        .init("timelineZoom", default: 1, in: .appGroup)
    }

    /// Whether sessions and the timeline overlay heart data from Apple Health; readers pass
    /// it through `HealthKitVitals.isOn(overlay:)`.
    static var showSessionVitals: DefaultsKey<Bool> {
        .init("showSessionVitals", default: false, in: .appGroup)
    }

    /// A counter bumped on every commit to a profile's journal, so caches written in one
    /// launch can be checked in the next. Per profile.
    static var doseLogStoreGeneration: DefaultsKey<Int> {
        .init("doseLogStoreGeneration", default: 0, in: .appGroup)
    }
}

// MARK: - Logging

nonisolated extension DefaultsKey {
    /// Whether Quick Log keeps its chips in a fixed order instead of moving the latest to
    /// the front.
    static var quickLogFixedOrder: DefaultsKey<Bool> {
        .init("quickLogFixedOrder", default: false)
    }

    /// The Quick Log chips the person removed from Recents.
    static var quickLogSuppressedRecents: DefaultsKey<[String]> {
        .init("quickLogSuppressedRecents", default: [])
    }

    /// The "minutes ago" choices the quick-log time chip offers, comma-joined; parsed by
    /// `DoseTimeDefaults.parse`.
    static var doseTimeOffsetChoices: DefaultsKey<String> {
        .init("doseTimeOffsetChoices", default: DoseTimeDefaults.defaultRaw, in: .appGroup)
    }

    /// The duration choices the quick-log time chip offers, comma-joined; parsed by
    /// `DoseTimeDefaults.parseDurations`.
    static var doseTimeDurationChoices: DefaultsKey<String> {
        .init("doseTimeDurationChoices", default: DoseTimeDefaults.defaultDurationRaw, in: .appGroup)
    }

    /// Whether the dose editor enters alcohol by drink volume and strength rather than grams.
    static var alcoholEditorByDrink: DefaultsKey<Bool> {
        .init("alcoholEditorByDrink", default: true)
    }

    /// Whether the dose editor enters caffeine by drink volume rather than milligrams.
    static var caffeineEditorByVolume: DefaultsKey<Bool> {
        .init("caffeineEditorByVolume", default: true)
    }

    /// Whether the dose editor enters an injectable ester by volume rather than mass.
    static var esterEditorByVolume: DefaultsKey<Bool> {
        .init("esterEditorByVolume", default: false)
    }

    /// The volume unit a by-volume dose was last entered in, "mL" or "flOz"; anything else
    /// reads as milliliters.
    static var byVolumePreferredVolumeUnit: DefaultsKey<String?> {
        .init("byVolumePreferredVolumeUnit", default: nil)
    }

    /// Whether the Quick Log tray also warns about unsafe and caution interactions with
    /// active doses.
    static var warnMilderActiveInteractions: DefaultsKey<Bool> {
        .init("warnMilderActiveInteractions", default: false, in: .appGroup)
    }

    /// The substances pinned for quick access in the interaction checker.
    static var interactionCheckerPinnedSubstances: DefaultsKey<[String]> {
        .init("interactionCheckerPinnedSubstances", default: [])
    }

    /// The recurring My Meds interaction pairs silenced on this device.
    static var mutedInteractionPairs: DefaultsKey<[String]> {
        .init("mutedInteractionPairs", default: [])
    }

    /// The last five substances looked up in search, as JSON of `[String]`. Per profile.
    static var searchHistory: DefaultsKey<Data?> {
        .init("piru.searchHistory.v1", default: nil, in: .appGroup)
    }

    /// Whether substance titles stay in English whatever the app language.
    static var substanceNamesInEnglish: DefaultsKey<Bool> {
        .init("substanceNamesInEnglish", default: false)
    }

    /// The version of the bundled source-priority order last applied to the user's
    /// preferences.
    static var sourceOrderMigrationVersion: DefaultsKey<Int> {
        .init("piru.sourceOrderMigrationVersion", default: 0)
    }
}

// MARK: - My Meds and adherence

nonisolated extension DefaultsKey {
    /// Whether the adherence calendar draws each day's morning and evening as separate halves.
    static var adherenceSplitsDay: DefaultsKey<Bool> {
        .init("adherenceSplitsDay", default: true)
    }

    /// The ISO day keys ("2026-08-31") whose missed-yesterday notice in My Meds was
    /// dismissed, at most the last 31.
    static var myMedsMissedNoticeDismissedDays: DefaultsKey<[String]> {
        .init("myMedsMissedNoticeDismissedDays", default: [], in: .appGroup)
    }

    /// The sound a My Meds alarm rings with.
    static var medAlarmSound: DefaultsKey<MedAlarmSound> {
        .init("medAlarmSound", default: .system)
    }

    /// The AlarmKit alarm identifiers scheduled for a profile, so removed, edited or paused
    /// meds cancel cleanly. Per profile.
    static var medAlarmScheduledIDs: DefaultsKey<[String]> {
        .init("medAlarmScheduledIDs", default: [])
    }

    /// For a profile, the med, occurrence slot and title privacy each tracked alarm rings
    /// for, so a resync can tell whether a snoozed alarm is still owed. Per profile.
    static var medAlarmScheduledSlots: DefaultsKey<TrackedSlots> {
        .init("medAlarmScheduledSlots", default: TrackedSlots())
    }

    /// The vial strength in mg/mL applied to injections of one analyte logged by volume
    /// without a concentration; 0 when unset.
    static func injectionLevelsVolumeConcentration(_ analyte: String) -> DefaultsKey<Double> {
        .init("injLevelsVolumeConcentration.\(analyte)", default: 0)
    }

    /// Whether logged lab results set the Injection Levels calibration automatically.
    static var injectionLevelsAutoCalibrate: DefaultsKey<Bool> {
        .init("injLevelsAutoCalibrate", default: true)
    }

    /// Whether a calibration from two or more labs also fits the terminal elimination rate.
    static var injectionLevelsFitRates: DefaultsKey<Bool> {
        .init("injLevelsFitRates", default: true)
    }

    /// The hand-set amplitude multiplier for the Injection Levels model, used while lab
    /// auto-calibration is off.
    static var injectionLevelsPersonalMultiplier: DefaultsKey<Double> {
        .init("injLevelsPersonalMultiplier", default: 1)
    }
}

// MARK: - Inventory

nonisolated extension DefaultsKey {
    /// The Inventory list's sort order.
    static var inventorySort: DefaultsKey<InventorySort> {
        .init("inventory.sort", default: .status)
    }

    /// Whether the Inventory list is grouped by class.
    static var inventoryGrouped: DefaultsKey<Bool> {
        .init("inventory.grouped", default: true)
    }

    /// The manual order of class sections in the grouped Inventory list; empty follows the
    /// sort.
    static var inventoryCategoryOrder: DefaultsKey<[String]> {
        .init("inventory.categoryOrder", default: [])
    }

    /// The substance classes folded away in the grouped Inventory list.
    static var inventoryCollapsedCategories: DefaultsKey<[String]> {
        .init("inventory.collapsedCategories", default: [])
    }
}

// MARK: - Notifications and check-ins

nonisolated extension DefaultsKey {
    /// Whether a Live Activity starts on its own when a session begins. A fresh install
    /// writes `true`.
    static var liveActivityEnabled: DefaultsKey<Bool> {
        .init("liveActivityEnabled", default: false)
    }

    /// Mirror of the master notifications switch from the `NotificationPreferences` record,
    /// for the schedulers' synchronous gate.
    static var notificationMasterEnabled: DefaultsKey<Bool> {
        .init("notificationMasterEnabled", default: true)
    }

    /// Mirror of whether one notification type is on.
    static func notificationTypeEnabled(_ type: String, enabledByDefault: Bool) -> DefaultsKey<Bool> {
        .init("notificationTypeEnabled_\(type)", default: enabledByDefault)
    }

    /// Mirror of whether one notification type may break through Focus as Time Sensitive.
    static func notificationTimeSensitive(_ type: String) -> DefaultsKey<Bool> {
        .init("notificationTimeSensitive_\(type)", default: true)
    }

    /// Mirror of whether quiet hours are on.
    static var notificationQuietHoursEnabled: DefaultsKey<Bool> {
        .init("notificationQuietHoursEnabled", default: false)
    }

    /// Mirror of when quiet hours begin, in minutes from midnight.
    static var notificationQuietHoursStart: DefaultsKey<Int> {
        .init("notificationQuietHoursStart", default: 23 * 60)
    }

    /// Mirror of when quiet hours end, in minutes from midnight.
    static var notificationQuietHoursEnd: DefaultsKey<Int> {
        .init("notificationQuietHoursEnd", default: 7 * 60)
    }

    /// Whether every session schedules a check-in.
    static var checkInEverySession: DefaultsKey<Bool> {
        .init("checkInEverySession", default: false, in: .appGroup)
    }

    /// How many times the session check-in offer was dismissed; at
    /// `CheckInScheduler.maximumDeclines` it stops appearing.
    static var checkInOfferDeclines: DefaultsKey<Int> {
        .init("checkInOfferDeclines", default: 0, in: .appGroup)
    }

    /// Whether Piru checks in on the friends in a shared session.
    static var checkOnFriends: DefaultsKey<Bool> {
        .init("checkOnFriends", default: false, in: .appGroup)
    }

    /// The shared sessions the last friend check-in sync left reminders pending for, so the
    /// next sync can clear ones no longer shared. Per profile.
    static var friendCheckInSessions: DefaultsKey<[String]> {
        .init("friendCheckInSessions", default: [])
    }

    /// Whether the one-time morning check-in reminder after a profile's first unscheduled
    /// dose has been handled. Per profile.
    static var morningCheckInReminderHandled: DefaultsKey<Bool> {
        .init("morningCheckInReminderHandled", default: false)
    }
}

// MARK: - Diary and play

nonisolated extension DefaultsKey {
    /// How many days a week the person means to write in the Diary, one of `Diary.goals`;
    /// 0 for no goal.
    static var diaryGoal: DefaultsKey<Int> {
        .init("diaryGoal", default: Diary.goalDefault)
    }

    /// Which questions the Diary page asks, in `Diary.stored`'s encoding.
    static var diaryQuestions: DefaultsKey<String> {
        .init("diaryQuestions", default: Diary.questionsDefault)
    }

    /// The focus timer's last chosen length in minutes; anything outside `FocusTimer.lengths`
    /// reads as 25.
    static var focusMinutes: DefaultsKey<Int> {
        .init("focusMinutes", default: 25)
    }

    /// When the running focus timer ends; absent while none runs.
    static var focusEndsAt: DefaultsKey<Date?> {
        .init("focusEndsAt", default: nil)
    }

    /// The Hebi arcade's best score, the part of the arcade a backup carries.
    static var arcadeBestScore: DefaultsKey<Int> {
        .init("arcadeBestScore", default: 0)
    }

    /// The Hebi arcade's coins, upgrades, difficulty, per-difficulty bests and assists, as
    /// JSON of `ArcadeProfile.Saved`.
    static var arcadeProfile: DefaultsKey<Data?> {
        .init("arcadeProfile", default: nil)
    }

    /// A Hebi run cut off mid-way, as JSON of `ArcadeGame.Checkpoint`; absent when there is
    /// none.
    static var arcadeCheckpoint: DefaultsKey<Data?> {
        .init("arcadeCheckpoint", default: nil)
    }

    /// How the Skins picker lays out its skins.
    static var skinsGridLayout: DefaultsKey<SkinGridLayout> {
        .init("skinsGridLayout", default: .grid)
    }
}

// MARK: - Sharing

nonisolated extension DefaultsKey {
    /// Who this device keeps in the owner's sessions automatically, with the sessions it
    /// marked and those they were taken out of, as JSON.
    static var alwaysTogether: DefaultsKey<Data?> {
        .init("alwaysTogether", default: nil)
    }

    /// When this device ends the shares it made, as JSON of `ShareLimitStore.Limits`.
    static var shareLimits: DefaultsKey<Data?> {
        .init("shareLimits", default: nil)
    }

    /// Whether Piru asks if a linked person is in the owner's live session.
    static var togetherQuestionEnabled: DefaultsKey<Bool> {
        .init("togetherQuestionEnabled", default: true)
    }

    /// The "<session>|<person>" pairs answered No, the newest 64, so the together question
    /// is not asked about them again.
    static var togetherQuestionDeclined: DefaultsKey<[String]> {
        .init("togetherQuestionDeclined", default: [])
    }
}

// MARK: - Sync

nonisolated extension DefaultsKey {
    /// Whether the owner turned sync on for this device.
    static var syncEnabled: DefaultsKey<Bool> {
        .init("sync.enabled", default: false)
    }

    /// Whether the sync switch was turned off by hand while other devices held the journal,
    /// so nothing turns it back on unasked.
    static var syncOffWithOtherDevices: DefaultsKey<Bool> {
        .init("sync.offWithOtherDevices", default: false)
    }

    /// Whether a server of the person's own was chosen, so a lost address never reads as
    /// Piru's relay.
    static var syncServerOwn: DefaultsKey<Bool> {
        .init("sync.server.own", default: false)
    }

    /// The journal id this device syncs through the relay, made on first use.
    static var syncRelayJournal: DefaultsKey<String?> {
        .init("sync.relay.journal", default: nil)
    }

    /// The owner id this device syncs through the relay, made on first use.
    static var syncRelayOwner: DefaultsKey<String?> {
        .init("sync.relay.owner", default: nil)
    }

    /// This device's clock offset from Piru's relay, in seconds, learned from the relay.
    static var syncRelayClockOffset: DefaultsKey<Int> {
        .init("sync.relay.clockOffset", default: 0)
    }

    /// A journal replacement or Delete Everything that sync has yet to carry out.
    static var syncPendingReplacement: DefaultsKey<SyncCoordinator.Replacement?> {
        .init("sync.pendingReplacement", default: nil)
    }

    /// The name of the device that removed this one from its journal; `""` when a failed
    /// reset removed it, absent while it is in.
    static var syncRemovedFrom: DefaultsKey<String?> {
        .init("sync.removedFrom", default: nil)
    }

    /// Whether this device had removed the device that removed it, so both are out.
    static var syncRemovedMutually: DefaultsKey<Bool> {
        .init("sync.removedMutually", default: false)
    }

    /// The id of the statement this device admitted itself with, until a welcome answers it.
    static var syncSameAccountAdmission: DefaultsKey<String?> {
        .init("sync.sameAccount.admission", default: nil)
    }

    /// Whether the journal's devices were sent this device's admission.
    static var syncSameAccountAnnounced: DefaultsKey<Bool> {
        .init("sync.sameAccount.announced", default: false)
    }

    /// When this device admitted itself to the owner's journal, in seconds since 1970,
    /// while it waits for a welcome or its first catch-up; 0 when it is not waiting.
    static var syncSameAccountSince: DefaultsKey<Double> {
        .init("sync.sameAccount.since", default: 0)
    }

    /// The account merge this device can still undo, as JSON of `SyncMergeUndo`.
    static var syncMergeUndo: DefaultsKey<Data?> {
        .init("sync.mergeUndo", default: nil)
    }

    /// The people who began sharing with the owner and whose share the owner has yet to
    /// see, comma-joined, oldest first.
    static var syncArrivedShares: DefaultsKey<String> {
        .init("sync.arrivedShares", default: "")
    }

    /// The people whose journals this device mirrors: sharer id → the owner's id in their
    /// journal.
    static var syncLinkedSharers: DefaultsKey<[String: String]> {
        .init("sync.linkedSharers", default: [:])
    }

    /// When this device last heard from each other device: device id → milliseconds since
    /// 1970.
    static var syncActivityHeard: DefaultsKey<[String: Double]> {
        .init("sync.activity.heard", default: [:])
    }

    /// When this device last finished a sync pass, in milliseconds since 1970; 0 for never.
    static var syncActivityPass: DefaultsKey<Double> {
        .init("sync.activity.pass", default: 0)
    }
}

// MARK: - Backup

nonisolated extension DefaultsKey {
    /// Whether device backups carry the sealed backup in place of the journal.
    static var backupKeepsJournalOutOfDeviceBackups: DefaultsKey<Bool> {
        .init("backup.keepsJournalOutOfDeviceBackups", default: false, in: .appGroup)
    }

    /// Whether device backups keep Piru's settings while they carry nothing else of it. A
    /// fresh install writes `true`.
    static var backupKeepsSettingsInDeviceBackups: DefaultsKey<Bool> {
        .init("backup.keepsSettingsInDeviceBackups", default: false, in: .appGroup)
    }

    /// Whether device backups carry nothing of Piru's journals. A fresh install writes `true`.
    static var backupLeavesEverythingOutOfDeviceBackups: DefaultsKey<Bool> {
        .init("backup.leavesEverythingOutOfDeviceBackups", default: false, in: .appGroup)
    }

    /// The security-scoped bookmark of the folder automatic backups are also written into.
    static var backupFolderBookmark: DefaultsKey<Data?> {
        .init("backup.folder.bookmark", default: nil, in: .appGroup)
    }

    /// The revision of the journal the backup folder's copy holds.
    static var backupFolderLastPlaintextHash: DefaultsKey<String?> {
        .init("backup.folder.lastPlaintextHash", default: nil, in: .appGroup)
    }

    /// The revision of the journal the iCloud Drive copy last received, so an unchanged
    /// journal is not written again.
    static var backupICloudLastPlaintextHash: DefaultsKey<String?> {
        .init("backup.lastPlaintextHash", default: nil, in: .appGroup)
    }

    /// Names the key that sealed the backup in Documents.
    static var backupLocalKeyIdentity: DefaultsKey<String?> {
        .init("backup.local.keyIdentity", default: nil, in: .appGroup)
    }

    /// The revision of the journal the sealed backup in Documents holds.
    static var backupLocalLastPlaintextHash: DefaultsKey<String?> {
        .init("backup.local.lastPlaintextHash", default: nil, in: .appGroup)
    }

    /// Whether the last automatic run wrote, or found current, the sealed backup in
    /// Documents.
    static var backupLocalLastRunSucceeded: DefaultsKey<Bool> {
        .init("backup.local.lastRunSucceeded", default: false, in: .appGroup)
    }

    /// When the journal the sealed backup in Documents holds was read, in seconds since
    /// 1970; 0 for never.
    static var backupLocalLastSuccessDate: DefaultsKey<Double> {
        .init("backup.local.lastSuccessDate", default: 0, in: .appGroup)
    }

    /// A sealed backup a device restore brought back that could not be opened yet, and
    /// what it waits for.
    static var backupLocalPendingRestore: DefaultsKey<BackupManager.PendingRestore?> {
        .init("backup.local.pendingRestore", default: nil, in: .appGroup)
    }

    /// The revision of the journal the server's copy holds; absent means the next run
    /// writes it.
    static var backupServerLastPlaintextHash: DefaultsKey<String?> {
        .init("backup.server.lastPlaintextHash", default: nil, in: .appGroup)
    }
}

/// Backup choices kept once per journal: the App Group's defaults for the user's own,
/// the device-only file for the decoy.
nonisolated extension ChoiceKey {
    /// Whether automatic backups are also written to iCloud Drive.
    static var backupAutoICloudEnabled: ChoiceKey<Bool> {
        .init("backup.autoICloudEnabled", default: false)
    }

    /// When the journal the iCloud Drive copy holds was read, in seconds since 1970; 0 for
    /// never.
    static var backupICloudLastSuccessDate: ChoiceKey<Double> {
        .init("backup.lastSuccessDate", default: 0)
    }

    /// Whether the backup folder lies in Piru's own Documents, where a copy is lost with the
    /// device.
    static var backupFolderInApp: ChoiceKey<Bool> {
        .init("backup.folder.inApp", default: false)
    }

    /// The name of the folder automatic backups are also written into.
    static var backupFolderName: ChoiceKey<String?> {
        .init("backup.folder.name", default: nil)
    }

    /// When the journal the backup folder's copy holds was read, in seconds since 1970; 0
    /// for never.
    static var backupFolderLastSuccessDate: ChoiceKey<Double> {
        .init("backup.folder.lastSuccessDate", default: 0)
    }

    /// The WebDAV folder address server backups go to.
    static var backupServerAddress: ChoiceKey<String?> {
        .init("backup.server.address", default: nil)
    }

    /// The user name for the backup server; the password lives in the Keychain.
    static var backupServerUser: ChoiceKey<String?> {
        .init("backup.server.user", default: nil)
    }

    /// When the journal the server's copy holds was read, in seconds since 1970; 0 for never.
    static var backupServerLastSuccessDate: ChoiceKey<Double> {
        .init("backup.server.lastSuccessDate", default: 0)
    }
}

// MARK: - App Lock and the decoy journal

nonisolated extension DefaultsKey {
    /// How many wrong passcodes were entered in a row; past four, each further one starts a
    /// longer wait.
    static var appLockFailedAttempts: DefaultsKey<Int> {
        .init("privacy.appLock.failedAttempts", default: 0, in: .appGroup)
    }

    /// When the current wrong-passcode wait began, in seconds since boot, so changing the
    /// date cannot skip it.
    static var appLockDelayStart: DefaultsKey<Double?> {
        .init("privacy.appLock.delayStart", default: nil, in: .appGroup)
    }

    /// When the last wrong passcode was entered, in seconds since boot; failures older than
    /// a day of running time are forgotten.
    static var appLockLastFailure: DefaultsKey<Double?> {
        .init("privacy.appLock.lastFailure", default: nil, in: .appGroup)
    }

    /// Set while inventory items may still name the owner by the legacy owner id; cleared
    /// once remapped.
    static var profilesLegacyOwnerSharesPending: DefaultsKey<Bool> {
        .init("profiles.legacyOwnerSharesPending", default: false, in: .appGroup)
    }
}

nonisolated extension ChoiceKey {
    /// How long Piru may sit in the background before App Lock asks for the passcode again,
    /// kept once per journal.
    static var appLockLockDelay: ChoiceKey<AppLockStore.LockDelay> {
        .init("privacy.appLock.lockDelay", default: .immediately)
    }

    /// Whether App Lock offers Face ID or Touch ID before the passcode, kept once per
    /// journal.
    static var appLockUsesBiometrics: ChoiceKey<Bool> {
        .init("privacy.appLock.usesBiometrics", default: false)
    }

    /// Whether App Lock is switched off from the decoy journal's own Privacy page, so it
    /// reads as off while the decoy shows. Device-only.
    static var appLockSuspended: ChoiceKey<Bool> {
        .init("privacy.appLock.suspended", default: false)
    }

    /// Whether the decoy journal can be opened by its shortcut. Device-only.
    static var decoyAllowsShortcut: ChoiceKey<Bool> {
        .init("privacy.decoy.allowsShortcut", default: false)
    }

    /// Whether the decoy journal shows on every launch until the real passcode is entered.
    /// Device-only.
    static var decoyShowsEveryLaunch: ChoiceKey<Bool> {
        .init("privacy.decoy.everyLaunch", default: false)
    }

    /// The moment the decoy journal's generated entries reach; the next fill continues from
    /// there. Device-only.
    static var decoyFilledThrough: ChoiceKey<Date?> {
        .init("privacy.decoy.filledThrough", default: nil)
    }

    /// The profile to open again when leaving the decoy journal. Device-only.
    static var decoyReturnProfile: ChoiceKey<String?> {
        .init("privacy.decoy.returnProfile", default: nil)
    }

    /// The random seed the decoy journal's filler entries are generated from, a `UInt64` as
    /// text. Device-only.
    static var decoySeed: ChoiceKey<String?> {
        .init("privacy.decoy.seed", default: nil)
    }

    /// Whether the decoy slot of the passcode Keychain item was reset to filler while no
    /// decoy journal existed. Device-only.
    static var decoySlotCleared: ChoiceKey<Bool> {
        .init("privacy.decoy.slotCleared", default: false)
    }

    /// Whether the decoy journal has a passcode of its own that opens it. Device-only.
    static var decoyUsesPasscode: ChoiceKey<Bool> {
        .init("privacy.decoy.usesPasscode", default: false)
    }

    /// The host name of the person's own sync server. Device-only.
    static var syncServer: ChoiceKey<String?> {
        .init("sync.server", default: nil)
    }

    /// The journal the paired watch logs into on this device. Device-only.
    static var watchBoundJournal: ChoiceKey<String?> {
        .init("watchSync.boundJournal", default: nil)
    }

    /// Which journal each watch-list generation belonged to, so a dose made from an older
    /// list lands in its own journal. Device-only.
    static var watchGenerationOwners: ChoiceKey<[String: String]> {
        .init("watchSync.generationOwners", default: [:])
    }

    /// Each journal store's files as they were when SQLite's `quick_check` last passed on
    /// them, by store file name: a launch that finds them unchanged skips the check
    /// (`StoreHealth`). Device-only, since it names every store, the decoy's among them.
    static var storeHealthCheckedFiles: ChoiceKey<[String: String]> {
        .init("storeHealth.checkedFiles", default: [:])
    }

    /// The generations started by Delete Everything and the journal each emptied, so
    /// messages from the emptied list are refused. Device-only.
    static var watchResetGenerations: ChoiceKey<[String: String]> {
        .init("watchSync.resetGenerations", default: [:])
    }
}

// MARK: - Migrations and launch passes

nonisolated extension DefaultsKey {
    /// The store state a launch pass last ran against; it runs again only when this
    /// differs. Per profile.
    static func launchPassToken(_ pass: String) -> DefaultsKey<String?> {
        .init("launchPass.\(pass).token", default: nil)
    }

    /// A counter bumped when rows reach a profile's journal other than through the app's own
    /// write paths (a sync merge, an import, a rename), which re-runs the launch passes that
    /// those paths otherwise keep from finding work. Per profile.
    static var journalArrivals: DefaultsKey<Int> {
        .init("journalArrivals", default: 0)
    }

    /// Whether a profile's overlong sessions were repaired once. Per profile.
    static var didRepairOverlongSessionsV2: DefaultsKey<Bool> {
        .init("didRepairOverlongSessionsV2", default: false)
    }

    /// Skips the hormone-ester identity backfill at launch when set.
    static var esterIdentityBackfillDisabled: DefaultsKey<Bool> {
        .init("ester.identityBackfill.v1.disabled", default: false)
    }

    /// Whether the store was copied aside before the first ester identity backfill wrote
    /// anything.
    static var esterIdentityBackfillSnapshotTaken: DefaultsKey<Bool> {
        .init("ester.identityBackfill.v1.snapshotTaken", default: false)
    }

    /// Skips the curated-row identity backfill at launch when set.
    static var psidCuratedBackfillDisabled: DefaultsKey<Bool> {
        .init("psid.curatedBackfill.v1.disabled", default: false)
    }

    /// Skips the dose PSID backfill at launch when set.
    static var psidDoseBackfillDisabled: DefaultsKey<Bool> {
        .init("psid.doseBackfill.v1.disabled", default: false)
    }

    /// Whether the store was copied aside before the first dose PSID backfill wrote anything.
    static var psidDoseBackfillSnapshotTaken: DefaultsKey<Bool> {
        .init("psid.doseBackfill.v1.snapshotTaken", default: false)
    }
}
