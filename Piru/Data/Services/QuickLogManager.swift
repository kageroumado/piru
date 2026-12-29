import Foundation
import SwiftData

/// Maintains the curated quick-log list (``QuickLogDose``).
///
/// The list is seeded once from the user's existing dose history, then kept
/// current as doses are logged: a freshly logged dose is added (or floated to
/// the front of its (substance, route) group), and each group is capped at
/// ``QuickLogDose/perGroupLimit`` via least-recently-used eviction. With the
/// "keep a fixed order" preference on, logging never reorders — it only refreshes
/// recency and appends genuinely new doses at the back.
enum QuickLogManager {
    // MARK: - Seeding

    /// Populate the curated list from dose history so existing users keep their
    /// familiar chips. Ranks each (substance, route) group's distinct measurements
    /// by frequency (recency as tiebreak) and keeps the top ``perGroupLimit``.
    ///
    /// Seeds only when the curated table is empty, keyed off nothing else.
    /// Never add a persistent "already seeded" flag: App-Group `UserDefaults`
    /// outlives the SwiftData store, so the flag would survive a store reset
    /// (a schema change, "Delete All Data", a backup restore) and suppress
    /// re-seeding for good. The cost is re-seeding a list the user emptied by
    /// hand, which is acceptable: a removed chip re-floats on its next log.
    ///
    /// Seeds from the screen's already-loaded recent window (`history`) rather
    /// than a full-table fetch; the recent window surfaces familiar chips well
    /// enough.
    static func seedIfNeeded(history: [DoseEntry], context: ModelContext) {
        let existing = (try? context.fetchCount(FetchDescriptor<QuickLogDose>())) ?? 0
        guard existing == 0, !history.isEmpty else { return }

        struct Measure {
            var amount: Double; var unit: String; var count: Int; var last: Date
            var volumeML: Double?; var abv: Double?; var drinkName: String?
        }
        // The (substance, route) plus the PSID facets the group's chips inherit,
        // captured from the group's representative (newest) history row.
        struct GroupMeta {
            var substance: String; var route: RouteOfAdministration
            var substanceUID: String?; var isomer: String?
            var releaseForm: String?; var saltForm: String?; var productName: String?
        }
        // groupKey -> GroupMeta and measureKey -> aggregated Measure.
        var groupMeta: [String: GroupMeta] = [:]
        var groupMeasures: [String: [String: Measure]] = [:]

        // An unknown amount is no chip to tap again, unless it was taken by level.
        for entry in history where !entry.isUnknownDose || entry.relativeAmount != nil {
            // Group by substance *identity* + route so a Concerta history seeds a
            // distinct chip from a Ritalin one (both canonical Methylphenidate).
            let groupKey = "\(entry.identityKey)|\(entry.route.rawValue)"
            // By-volume drinks (alcohol) key by their drink identity so distinct
            // drinks seed as distinct detailed chips, not one merged grams chip.
            let measureKey = QuickLogDose.makeKey(
                substance: entry.substance, route: entry.route, amount: entry.amount, unit: entry.unit,
                substanceUID: entry.substanceUID, isomer: entry.isomer,
                releaseForm: entry.releaseForm, saltForm: entry.saltForm,
                volumeML: entry.volumeML, abv: entry.abv, drinkName: entry.drinkName,
            )
            // First-seen wins — `history` is newest-first, so the group keeps the
            // most recent product name (facets are identical across the group).
            if groupMeta[groupKey] == nil {
                groupMeta[groupKey] = GroupMeta(
                    substance: entry.substance, route: entry.route,
                    substanceUID: entry.substanceUID, isomer: entry.isomer,
                    releaseForm: entry.releaseForm, saltForm: entry.saltForm, productName: entry.productName,
                )
            }
            var measures = groupMeasures[groupKey] ?? [:]
            var m = measures[measureKey] ?? Measure(
                amount: entry.amount, unit: entry.unit, count: 0, last: .distantPast,
                volumeML: entry.volumeML, abv: entry.abv, drinkName: entry.drinkName,
            )
            m.count += 1
            if entry.timestamp > m.last { m.last = entry.timestamp }
            measures[measureKey] = m
            groupMeasures[groupKey] = measures
        }

        let suppressed = suppressedRecents
        for (groupKey, measures) in groupMeasures {
            guard let meta = groupMeta[groupKey] else { continue }
            // A substance the user removed from recents stays removed, even
            // though this re-seed exists precisely to refill an empty table.
            let identity = QuickLogDose.identityKey(
                substanceUID: meta.substanceUID, substance: meta.substance,
                isomer: meta.isomer, releaseForm: meta.releaseForm, saltForm: meta.saltForm,
            )
            guard !suppressed.contains(identity) else { continue }
            let ranked = measures.values
                .sorted { $0.count != $1.count ? $0.count > $1.count : $0.last > $1.last }
                .prefix(QuickLogDose.perGroupLimit)
            for (index, m) in ranked.enumerated() {
                context.insert(QuickLogDose(
                    substance: meta.substance,
                    route: meta.route,
                    amount: m.amount,
                    unit: m.unit,
                    sortOrder: Double(index),
                    lastUsedAt: m.last,
                    volumeML: m.volumeML,
                    abv: m.abv,
                    drinkName: m.drinkName,
                    substanceUID: meta.substanceUID,
                    isomer: meta.isomer,
                    releaseForm: meta.releaseForm,
                    saltForm: meta.saltForm,
                    productName: meta.productName,
                ))
            }
        }
        context.saveOrLog("seed quick log")
    }

