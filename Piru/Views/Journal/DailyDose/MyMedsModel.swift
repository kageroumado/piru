import SwiftData
import SwiftUI

/// The My Meds card's derived state: today's checkable slots and the
/// interaction warnings a tap has to clear before it logs. Held apart from the
/// card so a warning check doesn't re-evaluate every row, and so the card's own
/// `@State` stays limited to UI toggles.
@MainActor
@Observable
final class MyMedsModel {
    /// The warnings blocking `pendingSlots`, shown in the confirmation sheet.
    private(set) var interactionWarnings: [InteractionResult] = []
    /// The slots a blocked tap wants to log once the sheet is cleared — value
    /// snapshots, so a med deleted while the sheet is up is never read.
    private(set) var pendingSlots: [MyMedsCard.MedSlot] = []
    /// The time `pendingSlots` log at once cleared; `nil` logs them now.
    private(set) var pendingTimestamp: Date?

    /// Today's checkable dose slots: every med due this journal day, non-PRN,
    /// × one of its reminder times (or a single "anytime" slot), carrying the
    /// state its occurrence row records. Earliest slots first, on the
    /// journal-day clock (a 02:00 slot comes after 22:00 with a 4 AM start).
    static func slots(
        items: [DailyDoseItem], occurrences: [RoutineOccurrence],
        entries: [DoseEntry] = [],
        boundaryHour: Int = Calendar.sessionDayBoundaryHour, now: Date = .now,
    ) -> [MyMedsCard.MedSlot] {
        var slots: [MyMedsCard.MedSlot] = []
        let occurrencesByKey = Dictionary(
            occurrences.map { (RoutineOccurrenceService.slotKey(for: $0), $0) },
            uniquingKeysWith: { _, last in last },
        )
        let calendar = Calendar.current
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        for item in items where !item.isAsNeeded {
            if let hours = item.intervalHours, hours > 0 {
                let startDay = calendar.startOfDay(for: item.startDate)
                guard today >= startDay else { continue }
                if !item.shiftsFromLastDose, hours < 24 {
                    let anchor = item.reminderTimesMinutes.min {
                        Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour)
                            < Calendar.journalMinutes(ofSlot: $1, boundaryHour: boundaryHour)
                    } ?? (8 * 60)
                    let fixedTimes = MedSchedule.hourlySlotMinutes(
                        intervalHours: hours, anchorMinutes: anchor, boundaryHour: boundaryHour,
                    )
                    for (index, slotMinutes) in fixedTimes.enumerated() {
                        let key = RoutineOccurrenceService.slotKey(
                            substance: item.substance,
                            substanceUID: item.substanceUID,
                            route: item.route,
                            slotMinutes: slotMinutes,
                        )
                        let state: MyMedsCard.SlotState = switch occurrencesByKey[key]?.state {
                        case .logged: .taken
                        case .skipped: .skipped
                        default: .pending
                        }
                        slots.append(MyMedsCard.MedSlot(
                            med: DailyMedSnapshot(item),
                            itemID: item.persistentModelID,
                            time: slotMinutes,
                            index: index,
                            state: state,
                            satisfyingEntryID: occurrencesByKey[key]?.satisfyingEntryID,
                            slotKey: key,
                        ))
                    }
                    continue
                }

                let matched = entries
                    .filter { $0.timestamp <= now && AdherenceCalculator.entryMatches(entry: $0, item: item) }
                    .sorted { $0.timestamp < $1.timestamp }
                let todayMatched = matched.filter { $0.journalDay(in: calendar, boundaryHour: boundaryHour) == today }
                var slotIndex = 0
                for dose in todayMatched {
                    let takenMinutes = dose.medSlotMinutes ?? MedSchedule.clockMinutes(of: dose.timestamp, calendar: calendar)
                    let key = RoutineOccurrenceService.slotKey(
                        substance: item.substance,
                        substanceUID: item.substanceUID,
                        route: item.route,
                        slotMinutes: takenMinutes,
                    )
                    slots.append(MyMedsCard.MedSlot(
                        med: DailyMedSnapshot(item),
                        itemID: item.persistentModelID,
                        time: takenMinutes,
                        index: slotIndex,
                        state: .taken,
                        satisfyingEntryID: dose.id,
                        slotKey: key,
                        dueDate: dose.timestamp,
                        isShiftingInterval: item.usesShiftingInterval,
                    ))
                    slotIndex += 1
                }
                let latest = matched.last.map {
                    MedSchedule.LastDoseAnchor(timestamp: $0.timestamp, timeZoneIdentifier: $0.timeZoneIdentifier)
                }
                if let nextDue = MedSchedule.nextIntervalDueDate(
                    intervalHours: hours,
                    frequency: item.frequency,
                    intervalDays: item.frequencyIntervalDays,
                    shiftsFromLastDose: item.shiftsFromLastDose,
                    startDate: item.startDate,
                    reminderTimesMinutes: item.reminderTimesMinutes,
                    lastDose: latest,
                    now: now,
                    calendar: calendar,
                    boundaryHour: boundaryHour,
                ), calendar.journalDay(for: nextDue, boundaryHour: boundaryHour) <= today {
                    let nextMinutes = MedSchedule.clockMinutes(of: nextDue, calendar: calendar)
                    let key = RoutineOccurrenceService.slotKey(
                        substance: item.substance,
                        substanceUID: item.substanceUID,
                        route: item.route,
                        slotMinutes: nextMinutes,
                    )
                    let occState = occurrencesByKey[key]?.state
                    if occState != .logged {
                        slots.append(MyMedsCard.MedSlot(
                            med: DailyMedSnapshot(item),
                            itemID: item.persistentModelID,
                            time: nextMinutes,
                            index: slotIndex,
                            state: occState == .skipped ? .skipped : .pending,
                            satisfyingEntryID: nil,
                            slotKey: key,
                            dueDate: nextDue,
                            isShiftingInterval: item.usesShiftingInterval,
                        ))
                    }
                }
                continue
            }

            if item.usesShiftingInterval {
                guard AdherenceCalculator.isDue(
                    item, on: today, entries: entries, includeOverdue: true,
                    calendar: calendar, boundaryHour: boundaryHour,
                ) else { continue }
            } else {
                guard AdherenceCalculator.isDue(item, on: today) else { continue }
            }

            if let cutoff = item.cutoffMinutes {
                let key = RoutineOccurrenceService.slotKey(
                    substance: item.substance,
                    substanceUID: item.substanceUID,
                    route: item.route,
                    slotMinutes: nil,
                )
                let state: MyMedsCard.SlotState = switch occurrencesByKey[key]?.state {
                case .logged: .taken
                case .skipped: .skipped
                default: .pending
                }
                slots.append(MyMedsCard.MedSlot(
                    med: DailyMedSnapshot(item),
                    itemID: item.persistentModelID,
                    time: nil,
                    index: 0,
                    state: state,
                    satisfyingEntryID: occurrencesByKey[key]?.satisfyingEntryID,
                    slotKey: key,
                    windowStartMinutes: item.windowStartMinutes,
                    cutoffMinutes: cutoff,
                    isShiftingInterval: item.usesShiftingInterval,
                ))
                continue
            }
            let times = item.reminderTimesMinutes.sorted()
            let expected = max(1, times.count)
            for index in 0 ..< expected {
                let slotMinutes = times.indices.contains(index) ? times[index] : nil
                let key = RoutineOccurrenceService.slotKey(
                    substance: item.substance,
                    substanceUID: item.substanceUID,
                    route: item.route,
                    slotMinutes: slotMinutes,
                )
                let state: MyMedsCard.SlotState = switch occurrencesByKey[key]?.state {
                case .logged: .taken
                case .skipped: .skipped
                default: .pending
                }
                slots.append(MyMedsCard.MedSlot(
                    med: DailyMedSnapshot(item),
                    itemID: item.persistentModelID,
                    time: slotMinutes,
                    index: index,
                    state: state,
                    satisfyingEntryID: occurrencesByKey[key]?.satisfyingEntryID,
                    slotKey: key,
                    isShiftingInterval: item.usesShiftingInterval,
                ))
            }
        }
        func order(_ slot: MyMedsCard.MedSlot) -> Int {
            let anchor = slot.time ?? slot.windowStartMinutes ?? slot.cutoffMinutes
            return anchor.map { Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour) } ?? .max
        }
        return slots.sorted { order($0) < order($1) }
    }

    /// Whether the tapped slots may log straight away. When they may not, the
    /// blocking warnings and the slots are held for the confirmation sheet.
    ///
    /// See `LogMedicationsView.attemptLog`: only `.notable` and above may block.
    func mayLog(
        slots: [MyMedsCard.MedSlot],
        at timestamp: Date?,
        against recentEntries: [DoseEntry],
        mutedStore: MutedInteractionPairsStore = .shared,
    ) -> Bool {
        let names = slots.map(\.med.substance)
        let active = InteractionChecker.activeEntries(from: recentEntries)
        let warnings = mutedStore.filteringUnmuted(
            InteractionChecker.checkBatch(names, against: active).admitted(.notable),
        )
        guard !warnings.isEmpty else { return true }
        pendingSlots = slots
        pendingTimestamp = timestamp
        interactionWarnings = warnings
        return false
    }

    func clearPending() {
        pendingSlots = []
        pendingTimestamp = nil
        interactionWarnings = []
    }
}

