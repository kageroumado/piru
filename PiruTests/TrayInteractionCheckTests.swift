import Foundation
import Testing
@testable import Piru

/// The quick-log tray checks a staged dose against what is already in the
/// body, states only the dangerous pairs, and names the logged dose each one
/// is with — the tray cannot show the journal.
@MainActor
@Suite("Tray Interaction Check")
struct TrayInteractionCheckTests {
    init() async {
        await SubstanceStore.shared.ensureAllLoaded()
    }

    /// A dose in the substance's own unit: 20 of alcohol is 20 g, not 20 mg.
    private func entry(_ name: String, amount: Double, hoursAgo: Double) -> DoseEntry {
        DoseEntry(
            substance: name,
            amount: amount,
            unit: SubstanceLibrary.lookup(name)?.defaultUnit ?? "mg",
            route: .oral,
            timestamp: Date.now.addingTimeInterval(-hoursAgo * 3_600),
        )
    }

    @Test
    func `a staged benzo against heavy active alcohol escalates and names the alcohol dose`() throws {
        let alcohol = entry("Alcohol", amount: 40, hoursAgo: 0.5)
        let warnings = TrayInteractionCheck.warnings(
            stagedDoses: [InteractionChecker.ProspectiveDose(substanceName: "Alprazolam", amount: 1, unit: "mg", route: .oral)],
            history: [alcohol],
            at: .now,
        )

        #expect(warnings.count == 1)
        let warning = try #require(warnings.first)
        #expect(warning.severity == .dangerous)
        let counterpart = try #require(warning.counterpart)
        #expect(counterpart.entryID == alcohol.id)
        #expect(counterpart.amount == 40)
        #expect(counterpart.unit == alcohol.unit)
        #expect(counterpart.timestamp == alcohol.timestamp)
        #expect(counterpart.trayLine.contains("40"))
        #expect(counterpart.trayLine.contains(counterpart.title))
        #expect(counterpart.trayLine.contains("30m"))
    }

    @Test
    func `one beer against a therapeutic lorazepam dose stays out of the red tray banner`() {
        let lorazepam = entry("Lorazepam", amount: 1, hoursAgo: 3.5)
        let beer = InteractionChecker.ProspectiveDose(substanceName: "Alcohol", amount: 13, unit: "g", route: .oral)
        let tray = TrayInteractionCheck.warnings(stagedDoses: [beer], history: [lorazepam], at: .now)
        #expect(tray.isEmpty, "13 g alcohol + 1 mg lorazepam 3.5h ago should not fire a red dangerous alert")

        // The underlying engine still reports the base unsafe sedation/blackout rule.
        let engine = InteractionChecker.checkBatch(doses: [beer], against: [lorazepam], policy: .warn, at: .now)
        #expect(engine.first?.severity == .unsafe)
    }

    @Test
    func `stacked drinks escalate alcohol + benzodiazepine to dangerous in the tray`() throws {
        let drinks = [
            entry("Alcohol", amount: 13, hoursAgo: 1.5),
            entry("Alcohol", amount: 13, hoursAgo: 1.0),
            entry("Alcohol", amount: 13, hoursAgo: 0.5),
        ]
        let benzo = InteractionChecker.ProspectiveDose(substanceName: "Lorazepam", amount: 1, unit: "mg", route: .oral)
        let warnings = TrayInteractionCheck.warnings(stagedDoses: [benzo], history: drinks, at: .now)
        let warning = try #require(warnings.first)
        #expect(warning.severity == .dangerous)
    }

    @Test
    func `staged alcohol + benzodiazepine stays amber at light doses and escalates at heavy doses`() throws {
        let lightBeer = InteractionChecker.ProspectiveDose(substanceName: "Alcohol", amount: 13, unit: "g", route: .oral)
        let heavyAlcohol = InteractionChecker.ProspectiveDose(substanceName: "Alcohol", amount: 45, unit: "g", route: .oral)
        let lorazepam = InteractionChecker.ProspectiveDose(substanceName: "Lorazepam", amount: 1, unit: "mg", route: .oral)

        let light = try #require(TrayInteractionCheck.warnings(stagedDoses: [lightBeer, lorazepam], history: [], at: .now).first)
        #expect(light.severity == .unsafe)

        let heavy = try #require(TrayInteractionCheck.warnings(stagedDoses: [heavyAlcohol, lorazepam], history: [], at: .now).first)
        #expect(heavy.severity == .dangerous)
    }

