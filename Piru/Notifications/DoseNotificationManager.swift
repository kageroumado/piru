import Foundation
import SwiftData
import UserNotifications

/// Single owner of dose-related local notifications and the *conditions*
/// under which they should exist.
///
/// Views report entry lifecycle events — logged, time edited, deleted — and
/// the manager reconciles the pending-notification queue to match.
/// `SessionNotificationScheduler` keeps the PK timing math and message copy; nothing
/// outside this type should pair a schedule call with its matching cancel by
/// hand — a missed cancel is exactly how stale "Stay hydrated" reminders
/// survived a backdate edit.
@MainActor
enum DoseNotificationManager {
    // MARK: - Authorization + category registry

    /// The single OS-permission entry point: invoked from the
    /// management screen's header and onboarding's reminders step — never
    /// lazily from a scheduling path.
    static func requestAuthorization() async -> Bool {
        await SessionNotificationScheduler.requestPermissionIfNeeded()
    }

    /// Register every notification category once at launch.
    ///
    /// Actions: routine + follow-up get **Log** (opens the pre-filled Quick
    /// Log, same landing as the body tap) and **Skip Today** (a background
    /// action — marks the occurrences skipped and cancels the remaining
    /// re-asks *without launching the UI*, so dismissing a nag is
    /// friction-free). Inventory gets **Restock** (opens the item's form via deep link).
    static func registerCategories() {
        let log = UNNotificationAction(
            identifier: logActionID,
            title: String(localized: "Log"),
            options: [.foreground],
        )
        let skip = UNNotificationAction(
            identifier: skipTodayActionID,
            title: String(localized: "Skip Today"),
            options: [],
        )
        let restock = UNNotificationAction(
            identifier: restockActionID,
            title: String(localized: "Restock"),
            options: [.foreground],
        )
        let addNote = UNNotificationAction(
            identifier: addNoteActionID,
            title: String(localized: "Add Note"),
            options: [.foreground],
        )

        var categories: Set<UNNotificationCategory> = []
        for identifier in [routineCategoryID, routineFollowUpCategoryID] {
            categories.insert(UNNotificationCategory(
                identifier: identifier, actions: [log, skip], intentIdentifiers: [], options: [],
            ))
        }
        categories.insert(UNNotificationCategory(
            identifier: inventoryCategoryID, actions: [restock], intentIdentifiers: [], options: [],
        ))
        categories.insert(UNNotificationCategory(
            identifier: CheckInScheduler.categoryID, actions: [addNote], intentIdentifiers: [], options: [],
        ))
        for identifier in [
            SessionNotificationScheduler.hydrationCategoryID,
            SessionNotificationScheduler.sleepCategoryID,
            SessionNotificationScheduler.cumulativeCategoryID,
            SessionNotificationScheduler.phaseCategoryID,
            MorningCheckInReminder.categoryID,
        ] {
            categories.insert(UNNotificationCategory(
                identifier: identifier, actions: [], intentIdentifiers: [], options: [],
            ))
        }
        UNUserNotificationCenter.current().setNotificationCategories(categories)
    }

    nonisolated static let routineCategoryID = "routine"
    nonisolated static let routineFollowUpCategoryID = "routineFollowUp"
    nonisolated static let inventoryCategoryID = "inventory"

    nonisolated static let logActionID = "piru.action.log"
    nonisolated static let skipTodayActionID = "piru.action.skipToday"
    nonisolated static let restockActionID = "piru.action.restock"
    nonisolated static let addNoteActionID = "piru.action.addNote"

    // MARK: - Dose lifecycle

    /// Schedule the wellness + phase set and run the cumulative-dose check for a
    /// freshly logged dose. Doses logged in the past schedule nothing —
    /// every fire time is computed from the dose time and past intervals are
    /// skipped.
    static func doseLogged(entry: DoseEntry, recentEntries: [DoseEntry]) {
        let resolved = scheduleTimingReminders(for: entry, recentEntries: recentEntries)

        // A dose of unknown amount adds nothing to a running total, and a total
        // it is part of is not one worth alerting on.
        guard !entry.isUnknownDose else { return }
        let (total, totalUnit, shouldAlert) = SessionNotificationScheduler.checkCumulativeDose(
            substanceName: entry.substance,
            newAmount: entry.amount,
            unit: entry.unit,
            route: entry.route,
            releaseForm: entry.releaseForm,
            doseTime: entry.timestamp,
            existingEntries: recentEntries,
        )
        guard shouldAlert else { return }
        SessionNotificationScheduler.scheduleCumulativeDoseNotification(
            entryID: entry.id,
            substanceName: entry.substance,
            totalAmount: total,
            unit: totalUnit,
            category: resolved.substance?.category,
            doseTime: entry.timestamp,
            displayName: resolved.displayName,
        )
    }

    /// Resolve the dose's substance, duration, and display brand, then arm the
    /// timing reminders both a fresh log and a re-time share: wellness and phase. Returns
    /// the resolved trio so a caller can layer its own alert (the
    /// cumulative-dose check) without repeating the heavy substance lookup.
    @discardableResult
    private static func scheduleTimingReminders(
        for entry: DoseEntry,
        recentEntries: [DoseEntry],
    ) -> (substance: Substance?, duration: DurationProfile?, displayName: String?) {
        let substance = library(for: entry)
        // The envelope the reminders are timed from — a named ER product's own
        // authored one ("Concerta" peaks hours after Ritalin would), the base
        // route profile otherwise: the same precedence the live session and
        // the timeline draw from, so a phase alert lands where the curve says.
        let duration = ActiveSessionManager.resolveDuration(substance: substance, entry: entry)
        // The name to *show* in copy — the brand the dose was logged as
        // ("Concerta"), so a notification never reverts to "Methylphenidate".
        let displayName = DoseTitle.resolve(for: entry)

        SessionNotificationScheduler.scheduleWellnessNotifications(
            entryID: entry.id,
            category: substance?.category,
            doseTime: entry.timestamp,
            duration: duration,
            recentStimHours: SessionNotificationScheduler.stimulantSessionHours(from: recentEntries),
        )
        SessionNotificationScheduler.schedulePhaseNotifications(
            entryID: entry.id,
            substanceName: entry.substance,
            doseTime: entry.timestamp,
            duration: duration,
            displayName: displayName,
        )
        return (substance, duration, displayName)
    }

    /// The dose moved in time (edit, retime, move-to-session), or its logged meal
    /// changed and moved its phases: wellness and phase reminders were scheduled
    /// for the old time, so cancel those and reschedule from the new time. A dose
    /// moved into the past schedules nothing, so a backdated dose never pings
    /// "Stay hydrated" at its original fire times.
    static func doseRescheduled(
        entry: DoseEntry,
        previousTimestamp: Date,
        mealChanged: Bool = false,
        recentEntries: [DoseEntry] = [],
    ) {
        guard previousTimestamp != entry.timestamp || mealChanged else { return }
        cancelDoseNotifications(entryID: entry.id)
        scheduleTimingReminders(for: entry, recentEntries: recentEntries)
    }

    /// The dose is gone — so are its pending reminders.
    static func doseDeleted(entryID: UUID) {
        cancelDoseNotifications(entryID: entryID)
    }

