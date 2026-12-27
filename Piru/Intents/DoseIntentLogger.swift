import Foundation
import SwiftData
#if canImport(UIKit)
    import UIKit
#endif

/// The headless save behind the Log Dose action: the quick-log tray's commit
/// with no tray on screen. The dose is staged through ``DoseTrayModel`` so its
/// release form, isomer, identity and display snapshot derive exactly as a
/// tapped chip's do, then written through ``DoseLogService/logBatch`` with the
/// same chip curation and notification bookkeeping as the tray's Log button.
@MainActor
enum DoseIntentLogger {
    /// The store of the journal on screen, set on every profile switch
    /// (``StoreBinding``). An intent runs in the app process with no view
    /// hierarchy to pull a context from; App Intents launch the app in the
    /// background first, so the store is open before `perform()` runs.
    static var boundContainer: ModelContainer?

    /// The store an action that writes or opens a screen works in: the journal
    /// on screen, which is one of this device's own. A linked profile on
    /// screen is left first (``ProfileSwitcher/leaveLinkedProfile(directory:)``),
    /// so a shortcut never logs into another person's journal. Called from
    /// `perform()` alone: the system runs entity queries while Piru is in
    /// front, and a query reads ``readableJournal()``.
    static func ownJournal() -> ModelContainer? {
        ProfileSwitcher.leaveLinkedProfile()
        return boundContainer
    }

    /// The store an entity query reads, leaving the screen as it is: the
    /// journal on screen, or the owner's while a linked profile shows
    /// (``ProfileDirectory/syncContainer``), the journal ``ownJournal()``
    /// would switch to.
    static func readableJournal(directory: ProfileDirectory = .shared) -> ModelContainer? {
        directory.showsLinkedProfile ? directory.syncContainer : boundContainer
    }

    /// The custom substances of ``readableJournal()``. While a linked profile
    /// shows, the shared store holds the sharer's, so the owner's are read
    /// from the owner's store.
    static func readableCustoms(directory: ProfileDirectory = .shared) -> [CustomSubstanceEntry] {
        guard directory.showsLinkedProfile else { return CustomSubstanceStore.shared.all }
        guard let owner = directory.syncContainer else { return [] }
        return CustomSubstanceStore.inactiveProfile(container: owner).all
    }

    /// The custom-substance and custom-unit stores of ``readableJournal()``
    /// when they differ from the ones bound to the screen: the owner's, read
    /// from the owner's store, while a linked profile shows. `nil` otherwise.
    static func readableCustomStores(
        directory: ProfileDirectory = .shared,
    ) -> (substances: CustomSubstanceStore, units: CustomUnitStore)? {
        guard directory.showsLinkedProfile else { return nil }
        let owner = directory.syncContainer
        return (.inactiveProfile(container: owner), .inactiveProfile(container: owner))
    }

    /// Run `operation` with every overlay-aware read (``SubstanceLibrary``,
    /// titles, staging, interaction classes) taking the custom substances and
    /// units of ``readableJournal()`` (``CustomsScope``). A query that reads
    /// the readable journal runs inside this, so a linked profile's relabels
    /// and units never reach it.
    static func readingReadableCustoms<Result>(
        directory: ProfileDirectory = .shared,
        _ operation: () async throws -> Result,
    ) async throws -> Result {
        guard let stores = readableCustomStores(directory: directory) else { return try await operation() }
        return try await CustomsScope.reading(substances: stores.substances, units: stores.units, operation)
    }

    /// Whoever runs a shortcut may read and write the journal: the device is
    /// unlocked, and so is Piru. Siri answers queries and suggestions on the
    /// Lock Screen, and an unlocked phone with Piru locked is in the hands of
    /// someone who has not typed Piru's passcode. Every entity query and
    /// every action that saves or reports without opening Piru checks this.
    /// A shortcut runs with Piru in the background, so the lock is read
    /// through ``AppLockStore/lockIfDue()``, which counts Lock After.
    static func journalIsOpen(lock: AppLockStore = .shared) -> Bool {
        #if canImport(UIKit)
            guard UIApplication.shared.isProtectedDataAvailable else { return false }
        #endif
        return !lock.lockIfDue()
    }

    /// The step of an action that opens Piru on a screen. It runs now while
    /// Piru is unlocked; while Piru is locked it waits for the unlock
    /// (``AppLockStore/openWhenUnlocked(_:)``) and the action answers at once.
    /// A step that waited throws to nobody, so the answer on the lock screen
    /// is the same whatever the journal holds.
    static func navigate(lock: AppLockStore = .shared, _ step: @escaping @MainActor () throws -> Void) throws {
        guard lock.lockIfDue() else {
            try step()
            return
        }
        lock.openWhenUnlocked { try? step() }
    }