    @Test
    func `a staged dose against an active unsafe or caution pair stays out of the tray`() {
        // Ketamine + alcohol is `unsafe`, an orexin antagonist + alcohol is
        // `caution`: both real, neither shown against a logged dose here.
        #expect(InteractionChecker.drugClasses(for: "Ketamine").contains(.dissociative))
        let alcohol = entry("Alcohol", amount: 20, hoursAgo: 0.5)
        let engine = InteractionChecker.checkBatch(["Ketamine", "Lemborexant"], against: [alcohol])
        #expect(engine.contains { $0.counterpart != nil && $0.severity == .unsafe })
        #expect(engine.contains { $0.counterpart != nil && $0.severity == .caution })

        for name in ["Ketamine", "Lemborexant"] {
            let warnings = TrayInteractionCheck.warnings(staged: [name], history: [alcohol], at: .now)
            #expect(warnings.isEmpty, "\(name) against logged alcohol must not show in the tray")
        }
    }

    @Test
    func `doses staged together keep the notable floor`() {
        // The same unsafe pair, staged together, is still stated.
        let warnings = TrayInteractionCheck.warnings(staged: ["Ketamine", "Alcohol"], history: [], at: .now)
        #expect(warnings.contains { $0.severity == .unsafe && $0.counterpart == nil })
    }

    @Test
    func `a trivially small active dose is still suppressed`() {
        let morphine = entry("Morphine", amount: 0.001, hoursAgo: 0.5)
        let warnings = TrayInteractionCheck.warnings(staged: ["Alprazolam"], history: [morphine], at: .now)
        #expect(warnings.isEmpty, "The checker's dose gate decides; the tray must not bypass it")
    }

    @Test
    func `a dose filed 10 h ago is checked against what was active then`() throws {
        // Alcohol drunk 11 h ago is long gone now, and was an hour in at the
        // time the benzo is being filed for.
        let alcohol = entry("Alcohol", amount: 40, hoursAgo: 11)
        let tenHoursAgo = Date.now.addingTimeInterval(-10 * 3_600)

        let now = TrayInteractionCheck.warnings(staged: ["Alprazolam"], history: [alcohol], at: .now)
        #expect(now.isEmpty)

        let then = TrayInteractionCheck.warnings(staged: ["Alprazolam"], history: [alcohol], at: tenHoursAgo)
        let warning = try #require(then.first)
        #expect(warning.severity == .dangerous)
        #expect(warning.counterpart?.entryID == alcohol.id)
    }

    @Test
    func `a long-half-life substance logged over 48h ago still warns against an interacting staged dose`() throws {
        // Fluoxetine's ~48 h half-life keeps it pharmacologically active for ~10 days.
        let fluoxetine = entry("Fluoxetine", amount: 20, hoursAgo: 4 * 24)
        let warnings = TrayInteractionCheck.warnings(
            stagedDoses: [InteractionChecker.ProspectiveDose(substanceName: "Tranylcypromine", amount: 10, unit: "mg", route: .oral)],
            history: [fluoxetine],
            at: .now,
        )

        let warning = try #require(warnings.first)
        #expect(warning.severity == .dangerous)
        #expect(warning.counterpart?.entryID == fluoxetine.id)
    }

    // MARK: - Opt-in milder active interactions

