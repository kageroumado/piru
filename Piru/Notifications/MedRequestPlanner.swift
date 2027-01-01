import Foundation

/// The med reminders and re-asks one sync schedules, as plain values: one
/// notification per (med × reminder time) for regular meds, one grouped notification
/// per time-of-day for daily quiet meds, and each slot's follow-ups over the rolling
/// horizon. One planner makes one plan, in ``plan(_:remindersAllowed:)``.
struct MedRequestPlanner {
    typealias SlotNotice = DoseNotificationManager.SlotNotice
    typealias PrimaryRequest = DoseNotificationManager.PrimaryRequest
    typealias FollowUpRequest = DoseNotificationManager.FollowUpRequest

    /// How many days of one-shot follow-ups to keep materialized. Deliberately
    /// short: every app open / dose commit / routine edit rolls the horizon
    /// forward, and a small window limits pressure on iOS's 64-pending-request
    /// cap — though many routines × follow-ups can still approach it, and iOS
    /// drops the overflow silently (primaries enqueue first, so re-asks are
    /// what would drop). If the app isn't opened for this many days the
    /// primary (repeating) reminder still fires — only the re-asks pause.
    private static let followUpHorizonDays = 3

    private let satisfiedSlots: Set<String>
    private let askAgainDefault: [Int]
    private let nextSites: [String: InjectionSite]
    private let lastDoses: [UUID: MedSchedule.LastDoseAnchor]
    private let followUpsAllowed: Bool
    private let hidesNames: Bool
    private let alarmDeliveryActive: Bool
    private let now: Date
    private let calendar = Calendar.current
    private let today: Date

    private var primaries: [PrimaryRequest] = []
    private var followUps: [FollowUpRequest] = []
    private var resyncAfter: Date?

    init(
        satisfiedSlots: Set<String>,
        askAgainDefault: [Int],
        nextSites: [String: InjectionSite],
        lastDoses: [UUID: MedSchedule.LastDoseAnchor],
        followUpsAllowed: Bool,
        hidesNames: Bool,
        alarmDeliveryActive: Bool,
        now: Date,
    ) {
        self.satisfiedSlots = satisfiedSlots
        self.askAgainDefault = askAgainDefault
        self.nextSites = nextSites
        self.lastDoses = lastDoses
        self.followUpsAllowed = followUpsAllowed
        self.hidesNames = hidesNames
        self.alarmDeliveryActive = alarmDeliveryActive
        self.now = now
        today = calendar.journalDay(for: now)
    }

    /// Every reminder for `items` (none when `remindersAllowed` is off), within
    /// ``DoseNotificationManager/medRequestBudget``.
    mutating func plan(_ items: [DailyDoseItem], remindersAllowed: Bool) -> DoseNotificationManager.MedRequestPlan {
        if remindersAllowed {
            let scheduled = items.filter(\.hasConfiguredReminder)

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
                scheduleQuietGroup(group, of: dailyQuiet)
            }
        }

