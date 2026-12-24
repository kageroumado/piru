import Foundation
import SwiftData

// MARK: - Snapshots

/// One dose from another profile's shared session, copied out of their store so
/// it can cross actors and outlive the context that read it.
nonisolated struct SharedDoseSnapshot: Hashable, Sendable, Codable {
    let id: UUID
    let substance: String
    let amount: Double
    let unit: String
    let routeRaw: String
    let timestamp: Date
    let endTime: Date?
    let saltForm: String?
    let isomer: String?
    let releaseForm: String?
    let productName: String?
    let substanceUID: String?
    let displayNameSnapshot: String?
    let mealRaw: String?
    let combinationName: String?
    let volumeML: Double?
    let abv: Double?
    let drinkName: String?
    let isApproximate: Bool
    let amountDeviation: Double?
    let isUnknownDose: Bool
    /// ``DoseEntry/relativeAmountRaw``; absent from snapshots without a level.
    let relativeAmountRaw: Int?
    let isBackgroundMed: Bool
    /// The substance's color in their journal.
    let tint: P3Color

    init(_ entry: DoseEntry, tint: P3Color) {
        id = entry.id
        substance = entry.substance
        amount = entry.amount
        unit = entry.unit
        routeRaw = entry.route.rawValue
        timestamp = entry.timestamp
        endTime = entry.endTime
        saltForm = entry.saltForm
        isomer = entry.isomer
        releaseForm = entry.releaseForm
        productName = entry.productName
        substanceUID = entry.substanceUID
        displayNameSnapshot = entry.displayNameSnapshot
        mealRaw = entry.mealRaw
        combinationName = entry.combinationName
        volumeML = entry.volumeML
        abv = entry.abv
        drinkName = entry.drinkName
        isApproximate = entry.isApproximate
        amountDeviation = entry.amountDeviation
        isUnknownDose = entry.isUnknownDose
        relativeAmountRaw = entry.relativeAmountRaw
        isBackgroundMed = entry.isBackgroundMed
        self.tint = tint
    }
}

extension SharedDoseSnapshot {
    /// The dose as a `DoseEntry` that belongs to no context, for the engines
    /// and row builders that read one. Never inserted anywhere: it exists only
    /// to be drawn.
    func detachedEntry() -> DoseEntry {
        let entry = DoseEntry(
            substance: substance,
            amount: amount,
            unit: unit,
            route: RouteOfAdministration(rawValue: routeRaw) ?? .oral,
            saltForm: saltForm,
            isomer: isomer,
            releaseForm: releaseForm,
            productName: productName,
            substanceUID: substanceUID,
            displayNameSnapshot: displayNameSnapshot,
            timestamp: timestamp,
            endTime: endTime,
            isBackgroundMed: isBackgroundMed,
            meal: mealRaw.flatMap(MealState.init(rawValue:)),
            isApproximate: isApproximate,
            amountDeviation: amountDeviation,
            isUnknownDose: isUnknownDose,
            relativeAmount: relativeAmountRaw.flatMap(RelativeAmount.init(rawValue:)),
            volumeML: volumeML,
            abv: abv,
            drinkName: drinkName,
            combinationName: combinationName,
        )
        entry.id = id
        return entry
    }
}

/// A timestamped note from another profile's shared session.
nonisolated struct SharedNoteSnapshot: Hashable, Sendable, Identifiable, Codable {
    let id: UUID
    let timestamp: Date
    let text: String
}

/// One other profile's side of a shared experience: their session (every one
/// of theirs carrying the id, merged) and what they logged in it.
nonisolated struct SharedSessionSnapshot: Hashable, Sendable {
    let profileID: UUID
    /// Their session's id; the earliest when they have more than one.
    let sessionID: UUID
    let title: String?
    let summary: String?
    let startDate: Date
    let doses: [SharedDoseSnapshot]
    let notes: [SharedNoteSnapshot]
    /// Their own body weight, when their journal records one.
    let weightKg: Double?
}

// MARK: - Reading

