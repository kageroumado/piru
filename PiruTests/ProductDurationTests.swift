import Foundation
import Testing
@testable import Piru

/// Per-product duration envelopes: an extended-release brand draws a curve of the
/// labeled length instead of its parent's immediate-release curve (or nothing).
@Suite("Product durations")
@MainActor
struct ProductDurationTests {
    @Test
    func `Concerta has an authored ~12h envelope`() {
        let dur = SubstanceLibrary.productDuration(for: "Concerta")
        #expect(dur != nil)
        // ~11–12 h total (660–720 min), far past methylphenidate IR's ~3–5 h.
        #expect((dur?.total?.max ?? 0) >= 660)
    }

    @Test
    func `Case and whitespace do not matter`() {
        #expect(SubstanceLibrary.productDuration(for: "  adderall xr ") != nil)
    }

    @Test
    func `A bare or IR product has no override`() {
        // "Ritalin" is the IR base — it draws the parent curve, not a product one.
        #expect(SubstanceLibrary.productDuration(for: "Ritalin") == nil)
        #expect(SubstanceLibrary.productDuration(for: "Tylenol") == nil)
    }

    @Test
    func `A Concerta dose draws its own extended curve`() {
        let entry = DoseEntry(
            substance: "Methylphenidate", amount: 36, unit: "mg", route: .oral,
            releaseForm: "XR", productName: "Concerta",
        )
        #expect(!entry.drawsNoAcuteCurve, "a modeled product is not 'unmodeled'")
        let state = ActiveSubstanceState.from(entry: entry, tint: .neutral)
        #expect(state != nil, "Concerta must draw a curve, not a bare marker")
        #expect((state?.totalMinutes ?? 0) >= 600, "the curve runs ~11–12 h, not Ritalin's ~4 h")
    }

    @Test
    func `An XR with no known product stays a marker`() {
        // Release form XR but no product name — we can't tell Concerta from Ritalin
        // LA, so we honestly draw nothing rather than guess a duration.
        let entry = DoseEntry(
            substance: "Methylphenidate", amount: 36, unit: "mg", route: .oral,
            releaseForm: "XR",
        )
        #expect(entry.drawsNoAcuteCurve)
        #expect(ActiveSubstanceState.from(entry: entry, tint: .neutral) == nil)
    }

    @Test
    func `Adderall XR draws its own long curve`() {
        let entry = DoseEntry(
            substance: "Amphetamine", amount: 20, unit: "mg", route: .oral,
            releaseForm: "XR", productName: "Adderall XR",
        )
        let state = ActiveSubstanceState.from(entry: entry, tint: .neutral)
        #expect(state != nil)
        #expect((state?.totalMinutes ?? 0) >= 600)
    }

    @Test
    func `A crushed Concerta keeps its name and draws the immediate-release curve`() {
        let entry = DoseEntry(
            substance: "Methylphenidate", amount: 36, unit: "mg", route: .oral,
            releaseForm: "IR", productName: "Concerta",
        )
        #expect(entry.isCrushedExtendedRelease)
        #expect(entry.productDuration == nil)
        #expect(entry.productRelease == nil)
        #expect(entry.hasModeledRelease)
        let state = ActiveSubstanceState.from(entry: entry, tint: .neutral)
        #expect(state != nil)
        #expect((state?.totalMinutes ?? .infinity) < 600, "the base curve, not Concerta's ~12 h")
        let title = DoseTitle.resolve(for: entry)
        #expect(title.contains("Concerta") && title != "Concerta")
    }

    @Test
    func `An IR brand is not crushed`() {
        let entry = DoseEntry(
            substance: "Methylphenidate", amount: 10, unit: "mg", route: .oral,
            releaseForm: "IR", productName: "Ritalin",
        )
        #expect(!entry.isCrushedExtendedRelease)
    }

    @Test
    func `A Concerta dose's body load follows its two-stage release`() throws {
        let release = try #require(SubstanceLibrary.productRelease(for: "Concerta"))
        #expect(release.inputs.count == 2)
        let entry = DoseEntry(
            substance: "Methylphenidate", amount: 54, unit: "mg", route: .oral,
            releaseForm: "XR", productName: "Concerta",
        )
        let modeled = try #require(entry.modeledKinetics(substance: SubstanceLibrary.lookup("Methylphenidate")))
        #expect(modeled.kinetics.peakMinutes > 6 * 60, "the plasma peak sits near 7 h, not the tablet's ~1 h")
    }

    @Test
    func `An Azstarys dose draws its envelope and a prodrug-paced body load`() throws {
        let release = try #require(SubstanceLibrary.productRelease(for: "Azstarys"))
        #expect(release.inputs.count == 2)
        #expect(release.inputs.contains { if case .firstOrderHalfLife = $0.kind { true } else { false } })
        #expect((SubstanceLibrary.productDuration(for: "Azstarys")?.total?.max ?? 0) >= 720)
        let entry = DoseEntry(
            substance: "Methylphenidate", amount: 40, unit: "mg", route: .oral, productName: "Azstarys",
        )
        #expect(!entry.drawsNoAcuteCurve)
        let modeled = try #require(entry.modeledKinetics(substance: SubstanceLibrary.lookup("Methylphenidate")))
        #expect(modeled.kinetics.peakMinutes < 3 * 60, "the immediate 30% peaks first, near the labeled 2 h")
        #expect(
            modeled.kinetics.terminalRate < PKModel.ke(fromHalfLifeMinutes: 210),
            "the prodrug's conversion, not methylphenidate's clearance, sets the tail",
        )
    }

    @Test
    func `Jornay PM has a body load without an effect envelope`() {
        let entry = DoseEntry(
            substance: "Methylphenidate", amount: 54, unit: "mg", route: .oral,
            releaseForm: "XR", productName: "Jornay PM",
        )
        #expect(entry.drawsNoAcuteCurve, "no effect envelope, so a timestamp marker")
        #expect(entry.hasModeledRelease, "its release profile still models the body load")
    }
}
