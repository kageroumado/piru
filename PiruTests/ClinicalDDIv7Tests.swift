import Foundation
import Testing
@testable import Piru

/// Executable Swift mirror of the 37-pair FDA/CPIC clinical gold-standard DDI matrix
/// in `pipeline/build/tests/test_open_pharma_v7.py`, proving Piru's production Swift
/// ``InteractionChecker`` and ``MechanisticDDIEvaluator`` match the reference harness 1:1
/// across positive alerts, prodrug bioactivation polarity, clinical `suppress` controls,
/// and safe negative controls.
@Suite("Clinical mechanistic DDI (Schema v7)")
@MainActor
struct ClinicalDDIv7Tests {
    init() async {
        await SubstanceStore.shared.ensureAllLoaded()
    }

    private struct ClinicalCase {
        let drugA: String
        let drugB: String
        let allowedSeverities: Set<InteractionSeverity>
        let requiredMechanism: InteractionMechanism?
    }

    @Test
    func `All 32 positive clinical DDI gold-standard pairs fire with expected severity and mechanism`() {
        let positiveCases: [ClinicalCase] = [
            // Fatal / Dangerous PD contraindications
            ClinicalCase(drugA: "Sildenafil", drugB: "Nitroglycerin", allowedSeverities: [.dangerous], requiredMechanism: .cardiovascular),
            ClinicalCase(drugA: "Tadalafil", drugB: "Nitroglycerin", allowedSeverities: [.dangerous], requiredMechanism: .cardiovascular),
            ClinicalCase(drugA: "Riociguat", drugB: "Nitroglycerin", allowedSeverities: [.dangerous], requiredMechanism: .cardiovascular),
            ClinicalCase(drugA: "Riociguat", drugB: "Sildenafil", allowedSeverities: [.dangerous], requiredMechanism: .cardiovascular),
            ClinicalCase(drugA: "Warfarin", drugB: "Ibuprofen", allowedSeverities: [.dangerous], requiredMechanism: .bleeding),
            ClinicalCase(drugA: "Warfarin", drugB: "Naproxen", allowedSeverities: [.dangerous], requiredMechanism: .bleeding),
            ClinicalCase(drugA: "Apixaban", drugB: "Ibuprofen", allowedSeverities: [.dangerous], requiredMechanism: .bleeding),
            ClinicalCase(drugA: "Warfarin", drugB: "Clopidogrel", allowedSeverities: [.dangerous], requiredMechanism: .bleeding),
            ClinicalCase(drugA: "Lithium", drugB: "Ibuprofen", allowedSeverities: [.dangerous], requiredMechanism: .renal),
            ClinicalCase(drugA: "Lithium", drugB: "Indomethacin", allowedSeverities: [.dangerous], requiredMechanism: .renal),
            ClinicalCase(drugA: "Phenelzine", drugB: "Fluoxetine", allowedSeverities: [.dangerous], requiredMechanism: .serotoninToxicity),
            ClinicalCase(drugA: "Phenelzine", drugB: "Sumatriptan", allowedSeverities: [.dangerous], requiredMechanism: .serotoninToxicity),
            ClinicalCase(drugA: "Amiodarone", drugB: "Haloperidol", allowedSeverities: [.unsafe, .dangerous], requiredMechanism: .cardiovascular),
            // Unsafe PD / pair overrides
            ClinicalCase(drugA: "Allopurinol", drugB: "Azathioprine", allowedSeverities: [.dangerous], requiredMechanism: .enzymeMetabolic),
            ClinicalCase(drugA: "Simvastatin", drugB: "Amiodarone", allowedSeverities: [.unsafe, .dangerous], requiredMechanism: .myopathy),
            ClinicalCase(drugA: "Methotrexate", drugB: "Ibuprofen", allowedSeverities: [.unsafe, .dangerous], requiredMechanism: .renal),
            ClinicalCase(drugA: "Methotrexate", drugB: "Naproxen", allowedSeverities: [.unsafe, .dangerous], requiredMechanism: .renal),
            ClinicalCase(drugA: "Metronidazole", drugB: "Alcohol", allowedSeverities: [.unsafe, .dangerous], requiredMechanism: .enzymeMetabolic),
            ClinicalCase(drugA: "Lisinopril", drugB: "Spironolactone", allowedSeverities: [.unsafe, .dangerous], requiredMechanism: .cardiovascular),
            ClinicalCase(drugA: "Lisinopril", drugB: "Losartan", allowedSeverities: [.unsafe, .dangerous], requiredMechanism: .renal),
            ClinicalCase(drugA: "Metoprolol", drugB: "Verapamil", allowedSeverities: [.unsafe, .dangerous], requiredMechanism: .cardiovascular),
            // Chelation & caution PD / overrides
            ClinicalCase(drugA: "Ciprofloxacin", drugB: "Zinc Picolinate", allowedSeverities: [.caution, .unsafe], requiredMechanism: .absorption),
            ClinicalCase(drugA: "Doxycycline", drugB: "Calcium", allowedSeverities: [.caution, .unsafe], requiredMechanism: .absorption),
            ClinicalCase(drugA: "Levothyroxine", drugB: "Calcium", allowedSeverities: [.caution], requiredMechanism: .absorption),
            ClinicalCase(drugA: "Fluoxetine", drugB: "Ibuprofen", allowedSeverities: [.caution], requiredMechanism: .bleeding),
            ClinicalCase(drugA: "Tamsulosin", drugB: "Sildenafil", allowedSeverities: [.caution], requiredMechanism: .cardiovascular),
            // CYP PK inhibition / induction
            ClinicalCase(drugA: "Simvastatin", drugB: "Clarithromycin", allowedSeverities: [.unsafe, .dangerous], requiredMechanism: .enzymeMetabolic),
            ClinicalCase(drugA: "Midazolam", drugB: "Ketoconazole", allowedSeverities: [.unsafe, .dangerous], requiredMechanism: .enzymeMetabolic),
            ClinicalCase(drugA: "Warfarin", drugB: "Fluconazole", allowedSeverities: [.unsafe, .dangerous], requiredMechanism: .enzymeMetabolic),
            ClinicalCase(drugA: "St. John's Wort", drugB: "Cyclosporine", allowedSeverities: [.unsafe, .dangerous], requiredMechanism: .efficacyLoss),
            // Prodrug bioactivation polarity (efficacyLoss, not toxicity)
            ClinicalCase(drugA: "Codeine", drugB: "Fluoxetine", allowedSeverities: [.caution, .unsafe, .dangerous], requiredMechanism: .efficacyLoss),
            ClinicalCase(drugA: "Clopidogrel", drugB: "Omeprazole", allowedSeverities: [.unsafe, .dangerous], requiredMechanism: .efficacyLoss),
        ]

        for c in positiveCases {
            // 1. Direct mechanistic evaluator check
            let outcome = InteractionChecker.evaluateClinicalPair(c.drugA, c.drugB)
            let worst = outcome.worstSeverity
            #expect(
                worst.map { c.allowedSeverities.contains($0) } == true,
                "\(c.drugA) + \(c.drugB): evaluator severity \(String(describing: worst)) not in \(c.allowedSeverities)",
            )
            if let requiredMechanism = c.requiredMechanism {
                #expect(
                    outcome.mechanisms.contains(requiredMechanism),
                    "\(c.drugA) + \(c.drugB): evaluator mechanisms \(outcome.mechanisms) missing \(requiredMechanism)",
                )
            }

