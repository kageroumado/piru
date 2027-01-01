import Foundation
import SwiftData

/// The journal as Journal Tools see it, read once per change of the dose log and shared by the
/// tools screen and every tool pushed from it.
@Observable
@MainActor
final class JournalToolsStore {
    private(set) var snapshot: JournalSnapshot?
    private(set) var report: JournalCheckReport?
    /// Moves each time a new snapshot lands, for the tools to plan again.
    private(set) var generation = 0
    @ObservationIgnored private var readRevision: Int?

    /// Reads the journal when the dose log moved since the last read.
    func load(in context: ModelContext) async {
        let revision = DoseLogService.shared.revision(for: context)
        guard snapshot == nil || revision != readRevision else { return }
        let read = await JournalSnapshotReader.read(in: context)
        let checked = await Self.check(read)
        snapshot = read
        report = checked
        readRevision = revision
        generation += 1
    }

    @concurrent
    private nonisolated static func check(_ snapshot: JournalSnapshot) async -> JournalCheckReport {
        JournalCheck.report(snapshot)
    }
}

/// What applying a tool came to, for its alert.
enum JournalToolResult: Identifiable {
    /// The change landed after a copy was set aside.
    case done(JournalToolsWriter.Outcome)
    /// No copy could be made, so nothing changed.
    case copyFailed

    var id: String {
        switch self {
        case let .done(outcome): "done-\(outcome.doses)-\(outcome.sessions)"
        case .copyFailed: "copyFailed"
        }
    }
}

/// The one way a tool writes: a Saved Copy first, then the write, then a fresh read.
enum JournalToolApply {
    static func run(
        store: JournalToolsStore, context: ModelContext, write: () -> JournalToolsWriter.Outcome,
    ) async -> JournalToolResult {
        do {
            try await JournalToolsWriter.saveCopy()
        } catch {
            return .copyFailed
        }
        let outcome = write()
        await store.load(in: context)
        return .done(outcome)
    }
}

/// The shared choice of entries at the top of each tool: a substance (or all of them), one of its
/// units when it was logged in more than one, and a range of days.
@Observable
@MainActor
final class JournalSelectionModel {
    let allowsAll: Bool
    var substanceKey: String? {
        didSet { if substanceKey != oldValue { unit = nil } }
    }

    var unit: String?
    var limitsDays = false
    var fromDay = Date.now
    var toDay = Date.now

    init(allowsAll: Bool) {
        self.allowsAll = allowsAll
    }

    var selection: JournalSelection {
        JournalSelection(
            substanceKey: substanceKey,
            unit: unit,
            days: limitsDays ? min(fromDay, toDay) ... max(fromDay, toDay) : nil,
        )
    }

    /// Whether the choice names any entries yet: a tool without All waits for a substance.
    var isReady: Bool {
        allowsAll || substanceKey != nil
    }
}

/// One entry in a tool's preview, its text worked out when the plan is.
struct JournalChangeRow: Identifiable {
    let id: UUID
    let title: String
    /// What changes, or the amount and time.
    let detail: String
}

@MainActor
extension JournalDose {
    /// "250 mg · 3 Jan 2026 at 21:40", or "? mg · …" for an unknown dose.
    var amountText: String {
        "\(isUnknownDose ? "?" : amount.doseFormatted) \(unit)"
    }

    var timeText: String {
        timestamp.formatted(date: .abbreviated, time: .shortened)
    }

    /// The row a preview shows for the dose as it is.
    var changeRow: JournalChangeRow {
        JournalChangeRow(id: id, title: title, detail: "\(amountText) · \(timeText)")
    }
}
