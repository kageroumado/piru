import SwiftUI

/// The session this dose belongs to: its title row (a link only when the session
/// isn't already beneath us in the navigation path), the sibling doses taken
/// alongside, and — when the combination warrants it — the session's worst
/// interaction echoed with its severity chip. The echo names one pair only; the
/// session screen holds the full list.
struct EntrySessionSection: View {
    @Environment(\.appNavigator) private var navigator
    let entry: DoseEntry
    let sessionInteraction: InteractionResult?
    let colorMap: [String: Color]

    private static let maxSiblingRows = 3

    var body: some View {
        if let session = entry.session {
            let siblings = session.orderedDoses.filter { $0.id != entry.id }
            let sessionActive = Self.isActive(session)
            Section("Session") {
                sessionRow(session)
                ForEach(Array(siblings.prefix(Self.maxSiblingRows)), id: \.id) { sibling in
                    EntrySiblingRow(dose: sibling, sessionActive: sessionActive, colorMap: colorMap)
                }
                if siblings.count > Self.maxSiblingRows {
                    Text("+ \(siblings.count - Self.maxSiblingRows) more")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                }
                if let warning = sessionInteraction {
                    EntryInteractionEchoRow(warning: warning)
                }
            }
        }
    }

    @ViewBuilder
    private func sessionRow(_ session: Session) -> some View {
        let label = EntrySessionRowLabel(
            title: session.title ?? SessionDateTitle.full(session.startDate),
            subtitle: Self.sessionSubtitle(session),
        )
        if sessionInNavigationPath(session) {
            label
        } else {
            RouteLink(PushRoute.session(id: session.id)) {
                label
            }
        }
    }

    /// `true` when the session screen is already below us in this tab's push
    /// path — the usual arrival — so the row carries no link back to it. Deep
    /// links and search land here without the session, and get the link.
    private func sessionInNavigationPath(_ session: Session) -> Bool {
        navigator.path(for: navigator.selectedTab).contains(.session(id: session.id))
    }

    /// "2 entries · 3h 21m" for an ended session; "2 entries · 44m ago" (since the
    /// first dose) while it's still running.
    static func sessionSubtitle(_ session: Session) -> String {
        let doses = session.orderedDoses
        let countText = doses.count == 1
            ? String(localized: "1 entry")
            : String(localized: "\(doses.count) entries")
        if isActive(session) {
            return "\(countText) · \(EntryDoseFormat.relativeText(from: session.startDate, now: DebugClock.now))"
        }
        guard let first = doses.first?.timestamp, let last = doses.last?.timestamp,
              last > first else { return countText }
        return "\(countText) · \(last.timeIntervalSince(first).durationHM)"
    }

    /// Whether any dose in the session is still inside its modeled effect window.
    static func isActive(_ session: Session) -> Bool {
        let now = DebugClock.now
        return session.orderedDoses.contains { dose in
            guard let state = ActiveSubstanceState.from(entry: dose, tint: .neutral) else { return false }
            let end = state.doseTimestamp.addingTimeInterval(state.totalMinutes * 60)
            return now >= state.doseTimestamp && now < end
        }
    }
}

/// The session row's two-line label — title over a doses/duration subtitle.
struct EntrySessionRowLabel: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.body.weight(.semibold))
                .lineLimit(1)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .monospacedDigit()
        }
        .padding(.vertical, Spacing.xxs)
    }
}

/// One "<name> <amount> · <time>" sibling dose taken alongside this one.
struct EntrySiblingRow: View {
    let dose: DoseEntry
    let sessionActive: Bool
    let colorMap: [String: Color]

    var body: some View {
        let name = DoseTitle.resolve(for: dose)
        let time = sessionActive
            ? EntryDoseFormat.relativeText(from: dose.timestamp, now: DebugClock.now)
            : dose.timestamp.formatted(date: .omitted, time: .shortened)
        let detail = "\(name) \(dose.amountDisplay) \(dose.unit.unitDisplay(for: dose.amount)) · \(time)"
        return HStack(spacing: Spacing.md) {
            Image(systemName: "circle.fill")
                .font(.chartAnnotation)
                .foregroundStyle(SubstancePalette.color(for: dose.substance, colorMap: colorMap))
                .accessibilityHidden(true)
            Text(verbatim: detail)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .lineLimit(1)
        }
        .padding(.vertical, Spacing.xxs)
    }
}

/// One interaction row in the session-safety anatomy: severity triangle in the
/// dot slot, the pair in primary text, the severity as the only colored element,
/// the explanation beneath.
struct EntryInteractionEchoRow: View {
    let warning: InteractionResult

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                Image(systemName: warning.severity == .dangerous ? "exclamationmark.triangle.fill" : "exclamationmark.triangle")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(warning.severity.labelColor)
                    .accessibilityHidden(true)
                Text(verbatim: "\(warning.titleA) + \(warning.titleB)")
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(warning.severity.label)
                    .capsuleChip(text: warning.severity.labelColor, fill: warning.severity.color)
            }
            Text(warning.description)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }
}