            // 2. End-to-end production InteractionChecker.checkBatch check
            let batchResults = InteractionChecker.checkBatch([c.drugA, c.drugB], against: [], policy: .explore)
            #expect(!batchResults.isEmpty, "\(c.drugA) + \(c.drugB): checkBatch returned no warnings")
            if let top = batchResults.first {
                #expect(
                    c.allowedSeverities.contains(top.severity),
                    "\(c.drugA) + \(c.drugB): checkBatch severity \(top.severity) not in \(c.allowedSeverities)",
                )
            }
        }
    }

    @Test
    func `Prodrug bioactivation polarity never inverts Codeine + Fluoxetine to toxicity`() {
        let outcome = InteractionChecker.evaluateClinicalPair("Codeine", "Fluoxetine")
        #expect(outcome.mechanisms.contains(.efficacyLoss))
        #expect(!outcome.mechanisms.contains(.enzymeMetabolic))

        let batch = InteractionChecker.checkBatch(["Codeine", "Fluoxetine"], against: [], policy: .explore)
        #expect(batch.contains { $0.mechanism == .efficacyLoss })
    }

    @Test
    func `Explicit suppress overrides silence false-positive alerts across every layer`() {
        for (a, b) in [("Clopidogrel", "Pantoprazole"), ("Doxycycline", "Zinc Picolinate")] {
            let outcome = InteractionChecker.evaluateClinicalPair(a, b)
            #expect(outcome.isSuppressed, "\(a) + \(b) should be suppressed by pair_interaction_overrides")

            let batch = InteractionChecker.checkBatch([a, b], against: [], policy: .explore)
            #expect(batch.isEmpty, "\(a) + \(b) must produce zero warnings in checkBatch")

            let activeEntry = DoseEntry(substance: b, amount: 40, route: .oral, timestamp: .now)
            let checked = InteractionChecker.check(a, against: [activeEntry], policy: .explore)
            #expect(checked.isEmpty, "\(a) + \(b) must produce zero warnings in check(_:against:)")
        }
    }

    @Test
    func `Clinical negative controls produce zero false alerts`() {
        for (a, b) in [
            ("Pravastatin", "Clarithromycin"),
            ("Acetaminophen", "Ibuprofen"),
            ("Metformin", "Omeprazole"),
        ] {
            let outcome = InteractionChecker.evaluateClinicalPair(a, b)
            #expect(outcome == .none, "\(a) + \(b) should have no mechanistic DDI")
            let batch = InteractionChecker.checkBatch([a, b], against: [], policy: .explore)
            #expect(batch.isEmpty, "\(a) + \(b) should produce zero warnings in checkBatch")
        }
    }

    @Test
    func `Check against active dose entry surfaces clinical medical DDI for non-recreational drugs`() {
        let warfarin = DoseEntry(substance: "Warfarin", amount: 5, route: .oral, timestamp: .now)
        let results = InteractionChecker.check("Ibuprofen", against: [warfarin], policy: .warn)
        #expect(!results.isEmpty)
        #expect(results.first?.severity == .dangerous)
        #expect(results.first?.mechanism == .bleeding)
    }
}