    /// One dose as an automation describes it. Everything but the name is
    /// optional and defaults the way the tray would: the substance's default
    /// route (an ester's injection route), that route's unit, now.
    struct Request {
        /// The name the automation used: canonical, a brand, a synonym, an
        /// ester, or a custom substance's name. What it names beyond the
        /// substance (the product, the ester) stays on the dose.
        var name: String
        /// `nil` logs the dose with its amount unknown, which is what "I took
        /// some" means; the journal never invents a number.
        var amount: Double?
        var unit: String?
        var route: RouteOfAdministration?
        var time: Date?
        /// Committed onto oral doses only, like the tray's chip.
        var meal: MealState?
        var notes: String?
        var tags: [String] = []
    }

    enum Failure: Error, CustomLocalizedStringResourceConvertible {
        case unknownSubstance(String)
        case storeUnavailable

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case let .unknownSubstance(name): "No substance named “\(name)” was found."
            case .storeUnavailable: "The journal could not be opened."
            }
        }
    }

    /// Save what the request names to the app's journal: one entry for a
    /// compound, one per component for a combination product.
    static func log(_ request: Request) async throws -> [DoseEntry] {
        await SubstanceStore.shared.ensureAllLoaded()
        guard let container = ownJournal() else { throw Failure.storeUnavailable }
        return try await logAll(request, in: container.mainContext)
    }

    /// Save one dose into `context` and return it; for a combination product,
    /// its first component. The catalog must be loaded.
    static func log(
        _ request: Request, in context: ModelContext, customs: [CustomSubstanceEntry]? = nil, lock: AppLockStore = .shared,
    ) async throws -> DoseEntry {
        guard let first = try await logAll(request, in: context, customs: customs, lock: lock).first else {
            throw Failure.unknownSubstance(request.name)
        }
        return first
    }

    /// Save every entry the request produces into `context`. `customs` stands
    /// in for the custom-substance store (tests); the catalog must be loaded.
    /// Nothing is saved while Piru is locked.
    static func logAll(
        _ request: Request,
        in context: ModelContext,
        customs: [CustomSubstanceEntry]? = nil,
        lock: AppLockStore = .shared,
    ) async throws -> [DoseEntry] {
        guard journalIsOpen(lock: lock) else { throw Failure.storeUnavailable }
        let staged = try await stagedDoses(for: request, customs: customs)
        return try insert(staged, for: request, in: context, lock: lock)
    }

    /// Save `staged`, the rows ``stagedDoses(for:customs:)`` made of `request`,
    /// into `context`. Synchronous, so a check run just before it sees the
    /// journal the rows land in. Nothing is saved while Piru is locked.
    static func insert(
        _ staged: [StagedDose], for request: Request, in context: ModelContext, lock: AppLockStore = .shared,
    ) throws -> [DoseEntry] {
        guard journalIsOpen(lock: lock) else { throw Failure.storeUnavailable }
        let timestamp = request.time ?? .now
        let entries = staged.map { $0.makeEntry(timestamp: timestamp, tags: request.tags, meal: request.meal) }

        // Prior entries feed the redose and cumulative-dose checks, as the tray
        // passes them; fetched before the insert so the new doses are not in them.
        let recents = recentEntries(in: context)
        let colors = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        let fixedOrder = Defaults[.quickLogFixedOrder]
        // An unknown amount tapped no chip and mints none.
        let curation: [QuickLogManager.LoggedDose] = staged.filter { !$0.isUnknownAmount }.map { row in
            QuickLogManager.LoggedDose(
                substance: row.substanceName, route: row.route, amount: row.totalAmount, unit: row.unit,
                substanceUID: row.substanceUID, isomer: row.isomer,
                releaseForm: row.releaseForm, saltForm: row.saltForm, productName: row.productName,
            )
        }
        DoseLogService.shared.logBatch(
            zip(entries, staged).map { ($0, $1.librarySubstance) },
            colors: colors,
            in: context,
            beforeSave: {
                QuickLogManager.record(curation, fixedOrder: fixedOrder, context: context, save: false)
            },
            deferredBookkeeping: {
                for entry in entries {
                    DoseNotificationManager.doseLogged(entry: entry, recentEntries: recents)
                }
            },
            fromThisScreen: false,
        )
        return entries
    }

    /// The rows the request stages, with nothing saved: one for a compound,
    /// one per component for a combination product. What ``logAll(_:in:customs:lock:)``
    /// commits, and what a preview of the same request reads. `customs` stands
    /// in for the custom-substance store; the catalog must be loaded.
    static func stagedDoses(for request: Request, customs: [CustomSubstanceEntry]? = nil) async throws -> [StagedDose] {
        let staged: [StagedDose]
        if let combination = CustomSubstanceStore.combination(named: request.name, in: customs ?? CustomSubstanceStore.current.all) {
            staged = stage(request, as: combination)
        } else if let named = await SubstanceLibrary.resolveNamed(request.name) {
            staged = [stage(request, as: named)]
        } else {
            throw Failure.unknownSubstance(request.name)
        }
        guard !staged.isEmpty else { throw Failure.unknownSubstance(request.name) }
        return staged
    }

    /// A combination product as the tray stages it: one row per component,
    /// the request's amount counting units of the product (two co-codamol),
    /// each component on its own route and unit. A request's route and unit
    /// name a single dose and do not apply here. For a liquid product the
    /// amount is the volume taken in mL (0.25 mL of a 2 g/mL solution), and
    /// each component stages at volume × its amount per mL.
    private static func stage(_ request: Request, as combination: CustomSubstanceEntry) -> [StagedDose] {
        let tray = DoseTrayModel()
        if combination.isLiquidCombination {
            tray.stage(combination: combination, volumeML: CombinationComponent.volumeML(for: request.amount))
        } else if combination.isWeightCombination {
            tray.stage(combination: combination, measuredQuantity: CombinationComponent.measuredAmount(for: request.amount))
        } else {
            tray.stage(combination: combination, quantity: CombinationComponent.units(for: request.amount))
        }
        let note = request.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return tray.staged.map { row in
            var row = row
            row.note = note
            return row
        }
    }

    /// The dose as the tray would stage it from a search hit: the request's
    /// route, unit and amount over the substance's defaults, under the product
    /// or ester the name carried.
    private static func stage(_ request: Request, as named: NamedSubstance) -> StagedDose {
        let substance = named.substance
        let route = request.route ?? named.esterRoute ?? substance.defaultRoute
        let unit = request.unit.nonBlank
            ?? substance.unit(for: route, saltForm: named.saltForm)
        let tray = DoseTrayModel()
        tray.stage(
            substance: substance.name,
            route: route,
            amount: request.amount ?? 0,
            unit: unit,
            tint: nil,
            librarySubstance: substance,
            productName: named.productName,
            saltForm: named.saltForm,
        )
        var staged = tray.staged[0]
        staged.isUnknownAmount = request.amount == nil
        staged.note = request.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return staged
    }

    private static func recentEntries(in context: ModelContext) -> [DoseEntry] {
        var descriptor = FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        descriptor.fetchLimit = 25
        return (try? context.fetch(descriptor)) ?? []
    }

    // MARK: - Dialog

    /// What the action says back for everything it saved: the one dose's
    /// summary, or for a combination "Co-codamol: 1000 mg Acetaminophen,
    /// 60 mg Codeine, oral, 9:30".
    static func summary(for entries: [DoseEntry]) -> String {
        guard entries.count > 1, let first = entries.first else {
            return entries.first.map(summary(for:)) ?? ""
        }
        let doses = entries.map { entry in
            entry.isUnknownDose
                ? DoseTitle.resolve(for: entry)
                : "\(entry.amount.doseFormatted) \(entry.unit.unitDisplay(for: entry.amount)) \(DoseTitle.resolve(for: entry))"
        }.joined(separator: ", ")
        let routes = Set(entries.map(\.route))
        var parts = [first.combinationName.map { "\($0): \(doses)" } ?? doses]
        if routes.count == 1 {
            parts.append(String(localized: first.route.localizedName))
        }
        parts.append(clock(for: first.timestamp))
        return parts.joined(separator: ", ")
    }

    /// "27 mg Concerta, oral, 9:30" — what the action says back. The title is
    /// the journal row's, the time is today's clock or a dated one.
    static func summary(for entry: DoseEntry) -> String {
        let amount = entry.isUnknownDose
            ? String(localized: "unknown amount")
            : "\(entry.amount.doseFormatted) \(entry.unit.unitDisplay(for: entry.amount))"
        let route = String(localized: entry.route.localizedName)
        return [
            entry.isUnknownDose ? "\(DoseTitle.resolve(for: entry)) (\(amount))" : "\(amount) \(DoseTitle.resolve(for: entry))",
            route,
            clock(for: entry.timestamp),
        ].joined(separator: ", ")
    }

    /// Today's clock time, or a dated one.
    private static func clock(for timestamp: Date) -> String {
        Calendar.current.isDateInToday(timestamp)
            ? timestamp.formatted(date: .omitted, time: .shortened)
            : timestamp.formatted(date: .abbreviated, time: .shortened)
    }
}
