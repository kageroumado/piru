import SwiftData
import SwiftUI

// MARK: - Day Sections

/// Sessions grouped under day headers — the Journal's primary view. Each day is
/// a `Section`; its rows are the sessions that started that day, newest first.
///
/// The `ForEach` row closures in this file are `@Sendable`, which makes them
/// nonisolated. During an animated insert or removal, SwiftUI's async renderer
/// builds the rows a lazy stack newly places on its display-link thread (under
/// its graph lock, with main waiting), and a main-actor closure traps there on
/// Swift 6's runtime isolation check. Each closure only builds a `nonisolated`
/// struct; its `body` is main-actor and still runs on main.
struct JournalDaySections: View {
    let days: [SessionDay]
    let colorMap: [String: Color]
    /// The live session's card, dropped from the log — the Active Now card above
    /// already shows it, and a single-dose day otherwise printed the same dose
    /// and curve twice.
    let activeID: UUID?
    let actions: SessionCardActionModel

    /// Days with something to show once the live session is dropped, each
    /// paired with its remaining cards. Filtered ahead of the `ForEach` so
    /// every row body is one `Section`: a row that branches at its top level
    /// makes `List` evaluate every row to learn its identity, instead of
    /// templating the ids from the day ids alone.
    private var visibleDays: [(day: SessionDay, cards: [SessionCard])] {
        days.compactMap { day in
            let cards = day.sessions.filter { $0.id != activeID }
            return cards.isEmpty ? nil : (day, cards)
        }
    }

    var body: some View {
        let colorMap = colorMap
        let actions = actions
        ForEach(visibleDays, id: \.day.id) { @Sendable day, cards in
            JournalDaySection(day: day, cards: cards, colorMap: colorMap, actions: actions)
        }
    }
}

private nonisolated struct JournalDaySection: View {
    let day: SessionDay
    let cards: [SessionCard]
    let colorMap: [String: Color]
    let actions: SessionCardActionModel

    @MainActor var body: some View {
        Section {
            // The day's sessions share one rounded container, separated by
            // inset hairlines — the day reads as a single unit rather than
            // a stack of floating cards. Each row is still its own plain
            // Button (programmatic push, no system disclosure chevron over
            // the graph), so taps stay per-session.
            VStack(spacing: 0) {
                ForEach(cards.enumerated(), id: \.element.id) { index, card in
                    JournalSessionRow(card: card, colorMap: colorMap, actions: actions)
                    if index < cards.count - 1 {
                        Divider()
                            .padding(.horizontal, 14)
                    }
                }
            }
            .themeCard()
            // Scroll anchor for the calendar's "Jump to Date".
            .id(day.id)
        } header: {
            JournalDayHeader(title: day.dateTitle, weekday: day.weekday)
        }
    }
}

private struct JournalSessionRow: View {
    @Environment(\.appNavigator) private var navigator
    @Environment(\.opensRecordsBesideList) private var opensRecordsBesideList

    let card: SessionCard
    let colorMap: [String: Color]
    let actions: SessionCardActionModel

    var body: some View {
        Button {
            if let sessionID = card.sessionID {
                navigator.openRecord(.session(id: sessionID), besideList: opensRecordsBesideList)
            }
        } label: {
            SessionCardView(card: card, colorMap: colorMap, inGroup: true)
                .equatable()
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let session = card.session {
                SessionCardContextMenu(session: session, actions: actions)
            }
        } preview: {
            // The row draws no background inside the day's container, so the
            // preview is the standalone card.
            SessionCardView(card: card, colorMap: colorMap)
                .frame(width: 340)
        }
    }
}

private struct JournalDayHeader: View {
    let title: String
    let weekday: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(title)
                .cardTitle()
            Text(weekday)
                .font(.piru(.headline, weight: .regular))
                .foregroundStyle(Theme.secondaryLabel)
            Spacer()
        }
        .textCase(nil)
        // Indented to align with the cards' inner content (the card edge sits at
        // 16, its text at ~30), matching how the detail screens' section headers
        // sit in from the card edge. Plus a little more room beneath before the
        // day's container.
        .padding(.leading, 14)
        .padding(.bottom, Spacing.md)
    }
}

// MARK: - Substance Sections

/// The Grouped view keyed by substance: one collapsible section per substance,
/// most-logged first.
struct JournalSubstanceSections: View {
    let model: JournalModel

    var body: some View {
        let model = model
        ForEach(model.substanceGroups, id: \.name) { @Sendable group in
            JournalSubstanceSection(name: group.name, rows: group.rows, model: model)
        }
    }
}

