import Foundation
import SwiftData

/// One dose as Journal Tools read it: plain values copied from a ``DoseEntry`` on the main actor,
/// so the tools' rules (``JournalCheck``, ``JournalDuplicates``, ``JournalUnitFix``,
/// ``JournalTimeShift``) run on values a test can write by hand.
nonisolated struct JournalDose: Identifiable, Sendable {
    let id: UUID
    /// The substance name as logged.
    let substance: String
    let amount: Double
    let unit: String
    let route: RouteOfAdministration
    /// The route's raw value, the form ``DataExportImport/doseDedupKey(for:route:)`` writes.
    let routeKey: String
    let timestamp: Date
    let endTime: Date?
    let isUnknownDose: Bool
    /// Logged by volume (a drink, an injectable): its amount is derived from the volume and the
    /// strength, so a new amount or unit would leave the three disagreeing.
    let isByVolume: Bool
    let sessionID: UUID?
    /// ``DataExportImport/doseDedupKey(for:route:)`` of the dose as it is.
    let dedupKey: String
    /// Whether this device may change the dose (``JournalEditor``).
    let isEditable: Bool
    /// The dose's title as the journal shows it.
    let title: String
    /// Its salt form, isomer and release form, lowercased: two doses that differ in one are not
    /// copies of each other, whatever their names and amounts.
    var form = ""

    /// The substance as the tools group it: case does not make two substances.
    var substanceKey: String {
        substance.lowercased()
    }
}

/// One session as Journal Tools read it.
nonisolated struct JournalSessionInfo: Identifiable, Sendable {
    let id: UUID
    let start: Date
    let doseCount: Int
    /// Its doses span 24 hours or more (``SessionClustering/fitsHorizon(first:last:)``).
    let isOverlong: Bool
    /// It holds a title, a summary or a note, which deleting it would lose.
    let hasContent: Bool
    /// Whether this device may change the session and everything in it.
    let isEditable: Bool
}

/// A substance the journal holds, with the units it was logged in.
nonisolated struct JournalSubstance: Identifiable, Sendable {
    /// ``JournalDose/substanceKey``.
    let id: String
    /// The spelling most of its doses use.
    let name: String
    let title: String
    let count: Int
    /// Each unit spelling it was logged in, the most used first.
    let units: [UnitCount]

    struct UnitCount: Hashable, Sendable {
        let unit: String
        let count: Int
    }
}

