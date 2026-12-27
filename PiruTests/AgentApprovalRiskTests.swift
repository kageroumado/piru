import Foundation
import Testing
@testable import Piru

@Suite("Agent — approval compares each pair it showed")
struct AgentApprovalRiskTests {
    private static func warning(_ a: String, _ b: String, _ severity: String, low: Bool = false) -> AgentInteractionReport.Warning {
        AgentInteractionReport.Warning(
            severity: severity, substanceA: a, substanceB: b, description: "", basis: "class_rule", isLowRelevance: low,
        )
    }

    private static func report(_ warnings: AgentInteractionReport.Warning...) -> AgentInteractionReport {
        AgentInteractionReport(
            classWarnings: warnings, pkFindings: [], substancesWithoutInteractionClass: [],
            worstSeverity: warnings.map(\.severity).last,
        )
    }

    @Test
    func `A new pair at the same severity as the one shown is a change`() {
        let shown = Self.report(Self.warning("Caffeine", "Modafinil", "caution"))
        let now = Self.report(Self.warning("Caffeine", "Modafinil", "caution"), Self.warning("Caffeine", "Ephedrine", "caution"))
        #expect(AgentLogDose.raisesRisk(now, over: shown))
    }

    @Test
    func `A pair ranked graver than shown is a change, in either order`() {
        let shown = Self.report(Self.warning("Caffeine", "Modafinil", "caution"))
        #expect(AgentLogDose.raisesRisk(Self.report(Self.warning("Modafinil", "Caffeine", "unsafe")), over: shown))
        #expect(!AgentLogDose.raisesRisk(Self.report(Self.warning("modafinil", "caffeine", "caution")), over: shown))
    }

    @Test
    func `A pair that was marked unlikely to matter and now is not is a change`() {
        let shown = Self.report(Self.warning("Caffeine", "Modafinil", "caution", low: true))
        #expect(AgentLogDose.raisesRisk(Self.report(Self.warning("Caffeine", "Modafinil", "caution")), over: shown))
        #expect(!AgentLogDose.raisesRisk(Self.report(Self.warning("Caffeine", "Modafinil", "caution", low: true)), over: shown))
    }

    @Test
    func `A pair that dropped out, or nothing new, is no change`() {
        let shown = Self.report(Self.warning("Caffeine", "Modafinil", "unsafe"), Self.warning("Caffeine", "Ephedrine", "caution"))
        #expect(!AgentLogDose.raisesRisk(Self.report(Self.warning("Caffeine", "Ephedrine", "caution")), over: shown))
        #expect(!AgentLogDose.raisesRisk(.empty, over: shown))
        #expect(!AgentLogDose.raisesRisk(.empty, over: nil))
        #expect(AgentLogDose.raisesRisk(Self.report(Self.warning("Caffeine", "Ephedrine", "caution")), over: nil))
    }
}
