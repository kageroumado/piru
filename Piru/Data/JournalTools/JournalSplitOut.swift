import Foundation
import SwiftData

/// Split Out: chosen doses as a Piru file of their own, in the format a backup is written in, so
/// Restore Backup reads it into any journal.
///
/// A session whose every dose is chosen goes out whole: title, summary, notes and check-in
/// settings. One chosen in part carries only the chosen doses. Who a session is shared with stays
/// behind: those links belong to this journal.
enum JournalSplitOut {
    /// What the file holds besides doses, for the screen to say.
    struct Contents: Equatable {
        var doses = 0
        var wholeSessions = 0
        var partialSessions = 0
        var customSubstances = 0
    }

    /// The file for the doses of `ids`, with the custom substances they name when
    /// `includingCustomSubstances`.
    static func file(
        for ids: Set<UUID>, includingCustomSubstances: Bool, in context: ModelContext,
        customStore: CustomSubstanceStore = .shared, now: Date = .now,
    ) -> (file: PiruFile, contents: Contents) {
        let entries = DoseLogEntries.shared.entries(in: context)
            .filter { !$0.isGone && ids.contains($0.id) }
            .sorted { $0.timestamp < $1.timestamp }
        var contents = Contents(doses: entries.count)
        var bySession: [UUID: (session: Session, doses: [DoseEntry])] = [:]
        var orphans: [DoseEntry] = []
        for entry in entries {
            if let session = entry.session, !session.isGone {
                bySession[session.id, default: (session, [])].doses.append(entry)
            } else {
                orphans.append(entry)
            }
        }
        var sessions: [PiruSessionData] = []
        for (session, doses) in bySession.values.sorted(by: { $0.session.startDate < $1.session.startDate }) {
            let whole = session.orderedDoses.allSatisfy { ids.contains($0.id) }
            if whole { contents.wholeSessions += 1 } else { contents.partialSessions += 1 }
            sessions.append(sessionData(session, doses: doses, whole: whole))
        }

        var custom: [PiruCustomSubstanceData] = []
        if includingCustomSubstances {
            var names = Set(entries.map { $0.substance.lowercased() })
            names.formUnion(entries.compactMap { $0.combinationName?.lowercased() })
            custom = customStore.all.filter { names.contains($0.name.lowercased()) }.map(PiruCustomSubstanceData.init)
            contents.customSubstances = custom.count
        }
        let named = Set(entries.map { $0.substance.lowercased() })
        let colors = ((try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? [])
            .filter { named.contains($0.substance.lowercased()) && (!$0.usesDefault || $0.isLegacy) }
            .map { PiruColorData(substance: $0.substance, p3: $0.tint, syncGeneration: $0.syncGeneration) }

        let file = PiruFile(
            piruExportVersion: DataExportImport.piruExportVersion,
            appVersion: DataExportImport.appVersionString,
            exportedAt: now.msSince1970,
            sessions: sessions,
            orphanDoses: orphans.map(DataExportImport.piruDoseData),
            dailyDoseItems: [],
            substanceColors: colors,
            favorites: [],
            customSubstances: custom,
        )
        return (file, contents)
    }

    private static func sessionData(_ session: Session, doses: [DoseEntry], whole: Bool) -> PiruSessionData {
        let startDate = whole ? session.startDate : doses.first?.timestamp ?? session.startDate
        return PiruSessionData(
            id: session.id,
            startDate: startDate.msSince1970,
            title: whole ? session.title : nil,
            note: whole ? session.note : nil,
            doses: doses.map(DataExportImport.piruDoseData),
            notes: whole ? session.orderedNotes.map(PiruSessionNoteData.init) : nil,
            checkInIntervalMinutes: whole ? session.checkInIntervalMinutes : nil,
            checkInOffsetMinutes: whole ? session.checkInOffsetMinutes : nil,
            checkInOffered: whole ? session.checkInOffered : nil,
            checkInFollowsDoses: whole ? session.checkInFollowsDoses : nil,
            sharedExperienceID: nil,
            audience: nil,
        )
    }
}
