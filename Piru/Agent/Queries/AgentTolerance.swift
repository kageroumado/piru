import Foundation
import SwiftData

/// `piru_get_tolerance`: the tolerance model's state per receptor class,
/// replayed from the doses the grant may read.
@MainActor
enum AgentTolerance {
    private enum Limits {
        static let names = 20
        static let nameLength = 120
        /// A class whose curve has shifted less than this, with nothing bound
        /// now, is left out unless inactive classes are asked for.
        static let activeShift = 1.01
        static let activeOccupancy = 0.01
    }

    nonisolated struct Input: Codable, Equatable, Sendable {
        var substances: [String]?
        var classes: [String]?
        var includeInactive: Bool?
    }

    nonisolated struct Layers: Codable, Equatable, Sendable {
        let sAcute: Double
        let sAdaptive: Double
        let sDeep: Double
        let sSynthesis: Double
    }

    nonisolated struct ClassRow: Codable, Equatable, Sendable {
        let receptorClass: String
        /// The dose-response right-shift: 1 is naive, larger means the same dose does less.
        let shiftFactor: Double
        /// Modeled fraction of the naive effect left at the usual dose.
        let responseFraction: Double
        let severity: Double
        let layers: Layers
        let occupancyNow: Double
        let chronicExposure: Double
        let confidence: String
        let contributors: [String]
        let subTargets: [String]
        let safetyShiftFactor: Double?
        let safetyEndpointKind: String?
        /// How far the desired effect's tolerance has run ahead of the safety endpoint's.
        let safetyGap: Double?
        let effectShifts: [String: Double]
    }

    nonisolated struct Output: Codable, Equatable, Sendable {
        let classes: [ClassRow]
        /// Logged substances the model lacks binding or kinetic data for.
        let incompleteDataSubstances: [String]
        /// Days of doses the replay read.
        let replayDays: Int
        let truncatedByPolicy: Bool
    }

    static let classRowSchema = AgentSchema.object([
        .required("receptorClass", .oneOf(ReceptorClasses.ReceptorClass.allCases.map(\.rawValue))),
        .required("shiftFactor", .anyNumber, "Dose-response right-shift: 1 is naive, larger means the same dose does less."),
        .required("responseFraction", .anyNumber, "Modeled fraction of the naive effect left at the usual dose."),
        .required("severity", .anyNumber, "1 minus responseFraction."),
        .required("layers", .object([
            .required("sAcute", .anyNumber),
            .required("sAdaptive", .anyNumber),
            .required("sDeep", .anyNumber),
            .required("sSynthesis", .anyNumber),
        ])),
        .required("occupancyNow", .anyNumber),
        .required("chronicExposure", .anyNumber),
        .required("confidence", .oneOf(ConfidenceTier.allCases.map(\.rawValue))),
        .required("contributors", .list(.anyString)),
        .required("subTargets", .list(.anyString)),
        .optional("safetyShiftFactor", .anyNumber),
        .optional("safetyEndpointKind", .anyString),
        .optional(
            "safetyGap", .anyNumber,
            "Tolerance to the desired effect divided by tolerance at the safety endpoint. Above 1, the effect has faded faster than the risk.",
        ),
        .required("effectShifts", .dictionary(.anyNumber)),
    ])

    static let tool = AgentTool(
        "piru_get_tolerance",
        title: "Tolerance state",
        description: """
        The tolerance model's current state per receptor class, replayed from logged doses: how far each \
        dose-response curve has shifted, how much effect the model expects at a usual dose, and the gap to \
        the safety endpoint where one is modeled. A model estimate with a stated confidence, not a measurement.
        """,
        scopes: [.tolerance],
        input: [
            .optional("substances", .list(.text(Limits.nameLength), max: Limits.names), "Only classes these substances contribute to."),
            .optional(
                "classes", .list(.oneOf(ReceptorClasses.ReceptorClass.allCases.map(\.rawValue)), max: Limits.names),
                "Only these receptor classes.",
            ),
            .optional("includeInactive", .boolean, "Include classes with no shift and nothing bound now. Default false."),
        ],
        output: [
            .required("classes", .list(classRowSchema)),
            .required("incompleteDataSubstances", .list(.anyString), "Logged substances the model lacks data for; they are missing from the classes above."),
            .required("replayDays", .anyInteger),
            .required("truncatedByPolicy", .boolean, "The grant's lookback is shorter than the model's own window, so older doses were not replayed."),
        ],
        run: run,
    )

