import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("InteractionChecker", .serialized)
struct InteractionCheckerTests {
    init() async {
        await SubstanceStore.shared.ensureAllLoaded()
    }

    // MARK: - Helpers

    /// Create a DoseEntry using an in-memory SwiftData container
    private static func makeEntry(
        substance: String,
        amount: Double = 10,
        route: RouteOfAdministration = .oral,
        timestamp: Date = .now,
    ) throws -> DoseEntry {
        DoseEntry(
            substance: substance,
            amount: amount,
            route: route,
            timestamp: timestamp,
        )
    }

    // MARK: - InteractionSeverity

    @Test
    func `Severity ordering`() {
        #expect(InteractionSeverity.caution < .unsafe)
        #expect(InteractionSeverity.unsafe < .dangerous)
        #expect(InteractionSeverity.caution < .dangerous)
    }

    @Test
    func `Severity labels`() {
        #expect(InteractionSeverity.caution.label == "Caution")
        #expect(InteractionSeverity.unsafe.label == "Unsafe")
        #expect(InteractionSeverity.dangerous.label == "Dangerous")
    }

    // MARK: - drugClasses()

    @Test
    func `Override substance returns correct class`() {
        let classes = InteractionChecker.drugClasses(for: "Sertraline")
        #expect(classes == [.ssri])
    }

    @Test
    func `Override is case-insensitive`() {
        let classes = InteractionChecker.drugClasses(for: "sertraline")
        #expect(classes == [.ssri])
    }

    @Test
    func `Dual-class substance returns multiple classes`() {
        // Tramadol is an opioid AND a serotonin-adder (not a blunting antidepressant), so it rides
        // .serotonergic, not .snri.
        let classes = InteractionChecker.drugClasses(for: "Tramadol")
        #expect(classes.contains(.opioid))
        #expect(classes.contains(.serotonergic))
        #expect(classes.count == 2)
    }

    @Test
    func `MDMA returns empathogen and stimulant`() {
        let classes = InteractionChecker.drugClasses(for: "MDMA")
        #expect(classes.contains(.empathogen))
        #expect(classes.contains(.stimulant))
    }

    @Test
    func `Substance from library falls back to category`() {
        // Alprazolam should be in the library as a benzodiazepine
        let classes = InteractionChecker.drugClasses(for: "Alprazolam")
        #expect(classes == [.benzodiazepine])
    }

    @Test
    func `Unknown substance returns empty`() {
        let classes = InteractionChecker.drugClasses(for: "zzzNotARealDrugzzz")
        #expect(classes.isEmpty)
    }

    @Test
    func `Alias resolves through the library to the canonical drug class`() {
        // Xanax → Alprazolam → .benzodiazepine. Catches regressions in the
        // lazy `SubstanceLibrary.lookupByNameOrAlias` fallback added when
        // the precomputed cache went away.
        let classes = InteractionChecker.drugClasses(for: "Xanax")
        #expect(classes == [.benzodiazepine])
    }

    @Test
    func `Repeated unknown lookups are stable (negative cache)`() {
        let a = InteractionChecker.drugClasses(for: "zzzAnotherFakeOne")
        let b = InteractionChecker.drugClasses(for: "zzzAnotherFakeOne")
        #expect(a.isEmpty && b.isEmpty)
    }

    // MARK: - check()

    @Test
    func `Detects dangerous opioid + benzo interaction`() throws {
        let morphineEntry = try Self.makeEntry(substance: "Morphine")
        let results = InteractionChecker.check("Alprazolam", against: [morphineEntry])
        #expect(!results.isEmpty)
        #expect(results[0].severity == .dangerous)
    }

    @Test
    func `Detects dangerous MAOI + SSRI interaction`() throws {
        let maoi = try Self.makeEntry(substance: "Phenelzine")
        let results = InteractionChecker.check("Sertraline", against: [maoi])
        #expect(!results.isEmpty)
        #expect(results[0].severity == .dangerous)
    }

    @Test
    func `No interaction for unrelated substances`() throws {
        let caffeine = try Self.makeEntry(substance: "Caffeine")
        let results = InteractionChecker.check("Melatonin", against: [caffeine])
        #expect(results.isEmpty)
    }

    @Test
    func `Skips same substance`() throws {
        let caffeine = try Self.makeEntry(substance: "Caffeine")
        let results = InteractionChecker.check("Caffeine", against: [caffeine])
        #expect(results.isEmpty)
    }

