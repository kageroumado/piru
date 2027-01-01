import SwiftUI

/// Reusable directional enzyme-bridge view shared by Substance Detail and the Interaction Checker.
///
/// Layout rules:
/// - Outgoing pathways ("<Drug> changes these") sit above incoming pathways ("These change <Drug>")
///   so causal direction is unambiguous without enzyme jargon ("substrate", "inhibitor", "inducer").
/// - Direction arrows (↑ / ↓) attach only to the drug whose blood level or effect changes.
/// - Enzyme partners that also share a pharmacodynamic hazard carry their co-risk badge inline.
struct DirectionalEnzymeBridgeView: View {
    let substanceName: String
    let outgoingHubs: [EnzymeBridgeHub]
    let incomingHubs: [EnzymeBridgeHub]
    var showsTitle = true
    var isInteractive: (String) -> Bool = { SubstanceLibrary.lookup($0) != nil }
    let onSelectDrug: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if showsTitle {
                Text("Changes Drug Levels")
                    .sectionLabel()
            }

            if !outgoingHubs.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Text("\(substanceName) changes these", comment: "Enzyme bridge outgoing subsection header")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.secondaryLabel)

                    ForEach(outgoingHubs) { hub in
                        OutgoingEnzymeCard(
                            subjectName: substanceName,
                            hub: hub,
                            isInteractive: isInteractive,
                            onSelectDrug: onSelectDrug,
                        )
                    }
                }
            }

            if !outgoingHubs.isEmpty, !incomingHubs.isEmpty {
                Divider().opacity(0.45)
            }

            if !incomingHubs.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Text("These change \(substanceName)", comment: "Enzyme bridge incoming subsection header")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.secondaryLabel)

                    ForEach(incomingHubs) { hub in
                        IncomingEnzymeCard(
                            subjectName: substanceName,
                            hub: hub,
                            isInteractive: isInteractive,
                            onSelectDrug: onSelectDrug,
                        )
                    }
                }
            }
        }
    }
}

private struct OutgoingEnzymeCard: View {
    let subjectName: String
    let hub: EnzymeBridgeHub
    let isInteractive: (String) -> Bool
    let onSelectDrug: (String) -> Void

    private var isBlocking: Bool {
        hub.direction == .blocksOthers
    }

    private var higherLevelPeers: [EnzymePeerDrug] {
        isBlocking
            ? hub.affectedPeers.filter { !$0.isProdrug }
            : hub.affectedPeers.filter(\.isProdrug)
    }

    private var lowerEffectPeers: [EnzymePeerDrug] {
        isBlocking
            ? hub.affectedPeers.filter(\.isProdrug)
            : hub.affectedPeers.filter { !$0.isProdrug }
    }

    private var pathwayTag: String {
        guard let washout = hub.washoutWeeksOrDays else { return hub.pathway }
        let span = washout.isWeeks
            ? String(localized: "\(washout.value) wk", comment: "Enzyme washout duration in weeks")
            : String(localized: "\(washout.value)d", comment: "Enzyme washout duration in days")
        return "\(hub.pathway) · \(span)"
    }

    var body: some View {
        let tint: Color = isBlocking ? .cautionText : .infoText
        let fill: Color = isBlocking ? .cautionAccent : .infoAccent

        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                if isBlocking {
                    Text("\(subjectName) slows", comment: "Enzyme inhibitor lead-in before enzyme badge")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                } else {
                    Text("\(subjectName) speeds up", comment: "Enzyme inducer lead-in before enzyme badge")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                }
                Text(verbatim: pathwayTag)
                    .font(.caption2.weight(.bold).monospaced())
                    .foregroundStyle(tint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(fill.opacity(Theme.Opacity.tint), in: skinChipShape())
            }

            if !higherLevelPeers.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Label("Raises their blood levels", systemImage: "arrow.up.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.cautionText)
                    FlowLayout(spacing: 5) {
                        ForEach(higherLevelPeers) { peer in
                            AffectedPartnerPill(
                                peer: peer,
                                direction: .up,
                                isInteractive: isInteractive(peer.name),
                                onTap: onSelectDrug,
                            )
                        }
                    }
                }
            }

            if !lowerEffectPeers.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Label("Works less well", systemImage: "arrow.down.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.infoText)
                    FlowLayout(spacing: 5) {
                        ForEach(lowerEffectPeers) { peer in
                            AffectedPartnerPill(
                                peer: peer,
                                direction: .down,
                                isInteractive: isInteractive(peer.name),
                                onTap: onSelectDrug,
                            )
                        }
                    }
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.platformTertiarySystemFill.opacity(0.55),
            in: RoundedRectangle(cornerRadius: Theme.CornerRadius.inner, style: .continuous),
        )
    }
}

private struct IncomingEnzymeCard: View {
    let subjectName: String
    let hub: EnzymeBridgeHub
    let isInteractive: (String) -> Bool
    let onSelectDrug: (String) -> Void

