import Foundation
import Observation

/// One call an agent made, as the activity log keeps it. It holds the names of
/// the arguments the call carried and never a value: no substance, no amount,
/// no word of a note.
nonisolated struct AgentAuditEntry: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    /// The grant that made the call; `nil` when the token named none.
    let grantID: UUID?
    let grantName: String?
    /// A tool's name, `resource:` and a resource's name, or `approve:` or
    /// `reject:` and the write tool a proposal was for.
    let tool: String
    /// The members of the arguments that the tool's own schema names, sorted.
    let parameterKeys: [String]
    /// `ok`, or the refusal's ``AgentErrorCode``.
    let outcome: String
    let durationMs: Int

    static let successOutcome = "ok"
}

/// The last 1,000 calls of one journal lens, newest last. One JSON row per
/// line in the lens's folder (``AgentFiles``): a call appends a line, and the
/// file is rewritten to the newest rows once it has grown a quarter past the cap.
@MainActor
@Observable
final class AgentAuditLog {
    static let capacity = 1_000

    private enum Constants {
        static let fileName = "activity.jsonl"
        /// Lines the file may hold past ``capacity`` before it is rewritten.
        static let slack = 250
        /// A refusal that names no grant, or repeats under one, is logged at
        /// most once in this long, so a caller without a grant cannot push
        /// the real calls out of the log.
        static let throttle: TimeInterval = 60
    }

    private(set) var entries: [AgentAuditEntry]

    @ObservationIgnored private let file: URL
    @ObservationIgnored private var linesOnDisk: Int
    @ObservationIgnored private var lastThrottled: [String: Date] = [:]

    init(folder: URL) {
        file = folder.appendingPathComponent(Constants.fileName)
        let stored = AgentFiles.readLines(AgentAuditEntry.self, from: file)
        linesOnDisk = stored.count
        entries = Array(stored.suffix(Self.capacity))
    }

    /// Add `entry`, dropping the oldest past the cap.
    func record(_ entry: AgentAuditEntry) {
        entries.append(entry)
        if entries.count > Self.capacity {
            entries.removeFirst(entries.count - Self.capacity)
        }
        if linesOnDisk >= Self.capacity + Constants.slack {
            if AgentFiles.writeLines(entries, to: file) { linesOnDisk = entries.count }
        } else if AgentFiles.appendLine(entry, to: file) {
            linesOnDisk += 1
        }
    }

    /// Add `entry` unless one under the same `key` was added within the last
    /// minute. For refusals anyone can cause without a grant, or cause without end.
    func recordThrottled(_ entry: AgentAuditEntry, key: String) {
        if let last = lastThrottled[key], entry.timestamp.timeIntervalSince(last) < Constants.throttle, entry.timestamp >= last {
            return
        }
        lastThrottled[key] = entry.timestamp
        record(entry)
    }

    func clear() {
        entries = []
        lastThrottled = [:]
        if AgentFiles.writeLines([AgentAuditEntry](), to: file) { linesOnDisk = 0 }
    }
}
