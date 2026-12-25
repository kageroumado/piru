import Foundation
import Testing
@testable import Piru

@Suite("Reconstitution calculator")
@MainActor
struct ReconstitutionCalculatorTests {
    @Test
    func `computes concentration, draw volume, and U-100 units for mcg and mg doses`() {
        let mcgCalc = ReconstitutionCalculation(
            vialMg: 5,
            waterML: 2,
            doseAmount: 250,
            doseUnit: .mcg,
        )
        #expect(mcgCalc.concentrationMgPerML == 2.5)
        #expect(mcgCalc.drawVolumeML == 0.1)
        #expect(mcgCalc.insulinUnits == 10)

        let mgCalc = ReconstitutionCalculation(
            vialMg: 10,
            waterML: 2,
            doseAmount: 2.5,
            doseUnit: .mg,
        )
        #expect(mgCalc.concentrationMgPerML == 5)
        #expect(mgCalc.drawVolumeML == 0.5)
        #expect(mgCalc.insulinUnits == 50)
    }

    @Test
    func `returns nil for non-positive vial, diluent, or target dose inputs`() {
        let zeroVial = ReconstitutionCalculation(vialMg: 0, waterML: 2, doseAmount: 250, doseUnit: .mcg)
        #expect(zeroVial.concentrationMgPerML == nil)
        #expect(zeroVial.drawVolumeML == nil)
        #expect(zeroVial.insulinUnits == nil)

        let zeroWater = ReconstitutionCalculation(vialMg: 5, waterML: 0, doseAmount: 250, doseUnit: .mcg)
        #expect(zeroWater.concentrationMgPerML == nil)
        #expect(zeroWater.drawVolumeML == nil)

        let zeroDose = ReconstitutionCalculation(vialMg: 5, waterML: 2, doseAmount: 0, doseUnit: .mcg)
        #expect(zeroDose.concentrationMgPerML == 2.5)
        #expect(zeroDose.drawVolumeML == nil)
        #expect(zeroDose.insulinUnits == nil)
    }

    @Test
    func `forSubstance prefills typical vial mg and route dose when present`() {
        let peptide = Substance(
            name: "BPC-157",
            aliases: [],
            category: .peptide,
            defaultRoute: .subcutaneous,
            routes: [
                SubstanceRoute(
                    route: .subcutaneous,
                    unit: "mcg",
                    doses: DoseRange(),
                    protocolDosing: ProtocolDosing(lowAmount: 250, highAmount: 500, frequency: "1×/day"),
                ),
            ],
            effects: [],
            peptideProfile: PeptideProfile(suppliedForm: .lyophilizedVial, typicalVialMg: 10),
        )
        let peptideDefaults = ReconstitutionDefaults.forSubstance(peptide)
        #expect(peptideDefaults.vialMg == 10)
        #expect(peptideDefaults.doseAmount == 250)
        #expect(peptideDefaults.doseUnit == .mcg)
        #expect(peptideDefaults.subtitle == "BPC-157")

        let smallMolecule = Substance(
            name: "Ketamine",
            aliases: [],
            category: .dissociative,
            defaultRoute: .intramuscular,
            routes: [
                SubstanceRoute(
                    route: .intramuscular,
                    unit: "mg",
                    doses: DoseRange(common: 25 ... 50),
                ),
            ],
            effects: [],
        )
        let smallMolDefaults = ReconstitutionDefaults.forSubstance(smallMolecule)
        #expect(smallMolDefaults.vialMg == 5)
        #expect(smallMolDefaults.doseAmount == 25)
        #expect(smallMolDefaults.doseUnit == .mg)
    }

    @Test
    func `appliesToMedication detects liquid units, injectable routes, and reconstituted forms`() {
        #expect(ReconstitutionDefaults.appliesToMedication(unit: "mL", route: .oral, suppliedForm: nil))
        #expect(ReconstitutionDefaults.appliesToMedication(unit: "IU", route: .oral, suppliedForm: nil))
        #expect(ReconstitutionDefaults.appliesToMedication(unit: "drops", route: .sublingual, suppliedForm: nil))
        #expect(ReconstitutionDefaults.appliesToMedication(unit: "mg", route: .subcutaneous, suppliedForm: nil))
        #expect(ReconstitutionDefaults.appliesToMedication(unit: "mg", route: .intramuscular, suppliedForm: nil))
        #expect(ReconstitutionDefaults.appliesToMedication(unit: "mg", route: .intravenous, suppliedForm: nil))
        #expect(ReconstitutionDefaults.appliesToMedication(unit: "mg", route: .oral, suppliedForm: .lyophilizedVial))
        #expect(!ReconstitutionDefaults.appliesToMedication(unit: "mg", route: .oral, suppliedForm: nil))
    }

    @Test
    func `forMedication prefills entered mg or mcg dose and med display title`() {
        let mgDefaults = ReconstitutionDefaults.forMedication(
            name: "Estradiol Valerate",
            amount: 4,
            unit: "mg",
            substance: nil,
        )
        #expect(mgDefaults.doseAmount == 4)
        #expect(mgDefaults.doseUnit == .mg)
        #expect(mgDefaults.subtitle == "Estradiol Valerate")

        let mlDefaults = ReconstitutionDefaults.forMedication(
            name: "Liquid Drops",
            amount: 1.5,
            unit: "mL",
            substance: nil,
        )
        #expect(mlDefaults.doseAmount == ReconstitutionDefaults.standard.doseAmount)
        #expect(mlDefaults.doseUnit == .mcg)
        #expect(mlDefaults.subtitle == "Liquid Drops")
    }
}