private nonisolated struct JournalSubstanceSection: View {
    let name: String
    let rows: [JournalEntryRow]
    let model: JournalModel

    @MainActor var body: some View {
        let isCollapsed = model.collapsedSubstances.contains(name)
        let colorMap = model.colorMap
        Section {
            if !isCollapsed {
                ForEach(rows) { @Sendable row in
                    JournalEntryRowView(row: row, colorMap: colorMap)
                }
            }
        } header: {
            Button {
                withAnimation(.snappy) { model.toggleCollapsed(substance: name) }
            } label: {
                HStack(spacing: Spacing.md) {
                    SubstanceGroupHeader(name: name, count: rows.count, colorMap: colorMap)
                    Spacer()
                    SectionDisclosureChevron(isCollapsed: isCollapsed)
                }
            }
            .accessibilityValue(isCollapsed ? Text("Collapsed") : Text("Expanded"))
        }
    }
}

// MARK: - Category Sections

/// The Grouped view keyed by category, in the category enum's own order.
struct JournalCategorySections: View {
    let model: JournalModel

    var body: some View {
        let model = model
        ForEach(model.categoryGroups, id: \.category) { @Sendable group in
            JournalCategorySection(category: group.category, rows: group.rows, model: model)
        }
    }
}

private nonisolated struct JournalCategorySection: View {
    let category: SubstanceCategory
    let rows: [JournalEntryRow]
    let model: JournalModel

    @MainActor var body: some View {
        JournalCategorySectionContent(category: category, rows: rows, model: model)
    }
}

private struct JournalCategorySectionContent: View {
    let category: SubstanceCategory
    let rows: [JournalEntryRow]
    let model: JournalModel

    @State private var expansion = CompoundExpansionState()

    private enum CategoryItem: Identifiable {
        case single(JournalEntryRow)
        case compound(CompoundEntryGrouping.Compound, [JournalEntryRow])

        var id: String {
            switch self {
            case let .single(row): "single-\(row.id.uuidString)"
            case let .compound(group, _): "compound-\(group.id.uuidString)"
            }
        }
    }

    private var groupedItems: [CategoryItem] {
        let candidates = rows.map { row in
            CompoundEntryGrouping.Candidate(
                id: row.id,
                substance: row.substance,
                combinationName: row.combinationName,
                productName: row.productName,
                timestamp: row.timestamp,
                sessionID: nil,
            )
        }
        return CompoundEntryGrouping.group(candidates).map { item in
            switch item {
            case let .single(index):
                .single(rows[index])
            case let .compound(group):
                .compound(group, group.indices.map { rows[$0] })
            }
        }
    }

    var body: some View {
        let isCollapsed = model.collapsedCategories.contains(category)
        let colorMap = model.colorMap
        Section {
            if !isCollapsed {
                ForEach(groupedItems) { item in
                    switch item {
                    case let .single(row):
                        JournalEntryButton(row: row, colorMap: colorMap)
                    case let .compound(compound, members):
                        let isExpanded = expansion.isExpanded(compound.id)
                        JournalCompoundEntryCard(
                            name: compound.name,
                            timestamp: compound.timestamp,
                            members: members,
                            colorMap: colorMap,
                            isExpanded: isExpanded,
                        ) {
                            withAnimation(.snappy) { expansion.toggle(compound.id) }
                        }
                        if isExpanded {
                            ForEach(members) { member in
                                JournalEntryButton(row: member, colorMap: colorMap)
                                    .padding(.leading, Spacing.lg)
                            }
                        }
                    }
                }
            }
        } header: {
            Button {
                withAnimation(.snappy) { model.toggleCollapsed(category: category) }
            } label: {
                HStack(spacing: Spacing.md) {
                    Label {
                        Text("\(String(localized: category.displayName)) (\(rows.count))")
                    } icon: {
                        Image(systemName: category.icon)
                            .foregroundStyle(category.labelColor)
                    }
                    .sectionHeader()
                    Spacer()
                    SectionDisclosureChevron(isCollapsed: isCollapsed)
                }
            }
            .accessibilityValue(isCollapsed ? Text("Collapsed") : Text("Expanded"))
        }
    }
}

private struct JournalCompoundEntryCard: View {
    let name: String
    let timestamp: Date
    let members: [JournalEntryRow]
    let colorMap: [String: Color]
    let isExpanded: Bool
    let onToggle: () -> Void