/// The info lines' facts that need a store: each tracked med's supply
/// projection (a dose fetch per item, so refreshed on the dose-log revision
/// rather than per body pass) and the missed-notice dismissals.
@MainActor
@Observable
final class MyMedsInfoModel {
    private(set) var restock: MyMedsInfoLine?
    private var dismissedDayKeys: Set<String> = []

    private let defaults = UserDefaults(suiteName: AppIdentity.appGroup)

    /// The (dose-log revision, schedule) the projections were built from. The
    /// card's `.task(id:)` also fires on re-appearance with the id unchanged,
    /// and each refresh is a stock fetch plus a dose fetch per tracked med.
    @ObservationIgnored private var refreshedKey: Int?

    func refresh(items: [DailyDoseItem], in context: ModelContext) {
        var hasher = Hasher()
        hasher.combine(DoseLogService.shared.revision)
        for item in items {
            hasher.combine(item.persistentModelID)
            hasher.combine(item.isAsNeeded)
        }
        let key = hasher.finalize()
        if refreshedKey == key { return }
        refreshedKey = key

        var projections: [MyMedsInfo.SupplyProjection] = []
        var seen = Set<UUID>()
        let stockItems = (try? context.fetch(FetchDescriptor<InventoryItem>())) ?? []
        for item in items where !item.isAsNeeded {
            // The stock this med's doses draw on: its own form's item when one
            // is tracked, else the plain supply; a salted schedule falls back
            // to the salt-less supply. An item of this profile's own comes
            // before one another profile shares with it.
            guard let stock = InventoryService.stock(
                substance: item.substance, saltForm: item.saltForm,
                isomer: item.isomer, productName: item.productName, among: stockItems,
            ) ?? InventoryService.stock(
                substance: item.substance, saltForm: item.saltForm,
                isomer: item.isomer, productName: item.productName, among: SharedInventory.shared.sharedIn.map(\.item),
            ),
                seen.insert(stock.id).inserted,
                let runOut = InventoryMath.runOut(for: stock, in: context)
            else { continue }
            let name = item.productName ?? CustomSubstanceStore.shared.displayName(for: item.substance)
            projections.append(MyMedsInfo.SupplyProjection(name: name, daysLeft: runOut.daysLeft, itemID: stock.id))
        }
        restock = MyMedsInfo.restock(from: projections)
        if let defaults {
            dismissedDayKeys = Set(defaults.stringArray(forKey: MissedNoticeDismissals.defaultsKey) ?? [])
        }
    }

    func isDismissed(_ dayKey: String) -> Bool {
        dismissedDayKeys.contains(dayKey)
    }

    func dismiss(_ dayKey: String) {
        dismissedDayKeys.insert(dayKey)
        if let defaults {
            MissedNoticeDismissals.dismiss(dayKey, in: defaults)
        }
    }
}
