import Foundation
import SwiftData

/// Journal Tools' writes to the live journal. Each one changes only doses this device may change
/// (``JournalEditor``), goes through the app's own delete and session paths, saves once, and
/// signals the dose log once. The caller sets a Saved Copy aside first (``saveCopy()``).
enum JournalToolsWriter {
    /// What a write did.
    nonisolated struct Outcome: Equatable, Sendable {
        /// Doses removed or changed.
        var doses = 0
        /// Sessions removed, or merged into the one holding the copy that stayed.
        var sessions = 0
    }

    /// A substance doses move to, as Quick Log would write it.
    nonisolated struct MoveTarget: Equatable, Sendable {
        /// The canonical name, or the name as typed when nothing resolves it.
        let name: String
        let substanceUID: String?
        let title: String

        /// `text` resolved through ``SubstanceLibrary``: a library row or a custom substance by
        /// its own name, else the text itself. `nil` for blank text.
        @MainActor
        static func resolve(_ text: String) -> MoveTarget? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if let substance = SubstanceLibrary.lookup(trimmed) {
                return MoveTarget(name: substance.name, substanceUID: substance.substanceUID, title: substance.displayTitle)
            }
            return MoveTarget(name: trimmed, substanceUID: nil, title: trimmed)
        }
    }

    /// The rows besides doses that Move to Another Substance may carry over.
    nonisolated struct MoveExtras: OptionSet, Sendable {
        let rawValue: Int
        /// Favorites and Quick Log's dose chips.
        static let favorites = MoveExtras(rawValue: 1 << 0)
        /// My Meds items and their past occurrences.
        static let meds = MoveExtras(rawValue: 1 << 1)
        static let inventory = MoveExtras(rawValue: 1 << 2)
    }

    /// The copy of the journal that stays recoverable whatever a tool does: an online backup of
    /// the store, listed under Saved Copies as "Before a Journal Tool". Throws when it can't be
    /// made, and then nothing may change.
    ///
    /// Only the owner's journal is changed: Saved Copies lists the owner's copies alone, so a copy
    /// set aside beside another profile's store would be one the person could never find.
    static func saveCopy() async throws {
        let store = StoreRecovery.canonicalStoreURL()
        guard isOwnersStore(store) else { throw CocoaError(.featureUnsupported) }
        try await setAside(store)
    }

    /// Whether `store` is the owner's, the one store whose copies Saved Copies lists.
    nonisolated static func isOwnersStore(_ store: URL) -> Bool {
        store.standardizedFileURL.path == StoreRecovery.ownerStoreURL().standardizedFileURL.path
    }

    @concurrent
    private nonisolated static func setAside(_ store: URL) async throws {
        try StoreRecovery.setAside(reason: StoreRecovery.journalToolsReason, at: store)
    }

    // MARK: - Removing

    /// What happens to a session its doses all leave.
    enum EmptiedSessions {
        /// It stays, empty.
        case keep
        /// A session with nothing else in it is deleted. One with a title, summary or notes is
        /// merged into `mergeInto[session id]` (the session of the copy that stayed), which takes
        /// its title when it has none, where both can change, and stays otherwise.
        case remove(mergeInto: [UUID: UUID])
        /// Deleted with its notes: what Split Out does once the session went out whole.
        case removeWithNotes
    }

    /// Removes the doses `ids` names that this device may change, the way a dose's own Delete does.
    /// `kept` maps a removed copy's id to the dose that stays: the copy goes only while that dose
    /// is still in the journal, hands it the notes, tags and details it lacks
    /// (``carryOver(_:into:)``), or stays when that dose can't take them here, and the routine
    /// occurrences the copy satisfied move to it. `emptySessions` are sessions already empty to
    /// delete too, those with no title, summary or notes.
    @discardableResult
    static func removeDoses(
        _ ids: Set<UUID>,
        relinking kept: [UUID: UUID] = [:],
        emptied: EmptiedSessions,
        alsoRemovingEmpty emptySessions: Set<UUID> = [],
        in context: ModelContext,
    ) -> Outcome {
        let editor = JournalEditor.of()
        let live = DoseLogEntries.shared.entries(in: context).filter { !$0.isGone }
        let byID = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let entries = live.filter { ids.contains($0.id) && editor.canEdit($0.id) }
        var outcome = Outcome()
        var touched: [UUID: Session] = [:]
        var names: Set<String> = []
        var removed: [(id: UUID, substance: String, timestamp: Date)] = []
        var relinked: [UUID: UUID] = [:]
        for entry in entries {
            if let keepID = kept[entry.id] {
                // The dose that stays can have been deleted since the preview, on another device:
                // then this copy is the last one and stays too.
                guard let keep = byID[keepID], !ids.contains(keepID) else { continue }
                if holdsMore(entry, than: keep) {
                    guard editor.canEdit(keepID) else { continue }
                    carryOver(entry, into: keep)
                    if let session = keep.session, !session.isGone { touched[session.id] = session }
                }
                relinked[entry.id] = keepID
            }
            if let session = entry.session, !session.isGone { touched[session.id] = session }
            names.insert(entry.substance)
            removed.append((entry.id, entry.substance, entry.timestamp))
            DoseNotificationManager.doseDeleted(entryID: entry.id)
            context.delete(entry)
            outcome.doses += 1
        }
        RoutineOccurrenceService.relinkSatisfyingEntries(relinked, in: context)

        for session in touched.values.sorted(by: { $0.startDate < $1.startDate }) where session.isEditableHere {
            session.refreshDoseBounds()
            SessionEditingService.settleCheckIns(of: session)
            guard session.orderedDoses.isEmpty else { continue }
            PublicShareService.shared.sessionRemoved(session.id, in: context)
            switch emptied {
            case .keep:
                break
            case let .remove(mergeInto):
                if !hasContent(session) {
                    if delete(session, in: context) { outcome.sessions += 1 }
                } else if let targetID = mergeInto[session.id], let target = liveSession(targetID, in: context),
                          session.isEditableThroughout, target.isEditableThroughout {
                    if (target.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        target.title = session.title
                    }
                    SessionService.merge(session, into: target, in: context)
                    outcome.sessions += 1
                }
            case .removeWithNotes:
                if session.isEditableThroughout, delete(session, in: context) { outcome.sessions += 1 }
            }
        }
        outcome.sessions += removeEmptySessions(emptySessions.subtracting(touched.keys), in: context)

        guard outcome.doses + outcome.sessions > 0 else { return outcome }
        let colors = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        for dose in removed {
            ActiveSessionManager.shared.removeDose(id: dose.id, substanceName: dose.substance, timestamp: dose.timestamp, allColors: colors)
        }
        finish(names: names, in: context, what: "journal tools remove")
        return outcome
    }

    /// Deletes the sessions of `ids` that are empty, hold no title, summary or notes, and may change.
    private static func removeEmptySessions(_ ids: Set<UUID>, in context: ModelContext) -> Int {
        guard !ids.isEmpty else { return 0 }
        let wanted = Array(ids)
        let sessions = (try? context.fetch(FetchDescriptor<Session>(predicate: #Predicate { wanted.contains($0.id) }))) ?? []
        var count = 0
        for session in sessions where !session.isGone && session.orderedDoses.isEmpty && !hasContent(session) && session.isEditableThroughout {
            PublicShareService.shared.sessionRemoved(session.id, in: context)
            if delete(session, in: context) { count += 1 }
        }
        return count
    }

    private static func delete(_ session: Session, in context: ModelContext) -> Bool {
        guard session.isEditableHere else { return false }
        SessionService.endCheckIns(of: session)
        context.delete(session)
        return true
    }

    private static func liveSession(_ id: UUID, in context: ModelContext) -> Session? {
        let sessions = (try? context.fetch(FetchDescriptor<Session>(predicate: #Predicate { $0.id == id }))) ?? []
        return sessions.first { !$0.isGone }
    }

    /// Whether `copy` holds something a person wrote that `keep` lacks: notes `keep`'s don't
    /// contain, a tag, or an end time, place, meal, grapefruit answer or injection site where
    /// `keep` has none.
    static func holdsMore(_ copy: DoseEntry, than keep: DoseEntry) -> Bool {
        let notes = trimmed(copy.notes)
        if !notes.isEmpty, !trimmed(keep.notes).contains(notes) { return true }
        if copy.tags.contains(where: { !keep.tags.contains($0) }) { return true }
        if keep.endTime == nil, copy.endTime != nil { return true }
        if !hasPlace(keep), hasPlace(copy) { return true }
        if keep.mealRaw == nil, copy.mealRaw != nil { return true }
        if keep.hadGrapefruit == nil, copy.hadGrapefruit != nil { return true }
        return keep.injectionSiteRaw == nil && copy.injectionSiteRaw != nil
    }

    /// Writes onto `keep` what ``holdsMore(_:than:)`` finds on `copy`: its notes after `keep`'s,
    /// its tags after `keep`'s, and each other detail where `keep` has none.
    static func carryOver(_ copy: DoseEntry, into keep: DoseEntry) {
        let notes = trimmed(copy.notes)
        let keptNotes = trimmed(keep.notes)
        if !notes.isEmpty, !keptNotes.contains(notes) {
            keep.notes = keptNotes.isEmpty ? notes : "\(keptNotes)\n\n\(notes)"
        }
        let newTags = copy.tags.filter { !keep.tags.contains($0) }
        if !newTags.isEmpty { keep.tags += newTags }
        if keep.endTime == nil { keep.endTime = copy.endTime }
        if !hasPlace(keep), hasPlace(copy) {
            keep.locationName = copy.locationName
            keep.latitude = copy.latitude
            keep.longitude = copy.longitude
        }
        if keep.mealRaw == nil { keep.mealRaw = copy.mealRaw }
        if keep.hadGrapefruit == nil { keep.hadGrapefruit = copy.hadGrapefruit }
        if keep.injectionSiteRaw == nil { keep.injectionSiteRaw = copy.injectionSiteRaw }
    }

    private static func trimmed(_ text: String?) -> String {
        (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func hasPlace(_ entry: DoseEntry) -> Bool {
        !trimmed(entry.locationName).isEmpty || entry.latitude != nil
    }

    /// Whether deleting `session` would lose something besides its doses.
    static func hasContent(_ session: Session) -> Bool {
        let title = (session.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = (session.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !title.isEmpty || !summary.isEmpty || !session.orderedNotes.isEmpty
    }

    // MARK: - Changing

    /// Moves the doses `ids` names to `target`, written as Quick Log writes a dose of it: its name,
    /// its library id, and no form, salt or product of the substance it leaves. `extras` carries the
    /// favorites, meds and stock of the substance `fromKey` (lowercased) over as well.
    @discardableResult
    static func moveSubstance(
        _ ids: Set<UUID>, from fromKey: String, to target: MoveTarget, extras: MoveExtras, in context: ModelContext,
    ) -> Outcome {
        let editor = JournalEditor.of()
        let entries = DoseLogEntries.shared.entries(in: context).filter { !$0.isGone && ids.contains($0.id) && editor.canEdit($0.id) }
        var colors = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        let mintsColor = !editor.isLinked
        let snapshot = DoseTitle.snapshot(canonicalName: target.name, isomer: nil, releaseForm: nil)
        var outcome = Outcome()
        var previous: [(entry: DoseEntry, substance: String)] = []
        var names: Set<String> = [target.name]
        for entry in entries {
            previous.append((entry, entry.substance))
            names.insert(entry.substance)
            entry.substance = target.name
            entry.substanceUID = target.substanceUID
            entry.isomer = nil
            entry.releaseForm = nil
            entry.saltForm = nil
            entry.productName = nil
            entry.displayNameSnapshot = snapshot
            NamedRowWrite.prepare(entry, colors: &colors, mintsColor: mintsColor, in: context)
            outcome.doses += 1
        }
        if !editor.isLinked {
            if extras.contains(.favorites) { moveFavorites(from: fromKey, to: target, in: context) }
            if extras.contains(.meds) { moveMeds(from: fromKey, to: target, in: context) }
            if extras.contains(.inventory) { moveInventory(from: fromKey, to: target, in: context) }
        }
        guard outcome.doses > 0 || !extras.isEmpty else { return outcome }

        let recent = recentBound()
        for (entry, substance) in previous where entry.timestamp > recent {
            ActiveSessionManager.shared.updateDose(
                previousSubstanceName: substance, previousTimestamp: entry.timestamp, entry: entry,
                substance: SubstanceLibrary.lookup(entry.substance),
                tint: SubstancePalette.tint(for: entry.substance, tintMap: colors.tintMap), allColors: colors,
            )
        }
        if extras.contains(.inventory) {
            InventoryService.recompute(forSubstances: names, in: context, notify: false)
        }
        LaunchPassGate.recordArrivals()
        DayResolveCache.shared.clear()
        finish(names: names, in: context, what: "journal tools move")
        return outcome
    }

    /// Writes each change's amount and unit, and scales an approximate dose's ± by the same factor.
    @discardableResult
    static func fixUnits(_ changes: [JournalUnitFix.Change], in context: ModelContext) -> Outcome {
        let editor = JournalEditor.of()
        let byID = Dictionary(changes.map { ($0.dose.id, $0) }, uniquingKeysWith: { first, _ in first })
        let entries = DoseLogEntries.shared.entries(in: context).filter { !$0.isGone && byID[$0.id] != nil && editor.canEdit($0.id) }
        var outcome = Outcome()
        var names: Set<String> = []
        var changed: [DoseEntry] = []
        for entry in entries {
            // A dose changed since the preview, by an edit or by sync, keeps the change.
            guard let change = byID[entry.id], entry.unit == change.dose.unit, entry.amount == change.dose.amount,
                  entry.isUnknownDose == change.dose.isUnknownDose else { continue }
            if !entry.isUnknownDose { entry.amount = change.amount }
            entry.unit = change.unit
            entry.amountDeviation = entry.amountDeviation.map { JournalUnitFix.tidy($0 * change.factor) }
            names.insert(entry.substance)
            changed.append(entry)
            outcome.doses += 1
        }
        guard outcome.doses > 0 else { return outcome }
        refreshActiveSession(changed, previous: { ($0.substance, $0.timestamp) }, in: context)
        finish(names: names, in: context, what: "journal tools units")
        return outcome
    }

    /// Writes each change's time and end time, refreshes the bounds of every session they are in,
    /// and with `movingNotes` moves the notes of `plan.wholeSessions` by the same shift. Sessions are
    /// not re-clustered: a dose stays in its session.
    @discardableResult
    static func shiftTimes(
        _ plan: JournalTimeShift.Plan, mode: JournalTimeShift.Mode, movingNotes: Bool, calendar: Calendar = .current,
        in context: ModelContext,
    ) -> Outcome {
        let editor = JournalEditor.of()
        let byID = Dictionary(plan.changes.map { ($0.dose.id, $0) }, uniquingKeysWith: { first, _ in first })
        let entries = DoseLogEntries.shared.entries(in: context).filter { !$0.isGone && byID[$0.id] != nil && editor.canEdit($0.id) }
        var outcome = Outcome()
        var names: Set<String> = []
        var sessions: [UUID: Session] = [:]
        var previousTimes: [UUID: Date] = [:]
        var changed: [DoseEntry] = []
        for entry in entries {
            // A dose changed since the preview, by an edit or by sync, keeps the change.
            guard let change = byID[entry.id], entry.timestamp == change.dose.timestamp,
                  entry.endTime == change.dose.endTime else { continue }
            previousTimes[entry.id] = entry.timestamp
            entry.timestamp = change.timestamp
            entry.endTime = change.endTime
            if let session = entry.session, !session.isGone { sessions[session.id] = session }
            names.insert(entry.substance)
            changed.append(entry)
            outcome.doses += 1
        }
        guard outcome.doses > 0 else { return outcome }
        for session in sessions.values {
            if movingNotes, plan.wholeSessions.contains(session.id) {
                for note in session.orderedNotes where note.isEditableHere {
                    if let moved = JournalTimeShift.shifted(note.timestamp, mode: mode, dayOffset: plan.dayOffset, calendar: calendar) {
                        note.timestamp = moved
                    }
                }
            }
            session.refreshDoseBounds()
            if session.checkInIntervalMinutes != nil { CheckInScheduler.sync(session: session) }
        }
        let recent = recentBound()
        for entry in changed {
            guard let previous = previousTimes[entry.id], previous > recent || entry.timestamp > recent else { continue }
            DoseNotificationManager.doseRescheduled(entry: entry, previousTimestamp: previous)
        }
        refreshActiveSession(changed, previous: { ($0.substance, previousTimes[$0.id] ?? $0.timestamp) }, in: context)
        finish(names: names, in: context, what: "journal tools times")
        return outcome
    }

    // MARK: - Carrying the rest over

    private static func moveFavorites(from fromKey: String, to target: MoveTarget, in context: ModelContext) {
        let favorites = (try? context.fetch(FetchDescriptor<FavoriteSubstance>())) ?? []
        let targetKey = target.name.lowercased()
        var targetTaken = favorites.contains { $0.substance.lowercased() == targetKey }
        for favorite in favorites where favorite.substance.lowercased() == fromKey && targetKey != fromKey {
            if targetTaken {
                context.delete(favorite)
            } else {
                targetTaken = true
                favorite.substance = target.name
                favorite.substanceUID = target.substanceUID
                favorite.isomer = nil
                favorite.releaseForm = nil
                favorite.saltForm = nil
                favorite.productName = nil
            }
        }
        let chips = (try? context.fetch(FetchDescriptor<QuickLogDose>())) ?? []
        var occupied = Set(chips.filter { $0.substance.lowercased() != fromKey }.map(\.key))
        for chip in chips where chip.substance.lowercased() == fromKey {
            let key = QuickLogDose.makeKey(
                substance: target.name, route: chip.route, amount: chip.amount, unit: chip.unit,
                substanceUID: target.substanceUID, isomer: nil, releaseForm: nil, saltForm: nil,
                volumeML: chip.volumeML, abv: chip.abv, drinkName: chip.drinkName,
            )
            if occupied.insert(key).inserted {
                chip.substance = target.name
                chip.substanceUID = target.substanceUID
                chip.isomer = nil
                chip.releaseForm = nil
                chip.saltForm = nil
                chip.productName = nil
            } else {
                context.delete(chip)
            }
        }
    }

    private static func moveMeds(from fromKey: String, to target: MoveTarget, in context: ModelContext) {
        let items = (try? context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []
        for item in items where item.substance.lowercased() == fromKey {
            item.substance = target.name
            item.substanceUID = target.substanceUID
            item.isomer = nil
            item.releaseForm = nil
            item.saltForm = nil
            item.productName = nil
            NamedRowWrite.prepare(item, in: context)
        }
        let occurrences = (try? context.fetch(FetchDescriptor<RoutineOccurrence>())) ?? []
        var occupied = Set(
            occurrences.filter { $0.substance.lowercased() != fromKey }
                .map { CustomSubstanceRenameService.occurrenceKey($0, substance: $0.substance) },
        )
        for occurrence in occurrences where occurrence.substance.lowercased() == fromKey {
            guard occupied.insert(CustomSubstanceRenameService.occurrenceKey(occurrence, substance: target.name)).inserted else { continue }
            occurrence.substance = target.name
            occurrence.substanceUID = target.substanceUID
        }
    }

    private static func moveInventory(from fromKey: String, to target: MoveTarget, in context: ModelContext) {
        let items = (try? context.fetch(FetchDescriptor<InventoryItem>())) ?? []
        for item in items where item.substance.lowercased() == fromKey {
            item.substance = target.name
            item.displayNameSnapshot = target.title
            item.isomer = nil
            item.saltForm = nil
            item.productName = nil
        }
    }

    // MARK: - After a write

    /// Doses older than this draw no curve, so the session accessory and the reminders hold none.
    private static func recentBound() -> Date {
        DebugClock.now.addingTimeInterval(-Substance.maxAcuteTimelineMinutes * 60)
    }

    /// Hands the session accessory and Live Activity each changed dose that may still be drawing
    /// a curve, matched by id; `previous` answers the name and time it had before.
    private static func refreshActiveSession(
        _ entries: [DoseEntry], previous: (DoseEntry) -> (substance: String, timestamp: Date), in context: ModelContext,
    ) {
        let recent = recentBound()
        let live = entries.filter { $0.timestamp > recent || previous($0).timestamp > recent }
        guard !live.isEmpty else { return }
        let colors = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        for entry in live {
            let before = previous(entry)
            ActiveSessionManager.shared.updateDose(
                previousSubstanceName: before.substance, previousTimestamp: before.timestamp, entry: entry,
                substance: SubstanceLibrary.lookup(entry.substance),
                tint: SubstancePalette.tint(for: entry.substance, tintMap: colors.tintMap), allColors: colors,
            )
        }
    }

    /// The one save and the one signal every write ends with.
    private static func finish(names: Set<String>, in context: ModelContext, what: StaticString) {
        context.saveOrLog(what)
        DoseLogService.shared.changed(touching: nil)
        DoseLogService.shared.scheduleDeferredBookkeeping(forSubstances: names, in: context)
    }
}
