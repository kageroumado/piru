import Foundation
import SwiftData
import Testing
@testable import Piru

// MARK: - Field tables

/// One persisted property of a model, and how to tell whether two rows agree
/// on it. The round-trip test compares every row through these tables, and
/// the coverage test requires every stored property of every `@Model` to be
/// either in a table or in ``ExportCoverage/derivedFields`` — so a property
/// added later cannot silently fall out of the backup.
private struct FieldCheck<M> {
    let name: String
    let same: (M, M) -> Bool
}

private func field<M>(_ name: String, _ keyPath: KeyPath<M, some Equatable>) -> FieldCheck<M> {
    FieldCheck(name: name) { $0[keyPath: keyPath] == $1[keyPath: keyPath] }
}

private func field<M>(_ name: String, _ same: @escaping (M, M) -> Bool) -> FieldCheck<M> {
    FieldCheck(name: name, same: same)
}

@MainActor
private enum Fields {
    static let doseEntry: [FieldCheck<DoseEntry>] = [
        field("id", \.id), field("substance", \.substance), field("amount", \.amount), field("unit", \.unit),
        field("route", \.route), field("saltForm", \.saltForm), field("isomer", \.isomer),
        field("releaseForm", \.releaseForm), field("substanceUID", \.substanceUID),
        field("productName", \.productName), field("displayNameSnapshot", \.displayNameSnapshot),
        field("timestamp", \.timestamp), field("endTime", \.endTime), field("timeZoneIdentifier", \.timeZoneIdentifier),
        field("medSlotMinutes", \.medSlotMinutes), field("notes", \.notes), field("tagsRaw", \.tagsRaw),
        field("session") { $0.session?.id == $1.session?.id },
        field("isBackgroundMed", \.isBackgroundMed), field("locationName", \.locationName),
        field("latitude", \.latitude), field("longitude", \.longitude), field("hadGrapefruit", \.hadGrapefruit), field("mealRaw", \.mealRaw),
        field("isApproximate", \.isApproximate), field("amountDeviation", \.amountDeviation),
        field("isUnknownDose", \.isUnknownDose), field("isExcludedFromInventory", \.isExcludedFromInventory),
        field("relativeAmountRaw", \.relativeAmountRaw),
        field("volumeML", \.volumeML), field("abv", \.abv), field("drinkName", \.drinkName),
        field("combinationName", \.combinationName), field("injectionSiteRaw", \.injectionSiteRaw),
    ]

    static let session: [FieldCheck<Session>] = [
        field("id", \.id), field("startDate", \.startDate), field("title", \.title), field("note", \.note),
        field("doses") { Set(($0.doses ?? []).map(\.id)) == Set(($1.doses ?? []).map(\.id)) },
        field("notes") { Set(($0.notes ?? []).map(\.id)) == Set(($1.notes ?? []).map(\.id)) },
        field("checkInIntervalMinutes", \.checkInIntervalMinutes),
        field("checkInOffsetsData") { $0.checkInOffsetMinutes == $1.checkInOffsetMinutes },
        field("checkInOffered", \.checkInOffered),
        field("checkInFollowsDoses", \.checkInFollowsDoses),
        field("sharedExperienceID", \.sharedExperienceID),
        field("audience") { $0.audiencePeople == $1.audiencePeople },
    ]

    static let sessionAudienceMember: [FieldCheck<SessionAudienceMember>] = [
        field("person", \.person),
        field("session") { $0.session?.id == $1.session?.id },
    ]

    static let sessionNote: [FieldCheck<SessionNote>] = [
        field("id", \.id), field("timestamp", \.timestamp), field("text", \.text), field("shulgin", \.shulgin),
        field("mood", \.mood), field("energy", \.energy), field("social", \.social), field("worked", \.worked),
        field("descriptors", \.descriptors), field("heartRate", \.heartRate), field("kindRaw", \.kindRaw),
        field("session") { $0.session?.id == $1.session?.id },
    ]

    static let dailyDoseItem: [FieldCheck<DailyDoseItem>] = [
        field("substance", \.substance), field("amount", \.amount), field("unit", \.unit), field("route", \.route),
        field("sortOrder", \.sortOrder), field("category", \.category), field("substanceUID", \.substanceUID),
        field("isomer", \.isomer), field("releaseForm", \.releaseForm), field("saltForm", \.saltForm),
        field("productName", \.productName), field("isBackgroundMed", \.isBackgroundMed),
        field("reminderTimesMinutesData") { $0.reminderTimesMinutes == $1.reminderTimesMinutes },
        field("remind", \.remind),
        field("useAlarm", \.useAlarm),
        field("askAgainOverrideData") { $0.askAgainOverrideMinutes == $1.askAgainOverrideMinutes },
        field("isQuiet", \.isQuiet), field("isAsNeeded", \.isAsNeeded), field("maxPerDay", \.maxPerDay),
        field("windowStartMinutes", \.windowStartMinutes),
        field("cutoffMinutes", \.cutoffMinutes),
        field("preCutoffReminderMinutes", \.preCutoffReminderMinutes),
        field("intervalHours", \.intervalHours),
        field("shiftsFromLastDose", \.shiftsFromLastDose),
        field("frequencyRaw", \.frequencyRaw),
        field("frequencyDaysData") { $0.frequencyDays == $1.frequencyDays },
        field("frequencyIntervalDays", \.frequencyIntervalDays),
        field("startDate", \.startDate),
    ]

    static let favorite: [FieldCheck<FavoriteSubstance>] = [
        field("substance", \.substance), field("createdAt", \.createdAt), field("sortOrder", \.sortOrder),
        field("substanceUID", \.substanceUID), field("isomer", \.isomer), field("releaseForm", \.releaseForm),
        field("saltForm", \.saltForm), field("productName", \.productName),
        field("syncGeneration", \.syncGeneration),
    ]

    static let quickLogDose: [FieldCheck<QuickLogDose>] = [
        field("substance", \.substance), field("route", \.route), field("amount", \.amount), field("unit", \.unit),
        field("sortOrder", \.sortOrder), field("lastUsedAt", \.lastUsedAt), field("volumeML", \.volumeML),
        field("abv", \.abv), field("drinkName", \.drinkName), field("emoji", \.emoji),
        field("substanceUID", \.substanceUID), field("isomer", \.isomer), field("releaseForm", \.releaseForm),
        field("saltForm", \.saltForm), field("productName", \.productName),
    ]

    static let inventoryItem: [FieldCheck<InventoryItem>] = [
        field("id", \.id), field("substance", \.substance), field("saltForm", \.saltForm), field("unit", \.unit),
        field("isomer", \.isomer), field("productName", \.productName), field("displayNameSnapshot", \.displayNameSnapshot),
        field("trackingStart", \.trackingStart), field("lowStockThreshold", \.lowStockThreshold),
        field("baselineQuantity", \.baselineQuantity), field("doseSize", \.doseSize),
        field("unitStrengthMG", \.unitStrengthMG), field("packSize", \.packSize),
        field("restocksData") { $0.manualEvents == $1.manualEvents },
        field("createdAt", \.createdAt), field("sortOrder", \.sortOrder),
        field("sharedWithData") { $0.sharedWith == $1.sharedWith },
    ]

