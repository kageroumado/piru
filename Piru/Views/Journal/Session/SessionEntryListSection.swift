import SwiftUI

/// The day-detail's dose-row list, with the session's notes interleaved in time
/// order. Takes value inputs only — `entries` for the row actions, prebuilt
/// `displays` for rendering, and the notes likewise — so it skips re-evaluation
/// when the parent re-runs for graph-state toggles.
struct SessionEntryListSection: View {
    let entries: [DoseEntry]
    let displays: [DayEntryDisplay]
    let notes: [SessionNote]
    let noteDisplays: [SessionNoteDisplay]
    let sessionID: UUID
    let isRecentDay: Bool

    @State private var expansion = CompoundExpansionState()

    /// One row of the merged timeline. Doses and notes are indexed into their
    /// own arrays so the rows keep their narrow value inputs.
    private enum Item: Identifiable {
        case dose(Int)
        case compound(CompoundEntryGrouping.Compound)
        case note(Int)

        var id: String {
            switch self {
            case let .dose(index): "dose-\(index)"
            case let .compound(group): "compound-\(group.id.uuidString)"
            case let .note(index): "note-\(index)"
            }
        }
    }

    /// Doses (with multi-ingredient compounds collapsed) and notes merged by
    /// timestamp; a note at the same instant as a dose follows it.
    private var items: [Item] {
        let candidates = entries.map { entry in
            CompoundEntryGrouping.Candidate(
                id: entry.id,
                substance: entry.substance,
                combinationName: entry.combinationName,
                productName: entry.productName,
                timestamp: entry.timestamp,
                sessionID: sessionID,
            )
        }
        var merged: [(Date, Int, Item)] = CompoundEntryGrouping.group(candidates).map { row in
            switch row {
            case let .single(index):
                (entries[index].timestamp, 0, .dose(index))
            case let .compound(group):
                (group.timestamp, 0, .compound(group))
            }
        }
        merged += noteDisplays.indices.map { (noteDisplays[$0].timestamp, 1, .note($0)) }
        merged.sort { ($0.0, $0.1) < ($1.0, $1.1) }
        return merged.map(\.2)
    }

    var body: some View {
        Section {
            ForEach(items) { item in
                switch item {
                case let .dose(index):
                    DayEntryRow(
                        entry: entries[index],
                        display: displays[index],
                        showRelativeTime: isRecentDay,
                        canSplit: index != 0,
                    )
                    .equatable()
                    .id(entries[index].id)
                case let .compound(group):
                    let isExpanded = expansion.isExpanded(group.id)
                    let memberDisplays = group.indices.map { displays[$0] }
                    CompoundSessionEntryRow(
                        name: group.name,
                        timestamp: group.timestamp,
                        displays: memberDisplays,
                        showRelativeTime: isRecentDay,
                        isExpanded: isExpanded,
                    ) {
                        withAnimation(.snappy) { expansion.toggle(group.id) }
                    }
                    .accessibilityIdentifier("session.compound.\(group.id.uuidString)")
                    if isExpanded {
                        let ingredientRows = group.indices.map { (index: $0, id: entries[$0].id) }
                        ForEach(ingredientRows, id: \.id) { member in
                            DayEntryRow(
                                entry: entries[member.index],
                                display: displays[member.index],
                                showRelativeTime: isRecentDay,
                                canSplit: member.index != 0,
                            )
                            .equatable()
                            .listRowInsets(EdgeInsets(top: 6, leading: 34, bottom: 6, trailing: 20))
                            .id(member.id)
                        }
                    }
                case let .note(index):
                    SessionNoteRow(
                        note: notes[index],
                        display: noteDisplays[index],
                        sessionID: sessionID,
                        showRelativeTime: isRecentDay,
                    )
                    .equatable()
                    .accessibilityIdentifier("session.note.\(noteDisplays[index].id.uuidString)")
                    .id(noteDisplays[index].id)
                }
            }
        } footer: {
            Text(footerText)
        }
    }

    /// The dose count and, for a multi-dose session, its span — moved off a section
    /// *header* (a bare counter that only bought breathing room) into the footer,
    /// where a count-plus-duration reads as a proper caption and the entries lead
    /// straight into their card.
    private var footerText: String {
        let countText = entries.count == 1
            ? String(localized: "1 entry")
            : String(localized: "\(entries.count) entries")
        let noteText = noteDisplays.isEmpty ? "" : " · " + (noteDisplays.count == 1
            ? String(localized: "1 note")
            : String(localized: "\(noteDisplays.count) notes"))
        guard let first = entries.first?.timestamp,
              let last = entries.last?.timestamp,
              last > first else { return countText + noteText }
        return "\(countText) · \(last.timeIntervalSince(first).durationHM)" + noteText
    }
}

/// Collapsible header row representing a multi-ingredient compound inside a
/// session's entry list.
private struct CompoundSessionEntryRow: View {
    let name: String
    let timestamp: Date
    let displays: [DayEntryDisplay]
    let showRelativeTime: Bool
    let isExpanded: Bool
    let onToggle: () -> Void

    private var dotColors: [Color] {
        var colors: [Color] = []
        for display in displays {
            if !colors.contains(display.color) {
                colors.append(display.color)
            }
            if colors.count == 4 { break }
        }
        return colors.isEmpty ? [Theme.accent] : colors
    }

    private var sharedVolumeML: Double? {
        let volumes = displays.compactMap(\.core.combinationVolumeML)
        guard volumes.count == displays.count, let first = volumes.first,
              volumes.allSatisfy({ abs($0 - first) < 0.001 }) else { return nil }
        return first
    }

    var body: some View {
        Button(action: onToggle) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: Spacing.md) {
                    HStack(spacing: -3) {
                        ForEach(Array(dotColors.enumerated()), id: \.offset) { _, color in
                            LegendDot(color: color, size: .compact)
                                .overlay(Circle().strokeBorder(Theme.background, lineWidth: 1))
                        }
                    }
                    Text(name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(CompoundEntryGrouping.ingredientCountLabel(displays.count))
                        .capsuleChip(text: Theme.secondaryLabel, fill: Theme.secondaryLabel)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.tertiaryLabel)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }

                HStack(spacing: 0) {
                    Text(timestamp.formatted(date: .omitted, time: .shortened))
                    if let volume = sharedVolumeML {
                        Text(verbatim: "  ·  ")
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                        Text(verbatim: "\(volume.doseFormatted) mL")
                    }
                    if showRelativeTime {
                        Text(verbatim: "  ·  ")
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                        Text(EntryDoseFormat.relativeText(from: timestamp, now: DebugClock.now))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .monospacedDigit()
            }
            .padding(.vertical, 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(name), \(CompoundEntryGrouping.ingredientCountLabel(displays.count))"))
        .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
        .accessibilityHint(isExpanded ? Text("Collapses ingredients") : Text("Expands ingredients"))
    }
}