    @Test
    func `Skips same substance case-insensitive`() throws {
        let caffeine = try Self.makeEntry(substance: "caffeine")
        let results = InteractionChecker.check("Caffeine", against: [caffeine])
        #expect(results.isEmpty)
    }

    @Test
    func `Deduplicates by substance pair keeping highest severity`() throws {
        // Tramadol is [opioid, snri], and an MAOI entry should trigger multiple rules
        // but only the highest severity per pair should survive
        let maoi = try Self.makeEntry(substance: "Phenelzine")
        let results = InteractionChecker.check("Tramadol", against: [maoi])
        let pairs = results.map {
            [$0.substanceA, $0.substanceB].sorted().joined(separator: "|")
        }
        let uniquePairs = Set(pairs)
        #expect(pairs.count == uniquePairs.count)
    }

    @Test
    func `Results are sorted by severity descending`() throws {
        let maoi = try Self.makeEntry(substance: "Phenelzine")
        let results = InteractionChecker.check("Tramadol", against: [maoi])
        for i in 0 ..< (results.count - 1) {
            #expect(results[i].severity >= results[i + 1].severity)
        }
    }

    @Test
    func `Modafinil in the blood lowers logged estradiol via CYP3A4 induction`() throws {
        // Estradiol carries CYP3A4/CYP1A2 metabolism rows (data/enrichment/raw/
        // hormones-endocrine.json); modafinil is a curated CYP3A4 inducer. An active
        // modafinil dose must surface the enzyme interaction that lowers estradiol.
        let modafinil = try Self.makeEntry(substance: "Modafinil")
        let results = InteractionChecker.check("Estradiol", against: [modafinil], policy: .explore)
        #expect(results.contains { $0.ruleKey == "enzyme:modafinil|CYP3A4" })
    }

    // MARK: - checkBatch()

    @Test
    func `Batch checks within-batch interactions`() {
        let results = InteractionChecker.checkBatch(
            ["Morphine", "Alprazolam"],
            against: [],
        )
        #expect(!results.isEmpty)
        #expect(results[0].severity == .dangerous)
    }

    @Test
    func `Batch combines active entry and within-batch checks`() throws {
        let caffeine = try Self.makeEntry(substance: "Caffeine")
        let results = InteractionChecker.checkBatch(
            ["Morphine", "Alprazolam"],
            against: [caffeine],
        )
        // Should at least have the morphine+alprazolam dangerous interaction
        let hasDangerous = results.contains { $0.severity == .dangerous }
        #expect(hasDangerous)
    }

    @Test
    func `Empty batch returns empty results`() {
        let results = InteractionChecker.checkBatch([], against: [])
        #expect(results.isEmpty)
    }

    @Test
    func `Batch deduplicates keeping highest severity`() {
        let results = InteractionChecker.checkBatch(
            ["Morphine", "Alprazolam"],
            against: [],
        )
        let pairs = results.map {
            [$0.substanceA, $0.substanceB].sorted().joined(separator: "|")
        }
        let uniquePairs = Set(pairs)
        #expect(pairs.count == uniquePairs.count)
    }

    // MARK: - activeEntries()

    @Test
    func `Recent entry is active`() throws {
        let entry = try Self.makeEntry(
            substance: "Caffeine",
            timestamp: Date.now.addingTimeInterval(-60), // 1 minute ago
        )
        let active = InteractionChecker.activeEntries(from: [entry])
        #expect(active.count == 1)
    }

    @Test
    func `Old entry is not active`() throws {
        let entry = try Self.makeEntry(
            substance: "Caffeine",
            timestamp: Date.now.addingTimeInterval(-86_401), // over 24h ago
        )
        let active = InteractionChecker.activeEntries(from: [entry])
        #expect(active.isEmpty)
    }

    @Test
    func `Entry within 24h fallback is active for unknown substance`() throws {
        let entry = try Self.makeEntry(
            substance: "zzzUnknownSubstancezzz",
            timestamp: Date.now.addingTimeInterval(-3_600), // 1h ago
        )
        let active = InteractionChecker.activeEntries(from: [entry])
        #expect(active.count == 1)
    }

    @Test
    func `Unknown substance entry over 24h is inactive`() throws {
        let entry = try Self.makeEntry(
            substance: "zzzUnknownSubstancezzz",
            timestamp: Date.now.addingTimeInterval(-90_000), // 25h ago
        )
        let active = InteractionChecker.activeEntries(from: [entry])
        #expect(active.isEmpty)
    }

