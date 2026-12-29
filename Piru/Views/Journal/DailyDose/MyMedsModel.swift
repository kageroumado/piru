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
                let todayDoses = entries.filter {
                    $0.journalDay(in: calendar, boundaryHour: boundaryHour) == today
                        && AdherenceCalculator.entryMatches(entry: $0, item: item)
                }
                let plan = AdherenceCalculator.hourlyDaySlotPlan(
                    for: item,
                    hours: hours,
                    on: today,
                    dayDoses: todayDoses,
                    history: entries,
                    now: now,
                    calendar: calendar,
                    boundaryHour: boundaryHour,
                )
                switch plan {
                case let .fixed(fixedTimes):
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
                case let .dynamic(takenDoses, nextDue):
                    var slotIndex = 0
                    for dose in takenDoses {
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
                    if let nextDue {
                        let key = RoutineOccurrenceService.slotKey(
                            substance: item.substance,
                            substanceUID: item.substanceUID,
                            route: item.route,
                            slotMinutes: nextDue.minutes,
                        )
                        let occState = occurrencesByKey[key]?.state
                        if occState != .logged {
                            slots.append(MyMedsCard.MedSlot(
                                med: DailyMedSnapshot(item),
                                itemID: item.persistentModelID,
                                time: nextDue.minutes,
                                index: slotIndex,
                                state: occState == .skipped ? .skipped : .pending,
                                satisfyingEntryID: nil,
                                slotKey: key,
                                dueDate: nextDue.dueDate,
                                isShiftingInterval: item.usesShiftingInterval,
                            ))
                        }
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
        hasher.combine(DoseLogService.shared.shownRevision)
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

/// Resolves canonical clinical dosing units for My Meds substance selection
/// when a catalog entry lacks a route-specific `dose_ranges` ladder (e.g.
/// Levothyroxine -> `µg`, Vitamin D3 -> `IU`, Creatine -> `g`, peptides -> `µg`).
enum MedDefaultUnit {
    private static let microgramSubstances: Set<String> = [
        "levothyroxine", "liothyronine",
        "vitamin b12", "cyanocobalamin", "methylcobalamin", "hydroxocobalamin",
        "folic acid", "folate", "methylfolate", "l-methylfolate",
        "biotin", "vitamin k", "vitamin k1", "vitamin k2",
        "selenium", "chromium", "iodine", "molybdenum",
        "desmopressin", "digoxin", "clonidine", "ethinylestradiol",
        "tiotropium", "fluticasone", "budesonide", "salbutamol", "albuterol",
        "formoterol", "salmeterol",
        "bpc-157", "tb-500", "cjc-1295", "ipamorelin", "sermorelin",
        "melanotan ii", "semax", "selank", "dsip", "ghrp-2", "ghrp-6",
        "hexarelin", "epitalon", "aod-9604", "gonadorelin", "triptorelin",
    ]

    private static let iuSubstances: Set<String> = [
        "vitamin d", "vitamin d3", "vitamin d2",
        "cholecalciferol", "ergocalciferol",
        "vitamin a", "vitamin e",
        "oxytocin", "hcg", "human chorionic gonadotropin", "somatropin", "hgh",
    ]

    private static let gramSubstances: Set<String> = [
        "creatine", "creatine monohydrate", "glycine", "taurine",
        "collagen", "inulin", "psyllium", "glutamine", "l-glutamine",
        "beta-alanine", "citrulline", "l-citrulline", "d-mannose",
        "myo-inositol", "inositol",
    ]

    static func normalized(_ rawUnit: String) -> String {
        let trimmed = rawUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased() == "mcg" || trimmed.lowercased() == "ug" {
            return "µg"
        }
        return trimmed
    }

    static func unit(for substance: Substance, route: RouteOfAdministration) -> String {
        let routeEntry = substance.routes.first { $0.route == route }
        let raw = normalized(substance.unit(for: route))
        // Respect explicit non-mg units from the catalog (e.g. Creatine g, LSD µg).
        if raw != "mg" {
            return raw
        }
        // Respect curated mg dose ladders when present.
        if let doses = routeEntry?.doses, doses.hasAnyValue {
            return raw
        }
        if let override = canonicalUnit(forName: substance.name, atcPrimary: substance.atcPrimary) {
            return override
        }
        return raw
    }

    static func canonicalUnit(forName name: String, atcPrimary: String? = nil) -> String? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if atcPrimary?.hasPrefix("A10A") == true || key.hasPrefix("insulin") || iuSubstances.contains(key) {
            return "IU"
        }
        if atcPrimary?.hasPrefix("H03AA") == true || microgramSubstances.contains(key) {
            return "µg"
        }
        if gramSubstances.contains(key) {
            return "g"
        }
        return nil
    }
}