    static let profile: [FieldCheck<UserProfileRecord>] = [
        field("disclosureTierRaw", \.disclosureTierRaw), field("bodyWeightKg", \.bodyWeightKg),
        field("weightSourceRaw", \.weightSourceRaw), field("grapefruitLoggingEnabled", \.grapefruitLoggingEnabled),
        field("aldh2Deficient", \.aldh2Deficient), field("libraryModeRaw", \.libraryModeRaw),
        field("cyp2d6StatusRaw", \.cyp2d6StatusRaw), field("cyp2c19StatusRaw", \.cyp2c19StatusRaw),
        field("cyp2c9StatusRaw", \.cyp2c9StatusRaw), field("bedtimeMinutes", \.bedtimeMinutes),
        field("wakeMinutes", \.wakeMinutes), field("sleepScheduleSourceRaw", \.sleepScheduleSourceRaw),
        field("syncGeneration", \.syncGeneration),
    ]

    static let customSubstance: [FieldCheck<CustomSubstanceRecord>] = [
        field("id", \.id), field("name", \.name), field("displayName", \.displayName),
        field("categoryRaw", \.categoryRaw), field("defaultRouteRaw", \.defaultRouteRaw), field("unit", \.unit),
        field("notes", \.notes), field("dosesData") { $0.asEntry.doses == $1.asEntry.doses },
        field("durationData") { $0.asEntry.duration == $1.asEntry.duration },
        field("halfLifeMinutes", \.halfLifeMinutes),
        field("componentsData") { $0.asEntry.components == $1.asEntry.components },
        field("routeOverridesData") { $0.asEntry.routeOverrides == $1.asEntry.routeOverrides },
        field("interactionClassesData") { $0.asEntry.interactionClasses == $1.asEntry.interactionClasses },
        field("createdAt", \.createdAt),
    ]

    static let drinkPreset: [FieldCheck<CustomDrinkPreset>] = [
        field("name", \.name), field("emoji", \.emoji), field("strengthABV", \.strengthABV),
        field("volumeML", \.volumeML), field("substanceName", \.substanceName), field("sortOrder", \.sortOrder),
        field("createdAt", \.createdAt),
    ]

    static let unitPreset: [FieldCheck<CustomUnitPreset>] = [
        field("substanceName", \.substanceName), field("label", \.label), field("amountPerUnit", \.amountPerUnit),
        field("unit", \.unit), field("sortOrder", \.sortOrder), field("createdAt", \.createdAt),
    ]

    static let notificationPreferences: [FieldCheck<NotificationPreferences>] = [
        field("masterEnabled", \.masterEnabled), field("hydrationEnabled", \.hydrationEnabled),
        field("sleepEnabled", \.sleepEnabled), field("phaseEnabled", \.phaseEnabled),
        field("cumulativeEnabled", \.cumulativeEnabled), field("routineEnabled", \.routineEnabled),
        field("routineFollowUpEnabled", \.routineFollowUpEnabled), field("inventoryEnabled", \.inventoryEnabled),
        field("checkInEnabled", \.checkInEnabled), field("quietHoursEnabled", \.quietHoursEnabled),
        field("quietHoursStartMinutes", \.quietHoursStartMinutes),
        field("quietHoursEndMinutes", \.quietHoursEndMinutes),
        field("routineTimeSensitive", \.routineTimeSensitive),
        field("routineFollowUpTimeSensitive", \.routineFollowUpTimeSensitive),
        field("cumulativeTimeSensitive", \.cumulativeTimeSensitive),
        field("askAgainDefaultData") {
            $0.askAgainDefaultData.isEmpty == $1.askAgainDefaultData.isEmpty
                && $0.askAgainDefaultMinutes == $1.askAgainDefaultMinutes
        },
        field("syncGeneration", \.syncGeneration),
    ]

    static let routineOccurrence: [FieldCheck<RoutineOccurrence>] = [
        field("routineName", \.routineName), field("substance", \.substance), field("substanceUID", \.substanceUID),
        field("routeRaw", \.routeRaw), field("dueDay", \.dueDay), field("stateRaw", \.stateRaw),
        field("satisfyingEntryID", \.satisfyingEntryID), field("slotMinutes", \.slotMinutes),
        field("syncGeneration", \.syncGeneration),
    ]

    static let labMeasurement: [FieldCheck<LabMeasurement>] = [
        field("id", \.id), field("date", \.date), field("analyteKey", \.analyteKey), field("value", \.value),
        field("inputUnit", \.inputUnit), field("esterID", \.esterID),
        field("excludedFromCalibration", \.excludedFromCalibration), field("note", \.note),
        field("createdAt", \.createdAt),
    ]

    static let diaryPage: [FieldCheck<DiaryPage>] = [
        field("dayKey", \.dayKey), field("syncGeneration", \.syncGeneration), field("writtenAt", \.writtenAt),
        field("starting", \.starting), field("focus", \.focus), field("energy", \.energy), field("mood", \.mood),
        field("appetite", \.appetite), field("sleep", \.sleep), field("note", \.note),
        field("routineReviewed", \.routineReviewed),
    ]

    static let appointment: [FieldCheck<Appointment>] = [
        field("id", \.id), field("date", \.date), field("who", \.who), field("questions", \.questions),
        field("createdAt", \.createdAt),
    ]

    static let substanceColor: [FieldCheck<SubstanceColor>] = [
        field("substance", \.substance), field("red", \.red), field("green", \.green), field("blue", \.blue),
        field("usesDefault", \.usesDefault), field("syncGeneration", \.syncGeneration),
    ]

    /// Every checked property name, keyed by entity name.
    static var checked: [String: Set<String>] {
        [
            "DoseEntry": Set(doseEntry.map(\.name)),
            "Session": Set(session.map(\.name)),
            "SessionNote": Set(sessionNote.map(\.name)),
            "SessionAudienceMember": Set(sessionAudienceMember.map(\.name)),
            "DailyDoseItem": Set(dailyDoseItem.map(\.name)),
            "FavoriteSubstance": Set(favorite.map(\.name)),
            "QuickLogDose": Set(quickLogDose.map(\.name)),
            "InventoryItem": Set(inventoryItem.map(\.name)),
            "UserProfileRecord": Set(profile.map(\.name)),
            "CustomSubstanceRecord": Set(customSubstance.map(\.name)),
            "CustomDrinkPreset": Set(drinkPreset.map(\.name)),
            "CustomUnitPreset": Set(unitPreset.map(\.name)),
            "NotificationPreferences": Set(notificationPreferences.map(\.name)),
            "RoutineOccurrence": Set(routineOccurrence.map(\.name)),
            "LabMeasurement": Set(labMeasurement.map(\.name)),
            "DiaryPage": Set(diaryPage.map(\.name)),
            "Appointment": Set(appointment.map(\.name)),
            "SubstanceColor": Set(substanceColor.map(\.name)),
        ]
    }
}

// MARK: - Coverage manifest

/// What a Piru-native export deliberately leaves out, and why. Everything
/// else in the schema must be in a ``Fields`` table.
private enum ExportCoverage {
    static let excludedEntities: [String: String] = [
        "ToleranceState": "a cache of the dose-log replay; ToleranceStore rebuilds it from the restored doses",
        "DoseRoutine": "no longer read: each med carries its own reminder times and Quiet tier",
        "PublishedShare": "holds a public link's key and manage token, so it travels in a sealed backup alone (PiruFile.publishedShares) and in no file written in the clear; PublicShareBackupTests carries every field through one",
    ]