/// Reads other profiles' stores for shared experiences, on ``DatabaseActor``
/// with a fresh context per read, so nothing here touches the main actor or
/// keeps a model object alive.
nonisolated enum SharedExperienceReader {
    /// `profileID`'s side of `experienceID` in `container`, or `nil` when they
    /// have no session carrying it.
    @DatabaseActor
    static func session(
        experienceID: UUID,
        profileID: UUID,
        in container: ModelContainer,
    ) -> SharedSessionSnapshot? {
        let context = ModelContext(container)
        let target: UUID? = experienceID
        let descriptor = FetchDescriptor<Session>(
            predicate: #Predicate { $0.sharedExperienceID == target },
            sortBy: [SortDescriptor(\.startDate)],
        )
        guard let sessions = try? context.fetch(descriptor), !sessions.isEmpty else { return nil }
        return snapshot(of: sessions, profileID: profileID, context: context)
    }

    /// `profileID`'s session in `container` that overlaps `window`, for someone the owner marked
    /// as with them in a session (``Session/audiencePeople``) whose own session carries no shared
    /// experience of the owner's. `nil` when they logged nothing around that time.
    @DatabaseActor
    static func session(
        overlapping window: DateInterval,
        reach: ExperienceReach,
        profileID: UUID,
        in container: ModelContainer,
    ) -> SharedSessionSnapshot? {
        let context = ModelContext(container)
        let earliest = window.start.addingTimeInterval(-reach.tolerance - reach.horizon)
        let latest = window.end.addingTimeInterval(reach.tolerance)
        let descriptor = FetchDescriptor<Session>(predicate: #Predicate { $0.startDate >= earliest && $0.startDate <= latest })
        let candidates = ((try? context.fetch(descriptor)) ?? []).filter { !($0.doses ?? []).isEmpty }
        let windows = candidates.map(ExperienceReach.window(of:))
        guard let index = reach.closest(to: window, in: windows) else { return nil }
        return snapshot(of: [candidates[index]], profileID: profileID, context: context)
    }

    /// The time each of `container`'s sessions with a dose covers, among those starting from
    /// `range`'s start (less ``ExperienceReach/horizon``) to its end.
    @DatabaseActor
    static func sessionWindows(in container: ModelContainer, around range: DateInterval, reach: ExperienceReach) -> [DateInterval] {
        let context = ModelContext(container)
        let earliest = range.start.addingTimeInterval(-reach.tolerance - reach.horizon)
        let latest = range.end.addingTimeInterval(reach.tolerance)
        let descriptor = FetchDescriptor<Session>(predicate: #Predicate { $0.startDate >= earliest && $0.startDate <= latest })
        return ((try? context.fetch(descriptor)) ?? []).filter { !($0.doses ?? []).isEmpty }.map(ExperienceReach.window(of:))
    }

    /// The active profile's side of `experienceID`: the time its sessions carrying it cover and
    /// the people it marked as with them, or `nil` when no session of theirs carries it.
    @DatabaseActor
    static func ownSide(experienceID: UUID, in container: ModelContainer) -> (window: DateInterval, people: Set<UUID>)? {
        let context = ModelContext(container)
        let target: UUID? = experienceID
        let sessions = (try? context.fetch(FetchDescriptor<Session>(predicate: #Predicate { $0.sharedExperienceID == target }))) ?? []
        let windows = sessions.map(ExperienceReach.window(of:))
        guard let start = windows.map(\.start).min(), let end = windows.map(\.end).max() else { return nil }
        return (DateInterval(start: start, end: end), sessions.reduce(into: Set()) { $0.formUnion($1.audiencePeople) })
    }

    private static func snapshot(of sessions: [Session], profileID: UUID, context: ModelContext) -> SharedSessionSnapshot {
        let first = sessions[0]
        let entries = sessions.flatMap { $0.doses ?? [] }.sorted { $0.timestamp < $1.timestamp }
        let names = Set(entries.map { $0.substance.lowercased() })
        let colors = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        var tintMap: [String: P3Color] = [:]
        for color in colors where names.contains(color.substance.lowercased()) {
            tintMap[color.substance.lowercased()] = color.tint
        }
        let doses = entries.map { SharedDoseSnapshot($0, tint: SubstancePalette.tint(for: $0.substance, tintMap: tintMap)) }

        let notes = sessions.flatMap { $0.notes ?? [] }
            .filter { $0.kind != .summary && $0.hasContent }
            .sorted { $0.timestamp < $1.timestamp }
            .map { SharedNoteSnapshot(id: $0.id, timestamp: $0.timestamp, text: $0.text) }
        let summary = sessions.compactMap(\.note).first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let weight = (try? context.fetch(FetchDescriptor<UserProfileRecord>()))?.first?.bodyWeightKg

        return SharedSessionSnapshot(
            profileID: profileID,
            sessionID: first.id,
            title: sessions.compactMap(\.title).first,
            summary: summary,
            startDate: entries.first?.timestamp ?? first.startDate,
            doses: doses,
            notes: notes,
            weightKg: weight,
        )
    }

    /// One linked session in a store: its id, its experience, whether it holds a dose, the time it
    /// covers, and the people marked as with them in it.
    struct LinkedSession: Hashable, Sendable {
        let sessionID: UUID
        let experienceID: UUID
        let hasDoses: Bool
        let window: DateInterval
        let people: Set<UUID>
    }

    /// Every session in `container` that is part of a shared experience, with the people marked in
    /// each when `withPeople` (only the active profile's marks are read).
    @DatabaseActor
    static func linkedSessions(in container: ModelContainer, withPeople: Bool = false) -> [LinkedSession] {
        let context = ModelContext(container)
        let descriptor = FetchDescriptor<Session>(predicate: #Predicate { $0.sharedExperienceID != nil })
        let sessions = (try? context.fetch(descriptor)) ?? []
        return sessions.compactMap { session in
            session.sharedExperienceID.map {
                LinkedSession(
                    sessionID: session.id, experienceID: $0, hasDoses: !(session.doses ?? []).isEmpty,
                    window: ExperienceReach.window(of: session), people: withPeople ? session.audiencePeople : [],
                )
            }
        }
    }
}

/// How far apart two people's sessions may be and still be one night, as plain values the
/// readers off the main actor take.
nonisolated struct ExperienceReach: Hashable, Sendable {
    /// The gap the clustering always joins doses across.
    let tolerance: TimeInterval
    /// The longest a session spans, so older starts are never fetched.
    let horizon: TimeInterval

    /// The time a session covers: its first dose to its last.
    static func window(of session: Session) -> DateInterval {
        let end = max(session.lastDoseDate ?? session.startDate, session.startDate)
        return DateInterval(start: session.startDate, end: end)
    }

    /// The index of the candidate within ``tolerance`` of `window` that started closest to it;
    /// `nil` when none is near enough.
    func closest(to window: DateInterval, in candidates: [DateInterval]) -> Int? {
        let reach = DateInterval(start: window.start.addingTimeInterval(-tolerance), end: window.end.addingTimeInterval(tolerance))
        return candidates.indices
            .filter { reach.intersects(candidates[$0]) }
            .min { abs(candidates[$0].start.timeIntervalSince(window.start)) < abs(candidates[$1].start.timeIntervalSince(window.start)) }
    }
}