    @Test
    func `milder active interactions opt-in surfaces unsafe and caution pairs against active doses`() {
        let alcohol = entry("Alcohol", amount: 20, hoursAgo: 0.5)

        // Default off: neither unsafe (Ketamine) nor caution (Lemborexant) shows.
        #expect(TrayInteractionCheck.warnings(staged: ["Ketamine"], history: [alcohol], at: .now, includeMilderActive: false).isEmpty)
        #expect(TrayInteractionCheck.warnings(staged: ["Lemborexant"], history: [alcohol], at: .now, includeMilderActive: false).isEmpty)

        // Opt-in on: both surface with the logged alcohol counterpart.
        let unsafeWarnings = TrayInteractionCheck.warnings(staged: ["Ketamine"], history: [alcohol], at: .now, includeMilderActive: true)
        #expect(unsafeWarnings.contains { $0.severity == .unsafe && $0.counterpart?.entryID == alcohol.id })

        let cautionWarnings = TrayInteractionCheck.warnings(staged: ["Lemborexant"], history: [alcohol], at: .now, includeMilderActive: true)
        #expect(cautionWarnings.contains { $0.severity == .caution && $0.counterpart?.entryID == alcohol.id })
    }

    @Test
    func `milder active interactions opt-in still suppresses trivially small active doses`() {
        let tinyMorphine = entry("Morphine", amount: 0.001, hoursAgo: 0.5)
        let warnings = TrayInteractionCheck.warnings(
            staged: ["Alprazolam"],
            history: [tinyMorphine],
            at: .now,
            includeMilderActive: true,
        )
        #expect(warnings.isEmpty)
    }

    @Test
    func `one beer against active lorazepam surfaces as unsafe only when milder active warnings are enabled`() throws {
        let lorazepam = entry("Lorazepam", amount: 1, hoursAgo: 3.5)
        let beer = InteractionChecker.ProspectiveDose(substanceName: "Alcohol", amount: 13, unit: "g", route: .oral)

        #expect(TrayInteractionCheck.warnings(stagedDoses: [beer], history: [lorazepam], at: .now, includeMilderActive: false).isEmpty)

        let optedIn = TrayInteractionCheck.warnings(stagedDoses: [beer], history: [lorazepam], at: .now, includeMilderActive: true)
        let warning = try #require(optedIn.first)
        #expect(warning.severity == .unsafe)
        #expect(warning.counterpart?.entryID == lorazepam.id)
    }

    // MARK: - Single-substance heavy-threshold redose warnings

    private func stagedDose(
        _ name: String,
        amount: Double,
        unit: String? = nil,
        route: RouteOfAdministration = .oral,
        productName: String? = nil,
        isUnknown: Bool = false,
    ) -> StagedDose {
        let substance = SubstanceLibrary.lookup(name)
        var dose = StagedDose(
            substanceName: substance?.name ?? name,
            amount: amount,
            unit: unit ?? substance?.unit(for: route) ?? "mg",
            route: route,
            productName: productName,
            librarySubstance: substance,
        )
        dose.isUnknownAmount = isUnknown
        return dose
    }

    @Test
    func `redosing caffeine past its heavy bound warns with combined active load`() throws {
        let now = Date.now
        let activeCaffeine = DoseEntry(
            substance: "Caffeine",
            amount: 250,
            unit: "mg",
            route: .oral,
            timestamp: now.addingTimeInterval(-30 * 60),
        )
        let staged = stagedDose("Caffeine", amount: 220, unit: "mg", route: .oral)

        let warnings = TrayInteractionCheck.heavyRedoseWarnings(
            staged: [staged],
            history: [activeCaffeine],
            at: now,
        )
        let warning = try #require(warnings.first)
        #expect(warnings.count == 1)
        #expect(warning.substanceName == "Caffeine")
        #expect(warning.route == .oral)
        #expect(warning.activeAmount > 200)
        #expect(warning.stagedAmount == 220)
        #expect(warning.combinedAmount >= warning.heavyThreshold)
        #expect(warning.headline.contains("Caffeine"))
        #expect(warning.detail.contains("active"))
    }

