import SwiftData
import SwiftUI

/// Resolves a `PushRoute` to its destination view. Apply once per
/// `NavigationStack` so the entire app's push routes are registered in
/// one place.
///
/// ```swift
/// NavigationStack(path: navigator.pathBinding(for: .journal)) {
///     JournalRoot()
/// }
/// .withAppDestinations()
/// ```
struct AppDestinationsModifier: ViewModifier {
    @Environment(\.opensRecordsBesideList) private var opensRecordsBesideList

    func body(content: Content) -> some View {
        content
        #if os(iOS)
            // Inside the stack, under its navigation bar: one outside it covers the bar.
            .modifier(DemoJournalBarInset())
        #endif
            .navigationDestination(for: PushRoute.self) { route in
                // Passed on by hand: a collapsed split hosts a pushed list level outside the
                // list's environment, and there a row pushes its record in the list column
                // first, so the record opens, closes and opens again.
                PushRouteView(route: route)
                    .environment(\.opensRecordsBesideList, opensRecordsBesideList)
                #if os(iOS)
                    .modifier(DemoJournalBarInset())
                #endif
            }
    }
}

extension View {
    /// Register the navigator's `PushRoute` destinations on this stack.
    func withAppDestinations() -> some View {
        modifier(AppDestinationsModifier())
    }
}

/// Render a `PushRoute` as its underlying screen.
///
/// Identifier-based routes (entries, substances) look up the underlying
/// model on render — this is what makes routes a pure value type
/// (Codable, Hashable) without holding a SwiftData object reference.
///
/// Also the root of a pinned tab (`PinnedTabRoot`), so a screen looks the same
/// whether it was pushed or pinned.
struct PushRouteView: View {
    let route: PushRoute

    @Environment(\.modelContext) private var modelContext

    var body: some View {
        switch route {
        case let .session(id):
            if let session = lookupSession(id: id) {
                SessionDetailView(session: session)
            }

        case let .entry(timestamp, id):
            // Look up the entry by its stable id, falling back to the ±2s
            // timestamp window for id-less routes (pre-V4 payloads, Live
            // Activity links). If the entry has been deleted since the route
            // was pushed, render nothing — the stack will typically pop the
            // dead route on next interaction.
            if let entry = lookupEntry(id: id, near: timestamp) {
                EntryDetailView(entry: entry)
            }

        case .comedownGuide:
            ComedownGuideView()

        case .timeline:
            UnifiedTimelineView()
                .navigationTitle("Timeline")
                .inlineNavigationTitle()

        case let .substance(name, brand):
            // Push a **lightweight shell** (the warm batch projection's hot
            // fields) so the detail header + dose card render instantly off the
            // push; `SubstanceDetailView` then resolves the heavy detail-only
            // fields — mechanism, chemistry identifiers, molar mass, peptide
            // profile, per-route protocol dosing — in a `.task` off the push.
            //
            // The shell is only available once the batch cache is warm (the
            // common case after browsing); otherwise fall back to the full
            // resolve, which also gates the not-found state. If a *stored* name
            // does not resolve to a canonical substance (renamed, merged or
            // split into specific salts since it was saved), show an explicit
            // not-found state rather than a blank screen. Alias
            // fallback is deliberately avoided: some aliases are polluted
            // ("magnesium" → Salicylic acid), so it would mis-resolve.
            if let shell = SubstanceLibrary.shell(name) {
                SubstanceDetailView(substance: shell, brand: brand)
            } else if let substance = SubstanceLibrary.resolveFull(name) {
                SubstanceDetailView(substance: substance, brand: brand)
            } else {
                ContentUnavailableView(
                    "Substance Not Found",
                    systemImage: "questionmark.circle",
                    description: Text("“\(name)” isn’t in the library anymore. It may have been renamed or merged."),
                )
            }

        case .library:
            LibraryBrowseView()
                .navigationTitle("Library")
                .inlineNavigationTitle()

        case let .libraryCategory(category):
            SubstanceCategoryListView(title: category.browseTitle, category: category)

        case let .libraryMedicalCategory(medicalCategory):
            SubstanceCategoryListView(
                title: LibraryFamily.medicalCategoryTitle(medicalCategory),
                medicalCategory: medicalCategory,
            )

        case let .libraryTag(tag):
            SubstanceCategoryListView(title: LibraryFamily.tagTitle(tag), tag: tag)

        case .libraryFavorites:
            SubstanceCategoryListView(title: "Favorites", category: nil)

        // Custom substances and units are the person's own library, whichever journal shows.
        case .libraryCustom:
            if DemoJournal.shared.isShowing {
                DemoJournalOnlyNotice()
            } else {
                CustomSubstancesListView()
                    .ownRecordsOnly()
            }

        case .libraryUnits:
            if DemoJournal.shared.isShowing {
                DemoJournalOnlyNotice()
            } else {
                CustomUnitsView()
                    .ownRecordsOnly()
            }

        case .libraryColors:
            SubstanceColorsListView()
                .ownRecordsOnly()

        case let .tool(tool):
            toolView(for: tool)
                .navigationTitle(Text(tool.name))
                .inlineNavigationTitle()

        case .dataStorage:
            // Export, import, backups and Delete Everything act on the person's own journal.
            if DemoJournal.shared.isShowing {
                DemoJournalOnlyNotice()
            } else {
                DataStorageView()
                    .ownRecordsOnly()
            }

        case .wardrobe:
            WardrobeView()

        case .diary:
            DiaryView()
                .ownRecordsOnly()

        case .diaryReview:
            DiaryReviewView()
                .ownRecordsOnly()

        case .appointment:
            AppointmentView()
                .ownRecordsOnly()

        case .focus:
            FocusView()

        case let .drugClass(slug):
            DrugClassDetailView(slug: slug)

        case let .drugClassGroup(category):
            DrugClassGroupView(category: category)

        case let .insight(insight):
            insightView(for: insight)
                .inlineNavigationTitle()

        case let .insightGroup(group):
            insightGroupView(for: group)
                .navigationTitle(group.title)
                .inlineNavigationTitle()

        case .myMeds:
            MyMedsHubView()
                .ownRecordsOnly()

        case let .medDetail(identityKey, sortOrder):
            MedDetailRoute(identityKey: identityKey, sortOrder: sortOrder)

        case let .substanceData(name, section):
            SubstanceDataPageView(name: name, section: section)

        case let .inventoryItem(id):
            // A deleted item renders nothing; the stack pops the dead route on
            // next interaction.
            if let item = lookupInventoryItem(id: id) {
                // A shared-in item reads and writes its owner's store.
                InventoryItemDetailView(item: item)
                    .environment(\.modelContext, item.modelContext ?? modelContext)
            }
        }
    }

