import AppIntents
import Foundation

/// "Log Dose": saves a dose straight to the journal, with no screen. For
/// Shortcuts, Siri and any automation that already knows what was taken — an
/// LLM shortcut that parses "27 mg of Concerta at 9:30 on an empty stomach"
/// hands it the pieces. Returns the entry's id so a shortcut can chain on it,
/// and says which interaction rules the dose meets with what was active.
/// With Dry Run it saves nothing and returns what the models say about the
/// dose instead.
struct LogDoseIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Dose"
    static let description = IntentDescription(
        "Saves a dose to the journal without opening Piru.",
        categoryName: "Journal",
    )
    // Never `.alwaysAllowed`: a dose is health data, and this must not run
    // from Siri on a locked phone.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Substance")
    var substance: SubstanceEntity

    @Parameter(title: "Amount", description: "Leave empty to log the dose with an unknown amount. For a combination product, enter the number of units taken, or the volume in mL for a liquid.")
    var amount: Double?

    @Parameter(title: "Unit", description: "Uses the substance's usual unit for the route if left empty.")
    var unit: String?

    @Parameter(title: "Route", description: "Uses the substance's usual route if left empty.")
    var route: RouteOfAdministration?

    @Parameter(title: "Time", description: "Uses the current time if left empty.")
    var time: Date?

    @Parameter(title: "Meal", description: "What was eaten before an oral dose.")
    var meal: MealState?

    @Parameter(title: "Notes")
    var notes: String?

    @Parameter(title: "Tags")
    var tags: [String]?

    @Parameter(
        title: "Dry Run",
        description: "Checks the dose against what is active and returns what the models say about it, saving nothing.",
        default: false,
    )
    var dryRun: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$amount) \(\.$unit) of \(\.$substance)") {
            \.$route
            \.$time
            \.$meal
            \.$notes
            \.$tags
            \.$dryRun
        }
    }

    // `perform` is nonisolated by inference, and the save and its summary read
    // main-actor state; the framework hops here for an async witness.
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let request = DoseIntentLogger.Request(
            name: substance.typedName,
            amount: amount,
            unit: unit,
            route: route,
            time: time,
            meal: meal,
            notes: notes,
            tags: tags ?? [],
        )
        if dryRun {
            let answer = await Self.dryRun(request)
            return .result(value: answer.value ?? "", dialog: answer.intentDialog)
        }
        // Checked before the save, so the dose is compared with what was
        // active and not with itself.
        let warnings = await Self.interactionSentence(for: request)
        let entries = try await DoseIntentLogger.log(request)
        guard let first = entries.first else { throw DoseIntentLogger.Failure.unknownSubstance(substance.typedName) }
        let summary = DoseIntentLogger.summary(for: entries)
        let logged = String(localized: "Logged \(summary).")
        let dialog = warnings.map { "\(logged) \($0)" } ?? logged
        return .result(value: first.id.uuidString, dialog: IntentDialog(LocalizedStringResource(stringLiteral: dialog)))
    }

    /// The simulation tool's arguments for `request`.
    @MainActor
    static func simulation(of request: DoseIntentLogger.Request) -> [String: AgentJSON] {
        var arguments: [String: AgentJSON] = ["substance": .string(request.name)]
        if let amount = request.amount { arguments["amount"] = .number(amount) }
        if let unit = request.unit?.trimmingCharacters(in: .whitespaces), !unit.isEmpty { arguments["unit"] = .string(unit) }
        if let route = request.route { arguments["route"] = .string(route.rawValue) }
        if let time = request.time { arguments["atTime"] = .string(AgentWrites.stamp(time)) }
        return arguments
    }

    /// What the models say about `request` with nothing saved: the simulation
    /// tool's result as JSON, and a line naming the dose and any notable
    /// interaction. Runs through the agent pipeline under the Shortcuts policy.
    @MainActor
    static func dryRun(_ request: DoseIntentLogger.Request, enforcer: AgentPolicyEnforcer = .shared) async -> ShortcutsAgent.Answer {
        var arguments = simulation(of: request)
        arguments["includeTolerance"] = .bool(false)
        switch await ShortcutsAgent.read(AgentSimulateDose.tool.name, arguments, as: AgentSimulateDose.Output.self, enforcer: enforcer) {
        case let .failure(error):
            return .refused(error)
        case let .success(read):
            var sentences = [String(localized: "Nothing was saved. Piru would log \(describe(read.output.doses)).")]
            if let report = read.output.interactions, let warnings = ShortcutsAgent.warningSentence(report) {
                sentences.append(warnings)
            }
            return ShortcutsAgent.Answer(value: read.json.text, dialog: sentences.joined(separator: " "))
        }
    }

    /// The notable interactions of `request` with what is active, as one
    /// line, or `nil` when there are none or the Shortcuts policy does not
    /// let the check read what is active. A refused check never stops the save.
    @MainActor
    static func interactionSentence(
        for request: DoseIntentLogger.Request, enforcer: AgentPolicyEnforcer = .shared,
    ) async -> String? {
        var arguments = simulation(of: request)
        arguments["includeTolerance"] = .bool(false)
        guard case let .success(read) = await ShortcutsAgent.read(
            AgentSimulateDose.tool.name, arguments, as: AgentSimulateDose.Output.self, enforcer: enforcer,
        ), let report = read.output.interactions else { return nil }
        return ShortcutsAgent.warningSentence(report)
    }

    /// "100 mg Caffeine, oral" for each simulated row, in the app's language.
    @MainActor
    private static func describe(_ rows: [AgentSimulateDose.DoseRow]) -> String {
        rows.map { row in
            let name = row.productName ?? row.substance
            let route = RouteOfAdministration(rawValue: row.route).map { String(localized: $0.localizedName) } ?? row.route
            guard let amount = row.amount else { return "\(name) (\(String(localized: "unknown amount"))), \(route)" }
            return "\(amount.doseFormatted) \(row.unit.unitDisplay(for: amount)) \(name), \(route)"
        }.joined(separator: "; ")
    }
}
