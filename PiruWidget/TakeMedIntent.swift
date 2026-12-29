import AppIntents
import Foundation
import SwiftData
import WidgetKit

// MARK: - Take Med Intent

/// Logs one dose of a scheduled med from the Today's Meds widget — the whole
/// point of the widget: take a med from the Home Screen without opening the
/// app, without a notification ever buzzing.
///
/// ## What the write does (and deliberately doesn't do)
/// The intent inserts a `DoseEntry` stamped with the med's full template —
/// substance, amount, unit, route, and the PSID identity facets
/// (`substanceUID`/`isomer`/`releaseForm`/`saltForm`/`productName`) — so the
/// entry's `identityKey` equals the item's and every "taken today" check
/// (widget, MyMedsCard, adherence) matches it immediately. `isBackgroundMed`
/// is copied from the item.
///
/// The entry's `session` is left `nil`: `SessionService.assignSession` is
/// app-target (it pulls in the substance catalog and Live Activity stack) and
/// must not move into the extension. That's safe because the app sweeps
/// session-less doses on **every** launch — `PiruApp`'s root `.task` calls
/// `SessionService.ensureSessionsPopulated(in:)`, which clusters all
/// `session == nil` doses (honoring `isBackgroundMed`, so a background med
/// forms a quiet maintenance session). A widget-logged dose is therefore
/// adopted on the next app open; until then it simply renders as a plain
/// journal entry. The app-side bookkeeping funnel (PSID resolve, tolerance,
/// notifications) likewise catches up on next launch.
struct TakeMedIntent: AppIntent {
    static let title: LocalizedStringResource = "Take Med"
    static let description = IntentDescription("Logs one dose of a scheduled med.")
    /// Widget-button plumbing only — the identity-key parameter is meaningless
    /// in the Shortcuts gallery.
    static let isDiscoverable = false

    /// The target med's substance-identity key (``DailyDoseItem/identityKey``).
    @Parameter(title: "Medication ID")
    var identityKey: String

    init() {}

    init(identityKey: String) {
        self.identityKey = identityKey
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try MedIntentLogger.logRemainingDose { $0.identityKey == identityKey }
        return .result()
    }
}

// MARK: - Take Supplements Intent

/// Logs one dose of every remaining quiet ("Supplements") med — the widget's
/// counterpart of MyMedsCard's Take All pill on the collapsed Supplements row.
struct TakeQuietMedsIntent: AppIntent {
    static let title: LocalizedStringResource = "Take Supplements"
    static let description = IntentDescription("Logs your remaining supplements for today.")
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        try MedIntentLogger.logRemainingDose { $0.isQuiet }
        return .result()
    }
}

// MARK: - Shared write path

enum MedIntentLogger {
    /// The intent's answer when the journal takes no write: it can't be
    /// opened, or the save fails (a sealed journal on a locked phone).
    nonisolated enum Failure: Error, CustomLocalizedStringResourceConvertible {
        case storeUnavailable

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .storeUnavailable: "The journal could not be opened."
            }
        }
    }

    /// For each due, non-PRN med matching `include` that still has an
    /// unsatisfied dose slot today, logs exactly ONE dose now. Idempotent
    /// under stale-widget double taps: a med whose slots are all satisfied is
    /// skipped, so a second tap on an outdated snapshot can't over-log.
    /// Throws ``Failure/storeUnavailable`` when nothing could be written, and
    /// then neither records an outside write nor reloads the widgets.
    static func logRemainingDose(matching include: (DailyDoseItem) -> Bool) throws(Failure) {
        guard let container = WidgetStoreAccess.makeWritableContainer() else { throw .storeUnavailable }
        let context = ModelContext(container)
        let now = Date.now

        let items = (try? context.fetch(
            FetchDescriptor<DailyDoseItem>(sortBy: [SortDescriptor(\.sortOrder)]),
        )) ?? []

        // Today is the journal day, each dose placed by the clock of the zone
        // it was logged in — the same day My Meds checks off.
        let calendar = Calendar.current
        let boundaryHour = Calendar.sessionDayBoundaryHour
        let today = calendar.journalDay(for: now, boundaryHour: boundaryHour)
        let windowStart = calendar.doseFetchWindow(forJournalDay: today, boundaryHour: boundaryHour).start
        let todayEntries = ((try? context.fetch(
            FetchDescriptor<DoseEntry>(predicate: #Predicate { $0.timestamp >= windowStart }),
        )) ?? []).filter { $0.journalDay(in: calendar, boundaryHour: boundaryHour) == today }

        let products = MedSchedule.productMeds()
        var loggedAny = false
        for item in items where !item.isAsNeeded && include(item) {
            guard MedSchedule.isDue(
                startDate: item.startDate, frequency: item.frequency,
                frequencyDays: item.frequencyDays, intervalDays: item.frequencyIntervalDays, on: today,
            ) else { continue }

            let times = item.hasDailyWindow ? [] : item.reminderTimesMinutes.sorted {
                Calendar.journalMinutes(ofSlot: $0, boundaryHour: boundaryHour) < Calendar.journalMinutes(ofSlot: $1, boundaryHour: boundaryHour)
            }
            let matchedDoses = todayEntries
                .filter { entry in
                    MedSchedule.matches(
                        entryKey: entry.identityKey, entryName: entry.substance, entryCombination: entry.combinationName,
                        entryRoute: entry.route,
                        itemKey: item.identityKey, itemName: item.substance, itemRoute: item.route, products: products,
                    )
                }
                .map { (minutes: $0.journalMinutes(in: calendar, boundaryHour: boundaryHour), slot: $0.medSlotMinutes) }

            let slot: Int?
            if times.isEmpty {
                guard matchedDoses.isEmpty else { continue }
                slot = nil
            } else {
                let open = MedSchedule.openSlots(times: times, doses: matchedDoses, boundaryHour: boundaryHour)
                guard let earliest = open.first else { continue }
                slot = earliest
            }
            let entry = DoseEntry(medication: item, timestamp: now, slotMinutes: slot)
            context.insert(entry)
            loggedAny = true
        }

        guard loggedAny else { return }
        guard context.saveOrLog("widget take med") else { throw .storeUnavailable }
        OutsideDoseWrites.record(in: DefaultsSuite.appGroup.store)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