    static let derivedFields: [String: [String: String]] = [
        "Session": ["lastDoseDate": "refreshDoseBounds recomputes it from the restored doses"],
        "SessionAudienceMember": ["id": "a fresh id on restore: the row travels as a person in its session's audience list"],
        "InventoryItem": [
            "currentQuantity": "InventoryService.recomputeAll rebuilds it from doses and manual events",
            "lowStockNotified": "transient alert latch, reset by the recompute",
        ],
        "SubstanceColor": [
            "hexColor": "legacy sRGB column; its color travels as P3 components and restores as a resolved row",
        ],
        "DailyDoseItem": ["syncID": "a fresh id on restore: the sync ledger keeps a deleted id gone for good, so a restored one could be removed again or collide with a renamed row"],
        "CustomUnitPreset": ["syncID": "a fresh id on restore: the sync ledger keeps a deleted id gone for good, so a restored one could be removed again or collide with a renamed row"],
        "CustomDrinkPreset": ["syncID": "a fresh id on restore: the sync ledger keeps a deleted id gone for good, so a restored one could be removed again or collide with a renamed row"],
        "QuickLogDose": ["syncID": "a fresh id on restore: the sync ledger keeps a deleted id gone for good, so a restored one could be removed again or collide with a renamed row"],
    ]
}

// MARK: - Settings manifest

/// `UserDefaults` keys found in the source that deliberately stay on the
/// device, with the reason. See ``ExportedSettings`` for the ones that travel.
/// A family of keys declared with an interpolated name is listed with `*` for
/// each interpolation: `"launchPass.*.token"`.
private let excludedSettingKeys: [String: String] = [
    "activeProfileID": "which profile is open on this device; a backup carries the profiles themselves",
    "appLanguage": "the app group mirror of AppleLanguages, for the extensions",
    "appLaunchCount": "launch counter",
    "arcadeCheckpoint": "a Hebi arcade run cut off mid-way, to pick back up on this device",
    "arcadeProfile": "the Hebi arcade's coins, hangar and difficulty; its best score is the part that travels (arcadeBestScore)",
    "focusEndsAt": "a focus timer running on this device",
    "focusMinutes": "the focus timer's last length",
    "mascotWidgetStamp": "cache stamp for the widget's rendered Piru images on this device",
    "menuBar.shown": "whether this Mac shows Piru in its menu bar; kept on the device alone (DeviceOnlyDefaults)",
    "agentHost.enabled": "whether agents on this Mac may connect; kept on the device alone so a restore never opens it (DeviceOnlyDefaults)",
    "agentHost.http.enabled": "whether this Mac also answers agents over loopback HTTP; device-only, so a restore never opens a port (DeviceOnlyDefaults)",
    "agentHost.http.port": "the loopback port agents reach over HTTP; device-only (DeviceOnlyDefaults)",
    "agentHost.remote.enabled": "whether agents elsewhere may sign in through this Mac's tunnel; device-only, so a restore never opens it (DeviceOnlyDefaults)",
    "agentHost.remote.origin": "the public https address of this Mac's tunnel; device-only (DeviceOnlyDefaults)",
    "agentHost.remote.port": "the loopback port the tunnel forwards to; device-only (DeviceOnlyDefaults)",
    "AppleLanguages": "the app's language, which iOS owns and its per-app language page edits too",
    "AppNavigator.selectedTab": "navigation state",
    "backup.autoICloudEnabled": "this device's backup state",
    "backup.folder.bookmark": "this device's grant on the backup folder",
    "backup.folder.inApp": "this device's backup folder",
    "backup.folder.lastPlaintextHash": "this device's backup state",
    "backup.folder.lastSuccessDate": "this device's backup state",
    "backup.folder.name": "this device's backup folder",
    "backup.keepsJournalOutOfDeviceBackups": "this device's backup state",
    "backup.keepsSettingsInDeviceBackups": "this device's backup state",
    "backup.leavesEverythingOutOfDeviceBackups": "this device's backup state",
    "backup.local.keyIdentity": "this device's backup state",
    "backup.local.lastPlaintextHash": "this device's backup state",
    "backup.local.lastRunSucceeded": "this device's backup state",
    "backup.local.lastSuccessDate": "this device's backup state",
    "backup.local.pendingRestore": "this device's backup state",
    "backup.server.address": "this device's backup server",
    "backup.server.lastPlaintextHash": "this device's backup state",
    "backup.server.lastSuccessDate": "this device's backup state",
    "backup.server.user": "this device's backup server",
    "backupServerPassword.v1": "a Keychain account name, never a defaults key",
    "backupPassphraseKey.v1": "a Keychain account name, never a defaults key",
    "piru.fireDate": "a notification userInfo key, never a defaults key",
    "piru.plain.body": "a notification userInfo key, never a defaults key",
    "piru.plain.title": "a notification userInfo key, never a defaults key",
    "privacy.appLock.delayStart": "this device's App Lock state; the passcode itself never leaves its Keychain",
    "privacy.appLock.enabled": "this device's App Lock state; the passcode itself never leaves its Keychain",
    "privacy.appLock.failedAttempts": "this device's App Lock state; the passcode itself never leaves its Keychain",
    "privacy.appLock.lastFailure": "this device's App Lock state; the passcode itself never leaves its Keychain",
    "privacy.appLock.lockDelay": "this device's App Lock state; the passcode itself never leaves its Keychain",
    "privacy.appLock.usesBiometrics": "this device's App Lock state; the passcode itself never leaves its Keychain",
    "privacy.appLock.suspended": "this device's App Lock state; the passcode itself never leaves its Keychain",
    "privacy.decoy.allowsShortcut": "which journal this device shows and how; never leaves it",
    "privacy.decoy.everyLaunch": "which journal this device shows and how; never leaves it",
    "privacy.decoy.filledThrough": "which journal this device shows and how; never leaves it",
    "privacy.decoy.returnProfile": "which journal this device shows and how; never leaves it",
    "privacy.decoy.seed": "which journal this device shows and how; never leaves it",
    "privacy.decoy.slotCleared": "which journal this device shows and how; never leaves it",
    "deviceOnly.choicesLost": "which journal this device shows and how; never leaves it",
    "privacy.decoy.usesPasscode": "which journal this device shows and how; never leaves it",
    "privacy.blursAppSwitcher": "a privacy choice for this device; an exported file must not say how a device is guarded",
    "privacy.hidesDetails": "a privacy choice for this device; an exported file must not say how a device is guarded",
    "privacy.hidesReminderNames": "a privacy choice for this device; an exported file must not say how a device is guarded",
    "privacy.lens": "which journal this device shows; never leaves it",
    "privacy.sealsWhenLocked": "a privacy choice for this device; an exported file must not say how a device is guarded",
    "backup.lastPlaintextHash": "this device's backup state",
    "backup.lastSuccessDate": "this device's backup state",
    "backupKey.v1": "Keychain account name, not a default",
    "checkInOfferDeclines": "prompt counter",
    "deepLink": "notification userInfo key, not a default",
    "reveal": "Core Animation key, not a default",
    "skipTarget": "notification userInfo key, not a default",
    "didOfferSessionVitals": "prompt flag",
    "didRepairOverlongSessionsV2": "migration bookkeeping",
    "discordPromptDismissedForever": "prompt flag",
    "discordPromptShown": "prompt flag",
    "doseLogStoreGeneration": "cache key",
    "outsideDoseWrites": "a counter between the widget and the app, meaningless in another install",
    "ester.identityBackfill.v1.disabled": "migration bookkeeping",
    "ester.identityBackfill.v1.snapshotTaken": "migration bookkeeping",
    "hasCompletedOnboarding": "onboarding flag",
    "install.firstBuild": "update-notice bookkeeping",
    "interactionCheckerPinnedSubstances": "quick-access pinned substances in the interaction checker",
    "journalResetDate": "reset bookkeeping",
    "journalResetGeneration": "reset bookkeeping",
    "publicShare.server": "the share server this device publishes to, named beside its own relay's address",
    "sync.enabled": "this device's sync switch",
    "sync.pendingReplacement": "this device's sync state: a journal replacement sync has yet to carry out",
    "sync.activity.heard": "this device's sync state: when it last heard from another device",
    "sync.activity.pass": "this device's sync state: when its last sync pass ran",
    "sync.arrivedShares": "this device's sync state: the people whose share the owner has yet to see",
    "sync.linkedSharers": "this device's sync state: the people whose journals it mirrors",
    "sync.mergeUndo": "this device's sync state: the merge it can still undo, from a copy on this device",
    "sync.offWithOtherDevices": "this device's sync state: the switch was turned off by hand while other devices held the journal",
    "sync.relay.clockOffset": "this device's sync state: its clock's offset from the relay's, learned from the relay",
    "sync.relay.journal": "this device's sync identity on the relay; a restore elsewhere must not claim it",
    "sync.relay.owner": "this device's sync identity on the relay; a restore elsewhere must not claim it",
    "sync.removedFrom": "this device's sync state: the device that removed it, for Your Devices",
    "sync.removedMutually": "this device's sync state: whether it was removed in a mutual removal",
    "sync.sameAccount.admission": "this device's sync state: same-account joining bookkeeping",
    "sync.sameAccount.announced": "this device's sync state: same-account joining bookkeeping",
    "sync.sameAccount.since": "this device's sync state: same-account joining bookkeeping",
    "sync.server": "this device's sync server; a journal is tied to the server it was founded on, so a restore elsewhere chooses its own",
    "sync.server.own": "this device's sync state: whether a server of the person's own was chosen, kept so a lost address never reads as Piru's",
    "watchSync.boundJournal": "which journal the watch logs into on this device",
    "watchSync.generationOwners": "which journal the watch logs into on this device",
    "watchSync.resetGenerations": "which journal the watch logs into on this device",
    "medAlarmScheduledIDs": "device-local AlarmKit alarm IDs tracked for cancellation and resync",
    "medAlarmScheduledSlots": "device-local: the med identifier and clock minutes each tracked AlarmKit alarm rings for",
    "morningCheckInReminderHandled": "one-shot flag tracking whether the first-unscheduled-log morning check-in has been handled",
    "mutedInteractionPairs": "recurring My Meds interaction warning pairs silenced on this device",
    "myMedsMissedNoticeDismissedDays": "per-day notice dismissals",
    "notificationMasterEnabled": "mirror of NotificationPreferences, which is exported",
    "notificationQuietHoursEnabled": "mirror of NotificationPreferences, which is exported",
    "notificationQuietHoursEnd": "mirror of NotificationPreferences, which is exported",
    "notificationQuietHoursStart": "mirror of NotificationPreferences, which is exported",
    "piru.sourceOrderMigrationVersion": "migration bookkeeping",
    "piru.productMeds.v1": "widget mirror of combination products as meds",
    "piru.substanceDisplayNames.v1": "widget mirror of custom display names",
    "piruImportFile": "debug launch argument",
    "piruNow": "debug launch argument",
    "piruPersona": "debug launch argument",
    "piruScanFixture": "debug launch argument",
    "piruPerfFixture": "debug launch argument",
    "piruShowSkinsPicker": "debug launch argument",
    "piruShowTips": "debug launch argument",
    "piruShowUpdateNotice": "debug launch argument",
    "piruSpreadsheetFile": "debug launch argument",
    "profiles.legacyOwnerSharesPending": "a one-time migration marker for this device's stores",
    "psid.curatedBackfill.v1.disabled": "migration bookkeeping",
    "psid.doseBackfill.v1.disabled": "migration bookkeeping",
    "psid.doseBackfill.v1.snapshotTaken": "migration bookkeeping",
    "quickLogManifest": "watch sync payload",
    "watchDosePayload": "watch sync payload",
    "watchMedChange": "watch sync bookkeeping",
    "watchMedUntake": "watch sync payload",
    "shareLimits": "when this device ends the shares it made; a restore elsewhere has no such shares to end",
    "alwaysTogether": "who this device keeps in the owner's sessions and the marks it made; a restore elsewhere has no such pairings",
    "skinOwnedProducts": "StoreKit re-establishes ownership on the new install",
    "skinsPickerSeen": "prompt flag",
    "pro.isFounder": "AppTransaction re-establishes pre-Pro Founder eligibility on this install",
    "pro.graceStartedAt": "device-local start of the automatic 30-day Piru Pro grace window",
    "pro.demoOfferShown": "one-time post-demo Piru Pro offer flag",
    "pro.contextualOfferShown": "one-time contextual Piru Pro offer flag",
    "pro.firstComparisonWeekKey": "local ISO week key for the first free What Changed? comparison",
    "contextualTip.visitedTolerance": "first-moment UI tip flag; local to this install",
    "contextualTip.dismissed.*": "first-moment UI tip flags; local to this install",
    "launchPass.*.token": "launch-pass bookkeeping: the store state a pass last ran against",
    "journalArrivals": "launch-pass bookkeeping: rows that reached this device's store from elsewhere",
    "storeHealth.checkedFiles": "device-only: names the journal stores, including the decoy",
    "notificationTypeEnabled_*": "mirror of NotificationPreferences, which is exported",
    "notificationTimeSensitive_*": "mirror of NotificationPreferences, which is exported",
    "togetherQuestionDeclined": "prompt bookkeeping: the session and person pairs the together question was answered No about",
    "reviewPrompt.askCount": "rating-prompt bookkeeping",
    "reviewPrompt.firstSeen": "rating-prompt bookkeeping",
    "reviewPrompt.lastAsked": "rating-prompt bookkeeping",
    "updateNotice.*.seen": "update-notice bookkeeping",
    "updateNotice.*.lastSeen": "update-notice bookkeeping",
    "friendCheckInSessions": "the shared sessions this device left friend check-in reminders pending for",
]