    @ViewBuilder
    private func insightView(for insight: Insight) -> some View {
        switch insight {
        case .adherence: AdherenceView().navigationTitle("Adherence")
        case .usage: UsageStatsView().navigationTitle("Usage")
        case .effectInsights: EffectInsightsView().navigationTitle("7-Day Effects")
        case .tolerance: ToleranceToolView().navigationTitle("Modeled Tolerance")
        case .inSystem: InYourBodyView().navigationTitle("In Your Body")
        case .bodyLoad: InYourBodyView().navigationTitle("In Your Body")
        case .receptorLoad: ReceptorLoadView().navigationTitle("Receptor Load")
        case .steadyStateProjection: InYourBodyView().navigationTitle("In Your Body")
        case .hormoneLevels: HormoneLevelsView().navigationTitle("Hormone Levels")
        case .patterns: PatternsView().navigationTitle("Patterns")
        case .feltPatterns: FeltPatternsView().navigationTitle("Did it work?")
        case .reports: ReportsView().navigationTitle("Reports")
        }
    }

    @ViewBuilder
    private func insightGroupView(for group: InsightGroup) -> some View {
        switch group {
        case .inYourBody: InYourBodyView()
        case .toleranceReceptors: InsightGroupView(group: group)
        }
    }

    @ViewBuilder
    private func toolView(for tool: Tool) -> some View {
        switch tool {
        case .interactions: InteractionCheckerView()
        case .calculator: HalfLifeCalculatorView()
        case .volumetric: SolutionMathView()
        case .recovery: ComedownGuideView()
        case .pharma: PharmaTableView()
        case .receptorSearch: ReceptorSearchView()
        case .ceiling: CeilingEffectToolView()
        case .benzoEquivalence: DiazepamReferenceView()
        case .opioidEquivalence: OpioidReferenceView()
        case .toleranceInfo: ToleranceExplainerView()
        case .inventory: InventoryListView().ownRecordsOnly()
        case .steadyState: SteadyStateView()
        case .injectionLevels: InjectionLevelsView()
        case .drugClasses: DrugClassListView()
        case .effects: EffectGlossaryView()
        case .identify: IdentifyBoxView()
        case .medicationAbroad: MedicationAbroadView()
        }
    }

    /// `identityKey` is computed (not a stored attribute), so this filters in
    /// memory — the meds list is small by construction. `sortOrder`
    /// disambiguates same-identity schedules; identity-only is the fallback
    /// when a reorder happened between push and render.
    private func lookupInventoryItem(id: UUID) -> InventoryItem? {
        SharedInventory.shared.item(id: id, in: modelContext)
    }

    private func lookupSession(id: UUID) -> Session? {
        var descriptor = FetchDescriptor<Session>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    private func lookupEntry(id: UUID?, near timestamp: Date) -> DoseEntry? {
        DoseEntry.resolveForRoute(id: id, near: timestamp, in: modelContext)
    }
}

extension DoseEntry {
    /// Resolve an entry for a navigation route by its stable `id` first; for
    /// id-less routes (pre-V4 payloads, the Live Activity's timestamp-only deep
    /// links) — or if the id no longer matches (store replaced by a restore) —
    /// fall back to the legacy ±2 s timestamp window. The one resolver behind
    /// both push destinations and sheet routes, so the two cannot drift.
    static func resolveForRoute(id: UUID?, near timestamp: Date, in modelContext: ModelContext) -> DoseEntry? {
        if let id {
            var descriptor = FetchDescriptor<DoseEntry>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            if let entry = try? modelContext.fetch(descriptor).first {
                return entry
            }
        }
        let lower = timestamp.addingTimeInterval(-2)
        let upper = timestamp.addingTimeInterval(2)
        var descriptor = FetchDescriptor<DoseEntry>(
            predicate: #Predicate { $0.timestamp >= lower && $0.timestamp <= upper },
        )
        descriptor.sortBy = [SortDescriptor(\.timestamp)]
        return try? modelContext.fetch(descriptor).first
    }
}