    static func run(_ call: AgentCall, _ input: Input) async throws -> Output {
        var wantedSubstances: Set<String> = []
        for name in input.substances ?? [] {
            try await wantedSubstances.insert(call.resolve(name).substance.name.lowercased())
        }
        let wantedClasses = Set(input.classes ?? [])
        let includeInactive = input.includeInactive ?? false

        let replay = try await replay(for: call)
        let rows = replay.states.values
            .filter { state in
                if !wantedClasses.isEmpty, !wantedClasses.contains(state.receptorClass.rawValue) { return false }
                if !wantedSubstances.isEmpty,
                   !state.contributors.contains(where: { wantedSubstances.contains(canonical($0)) }) { return false }
                return includeInactive || state.shiftFactor > Limits.activeShift || state.occupancyNow > Limits.activeOccupancy
            }
            .sorted { ($0.severity, $1.receptorClass.rawValue) > ($1.severity, $0.receptorClass.rawValue) }
            .map(row)
        return Output(
            classes: rows, incompleteDataSubstances: replay.incomplete, replayDays: replay.days,
            truncatedByPolicy: replay.truncatedByPolicy,
        )
    }

    // MARK: Replay

    struct Replay {
        let states: [ReceptorClasses.ReceptorClass: ClassTolerance]
        let incomplete: [String]
        let days: Int
        let truncatedByPolicy: Bool
    }

    /// The tolerance state at `time` for the journal the call reads, from the
    /// doses inside the model's window and the grant's lookback, with `extra`
    /// doses replayed on top.
    static func replay(for call: AgentCall, adding extra: [ToleranceReplay.SimDose] = [], at time: Date? = nil) async throws -> Replay {
        let time = time ?? call.now
        try call.checkpoint()
        let modelDays = ToleranceReplay.defaultLookbackDays
        let window = call.window(since: time.addingTimeInterval(-modelDays * 86_400), until: time)
        let days = window.since.map { max(1, Int((time.timeIntervalSince($0) / 86_400).rounded(.up))) } ?? Int(modelDays)
        let doses = ToleranceStore.replayDoses(from: ToleranceStore.snapshots(of: call.entries(in: window))) + extra
        let params = await ToleranceStore.shared.parameters(for: doses)
        try call.checkpoint()
        let states = await simulate(
            doses: doses, params: params, now: time, weightKg: call.environment.weightKg(call.container),
            lookbackDays: min(Double(days), modelDays),
        )
        return Replay(
            states: states,
            incomplete: SubstanceMechanisms.incompleteData(doses: doses, params: params, now: time),
            days: min(days, Int(modelDays)),
            truncatedByPolicy: window.truncatedByPolicy,
        )
    }

    /// The receptor classes the substances in `names` act on: a replay of one
    /// reference dose of each, alone, read a minute after `time`.
    static func classes(
        engagedBy names: [String], at time: Date, weightKg: Double,
    ) async -> [ReceptorClasses.ReceptorClass: ClassTolerance] {
        guard !names.isEmpty else { return [:] }
        let params = await ToleranceStore.shared.parameters(for: [], alsoResolving: names)
        let doses = names.map { name in
            ToleranceReplay.SimDose(substance: name, amountMg: params[name]?.referenceDoseMg ?? 1, timestamp: time)
        }
        return await simulate(doses: doses, params: params, now: time.addingTimeInterval(60), weightKg: weightKg, lookbackDays: 1)
            .filter { !$0.value.contributors.isEmpty }
    }

    /// The replay itself, off the main actor: a year of doses over thirty-odd
    /// targets is tens of milliseconds of integration.
    @concurrent
    private nonisolated static func simulate(
        doses: [ToleranceReplay.SimDose], params: [String: PharmacologyParameters], now: Date, weightKg: Double,
        lookbackDays: Double,
    ) async -> [ReceptorClasses.ReceptorClass: ClassTolerance] {
        await ToleranceReplay.simulateConcurrently(
            doses: doses, params: params, now: now, weightKg: weightKg, lookbackDays: lookbackDays,
        )
    }

    static func row(_ state: ClassTolerance) -> ClassRow {
        var shifts: [String: Double] = [:]
        for (axis, shift) in state.effectShifts {
            shifts[axis.rawValue] = shift.agentNumber
        }
        return ClassRow(
            receptorClass: state.receptorClass.rawValue,
            shiftFactor: state.shiftFactor.agentNumber,
            responseFraction: state.responseFraction.agentNumber,
            severity: state.severity.agentNumber,
            layers: Layers(
                sAcute: state.sAcute.agentNumber, sAdaptive: state.sAdaptive.agentNumber,
                sDeep: state.sDeep.agentNumber, sSynthesis: state.sSynthesis.agentNumber,
            ),
            occupancyNow: state.occupancyNow.agentNumber,
            chronicExposure: state.chronicExposure.agentNumber,
            confidence: state.confidence.rawValue,
            contributors: state.contributors,
            subTargets: state.subTargets,
            safetyShiftFactor: state.safetyShiftFactor?.agentValue,
            safetyEndpointKind: state.safetyEndpointKind?.rawValue,
            safetyGap: state.safetyGap?.agentValue,
            effectShifts: shifts,
        )
    }

    private static func canonical(_ name: String) -> String {
        (SubstanceLibrary.lookup(name)?.name ?? name).lowercased()
    }
}