// MARK: - Coverage tests

@Suite("Export completeness — coverage")
@MainActor
struct ExportCoverageTests {
    @Test
    func `every stored property of every model is exported or excluded with a reason`() {
        let schema = Schema(PiruSchema.models)
        let checked = Fields.checked
        var seenEntities: Set<String> = []
        for entity in schema.entities {
            seenEntities.insert(entity.name)
            let stored = Set(entity.attributes.map(\.name)).union(entity.relationships.map(\.name))
            if ExportCoverage.excludedEntities[entity.name] != nil {
                #expect(checked[entity.name] == nil, "\(entity.name) is both excluded and checked")
                continue
            }
            guard let exported = checked[entity.name] else {
                Issue.record("\(entity.name) is neither exported nor excluded — add a Fields table or an excludedEntities reason")
                continue
            }
            let derived = Set((ExportCoverage.derivedFields[entity.name] ?? [:]).keys)
            for property in stored.subtracting(exported).subtracting(derived).sorted() {
                Issue.record("\(entity.name).\(property) is neither exported nor listed as derived")
            }
            for property in exported.union(derived).subtracting(stored).sorted() {
                Issue.record("\(entity.name).\(property) is listed but not a stored property")
            }
            #expect(exported.isDisjoint(with: derived), "\(entity.name) lists a property as both exported and derived")
        }
        for name in Set(checked.keys).union(ExportCoverage.excludedEntities.keys).subtracting(seenEntities).sorted() {
            Issue.record("\(name) is listed but is not in PiruSchema.models")
        }
    }

    @Test
    func `every UserDefaults key in the source is exported or excluded with a reason`() async throws {
        let exported = Set(ExportedSettings.all.map(\.key))
        try await Self.checkSettingKeys(exported: exported, excluded: Set(excludedSettingKeys.keys))
    }

