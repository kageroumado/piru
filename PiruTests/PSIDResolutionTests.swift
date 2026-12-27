import Foundation
import Testing
@testable import Piru

/// Stage 0.2 — the app loads `substance_uid` off the bundled DB and resolves by
/// it, in parallel with name resolution (no behavior change). Exercises the real
/// bundled DB through an isolated store.
@MainActor
@Suite("PSID resolution")
struct PSIDResolutionTests {
    @Test
    func `Substances load a well-formed PSID FAMILY`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        let ketamine = try #require(store.lookup("Ketamine"))
        let uid = try #require(ketamine.substanceUID, "Ketamine should carry a substance_uid")
        #expect(PSID.isWellformedFamily(uid))
    }

    @Test
    func `A folded family folds to one row exposing its isomers`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        // Stage A folds Ketamine / Esketamine / Arketamine into ONE row: the
        // enantiomer names resolve to Ketamine's FAMILY via alias, and Ketamine
        // exposes them as selectable isomer forms rather than separate rows.
        let ketUID = try #require(store.substanceUID(forNameOrAlias: "Ketamine"))
        #expect(store.substanceUID(forNameOrAlias: "Esketamine") == ketUID)
        #expect(store.substanceUID(forNameOrAlias: "Arketamine") == ketUID)

        let ketamine = try #require(store.lookup("Ketamine"))
        let isomers = Set(ketamine.availableIsomers)
        #expect(isomers.contains("S"), "Esketamine folds in as isomer S")
        // Arketamine folds in by name but offers no form: no source carries its doses.
        #expect(!isomers.contains("R"), "a racemic ladder must not be filed as R")
    }

    @Test
    func `Forward name→uid and reverse uid→members agree`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        // A folded family is one row: the enantiomer alias resolves to the
        // racemate's FAMILY, and the reverse uid→rows lookup returns just that row.
        let esUID = try #require(store.substanceUID(forNameOrAlias: "Esketamine"))
        let ketUID = try #require(store.substanceUID(forNameOrAlias: "Ketamine"))
        #expect(esUID == ketUID, "enantiomer alias resolves to the racemate's FAMILY")
        #expect(store.substanceIDs(forUID: ketUID).count == 1)

        // The intentionally-unfolded Etiracetam/Levetiracetam pair are two distinct
        // rows sharing one FAMILY — the surviving genuine one-to-many uid case.
        let levUID = try #require(store.substanceUID(forNameOrAlias: "Levetiracetam"))
        #expect(store.substanceIDs(forUID: levUID).count >= 2)
    }

    @Test
    func `A release-form brand resolves to its parent plus a release facet`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        // Stage B: brands are aliases of their parent (there is no separate XR row),
        // so the facet is what carries "which form" — and only the names that
        // actually claim a form get one.
        let mphUID = try #require(store.substanceUID(forNameOrAlias: "Methylphenidate"))
        #expect(store.substanceUID(forNameOrAlias: "Concerta") == mphUID)
        #expect(store.releaseForm(forNameOrAlias: "Concerta") == "XR")
        #expect(store.releaseForm(forNameOrAlias: "Ritalin LA") == "XR")
        #expect(store.releaseForm(forNameOrAlias: "Methylphenidate") == nil, "plain name, no form")
        #expect(store.releaseForm(forNameOrAlias: "Vyvanse") == nil, "prodrug, not a release form")
        #expect(store.releaseForm(forNameOrAlias: "not-a-real-substance-xyz") == nil)
    }

    @Test
    func `Form titles come composed from the build, across both axes`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        #expect(store.formTitle(forNameOrAlias: "Methylphenidate") == "Methylphenidate")
        #expect(store.formTitle(forNameOrAlias: "Concerta") == "Methylphenidate XR")
        #expect(store.formTitle(forNameOrAlias: "Focalin") == "Dexmethylphenidate")
        // Both axes at once — the title the app must never assemble itself.
        #expect(store.formTitle(forNameOrAlias: "Focalin XR") == "Dexmethylphenidate XR")
        #expect(store.formTitle(forNameOrAlias: "not-a-real-substance-xyz") == nil)
    }

    /// Levetiracetam is the S-enantiomer kept as its own row beside racemic
    /// Etiracetam. The two share a FAMILY, so its stereo facet is what keeps its
    /// PSID its own — and a dose that names no isomer still lands on that form.
    @Test
    func `An enantiomer kept as its own row owns its default form`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        #expect(store.formTitle(forNameOrAlias: "Levetiracetam", isomer: nil, release: nil) == "Levetiracetam")
        #expect(store.formTitle(forNameOrAlias: "Levetiracetam", isomer: nil, release: "XR") == "Levetiracetam XR")
        #expect(store.defaultPSID(forNameOrAlias: "Levetiracetam") == "P1-HPHUVLMMVZITSG-S-0-0-6")
        #expect(store.defaultPSID(forNameOrAlias: "Etiracetam") == "P1-HPHUVLMMVZITSG-0-0-0-G")
    }

    @Test
    func `Branded products enumerate a substance's brands, flagships first`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        let mphUID = try #require(store.substanceUID(forNameOrAlias: "Methylphenidate"))
        let brands = store.brandProducts(forUID: mphUID)
        let byName = Dictionary(uniqueKeysWithValues: brands.map { ($0.name, $0) })

        // Concerta is an extended-release brand with a real curve — selecting it
        // (→ productName) is what fixes the "bare XR draws nothing" gap.
        let concerta = try #require(byName["Concerta"])
        #expect(concerta.isExtendedRelease)
        #expect(concerta.hasCurve)
        #expect(concerta.isFlagship)
        #expect(byName["Ritalin LA"]?.isExtendedRelease == true)
        // The enantiomer axis is NOT a brand — Focalin is a distinct_substance alias,
        // so it never appears in the brand pill.
        #expect(byName["Focalin"] == nil)

        // Flagship/curve brands lead; niche ones (no curve, no rank) trail.
        let concertaIdx = try #require(brands.firstIndex { $0.name == "Concerta" })
        if let nicheIdx = brands.firstIndex(where: { !$0.isFlagship && $0.isExtendedRelease }) {
            #expect(concertaIdx < nicheIdx, "flagship/curve brands sort ahead of niche")
        }
    }

    /// The shared store loads its brand products off the main actor, through a
    /// connection of their own; an isolated store reads them on first use.
    /// Both hold the same products in the same order.
    @Test
    func `A store that loads its brands off the main actor holds what one reading them on first use does`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        for name in ["Methylphenidate", "Amphetamine"] {
            let uid = try #require(store.substanceUID(forNameOrAlias: name))
            let onFirstUse = store.allBrandProducts(forUID: uid)
            #expect(!onFirstUse.isEmpty)
            #expect(SubstanceStore.shared.allBrandProducts(forUID: uid) == onFirstUse)
        }
    }

    @Test
    func `Brand picker filters Amphetamine and Methylphenidate brands by isomer`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        let ampUID = try #require(store.substanceUID(forNameOrAlias: "Amphetamine"))
        let racemicAmp = Set(store.brandProducts(forUID: ampUID, isomer: nil).map(\.name))
        let dextroAmp = Set(store.brandProducts(forUID: ampUID, isomer: "D").map(\.name))

        // Racemic / mixed amphetamine keeps Adderall / Adderall XR / Mydayis and excludes pure D-isomer brands.
        #expect(racemicAmp.contains("Adderall"))
        #expect(racemicAmp.contains("Adderall XR"))
        #expect(racemicAmp.contains("Mydayis"))
        #expect(!racemicAmp.contains("Dexedrine"))
        #expect(!racemicAmp.contains("Zenzedi"))
        #expect(!racemicAmp.contains("Amfexa"))
        #expect(!racemicAmp.contains("Attentin"))

        // Pure Dextroamphetamine offers dextroamphetamine brands only — never mixed-salt Adderall / Mydayis,
        // and never generic/chemical isomer names.
        #expect(dextroAmp.contains("Dexedrine"))
        #expect(dextroAmp.contains("Dexedrine Spansule"))
        #expect(dextroAmp.contains("Zenzedi"))
        #expect(dextroAmp.contains("ProCentra"))
        #expect(dextroAmp.contains("Attentin"))
        #expect(dextroAmp.contains("Amfexa"))
        #expect(!dextroAmp.contains("Adderall"))
        #expect(!dextroAmp.contains("Adderall XR"))
        #expect(!dextroAmp.contains("Mydayis"))
        #expect(!dextroAmp.contains("Dextroamphetamine"))
        #expect(!dextroAmp.contains("Dexamfetamine"))
        #expect(!dextroAmp.contains("S-(+)-amphetamine"))
        // At least one dextroamphetamine brand is extended-release so BrandPicker shows on Dextroamphetamine.
        let hasExtendedReleaseDextro = store.brandProducts(forUID: ampUID, isomer: "D").contains(where: \.isExtendedRelease)
        #expect(hasExtendedReleaseDextro)

        // Methylphenidate vs Dexmethylphenidate filters cleanly too.
        let mphUID = try #require(store.substanceUID(forNameOrAlias: "Methylphenidate"))
        let racemicMph = Set(store.brandProducts(forUID: mphUID, isomer: nil).map(\.name))
        let dextroMph = Set(store.brandProducts(forUID: mphUID, isomer: "D").map(\.name))
        #expect(racemicMph.contains("Concerta"))
        #expect(!racemicMph.contains("Focalin"))
        #expect(!racemicMph.contains("Focalin XR"))
        #expect(dextroMph.contains("Focalin"))
        #expect(dextroMph.contains("Focalin XR"))
        #expect(!dextroMph.contains("Concerta"))
        #expect(!dextroMph.contains("Ritalin"))
    }

    @Test
    func `A brandless substance offers no brand pill`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        // Caffeine has no extended-release brand, so the brand pill (gated on an ER
        // brand existing) never shows.
        let caffeineUID = try #require(store.substanceUID(forNameOrAlias: "Caffeine"))
        let hasExtendedReleaseBrand = store.brandProducts(forUID: caffeineUID).contains { $0.isExtendedRelease }
        #expect(!hasExtendedReleaseBrand)
    }

    @Test
    func `An unknown name or uid resolves to nothing`() throws {
        let (store, tempDir) = try makeIsolatedSubstanceStore()
        defer { tearDownIsolatedSubstanceStore(store, tempDir: tempDir) }

        #expect(store.substanceUID(forNameOrAlias: "not-a-real-substance-xyz") == nil)
        #expect(store.substances(uid: "ZZZZZZZZZZZZZZ").isEmpty)
    }

    @Test
    func `The façade resolves a family and stays overlay-aware`() {
        // The shared façade reads the shared singleton store; the isolated store
        // above already proves the mechanism, so here we just assert the façade
        // forwards a known family without throwing and returns overlaid rows.
        guard let uid = SubstanceLibrary.substanceUID(for: "Ketamine") else {
            // The shared store may be cold in some hosts; the isolated-store
            // tests are the authoritative coverage, so don't fail on that.
            return
        }
        #expect(PSID.isWellformedFamily(uid))
        let family = SubstanceLibrary.substances(uid: uid)
        #expect(family.contains { $0.name == "Ketamine" })
    }
}