/// The journal as Journal Tools read it, taken once per change of the dose log.
nonisolated struct JournalSnapshot: Sendable {
    /// Every dose, oldest first.
    var doses: [JournalDose]
    var sessions: [UUID: JournalSessionInfo]
    /// The substance spellings no library row or custom substance resolves.
    var unresolvedNames: Set<String>
    /// Every substance with a dose, by title.
    var substances: [JournalSubstance]

    static let empty = JournalSnapshot(doses: [], sessions: [:], unresolvedNames: [], substances: [])

    init(doses: [JournalDose], sessions: [UUID: JournalSessionInfo], unresolvedNames: Set<String>, substances: [JournalSubstance]? = nil) {
        self.doses = doses
        self.sessions = sessions
        self.unresolvedNames = unresolvedNames
        self.substances = substances ?? Self.substances(of: doses)
    }

    /// Each session's dose count, by session id.
    var sessionSizes: [UUID: Int] {
        sessions.mapValues(\.doseCount)
    }

    func substance(_ key: String?) -> JournalSubstance? {
        guard let key else { return nil }
        return substances.first { $0.id == key }
    }

    /// The substances `doses` name, each with its most used spelling and its units, by title.
    static func substances(of doses: [JournalDose]) -> [JournalSubstance] {
        var byKey: [String: [JournalDose]] = [:]
        for dose in doses {
            byKey[dose.substanceKey, default: []].append(dose)
        }
        let found: [JournalSubstance] = byKey.map { key, doses in substance(key: key, doses: doses) }
        return found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// One substance from its doses: the spelling used most, and its units by use.
    private static func substance(key: String, doses: [JournalDose]) -> JournalSubstance {
        var spellings: [String: Int] = [:]
        var unitCounts: [String: Int] = [:]
        for dose in doses {
            spellings[dose.substance, default: 0] += 1
            unitCounts[dose.unit, default: 0] += 1
        }
        let mostUsed = spellings.max { lhs, rhs in lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value }
        let name = mostUsed?.key ?? key
        let title = doses.first { $0.substance == name }?.title ?? name
        let units: [JournalSubstance.UnitCount] = unitCounts
            .map { JournalSubstance.UnitCount(unit: $0.key, count: $0.value) }
            .sorted { lhs, rhs in lhs.count == rhs.count ? lhs.unit < rhs.unit : lhs.count > rhs.count }
        return JournalSubstance(id: key, name: name, title: title, count: doses.count, units: units)
    }
}

extension JournalDose {
    /// The dose `entry` as it is, with what this device may change of it under `editor`.
    @MainActor
    init(_ entry: DoseEntry, title: String, editor: JournalEditor) {
        let route = entry.route
        self.init(
            id: entry.id,
            substance: entry.substance,
            amount: entry.amount,
            unit: entry.unit,
            route: route,
            routeKey: route.rawValue,
            timestamp: entry.timestamp,
            endTime: entry.endTime,
            isUnknownDose: entry.isUnknownDose,
            isByVolume: entry.volumeML != nil || entry.abv != nil,
            sessionID: entry.session?.id,
            dedupKey: DataExportImport.doseDedupKey(for: entry, route: route),
            isEditable: editor.canEdit(entry.id),
            title: title,
            form: [entry.saltForm, entry.isomer, entry.releaseForm].map { $0?.lowercased() ?? "" }.joined(separator: "|"),
        )
    }
}

/// Reads the journal into a ``JournalSnapshot``.
enum JournalSnapshotReader {
    private enum Constants {
        /// Doses read between yields to the main actor.
        static let chunk = 400
    }

    /// The journal in `context` now. Reads the dose log through ``DoseLogEntries`` and the
    /// sessions in one fetch; awaits the substance catalog, which titles and resolution need.
    static func read(in context: ModelContext, customStore: CustomSubstanceStore = .shared) async -> JournalSnapshot {
        await SubstanceStore.loaded()
        let editor = JournalEditor.of()
        let entries = DoseLogEntries.shared.entries(in: context).reversed()
        var doses: [JournalDose] = []
        doses.reserveCapacity(entries.count)
        var titles: [String: String] = [:]
        var resolution: [String: Bool] = [:]
        var unresolved: Set<String> = []
        for (index, entry) in entries.enumerated() {
            if index > 0, index.isMultiple(of: Constants.chunk) { await Task.yield() }
            guard !entry.isGone else { continue }
            let identity = entry.identityKey
            let title: String
            if let known = titles[identity] {
                title = known
            } else {
                title = DoseTitle.resolve(for: entry)
                titles[identity] = title
            }
            let nameKey = entry.substance.lowercased()
            let resolves: Bool
            if let known = resolution[nameKey] {
                resolves = known
            } else {
                resolves = SubstanceLibrary.lookup(entry.substance) != nil
                    || customStore.first(whereName: entry.substance) != nil
                resolution[nameKey] = resolves
            }
            if !resolves { unresolved.insert(entry.substance) }
            doses.append(JournalDose(entry, title: title, editor: editor))
        }
        let sessions = sessionInfo(in: context, doses: doses, editor: editor)
        return JournalSnapshot(doses: doses, sessions: sessions, unresolvedNames: unresolved)
    }

    /// Every session's summary, its dose count and span taken from `doses`.
    private static func sessionInfo(in context: ModelContext, doses: [JournalDose], editor: JournalEditor) -> [UUID: JournalSessionInfo] {
        var bounds: [UUID: (first: Date, last: Date, count: Int, allEditable: Bool)] = [:]
        for dose in doses {
            guard let sessionID = dose.sessionID else { continue }
            if let current = bounds[sessionID] {
                bounds[sessionID] = (
                    min(current.first, dose.timestamp), max(current.last, dose.timestamp),
                    current.count + 1, current.allEditable && dose.isEditable,
                )
            } else {
                bounds[sessionID] = (dose.timestamp, dose.timestamp, 1, dose.isEditable)
            }
        }
        let sessions = (try? context.fetch(FetchDescriptor<Session>())) ?? []
        var result: [UUID: JournalSessionInfo] = [:]
        for session in sessions where !session.isGone {
            let span = bounds[session.id]
            let notes = (session.notes ?? []).filter { !$0.isGone }
            let hasTitle = !(session.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasSummary = !(session.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            result[session.id] = JournalSessionInfo(
                id: session.id,
                start: span?.first ?? session.startDate,
                doseCount: span?.count ?? 0,
                isOverlong: span.map { !SessionClustering.fitsHorizon(first: $0.first, last: $0.last) } ?? false,
                hasContent: hasTitle || hasSummary || !notes.isEmpty,
                isEditable: editor.canEdit(session.id) && (span?.allEditable ?? true)
                    && editor.canEditAll(notes.map(\.id)),
            )
        }
        return result
    }
}