    @concurrent
    private nonisolated static func checkSettingKeys(exported: Set<String>, excluded: Set<String>) async throws {
        let sources = try Self.appSources()
        #expect(exported.isDisjoint(with: excluded))

        // Every key the registry declares, a family (an interpolated name) as its
        // `*` pattern.
        let registry = try Self.registryKeys(in: sources)
        #expect(registry.keys.count > 100, "registry scan found too few keys")
        let families = try registry.families.map { try ($0, Self.familyRegex($0)) }
        for key in registry.keys.subtracting(exported).subtracting(excluded).sorted() {
            Issue.record("UserDefaults key \"\(key)\" is declared in the registry but neither in ExportedSettings nor excluded with a reason")
        }
        for (family, regex) in families.sorted(by: { $0.0 < $1.0 }) where !excluded.contains(family) {
            #expect(exported.contains { Self.matches(regex, $0) }, "UserDefaults keys \"\(family)\" are declared in the registry but neither exported nor excluded with a reason")
        }

        // A key read by its raw name outside the registry is checked too.
        let patterns: [(needle: String, regex: NSRegularExpression)] = try [
            ("@AppStorage(", #"@AppStorage\(\s*"([^"\\]+)""#),
            ("forKey:", #"forKey:\s*"([^"\\]+)""#),
            ("defaultsKey:", #"defaultsKey:\s*"([^"\\]+)""#),
            ("static let ", #"static let \w*[Kk]ey\w*\s*=\s*"([^"\\]+)""#),
            ("AppStorage(wrappedValue:", #"AppStorage\(wrappedValue: [^,]+, "([^"\\]+)""#),
        ].map { try ($0.0, NSRegularExpression(pattern: $0.1)) }
        var found: Set<String> = []
        for (url, text) in sources where !Self.isRegistry(url) {
            var range: NSRange?
            for (needle, regex) in patterns where text.contains(needle) {
                let textRange = range ?? {
                    let computed = NSRange(text.startIndex..., in: text)
                    range = computed
                    return computed
                }()
                for match in regex.matches(in: text, range: textRange) {
                    if let r = Range(match.range(at: 1), in: text) { found.insert(String(text[r])) }
                }
            }
        }
        for key in found.subtracting(exported).subtracting(excluded).sorted() {
            Issue.record("UserDefaults key \"\(key)\" is neither in ExportedSettings nor excluded with a reason")
        }

        // Each exported key is a key the registry declares, by name or in a family.
        for key in exported.sorted() {
            let declared = registry.keys.contains(key) || families.contains { Self.matches($0.1, key) }
            #expect(declared, "\(key) is exported but the registry declares no such key")
        }
    }

    /// The registry's files: `Shared/Defaults/` and `Piru/Defaults/`.
    private nonisolated static func isRegistry(_ url: URL) -> Bool {
        let folder = url.deletingLastPathComponent()
        return folder.lastPathComponent == "Defaults"
            && ["Shared", "Piru"].contains(folder.deletingLastPathComponent().lastPathComponent)
    }

    /// The stored names the registry declares (`.init("name", default: …)`), with each
    /// interpolation in a family's name written `*`.
    private nonisolated static func registryKeys(in sources: [URL: String]) throws -> (keys: Set<String>, families: Set<String>) {
        let declaration = try NSRegularExpression(pattern: #"\.init\(\s*"((?:[^"\\]|\\\([^)]*\))+)"\s*,\s*default:"#)
        let interpolation = try NSRegularExpression(pattern: #"\\\([^)]*\)"#)
        var keys: Set<String> = []
        var families: Set<String> = []
        for (url, text) in sources where Self.isRegistry(url) {
            for match in declaration.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(match.range(at: 1), in: text) else { continue }
                let name = String(text[r])
                let pattern = interpolation.stringByReplacingMatches(
                    in: name, range: NSRange(name.startIndex..., in: name), withTemplate: "*",
                )
                if pattern == name { keys.insert(name) } else { families.insert(pattern) }
            }
        }
        return (keys, families)
    }

    /// A family's `*` pattern as a regex over whole key names.
    private nonisolated static func familyRegex(_ family: String) throws -> NSRegularExpression {
        let parts = family.split(separator: "*", omittingEmptySubsequences: false).map { NSRegularExpression.escapedPattern(for: String($0)) }
        return try NSRegularExpression(pattern: "^" + parts.joined(separator: ".+") + "$")
    }

    private nonisolated static func matches(_ regex: NSRegularExpression, _ key: String) -> Bool {
        regex.firstMatch(in: key, range: NSRange(key.startIndex..., in: key)) != nil
    }

    private nonisolated static func appSources(file: StaticString = #filePath) throws -> [URL: String] {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        var result: [URL: String] = [:]
        for dir in ["Piru", "Shared", "PiruWidget", "PiruLiveActivityExtension"] {
            guard let walker = FileManager.default.enumerator(at: root.appendingPathComponent(dir), includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension == "swift" {
                result[url] = try String(contentsOf: url, encoding: .utf8)
            }
        }
        #expect(result.count > 100, "source scan found too few files at \(root.path)")
        return result
    }
}

// MARK: - Round-trip

@Suite("Export completeness — round-trip", .serialized)
@MainActor
struct ExportRoundTripTests {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    private let t1 = Date(timeIntervalSince1970: 1_700_003_600)

    private struct Side {
        let container: ModelContainer
        let context: ModelContext
        let customs: CustomSubstanceStore
        let settings: DataExportImport.SettingsScope
        let sources: SubstanceStore
        let tempDir: URL
        let suites: [String]
    }

    private func makeSide() throws -> Side {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
        let context = container.mainContext
        let (sources, tempDir) = try makeIsolatedSubstanceStore()
        let standardName = "piru.tests.export.\(UUID().uuidString)"
        let groupName = "piru.tests.export.group.\(UUID().uuidString)"
        return try Side(
            container: container,
            context: context,
            customs: CustomSubstanceStore.forTesting(context: context),
            settings: .init(
                standard: #require(UserDefaults(suiteName: standardName)),
                appGroup: #require(UserDefaults(suiteName: groupName)),
                sources: sources,
            ),
            sources: sources,
            tempDir: tempDir,
            suites: [standardName, groupName],
        )
    }

    private func tearDown(_ side: Side) {
        for name in side.suites {
            UserDefaults().removePersistentDomain(forName: name)
        }
        tearDownIsolatedSubstanceStore(side.sources, tempDir: side.tempDir)
    }

    /// A value of the setting's kind that differs from the key being unset.
    private func sampleValue(for setting: ExportedSetting) -> Any {
        switch setting.kind {
        case .bool: true
        case .int: 7
        case .double: 1.75
        case .string: "value-\(setting.key)"
        case .strings: ["a-\(setting.key)", "b"]
        case .data: Data("data-\(setting.key)".utf8)
        }
    }

    /// The key the source leaves unset, so replace must remove it on the target.
    private let unsetKey = "timelineZoom"

    // MARK: Seeding

    private func seed(_ side: Side) throws {
        let context = side.context
        let session = Session(id: UUID(), startDate: t0, title: "Trip", note: "the summary")
        session.checkInIntervalMinutes = -1
        session.checkInOffsetMinutes = [15, 45]
        session.checkInOffered = true
        session.checkInFollowsDoses = true
        session.sharedExperienceID = UUID()
        context.insert(session)
        context.insert(SessionAudienceMember(person: UUID(), session: session))
        context.insert(SessionAudienceMember(person: UUID(), session: session))

        let drink = DoseEntry(
            substance: "Alcohol", amount: 13, unit: "g", route: .insufflation, saltForm: "HCl", isomer: "d",
            releaseForm: "XR", productName: "Brand", substanceUID: "uid-alcohol", displayNameSnapshot: "Snapshot",
            timestamp: t0, endTime: t0.addingTimeInterval(1_800), timeZoneIdentifier: "Pacific/Chatham", medSlotMinutes: 480,
            notes: "dose notes", tags: ["a", "b"], isBackgroundMed: true,
            locationName: "Park", latitude: 51.5, longitude: -0.12, hadGrapefruit: true, meal: .light, isApproximate: true,
            amountDeviation: 1.5, isExcludedFromInventory: true, volumeML: 330, abv: 5, drinkName: "IPA", combinationName: "Shandy",
            injectionSite: InjectionSite(area: .glute, side: .left),
        )
        drink.session = session
        context.insert(drink)
        let unknown = DoseEntry(
            substance: "Caffeine", amount: 0, unit: "mg", route: .oral, substanceUID: "uid-caffeine",
            timestamp: t1, isUnknownDose: true, relativeAmount: .more,
        )
        unknown.session = session
        context.insert(unknown)

        context.insert(SessionNote(timestamp: t0, text: "the summary", kind: .summary, session: session))
        context.insert(SessionNote(
            timestamp: t1, text: "check-in", shulgin: 3, mood: 1, energy: -1, social: 0, worked: 1,
            descriptors: ["euphoria"], heartRate: 92, kind: .checkIn, session: session,
        ))

        let med = DailyDoseItem(
            substance: "Sertraline", amount: 50, unit: "µg", route: .sublingual, sortOrder: 3, category: "Morning",
            frequency: .specificDays, frequencyDays: [2, 4], frequencyIntervalDays: 9, startDate: t0, isBackgroundMed: true,
            substanceUID: "uid-sertraline", isomer: "s", releaseForm: "ER", saltForm: "HCl", productName: "Zoloft",
            reminderTimesMinutes: [480, 1200], remind: false, useAlarm: true, isQuiet: true, isAsNeeded: true, maxPerDay: 2,
            windowStartMinutes: 420, cutoffMinutes: 660, preCutoffReminderMinutes: 30,
            intervalHours: 8, shiftsFromLastDose: true,
        )
        med.askAgainOverrideMinutes = [5, 20]
        context.insert(med)

        let favorite = FavoriteSubstance(
            substance: "Caffeine", sortOrder: 4, substanceUID: "uid-caffeine", isomer: "x",
            releaseForm: "IR", saltForm: "citrate", productName: "Coffee",
        )
        favorite.createdAt = t0
        favorite.syncGeneration = 2
        context.insert(favorite)

        context.insert(QuickLogDose(
            substance: "Alcohol", route: .insufflation, amount: 13, unit: "g", sortOrder: 2.5, lastUsedAt: t0,
            volumeML: 330, abv: 5, drinkName: "IPA", emoji: "🍺", substanceUID: "uid-alcohol", isomer: "d",
            releaseForm: "XR", saltForm: "HCl", productName: "Brand",
        ))

        let stock = InventoryItem(
            id: UUID(), substance: "Caffeine", saltForm: "citrate", isomer: "D", productName: "Brand",
            displayNameSnapshot: "Dexcaffeine", unit: "tabs", trackingStart: t0,
            lowStockThreshold: 5, baselineQuantity: 30, doseSize: 2, unitStrengthMG: 10, packSize: 30,
            manualEvents: [ManualEvent(kind: .restock, amount: 12, date: t1, note: "bought", setsBaseline: true)],
            createdAt: t0, sortOrder: 2,
        )
        stock.sharedWith = [UUID(), UUID()]
        context.insert(stock)

        let profile = UserProfileRecord(
            disclosureTierRaw: UserProfile.casual.rawValue, bodyWeightKg: 61.5, weightSourceRaw: "manual",
            grapefruitLoggingEnabled: true, aldh2Deficient: true, libraryModeRaw: LibraryMode.medical.rawValue,
            cyp2d6StatusRaw: MetabolizerStatus.poor.rawValue,
            cyp2c19StatusRaw: MetabolizerStatus.rapid.rawValue,
            cyp2c9StatusRaw: MetabolizerStatus.intermediate.rawValue,
            bedtimeMinutes: 22 * 60 + 30,
            wakeMinutes: 6 * 60 + 30,
            sleepScheduleSourceRaw: "manual",
        )
        profile.syncGeneration = 3
        context.insert(profile)

        side.customs.add(CustomSubstanceEntry(
            name: "2-MMC", displayName: "mmc", category: .stimulant, defaultRoute: .insufflation, unit: "µg",
            notes: "custom notes", doses: DoseRange(common: 5 ... 10, heavy: 30),
            duration: DurationProfile(
                onset: DurationRange(min: 5, max: 15), comeup: nil, peak: DurationRange(min: 30, max: 90),
                offset: nil, afterglow: nil, total: DurationRange(min: 120, max: 240),
            ),
            halfLifeMinutes: 180,
            routeOverrides: [
                .insufflation: RouteOverride(
                    doses: DoseRange(common: 5 ... 10, heavy: 30),
                    duration: DurationProfile(
                        onset: DurationRange(min: 5, max: 15), comeup: nil, peak: DurationRange(min: 30, max: 90),
                        offset: nil, afterglow: nil, total: DurationRange(min: 120, max: 240),
                    ),
                ),
                .oral: RouteOverride(
                    unit: "mg",
                    doses: DoseRange(common: 60 ... 100, heavy: 200),
                    duration: DurationProfile(
                        onset: DurationRange(min: 20, max: 40), comeup: nil, peak: DurationRange(min: 60, max: 120),
                        offset: nil, afterglow: nil, total: DurationRange(min: 240, max: 360),
                    ),
                ),
            ],
            interactionClasses: [.stimulant, .serotonergic],
            createdAt: t0,
        ))
        side.customs.add(CustomSubstanceEntry(
            name: "Co-codamol", category: .opioid, defaultRoute: .oral, unit: "tablet",
            components: [
                CombinationComponent(substance: "Paracetamol", amountPerUnit: 500, unit: "mg", route: .oral),
                CombinationComponent(substance: "Codeine", amountPerUnit: 30, unit: "mg", route: .oral),
            ],
            createdAt: t0,
        ))

        context.insert(CustomDrinkPreset(
            name: "House red", emoji: "🍷", strengthABV: 13.5, volumeML: 175, substanceName: "wine",
            sortOrder: 2, createdAt: t0,
        ))
        context.insert(CustomUnitPreset(
            substanceName: "Lisdexamfetamine", label: "capsule", amountPerUnit: 30, unit: "µg", sortOrder: 1, createdAt: t0,
        ))

        let prefs = NotificationPreferences()
        prefs.masterEnabled = false
        prefs.hydrationEnabled = true
        prefs.sleepEnabled = true
        prefs.phaseEnabled = true
        prefs.cumulativeEnabled = true
        prefs.routineEnabled = false
        prefs.routineFollowUpEnabled = false
        prefs.inventoryEnabled = false
        prefs.checkInEnabled = true
        prefs.quietHoursEnabled = true
        prefs.quietHoursStartMinutes = 22 * 60
        prefs.quietHoursEndMinutes = 6 * 60
        prefs.routineTimeSensitive = false
        prefs.routineFollowUpTimeSensitive = false
        prefs.cumulativeTimeSensitive = false
        prefs.askAgainDefaultMinutes = [7, 14]
        prefs.syncGeneration = 4
        context.insert(prefs)

        let occurrence = RoutineOccurrence(
            routineName: "Morning", substance: "Sertraline", substanceUID: "uid-sertraline", route: .sublingual,
            dueDay: t0, slotMinutes: 480,
        )
        occurrence.state = .skipped
        occurrence.satisfyingEntryID = drink.id
        occurrence.syncGeneration = 5
        context.insert(occurrence)

        context.insert(LabMeasurement(
            id: UUID(), date: t0, analyteKey: "testosterone", value: 512, inputUnit: "nmol/L", esterID: "cypionate",
            excludedFromCalibration: true, note: "fasted", createdAt: t1,
        ))

        let page = DiaryPage(dayKey: "2026-09-14", writtenAt: t1)
        page.starting = 2
        page.focus = 4
        page.energy = 3
        page.mood = 5
        page.appetite = 1
        page.sleep = 2
        page.note = "A longer break after lunch"
        page.routineReviewed = true
        page.syncGeneration = 3
        context.insert(page)
        context.insert(Appointment(id: UUID(), date: t1, who: "Dr. Example", questions: ["Afternoons?"], createdAt: t0))

        let color = SubstanceColor(substance: "Caffeine", tint: P3Color(red: 0.1, green: 0.2, blue: 0.3), usesDefault: false)
        color.syncGeneration = 6
        context.insert(color)
        try context.save()

        for setting in ExportedSettings.all where setting.key != unsetKey {
            side.settings.defaults(setting.domain).set(sampleValue(for: setting), forKey: setting.key)
        }
        let reordered = side.sources.sourcePreferences()
        let count = reordered.count
        side.sources.restoreSourcePreferences(reordered.enumerated().map { index, pref in
            .init(slug: pref.slug, priority: count - index, enabled: index % 3 != 0)
        })
    }

    /// Different data on the importing side, so the replace has something to
    /// wipe and every setting has something to overwrite or remove.
    private func seedJunk(_ side: Side) throws {
        side.context.insert(DoseEntry(substance: "Junk", amount: 1, timestamp: t1))
        side.context.insert(LabMeasurement(value: 1))
        side.context.insert(CustomUnitPreset(substanceName: "junk", label: "scoop", amountPerUnit: 1))
        side.context.insert(UserProfileRecord(bodyWeightKg: 99))
        side.customs.add(CustomSubstanceEntry(name: "2-MMC", notes: "stale"))
        try side.context.save()
        for setting in ExportedSettings.all {
            let defaults = side.settings.defaults(setting.domain)
            switch setting.kind {
            case .bool: defaults.set(false, forKey: setting.key)
            case .int: defaults.set(1, forKey: setting.key)
            case .double: defaults.set(9.5, forKey: setting.key)
            case .string: defaults.set("junk", forKey: setting.key)
            case .strings: defaults.set(["junk"], forKey: setting.key)
            case .data: defaults.set(Data("junk".utf8), forKey: setting.key)
            }
        }
        side.sources.setSource(side.sources.sourcePreferences()[0].slug, enabled: false)
    }

    // MARK: Comparison

    private func compare<M: PersistentModel>(
        _ type: M.Type, _ checks: [FieldCheck<M>], source: Side, target: Side,
        where predicate: Predicate<M>? = nil, key: (M) -> String,
    ) throws {
        let before = try source.context.fetch(FetchDescriptor<M>(predicate: predicate))
        let after = try target.context.fetch(FetchDescriptor<M>(predicate: predicate))
        let name = "\(type)"
        #expect(!before.isEmpty, "\(name) was not seeded")
        #expect(before.count == after.count, "\(name): \(before.count) rows exported, \(after.count) restored")
        let restored = Dictionary(after.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
        for row in before {
            guard let match = restored[key(row)] else {
                Issue.record("\(name) \(key(row)) did not come back")
                continue
            }
            for check in checks where !check.same(row, match) {
                Issue.record("\(name).\(check.name) differs after the round-trip")
            }
        }
    }

    /// Each checked field must hold a non-default value in at least one seeded
    /// row — otherwise a dropped field would restore to its default and the
    /// comparison would still pass.
    private func expectNonDefault<M: PersistentModel>(_ checks: [FieldCheck<M>], rows: [M], default blank: M) {
        for check in checks where rows.allSatisfy({ check.same($0, blank) }) {
            Issue.record("\(M.self).\(check.name) is seeded with its default value")
        }
    }

    @Test
    func `every exported item and setting survives export, wipe and replace`() throws {
        let source = try makeSide()
        let target = try makeSide()
        defer {
            tearDown(source)
            tearDown(target)
        }
        try seed(source)
        try seedJunk(target)

        let data = try DataExportImport.exportJSON(context: source.context, customStore: source.customs, settings: source.settings)

        try DataExportImport.deleteAll(context: target.context)
        target.customs.resetAfterDeletion()
        try DataExportImport.importJSON(
            data: data, context: target.context, customStore: target.customs, mode: .replace, settings: target.settings,
        )
        try target.context.save()

        try compare(DoseEntry.self, Fields.doseEntry, source: source, target: target) { $0.id.uuidString }
        try compare(Session.self, Fields.session, source: source, target: target) { $0.id.uuidString }
        try compare(SessionNote.self, Fields.sessionNote, source: source, target: target) { $0.id.uuidString }
        try compare(SessionAudienceMember.self, Fields.sessionAudienceMember, source: source, target: target) {
            "\($0.session?.id.uuidString ?? "none")/\($0.person.uuidString)"
        }
        try compare(DailyDoseItem.self, Fields.dailyDoseItem, source: source, target: target) { $0.substance }
        try compare(FavoriteSubstance.self, Fields.favorite, source: source, target: target) { $0.substance }
        try compare(QuickLogDose.self, Fields.quickLogDose, source: source, target: target) { $0.key }
        try compare(InventoryItem.self, Fields.inventoryItem, source: source, target: target) { $0.id.uuidString }
        try compare(UserProfileRecord.self, Fields.profile, source: source, target: target) { _ in "profile" }
        try compare(CustomSubstanceRecord.self, Fields.customSubstance, source: source, target: target) { $0.name }
        try compare(CustomDrinkPreset.self, Fields.drinkPreset, source: source, target: target) { $0.name }
        try compare(CustomUnitPreset.self, Fields.unitPreset, source: source, target: target) { $0.label }
        try compare(NotificationPreferences.self, Fields.notificationPreferences, source: source, target: target) { _ in "prefs" }
        try compare(RoutineOccurrence.self, Fields.routineOccurrence, source: source, target: target) { $0.substance }
        try compare(LabMeasurement.self, Fields.labMeasurement, source: source, target: target) { $0.id.uuidString }
        try compare(DiaryPage.self, Fields.diaryPage, source: source, target: target) { $0.dayKey }
        try compare(Appointment.self, Fields.appointment, source: source, target: target) { $0.id.uuidString }
        // Picked colors only: the import mints a class-color row for every
        // substance it brings in that has none, and those are generated here.
        try compare(
            SubstanceColor.self, Fields.substanceColor, source: source, target: target,
            where: #Predicate { $0.usesDefault == false },
        ) { $0.substance }

        for setting in ExportedSettings.all {
            let before = source.settings.defaults(setting.domain).object(forKey: setting.key)
            let after = target.settings.defaults(setting.domain).object(forKey: setting.key)
            if setting.key == unsetKey {
                #expect(after == nil, "\(setting.key) is unset on the source but survived the replace")
            } else {
                #expect((before as? NSObject) == (after as? NSObject), "setting \(setting.key) differs after the round-trip")
            }
        }
        #expect(source.sources.sourcePreferences() == target.sources.sourcePreferences())
        #expect(!source.sources.sourcePreferencesAreDefault())
    }

    @Test
    func `the seed puts a non-default value in every exported field`() throws {
        let side = try makeSide()
        defer { tearDown(side) }
        try seed(side)
        let context = side.context
        try expectNonDefault(Fields.doseEntry, rows: context.fetch(FetchDescriptor()), default: DoseEntry(substance: "", amount: 0, timestamp: .distantPast))
        try expectNonDefault(Fields.session, rows: context.fetch(FetchDescriptor()), default: Session(startDate: .distantPast))
        try expectNonDefault(Fields.sessionNote, rows: context.fetch(FetchDescriptor()), default: SessionNote(timestamp: .distantPast))
        try expectNonDefault(Fields.sessionAudienceMember, rows: context.fetch(FetchDescriptor()), default: SessionAudienceMember(person: UUID()))
        try expectNonDefault(Fields.dailyDoseItem, rows: context.fetch(FetchDescriptor()), default: DailyDoseItem(substance: "", amount: 0))
        try expectNonDefault(Fields.favorite, rows: context.fetch(FetchDescriptor()), default: FavoriteSubstance(substance: ""))
        try expectNonDefault(
            Fields.quickLogDose, rows: context.fetch(FetchDescriptor()),
            default: QuickLogDose(substance: "", route: .oral, amount: 0, unit: "mg", sortOrder: 0, lastUsedAt: .distantPast),
        )
        try expectNonDefault(Fields.inventoryItem, rows: context.fetch(FetchDescriptor()), default: InventoryItem(trackingStart: .distantPast, createdAt: .distantPast))
        try expectNonDefault(Fields.profile, rows: context.fetch(FetchDescriptor()), default: UserProfileRecord())
        try expectNonDefault(Fields.customSubstance, rows: context.fetch(FetchDescriptor()), default: CustomSubstanceRecord(CustomSubstanceEntry(name: "", createdAt: .distantPast)))
        try expectNonDefault(Fields.drinkPreset, rows: context.fetch(FetchDescriptor()), default: CustomDrinkPreset(name: "", strengthABV: 5, createdAt: .distantPast))
        try expectNonDefault(Fields.unitPreset, rows: context.fetch(FetchDescriptor()), default: CustomUnitPreset(substanceName: "", label: "", amountPerUnit: 0, createdAt: .distantPast))
        try expectNonDefault(Fields.notificationPreferences, rows: context.fetch(FetchDescriptor()), default: NotificationPreferences())
        try expectNonDefault(Fields.routineOccurrence, rows: context.fetch(FetchDescriptor()), default: RoutineOccurrence(substance: "", route: .oral, dueDay: .distantPast))
        try expectNonDefault(Fields.labMeasurement, rows: context.fetch(FetchDescriptor()), default: LabMeasurement(date: .distantPast, createdAt: .distantPast))
        try expectNonDefault(Fields.diaryPage, rows: context.fetch(FetchDescriptor()), default: DiaryPage(dayKey: "", writtenAt: .distantPast))
        try expectNonDefault(Fields.appointment, rows: context.fetch(FetchDescriptor()), default: Appointment(date: .distantPast, createdAt: .distantPast))
        try expectNonDefault(
            Fields.substanceColor, rows: context.fetch(FetchDescriptor()),
            default: SubstanceColor(substance: "", tint: P3Color(red: 0, green: 0, blue: 0), usesDefault: true),
        )
    }

    @Test
    func `a merge fills only what the importing install has not set`() throws {
        let source = try makeSide()
        let target = try makeSide()
        defer {
            tearDown(source)
            tearDown(target)
        }
        try seed(source)
        let data = try DataExportImport.exportJSON(context: source.context, customStore: source.customs, settings: source.settings)

        let chosen = UserProfileRecord(bodyWeightKg: 80, weightSourceRaw: "manual")
        target.context.insert(chosen)
        target.context.insert(NotificationPreferences())
        target.settings.appGroup.set(false, forKey: "stackRedoses")
        try target.context.save()

        try DataExportImport.importJSON(data: data, context: target.context, customStore: target.customs, settings: target.settings)
        try DataExportImport.importJSON(data: data, context: target.context, customStore: target.customs, settings: target.settings)

        // A choice made here stays; an untouched record and unset keys take the file's.
        #expect(try target.context.fetch(FetchDescriptor<UserProfileRecord>()).map(\.bodyWeightKg) == [80])
        let prefs = try #require(try target.context.fetch(FetchDescriptor<NotificationPreferences>()).first)
        #expect(prefs.quietHoursEnabled)
        #expect(target.settings.appGroup.object(forKey: "stackRedoses") as? Bool == false)
        #expect(target.settings.appGroup.string(forKey: "skin") == "value-skin")
        #expect(target.sources.sourcePreferences() == source.sources.sourcePreferences())

        // Importing twice added nothing.
        #expect(try target.context.fetchCount(FetchDescriptor<LabMeasurement>()) == 1)
        #expect(try target.context.fetchCount(FetchDescriptor<QuickLogDose>()) == 1)
        #expect(try target.context.fetchCount(FetchDescriptor<CustomUnitPreset>()) == 1)
        #expect(try target.context.fetchCount(FetchDescriptor<CustomDrinkPreset>()) == 1)
        #expect(try target.context.fetchCount(FetchDescriptor<RoutineOccurrence>()) == 1)
        #expect(try target.context.fetchCount(FetchDescriptor<NotificationPreferences>()) == 1)
        #expect(try target.context.fetchCount(FetchDescriptor<SessionNote>()) == 2)
    }

    @Test
    func `a restored favorite keeps its generation, a restored med gets a fresh sync id`() throws {
        let source = try makeSide()
        let target = try makeSide()
        defer {
            tearDown(source)
            tearDown(target)
        }
        try seed(source)
        let med = try #require(try source.context.fetch(FetchDescriptor<DailyDoseItem>()).first)
        let favorite = try #require(try source.context.fetch(FetchDescriptor<FavoriteSubstance>()).first)
        #expect(favorite.syncGeneration == 2)
        let data = try DataExportImport.exportJSON(context: source.context, customStore: source.customs, settings: source.settings)

        try DataExportImport.importJSON(
            data: data, context: target.context, customStore: target.customs, mode: .replace, settings: target.settings,
        )

        let restoredMed = try #require(try target.context.fetch(FetchDescriptor<DailyDoseItem>()).first)
        let restoredFavorite = try #require(try target.context.fetch(FetchDescriptor<FavoriteSubstance>()).first)
        #expect(restoredMed.syncID != med.syncID)
        #expect(restoredFavorite.syncGeneration == 2)
    }

    @Test
    func `a file written before these sections imports and leaves them alone`() throws {
        let target = try makeSide()
        defer { tearDown(target) }
        target.settings.appGroup.set(true, forKey: "stackRedoses")
        let data = Data(#"{"piruExportVersion": 2, "sessions": [], "favorites": [{"substance": "Caffeine", "createdAt": 1700000000000}]}"#.utf8)

        try DataExportImport.importJSON(data: data, context: target.context, customStore: target.customs, mode: .replace, settings: target.settings)

        let favorite = try #require(try target.context.fetch(FetchDescriptor<FavoriteSubstance>()).first)
        #expect(favorite.createdAt == t0)
        #expect(favorite.sortOrder == 0)
        #expect(favorite.syncGeneration == 0)
        #expect(target.settings.appGroup.object(forKey: "stackRedoses") as? Bool == true)
        #expect(target.sources.sourcePreferencesAreDefault())
    }
}
