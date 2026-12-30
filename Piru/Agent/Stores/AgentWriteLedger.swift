import Foundation
import Observation

/// One write an agent made to a journal: which grant, which tool, and the rows
/// it added, so the person can find what an agent wrote in one place.
nonisolated struct AgentWriteRecord: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let grantID: UUID
    let grantName: String
    let tool: AgentWriteTool
    /// The ids of the rows the write added: dose entries, a session note, or
    /// the stock item it restocked.
    let entryIDs: [UUID]
    /// The profile whose journal took the write.
    let journalID: UUID
}

/// The writes agents made through one journal lens's grants, newest last, and
/// the count each grant's daily quota is checked against. One JSON row per
/// line in the lens's folder (``AgentFiles``).
@MainActor
@Observable
final class AgentWriteLedger {
    static let capacity = 2_000

    private enum Constants {
        static let fileName = "writes.jsonl"
        static let slack = 250
        static let quotaWindow: TimeInterval = 86_400
    }

    private(set) var records: [AgentWriteRecord]

    @ObservationIgnored private let file: URL
    @ObservationIgnored private var linesOnDisk: Int

    init(folder: URL) {
        file = folder.appendingPathComponent(Constants.fileName)
        let stored = AgentFiles.readLines(AgentWriteRecord.self, from: file)
        linesOnDisk = stored.count
        records = Array(stored.suffix(Self.capacity))
    }

    func record(_ write: AgentWriteRecord) {
        records.append(write)
        if records.count > Self.capacity {
            records.removeFirst(records.count - Self.capacity)
        }
        if linesOnDisk >= Self.capacity + Constants.slack {
            if AgentFiles.writeLines(records, to: file) { linesOnDisk = records.count }
        } else if AgentFiles.appendLine(write, to: file) {
            linesOnDisk += 1
        }
    }

    /// How many writes grant `id` made in the 24 hours before `now`.
    func writeCount(for id: UUID, inDayBefore now: Date) -> Int {
        let start = now.addingTimeInterval(-Constants.quotaWindow)
        return records.count { $0.grantID == id && $0.timestamp > start && $0.timestamp <= now }
    }
}

/// At most 60 calls a minute per grant, counted over a sliding minute and held
/// in memory: a restart forgets it, and the worst that follows is one more minute.
@MainActor
final class AgentRateLimiter {
    static let callsPerMinute = 60
    private static let window: TimeInterval = 60

    private var calls: [UUID: [Date]] = [:]

    /// Whether grant `id` may make a call at `now`; a call let through is counted.
    func admit(_ id: UUID, at now: Date) -> Bool {
        let start = now.addingTimeInterval(-Self.window)
        var recent = (calls[id] ?? []).filter { $0 > start && $0 <= now }
        guard recent.count < Self.callsPerMinute else {
            calls[id] = recent
            return false
        }
        recent.append(now)
        calls[id] = recent
        return true
    }
}