    @Test
    func `staging a med logged minutes ago states that record, and an old or planned dose does not`() throws {
        let now = Date.now
        func logged(_ minutesAgo: Double, amount: Double = 36) -> DoseEntry {
            DoseEntry(substance: "Methylphenidate", amount: amount, unit: "mg", route: .oral, timestamp: now.addingTimeInterval(-minutesAgo * 60))
        }
        let staged = stagedDose("Methylphenidate", amount: 36, unit: "mg", route: .oral)

        // Filed an hour back, beside one logged 12 minutes ago: the newer of two is the one named.
        let logs = TrayInteractionCheck.recentLogs(
            staged: [staged], history: [logged(100), logged(12)], at: now.addingTimeInterval(-3600), now: now,
        )
        let log = try #require(logs.first)
        #expect(logs.count == 1)
        #expect(log.amount == "36 mg")
        #expect(log.line(now: now).contains("12 min ago"))

        #expect(TrayInteractionCheck.recentLogs(staged: [staged], history: [logged(5 * 60)], at: now, now: now).isEmpty)
        #expect(TrayInteractionCheck.recentLogs(staged: [staged], history: [logged(-30)], at: now, now: now).isEmpty)
        let other = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: now.addingTimeInterval(-600))
        #expect(TrayInteractionCheck.recentLogs(staged: [staged], history: [other], at: now, now: now).isEmpty)
    }

    @Test
    func `redosing alcohol past heavy warns using zero-order active mass`() throws {
        let now = Date.now
        let priorDrink = DoseEntry(
            substance: "Alcohol",
            amount: 30,
            unit: "g",
            route: .oral,
            timestamp: now.addingTimeInterval(-30 * 60),
        )
        let stagedDrink = stagedDose("Alcohol", amount: 20, unit: "g", route: .oral)

        let warnings = TrayInteractionCheck.heavyRedoseWarnings(
            staged: [stagedDrink],
            history: [priorDrink],
            at: now,
        )
        let warning = try #require(warnings.first)
        #expect(warning.substanceName == "Alcohol")
        #expect(warning.combinedAmount >= warning.heavyThreshold)
        #expect(warning.unit == "g")
    }

    @Test
    func `redose below heavy threshold or without active load produces no heavy redose warning`() {
        let now = Date.now
        let activeCaffeine = DoseEntry(
            substance: "Caffeine",
            amount: 100,
            unit: "mg",
            route: .oral,
            timestamp: now.addingTimeInterval(-60 * 60),
        )
        let smallRedose = stagedDose("Caffeine", amount: 100, unit: "mg", route: .oral)
        #expect(TrayInteractionCheck.heavyRedoseWarnings(staged: [smallRedose], history: [activeCaffeine], at: now).isEmpty)

        // Heavy single dose with nothing active does not emit a redose line.
        let heavyFresh = stagedDose("Caffeine", amount: 500, unit: "mg", route: .oral)
        #expect(TrayInteractionCheck.heavyRedoseWarnings(staged: [heavyFresh], history: [], at: now).isEmpty)
    }

    @Test
    func `substances without a dose ladder, extended-release forms, different routes, and unknown staged doses do not trigger heavy redose`() {
        let now = Date.now

        // Non-ladder medication (Naproxen) stays silent.
        let activeNaproxen = DoseEntry(substance: "Naproxen", amount: 500, unit: "mg", route: .oral, timestamp: now.addingTimeInterval(-60 * 60))
        let stagedNaproxen = stagedDose("Naproxen", amount: 500, unit: "mg", route: .oral)
        #expect(TrayInteractionCheck.heavyRedoseWarnings(staged: [stagedNaproxen], history: [activeNaproxen], at: now).isEmpty)

        // Extended-release product (Concerta -> XR) has no tier ladder.
        let activeConcerta = DoseEntry(substance: "Methylphenidate", amount: 36, unit: "mg", route: .oral, releaseForm: "XR", productName: "Concerta", timestamp: now.addingTimeInterval(-60 * 60))
        let stagedConcerta = stagedDose("Methylphenidate", amount: 36, unit: "mg", route: .oral, productName: "Concerta")
        #expect(TrayInteractionCheck.heavyRedoseWarnings(staged: [stagedConcerta], history: [activeConcerta], at: now).isEmpty)

        // Different route does not add cross-route mass.
        let activeOralKetamine = DoseEntry(substance: "Ketamine", amount: 250, unit: "mg", route: .oral, timestamp: now.addingTimeInterval(-20 * 60))
        let stagedNasalKetamine = stagedDose("Ketamine", amount: 40, unit: "mg", route: .insufflation)
        #expect(TrayInteractionCheck.heavyRedoseWarnings(staged: [stagedNasalKetamine], history: [activeOralKetamine], at: now).isEmpty)

        // Unknown staged amount stays silent.
        let activeCaffeine = DoseEntry(substance: "Caffeine", amount: 300, unit: "mg", route: .oral, timestamp: now.addingTimeInterval(-20 * 60))
        let unknownCaffeine = stagedDose("Caffeine", amount: 0, unit: "mg", route: .oral, isUnknown: true)
        #expect(TrayInteractionCheck.heavyRedoseWarnings(staged: [unknownCaffeine], history: [activeCaffeine], at: now).isEmpty)
    }

    // MARK: - Pair-named deduplicated tray warning rows

    /// Regression (QA2-P2-02): staging multiple stimulants alongside an opioid
    /// must not print duplicate identical "Stimulants mask overdose signs" rows;
    /// shared summary lines fold into one row that names every interacting pair.
    @Test
    func `tray banner groups identical interaction summaries and names every interacting pair`() throws {
        let staged = [
            InteractionChecker.ProspectiveDose(substanceName: "Methylphenidate", amount: 15, unit: "mg", route: .oral),
            InteractionChecker.ProspectiveDose(substanceName: "MDMA", amount: 120, unit: "mg", route: .oral),
            InteractionChecker.ProspectiveDose(substanceName: "Oxycodone", amount: 10, unit: "mg", route: .oral),
            InteractionChecker.ProspectiveDose(substanceName: "Alprazolam", amount: 0.6, unit: "mg", route: .oral),
        ]
        let rawWarnings = TrayInteractionCheck.warnings(stagedDoses: staged, history: [], at: .now)
        let lines = TrayInteractionBannerModel.lines(from: rawWarnings, stagedCount: staged.count)

        let maskingLines = lines.filter { $0.headline == "Stimulants mask overdose signs" }
        #expect(maskingLines.count == 1)
        let maskingDetail = try #require(maskingLines.first?.detail)
        #expect(maskingDetail.contains("Methylphenidate") && maskingDetail.contains("Oxycodone"))
        #expect(maskingDetail.contains("MDMA") && maskingDetail.contains("Oxycodone"))

        let respiratoryLines = lines.filter { $0.headline == "Combined respiratory depression" }
        #expect(respiratoryLines.count == 1)
        let respiratoryDetail = try #require(respiratoryLines.first?.detail)
        #expect(respiratoryDetail.contains("Alprazolam") && respiratoryDetail.contains("Oxycodone"))

        // No duplicate headlines remain anywhere in the grouped banner.
        #expect(Set(lines.map(\.headline)).count == lines.count)
    }

    @Test
    func `tray banner names each staged substance when multiple staged drugs share an active interaction`() throws {
        let activeOxycodone = entry("Oxycodone", amount: 10, hoursAgo: 0.5)
        let counterpart = InteractionCounterpart(activeOxycodone)
        let rawWarnings = [
            InteractionResult(
                severity: .unsafe,
                substanceA: "Methylphenidate",
                substanceB: "Oxycodone",
                description: "Stimulants mask overdose signs. When they wear off, respiratory depression can emerge.",
                counterpart: counterpart,
            ),
            InteractionResult(
                severity: .unsafe,
                substanceA: "MDMA",
                substanceB: "Oxycodone",
                description: "Stimulants mask overdose signs. When they wear off, respiratory depression can emerge.",
                counterpart: counterpart,
            ),
        ]

        let lines = TrayInteractionBannerModel.lines(from: rawWarnings, stagedCount: 2)
        #expect(lines.count == 1)
        let detail = try #require(lines.first?.detail)
        #expect(detail.contains("Methylphenidate"))
        #expect(detail.contains("MDMA"))
        #expect(detail.contains(counterpart.trayLine))

        // A lone staged substance against one active dose keeps the concise counterpart line.
        let singleLines = TrayInteractionBannerModel.lines(from: [rawWarnings[0]], stagedCount: 1)
        #expect(singleLines.first?.detail == counterpart.trayLine)
    }
}