    private static func cancelDoseNotifications(entryID: UUID) {
        SessionNotificationScheduler.cancelWellnessNotifications(entryID: entryID)
        SessionNotificationScheduler.cancelPhaseNotifications(entryID: entryID)
    }

    private static func library(for entry: DoseEntry) -> Substance? {
        SubstanceLibrary.lookup(entry.substance.lowercased())
    }

    // MARK: - Med reminders

    /// Reconcile the med reminders from the store. The one entry point every
    /// "something med-relevant changed" site calls — med edits, dose commits,
    /// app foreground. Runs the occurrence reconciler first, so follow-up
    /// cancellation reads the durable record rather than re-inferring
    /// over raw dose scans.
    static func syncMedReminders(in context: ModelContext) {
        guard !context.container.isLaunchFallback, remindsFromCurrentJournal else { return }
        RoutineOccurrenceService.reconcile(in: context)
        scheduleMedReminders(in: context)
        pushMedsToWatch()
    }

    /// ``syncMedReminders(in:)`` for launch and foreground: the reconcile's
    /// decision runs on ``DatabaseActor`` first, and the main-context
    /// reconcile (its fetches and its save) happens only when that decision
    /// found something to write. The reminder schedule is refreshed either way.
    static func syncMedRemindersIfNeeded(container: ModelContainer) async {
        // The launch's temporary store lists no meds, and scheduling from it
        // would withdraw every routine reminder (``ModelContainer/isLaunchFallback``).
        guard !container.isLaunchFallback, remindsFromCurrentJournal else { return }
        if await RoutineOccurrenceService.needsReconcile(container: container) {
            RoutineOccurrenceService.reconcile(in: container.mainContext)
            // Only a changed day changes the watch's checklist; the watch session
            // pushes once of its own as it activates at launch.
            pushMedsToWatch()
        }
        scheduleMedReminders(in: container.mainContext)
    }

    /// Whether the journal the running code works in (``ProfileScope/currentID``)
    /// schedules reminders: every journal of this device's does. A linked
    /// journal is the sharer's mirror, whether on screen as a linked profile or
    /// picked with the For chip: its meds are the sharer's, and scheduling from
    /// it would put them in place of the owner's (``DoseLogService/takesBookkeeping(_:)``).
    /// The owner's reminders keep rolling from the owner's store meanwhile
    /// (``AppLaunch/syncOtherProfilesReminders(directory:)``).
    private static var remindsFromCurrentJournal: Bool {
        let current = ProfileScope.currentID
        return DoseLogService.takesBookkeeping(current) && ProfileScope.linkedProfile?.id != current
    }

    /// The watch's My Meds checklist comes from the phone's manifest, and a med
    /// added, edited or deleted, a Skip Today, or a new day changes it without a
    /// dose: the reminder resyncs refresh the watch too.
    private static func pushMedsToWatch() {
        #if os(iOS)
            PhoneSyncCoordinator.shared.pushManifest()
        #endif
    }

