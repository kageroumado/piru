import SwiftUI

/// Where this device's journal goes: this device alone, or a line from it to the owner's other
/// devices, to the people it is shared with or comes from, or to both. Under it the switch, then the same thing in
/// one sentence.
struct SyncWireCard: View {
    let isOn: Bool
    /// The journal's other devices.
    let devices: [SyncMembershipRecord.Member]
    /// Everyone the journal goes to or comes from.
    let people: [SyncWirePerson]
    let isBusy: Bool
    let toggle: (Bool) -> Void

    var body: some View {
        Section {
            SyncWireDiagram(
                isOn: isOn, devices: isOn ? devices.map(\.symbol) : [], people: isOn ? people : [],
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.xl)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .accessibilityHidden(true)
            Toggle(isOn: Binding(get: { isOn }, set: { toggle($0) })) {
                Text("Journal Sync")
            }
            .disabled(isBusy)
        } footer: {
            Text(SyncWireSentence(isOn: isOn, deviceCount: devices.count, people: isOn ? people : []).text)
                .wrappingFooter()
        }
        .listRowBackground(CardBackground())
    }
}

/// A person in the picture: their avatar, and which way the journals go.
struct SyncWirePerson: Identifiable, Hashable {
    let id: UUID
    let profile: PiruProfile
    /// This journal goes to them.
    let gets: Bool
    /// Their journal comes here.
    let gives: Bool
}

/// The sentence under the switch.
struct SyncWireSentence {
    let isOn: Bool
    let deviceCount: Int
    let people: [SyncWirePerson]

    var text: String {
        guard isOn else {
            return String(localized: "Your journal is only on this device. Nothing is sent.")
        }
        let withPeople = peopleSentence
        if deviceCount > 0 {
            let devices = String(inflecting: "Your journal syncs between this device and your ^[\(deviceCount) other device](inflect: true).")
            return [devices, withPeople, String(localized: "Encrypted end to end.")].compactMap(\.self).joined(separator: " ")
        }
        if let withPeople {
            return "\(withPeople) \(String(localized: "Encrypted end to end."))"
        }
        guard SyncCoordinator.joinsByAccount, SyncSameAccount.isAvailable else {
            return String(localized: "To add another device, use Connect with a Code.")
        }
        return String(localized: "To add an iPhone, iPad, or Mac, open Piru on it. It finds this journal through your Apple Account.")
    }

    private var peopleSentence: String? {
        let gets = people.filter(\.gets).map(\.profile.name).formatted(.list(type: .and))
        let gives = people.filter(\.gives).map(\.profile.name).formatted(.list(type: .and))
        switch (gets.isEmpty, gives.isEmpty) {
        case (false, false): return String(localized: "You share your journal with \(gets), and see what \(gives) shared with you.")
        case (false, true): return String(localized: "You share your journal with \(gets).")
        case (true, false): return String(localized: "You see what \(gives) shared with you.")
        case (true, true): return nil
        }
    }
}

/// The picture: this device, a line, and what is at its other end.
private struct SyncWireDiagram: View {
    let isOn: Bool
    let devices: [String]
    let people: [SyncWirePerson]

    private enum Metrics {
        static let node: CGFloat = 44
        static let chip: CGFloat = 32
        static let line: CGFloat = 56
        static let shown = 4
    }

    var body: some View {
        HStack(spacing: Spacing.md) {
            SyncWireNode(symbol: ThisDevice.symbol, diameter: Metrics.node, style: .me)
            if isOn {
                if devices.isEmpty, people.isEmpty {
                    SyncWireLine(branches: 1, dashed: true)
                        .frame(width: Metrics.line, height: Metrics.node)
                    SyncWireGroup(label: "No other devices yet") {
                        SyncWireNode(symbol: "ipad", diameter: Metrics.chip, style: .ghost)
                        SyncWireNode(symbol: "laptopcomputer", diameter: Metrics.chip, style: .ghost)
                    }
                } else {
                    let branches = devices.isEmpty || people.isEmpty ? 1 : 2
                    SyncWireLine(branches: branches, dashed: false)
                        .frame(width: Metrics.line)
                    VStack(alignment: .leading, spacing: Spacing.xl) {
                        if !devices.isEmpty {
                            SyncWireGroup(label: "Your devices") {
                                ForEach(devices.prefix(Metrics.shown).indices, id: \.self) { index in
                                    SyncWireNode(symbol: devices[index], diameter: Metrics.chip, style: .other)
                                }
                                SyncWireMore(count: devices.count - Metrics.shown)
                            }
                        }
                        if !people.isEmpty {
                            SyncWireGroup(label: "People") {
                                ForEach(people.prefix(Metrics.shown)) { person in
                                    ProfileAvatarView(person.profile, diameter: Metrics.chip)
                                }
                                SyncWireMore(count: people.count - Metrics.shown)
                            }
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A device in the picture.
private struct SyncWireNode: View {
    enum Style {
        case me
        case other
        case ghost
    }

    let symbol: String
    let diameter: CGFloat
    let style: Style

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: diameter * 0.46, weight: .medium))
            .foregroundStyle(style == .me ? AnyShapeStyle(.white) : AnyShapeStyle(Theme.secondaryLabel))
            .frame(width: diameter, height: diameter)
            .background {
                switch style {
                case .me: Circle().fill(Theme.accent)
                case .other: Circle().fill(Color.platformTertiarySystemFill)
                case .ghost: Circle().strokeBorder(Theme.secondaryLabel, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
    }
}

/// "+2" after the chips that fit.
private struct SyncWireMore: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text(verbatim: "+\(count)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.secondaryLabel)
        }
    }
}

/// One end of the line: its chips over what they are.
private struct SyncWireGroup<Chips: View>: View {
    let label: LocalizedStringKey
    @ViewBuilder let chips: Chips

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) { chips }
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
        }
    }
}

/// The line out of this device: straight to one group, or forked to two.
private struct SyncWireLine: View {
    let branches: Int
    let dashed: Bool

    var body: some View {
        SyncWireShape(branches: branches)
            .stroke(
                dashed ? AnyShapeStyle(Theme.secondaryLabel) : AnyShapeStyle(Theme.accent),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: dashed ? [4, 5] : []),
            )
    }
}

private nonisolated struct SyncWireShape: Shape {
    let branches: Int

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let start = CGPoint(x: rect.minX, y: rect.midY)
        guard branches > 1 else {
            path.move(to: start)
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
        let fork = rect.minX + rect.width * 0.4
        for fraction in [0.25, 0.75] {
            let end = CGPoint(x: rect.maxX, y: rect.minY + rect.height * fraction)
            path.move(to: start)
            path.addLine(to: CGPoint(x: fork, y: rect.midY))
            path.addCurve(
                to: end,
                control1: CGPoint(x: fork + rect.width * 0.3, y: rect.midY),
                control2: CGPoint(x: fork, y: end.y),
            )
        }
        return path
    }
}