    // MARK: - Maintenance on log

    /// One freshly-logged dose to fold into the curated list. By-volume detail
    /// (alcohol) rides along so the chip becomes a re-loggable drink, not a bare
    /// gram amount; `nil` for ordinary mass doses.
    struct LoggedDose {
        var substance: String
        let route: RouteOfAdministration
        let amount: Double
        let unit: String
        var volumeML: Double?
        var abv: Double?
        var drinkName: String?
        var emoji: String?
        /// PSID identity carried from the committed dose so the chip groups by
        /// substance identity, not name — a Concerta chip stays distinct from a
        /// Ritalin IR chip, and re-staging it logs the product it named. All `nil`
        /// for a facet-less log, which keys by name exactly as before.
        var substanceUID: String?
        var isomer: String?
        var releaseForm: String?
        var saltForm: String?
        var productName: String?
    }

    // MARK: - Removing a substance from recents

    /// Identity keys the user has explicitly removed from the quick-log list.
    ///
    /// Removal needs a memory of its own because ``seedIfNeeded`` re-seeds from
    /// history whenever the table is empty — deliberately, so a restore can't
    /// leave the list blank. Without this, removing your last card would hand it
    /// straight back on the next open. Logging the substance again clears its
    /// entry (see ``apply(_:fixedOrder:all:context:)``), so the suppression is a
    /// statement about the list, not a ban.
    static var suppressedRecents: Set<String> {
        get { Set(Defaults[.quickLogSuppressedRecents]) }
        set { Defaults[.quickLogSuppressedRecents] = Array(newValue) }
    }