    private static func scheduleMedReminders(in context: ModelContext) {
        let items = (try? context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []
        let satisfied = RoutineOccurrenceService.satisfiedSlotKeys(in: context)
        let askAgainDefault = (try? context.fetch(FetchDescriptor<NotificationPreferences>()))?
            .first?.askAgainDefaultMinutes ?? [10]
        // The rotation's next site per injected med, read here because the
        // scheduler below works over plain values.
        var nextSites: [String: InjectionSite] = [:]
        for item in items where InjectionSite.applies(to: item.route) {
            nextSites[item.substance] = InjectionSiteHistory.suggestedNext(
                substance: item.substance, route: item.route, in: context,
            )
        }
        let lastDoses = lastDoseAnchors(for: items, in: context)
        syncMedReminders(
            items: items, satisfiedSlots: satisfied, askAgainDefault: askAgainDefault,
            nextSites: nextSites, lastDoses: lastDoses,
        )
    }

    /// Most recent matching logged dose, up to `now`, per shifting-interval med
    /// (keyed by `DailyDoseItem.syncID`): the only schedules whose reminders
    /// count from the last dose (``MedSchedule/nextIntervalReminderDates(intervalHours:frequency:intervalDays:shiftsFromLastDose:startDate:reminderTimesMinutes:lastDose:satisfiedSlots:satisfiedToday:limit:now:calendar:boundaryHour:)``).
    /// Reads the journal newest first, only as far back as the oldest of those
    /// last doses, and nothing when no med shifts.
    static func lastDoseAnchors(
        for items: [DailyDoseItem],
        in context: ModelContext,
        now: Date = .now,
    ) -> [UUID: MedSchedule.LastDoseAnchor] {
        let shifting = items.filter(\.usesShiftingInterval)
        guard !shifting.isEmpty else { return [:] }
        let products = CustomSubstanceStore.shared.productMeds
        let matchers = shifting.map { AdherenceCalculator.MedMatcher($0, products: products) }
        let doses = AdherenceCalculator.newestDoses(
            in: context, through: now, accepting: matchers.map { matcher in { matcher.matches($0) } },
        )
        var anchors: [UUID: MedSchedule.LastDoseAnchor] = [:]
        for (item, dose) in zip(shifting, doses) {
            guard let dose else { continue }
            anchors[item.syncID] = MedSchedule.LastDoseAnchor(timestamp: dose.timestamp, timeZoneIdentifier: dose.timeZoneIdentifier)
        }
        return anchors
    }

    /// ``lastDoseAnchors(for:in:now:)`` over doses already in hand.
    static func lastDoseAnchors(
        for items: [DailyDoseItem],
        entries: [DoseEntry],
        now: Date = .now,
    ) -> [UUID: MedSchedule.LastDoseAnchor] {
        let shifting = items.filter(\.usesShiftingInterval)
        guard !shifting.isEmpty else { return [:] }
        let products = CustomSubstanceStore.shared.productMeds
        let sorted = entries
            .filter { $0.timestamp <= now }
            .sorted { $0.timestamp > $1.timestamp }
        var anchors: [UUID: MedSchedule.LastDoseAnchor] = [:]
        for item in shifting {
            let matcher = AdherenceCalculator.MedMatcher(item, products: products)
            if let match = sorted.first(where: { matcher.matches($0) }) {
                anchors[item.syncID] = MedSchedule.LastDoseAnchor(
                    timestamp: match.timestamp,
                    timeZoneIdentifier: match.timeZoneIdentifier,
                )
            }
        }
        return anchors
    }

    /// Mark a notification's remaining due slots skipped for today and cancel
    /// their follow-ups — the "Skip Today" action. `target` is the request's
    /// ``skipTargetUserInfoKey`` payload: `slot|<slotKey>` for one med's
    /// reminder, `group|<groupSlug>` for a grouped quiet-med reminder (the
    /// group expands to its members' slot keys at action time, so a med edited
    /// after scheduling still resolves correctly). Runs headless (no UI
    /// launch); `container` is the store of the profile the reminder belongs
    /// to, the active one (``modelContainer``) when `nil`.
    static func skipMedsToday(target: String, container: ModelContainer? = nil) {
        guard let context = (container ?? modelContainer)?.mainContext else { return }
        if target.hasPrefix("slot|") {
            RoutineOccurrenceService.skipToday(slotKeys: [String(target.dropFirst(5))], in: context)
        } else if target.hasPrefix("group|"), let group = MedTimeGroup(slug: String(target.dropFirst(6))) {
            let items = (try? context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []
            var keys: Set<String> = []
            for item in items where item.isQuiet && !item.isAsNeeded {
                for time in item.reminderTimesMinutes where MedTimeGroup.group(forMinutes: time) == group {
                    keys.insert(RoutineOccurrenceService.slotKey(
                        substance: item.substance, substanceUID: item.substanceUID,
                        route: item.route, slotMinutes: time,
                    ))
                }
            }
            RoutineOccurrenceService.skipToday(slotKeys: keys, in: context)
        }
        syncMedReminders(in: context)
    }

    /// The app's shared container, set once at launch — the notification
    /// delegate's background actions (Skip Today) have no view hierarchy to
    /// pull a context from.
    static var modelContainer: ModelContainer?

    /// What one reminder slot says and where it leads, shared by its primary
    /// and its follow-ups. `anchor` is the slot's identifier fragment.
    struct SlotNotice {
        let anchor: String
        let title: String
        let body: String
        let followUpBody: String
        let threadID: String
        let skipTarget: String
        let deepLink: String?
        /// Quiet-tier request: delivered `.passive` (no sound, no buzz, no
        /// lock-screen wake) with a low `relevanceScore`.
        let quiet: Bool
    }

    /// One planned primary reminder, snapshotted as plain values.
    struct PrimaryRequest {
        let identifier: String
        let notice: SlotNotice
        let timeMinutes: Int
        /// `nil` = a repeating daily calendar trigger at ``timeMinutes``; a
        /// date = a one-shot on one due day (see
        /// ``primaryFirings(timeMinutes:everyDay:isDue:satisfiedToday:now:calendar:boundaryHour:)``).
        let fireDate: Date?
    }

    /// Reconcile the med reminders:
    /// one notification per (med × reminder time) for regular meds, and ONE
    /// grouped notification per time-of-day for daily quiet meds ("Morning
    /// supplements (4)", firing at the group's earliest time) — the Quiet
    /// tier's whole point, and what keeps many supplements from eating the
    /// 64-pending-request cap. Plus their snooze-style follow-ups.
    ///
    /// A slot whose occurrence today is logged or skipped gets no reminder
    /// and no re-ask today, however early the dose was logged
    /// (``primaryFirings(timeMinutes:everyDay:isDue:satisfiedToday:now:calendar:boundaryHour:)``).
    ///
    /// **Follow-ups** ("still need to log?") can't be repeating triggers:
    /// cancelling today's re-ask would cancel every future day's too. So they
    /// are materialized as one-shot requests over a short rolling horizon
    /// (``followUpHorizonDays``), re-derived on every sync. The cadence is the
    /// med's Ask Again override when set, else the global default.
    private static func syncMedReminders(
        items: [DailyDoseItem],
        satisfiedSlots: Set<String>,
        askAgainDefault: [Int],
        nextSites: [String: InjectionSite],
        lastDoses: [UUID: MedSchedule.LastDoseAnchor] = [:],
    ) {
        // With the type disabled, the sync degrades to a sweep: clear
        // anything pending, schedule nothing. Per-med `remind` flags stay
        // untouched so re-enabling the type re-arms them.
        let remindersAllowed = NotificationPreferencesStore.allows(.routine)
        let hidesNames = PrivacySettings.hidesReminderNames()
        let hidesDetails = NotificationDisclosure.hidesNewContent()
        let profile = ProfileScope.currentID
        let alarmPlan = MedAlarmManager.planAlarms(
            items: items,
            satisfiedSlots: satisfiedSlots,
            lastDoses: lastDoses,
            remindersAllowed: remindersAllowed,
            hidesNames: hidesNames,
            hidesDetails: hidesDetails,
            profileID: profile,
        )
        let plan = planMedRequests(
            items: items, satisfiedSlots: satisfiedSlots, askAgainDefault: askAgainDefault,
            nextSites: nextSites, lastDoses: lastDoses,
            remindersAllowed: remindersAllowed,
            followUpsAllowed: remindersAllowed && NotificationPreferencesStore.allows(.routineFollowUp),
            hidesNames: hidesNames,
            alarmDeliveryActive: MedAlarmManager.canDeliverAlarms,
        )
        #if os(iOS)
            let earliestResync = [plan.resyncAfter, alarmPlan.resyncAfter].compactMap(\.self).min()
            if let earliestResync {
                requestReminderResync(after: earliestResync)
            }
        #endif

        let generation = JournalResetGeneration.current()
        let primariesToAdd = plan.primaries
        let followUpsToAdd = plan.followUps
        // Read now, with the profile, so a switch before the task runs
        // cannot point the sweep at another profile's requests.
        let sweepPrefixes = [NotificationType.routine.identifierPrefix, NotificationType.routineFollowUp.identifierPrefix]
        // A newer plan supersedes the one still being applied: the older stops at
        // its next request, and this one waits for it, so the two never interleave.
        let previous = pendingReplacement
        previous?.cancel()
        pendingReplacement = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await ProfileScope.$pinned.withValue(profile) {
                await replaceMedRequests(
                    primaries: primariesToAdd, followUps: followUpsToAdd,
                    sweepPrefixes: sweepPrefixes, generation: generation,
                )
                guard !Task.isCancelled else { return }
                await MedAlarmManager.applyPlan(alarmPlan, profileID: profile, generation: generation)
            }
        }
    }

    /// The latest sync's request replacement, awaited by a background resync
    /// so its task completes only once the new requests are in.
    static var pendingReplacement: Task<Void, Never>?

    /// What one sync schedules, within ``medRequestBudget``.
    struct MedRequestPlan {
        var primaries: [PrimaryRequest] = []
        var followUps: [FollowUpRequest] = []
        /// When a resync can put back a daily slot's repeating trigger that
        /// one-shots stand in for (``primaryFirings(timeMinutes:everyDay:isDue:satisfiedToday:now:calendar:boundaryHour:)``).
        var resyncAfter: Date?

        var count: Int {
            primaries.count + followUps.count
        }
    }

    /// What a reminder is titled when its medication's name is hidden
    /// (``PrivacySettings/hidesReminderNames(defaults:)``).
    static var unnamedTitle: String {
        String(localized: "Time for your dose")
    }

    /// The med reminders and re-asks for `items`, as plain values. With
    /// `hidesNames` every notice says the same three words and no name, amount
    /// or injection site.
    static func planMedRequests(
        items: [DailyDoseItem],
        satisfiedSlots: Set<String>,
        askAgainDefault: [Int],
        nextSites: [String: InjectionSite] = [:],
        lastDoses: [UUID: MedSchedule.LastDoseAnchor] = [:],
        remindersAllowed: Bool = true,
        followUpsAllowed: Bool = true,
        hidesNames: Bool = false,
        alarmDeliveryActive: Bool = MedAlarmManager.canDeliverAlarms,
        now: Date = .now,
    ) -> MedRequestPlan {
        var primaries: [PrimaryRequest] = []
        var followUps: [FollowUpRequest] = []
        var resyncAfter: Date?
        let calendar = Calendar.current
        let today = calendar.journalDay(for: now)

        /// One slot's reminder and its re-asks: the primary (a repeating
        /// trigger, or one-shots on its due days) and the follow-ups over the
        /// rolling horizon, both leaving out today's when `satisfied`.
        func appendRequests(
            for notice: SlotNotice, timeMinutes: Int, cadence: [Int],
            everyDay: Bool, isDue: (Date) -> Bool, satisfied: Bool,
            includePrimary: Bool = true,
        ) {
            if includePrimary {
                if let firings = primaryFirings(
                    timeMinutes: timeMinutes, everyDay: everyDay, isDue: isDue, satisfiedToday: satisfied, now: now,
                ) {
                    // One-shots standing in for a daily slot's repeating trigger:
                    // the first sync after today's slot time (or after the first
                    // one-shot, for a med not started yet) puts the trigger back.
                    if everyDay {
                        let todaysFiring = calendar.date(ofSlot: timeMinutes, inJournalDay: today)
                        let restorable = satisfied && todaysFiring > now ? todaysFiring : firings.first?.fireDate
                        if let restorable {
                            resyncAfter = min(resyncAfter ?? restorable, restorable)
                        }
                    }
                    for firing in firings {
                        primaries.append(PrimaryRequest(
                            identifier: NotificationType.routine.identifier(anchor: notice.anchor, ordinal: firing.dayKey),
                            notice: notice, timeMinutes: timeMinutes, fireDate: firing.fireDate,
                        ))
                    }
                } else {
                    primaries.append(PrimaryRequest(
                        identifier: NotificationType.routine.identifier(anchor: notice.anchor),
                        notice: notice, timeMinutes: timeMinutes, fireDate: nil,
                    ))
                }
            }

            guard followUpsAllowed, !cadence.isEmpty else { return }
            let slots = followUpFireDates(
                timeMinutes: timeMinutes, offsets: cadence, days: followUpHorizonDays,
                skipToday: satisfied, isDue: isDue, now: now,
            )
            // Re-asks are silenced inside the quiet window (safety warnings
            // and user-timed primaries are exempt).
            for slot in slots where !NotificationPreferencesStore.isInQuietHours(slot.fireDate) {
                followUps.append(FollowUpRequest(
                    identifier: NotificationType.routineFollowUp.identifier(
                        anchor: notice.anchor,
                        ordinal: "\(slot.dayKey).\(slot.ordinal)",
                    ),
                    title: notice.title,
                    body: notice.followUpBody,
                    threadID: notice.threadID,
                    skipTarget: notice.skipTarget,
                    deepLink: notice.deepLink,
                    fireDate: slot.fireDate,
                    quiet: notice.quiet,
                ))
            }
        }

        if remindersAllowed {
            let scheduled = items.filter(\.hasConfiguredReminder)

            /// Per-(med × time) scheduling, frequency-aware: a daily med gets
            /// a repeating calendar trigger, every other cadence one-shots on
            /// its next due days, so a med is never reminded on a day it is
            /// not due. Used for regular meds and for non-daily quiet meds
            /// (which can't ride the daily repeating group).
            func schedulePerMed(_ item: DailyDoseItem) {
                // An `if`, not `??`: its autoclosure is MainActor-isolated
                // (displayName is), and capturing the non-Sendable @Model in it
                // trips strict concurrency's `sending` check under the Release
                // compile.
                let name = if let productName = item.productName {
                    productName
                } else {
                    CustomSubstanceStore.shared.displayName(for: item.substance)
                }
                let doseText = "\(item.amount.doseFormatted) \(item.unit.unitDisplay(for: item.amount))"
                let cadence = item.askAgainOverrideMinutes ?? askAgainDefault
                let schedule = (
                    start: item.startDate, frequency: item.frequency,
                    days: item.frequencyDays, interval: item.frequencyIntervalDays,
                )
                let isDue = { (day: Date) in
                    MedSchedule.isDue(
                        startDate: schedule.start, frequency: schedule.frequency,
                        frequencyDays: schedule.days, intervalDays: schedule.interval, on: day,
                    )
                }
                if item.isHourlyInterval || item.usesShiftingInterval {
                    let effectiveTimes: [Int]
                    let isWindowShifting: Bool
                    let windowCutoff: Int?
                    if item.hasDailyWindow, let cutoff = item.cutoffMinutes, let lead = item.preCutoffReminderMinutes {
                        effectiveTimes = [MedSchedule.preCutoffReminderMinutes(
                            cutoffMinutes: cutoff,
                            leadMinutes: lead,
                            windowStartMinutes: item.windowStartMinutes,
                        )]
                        isWindowShifting = true
                        windowCutoff = cutoff
                    } else {
                        effectiveTimes = item.reminderTimesMinutes
                        isWindowShifting = false
                        windowCutoff = nil
                    }
                    let satisfiedMinutes: Set<Int> = Set(effectiveTimes.filter { time in
                        let key = RoutineOccurrenceService.slotKey(
                            substance: item.substance, substanceUID: item.substanceUID,
                            route: item.route, slotMinutes: isWindowShifting ? nil : time,
                        )
                        return satisfiedSlots.contains(key)
                    })
                    let anySatisfied = satisfiedSlots.contains(RoutineOccurrenceService.slotKey(
                        substance: item.substance, substanceUID: item.substanceUID,
                        route: item.route, slotMinutes: nil,
                    ))
                    let firings = MedSchedule.nextIntervalReminderDates(
                        intervalHours: item.intervalHours,
                        frequency: item.frequency,
                        intervalDays: item.frequencyIntervalDays,
                        shiftsFromLastDose: item.shiftsFromLastDose,
                        startDate: item.startDate,
                        reminderTimesMinutes: effectiveTimes,
                        lastDose: lastDoses[item.syncID],
                        satisfiedSlots: satisfiedMinutes,
                        satisfiedToday: isWindowShifting ? anySatisfied : false,
                        limit: duePrimariesPerSlot,
                        now: now,
                        calendar: calendar,
                    )
                    let deliveredByAlarm = alarmDeliveryActive && item.useAlarm && !item.isQuiet
                    let intervalBody = if let cutoff = windowCutoff {
                        if let site = nextSites[item.substance] {
                            String(localized: "Take \(name): \(doseText) by \(ClockTime.text(cutoff)). Next: \(site.inlineLabel).")
                        } else {
                            String(localized: "Take \(name): \(doseText) by \(ClockTime.text(cutoff)).")
                        }
                    } else if let site = nextSites[item.substance] {
                        String(localized: "Time to log \(name): \(doseText). Next: \(site.inlineLabel).")
                    } else {
                        String(localized: "Time to log \(name): \(doseText).")
                    }
                    for fireDate in firings {
                        let slotMin = MedSchedule.clockMinutes(of: fireDate, calendar: calendar)
                        let occSlot: Int? = isWindowShifting ? nil : slotMin
                        let slotKey = RoutineOccurrenceService.slotKey(
                            substance: item.substance, substanceUID: item.substanceUID,
                            route: item.route, slotMinutes: occSlot,
                        )
                        if calendar.journalDay(for: fireDate) == today, satisfiedSlots.contains(slotKey) {
                            continue
                        }
                        let anchor = "\(anchorSlug(for: item)).\(item.sortOrder).interval.\(Int(fireDate.timeIntervalSince1970))"
                        let notice = SlotNotice(
                            anchor: anchor,
                            title: hidesNames ? unnamedTitle : name,
                            body: hidesNames ? "" : intervalBody,
                            followUpBody: hidesNames
                                ? String(localized: "Still need to log it?") : String(localized: "Still need to log \(name)?"),
                            threadID: medThreadIdentifier(anchor: anchorSlug(for: item)),
                            skipTarget: "slot|\(slotKey)",
                            deepLink: groupDeepLink(slug: MedTimeGroup.group(forMinutes: slotMin).slug)?.absoluteString,
                            quiet: item.isQuiet,
                        )
                        if !deliveredByAlarm {
                            primaries.append(PrimaryRequest(
                                identifier: NotificationType.routine.identifier(anchor: anchor),
                                notice: notice,
                                timeMinutes: slotMin,
                                fireDate: fireDate,
                            ))
                        }
                        if followUpsAllowed, !cadence.isEmpty {
                            let maxOffset: Int? = windowCutoff.map { cutoff in
                                max(0, Calendar.journalMinutes(ofSlot: cutoff) - Calendar.journalMinutes(ofSlot: slotMin))
                            }
                            for (ordinal, offset) in cadence.enumerated() where offset > 0 {
                                if let maxOffset, offset >= maxOffset { continue }
                                let followUpDate = fireDate.addingTimeInterval(TimeInterval(offset * 60))
                                guard followUpDate > now, !NotificationPreferencesStore.isInQuietHours(followUpDate) else { continue }
                                followUps.append(FollowUpRequest(
                                    identifier: NotificationType.routineFollowUp.identifier(anchor: anchor, ordinal: "\(ordinal)"),
                                    title: notice.title,
                                    body: notice.followUpBody,
                                    threadID: notice.threadID,
                                    skipTarget: notice.skipTarget,
                                    deepLink: notice.deepLink,
                                    fireDate: followUpDate,
                                    quiet: notice.quiet,
                                ))
                            }
                        }
                    }
                    return
                }
                if item.hasDailyWindow, let cutoff = item.cutoffMinutes, let lead = item.preCutoffReminderMinutes {
                    let fireTime = MedSchedule.preCutoffReminderMinutes(
                        cutoffMinutes: cutoff,
                        leadMinutes: lead,
                        windowStartMinutes: item.windowStartMinutes,
                    )
                    let slotKey = RoutineOccurrenceService.slotKey(
                        substance: item.substance, substanceUID: item.substanceUID,
                        route: item.route, slotMinutes: nil,
                    )
                    let cutoffText = ClockTime.text(cutoff)
                    let windowBody = if let site = nextSites[item.substance] {
                        String(localized: "Take \(name): \(doseText) by \(cutoffText). Next: \(site.inlineLabel).")
                    } else {
                        String(localized: "Take \(name): \(doseText) by \(cutoffText).")
                    }
                    let notice = SlotNotice(
                        anchor: "\(anchorSlug(for: item)).\(item.sortOrder).window.\(cutoff)",
                        title: hidesNames ? unnamedTitle : name,
                        body: hidesNames ? "" : windowBody,
                        followUpBody: hidesNames
                            ? String(localized: "Still need to log it?") : String(localized: "Still need to log \(name)?"),
                        threadID: medThreadIdentifier(anchor: anchorSlug(for: item)),
                        skipTarget: "slot|\(slotKey)",
                        deepLink: groupDeepLink(slug: MedTimeGroup.group(forMinutes: item.windowStartMinutes ?? cutoff).slug)?.absoluteString,
                        quiet: item.isQuiet,
                    )
                    let cutoffJournal = Calendar.journalMinutes(ofSlot: cutoff)
                    let fireJournal = Calendar.journalMinutes(ofSlot: fireTime)
                    let maxFollowUpOffset = max(0, cutoffJournal - fireJournal)
                    let windowCadence = cadence.filter { $0 > 0 && $0 < maxFollowUpOffset }
                    let deliveredByAlarm = alarmDeliveryActive && item.useAlarm && !item.isQuiet
                    appendRequests(
                        for: notice, timeMinutes: fireTime, cadence: windowCadence,
                        everyDay: item.frequency == .daily, isDue: isDue,
                        satisfied: satisfiedSlots.contains(slotKey),
                        includePrimary: !deliveredByAlarm,
                    )
                    return
                }
                // An injected med names the rotation's next site, so the
                // reminder answers "which side?" before the app is open.
                let body = if let site = nextSites[item.substance] {
                    String(localized: "Time to log \(name): \(doseText). Next: \(site.inlineLabel).")
                } else {
                    String(localized: "Time to log \(name): \(doseText).")
                }
                for time in item.reminderTimesMinutes.sorted() {
                    let slotKey = RoutineOccurrenceService.slotKey(
                        substance: item.substance, substanceUID: item.substanceUID,
                        route: item.route, slotMinutes: time,
                    )
                    let notice = SlotNotice(
                        // `sortOrder` disambiguates two meds sharing an identity
                        // + route + time — without it their requests collide to
                        // one identifier and the second silently wins.
                        anchor: "\(anchorSlug(for: item)).\(item.sortOrder).\(time)",
                        title: hidesNames ? unnamedTitle : name,
                        body: hidesNames ? "" : body,
                        // A question, deliberately — a follow-up re-asks, it
                        // never implies the dose was taken or scolds.
                        followUpBody: hidesNames
                            ? String(localized: "Still need to log it?") : String(localized: "Still need to log \(name)?"),
                        threadID: medThreadIdentifier(anchor: anchorSlug(for: item)),
                        skipTarget: "slot|\(slotKey)",
                        deepLink: groupDeepLink(slug: MedTimeGroup.group(forMinutes: time).slug)?.absoluteString,
                        quiet: item.isQuiet,
                    )
                    let deliveredByAlarm = alarmDeliveryActive && item.useAlarm && !item.isQuiet
                    appendRequests(
                        for: notice, timeMinutes: time, cadence: cadence,
                        everyDay: item.frequency == .daily, isDue: isDue,
                        satisfied: satisfiedSlots.contains(slotKey),
                        includePrimary: !deliveredByAlarm,
                    )
                }
            }

            // Regular meds: one primary per (med × time), frequency-aware.
            for item in scheduled where !item.isQuiet {
                schedulePerMed(item)
            }

            // Quiet meds: one grouped repeating primary per time-of-day
            // group, firing at the group's earliest reminder time. Only
            // daily-frequency meds can ride a repeating group; non-daily
            // quiet meds (a weekly B12, say) fall back to their own
            // due-day one-shots — at their cadence that's one quiet
            // notification a week, not spam.
            // A daily quiet med that has not started yet takes its own
            // one-shot too, so the group never reminds it early.
            let quiet = scheduled.filter(\.isQuiet)
            let dailyQuiet = quiet.filter {
                $0.frequency == .daily && !$0.hasDailyWindow && !$0.isHourlyInterval && !$0.usesShiftingInterval
                    && AdherenceCalculator.isDue($0, on: today)
            }
            for item in quiet where !dailyQuiet.contains(where: { $0 === item }) {
                schedulePerMed(item)
            }
            for group in MedTimeGroup.allCases {
                let members: [(item: DailyDoseItem, time: Int)] = dailyQuiet.flatMap { item in
                    item.reminderTimesMinutes
                        .filter { MedTimeGroup.group(forMinutes: $0) == group }
                        .map { (item, $0) }
                }
                guard let fireTime = members.map(\.time).min() else { continue }
                let names = members.map { $0.item.productName ?? CustomSubstanceStore.shared.displayName(for: $0.item.substance) }
                let uniqueNames = names.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                let groupLabel = String(localized: group.label)
                let title = String(localized: "\(groupLabel) supplements (\(uniqueNames.count))")
                let anchor = "group.\(group.slug)"
                let allSatisfied = members.allSatisfy { member in
                    satisfiedSlots.contains(RoutineOccurrenceService.slotKey(
                        substance: member.item.substance, substanceUID: member.item.substanceUID,
                        route: member.item.route, slotMinutes: member.time,
                    ))
                }
                let notice = SlotNotice(
                    anchor: anchor,
                    title: hidesNames ? unnamedTitle : title,
                    body: hidesNames ? "" : uniqueNames.joined(separator: ", "),
                    followUpBody: hidesNames
                        ? String(localized: "Still need to log it?")
                        : String(localized: "Still need your \(groupLabel.localizedLowercase) supplements?"),
                    threadID: medThreadIdentifier(anchor: anchor),
                    skipTarget: "group|\(group.slug)",
                    deepLink: groupDeepLink(slug: group.slug)?.absoluteString,
                    quiet: true,
                )
                appendRequests(
                    for: notice, timeMinutes: fireTime, cadence: askAgainDefault,
                    everyDay: true, isDue: { _ in true }, satisfied: allSatisfied,
                )
            }
        }

        return trimmed(
            MedRequestPlan(primaries: primaries, followUps: followUps, resyncAfter: resyncAfter),
            now: now, calendar: calendar,
        )
    }

    /// Make the pending med requests `primaries` and `followUps`, bailing out
    /// the moment Delete Everything moves the journal generation on or a newer
    /// plan supersedes this one. A request already pending as planned stays as
    /// it is, so a reminder is never missing while the rest are written; one
    /// that changed is added over itself, and one no longer planned is removed.
    private static func replaceMedRequests(
        primaries primariesToAdd: [PrimaryRequest],
        followUps followUpsToAdd: [FollowUpRequest],
        sweepPrefixes: [String],
        generation: Int,
    ) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        guard JournalResetGeneration.current() == generation, !Task.isCancelled else { return }

        // Requests added before permission is granted deliver once allowed;
        // permission is requested only from the management screen's header.
        var planned: [(request: UNNotificationRequest, fireDate: Date?)] = []
        for primary in primariesToAdd {
            let notice = primary.notice
            let content = medReminderContent(
                title: notice.title,
                body: notice.body,
                type: .routine,
                category: routineCategoryID,
                threadID: notice.threadID,
                skipTarget: notice.skipTarget,
                deepLink: notice.deepLink,
                quiet: notice.quiet,
            )
            if let fireDate = primary.fireDate {
                guard fireDate > .now else { continue }
                planned.append((NotificationDisclosure.oneShot(identifier: primary.identifier, content: content, atClockTimeOf: fireDate), fireDate))
            } else {
                var components = DateComponents()
                components.hour = primary.timeMinutes / 60
                components.minute = primary.timeMinutes % 60
                planned.append((UNNotificationRequest(
                    identifier: primary.identifier,
                    content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: true),
                ), nil))
            }
        }
        for followUp in followUpsToAdd {
            guard followUp.fireDate > .now else { continue }
            let content = medReminderContent(
                title: followUp.title,
                body: followUp.body,
                type: .routineFollowUp,
                category: routineFollowUpCategoryID,
                threadID: followUp.threadID,
                skipTarget: followUp.skipTarget,
                deepLink: followUp.deepLink,
                quiet: followUp.quiet,
            )
            planned.append((NotificationDisclosure.oneShot(
                identifier: followUp.identifier, content: content, atClockTimeOf: followUp.fireDate,
            ), followUp.fireDate))
        }