    // MARK: - Prominence

    @Test
    func `A dangerous pair may block; a caution pair may not`() throws {
        let danger = try #require(
            InteractionChecker.checkBatch(["Morphine", "Alprazolam"], against: []).first,
        )
        #expect(danger.severity == .dangerous)
        #expect(danger.prominence == .blocking)

        // Two stimulants is real cardiovascular strain and a real `caution`.
        // Caffeine maps to `other`, so a coffee never fires the commit gate;
        // hence two true stimulants here.
        let caution = try #require(
            InteractionChecker.checkBatch(["Cocaine", "Amphetamine"], against: []).first,
        )
        #expect(caution.severity == .caution)
        #expect(caution.prominence == .background)
    }

    @Test
    func `A surface floor admits what clears it and counts the rest`() {
        let results = InteractionChecker.checkBatch(
            ["Morphine", "Alprazolam", "Caffeine", "Amphetamine"],
            against: [],
        )
        let admitted = results.admitted(.notable)
        #expect(!admitted.isEmpty)
        #expect(admitted.allSatisfy { $0.severity != .caution })
        #expect(admitted.count + results.belowFloor(.notable) == results.count)
    }

    // MARK: - Bundled class-pair rules

    @Test
    func `Every rule a reader can reach has Piru's own sentence`() {
        // Every class-pair rule in the bundled database must carry localized copy
        // in InteractionRuleCopy rather than falling back to untranslated English.
        let uncovered = SubstanceStore.shared.classInteractionRules().compactMap { rule -> String? in
            guard let a = DrugClass(rawValue: rule.classA),
                  let b = DrugClass(rawValue: rule.classB) else { return nil }
            return InteractionRuleCopy.note(a, b) == nil ? InteractionRuleCopy.key(a, b) : nil
        }
        #expect(uncovered.isEmpty, "rules shown in untranslated English: \(uncovered.sorted())")
    }

    @Test
    func `Curated alcohol and stimulant rule renders its localized copy`() throws {
        let curated = try #require(InteractionRuleCopy.note(.alcohol, .stimulant))
        let results = InteractionChecker.checkBatch(["Alcohol", "Amphetamine"], against: [])
        let finding = try #require(results.first)
        #expect(finding.description == String(localized: curated))
    }

    @Test
    func `Dissociative and gabapentinoid warn of additive sedation and respiratory depression`() throws {
        let expected = try #require(InteractionRuleCopy.note(.dissociative, .gabapentinoid))
        let results = InteractionChecker.checkBatch(["Ketamine", "Pregabalin"], against: [])
        let finding = try #require(results.first)
        #expect(finding.severity == .caution)
        #expect(finding.description == String(localized: expected))
    }

    @Test
    func `Clinical and botanical MAOIs and serotonergic releasers trigger class warnings`() throws {
        let linezolidMDMA = try #require(InteractionChecker.checkBatch(["Linezolid", "MDMA"], against: []).first)
        #expect(linezolidMDMA.severity == .dangerous)
        let harmineMDMA = try #require(InteractionChecker.checkBatch(["Harmine", "MDMA"], against: []).first)
        #expect(harmineMDMA.severity == .dangerous)
        let amtTramadol = try #require(InteractionChecker.checkBatch(["AMT", "Tramadol"], against: []).first)
        #expect(amtTramadol.severity == .unsafe || amtTramadol.severity == .dangerous)
        let pmmaSSRI = try #require(InteractionChecker.checkBatch(["PMMA", "Fluoxetine"], against: []).first)
        #expect(pmmaSSRI.severity == .unsafe || pmmaSSRI.severity == .dangerous)
    }

    @Test
    func `Tramadol's depressant pairings come through its opioid class`() throws {
        // TripSit's tramadol column is about tramadol, and `serotonergic` also
        // holds DXM, 4-MA and naphyrone, so the column doesn't map onto the
        // class. Tramadol loses no depressant warning by it: the opioid rule is
        // the one that answers.
        let opioidRule = try #require(InteractionRuleCopy.note(.opioid, .alcohol))
        let finding = try #require(InteractionChecker.checkBatch(["Tramadol", "Alcohol"], against: []).first)
        #expect(finding.severity == .dangerous)
        #expect(finding.description == String(localized: opioidRule))
    }

    @Test
    func `A serotonergic dissociative never reads tramadol's seizure warning`() throws {
        // DXM + amphetamine must not borrow tramadol's seizure sentence. The
        // class-level claim is serotonin syndrome.
        let finding = try #require(InteractionChecker.checkBatch(["DXM", "Amphetamine"], against: []).first)
        #expect(!finding.description.localizedCaseInsensitiveContains("tramadol"))
        #expect(finding.description.localizedCaseInsensitiveContains("serotonin"))
    }

    @Test
    func `DXM and GHB still warn once tramadol's column is gone`() throws {
        // That pairing was warned about only through the tramadol column; the
        // danger belongs to the dissociative class and is curated there.
        let finding = try #require(InteractionChecker.checkBatch(["DXM", "GHB"], against: []).first)
        #expect(finding.severity == .dangerous)
        let ketamine = try #require(InteractionChecker.checkBatch(["Ketamine", "GHB"], against: []).first)
        #expect(ketamine.severity == .dangerous)
    }

    @Test
    func `The curated MDMA and SSRI adjudication survives the merge`() throws {
        // The folk ordering says danger; the replicated human finding is 30-80%
        // effect blockade. A bundled rule must not overturn that.
        let results = InteractionChecker.checkBatch(["MDMA", "Sertraline"], against: [])
        let finding = try #require(results.first)
        #expect(finding.prominence < .blocking, "blockade must not arrive as a danger")
        #expect(finding.description.localizedCaseInsensitiveContains("blunt"))
    }

    @Test
    func `One or two findings are never folded`() {
        // Folding buys nothing here, and a disclosure reading "1 more" over an
        // empty list reads as an error.
        for names in [["Caffeine", "Amphetamine"], ["Morphine", "Alprazolam"]] {
            let results = InteractionChecker.checkBatch(names, against: [])
            #expect(results.count <= 2)
            let split = results.partitionedForReview()
            #expect(split.shown.count == results.count)
            #expect(split.folded.isEmpty)
        }
    }

    @Test
    func `Past two, the quiet ones move out of the way`() {
        let results = InteractionChecker.checkBatch(
            ["Morphine", "Alprazolam", "Caffeine", "Amphetamine", "Cannabis"],
            against: [],
        )
        #expect(results.count > 2)
        let split = results.partitionedForReview()
        #expect(split.shown.allSatisfy { $0.prominence >= .notable })
        #expect(split.folded.allSatisfy { $0.prominence < .notable })
        #expect(split.shown.count + split.folded.count == results.count)
    }

    @Test
    func `A set that is entirely quiet folds whole past three`() throws {
        // Stimulant pairings are all cautions; one more than the threshold of
        // them makes the count the honest summary, with no row worth the space.
        let quiet = InteractionChecker.checkBatch(
            ["Caffeine", "Amphetamine", "Methylphenidate", "Cocaine"],
            against: [],
        )
        try #require(!quiet.isEmpty)
        #expect(quiet.allSatisfy { $0.prominence < .notable })
        let results = (0 ... InteractionProminence.wholeSetFoldThreshold).map { quiet[$0 % quiet.count] }
        let split = results.partitionedForReview()
        #expect(split.shown.isEmpty)
        #expect(split.folded.count == results.count)
    }

    @Test
    func `Three quiet findings with nothing above them all show`() throws {
        // A disclosure reading "3 combinations" over an empty section hides
        // everything to save three rows.
        let results = InteractionChecker.checkBatch(
            ["Caffeine", "Amphetamine", "Methylphenidate", "Cocaine"],
            against: [],
        )
        try #require(results.count >= 3)
        let three = Array(results.prefix(3))
        #expect(three.allSatisfy { $0.prominence < .notable })
        let split = three.partitionedForReview()
        #expect(split.shown.count == 3)
        #expect(split.folded.isEmpty)
    }

    @Test
    func `The lead clause is the mechanism, without the elaboration`() throws {
        let danger = try #require(
            InteractionChecker.checkBatch(["Morphine", "Alprazolam"], against: []).first,
        )
        #expect(!danger.leadClause.contains("—"))
        #expect(danger.leadClause.count < danger.description.count)
        #expect(!danger.leadClause.isEmpty)
    }

    /// A pair reads in the names the user sees: the catalog title (酒精 in a
    /// Chinese UI, Paracetamol in the UK), and for a logged dose its own title.
    @Test
    func `A pair carries display titles beside the names it matched on`() throws {
        let pair = try #require(InteractionChecker.checkBatch(["Alcohol", "Pregabalin"], against: []).first)
        #expect(pair.titleA == SubstanceLibrary.lookup(pair.substanceA)?.displayTitle)
        #expect(pair.titleB == SubstanceLibrary.lookup(pair.substanceB)?.displayTitle)

        let dose = DoseEntry(substance: "Pregabalin", amount: 150, productName: "Lyrica")
        let found = try #require(InteractionChecker.check("Alcohol", against: [dose], policy: .explore).first { $0.counterpart != nil })
        #expect(found.substanceB == "Pregabalin")
        #expect(found.titleB == "Lyrica")
    }

    // MARK: - Custom substance interaction-class overrides (F055)

    @MainActor
    private static func withTemporaryCustom(_ entry: CustomSubstanceEntry, perform body: () throws -> Void) throws {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let store = CustomSubstanceStore.shared
        store.configure(container: container)
        store.add(entry)
        defer { store.delete(entry) }
        try body()
    }

    @Test @MainActor
    func `Custom substance with MAOI interaction override triggers dangerous warning against SSRI`() throws {
        let customMAOI = CustomSubstanceEntry(
            name: "ZZSyrianRueExtract",
            category: .supplement,
            interactionClasses: [.maoi],
        )
        try Self.withTemporaryCustom(customMAOI) {
            #expect(InteractionChecker.drugClasses(for: customMAOI.name) == [.maoi])
            let ssri = try Self.makeEntry(substance: "Sertraline")
            let results = InteractionChecker.check(customMAOI.name, against: [ssri])
            let finding = try #require(results.first)
            #expect(finding.severity == .dangerous)
        }
    }

    @Test @MainActor
    func `Custom substance with Opioid interaction override triggers dangerous warning against Benzodiazepine`() throws {
        let customOpioid = CustomSubstanceEntry(
            name: "ZZNovelOpioid",
            category: .other,
            interactionClasses: [.opioid],
        )
        try Self.withTemporaryCustom(customOpioid) {
            #expect(InteractionChecker.drugClasses(for: customOpioid.name) == [.opioid])
            let benzo = try Self.makeEntry(substance: "Alprazolam")
            let results = InteractionChecker.check(customOpioid.name, against: [benzo])
            let finding = try #require(results.first)
            #expect(finding.severity == .dangerous)
        }
    }

    @Test @MainActor
    func `Empty interaction override on custom substance falls back to category`() throws {
        let customBenzo = CustomSubstanceEntry(
            name: "ZZCustomBenzoFallback",
            category: .benzodiazepine,
            interactionClasses: [],
        )
        let customOther = CustomSubstanceEntry(
            name: "ZZCustomOtherFallback",
            category: .other,
            interactionClasses: [],
        )
        try Self.withTemporaryCustom(customBenzo) {
            #expect(InteractionChecker.drugClasses(for: customBenzo.name) == [.benzodiazepine])
            let morphine = try Self.makeEntry(substance: "Morphine")
            let results = InteractionChecker.check(customBenzo.name, against: [morphine])
            #expect(results.first?.severity == .dangerous)
        }
        try Self.withTemporaryCustom(customOther) {
            #expect(InteractionChecker.drugClasses(for: customOther.name) == [.other])
            let ssri = try Self.makeEntry(substance: "Sertraline")
            #expect(InteractionChecker.check(customOther.name, against: [ssri]).isEmpty)
        }
    }

    @Test @MainActor
    func `Custom interaction classes survive JSON and SwiftData record round-trips`() throws {
        let entry = CustomSubstanceEntry(
            name: "ZZMultiClassCustom",
            category: .other,
            interactionClasses: [.serotonergic, .opioid, .opioid],
        )
        #expect(entry.interactionClasses == [.opioid, .serotonergic])

        let encoded = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(CustomSubstanceEntry.self, from: encoded)
        #expect(decoded.interactionClasses == [.opioid, .serotonergic])

        let record = CustomSubstanceRecord(entry)
        #expect(record.interactionClassesData != nil)
        #expect(record.asEntry.interactionClasses == [.opioid, .serotonergic])

        // Legacy JSON without interactionClasses decodes as empty.
        var obj = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        obj.removeValue(forKey: "interactionClasses")
        let legacyDecoded = try JSONDecoder().decode(
            CustomSubstanceEntry.self,
            from: JSONSerialization.data(withJSONObject: obj),
        )
        #expect(legacyDecoded.interactionClasses.isEmpty)
    }
}
