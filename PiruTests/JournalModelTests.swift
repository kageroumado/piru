import Foundation
import SwiftData
import Testing
@testable import Piru

@MainActor
@Suite("JournalModel grouping")
struct JournalModelTests {
    /// An in-memory store with the full current schema.
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return ModelContext(container)
    }

    /// A name guaranteed absent from the substance library: it resolves to a dose
    /// *marker* (not a curve), which is enough to make a card carry graph data
    /// without coupling the test to bundled substance values.
    private let substanceName = "ZZTestSubstanceNotInLibrary"

    /// Two doses ~10 min apart in one recent cluster → one session → one day card.
    private func makeEntries(_ context: ModelContext) throws -> [DoseEntry] {
        let base = Date.now.addingTimeInterval(-30 * 60)
        for offset in [0.0, 600.0] {
            context.insert(DoseEntry(
                substance: substanceName,
                amount: 100,
                timestamp: base.addingTimeInterval(offset),
            ))
        }
        try context.save()
        SessionService.assignUnassignedDoses(in: context)
        try context.save()
        // Newest-first, matching `EntryListView`'s `@Query` sort.
        return try context.fetch(
            FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]),
        )
    }

    private func regroup(_ model: JournalModel, _ entries: [DoseEntry], signature: Int) {
        model.rebuildGroups(
            entries: entries,
            grouping: .byDay,
            searchText: "",
            filterTags: [],
            filterCategories: [],
            filterRoutes: [],
            stackRedoses: true,
            revision: signature,
        )
    }

    /// Regression: on a cold launch the search `.task` can fire its `regroup()`
    /// while the entries `.task` is still suspended at the batch-cache `await`, so
    /// the Day cards build from an empty `derived` and show no graph. When the
    /// derive then resolves and regroups with the *same* filter signature, the
    /// rebuild must still happen — otherwise the matching signature short-circuits
    /// it and every journal graph stays blank until an unrelated change (a scroll)
    /// forces a re-bucket. The derive-revision in the groups signature is what
    /// distinguishes "derived changed, rebuild" from "same filters, skip".
    @Test
    func `A regroup that ran before the derive resolved still gets graph data once it lands`() async throws {
        let context = try makeContext()
        let entries = try makeEntries(context)
        // Constant across the race: the filter inputs never change, only `derived`.
        let signature = 0xC0FFEE

        let model = JournalModel()
        model.refreshColorMap([])

        // The race: regroup before the derive has resolved anything.
        regroup(model, entries, signature: signature)
        let before = try #require(model.sessionDays.first?.sessions.first)
        #expect(before.states.isEmpty && before.markers.isEmpty)

        // The derive resolves and (via onPrefixReady) regroups with the same
        // filter signature, then the final regroup runs.
        await model.rebuildDerived(entries: entries, colors: []) {
            regroup(model, entries, signature: signature)
        }
        regroup(model, entries, signature: signature)

        let after = try #require(model.sessionDays.first?.sessions.first)
        #expect(
            !after.states.isEmpty || !after.markers.isEmpty,
            "cards must carry graph data once the derive resolves, even though the filter signature is unchanged",
        )
    }

    /// The Grouped view's buckets outlive a commit by one debounced regroup.
    /// A row drawn in that window after a wipe (a restore that replaces the
    /// journal) read `entry.route` on a deleted dose and trapped; the buckets
    /// hold each row's own copy of what it prints.
    @Test
    func `Grouped rows still print once their doses are deleted`() async throws {
        let context = try makeContext()
        let entries = try makeEntries(context)
        let ids = entries.map(\.id)
        let timestamps = entries.map(\.timestamp)

        let model = JournalModel()
        model.refreshColorMap([])
        await model.rebuildDerived(entries: entries, colors: [])
        for key in [JournalGroupKey.substance, .category] {
            model.rebuildGroups(
                entries: entries, grouping: .grouped, groupKey: key, searchText: "",
                filterTags: [], filterCategories: [], filterRoutes: [],
                stackRedoses: true, revision: 0,
            )
        }
        #expect(model.substanceGroups.map(\.name) == [substanceName])
        #expect(model.categoryGroups.map(\.category) == [.other])

        // The wipe: every row deleted and saved, the buckets not yet rebuilt.
        try PiruSchema.deleteAll(in: context)

        for rows in [model.substanceGroups.first?.rows, model.categoryGroups.first?.rows] {
            let rows = try #require(rows)
            #expect(rows.map(\.id) == ids)
            #expect(rows.map(\.timestamp) == timestamps)
            #expect(rows.map(\.route) == [.oral, .oral])
            #expect(rows.map(\.amountDisplay) == ["100", "100"])
            #expect(rows.map(\.title) == [substanceName, substanceName])
        }
    }

    /// A dose the derive has not reached is bucketed from the live entry, and
    /// an edited dose's row follows the next derive.
    @Test
    func `Grouped rows follow an edit at the next derive`() async throws {
        let context = try makeContext()
        let entries = try makeEntries(context)
        let model = JournalModel()
        model.refreshColorMap([])
        let regroup = { (revision: Int) in
            model.rebuildGroups(
                entries: entries, grouping: .grouped, groupKey: .substance, searchText: "",
                filterTags: [], filterCategories: [], filterRoutes: [],
                stackRedoses: true, revision: revision,
            )
        }

        regroup(0)
        #expect(model.substanceGroups.first?.rows.map(\.amountDisplay) == ["100", "100"])

        await model.rebuildDerived(entries: entries, colors: [])
        entries[0].amount = 250
        entries[0].route = .insufflation
        await model.rebuildDerived(entries: entries, colors: [])
        regroup(1)
        let rows = try #require(model.substanceGroups.first?.rows)
        #expect(rows.map(\.amountDisplay) == ["250", "100"])
        #expect(rows.map(\.route) == [.insufflation, .oral])
    }

    /// The app's own order: the derive regroups as soon as the visible prefix
    /// is resolved, then once more under the same dose-log revision when it
    /// finishes. An edit inside the prefix must show from that first regroup,
    /// since the second has nothing new to bucket and skips.
    @Test
    func `An edit in the visible prefix shows from the derive's own regroup`() async throws {
        let context = try makeContext()
        let entries = try makeEntries(context)
        let model = JournalModel()
        model.refreshColorMap([])
        let regroup = { (revision: Int) in
            model.rebuildGroups(
                entries: entries, grouping: .grouped, groupKey: .substance, searchText: "",
                filterTags: [], filterCategories: [], filterRoutes: [],
                stackRedoses: true, revision: revision,
            )
        }

        await model.rebuildDerived(entries: entries, colors: []) { regroup(1) }
        regroup(1)
        #expect(model.substanceGroups.first?.rows.map(\.amountDisplay) == ["100", "100"])

        entries[0].amount = 250
        entries[0].route = .insufflation
        await model.rebuildDerived(entries: entries, colors: []) { regroup(2) }
        regroup(2)
        let rows = try #require(model.substanceGroups.first?.rows)
        #expect(rows.map(\.amountDisplay) == ["250", "100"])
        #expect(rows.map(\.route) == [.insufflation, .oral])
    }

    /// Choosing a skin re-creates the app's root, and the Journal with it. The
    /// new Journal starts from what the last one resolved, and owes a derive
    /// only when the log or the colors moved since, or the store is another.
    @Test
    func `A new Journal takes over the last derive of its store while it is current`() async throws {
        let context = try makeContext()
        let entries = try makeEntries(context)
        let fixed = surroundings()
        let customs = CustomSubstanceStore.shared.revision
        let first = JournalModel()
        first.readSurroundings = { fixed }
        await first.rebuildDerived(entries: entries, colors: [])
        first.markDerived(logRevision: 7)
        first.handOver(in: context)
        // A suite beside this one edited a custom substance during the
        // derive: what it resolved stands under no overlay, and is left.
        guard CustomSubstanceStore.shared.revision == customs else { return }

        let current = JournalModel()
        current.readSurroundings = { fixed }
        #expect(current.takeOver(in: context, revision: 7, colors: []))
        #expect(current.isDerived(atLogRevision: 7))
        regroup(current, entries, signature: 1)
        let card = try #require(current.sessionDays.first?.sessions.first)
        #expect(!card.states.isEmpty || !card.markers.isEmpty)

        // The log moved: what was resolved is the base of the derive still owed.
        let behind = JournalModel()
        behind.readSurroundings = { fixed }
        #expect(!behind.takeOver(in: context, revision: 8, colors: []))
        #expect(!behind.isDerived(atLogRevision: 8))
        #expect(behind.derived.count == entries.count)

        // A color changed: the resolved tints are stale.
        let recolored = JournalModel()
        recolored.readSurroundings = { fixed }
        let color = SubstanceColor(substance: substanceName, tint: P3Color(red: 0.2, green: 0.4, blue: 0.6), usesDefault: false)
        #expect(!recolored.takeOver(in: context, revision: 7, colors: [color]))
        #expect(!recolored.isDerived(atLogRevision: 7))

        // Another store's Journal finds nothing.
        let other = try makeContext()
        let elsewhere = JournalModel()
        elsewhere.readSurroundings = { fixed }
        #expect(!elsewhere.takeOver(in: other, revision: 7, colors: []))
        #expect(elsewhere.derived.isEmpty)

        // The journal was deleted.
        JournalModel.dropHandover()
        let afterDeletion = JournalModel()
        afterDeletion.readSurroundings = { fixed }
        #expect(!afterDeletion.takeOver(in: context, revision: 7, colors: []))
        #expect(afterDeletion.derived.isEmpty)
    }

    /// What a derive reads beside the dose log and the colors. A suite that
    /// moves one of these while a test here runs resolves every dose again.
    private var sharedInputs: String {
        [
            "\(CustomSubstanceStore.shared.revision)", "\(UserProfileStore.shared.effectiveWeightKg)",
            SubstanceStore.shared.dataSignature, "\(CustomUnitStore.shared.signature)",
        ].joined(separator: "|")
    }

    /// A dose depends on the colors through its own tint: a color given to
    /// another substance resolves nothing again, and a new color for its own
    /// substance resolves it under that color.
    @Test
    func `A recolor resolves again only the doses whose tint moved`() async throws {
        let context = try makeContext()
        let entries = try makeEntries(context)
        let inputs = sharedInputs
        let model = JournalModel()
        await model.rebuildDerived(entries: entries, colors: [])

        var published = 0
        let elsewhere = SubstanceColor(
            substance: "ZZAnotherSubstanceNotInLibrary", tint: P3Color(red: 0.2, green: 0.4, blue: 0.6), usesDefault: false,
        )
        await model.rebuildDerived(entries: entries, colors: [elsewhere]) { published += 1 }
        if sharedInputs == inputs {
            #expect(published == 0)
        }

        published = 0
        let own = SubstanceColor(substance: substanceName, tint: P3Color(red: 0.6, green: 0.2, blue: 0.4), usesDefault: false)
        let tint = own.tint
        await model.rebuildDerived(entries: entries, colors: [elsewhere, own]) { published += 1 }
        #expect(published == 1)
        #expect(entries.allSatisfy { model.derived[$0.persistentModelID]?.marker?.tint == tint })
    }

    /// Surroundings that stay put, for a model whose derives are counted: a
    /// suite beside this one can move the shared stores between two derives.
    private func surroundings(weightKg: Double = 70) -> JournalModel.Surroundings {
        JournalModel.Surroundings(weightKg: weightKg, databaseSignature: "test", region: "US", customUnits: 0)
    }

    /// A dose taken over a while ends at its end time, and one logged without
    /// an amount prints its level: each is resolved again when only that moved.
    @Test
    func `A dose whose end time or level moved is resolved again`() async throws {
        let context = try makeContext()
        let entries = try makeEntries(context)
        let model = JournalModel()
        let fixed = surroundings()
        model.readSurroundings = { fixed }
        await model.rebuildDerived(entries: entries, colors: [])
        #expect(model.lastResolvedCount == entries.count)

        let customs = CustomSubstanceStore.shared.revision
        entries[0].endTime = entries[0].timestamp.addingTimeInterval(1_800)
        await model.rebuildDerived(entries: entries, colors: [])
        if CustomSubstanceStore.shared.revision == customs {
            #expect(model.lastResolvedCount == 1)
        }

        entries[1].isUnknownDose = true
        await model.rebuildDerived(entries: entries, colors: [])
        if CustomSubstanceStore.shared.revision == customs {
            #expect(model.lastResolvedCount == 1)
        }

        entries[1].relativeAmountRaw = 2
        await model.rebuildDerived(entries: entries, colors: [])
        if CustomSubstanceStore.shared.revision == customs {
            #expect(model.lastResolvedCount == 1)
        }

        await model.rebuildDerived(entries: entries, colors: [])
        if CustomSubstanceStore.shared.revision == customs {
            #expect(model.lastResolvedCount == 0)
        }
    }

    /// No fingerprint records the body weight, the database, Library Mode,
    /// the region or the custom units: a derive under others resolves every
    /// dose, with or without a recolor.
    @Test
    func `A derive under other surroundings resolves every dose`() async throws {
        let context = try makeContext()
        let entries = try makeEntries(context)
        let model = JournalModel()
        var current = surroundings()
        model.readSurroundings = { current }
        await model.rebuildDerived(entries: entries, colors: [])

        let customs = CustomSubstanceStore.shared.revision
        await model.rebuildDerived(entries: entries, colors: [])
        if CustomSubstanceStore.shared.revision == customs {
            #expect(model.lastResolvedCount == 0)
        }

        current = surroundings(weightKg: 82)
        await model.rebuildDerived(entries: entries, colors: [])
        #expect(model.lastResolvedCount == entries.count)

        await model.rebuildDerived(entries: entries, colors: [])
        if CustomSubstanceStore.shared.revision == customs {
            #expect(model.lastResolvedCount == 0)
        }
    }

    /// A Journal that took over knows what its states were resolved under:
    /// its first derive resolves the dose that moved and keeps the rest, and
    /// a state resolved under other surroundings is left.
    @Test
    func `A Journal that took over resolves only the dose that moved`() async throws {
        let context = try makeContext()
        let entries = try makeEntries(context)
        var current = surroundings()
        let customs = CustomSubstanceStore.shared.revision
        let first = JournalModel()
        first.readSurroundings = { current }
        await first.rebuildDerived(entries: entries, colors: [])
        first.markDerived(logRevision: 3)
        first.handOver(in: context)
        guard CustomSubstanceStore.shared.revision == customs else { return }

        let next = JournalModel()
        next.readSurroundings = { current }
        #expect(next.takeOver(in: context, revision: 3, colors: []))
        entries[0].amount = 150
        await next.rebuildDerived(entries: entries, colors: [])
        if CustomSubstanceStore.shared.revision == customs {
            #expect(next.lastResolvedCount == 1)
        }

        first.handOver(in: context)
        current = surroundings(weightKg: 82)
        let elsewhere = JournalModel()
        elsewhere.readSurroundings = { current }
        #expect(!elsewhere.takeOver(in: context, revision: 3, colors: []))
        #expect(elsewhere.derived.isEmpty)
        JournalModel.dropHandover()
    }

    /// kageroumado/piru#23: with the day starting at 4 AM, a session begun at
    /// 02:30 goes under the evening before, and an hour of 0 keeps calendar days.
    @Test
    func `Day sections follow the Day Starts At hour`() throws {
        let context = try makeContext()
        let calendar = Calendar.current
        let evening = try #require(calendar.date(from: DateComponents(year: 2_026, month: 3, day: 10, hour: 22)))
        let small = try #require(calendar.date(from: DateComponents(year: 2_026, month: 3, day: 11, hour: 2, minute: 30)))
        // No session assignment: each dose is its own card, starting at its own time.
        for timestamp in [evening, small] {
            context.insert(DoseEntry(substance: substanceName, amount: 100, timestamp: timestamp))
        }
        try context.save()
        let entries = try context.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))

        let model = JournalModel()
        model.refreshColorMap([])
        let regroup = { (hour: Int) in
            model.rebuildGroups(
                entries: entries, grouping: .byDay, searchText: "",
                filterTags: [], filterCategories: [], filterRoutes: [],
                stackRedoses: true, revision: 0, dayBoundaryHour: hour,
            )
        }

        regroup(4)
        #expect(model.sessionDays.map(\.date) == [calendar.startOfDay(for: evening)])
        #expect(model.sessionDays.first?.sessions.count == 2)

        regroup(0)
        #expect(model.sessionDays.map(\.date) == [calendar.startOfDay(for: small), calendar.startOfDay(for: evening)])
    }

    /// Settings ▸ Journal ▸ Hidden Classes: a hidden class drops out of the
    /// list and the facet menu. The test substance is unknown to the library,
    /// so it resolves to `.other`, which the meds switch covers.
    @Test
    func `A hidden class leaves the list and the category facet`() async throws {
        let context = try makeContext()
        let entries = try makeEntries(context)
        let model = JournalModel()
        model.refreshColorMap([])
        await model.rebuildDerived(entries: entries, colors: [])
        let regroup = { (hidden: Set<SubstanceCategory>) in
            model.setHiddenCategories(hidden, entries: entries)
            model.rebuildGroups(
                entries: entries, grouping: .byDay, searchText: "",
                filterTags: [], filterCategories: [], filterRoutes: [],
                hiddenCategories: model.hiddenCategories,
                stackRedoses: true, revision: 0,
            )
        }

        regroup(JournalVisibility.hiddenCategories(supplements: true, meds: false))
        #expect(model.filtered.count == entries.count)
        #expect(model.categories == [.other])

        regroup(JournalVisibility.hiddenCategories(supplements: false, meds: true))
        #expect(model.filtered.isEmpty)
        #expect(model.sessionDays.isEmpty)
        #expect(model.categories.isEmpty)
        #expect(!model.filters.hasActiveFilters)
    }

    /// A Quiet med is grouped under Supplements in My Meds, so the Supplements
    /// switch hides the doses logged from one even though their class (`.other`
    /// here) is not a supplement.
    @Test
    func `The Supplements switch also hides a Quiet med`() async throws {
        let hidden = JournalVisibility.hiddenCategories(supplements: true, meds: false)
        let hide = { (model: JournalModel, entries: [DoseEntry]) in
            model.setHiddenCategories(hidden, entries: entries)
            model.rebuildGroups(
                entries: entries, grouping: .byDay, searchText: "",
                filterTags: [], filterCategories: [], filterRoutes: [],
                hiddenCategories: model.hiddenCategories,
                stackRedoses: true, revision: 0,
            )
        }

        let context = try makeContext()
        let entries = try makeEntries(context)
        let model = JournalModel()
        model.refreshColorMap([])
        await model.rebuildDerived(entries: entries, colors: [])

        entries[0].isBackgroundMed = true
        hide(model, entries)
        #expect(model.filtered.count == entries.count - 1)
        #expect(!model.filtered.contains { $0.isBackgroundMed })
        #expect(model.categories == [.other])
        #expect(JournalVisibility.visible(entries, hiding: hidden).count == entries.count - 1)
        #expect(JournalVisibility.visible(entries, hiding: []).count == entries.count)

        // With every dose Quiet nothing is left for the facet menu to list, and
        // a category selected before it went must not stay selected.
        let quiet = JournalModel()
        quiet.refreshColorMap([])
        await quiet.rebuildDerived(entries: entries, colors: [])
        entries.forEach { $0.isBackgroundMed = true }
        quiet.filters.categories = [.other]
        hide(quiet, entries)
        #expect(quiet.filtered.isEmpty)
        #expect(quiet.categories.isEmpty)
        #expect(quiet.filters.categories.isEmpty)
        #expect(!quiet.filters.hasActiveFilters)
    }

    /// Insights ▸ Usage, and its card on the Insights tab, count no supplement
    /// (a Quiet med's dose among them) and, with Hide Meds on, no med class;
    /// the switch recomputes both, and Usage still lists every substance.
    @Test
    func `Usage and its Insights card leave out supplements and hidden meds`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try makeContext()
        let entries = try makeEntries(context)
        // The journal opens with a Quiet med's dose ten days back.
        entries[1].isBackgroundMed = true
        entries[1].timestamp = .now.addingTimeInterval(-10 * 86_400)
        let medsShown = JournalVisibility.leftOutOfUsage(hidingMeds: false)
        let medsHidden = JournalVisibility.leftOutOfUsage(hidingMeds: true)
        let supplement = try #require(SubstanceCategory.allCases.firstIndex(of: .supplement))

        let usage = UsageAnalyticsModel()
        await usage.refresh(entries: entries, colors: [], range: .opening, leavingOut: medsShown)
        #expect(usage.result?.entryCount == entries.count - 1)
        #expect(usage.result?.leftOutCategories.map(\.categoryIndex) == [supplement])
        let screenRate = try #require(usage.result?.overview.averagePerDay)
        await usage.refresh(entries: entries, colors: [], range: .opening, leavingOut: medsHidden)
        #expect(usage.result?.entryCount == 0)
        #expect(usage.result?.leftOutCategories.map(\.count).reduce(0, +) == entries.count)
        #expect(usage.allSubstances.count == 1)

        let insights = InsightsModel()
        await insights.recompute(entries: entries, dailyItems: [], substanceColors: [], leavingOut: medsShown)
        #expect(insights.usage?.entryCount == entries.count - 1)
        // Both rates are per day of the journal, not per day since the first counted dose.
        let cardRate = try #require(insights.usage?.averagePerDay)
        #expect(abs(cardRate - screenRate) < 0.01)
        await insights.recompute(entries: entries, dailyItems: [], substanceColors: [], leavingOut: medsHidden)
        #expect(insights.usage?.entryCount == 0)
    }

    /// A Dexamfetamine dose is stored as Amphetamine with isomer D, so search
    /// has to match the title the journal prints, not only the stored name.
    @Test
    func `Search finds a dose by the title it shows`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try makeContext()
        context.insert(DoseEntry(substance: "Amphetamine", amount: 10, isomer: "D", timestamp: .now.addingTimeInterval(-3600)))
        context.insert(DoseEntry(substance: substanceName, amount: 100, timestamp: .now.addingTimeInterval(-60)))
        try context.save()
        let entries = try context.fetch(
            FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]),
        )
        let dex = try #require(entries.first { $0.substance == "Amphetamine" })
        let title = DoseTitle.resolve(for: dex)
        try #require(!dex.substance.localizedCaseInsensitiveContains(title), "the isomer must compose its own title")

        let model = JournalModel()
        model.refreshColorMap([])
        await model.rebuildDerived(entries: entries, colors: [])
        model.rebuildGroups(
            entries: entries, grouping: .timeline, searchText: title,
            filterTags: [], filterCategories: [], filterRoutes: [],
            stackRedoses: true, revision: 0,
        )
        #expect(model.filtered.map(\.id) == [dex.id])
    }

    @Test
    func `Each Hidden Classes switch covers its Library families`() {
        #expect(JournalVisibility.hiddenCategories(supplements: false, meds: false).isEmpty)
        #expect(JournalVisibility.hiddenCategories(supplements: true, meds: false) == [.supplement])
        let meds = JournalVisibility.hiddenCategories(supplements: false, meds: true)
        #expect(meds.isSuperset(of: [.peptide, .antidepressant, .nootropic, .analgesic, .anticonvulsant, .other]))
        #expect(meds.isDisjoint(with: [.supplement, .stimulant, .psychedelic, .opioid, .benzodiazepine, .cannabinoid]))
    }

    // MARK: - Per-substance filter (F011)

    @Test
    func `Per-substance filter narrows entries, sessions, and grouped buckets and clears cleanly`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try makeContext()
        let base = Date.now.addingTimeInterval(-20 * 3_600)
        // Session 1: Caffeine + Amphetamine. Session 2 (12 h later): Alcohol only.
        context.insert(DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", timestamp: base))
        context.insert(DoseEntry(substance: "Amphetamine", amount: 15, unit: "mg", timestamp: base.addingTimeInterval(600)))
        context.insert(DoseEntry(substance: "Alcohol", amount: 14, unit: "g", timestamp: base.addingTimeInterval(12 * 3_600)))
        try context.save()
        SessionService.assignUnassignedDoses(in: context)
        try context.save()
        let entries = try context.fetch(
            FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]),
        )

        let filters = JournalFilters()
        let model = JournalModel(filters: filters)
        model.refreshColorMap([])
        await model.rebuildDerived(entries: entries, colors: [])

        #expect(Set(model.substances.map(\.name)) == ["Alcohol", "Amphetamine", "Caffeine"])
        #expect(!filters.hasActiveFilters)

        let sigBefore = filters.signature
        filters.substances = ["Amphetamine"]
        #expect(filters.hasActiveFilters)
        #expect(filters.signature != sigBefore)

        model.regroup(
            entries: entries, grouping: .byDay, groupKey: .substance, searchText: "",
            stackRedoses: true, revision: 1, dayBoundaryHour: 4,
        )
        // Only the session holding Amphetamine remains, containing only its Amphetamine dose.
        let cards = model.sessionDays.flatMap(\.sessions)
        #expect(cards.count == 1)
        #expect(cards.first?.entries.map(\.substance) == ["Amphetamine"])
        #expect(model.filtered.map(\.substance) == ["Amphetamine"])

        // OR within substances: picking both Amphetamine and Alcohol brings back both sessions.
        filters.substances = ["Amphetamine", "Alcohol"]
        model.regroup(
            entries: entries, grouping: .byDay, groupKey: .substance, searchText: "",
            stackRedoses: true, revision: 1, dayBoundaryHour: 4,
        )
        #expect(model.sessionDays.flatMap(\.sessions).count == 2)
        #expect(Set(model.filtered.map(\.substance)) == ["Amphetamine", "Alcohol"])

        // AND across facets: combining with category .depressant leaves only Alcohol.
        filters.categories = [.depressant]
        model.regroup(
            entries: entries, grouping: .grouped, groupKey: .substance, searchText: "",
            stackRedoses: true, revision: 1, dayBoundaryHour: 4,
        )
        #expect(model.substanceGroups.map(\.name) == ["Alcohol"])

        // Clearing filters restores all 3 entries.
        filters.clear()
        #expect(!filters.hasActiveFilters)
        #expect(filters.substances.isEmpty)
        model.regroup(
            entries: entries, grouping: .timeline, groupKey: .substance, searchText: "",
            stackRedoses: true, revision: 1, dayBoundaryHour: 4,
        )
        #expect(model.filtered.count == 3)
    }

    @Test
    func `Per-substance filter merges aliases to canonical title and keeps distinct isomer forms separate`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try makeContext()
        let now = Date.now
        context.insert(DoseEntry(substance: "Alcohol", amount: 14, unit: "g", timestamp: now.addingTimeInterval(-3_600)))
        context.insert(DoseEntry(substance: "Ethanol", amount: 14, unit: "g", timestamp: now.addingTimeInterval(-3_000)))
        context.insert(DoseEntry(substance: "Amphetamine", amount: 15, unit: "mg", timestamp: now.addingTimeInterval(-1_800)))
        context.insert(DoseEntry(substance: "Amphetamine", amount: 10, unit: "mg", isomer: "D", timestamp: now.addingTimeInterval(-600)))
        try context.save()
        let entries = try context.fetch(
            FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]),
        )
        let dex = try #require(entries.first { $0.isomer == "D" })
        let dexTitle = DoseTitle.resolve(for: dex)

        let fixed = surroundings()
        let customs = CustomSubstanceStore.shared.revision
        let model = JournalModel()
        model.readSurroundings = { fixed }
        model.refreshColorMap([])
        await model.rebuildDerived(entries: entries, colors: [])

        // Alcohol + Ethanol collapse to one row; Amphetamine + Dexamfetamine stay distinct.
        let names = model.substances.map(\.name)
        #expect(names.filter { $0 == "Alcohol" }.count == 1)
        #expect(names.contains("Amphetamine"))
        #expect(names.contains(dexTitle))

        model.filters.substances = ["Alcohol"]
        model.regroup(
            entries: entries, grouping: .timeline, groupKey: .substance, searchText: "",
            stackRedoses: true, revision: 1, dayBoundaryHour: 4,
        )
        #expect(model.filtered.count == 2)

        model.filters.substances = ["Amphetamine"]
        model.regroup(
            entries: entries, grouping: .timeline, groupKey: .substance, searchText: "",
            stackRedoses: true, revision: 1, dayBoundaryHour: 4,
        )
        #expect(model.filtered.count == 1)
        #expect(model.filtered.first?.isomer == nil)

        // Handover preserves substances for the pushed Timeline screen.
        model.markDerived(logRevision: 9)
        model.handOver(in: context)
        let pushed = JournalModel()
        pushed.readSurroundings = { fixed }
        if CustomSubstanceStore.shared.revision == customs {
            #expect(pushed.takeOver(in: context, revision: 9, colors: []))
            #expect(pushed.substances == model.substances)
        }
        JournalModel.dropHandover()
    }

    @Test
    func `Hiding a class drops its substances from the active substance filter`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try makeContext()
        let entries = try makeEntries(context)
        let model = JournalModel()
        model.refreshColorMap([])
        await model.rebuildDerived(entries: entries, colors: [])

        model.filters.substances = [substanceName]
        model.setHiddenCategories(JournalVisibility.hiddenCategories(supplements: false, meds: true), entries: entries)
        #expect(model.substances.isEmpty)
        #expect(model.filters.substances.isEmpty)
        #expect(!model.filters.hasActiveFilters)
    }

    /// What a derive reads off each dose, in a form two derives compare by.
    private func readout(_ model: JournalModel, _ entries: [DoseEntry]) -> [String] {
        entries.map { entry in
            let derived = model.derived[entry.persistentModelID]
            return "\(derived?.title ?? "-")|\(derived?.category.rawValue ?? "-")|\(String(describing: derived?.state))|\(String(describing: derived?.marker))"
        }
    }

    /// Told which doses the commits since its last derive touched, a derive
    /// reads only those, and answers as a derive that read every dose.
    @Test
    func `A derive told which doses moved answers as one that read them all`() async throws {
        let context = try makeContext()
        let base = Date.now.addingTimeInterval(-6 * 3_600)
        for index in 0 ..< 12 {
            context.insert(DoseEntry(substance: substanceName, amount: 100, timestamp: base.addingTimeInterval(Double(index) * 1_200)))
        }
        try context.save()
        var entries = try context.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))
        let fixed = surroundings()
        let model = JournalModel()
        model.readSurroundings = { fixed }
        var touched: Set<PersistentIdentifier> = []
        var readFrom: [Int] = []
        model.readTouchedDoses = { revision in
            readFrom.append(revision)
            return touched
        }
        await model.rebuildDerived(entries: entries, colors: [], logRevision: 1)
        #expect(readFrom.isEmpty)

        let customs = CustomSubstanceStore.shared.revision
        entries[2].amount = 250
        entries[5].timestamp = entries[5].timestamp.addingTimeInterval(-600)
        let added = DoseEntry(substance: substanceName, amount: 50, timestamp: Date.now.addingTimeInterval(-300))
        context.insert(added)
        try context.save()
        touched = [entries[2].persistentModelID, entries[5].persistentModelID, added.persistentModelID]
        entries = try context.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))
        await model.rebuildDerived(entries: entries, colors: [], logRevision: 2)
        #expect(readFrom == [1])
        if CustomSubstanceStore.shared.revision == customs {
            #expect(model.lastResolvedCount == 3)
        }

        let fresh = JournalModel()
        fresh.readSurroundings = { fixed }
        await fresh.rebuildDerived(entries: entries, colors: [])
        #expect(readout(model, entries) == readout(fresh, entries))
    }
}