    private var dotColors: [Color] {
        var colors: [Color] = []
        for member in members {
            let color = SubstancePalette.color(for: member.substance, colorMap: colorMap)
            if !colors.contains(color) { colors.append(color) }
            if colors.count == 3 { break }
        }
        return colors.isEmpty ? [Theme.accent] : colors
    }

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: Spacing.xl) {
                HStack(spacing: -3) {
                    ForEach(Array(dotColors.enumerated()), id: \.offset) { _, color in
                        Circle()
                            .fill(color)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().strokeBorder(Theme.background, lineWidth: 1))
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(name)
                        .sectionLabel()
                    Text(CompoundEntryGrouping.ingredientCountLabel(members.count))
                        .captionSecondary()
                }
                Spacer(minLength: Spacing.md)
                VStack(alignment: .trailing, spacing: Spacing.xs) {
                    Text(timestamp.formatted(.dateTime.month(.abbreviated).day()))
                        .font(.caption)
                    Text(timestamp.formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                    GroupedFutureCountdown(timestamp: timestamp)
                }
                .foregroundStyle(Theme.secondaryLabel)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.tertiaryLabel)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .themeCard()
            .contentShape(Theme.cardShape)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(name), \(CompoundEntryGrouping.ingredientCountLabel(members.count))"))
        .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
        .accessibilityHint(isExpanded ? Text("Collapses ingredients") : Text("Expands ingredients"))
    }
}

private struct SectionDisclosureChevron: View {
    let isCollapsed: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.tertiaryLabel)
            .rotationEffect(.degrees(isCollapsed ? 0 : 90))
            .accessibilityHidden(true)
    }
}

// MARK: - Grouped Entry Row

/// One dose entry as a tappable card row (chevron-free, pushes to detail).
/// Shared by the substance- and category-keyed Grouped lists.
private nonisolated struct JournalEntryRowView: View {
    let row: JournalEntryRow
    let colorMap: [String: Color]

    @MainActor var body: some View {
        JournalEntryButton(row: row, colorMap: colorMap)
    }
}

/// The row's button, apart from ``JournalEntryRowView`` because its environment
/// reads are main-actor: the row itself is built off main.
private struct JournalEntryButton: View {
    @Environment(\.appNavigator) private var navigator
    @Environment(\.opensRecordsBesideList) private var opensRecordsBesideList

    let row: JournalEntryRow
    let colorMap: [String: Color]

    var body: some View {
        Button {
            navigator.openRecord(.entry(timestamp: row.timestamp, id: row.id), besideList: opensRecordsBesideList)
        } label: {
            SubstanceEntryRow(row: row, colorMap: colorMap)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 5)
    }
}

private struct SubstanceEntryRow: View {
    let row: JournalEntryRow
    let colorMap: [String: Color]

    private var color: Color {
        SubstancePalette.color(for: row.substance, colorMap: colorMap)
    }

    var body: some View {
        HStack(spacing: Spacing.xl) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(row.title)
                    .sectionLabel()
                doseLine
                    .captionSecondary()
            }
            Spacer(minLength: Spacing.md)
            VStack(alignment: .trailing, spacing: Spacing.xs) {
                Text(row.timestamp.formatted(.dateTime.month(.abbreviated).day()))
                    .font(.caption)
                Text(row.timestamp.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                GroupedFutureCountdown(timestamp: row.timestamp)
            }
            .foregroundStyle(Theme.secondaryLabel)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.tertiaryLabel)
                .accessibilityHidden(true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
        .contentShape(Theme.cardShape)
    }

    /// "20 mg · Oral"; a form that already says its route reads "Usual vape".
    private var doseLine: Text {
        let unit = row.unit.unitDisplay(for: row.amount)
        if EverydayForm.impliesRoute(unit: row.unit, route: row.route) {
            return Text("\(row.amountDisplay) \(unit)")
        }
        return Text("\(row.amountDisplay) \(unit) · \(String(localized: row.route.localizedName))")
    }
}

private struct SubstanceGroupHeader: View {
    let name: String
    let count: Int
    let colorMap: [String: Color]

    var body: some View {
        HStack(spacing: Spacing.md) {
            LegendDot(color: SubstancePalette.color(for: name, colorMap: colorMap))
            Text("\(name) (\(count))")
                .sectionHeader()
        }
    }
}

/// Live countdown ("in 2h 55m") for future-dated entries in Grouped view.
/// Renders nothing and schedules no timer for past doses.
private struct GroupedFutureCountdown: View {
    let timestamp: Date

    var body: some View {
        if timestamp.timeIntervalSince(DebugClock.now) >= 60 {
            TimelineView(.periodic(from: DoseElapsedLabel.minuteEpoch, by: 60)) { context in
                let now = DebugClock.override ?? context.date
                if timestamp.timeIntervalSince(now) >= 60 {
                    Text(verbatim: EntryDoseFormat.relativeText(from: timestamp, now: now))
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                }
            }
        }
    }
}