    private var pathwayTag: String {
        // An activating pathway's fm is the share that becomes the active drug, not the share
        // it clears (codeine's CYP2D6 is ~5–10%), so a prodrug's pathway shows no "clears".
        if let pct = hub.clearanceSharePct, !hub.isProdrugActivation {
            let rounded = Int(pct.rounded())
            let suffix = String(localized: "clears \(rounded)%", comment: "Enzyme clearance share badge")
            return "\(hub.pathway) · \(suffix)"
        }
        return hub.pathway
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if !hub.slowingPeers.isEmpty {
                slowingGroup
            }
            if !hub.speedingPeers.isEmpty {
                speedingGroup
            }
        }
    }

    private var slowingGroup: some View {
        let raisesLevels = !hub.isProdrugActivation
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Label {
                    if raisesLevels {
                        Text("Raises \(subjectName) levels", comment: "Incoming enzyme inhibitor effect")
                    } else {
                        Text("Reduces active \(subjectName)", comment: "Incoming enzyme inhibitor effect on prodrug")
                    }
                } icon: {
                    Image(systemName: raisesLevels ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(raisesLevels ? Color.cautionText : Color.infoText)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(verbatim: pathwayTag)
                    .scaledSystemFont(size: 10, weight: .bold, relativeTo: .caption2)
                    .monospaced()
                    .foregroundStyle(raisesLevels ? Color.cautionText : Color.infoText)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, Spacing.xxs)
                    .background(
                        (raisesLevels ? Color.cautionAccent : Color.infoAccent).opacity(Theme.Opacity.tint),
                        in: skinChipShape(),
                    )
                    .fixedSize(horizontal: true, vertical: false)
            }
            FlowLayout(spacing: 5) {
                ForEach(hub.slowingPeers) { peer in
                    CausePartnerPill(
                        peer: peer,
                        isInteractive: isInteractive(peer.name),
                        onTap: onSelectDrug,
                    )
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.platformTertiarySystemFill.opacity(0.55),
            in: RoundedRectangle(cornerRadius: Theme.CornerRadius.inner, style: .continuous),
        )
    }

    private var speedingGroup: some View {
        let raisesActive = hub.isProdrugActivation
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Label {
                    if raisesActive {
                        Text("Increases active \(subjectName)", comment: "Incoming enzyme inducer effect on prodrug")
                    } else {
                        Text("Lowers \(subjectName) levels", comment: "Incoming enzyme inducer effect")
                    }
                } icon: {
                    Image(systemName: raisesActive ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(raisesActive ? Color.cautionText : Color.infoText)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(verbatim: hub.pathway)
                    .scaledSystemFont(size: 10, weight: .bold, relativeTo: .caption2)
                    .monospaced()
                    .foregroundStyle(raisesActive ? Color.cautionText : Color.infoText)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, Spacing.xxs)
                    .background(
                        (raisesActive ? Color.cautionAccent : Color.infoAccent).opacity(Theme.Opacity.tint),
                        in: skinChipShape(),
                    )
                    .fixedSize(horizontal: true, vertical: false)
            }
            FlowLayout(spacing: 5) {
                ForEach(hub.speedingPeers) { peer in
                    CausePartnerPill(
                        peer: peer,
                        isInteractive: isInteractive(peer.name),
                        onTap: onSelectDrug,
                    )
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.platformTertiarySystemFill.opacity(0.55),
            in: RoundedRectangle(cornerRadius: Theme.CornerRadius.inner, style: .continuous),
        )
    }
}

private struct CausePartnerPill: View {
    let peer: EnzymePeerDrug
    let isInteractive: Bool
    let onTap: (String) -> Void

    var body: some View {
        if isInteractive {
            Button { onTap(peer.name) } label: { pillLabel }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Opens \(peer.title)"))
        } else {
            pillLabel
        }
    }

    private var pillLabel: some View {
        HStack(spacing: Spacing.xs) {
            if peer.isLifestyle {
                Image(systemName: "leaf.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.cautionText)
                    .accessibilityHidden(true)
            }
            Text(verbatim: peer.title)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
            if let risk = peer.coRisk {
                Text("·")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(risk == .bluntsRoll ? Color.infoText : Color.cautionText)
                    .accessibilityHidden(true)
                Text(risk.localizedLabel)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(risk == .bluntsRoll ? Color.infoText : Color.cautionText)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.platformTertiarySystemFill, in: skinChipShape())
        .accessibilityElement(children: .combine)
    }
}

private struct AffectedPartnerPill: View {
    enum Direction {
        case up
        case down
    }

    let peer: EnzymePeerDrug
    let direction: Direction
    let isInteractive: Bool
    let onTap: (String) -> Void

    var body: some View {
        if isInteractive {
            Button { onTap(peer.name) } label: { pillLabel }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Opens \(peer.title)"))
        } else {
            pillLabel
        }
    }

    private var pillLabel: some View {
        HStack(spacing: Spacing.xs) {
            Text(verbatim: peer.title)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
            Image(systemName: direction == .up ? "arrow.up" : "arrow.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(direction == .up ? Color.cautionText : Color.infoText)
                .accessibilityHidden(true)
            if let risk = peer.coRisk {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.cautionText)
                    .accessibilityHidden(true)
                Text(risk.localizedLabel)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.cautionText)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.platformTertiarySystemFill, in: skinChipShape())
        .accessibilityElement(children: .combine)
    }
}

private extension EnzymePeerDrug {
    /// The name on the pill; `name` stays the canonical key that opens the substance.
    var title: String {
        SubstanceLibrary.lookup(name)?.displayTitle ?? name
    }
}

extension EnzymePeerDrug.CoRisk {
    var localizedLabel: LocalizedStringResource {
        switch self {
        case .serotonin: "serotonin"
        case .bleeding: "bleeding"
        case .kidney: "kidney"
        case .bluntsRoll: "blunts roll"
        }
    }
}
