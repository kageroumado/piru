import Foundation
import SwiftData

// MARK: - Route Mapping

extension RouteOfAdministration {
    /// The route's name in a PsychonautWiki journal file.
    var psylogName: String {
        switch self {
        case .oral: "ORAL"
        case .sublingual: "SUBLINGUAL"
        // PsychonautWiki's journal `AdministrationRoute` has BUCCAL, so this
        // round-trips rather than degrading to ORAL.
        case .buccal: "BUCCAL"
        case .insufflation: "INSUFFLATED"
        case .inhalation: "INHALED"
        case .intravenous: "INTRAVENOUS"
        case .intramuscular: "INTRAMUSCULAR"
        case .subcutaneous: "SUBCUTANEOUS"
        case .transdermal: "TRANSDERMAL"
        // PsychonautWiki's journal `AdministrationRoute` has no TOPICAL case.
        case .topical: "TRANSDERMAL"
        case .rectal: "RECTAL"
        case .other: "ORAL"
        }
    }
}

// MARK: - PsyLog Export

/// One journal in a PsyLog export, and the `consumerName` its doses carry:
/// `nil` for the profile exporting, the person's name for anyone else.
struct PsyLogPerson {
    let name: String?
    let context: ModelContext
    /// The journal's custom substances; those its doses name export as
    /// PsychonautWiki custom substances.
    var customSubstances: [CustomSubstanceEntry] = []
}

/// One PsyLog experience being assembled: a session, a day of session-less
/// doses, or, across people, every session sharing one `sharedExperienceID`.
private struct PsyLogExportGroup {
    /// The first participating session's title; `nil` titles it by its date.
    var title: String?
    var note: String
    /// Overall Shulgin rating attached to the session's summary note, if any.
    var summaryShulgin: (level: Int, timestamp: Date)?
    var start: Date
    var doses: [(entry: DoseEntry, consumer: String?)]
    var notes: [SessionNote]

    mutating func merge(_ other: PsyLogExportGroup) {
        title = title ?? other.title
        if note.isEmpty { note = other.note }
        summaryShulgin = summaryShulgin ?? other.summaryShulgin
        start = min(start, other.start)
        doses += other.doses
        notes += other.notes
    }
}

extension DataExportImport {
    /// This profile's journal as a PsychonautWiki file, every dose unnamed.
    @MainActor
    static func makePsyLogFile(context: ModelContext, customStore: CustomSubstanceStore = .shared) throws -> PsyLogFile {
        try makePsyLogFile(people: [PsyLogPerson(name: nil, context: context, customSubstances: customStore.all)])
    }

    /// Build the PsychonautWiki modern file. Doses are grouped by **session** so
    /// a Piru session becomes a PsyLog "experience" carrying its title and note;
    /// session-less doses (defensive) fall back to one experience per day.
    ///
    /// With more than one person, each dose names its taker (``PsyLogPerson``),
    /// and sessions that share a `sharedExperienceID` become one experience
    /// holding everyone's doses, titled by the first of them that has a title.
    ///
    /// Every custom substance a dose names, and the library lacks, goes into
    /// `customUnits` with its color and its doses and durations per route
    /// (``PsyLogCustomRoutes/roaInfos(for:creationDate:nextID:)``), and its
    /// doses name it by id: PW 18's shape for a custom substance.
    @MainActor
    static func makePsyLogFile(people: [PsyLogPerson]) throws -> PsyLogFile {
        var groups: [PsyLogExportGroup] = []
        var sharedGroups: [UUID: Int] = [:]
        var companions: [PsyLogCompanion] = []
        var companionNames: Set<String> = []
        var customUnits: [PsyLogCustomUnit] = []
        var customUnitIDs: [String: Int] = [:]
        var usedIDs: Set<Int> = []
        var nextRoaInfoID = 1
        for person in people {
            let personGroups = try psyLogGroups(for: person)
            let dosed = personGroups.lazy.flatMap(\.group.doses).map(\.entry)
            let dosedNames = Set(dosed.map { $0.substance.lowercased() })
            for custom in person.customSubstances where dosedNames.contains(custom.name.lowercased())
                && SubstanceStore.shared.timelineRow(custom.name) == nil
                && customUnitIDs[custom.name.lowercased()] == nil {
                var id = PsyLogCustomUnit.id(forName: custom.name)
                while !usedIDs.insert(id).inserted {
                    id = id == Int(Int32.min) ? -1 : id - 1
                }
                customUnitIDs[custom.name.lowercased()] = id
                let firstDose = dosed.filter { $0.substance.lowercased() == custom.name.lowercased() }.map(\.timestamp).min()
                let creationDate = (firstDose ?? Date(timeIntervalSince1970: 0)).msSince1970
                customUnits.append(PsyLogCustomUnit(
                    id: id, name: custom.name, unit: custom.unit, color: "BLUE", note: custom.notes,
                    creationDate: creationDate,
                    roaInfos: PsyLogCustomRoutes.roaInfos(for: custom, creationDate: creationDate, nextID: &nextRoaInfoID),
                ))
            }
            for group in personGroups {
                if people.count > 1, let shared = group.shared {
                    if let index = sharedGroups[shared] {
                        groups[index].merge(group.group)
                        continue
                    }
                    sharedGroups[shared] = groups.count
                }
                groups.append(group.group)
            }
        }
        // After every person's custom units are known, so a name one person
        // has custom never also goes out as another's companion.
        for person in people {
            for color in try person.context.fetch(FetchDescriptor<SubstanceColor>())
                where companionNames.insert(color.substance.lowercased()).inserted {
                let name = PsyLogColorMap.name(nearest: color.tint)
                // A custom substance carries its color on its unit; PW lists
                // only catalog substances as companions.
                if let id = customUnitIDs[color.substance.lowercased()],
                   let index = customUnits.firstIndex(where: { $0.id == id }) {
                    customUnits[index].color = name
                    continue
                }
                companions.append(PsyLogCompanion(color: name, substanceName: color.substance))
            }
        }
        groups.sort { $0.start < $1.start }

        let titleFormatter = DateFormatter()
        titleFormatter.dateFormat = "d MMM yyyy"
        titleFormatter.locale = Locale(identifier: "en_US")
        return PsyLogFile(
            experiences: groups.map {
                psyLogExperience(
                    for: $0, title: $0.title ?? titleFormatter.string(from: $0.start), customUnitIDs: customUnitIDs,
                )
            },
            companions: companions,
            customUnits: customUnits,
        )
    }