        let pendingMeds = pending.filter { request in sweepPrefixes.contains { request.identifier.hasPrefix($0) } }
        let changes = MedRequestFingerprint.changes(
            pending: pendingMeds.map(MedRequestFingerprint.init),
            planned: planned.map { MedRequestFingerprint($0.request) },
        )
        if !changes.remove.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: changes.remove)
        }
        for (request, fireDate) in planned where changes.add.contains(request.identifier) {
            guard JournalResetGeneration.current() == generation, !Task.isCancelled else { return }
            if let fireDate, fireDate <= .now { continue }
            try? await center.add(request)
            if JournalResetGeneration.current() != generation {
                center.removePendingNotificationRequests(withIdentifiers: [request.identifier])
                return
            }
        }
    }

    /// What a med request says and when it fires, as compared between the
    /// pending queue and a new plan: every field ``medReminderContent(title:body:type:category:threadID:skipTarget:deepLink:quiet:)``
    /// and the trigger set. Two requests alike in all of them are the same reminder.
    nonisolated struct MedRequestFingerprint: Equatable {
        enum Trigger: Equatable {
            case calendar(DateComponents, repeats: Bool)
            /// A trigger a pending request cannot be compared by (an interval
            /// counts from whenever it is read back); never equal to another.
            case incomparable
        }

        let identifier: String
        let title: String
        let subtitle: String
        let body: String
        let category: String
        let thread: String
        let interruptionLevel: UInt
        let relevanceScore: Double
        let hasSound: Bool
        let userInfo: NSDictionary
        let trigger: Trigger

        init(_ request: UNNotificationRequest) {
            let content = request.content
            identifier = request.identifier
            title = content.title
            subtitle = content.subtitle
            body = content.body
            category = content.categoryIdentifier
            thread = content.threadIdentifier
            interruptionLevel = content.interruptionLevel.rawValue
            relevanceScore = content.relevanceScore
            hasSound = content.sound != nil
            userInfo = NSDictionary(dictionary: content.userInfo)
            trigger = if let calendar = request.trigger as? UNCalendarNotificationTrigger {
                .calendar(calendar.dateComponents, repeats: calendar.repeats)
            } else {
                .incomparable
            }
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            guard lhs.trigger != .incomparable, rhs.trigger != .incomparable else { return false }
            return lhs.identifier == rhs.identifier && lhs.title == rhs.title && lhs.subtitle == rhs.subtitle
                && lhs.body == rhs.body && lhs.category == rhs.category && lhs.thread == rhs.thread
                && lhs.interruptionLevel == rhs.interruptionLevel && lhs.relevanceScore == rhs.relevanceScore
                && lhs.hasSound == rhs.hasSound && lhs.userInfo.isEqual(rhs.userInfo) && lhs.trigger == rhs.trigger
        }

        /// The pending identifiers to remove and the planned ones to add to turn
        /// `pending` into `planned`. A planned identifier listed twice is the
        /// later request, as adding both in order would leave it.
        static func changes(pending: [Self], planned: [Self]) -> (add: Set<String>, remove: [String]) {
            var latest: [String: Self] = [:]
            for request in planned {
                latest[request.identifier] = request
            }
            let pendingByID = Dictionary(pending.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
            let add = Set(latest.values.filter { pendingByID[$0.identifier] != $0 }.map(\.identifier))
            let remove = pendingByID.keys.filter { latest[$0] == nil }.sorted()
            return (add, remove)
        }
    }

    /// How many days of one-shot follow-ups to keep materialized. Deliberately
    /// short: every app open / dose commit / routine edit rolls the horizon
    /// forward, and a small window limits pressure on iOS's 64-pending-request
    /// cap — though many routines × follow-ups can still approach it, and iOS
    /// drops the overflow silently (primaries enqueue first, so re-asks are
    /// what would drop). If the app isn't opened for this many days the
    /// primary (repeating) reminder still fires — only the re-asks pause.
    private static let followUpHorizonDays = 3

    /// How many upcoming due days a non-daily med materializes one-shot
    /// primaries for. Two keeps the next reminder scheduled across even a
    /// monthly gap without opening the app, at trivial budget cost.
    nonisolated static let duePrimariesPerSlot = 2

    /// How many one-shots stand in for a daily slot's repeating trigger once
    /// today's dose is logged ahead of its time: the next three days'. The
    /// first sync after today's slot time restores the repeating trigger, and
    /// a background refresh is requested for then (``MedRequestPlan/resyncAfter``);
    /// three days cover someone who logs from the widget, which never syncs,
    /// and whom iOS grants no background refresh. ``medRequestBudget`` keeps
    /// the total inside iOS's pending-request limit.
    nonisolated static let skippedDayPrimaries = 3

    /// The most pending requests the med reminders take. iOS keeps 64 per
    /// app, shared with session check-ins, cumulative-dose and inventory
    /// requests, and does not promise which it drops past that.
    nonisolated static let medRequestBudget = 48

    /// The most re-asks within ``medRequestBudget``: they are the
    /// compressible tail, and the rolling horizon brings a trimmed one back
    /// as its day approaches.
    nonisolated static let maxFollowUpRequests = 30

    /// `plan` within ``medRequestBudget``, nearest first: every primary that
    /// fits, then the nearest re-asks up to ``maxFollowUpRequests``. A
    /// repeating primary counts once, at its next firing.
    static func trimmed(_ plan: MedRequestPlan, now: Date, calendar: Calendar) -> MedRequestPlan {
        func nextFiring(_ primary: PrimaryRequest) -> Date {
            primary.fireDate ?? calendar.nextDate(
                after: now,
                matching: DateComponents(hour: primary.timeMinutes / 60, minute: primary.timeMinutes % 60),
                matchingPolicy: .nextTime,
            ) ?? .distantFuture
        }
        var result = plan
        result.primaries = Array(plan.primaries.sorted { nextFiring($0) < nextFiring($1) }.prefix(medRequestBudget))
        let room = min(maxFollowUpRequests, medRequestBudget - result.primaries.count)
        result.followUps = Array(plan.followUps.sorted { $0.fireDate < $1.fireDate }.prefix(max(0, room)))
        return result
    }

    /// The primary reminders of one slot as one-shot firings, or `nil` for one
    /// repeating daily calendar trigger at `timeMinutes`.
    ///
    /// A repeating trigger cannot skip a day, so an `everyDay` slot keeps one
    /// only while there is nothing to skip: the med is due today, and today's
    /// occurrence is still open or its time has passed. Once today's
    /// occurrence is logged or skipped before its time (`satisfiedToday`), or
    /// while the med's start date is still ahead, the next
    /// ``skippedDayPrimaries`` due firings are one-shots. Every
    /// other cadence is one-shots on its next ``duePrimariesPerSlot`` due days,
    /// scanned far enough ahead to find two of the longest cadence's.
    ///
    /// Days are journal days, the days My Meds lists: `isDue` is asked about
    /// the journal day, and a slot before Day Starts At fires after midnight at
    /// the end of the day it belongs to.
    nonisolated static func primaryFirings(
        timeMinutes: Int,
        everyDay: Bool,
        isDue: (Date) -> Bool,
        satisfiedToday: Bool,
        now: Date,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> [(dayKey: String, fireDate: Date)]? {
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        let todaysFiring = calendar.date(ofSlot: timeMinutes, inJournalDay: today, boundaryHour: boundaryHour)
        if everyDay, isDue(today), !(satisfiedToday && todaysFiring > now) { return nil }
        let limit = everyDay ? skippedDayPrimaries : duePrimariesPerSlot
        var firings: [(dayKey: String, fireDate: Date)] = []
        var day = today
        for _ in 0 ... 2 * DoseFrequency.intervalRange.upperBound {
            defer { day = calendar.journalDay(after: day) }
            guard !(satisfiedToday && day == today), isDue(day) else { continue }
            let firing = calendar.date(ofSlot: timeMinutes, inJournalDay: day, boundaryHour: boundaryHour)
            guard firing > now else { continue }
            firings.append((dayKey(of: day, in: calendar), firing))
            if firings.count == limit { break }
        }
        return firings
    }

    /// The `yyyyMMdd` key of a journal day, the per-day part of a one-shot's
    /// identifier.
    private nonisolated static func dayKey(of day: Date, in calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d%02d%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// A med's stable identifier fragment: its identity key plus route,
    /// sanitized to the notification-identifier grammar's alphabet.
    private static func anchorSlug(for item: DailyDoseItem) -> String {
        let raw = "\(item.identityKey)-\(item.route.rawValue)".lowercased()
        let sanitized = raw.map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return String(sanitized)
    }

    private nonisolated static func medThreadIdentifier(anchor: String) -> String {
        "piru.notif.thread.med.\(anchor)"
    }

    /// Shared content for a med reminder and its snooze-style follow-up: both
    /// carry the skip target for the Skip Today action, share the med's (or
    /// quiet group's) notification thread so re-asks stack under the reminder
    /// they follow, and fire time-sensitive when the user allows it.
    ///
    /// Quiet-tier requests cooperate with the system instead of re-implementing
    /// it: `.passive` delivery — silent, no
    /// lock-screen wake — is the quiet contract, and it's what iOS's
    /// opt-in Scheduled Summary was built to batch. `relevanceScore` orders a
    /// summary stack: primary reminders outrank re-asks outrank quiet groups.
    private nonisolated static func medReminderContent(
        title: String,
        body: String,
        type: NotificationType,
        category: String,
        threadID: String,
        skipTarget: String,
        deepLink: String?,
        quiet: Bool,
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent(
            title: title, body: body, category: category,
            threadIdentifier: threadID,
            sound: quiet ? nil : .default,
            interruptionLevel: quiet ? .passive : NotificationPreferencesStore.interruptionLevel(for: type),
        )
        content.relevanceScore = quiet ? 0.3 : (type == .routine ? 1.0 : 0.6)
        content.userInfo[skipTargetUserInfoKey] = skipTarget
        if let deepLink { content.userInfo[deepLinkUserInfoKey] = deepLink }
        return content
    }

    /// One planned follow-up notification, snapshotted as plain values.
    struct FollowUpRequest {
        let identifier: String
        let title: String
        let body: String
        let threadID: String
        let skipTarget: String
        let deepLink: String?
        let fireDate: Date
        /// See ``PrimaryRequest/quiet``.
        var quiet = false
    }

    /// The one-shot fire slots for a slot's follow-ups over the rolling
    /// horizon: `timeMinutes + offset` on each due one of the next `days`
    /// journal days, dropping already-past times and (when `skipToday`) all of
    /// the current journal day's.
    nonisolated static func followUpFireDates(
        timeMinutes: Int,
        offsets: [Int],
        days: Int,
        skipToday: Bool,
        isDue: (Date) -> Bool = { _ in true },
        now: Date,
        calendar: Calendar = .current,
        boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> [(dayKey: String, ordinal: Int, fireDate: Date)] {
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        var slots: [(dayKey: String, ordinal: Int, fireDate: Date)] = []
        var day = today
        for _ in 0 ..< max(0, days) {
            defer { day = calendar.journalDay(after: day) }
            guard !(skipToday && day == today), isDue(day) else { continue }
            let firing = calendar.date(ofSlot: timeMinutes, inJournalDay: day, boundaryHour: boundaryHour)
            let key = dayKey(of: day, in: calendar)
            for (ordinal, offset) in offsets.enumerated() {
                let fireDate = firing.addingTimeInterval(TimeInterval(offset * 60))
                guard fireDate > now else { continue }
                slots.append((dayKey: key, ordinal: ordinal, fireDate: fireDate))
            }
        }
        return slots
    }

    // MARK: - Inventory low-stock

    /// Deliver a one-shot low-stock (or out-of-stock) alert for an inventory
    /// item. De-duping is owned by `InventoryService` via the item's
    /// `lowStockNotified` flag, so this just builds and posts the request.
    ///
    /// Delivered immediately (`trigger: nil`); iOS suppresses banners while the
    /// app is foregrounded — the alert then surfaces on the Lock/Home screen the
    /// next time the user leaves the app, which is the intended "you've run low"
    /// nudge for a threshold crossed by an in-app log.
    static func inventoryLowStock(
        substance: String,
        remaining: Double,
        unit: String,
        isOut: Bool,
        itemID: UUID,
    ) {
        guard NotificationPreferencesStore.allows(.inventory) else { return }
        let content = UNMutableNotificationContent(
            title: isOut
                ? String(localized: "Out of \(substance)")
                : String(localized: "Running low on \(substance)"),
            body: isOut
                ? String(localized: "You're out of \(substance). Restock when you can.")
                : String(localized: "\(remaining.doseFormatted) \(unit) of \(substance) left."),
            category: inventoryCategoryID,
            threadIdentifier: inventoryThreadIdentifier,
        )
        content.userInfo[deepLinkUserInfoKey] = "\(DeepLink.scheme)://inventory/\(itemID.uuidString)"
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: inventoryNotificationIdentifier(itemID),
            content: content,
            trigger: nil,
        ))
    }

    /// Clear any pending or already-delivered low-stock alert for an item —
    /// called when the user stops tracking it, so a stale "running low" banner
    /// doesn't linger on the Lock Screen for something they no longer track.
    static func cancelInventoryLowStock(itemID: UUID) {
        let identifiers = [inventoryNotificationIdentifier(itemID)]
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private nonisolated static let inventoryThreadIdentifier = "piru.notif.thread.inventory"

    private static func inventoryNotificationIdentifier(_ id: UUID) -> String {
        NotificationType.inventory.identifier(anchor: id.uuidString)
    }

    // MARK: - Deep links

    nonisolated static let deepLinkUserInfoKey = "deepLink"
    /// Skip target carried on med-reminder + follow-up requests so the Skip
    /// Today action knows whose occurrences to mark without launching UI:
    /// `slot|<slotKey>` or `group|<groupSlug>`.
    nonisolated static let skipTargetUserInfoKey = "skipTarget"

    /// `piru://quicklog?routine=<groupSlug>` — lands in quick-log with that
    /// time-of-day group's meds staged (the query key stays `routine` for
    /// deep-link compatibility).
    private nonisolated static func groupDeepLink(slug: String) -> URL? {
        var components = URLComponents()
        components.scheme = DeepLink.scheme
        components.host = "quicklog"
        components.queryItems = [URLQueryItem(name: "routine", value: slug)]
        return components.url
    }
}

// MARK: - Notification Delegate

/// Routes notification taps. A notification carrying a `piru://` URL in
/// `userInfo[deepLink]` lands at that destination through the same codec the
/// URL scheme uses. Registered once at app init (the center holds the
/// delegate weakly, hence the shared instance).
final class DoseNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = DoseNotificationDelegate()

    /// The completion-handler variant, NOT the async one: UIKit runs its
    /// snapshot/state-restoration work synchronously when the handler is
    /// invoked and asserts it's on the main thread — the async variant resumes
    /// on the caller's (background) executor and crashes with SIGABRT in
    /// `_updateStateRestorationArchiveForBackgroundEvent`.
    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void,
    ) {
        // Extract before hopping — UNNotificationResponse is not Sendable.
        let actionIdentifier = response.actionIdentifier
        let userInfo = response.notification.request.content.userInfo
        let link = userInfo[DoseNotificationManager.deepLinkUserInfoKey] as? String
        let skipTarget = userInfo[DoseNotificationManager.skipTargetUserInfoKey] as? String
        // Whose journal the request is about, from its identifier.
        let profile = ProfileScope.profileID(fromNotificationIdentifier: response.notification.request.identifier)

        Task { @MainActor in
            // Skip Today answers the action itself, once its work is done.
            var answersNow = true
            defer {
                if answersNow { completionHandler() }
            }
            // A reminder of a profile the journal on screen does not hold
            // (the decoy is showing): the tap opens Piru as it stands and
            // goes no further.
            guard ProfileSwitcher.canOpen(profile) else { return }
            switch actionIdentifier {
            case DoseNotificationManager.skipTodayActionID:
                if let skipTarget {
                    answersNow = false
                    Self.skipToday(target: skipTarget, profile: profile, then: completionHandler)
                }
            // The body tap and every foreground action (Log, Restock, Add Note)
            // open that profile's journal, then land at the notification's deep
            // link; dismissals do nothing.
            case UNNotificationDefaultActionIdentifier,
                 DoseNotificationManager.logActionID,
                 DoseNotificationManager.restockActionID,
                 DoseNotificationManager.addNoteActionID:
                guard let link,
                      let url = URL(string: link),
                      let outcome = DeepLink.decode(url)
                else { return }
                // Through the one gate links take: while Piru is locked the
                // tap waits for the unlock, and a profile the journal on
                // screen then does not hold is not opened.
                ProfileSwitcher.open(DeepLink.tagging(url, profile: profile)) { _ in
                    CheckInScheduler.land(outcome, in: ProfileDirectory.shared.activeContainer.mainContext)
                }
            default:
                break
            }
        }
    }

    /// Skip Today runs headless: marks the occurrences in the reminder's own profile, cancels
    /// the remaining re-asks, and never launches the UI. Planning the reminders again resolves
    /// each med in the substance catalog, which a launch in the background has not loaded yet,
    /// so the skip waits for it and answers the action (`then`) after. Before the first unlock after a
    /// restart the journal can't be read yet: the action is answered at once, and the skip
    /// waits for the unlock.
    private static func skipToday(target: String, profile: UUID, then answer: @escaping @Sendable () -> Void) {
        guard ProtectedData.shared.isAvailable else {
            answer()
            ProtectedData.shared.onAvailable {
                Task(name: "Skip Today after the unlock") { await skip(target, profile: profile) }
            }
            return
        }
        Task(name: "Skip Today") {
            await skip(target, profile: profile)
            answer()
        }
    }

    private static func skip(_ target: String, profile: UUID) async {
        await SubstanceStore.shared.ensureAllLoaded()
        ProfileScope.$pinned.withValue(profile) {
            DoseNotificationManager.skipMedsToday(
                target: target, container: ProfileDirectory.shared.container(for: profile, writable: true),
            )
        }
    }
}
