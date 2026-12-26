import SwiftData
import SwiftUI

/// A tool surfaced in the Tools tab hub. Each value is pushed as a full-screen
/// destination via `PushRoute.tool`. Kept `nonisolated`/`Codable` so it can ride
/// inside `PushRoute` (state restoration + potential deep links).
nonisolated enum Tool: String, Hashable, Codable, CaseIterable, Identifiable {
    case interactions
    case calculator
    case volumetric
    case recovery
    case pharma
    /// Substances by receptor target and binding strength, each hit with its source.
    case receptorSearch
    case ceiling
    case benzoEquivalence
    case opioidEquivalence
    case toleranceInfo
    case inventory
    case steadyState
    case injectionLevels
    case drugClasses
    /// Every subjective effect a note can name, grouped by rollup and defined.
    case effects
    /// The box scanner as a reference: point the camera at any medication box
    /// and open what the library knows about what is inside.
    case identify
    /// Look up local brand names and dispensing status (Rx/OTC/POM/P/GSL) for
    /// a medication in another country.
    case medicationAbroad

    var id: String {
        rawValue
    }

    /// Row label and pushed-screen title.
    var name: LocalizedStringResource {
        switch self {
        case .interactions: "Interactions"
        case .calculator: "Half-Life Calculator"
        case .volumetric: "Solution Calculator"
        case .recovery: "Recovery Guide"
        case .pharma: "Pharmacology Table"
        case .receptorSearch: "Receptor Search"
        case .ceiling: "Ceiling Effect"
        case .benzoEquivalence: "Diazepam Equivalence"
        case .opioidEquivalence: "Opioid Equivalence"
        case .toleranceInfo: "How Modeled Tolerance Works"
        case .inventory: "Inventory"
        case .steadyState: "Steady State"
        case .injectionLevels: "Injection Levels"
        case .drugClasses: "Drug Classes"
        case .effects: "Effect Glossary"
        case .identify: "Scan Package"
        case .medicationAbroad: "Medication Abroad"
        }
    }

    /// One-line description shown under the name in the hub list.
    var subtitle: LocalizedStringResource {
        switch self {
        case .interactions: "Known risks for any combination"
        case .calculator: "Estimate active levels over time"
        case .volumetric: "Concentration and solvent volume for a solution"
        case .recovery: "Comedown and aftercare tips"
        case .pharma: "Browse pharmacokinetics for every substance"
        case .receptorSearch: "Substances by target and binding strength"
        case .ceiling: "When dose and exposure aren't proportional"
        case .benzoEquivalence: "Published benzodiazepine equivalence table"
        case .opioidEquivalence: "Published oral MME reference factors"
        case .toleranceInfo: "Why effects fade and how receptors recover"
        case .inventory: "Track how much you have on hand"
        case .steadyState: "Where a repeated dose settles, and when"
        case .injectionLevels: "Project hormone levels from injectable esters"
        case .drugClasses: "What substances in each class share"
        case .effects: "What each effect means, grouped by kind"
        case .identify: "Scan a medication label to look up the substance"
        case .medicationAbroad: "Find local brand names and Rx/OTC status abroad"
        }
    }

    var icon: String {
        switch self {
        case .interactions: "exclamationmark.triangle"
        case .calculator: "hourglass"
        case .volumetric: "drop"
        case .recovery: "heart.text.square"
        case .pharma: "pills"
        case .receptorSearch: "scope"
        case .ceiling: "chart.line.uptrend.xyaxis"
        case .benzoEquivalence: "moon.fill"
        case .opioidEquivalence: "cross.case"
        case .toleranceInfo: "chart.line.downtrend.xyaxis"
        case .inventory: "shippingbox"
        case .steadyState: "chart.line.flattrend.xyaxis"
        case .injectionLevels: "syringe"
        case .drugClasses: "square.stack.3d.up"
        case .effects: "text.book.closed"
        case .identify: "barcode.viewfinder"
        case .medicationAbroad: "globe"
        }
    }
}