    /// One person's doses grouped into experiences, each with the shared
    /// experience its session belongs to.
    @MainActor
    private static func psyLogGroups(for person: PsyLogPerson) throws -> [(group: PsyLogExportGroup, shared: UUID?)] {
        let calendar = Calendar.current
        let entries = try person.context.fetch(FetchDescriptor<DoseEntry>())
        var groups: [(group: PsyLogExportGroup, shared: UUID?)] = []
        for (session, doses) in Dictionary(grouping: entries, by: { $0.session }) {
            let sorted = doses.sorted { $0.timestamp < $1.timestamp }
            if let session {
                let summaryShulgin = SessionNoteService.summaryNote(of: session).flatMap { summary in
                    summary.shulgin.map { ($0, summary.timestamp) }
                }
                groups.append((PsyLogExportGroup(
                    title: session.title,
                    note: session.note ?? "",
                    summaryShulgin: summaryShulgin,
                    start: session.startDate,
                    doses: sorted.map { ($0, person.name) },
                    // The summary already rides in `text`; PW's timed notes carry the
                    // rest of the timeline.
                    notes: session.orderedNotes.filter { $0.kind != .summary },
                ), session.sharedExperienceID))
            } else {
                for (day, dayDoses) in Dictionary(grouping: sorted, by: { calendar.sessionDayStart(for: $0.timestamp) }) {
                    groups.append((
                        PsyLogExportGroup(
                            title: nil, note: "", summaryShulgin: nil, start: day,
                            doses: dayDoses.map { ($0, person.name) }, notes: [],
                        ),
                        nil,
                    ))
                }
            }
        }
        return groups
    }

    @MainActor
    private static func psyLogExperience(
        for group: PsyLogExportGroup,
        title: String,
        customUnitIDs: [String: Int],
    ) -> PsyLogExperience {
        let doses = group.doses.sorted { $0.entry.timestamp < $1.entry.timestamp }
        let ingestions = doses.map { dose -> PsyLogIngestion in
            let entry = dose.entry
            var noteText = entry.notes ?? ""
            if !entry.tags.isEmpty {
                let tagStr = entry.tags.map { "#\($0)" }.joined(separator: " ")
                noteText = noteText.isEmpty ? tagStr : "\(noteText) \(tagStr)"
            }
            let customUnitId = customUnitIDs[entry.substance.lowercased()]
            return PsyLogIngestion(
                substanceName: customUnitId == nil ? entry.substance : nil,
                customUnitId: customUnitId,
                // PW's own shape for a dose taken without knowing how much.
                dose: entry.isUnknownDose ? nil : entry.amount,
                time: entry.timestamp.msSince1970,
                endTime: entry.endTime.flatMap { $0 > entry.timestamp ? $0.msSince1970 : nil },
                route: entry.route.psylogName,
                notes: noteText,
                units: entry.unit,
                consumerName: dose.consumer,
                isDoseAnEstimate: entry.isApproximate,
                estimatedDoseStandardDeviation: entry.amountDeviation,
            )
        }
        let startMs = (doses.first?.entry.timestamp ?? group.start).msSince1970
        let sortedNotes = group.notes.sorted { $0.timestamp < $1.timestamp }
        var ratings: [PsyLogRating] = []
        if let summary = group.summaryShulgin,
           let option = PsyLogRating.option(forShulgin: summary.level) {
            ratings.append(PsyLogRating(time: nil, option: option, creationDate: summary.timestamp.msSince1970))
        }
        var timedNotes: [PsyLogTimedNote] = []
        for note in sortedNotes {
            let ms = note.timestamp.msSince1970
            if let shulgin = note.shulgin, let option = PsyLogRating.option(forShulgin: shulgin) {
                ratings.append(PsyLogRating(time: ms, option: option, creationDate: ms))
            }
            let hasOtherContent = !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || note.mood != nil || note.energy != nil || note.social != nil
                || note.worked != nil || !note.descriptors.isEmpty || note.heartRate != nil
            guard hasOtherContent else { continue }
            // PW has one text field per note, so the structure (rating, mood,
            // energy, descriptors) is flattened into the line — the native
            // format keeps the fields.
            timedNotes.append(PsyLogTimedNote(time: ms, note: TripReport.flattenedLine(for: note)))
        }
        return PsyLogExperience(
            title: title,
            text: group.note,
            creationDate: startMs,
            sortDate: startMs,
            location: doses.lazy.compactMap { psyLogLocation(for: $0.entry) }.first,
            ingestions: ingestions,
            ratings: ratings,
            timedNotes: timedNotes,
        )
    }

    /// A dose's location as the exportable shape, or `nil` if it has no name.
    /// Coordinates are carried when present; a name-only location still
    /// round-trips (PsychonautWiki's shape allows coordinate-less locations).
    private static func psyLogLocation(for entry: DoseEntry) -> PsyLogLocation? {
        guard let name = entry.locationName else { return nil }
        return PsyLogLocation(name: name, latitude: entry.latitude, longitude: entry.longitude)
    }
}