        return DoseNotificationManager.trimmed(
            DoseNotificationManager.MedRequestPlan(primaries: primaries, followUps: followUps, resyncAfter: resyncAfter),
            now: now, calendar: calendar,
        )
    }

    /// One med's reminders, frequency-aware: a daily med gets a repeating calendar
    /// trigger, every other cadence one-shots on its next due days, so a med is never
    /// reminded on a day it is not due. Used for regular meds and for non-daily quiet
    /// meds (which can't ride the daily repeating group).
    private mutating func schedulePerMed(_ item: DailyDoseItem) {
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
        let med = Med(item: item, name: name, doseText: doseText, cadence: cadence, isDue: isDue)
        if item.isHourlyInterval || item.usesShiftingInterval {
            scheduleInterval(med)
            return
        }
        if item.hasDailyWindow, let cutoff = item.cutoffMinutes, let lead = item.preCutoffReminderMinutes {
            scheduleWindow(med, cutoff: cutoff, lead: lead)
            return
        }
        scheduleTimes(med)
    }

    /// What every branch of one med's scheduling reads about it.
    private struct Med {
        let item: DailyDoseItem
        let name: String
        let doseText: String
        let cadence: [Int]
        let isDue: (Date) -> Bool
    }

    /// An hourly or shifting-interval med: one-shots at its next interval firings,
    /// each with its own re-asks, the window's cutoff bounding both when it has one.
    private mutating func scheduleInterval(_ med: Med) {
        let (item, name, doseText, cadence) = (med.item, med.name, med.doseText, med.cadence)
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
            limit: DoseNotificationManager.duePrimariesPerSlot,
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
            let anchor = "\(Self.anchorSlug(for: item)).\(item.sortOrder).interval.\(Int(fireDate.timeIntervalSince1970))"
            let notice = SlotNotice(
                anchor: anchor,
                title: hidesNames ? DoseNotificationManager.unnamedTitle : name,
                body: hidesNames ? "" : intervalBody,
                followUpBody: hidesNames
                    ? String(localized: "Still need to log it?") : String(localized: "Still need to log \(name)?"),
                threadID: Self.medThreadIdentifier(anchor: Self.anchorSlug(for: item)),
                skipTarget: "slot|\(slotKey)",
                deepLink: Self.groupDeepLink(slug: MedTimeGroup.group(forMinutes: slotMin).slug)?.absoluteString,
                quiet: item.isQuiet,
            )
            primaries.append(PrimaryRequest(
                identifier: NotificationType.routine.identifier(anchor: anchor),
                notice: notice,
                timeMinutes: slotMin,
                fireDate: fireDate,
                underAlarm: deliveredByAlarm,
            ))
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
    }

    /// A med with a daily window: one reminder ahead of the cutoff, its re-asks
    /// ending before it.
    private mutating func scheduleWindow(_ med: Med, cutoff: Int, lead: Int) {
        let (item, name, doseText, cadence, isDue) = (med.item, med.name, med.doseText, med.cadence, med.isDue)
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
            anchor: "\(Self.anchorSlug(for: item)).\(item.sortOrder).window.\(cutoff)",
            title: hidesNames ? DoseNotificationManager.unnamedTitle : name,
            body: hidesNames ? "" : windowBody,
            followUpBody: hidesNames
                ? String(localized: "Still need to log it?") : String(localized: "Still need to log \(name)?"),
            threadID: Self.medThreadIdentifier(anchor: Self.anchorSlug(for: item)),
            skipTarget: "slot|\(slotKey)",
            deepLink: Self.groupDeepLink(slug: MedTimeGroup.group(forMinutes: item.windowStartMinutes ?? cutoff).slug)?.absoluteString,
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
            underAlarm: deliveredByAlarm,
        )
    }

    /// A med reminded at fixed times: one reminder per time.
    private mutating func scheduleTimes(_ med: Med) {
        let (item, name, doseText, cadence, isDue) = (med.item, med.name, med.doseText, med.cadence, med.isDue)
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
                anchor: "\(Self.anchorSlug(for: item)).\(item.sortOrder).\(time)",
                title: hidesNames ? DoseNotificationManager.unnamedTitle : name,
                body: hidesNames ? "" : body,
                // A question, deliberately — a follow-up re-asks, it
                // never implies the dose was taken or scolds.
                followUpBody: hidesNames
                    ? String(localized: "Still need to log it?") : String(localized: "Still need to log \(name)?"),
                threadID: Self.medThreadIdentifier(anchor: Self.anchorSlug(for: item)),
                skipTarget: "slot|\(slotKey)",
                deepLink: Self.groupDeepLink(slug: MedTimeGroup.group(forMinutes: time).slug)?.absoluteString,
                quiet: item.isQuiet,
            )
            let deliveredByAlarm = alarmDeliveryActive && item.useAlarm && !item.isQuiet
            appendRequests(
                for: notice, timeMinutes: time, cadence: cadence,
                everyDay: item.frequency == .daily, isDue: isDue,
                satisfied: satisfiedSlots.contains(slotKey),
                underAlarm: deliveredByAlarm,
            )
        }
    }

    /// One grouped repeating primary for the daily quiet meds reminded in `group`,
    /// firing at the group's earliest reminder time.
    private mutating func scheduleQuietGroup(_ group: MedTimeGroup, of dailyQuiet: [DailyDoseItem]) {
        let members: [(item: DailyDoseItem, time: Int)] = dailyQuiet.flatMap { item in
            item.reminderTimesMinutes
                .filter { MedTimeGroup.group(forMinutes: $0) == group }
                .map { (item, $0) }
        }
        guard let fireTime = members.map(\.time).min() else { return }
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
            title: hidesNames ? DoseNotificationManager.unnamedTitle : title,
            body: hidesNames ? "" : uniqueNames.joined(separator: ", "),
            followUpBody: hidesNames
                ? String(localized: "Still need to log it?")
                : String(localized: "Still need your \(groupLabel.localizedLowercase) supplements?"),
            threadID: Self.medThreadIdentifier(anchor: anchor),
            skipTarget: "group|\(group.slug)",
            deepLink: Self.groupDeepLink(slug: group.slug)?.absoluteString,
            quiet: true,
        )
        appendRequests(
            for: notice, timeMinutes: fireTime, cadence: askAgainDefault,
            everyDay: true, isDue: { _ in true }, satisfied: allSatisfied,
        )
    }

    /// One slot's reminder and its re-asks: the primary (a repeating
    /// trigger, or one-shots on its due days) and the follow-ups over the
    /// rolling horizon, both leaving out today's when `satisfied`. With
    /// `underAlarm` the primary goes out without a sound of its own
    /// (``DoseNotificationManager/PrimaryRequest/underAlarm``).
    private mutating func appendRequests(
        for notice: SlotNotice, timeMinutes: Int, cadence: [Int],
        everyDay: Bool, isDue: (Date) -> Bool, satisfied: Bool,
        underAlarm: Bool = false,
    ) {
        if let firings = DoseNotificationManager.primaryFirings(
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
                    notice: notice, timeMinutes: timeMinutes, fireDate: firing.fireDate, underAlarm: underAlarm,
                ))
            }
        } else {
            primaries.append(PrimaryRequest(
                identifier: NotificationType.routine.identifier(anchor: notice.anchor),
                notice: notice, timeMinutes: timeMinutes, fireDate: nil, underAlarm: underAlarm,
            ))
        }

        guard followUpsAllowed, !cadence.isEmpty else { return }
        let slots = DoseNotificationManager.followUpFireDates(
            timeMinutes: timeMinutes, offsets: cadence, days: Self.followUpHorizonDays,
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