    /// Remove a whole substance from the quick-log list — every chip, every
    /// route — in one call.
    static func removeFromRecents(identityKey: String, context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<QuickLogDose>())) ?? []
        for dose in all where dose.identityKey == identityKey {
            context.delete(dose)
        }
        suppressedRecents.insert(identityKey)
        context.saveOrLog("remove quick log recent")
    }

    /// Record several freshly-logged doses in one pass. Each refreshes recency
    /// and floats to the front of its (substance, route) group unless
    /// `fixedOrder` (then it stays put / new doses append at the back), evicting
    /// the least-recently-used chip past the cap.
    ///
    /// The whole `QuickLogDose` table is fetched *once* and the context saved
    /// *once*, no matter how many doses commit together — a fetch and save per
    /// dose would turn a multi-chip tray commit into a visible Log-button hang.
    ///
    /// `save: false` for a caller that owns the commit (the quick-log tray):
    /// every `save()` synchronously re-runs each live `@Query`, so a commit
    /// that saves twice pays the whole invalidation storm twice.
    ///
    /// A linked journal's list is the sharer's, so a dose logged into one curates nothing (``JournalEditor``).
    static func record(_ doses: [LoggedDose], fixedOrder: Bool, context: ModelContext, save: Bool = true) {
        guard !doses.isEmpty, !JournalEditor.of().isLinked else { return }
        var all = (try? context.fetch(FetchDescriptor<QuickLogDose>())) ?? []
        for dose in doses {
            apply(dose, fixedOrder: fixedOrder, all: &all, context: context)
        }
        if save {
            context.saveOrLog("quick log recents")
        }
    }

    /// Fold one dose into the in-memory `all` snapshot (mutating it so later
    /// doses in the same batch see freshly-inserted chips), inserting/deleting
    /// in the context but never fetching or saving — the batch driver owns that.
    private static func apply(
        _ dose: LoggedDose,
        fixedOrder: Bool,
        all: inout [QuickLogDose],
        context: ModelContext,
    ) {
        // An ester typed into the name keys on the ester facet, as the logged
        // dose does (``EsterIdentityBackfillMigration/stampIdentity(on:)``).
        var dose = dose
        if dose.saltForm == nil, let ester = EsterIdentityBackfillMigration.esterIdentity(for: dose.substance) {
            dose.substance = ester.base
            dose.substanceUID = ester.uid
            dose.saltForm = ester.ester
        }
        // Group by substance *identity* (family + form facets), not name, so a
        // Concerta dose floats its own chip rather than merging into Ritalin's.
        let identity = QuickLogDose.identityKey(
            substanceUID: dose.substanceUID, substance: dose.substance,
            isomer: dose.isomer, releaseForm: dose.releaseForm, saltForm: dose.saltForm,
        )
        // Logging it again is the clearest possible statement that it belongs in
        // the list, so an earlier "remove from recents" stops applying.
        if suppressedRecents.contains(identity) {
            suppressedRecents.remove(identity)
        }
        var group = all.filter { $0.identityKey == identity && $0.route == dose.route }
        let key = QuickLogDose.makeKey(
            substance: dose.substance, route: dose.route, amount: dose.amount, unit: dose.unit,
            substanceUID: dose.substanceUID, isomer: dose.isomer,
            releaseForm: dose.releaseForm, saltForm: dose.saltForm,
            volumeML: dose.volumeML, abv: dose.abv, drinkName: dose.drinkName,
        )

        if let existing = group.first(where: { $0.key == key }) {
            existing.lastUsedAt = .now
            if !fixedOrder, let minOrder = group.map(\.sortOrder).min() {
                existing.sortOrder = minOrder - 1
            }
            return
        }

        let sortOrder: Double = if fixedOrder {
            (group.map(\.sortOrder).max() ?? -1) + 1
        } else {
            (group.map(\.sortOrder).min() ?? 0) - 1
        }
        let inserted = QuickLogDose(
            substance: dose.substance,
            route: dose.route,
            amount: dose.amount,
            unit: dose.unit,
            sortOrder: sortOrder,
            volumeML: dose.volumeML,
            abv: dose.abv,
            drinkName: dose.drinkName,
            emoji: dose.emoji,
            substanceUID: dose.substanceUID,
            isomer: dose.isomer,
            releaseForm: dose.releaseForm,
            saltForm: dose.saltForm,
            productName: dose.productName,
        )
        context.insert(inserted)
        all.append(inserted)
        group.append(inserted)

        // Evict least-recently-used chips once the group exceeds the cap.
        guard group.count > QuickLogDose.perGroupLimit else { return }
        let byRecency = group.sorted { $0.lastUsedAt > $1.lastUsedAt }
        for stale in byRecency[QuickLogDose.perGroupLimit...] {
            context.delete(stale)
            all.removeAll { $0 === stale }
        }
    }
}
