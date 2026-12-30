import Foundation
import SwiftData
import Testing
@testable import Piru

/// Regression tests for Track A2 audit fixes (`F260`, `F262 A10`, `F307`).
@MainActor
@Suite("Track A2 audit fixes")
struct F260AuditFixesTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return ModelContext(container)
    }

    // MARK: - F260(a): Relabel invalidates cached JournalModel titles

    @Test
    func `Relabeling a substance invalidates JournalModel cached titles on next rebuild`() async throws {
        let context = try makeContext()
        let substance = "ZZF260RelabelSubstance"
        let base = Date.now.addingTimeInterval(-30 * 60)
        context.insert(DoseEntry(substance: substance, amount: 50, timestamp: base))
        try context.save()
        SessionService.assignUnassignedDoses(in: context)
        try context.save()
        let entries = try context.fetch(FetchDescriptor<DoseEntry>())

        let store = CustomSubstanceStore.shared
        store.configure(container: context.container)
        let prior = store.first(whereName: substance)
        defer {
            if let prior {
                store.update(prior)
            } else if let added = store.first(whereName: substance) {
                store.delete(added)
            }
        }

        let model = JournalModel()
        model.refreshColorMap([])
        await model.rebuildDerived(entries: entries, colors: []) {}
        model.rebuildGroups(
            entries: entries, grouping: .byDay, searchText: "",
            filterTags: [], filterCategories: [], filterRoutes: [],
            stackRedoses: true, revision: 1,
        )
        #expect(model.sessionDays.first?.sessions.first?.substanceSummary == substance)

        // Relabel the substance without changing the SwiftData entry list.
        store.add(CustomSubstanceEntry(name: substance, displayName: "Morning Tea"))
        await model.rebuildDerived(entries: entries, colors: []) {}
        model.rebuildGroups(
            entries: entries, grouping: .byDay, searchText: "",
            filterTags: [], filterCategories: [], filterRoutes: [],
            stackRedoses: true, revision: 1,
        )
        #expect(model.sessionDays.first?.sessions.first?.substanceSummary == "Morning Tea")
    }

    // MARK: - F260(b): Display names in SessionStateExport, Attenuation, and PDF

    @Test
    func `SessionStateExport uses relabeled display names in elimination groups`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let store = CustomSubstanceStore.shared
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        store.configure(container: container)
        let prior = store.first(whereName: "Caffeine")
        defer {
            if let prior {
                store.update(prior)
            } else if let added = store.first(whereName: "Caffeine") {
                store.delete(added)
            }
        }
        store.add(CustomSubstanceEntry(name: "Caffeine", displayName: "Espresso"))

        let now = Date(timeIntervalSinceReferenceDate: 810_000_000)
        let entry = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: now.addingTimeInterval(-30 * 60))
        let export = try #require(SessionStateExport.build(from: [entry], colors: [], now: now))
        #expect(export.substances.first?.name == "Espresso")
        #expect(export.eliminations.first?.name == "Espresso")
    }

    @Test
    func `EffectAttenuation carries relabeled display names`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let store = CustomSubstanceStore.shared
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        store.configure(container: container)
        let priorMDMA = store.first(whereName: "MDMA")
        let priorFluox = store.first(whereName: "Fluoxetine")
        defer {
            if let priorMDMA { store.update(priorMDMA) } else if let added = store.first(whereName: "MDMA") { store.delete(added) }
            if let priorFluox { store.update(priorFluox) } else if let added = store.first(whereName: "Fluoxetine") { store.delete(added) }
        }
        store.add(CustomSubstanceEntry(name: "MDMA", displayName: "Molly"))
        store.add(CustomSubstanceEntry(name: "Fluoxetine", displayName: "Prozac"))

        let now = Date(timeIntervalSinceReferenceDate: 810_000_000)
        let blocker = DoseEntry(substance: "Fluoxetine", amount: 20, unit: "mg", route: .oral, timestamp: now.addingTimeInterval(-6 * 3_600))
        let releaser = DoseEntry(substance: "MDMA", amount: 100, unit: "mg", route: .oral, timestamp: now)
        let results = EffectAttenuation.analyze(entries: [blocker, releaser])
        let hit = try #require(results.first { $0.attenuated.caseInsensitiveCompare("MDMA") == .orderedSame })
        #expect(hit.displayAttenuated == "Molly")
        #expect(hit.displayBlockers.contains("Prozac"))
    }

    #if os(iOS)
        @Test
        func `PDFReportGenerator EntrySnapshot prefers displayName and pkChartSeries honors ER kinetics`() async throws {
            await SubstanceStore.shared.ensureAllLoaded()
            let now = Date(timeIntervalSinceReferenceDate: 810_000_000)
            let snapshot = PDFReportGenerator.EntrySnapshot(
                substance: "Caffeine",
                displayName: "Matcha",
                amount: 80,
                unit: "mg",
                route: "oral",
                timestamp: now,
                notes: nil,
            )
            #expect(snapshot.resolvedDisplayName == "Matcha")

            let concertaRelease = try #require(SubstanceLibrary.productRelease(for: "Concerta"))
            let mph = try #require(SubstanceLibrary.lookup("Methylphenidate"))
            let halfLife = try #require(PKResolver.halfLifeMinutes(substance: mph))
            let irKinetics = PKResolver.kinetics(
                halfLifeMinutes: halfLife, isDepot: false, release: nil,
                baseDuration: mph.resolveDuration(for: .oral), duration: mph.resolveDuration(for: .oral),
            )
            let erKinetics = PKResolver.kinetics(
                halfLifeMinutes: halfLife, isDepot: false, release: concertaRelease,
                baseDuration: mph.resolveDuration(for: .oral), duration: mph.resolveDuration(for: .oral),
            )
            let irSeries = try #require(PDFConcentrationChart.pkChartSeries(halfLifeMinutes: halfLife, kinetics: irKinetics))
            let erSeries = try #require(PDFConcentrationChart.pkChartSeries(halfLifeMinutes: halfLife, kinetics: erKinetics))
            #expect(erSeries.totalMinutes > irSeries.totalMinutes)
            let irPeakIdx = try #require(irSeries.values.enumerated().max(by: { $0.element < $1.element })?.offset)
            let erPeakIdx = try #require(erSeries.values.enumerated().max(by: { $0.element < $1.element })?.offset)
            let irPeakMinutes = irSeries.totalMinutes * Double(irPeakIdx) / Double(max(1, irSeries.values.count - 1))
            let erPeakMinutes = erSeries.totalMinutes * Double(erPeakIdx) / Double(max(1, erSeries.values.count - 1))
            #expect(erPeakMinutes > irPeakMinutes)
        }
    #endif

    // MARK: - F260(c): Product release timing in PK mode, SessionStateExport, and Tolerance

    @Test
    func `Concerta extends TimelineActivity PK spans and intervals past immediate-release Methylphenidate`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let t0 = Date(timeIntervalSinceReferenceDate: 810_000_000)
        let ir = DoseEntry(substance: "Methylphenidate", amount: 36, unit: "mg", route: .oral, timestamp: t0)
        let er = DoseEntry(
            substance: "Methylphenidate", amount: 36, unit: "mg", route: .oral,
            releaseForm: "ER", productName: "Concerta", timestamp: t0,
        )

        let irInterval = try #require(TimelineActivity.pkActivityIntervals(entries: [ir]).first)
        let erInterval = try #require(TimelineActivity.pkActivityIntervals(entries: [er]).first)
        #expect(erInterval.duration > irInterval.duration + 4 * 3_600)

        let irSpan = try #require(TimelineActivity.pkActiveSpans(entries: [ir]).first)
        let erSpan = try #require(TimelineActivity.pkActiveSpans(entries: [er]).first)
        #expect(erSpan.interval.duration > irSpan.interval.duration + 4 * 3_600)
    }

    @Test
    func `SessionStateExport models Concerta with a later clearance than immediate-release Methylphenidate`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let t0 = Date(timeIntervalSinceReferenceDate: 810_000_000)
        let now = t0.addingTimeInterval(4 * 3_600)
        let ir = DoseEntry(substance: "Methylphenidate", amount: 36, unit: "mg", route: .oral, timestamp: t0)
        let er = DoseEntry(
            substance: "Methylphenidate", amount: 36, unit: "mg", route: .oral,
            releaseForm: "ER", productName: "Concerta", timestamp: t0,
        )

        let irExport = try #require(SessionStateExport.build(from: [ir], colors: [], now: now))
        let erExport = try #require(SessionStateExport.build(from: [er], colors: [], now: now))

        guard case let .firstOrder(_, _, irFrac, irT50, _, _) = irExport.eliminations.first?.model,
              case let .firstOrder(_, _, erFrac, erT50, _, _) = erExport.eliminations.first?.model
        else {
            Issue.record("Expected both IR and Concerta Methylphenidate to produce modeled first-order elimination")
            return
        }
        #expect(erFrac > irFrac + 0.15)
        #expect(erT50 > irT50.addingTimeInterval(2 * 3_600))
    }

    @Test
    func `ToleranceStore models Concerta release with lower peak occupancy than immediate release`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let concerta = try #require(SubstanceLibrary.productRelease(for: "Concerta"))
        let azstarys = try #require(SubstanceLibrary.productRelease(for: "Azstarys"))
        let mphParams = SubstanceStore.shared.pharmacologyParameters(forSubstanceName: "Methylphenidate")
        let params = ["Methylphenidate": mphParams]
        let t0 = Date(timeIntervalSinceReferenceDate: 810_000_000)
        let later = t0.addingTimeInterval(8 * 3_600)

        let ir = try #require(ToleranceReplay.simulate(
            doses: [.init(substance: "Methylphenidate", amountMg: 36, timestamp: t0)],
            params: params, now: later, weightKg: 70,
        )[.catecholamineStimulant])
        let er = try #require(ToleranceReplay.simulate(
            doses: [.init(substance: "Methylphenidate", amountMg: 36, timestamp: t0, release: concerta)],
            params: params, now: later, weightKg: 70,
        )[.catecholamineStimulant])
        let prodrug = try #require(ToleranceReplay.simulate(
            doses: [.init(substance: "Methylphenidate", amountMg: 36, timestamp: t0, release: azstarys)],
            params: params, now: later, weightKg: 70,
        )[.catecholamineStimulant])

        // Concerta spreads release over 10 h: lower single-dose peak occupancy
        // than a 36 mg IR bolus, but higher occupancy still on board at T+8 h.
        #expect(er.representativeOccupancy < ir.representativeOccupancy)
        #expect(er.occupancyNow > ir.occupancyNow)
        // Azstarys's 0.75 relative bioavailability reduces single-dose peak vs IR.
        #expect(prodrug.representativeOccupancy < ir.representativeOccupancy)
    }

    // MARK: - F260(d): takenSlots respects the journal-day boundary across midnight

    @Test
    func `A post-midnight dose before the journal boundary claims the late-evening slot instead of morning`() {
        let slots = [8 * 60, 23 * 60]
        // Raw minute-of-day (01:00 = 60 min) with a 04:00 journal boundary sits at
        // 25:00 on the journal clock, 2 hours after 23:00 and 17 hours after 08:00.
        #expect(ToleranceStore.takenSlots(slots, doses: [(minutes: 1 * 60, slot: nil)], boundaryHour: 4) == [23 * 60])
        // Already-shifted journal minutes (25 * 60) behave identically.
        #expect(ToleranceStore.takenSlots(slots, doses: [(minutes: 25 * 60, slot: nil)], boundaryHour: 4) == [23 * 60])
    }

    @Test
    func `MedTimeGroup staging matches a post-midnight dose to the night slot`() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let dayStart = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 0)))
        let oneAMNextDay = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 1)))

        let med = DailyDoseItem(substance: "ZZNightMed", amount: 10, reminderTimesMinutes: [8 * 60, 23 * 60])
        let lateDose = DoseEntry(medication: med, timestamp: oneAMNextDay)
        lateDose.timeZoneIdentifier = "UTC"

        let morningOpen = MedTimeGroup.membersToStage(
            of: .morning, items: [med], todayEntries: [lateDose],
            calendar: calendar, now: oneAMNextDay, boundaryHour: 4,
        )
        let nightOpen = MedTimeGroup.membersToStage(
            of: .night, items: [med], todayEntries: [lateDose],
            calendar: calendar, now: oneAMNextDay, boundaryHour: 4,
        )
        #expect(morningOpen.map(\.substance) == ["ZZNightMed"])
        #expect(nightOpen.isEmpty)
        _ = dayStart
    }

    // MARK: - F262(A10): SessionCard doseCount

    @Test
    func `SessionCard records exact doseCount for single- and multi-entry cards`() {
        let t0 = Date(timeIntervalSinceReferenceDate: 810_000_000)
        let one = DoseEntry(substance: "Caffeine", amount: 100, timestamp: t0)
        let two = DoseEntry(substance: "L-Theanine", amount: 200, timestamp: t0.addingTimeInterval(600))
        let singleCard = SessionCard(session: nil, entries: [one], states: [], markers: [])
        let multiCard = SessionCard(session: nil, entries: [one, two], states: [], markers: [])
        #expect(singleCard.doseCount == 1)
        #expect(multiCard.doseCount == 2)
    }

    // MARK: - F307: OklchPickerModel plain-language readout

    @Test
    func `OklchPickerModel readout formats lightness, vividness, and wrapped hue`() {
        let reading = OklchPickerModel.readout(for: Oklch(l: 0.65, c: 0.17, h: 210.4))
        #expect(reading.lightnessPercent == 65)
        #expect(reading.vividnessPercent == 50)
        #expect(reading.hueDegrees == 210)

        let wrapped = OklchPickerModel.readout(for: Oklch(l: 0.5, c: 0, h: -15))
        #expect(wrapped.vividnessPercent == 0)
        #expect(wrapped.hueDegrees == 345)
    }
}
