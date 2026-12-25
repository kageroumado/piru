import SwiftUI

/// Another person's doses as the session graph draws them beside the owner's
/// (session menu ▸ Show Everyone on Graph): every curve and marker titled
/// with their name ("Alice · 2C-B") and drawn in their profile color.
struct SharedTimelinePerson: Identifiable, Equatable {
    let id: UUID
    let name: String
    let color: ProfileColor
    let states: [ActiveSubstanceState]
    let markers: [DoseMarker]
}

/// What the session graph draws when it shows everyone: the owner's curves as
/// they always are, and each other person's under their name, anyone
/// switched off left out.
enum SharedTimelineMix {
    /// Whose curves a chip under the graph switches.
    enum Lane: Hashable {
        case own
        case person(UUID)
    }

    struct Mix: Equatable {
        let states: [ActiveSubstanceState]
        let markers: [DoseMarker]
        let curveLaneCount: Int
        let markerLaneCount: Int
        /// Someone else's curve or marker is in ``states`` or ``markers``.
        let drawsOthers: Bool
    }

    /// "Alice · 2C-B": the title of another person's curve, lane and marker.
    static func title(_ substance: String, of name: String) -> String {
        "\(name) · \(substance)"
    }

    /// `participant` for the shared graph, under `name` in `color`. Their
    /// doses take the title as their whole name, so none of them stacks, lanes
    /// or pools clearance with the owner's dose of the same substance.
    static func person(from participant: SharedParticipant, name: String, color: ProfileColor) -> SharedTimelinePerson {
        SharedTimelinePerson(
            id: participant.id,
            name: name,
            color: color,
            states: participant.personStates.map { $0.titled(title($0.substanceName, of: name)) },
            markers: participant.personMarkers.map {
                DoseMarker(
                    substanceName: title($0.substanceName, of: name), timestamp: $0.timestamp,
                    tint: $0.tint, amount: $0.amount, unit: $0.unit,
                )
            },
        )
    }

    /// The owner's curves and markers with each person's in `people` after
    /// them, leaving out every lane in `hidden`. The graph is drawn only around
    /// a curve, so a `hidden` that would leave no curve (the people it was
    /// chosen among have changed, or the graph went back to the owner alone)
    /// hides nothing. The lane counts follow the
    /// renderer's own split, as ``SessionResolveModel`` counts them for the
    /// owner alone: a marker lane exists only for a name with no curve.
    static func mix(
        ownStates: [ActiveSubstanceState], ownMarkers: [DoseMarker],
        people: [SharedTimelinePerson], hidden: Set<Lane>,
    ) -> Mix {
        let leavesCurve = (!ownStates.isEmpty && !hidden.contains(.own))
            || people.contains { !$0.states.isEmpty && !hidden.contains(.person($0.id)) }
        let hidden = leavesCurve ? hidden : []
        let shown = people.filter { !hidden.contains(.person($0.id)) }
        let showsOwn = !hidden.contains(.own)
        let states = (showsOwn ? ownStates : []) + shown.flatMap(\.states)
        let markers = (showsOwn ? ownMarkers : []) + shown.flatMap(\.markers)
        let curveNames = Set(states.map { $0.substanceName.lowercased() })
        let markerNames = Set(markers.map { $0.substanceName.lowercased() }).subtracting(curveNames)
        return Mix(
            states: states, markers: markers,
            curveLaneCount: curveNames.count, markerLaneCount: markerNames.count,
            drawsOthers: shown.contains { !$0.states.isEmpty || !$0.markers.isEmpty },
        )
    }

    /// `hidden` after a tap on `lane`'s chip. `curveLanes` are the lanes that
    /// draw a curve: the last of them still showing stays on, since without a
    /// curve the graph and its chips are gone. A lane of markers alone switches
    /// freely while a curve stays.
    static func toggling(_ lane: Lane, in hidden: Set<Lane>, curveLanes: [Lane]) -> Set<Lane> {
        var next = hidden
        if next.contains(lane) {
            next.remove(lane)
        } else {
            guard curveLanes.contains(where: { $0 != lane && !next.contains($0) }) else { return hidden }
            next.insert(lane)
        }
        return next
    }
}

/// Under the session graph while it shows everyone: one chip per person, the
/// owner first, each with their avatar, their name and the color their curves
/// are drawn in. A tap takes that person's curves off the graph or puts them
/// back.
struct SharedTimelineLegend: View {
    let people: [SharedTimelinePerson]
    /// Whether the owner has anything of their own on the graph.
    let ownHasCurves: Bool
    /// Whether the owner has a curve of their own, not only markers.
    let ownDrawsCurve: Bool
    @Binding var hidden: Set<SharedTimelineMix.Lane>

    @Environment(\.profileDirectory) private var directory

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.md) {
                if ownHasCurves {
                    SharedTimelineChip(
                        profile: directory.activeProfile, name: Text("You"), swatch: nil,
                        isOn: !hidden.contains(.own),
                    ) { toggle(.own) }
                }
                ForEach(people) { person in
                    if let profile = directory.profile(id: person.id) {
                        SharedTimelineChip(
                            profile: profile, name: Text(verbatim: person.name), swatch: person.color.curveP3.color,
                            isOn: !hidden.contains(.person(person.id)),
                        ) { toggle(.person(person.id)) }
                    }
                }
            }
            .padding(.horizontal, Spacing.xs)
        }
        .scrollIndicators(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 8, trailing: 12))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func toggle(_ lane: SharedTimelineMix.Lane) {
        let curveLanes = (ownDrawsCurve ? [SharedTimelineMix.Lane.own] : [])
            + people.filter { !$0.states.isEmpty }.map { .person($0.id) }
        let next = SharedTimelineMix.toggling(lane, in: hidden, curveLanes: curveLanes)
        withAnimation(.smooth(duration: 0.25)) { hidden = next }
    }
}

/// One person's chip: avatar, name, and a dot in the color of their curves
/// (the owner's curves keep their substance colors, so theirs has none).
private struct SharedTimelineChip: View {
    let profile: PiruProfile
    let name: Text
    let swatch: Color?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.sm) {
                ProfileAvatarView(profile, diameter: 20)
                name
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let swatch {
                    Circle()
                        .fill(swatch)
                        .frame(width: IconSize.dot, height: IconSize.dot)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, Spacing.sm)
            .padding(.leading, Spacing.sm)
            .padding(.trailing, Spacing.lg)
            .background(isOn ? Color.platformTertiarySystemFill : Color.clear, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.platformTertiarySystemFill, lineWidth: 1))
            .opacity(isOn ? 1 : 0.5)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint(Text("Shows or hides their curves on the graph"))
    }
}
