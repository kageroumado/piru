import Charts
import SwiftData
import SwiftUI

/// The "In Your Body" screen, one scrollable view:
///
/// 1. Body-load chart (historic PK curves per substance)
/// 2. Currently active substance cards (remaining amount + decay bar)
/// 3. Projected steady state for regularly dosed substances
/// 4. Related calculators (half-width compact cards)
struct InYourBodyView: View {
    @Environment(\.modelContext) private var modelContext
    /// Every dose, newest first, current for the dose log's revision
    /// (``DoseLogEntries``), shared with every other screen that reads it.
    private var allEntries: [DoseEntry] {
        DoseLogEntries.shared.entries(in: modelContext)
    }
    @Query private var substanceColors: [SubstanceColor]

    @State private var manager = BodyLevelsManager.shared
    @State private var range: UsageTimeRange = .thirtyDays
    /// Which lanes the chart draws. Held for the session only, like the Usage
    /// screen's substance filter it mirrors.
    @State private var filter = ModeledLevelsFilter()
    @State private var showingSubstanceSheet = false

    @State private var activeSubstances: [ActiveSubstance] = []
    /// Modeled blood alcohol per active alcohol row, keyed by ``ActiveSubstance/id``.
    @State private var bloodAlcohol: [String: BloodAlcoholEstimate] = [:]
    @State private var caffeineBedtime: CaffeineBedtimeEstimate?
    @State private var projections: [SteadyStateProjection] = []
    @State private var expandedSubstance: String?
    @State private var substanceProjections: [String: SteadyStateProjection] = [:]
    @State private var hasInjectableHormone = false

    private let compactColumns = [
        GridItem(.flexible(), spacing: Spacing.xl),
        GridItem(.flexible(), spacing: Spacing.xl),
    ]

