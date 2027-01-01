import Foundation

/// One kind of data an agent may read. A grant holds a set of these, and every
/// tool names the scopes it needs.
nonisolated enum AgentScope: String, Codable, CaseIterable, Sendable {
    /// The substance catalog and its interaction rules. Holds nothing from a journal.
    case reference
    /// The doses still acting now: phases, elimination and their interactions.
    case active
    /// Past sessions and doses, as far back as the grant's lookback reaches.
    case history
    /// The tolerance model's state per mechanism class.
    case tolerance
    /// Usage summaries and how the routine was kept.
    case insights
    /// Everything a person typed freely: session notes and summaries, a dose's
    /// note, effect descriptors, and tags.
    case notes
    /// Stock on hand and the routine's schedule.
    case inventory
    /// Heart rate and body weight.
    case vitals
    /// Where a dose was logged: place names and coordinates.
    case locations
}

/// Whether an agent may write, and how a write reaches the journal.
nonisolated enum AgentWriteMode: String, Codable, CaseIterable, Sendable {
    /// Write tools are absent from the tool list and refused when called.
    case disabled
    /// A write becomes a proposal that a person approves in Piru.
    case stageAndConfirm
    /// A write is saved at once, within the grant's ``AgentWritePolicy``.
    case direct
}

/// One thing an agent may add to a journal. Each adds a row and changes no
/// existing one.
nonisolated enum AgentWriteTool: String, Codable, CaseIterable, Sendable {
    case logDose
    case addSessionNote
    case restockInventory
}

/// The limits on every write a grant makes.
nonisolated struct AgentWritePolicy: Codable, Equatable, Sendable {
    /// The write tools the grant may call. Empty until each is turned on.
    var allowedTools: Set<AgentWriteTool>
    /// Writes allowed in any 24 hours, proposals waiting for approval included.
    var maxWritesPerDay: Int
    /// When set, the only substances a write may name, each by name, alias
    /// or PSID. A name resolves through the catalog before it is compared.
    var allowedSubstances: [String]?
    /// How far in the past a write's time may lie.
    var maxBackdateHours: Int
    /// Refuse a dose that the interaction rules rank dangerous with what is active.
    var requireDryRunCheck: Bool

    static let writesPerDayRange = 1 ... 100
    static let backdateHoursRange = 0 ... 24 * 30
    /// How far ahead of now a write's time may lie.
    static let futureLimit: TimeInterval = 3_600

    init(
        allowedTools: Set<AgentWriteTool> = [],
        maxWritesPerDay: Int = 10,
        allowedSubstances: [String]? = nil,
        maxBackdateHours: Int = 24,
        requireDryRunCheck: Bool = false,
    ) {
        self.allowedTools = allowedTools
        self.maxWritesPerDay = min(max(maxWritesPerDay, Self.writesPerDayRange.lowerBound), Self.writesPerDayRange.upperBound)
        self.allowedSubstances = allowedSubstances
        self.maxBackdateHours = min(max(maxBackdateHours, Self.backdateHoursRange.lowerBound), Self.backdateHoursRange.upperBound)
        self.requireDryRunCheck = requireDryRunCheck
    }

    private enum CodingKeys: String, CodingKey {
        case allowedTools
        case maxWritesPerDay
        case allowedSubstances
        case maxBackdateHours
        case requireDryRunCheck
    }

    /// A stored policy is read through the same clamps as a new one, so a file
    /// edited by hand cannot widen a limit past its range.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            allowedTools: values.decodeIfPresent(Set<AgentWriteTool>.self, forKey: .allowedTools) ?? [],
            maxWritesPerDay: values.decodeIfPresent(Int.self, forKey: .maxWritesPerDay) ?? 10,
            allowedSubstances: values.decodeIfPresent([String].self, forKey: .allowedSubstances),
            maxBackdateHours: values.decodeIfPresent(Int.self, forKey: .maxBackdateHours) ?? 24,
            requireDryRunCheck: values.decodeIfPresent(Bool.self, forKey: .requireDryRunCheck) ?? false,
        )
    }
}