/// The Tools tab root: a hub of tools, each pushing a full-screen view.
///
/// Rich cards with preview state (Inventory, My Meds) and safety-relevant
/// summaries (Interactions) render full-width. Simpler tools sit in a
/// two-column grid to reduce vertical scroll.
struct ToolsView: View {
    /// Tools rendered as half-width compact cards, in order (left-to-right,
    /// top-to-bottom). Education sub-tools, Inventory, My Meds, Interactions,
    /// and Devices & Backup have their own full-width cards above the grid.
    private let compactTools: [Tool] = [
        .identify, .medicationAbroad,
        .calculator, .steadyState,
        .injectionLevels, .pharma,
        .receptorSearch, .benzoEquivalence,
        .opioidEquivalence, .volumetric,
    ]

    private let gridColumns = [
        GridItem(.flexible(), spacing: Spacing.xl),
        GridItem(.flexible(), spacing: Spacing.xl),
    ]

    var body: some View {
        let tabs = TabLayoutStore.shared.layout.tabs
        ScrollView {
            VStack(spacing: 14) {
                if !tabs.contains(.library) {
                    ToolsLibraryCard()
                }
                MyMedsToolCard()
                    .rebuildsEachJournalDay()
                    .accessibilityIdentifier("tools.myMeds")
                InventorySummaryCard()
                    .accessibilityIdentifier("tools.inventory")
                InteractionsSummaryCard()
                    .accessibilityIdentifier("tools.interactions")
                SkinsToolCard()
                #if !os(Android)
                    if !tabs.contains(.pinned(.diary)) {
                        DiaryToolCard()
                            .accessibilityIdentifier("tools.diary")
                    }
                #endif
                DataBackupToolCard()
                    .accessibilityIdentifier("tools.backup")
                EducationCard()
                    .accessibilityIdentifier("tools.education")

                LazyVGrid(columns: gridColumns, spacing: Spacing.xl) {
                    ForEach(compactTools) { tool in
                        CompactRouteCard(
                            icon: tool.icon,
                            title: Text(tool.name),
                            subtitle: Text(tool.subtitle),
                            route: .tool(tool),
                        )
                        .accessibilityIdentifier("tools.\(tool.rawValue)")
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, Spacing.xs)
            .padding(.bottom, 80)
        }
        .skinBackdrop()
        .appNavigationBar("Tools")
    }
}

/// The Library in Tools while it has no tab: a strip of classes respecting
/// the active ``LibraryMode`` (clinical WHO ATC classes in Medical mode,
/// full effect families in Full mode).
struct ToolsLibraryCard: View {
    @State private var profileStore = UserProfileStore.shared
    @State private var classes: [ToolsLibraryClass] = []

    private enum Metrics {
        static let tileWidth: CGFloat = 148
        /// ``ClassLabel``'s height inside the tile's padding, held before the classes load.
        static let tileHeight: CGFloat = 106
        static let tileCornerRadius: CGFloat = 18
        static let tilePadding: CGFloat = 14
        static let moleculeSide: CGFloat = 104
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            RouteLink(.library) {
                GlanceCardHeader(icon: TabID.library.systemImage, title: Text("Library")) { GlanceCardChevron() }
                    .padding(.horizontal, Spacing.xxl)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tools.library")

            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Spacing.lg) {
                    ForEach(classes) { item in
                        RouteLink(item.route) { tile(item) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("tools.library.\(item.id)")
                    }
                }
                .padding(.horizontal, Spacing.xxl)
                .frame(minHeight: Metrics.tileHeight)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.vertical, Spacing.xxl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
        .skinFrameCorners()
        .task(id: profileStore.libraryMode) {
            // `browsable(for:)` reads the whole catalog, so it waits for the warmed cache.
            await SubstanceStore.shared.ensureAllLoaded()
            classes = ToolsLibraryClass.classes(for: profileStore.libraryMode)
        }
    }

    private func tile(_ item: ToolsLibraryClass) -> some View {
        FamilyGradientCard(color: item.color, cornerRadius: Metrics.tileCornerRadius, padding: Metrics.tilePadding) {
            if let molecule = item.molecule {
                MoleculeView(key: molecule)
                    .frame(width: Metrics.moleculeSide, height: Metrics.moleculeSide)
                    .opacity(Theme.Opacity.dimmed)
                    .offset(x: 14, y: -10)
            }
        } content: {
            ClassLabel(icon: item.icon, title: item.title)
                .minimumScaleFactor(0.75)
        }
        .frame(width: Metrics.tileWidth)
    }
}

/// One list the Tools ▸ Library strip opens: a single family, or a class inside an umbrella family.
struct ToolsLibraryClass: Identifiable {
    let id: String
    let title: LocalizedStringResource
    let icon: String
    let color: Color
    var molecule: String?
    let route: PushRoute

    static func classes(for mode: LibraryMode) -> [ToolsLibraryClass] {
        LibraryFamily.browsable(for: mode).flatMap(all(in:))
    }

    static func all(in family: LibraryFamily) -> [ToolsLibraryClass] {
        if let route = family.source?.route {
            return [ToolsLibraryClass(
                id: family.id, title: family.title, icon: family.icon, color: family.color,
                molecule: family.molecule, route: route,
            )]
        }
        return family.subclasses.map { sub in
            ToolsLibraryClass(
                id: "\(family.id).\(sub.id)", title: sub.title, icon: sub.icon,
                color: sub.color, route: sub.route,
            )
        }
    }
}

/// Skins, shown rather than named: a strip of the Journal in one skin after
/// another. A miniature opens the picker with the app already wearing it.
private struct SkinsToolCard: View {
    @Environment(\.appNavigator) private var navigator

    private enum Metrics {
        static let previewWidth: CGFloat = 72
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Button {
                navigator.present(.skins)
            } label: {
                GlanceCardHeader(icon: "paintbrush", title: Text("Skins")) { GlanceCardChevron() }
                    .padding(.horizontal, Spacing.xxl)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tools.skins")

            ScrollView(.horizontal) {
                LazyHStack(spacing: Spacing.lg) {
                    ForEach(Skin.showcase) { skin in
                        Button {
                            SkinStore.shared.tryOn(skin)
                            navigator.present(.skins)
                        } label: {
                            SkinPreviewCard(skin: skin, width: Metrics.previewWidth)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("tools.skins.\(skin.rawValue)")
                    }
                }
                .padding(.horizontal, Spacing.xxl)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.vertical, Spacing.xxl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
        .skinFrameCorners()
    }
}

/// Pushes `DataStorageView` — the record's own tool: what is stored on the
/// device, iCloud backup, export and import, recovery snapshots, and the
/// substance database. The same screen stays reachable from Settings.
///
/// The second line says when the last iCloud backup ran, or what the screen
/// holds while automatic backup is off.
private struct DataBackupToolCard: View {
    @State private var lastBackup: Date?

    var body: some View {
        GlanceCard(icon: "laptopcomputer.and.iphone", title: Text("Devices & Backup"), route: .dataStorage) {
            Group {
                if let lastBackup {
                    Text("Backed up to iCloud \(lastBackup.formatted(.relative(presentation: .named)))")
                } else {
                    Text("Storage, exports, and recovery snapshots")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryLabel)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .ownRecordsOnly()
        .task {
            let manager = BackupManager.shared
            lastBackup = manager.autoICloudEnabled ? manager.lastBackupDate : nil
        }
    }
}

private struct MyMedsToolCard: View {
    @Query(sort: \DailyDoseItem.sortOrder) private var items: [DailyDoseItem]
    @Query private var recentOccurrences: [RoutineOccurrence]

    @State private var warmed = false

    init() {
        let yesterdayStart = Self.yesterdayStart
        _recentOccurrences = Query(
            filter: #Predicate<RoutineOccurrence> { $0.dueDay >= yesterdayStart },
        )
    }

    private static var yesterdayStart: Date {
        let calendar = Calendar.current
        let today = calendar.journalDay(for: .now)
        return calendar.date(byAdding: .day, value: -1, to: today) ?? today
    }

    /// The journal day's occurrences, the same day the My Meds card shows.
    private var todayOccurrences: [RoutineOccurrence] {
        let today = Calendar.current.journalDay(for: .now)
        return recentOccurrences.filter { $0.dueDay >= today }
    }

    var body: some View {
        GlanceCard(icon: "pills", title: Text("My Meds"), route: .myMeds) {
            if items.isEmpty {
                Text("Set up your daily medications and supplements")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let slots = MyMedsModel.slots(items: items, occurrences: todayOccurrences)
                if slots.isEmpty {
                    // Nothing on today's schedule (an off day, or only
                    // as-needed meds): the next due day when one is in reach.
                    if let next = nextScheduledDose() {
                        footerLine(systemImage: "calendar", text: Text("Next: \(next)"))
                    } else {
                        footerLine(systemImage: "checkmark.circle", text: Text("Nothing due"))
                    }
                } else {
                    VStack(spacing: 0) {
                        ForEach(slots.prefix(3), id: \.id) { slot in
                            medsRow(slot)
                        }
                        if slots.count > 3 {
                            GlanceMoreRow(count: slots.count - 3)
                                .padding(.top, Spacing.xs)
                        }
                    }

                    // The rows' checks already say what is done today; the
                    // line under them only says what comes next.
                    let nowMinutes = MyMedsCard.MedSlot.nowMinutes
                    let nextSlot = slots.first { slot in
                        guard slot.state == .pending, !slot.isDue(at: nowMinutes), !slot.isWindowMissed(at: nowMinutes) else {
                            return false
                        }
                        return slot.time != nil || slot.windowStartMinutes != nil
                    }
                    if let nextSlot, let time = nextSlot.time ?? nextSlot.windowStartMinutes {
                        footerLine(
                            systemImage: "clock",
                            text: Text("Next: \(displayName(for: nextSlot.med)) at \(ClockTime.text(time))"),
                        )
                    }
                }
            }
        }
        .task {
            await SubstanceStore.shared.ensureAllLoaded()
            warmed = true
        }
        .ownRecordsOnly()
    }

    /// The first scheduled med due after today and its day ("Memantine,
    /// Thursday"), looking as far ahead as the longest cadence repeats.
    /// `nil` when only as-needed meds are set up.
    private func nextScheduledDose() -> String? {
        let calendar = Calendar.current
        let today = calendar.journalDay(for: .now)
        let scheduled = items.filter { !$0.isAsNeeded }
        guard !scheduled.isEmpty else { return nil }
        for offset in 1 ... DoseFrequency.intervalRange.upperBound {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let item = scheduled.first(where: { AdherenceCalculator.isDue($0, on: day) })
            else { continue }
            let dayText = offset < 7
                ? day.formatted(.dateTime.weekday(.wide))
                : day.formatted(.dateTime.month(.abbreviated).day())
            return String(localized: "\(displayName(for: DailyMedSnapshot(item))), \(dayText)")
        }
        return nil
    }

    private func medsRow(_ slot: MyMedsCard.MedSlot) -> some View {
        let nowMinutes = MyMedsCard.MedSlot.nowMinutes
        let trailingTime = slot.hasDailyWindow
            ? slot.windowStatusText(at: nowMinutes)
            : slot.time.map(ClockTime.text)
        return HStack(spacing: Spacing.lg) {
            MedSlotCheck(state: slot.state, due: slot.isDue(at: nowMinutes))
            Text(displayName(for: slot.med))
                .font(.subheadline.weight(slot.taken ? .regular : .medium))
                .foregroundStyle(slot.taken ? Theme.secondaryLabel : .primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: Spacing.xs) {
                Text("\(slot.med.amount.doseFormatted) \(slot.med.unit.unitDisplay(for: slot.med.amount))")
                    .font(.footnote.monospacedDigit())
                if let trailingTime {
                    Text("·")
                    Text(trailingTime)
                        .font(.footnote.monospacedDigit())
                }
            }
            .foregroundStyle(Theme.secondaryLabel)
            .lineLimit(1)
        }
        .padding(.vertical, Spacing.xs)
    }

    /// The quiet line under the rows: the next timed dose, or the next due day
    /// when nothing is due today. The card's header carries its one chevron.
    private func footerLine(systemImage: String, text: Text) -> some View {
        HStack(spacing: Spacing.lg) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.secondaryLabel)
                .frame(width: 18)
                .accessibilityHidden(true)
            text
                .font(.footnote)
                .foregroundStyle(Theme.secondaryLabel)
                .lineLimit(1)
            Spacer(minLength: 4)
        }
        .padding(.vertical, Spacing.sm)
    }

    private func displayName(for item: DailyMedSnapshot) -> String {
        if warmed {
            item.productName ?? CustomSubstanceStore.shared.displayName(for: item.substance)
        } else {
            item.productName ?? item.substance
        }
    }
}