    private var refreshToken: Int {
        var hasher = Hasher()
        hasher.combine(DoseLogService.shared.shownRevision)
        hasher.combine(ColorsFingerprint.make(substanceColors))
        hasher.combine(range)
        hasher.combine(UserProfileStore.shared.effectiveWeightKg)
        hasher.combine(UserProfileStore.shared.effectiveBedtimeMinutes)
        return hasher.finalize()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                chartSection
                // Cross-link for the person who thinks of their serum hormone as
                // "what's in me": the same card the Insights landing shows, pushing to
                // the same Hormone Levels detail.
                // Gated on an injectable ester being logged.
                if hasInjectableHormone {
                    HormoneLevelsInsightCard()
                }
                activeSection
                if let caffeineBedtime {
                    let caffeineColor = activeSubstances.first {
                        $0.name.caseInsensitiveCompare("Caffeine") == .orderedSame
                    }?.color ?? SubstancePalette.color(for: "Caffeine", colorMap: substanceColors.colorMap)
                    CaffeineBedtimeLiveCard(estimate: caffeineBedtime, accent: caffeineColor)
                }
                steadyStateSection
                relatedSection
            }
            .padding(.horizontal)
            .padding(.top, Spacing.xs)
            .padding(.bottom, 80)
        }
        .skinBackdrop()
        .toolbar {
            if !allEntries.isEmpty {
                ToolbarItem(placement: .platformTopBarTrailing) { filterMenu }
            }
        }
        .sheet(isPresented: $showingSubstanceSheet) {
            SubstanceFilterSheet(
                substances: filter.substanceRefs(manager.trail?.series ?? []),
                selection: $filter.selectedSubstances,
                defaultSelection: filter.defaultNames(manager.trail?.series ?? []),
            )
        }
        .task(id: refreshToken) {
            await SubstanceStore.shared.ensureAllLoaded()
            hasInjectableHormone = HormoneLevelsLog.hasInjectableHormone(in: allEntries)
            let now = DebugClock.now
            await manager.refresh(entries: allEntries, colors: substanceColors, range: range, now: now)
            let colorMap = substanceColors.colorMap
            refreshActive(colorMap: colorMap)
            filter.setActiveNames(Set(activeSubstances.map(\.name)))
            let allProjections = SteadyStateProjectionBuilder.compute(
                entries: allEntries, colorMap: colorMap, active: activeSubstances, now: now,
            )
            projections = allProjections
            substanceProjections = Dictionary(uniqueKeysWithValues: allProjections.map { ($0.id, $0) })
            if let trail = manager.trail {
                filter.setCategories(Dictionary(
                    trail.series.map { ($0.displayName, SubstanceLibrary.lookup($0.canonicalName)?.category ?? .other) },
                    uniquingKeysWith: { first, _ in first },
                ))
            }
            // Remaining amounts and blood alcohol move with the clock.
            guard DebugClock.override == nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                refreshActive(colorMap: colorMap)
            }
        }
    }

    private func refreshActive(colorMap: [String: Color]) {
        let now = DebugClock.now
        activeSubstances = ActiveSubstanceCalculator.compute(from: allEntries, colorMap: colorMap, now: now)
        bloodAlcohol = activeSubstances.reduce(into: [:]) { result, active in
            result[active.id] = BloodAlcoholEstimate.make(for: active, at: now)
        }
        caffeineBedtime = CaffeineBedtimeEstimate.from(
            entries: allEntries,
            bedtimeMinutes: UserProfileStore.shared.effectiveBedtimeMinutes,
            now: now,
        )
    }

    // MARK: - Toolbar

    /// The Usage screen's filter menu: time range, plus the substance sheet
    /// once more than one substance is modeled.
    private var filterMenu: some View {
        InsightsFilterMenu(
            range: $range,
            selectedCount: filter.selectedSubstances.count,
            offersSubstances: filter.substanceRefs(manager.trail?.series ?? []).count > 1,
            showSubstances: { showingSubstanceSheet = true },
        )
    }

    // MARK: - Chart

    @ViewBuilder
    private var chartSection: some View {
        if allEntries.isEmpty {
            ContentUnavailableView(
                "No Logged Entries",
                systemImage: "waveform.path.ecg",
                description: Text("Add entries to see modeled levels over time."),
            )
            .padding(.top, 40)
        } else if let trail = manager.trail, !trail.isEmpty {
            ModeledLevelsChartCard(trail: trail, range: range, filter: filter)
        } else if manager.trail != nil {
            ContentUnavailableView(
                "Nothing to Model",
                systemImage: "waveform.path.ecg",
                description: Text("None of your logged substances in this range have a modeled elimination curve."),
            )
            .padding(.top, 40)
        } else {
            ProgressView()
                .padding(.top, 60)
        }
    }

    // MARK: - Active substances

    @ViewBuilder
    private var activeSection: some View {
        if !activeSubstances.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                Text("Estimated Active")
                    .sectionHeader()
                    .padding(.leading, Spacing.xs)

                VStack(spacing: Spacing.xl) {
                    ForEach(activeSubstances) { active in
                        activeSubstanceCard(active, bloodAlcohol: bloodAlcohol[active.id])
                    }
                    if bloodAlcohol.values.contains(where: { $0.weight == nil }) {
                        AddWeightLink(drawsChevron: true)
                            .buttonStyle(.plain)
                            .padding()
                            .themeCard()
                    }
                }
            }
        }
    }

    private static let maxDosesShown = 10

    private func activeSubstanceCard(_ active: ActiveSubstance, bloodAlcohol: BloodAlcoholEstimate?) -> some View {
        let isExpanded = expandedSubstance == active.name

        return VStack(spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.3)) {
                    expandedSubstance = isExpanded ? nil : active.name
                }
            } label: {
                HStack(spacing: Spacing.xl) {
                    Circle()
                        .fill(active.color)
                        .frame(width: 10, height: 10)

                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(active.displayName)
                            .sectionLabel()
                            .foregroundStyle(.primary)
                        Text(activeSubtitle(active))
                            .captionSecondary()
                        if let bloodAlcohol {
                            BloodAlcoholCaption(estimate: bloodAlcohol)
                                .captionSecondary()
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: Spacing.xxs) {
                        // Blood alcohol follows the grams, or drops under them
                        // when the line would wrap at the larger text sizes.
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                remainingAmount(active)
                                if let bloodAlcohol { bloodAlcoholFigure(bloodAlcohol) }
                            }
                            VStack(alignment: .trailing, spacing: Spacing.xxs) {
                                remainingAmount(active)
                                if let bloodAlcohol { bloodAlcoholFigure(bloodAlcohol) }
                            }
                        }
                        Text("\(remainingPercent(active))% of \(active.totalDosed.doseFormatted) \(active.unit.unitDisplay(for: active.totalDosed)) left")
                            .font(.caption2)
                            .foregroundStyle(Theme.secondaryLabel)
                    }

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(active.color.opacity(0.15))
                        .frame(height: 4)
                    Capsule()
                        .fill(active.color)
                        .frame(width: geo.size.width * Double(remainingPercent(active)) / 100, height: 4)
                }
            }
            .frame(height: 4)
            .padding(.top, Spacing.lg)

            if active.doses.count > 1 {
                VStack(spacing: Spacing.xs) {
                    ForEach(active.doses.prefix(Self.maxDosesShown)) { d in
                        HStack {
                            Text("\(d.amount.doseFormatted) \(active.unit.unitDisplay(for: d.amount))")
                                .font(.caption2)
                                .foregroundStyle(Theme.secondaryLabel)
                            Spacer()
                            Text(Self.doseTimestampText(d.timestamp))
                                .font(.caption2)
                                .foregroundStyle(Theme.secondaryLabel)
                            if let remaining = d.remaining {
                                Text("\(remaining.doseFormatted) \(active.unit.unitDisplay(for: remaining)) left")
                                    .font(.caption2)
                                    .foregroundStyle(active.color.legibleOpacity(Theme.Opacity.strong))
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if active.doses.count > Self.maxDosesShown {
                        HStack {
                            Text("+\(active.doses.count - Self.maxDosesShown) earlier")
                                .font(.caption2)
                                .foregroundStyle(Theme.secondaryLabel)
                            Spacer()
                        }
                    }
                }
                .padding(.top, Spacing.md)
            }

            if isExpanded {
                SubstanceEliminationCurve(
                    active: active,
                    projection: substanceProjections[active.name.lowercased()],
                    effectState: singleDoseEffectState(for: active),
                )
                .padding(.top, 14)
            }
        }
        .padding()
        .themeCard()
    }

    /// "14.6 g", the amount still in the body.
    private func remainingAmount(_ active: ActiveSubstance) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(active.totalRemaining.doseFormatted)
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .foregroundStyle(active.color)
            Text(active.unit.unitDisplay(for: active.totalRemaining))
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
        }
        .fixedSize()
    }

    /// "(0.31 g/L)", kept on one line.
    private func bloodAlcoholFigure(_ estimate: BloodAlcoholEstimate) -> some View {
        Text(verbatim: "(\(estimate.formattedConcentration))")
            .font(.caption2)
            .foregroundStyle(Theme.secondaryLabel)
            .fixedSize()
    }

    // MARK: - Steady state

    @ViewBuilder
    private var steadyStateSection: some View {
        if !projections.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Text("Projected Steady State")
                    .sectionHeader()
                    .padding(.leading, Spacing.xs)

                Text("Where each regularly dosed substance settles based on your logged schedule")
                    .captionSecondary()

                ForEach(projections) { projection in
                    SteadyStateProjectionCard(projection: projection)
                }
            }
        }
    }

    // MARK: - Related tools

    private var relatedSection: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("Related")
                .sectionHeader()
                .padding(.leading, Spacing.xs)

            LazyVGrid(columns: compactColumns, spacing: Spacing.xl) {
                CompactRouteCard(
                    icon: "function",
                    title: "Half-Life Calculator",
                    subtitle: "Model a single dose's decay over time",
                    route: .tool(.calculator),
                )
                CompactRouteCard(
                    icon: "chart.line.flattrend.xyaxis",
                    title: "Steady State",
                    subtitle: "Model a fixed dose schedule's plateau",
                    route: .tool(.steadyState),
                )
            }

            Text("A model estimate, not a measurement. Estimated body levels do not always match how you feel.")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
                .padding(.horizontal, Spacing.xs)
        }
    }

    // MARK: - Helpers

    /// The share still in the body, as the label prints it and the bar fills.
    private func remainingPercent(_ active: ActiveSubstance) -> Int {
        Int(((1 - active.eliminatedFraction) * 100).rounded())
    }

    /// Resolve a felt-effect overlay for an active substance backed by a single logged dose.
    private func singleDoseEffectState(for active: ActiveSubstance) -> ActiveSubstanceState? {
        guard active.doses.count == 1, let only = active.doses.first else { return nil }
        guard let entry = allEntries.first(where: { entry in
            abs(entry.timestamp.timeIntervalSince(only.timestamp)) < 1
                && (SubstanceLibrary.lookup(entry.substance)?.name ?? entry.substance)
                .caseInsensitiveCompare(active.name) == .orderedSame
        }) else { return nil }
        let tint = SubstancePalette.tint(for: entry.substance, tintMap: substanceColors.tintMap)
        return ActiveSubstanceState.from(entry: entry, tint: tint)
    }

    /// How long ago the newest dose was, and until when the model keeps the
    /// substance active: "2h ago · active until 11:40 PM".
    private func activeSubtitle(_ active: ActiveSubstance) -> String {
        let ago = timeAgoText(active.doses.first?.timestamp)
        guard let until = active.activeUntil else { return ago }
        let time = Self.activeUntilText(until)
        return String(localized: "\(ago) · active until \(time)")
    }

    /// A time today, a weekday and time within the week, a date beyond.
    private static func activeUntilText(_ date: Date) -> String {
        let now = DebugClock.now
        if Calendar.current.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if date.timeIntervalSince(now) < 6 * 86_400 {
            return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    private static func doseTimestampText(_ date: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: DebugClock.now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    private func timeAgoText(_ date: Date?) -> String {
        guard let date else { return "" }
        let elapsed = DebugClock.now.timeIntervalSince(date)
        if elapsed < 60 { return String(localized: "Just now") }
        let minutes = Int(elapsed / 60)
        if minutes < 60 { return String(localized: "\(minutes)m ago") }
        let hours = minutes / 60
        if hours < 24 { return String(localized: "\(hours)h ago") }
        let days = hours / 24
        return String(localized: "\(days)d ago")
    }
}
