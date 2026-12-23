import SwiftUI

/// Piru's wardrobe: Piru on a stage, and everything they can wear below it.
///
/// Any number of pieces at once. Two are kept apart only when they sit in the
/// same place or one would go through the other; putting one on then takes the
/// other off, and the screen says which.
struct WardrobeView: View {
    @State private var store = OutfitStore.shared
    @State private var shelf = WardrobeShelf.opening
    /// The piece whose colors are on show: the last one put on.
    @State private var tailoring: String?
    @State private var madeRoom: [String] = []
    @State private var pleased = 0

    private enum Metrics {
        static let stageShare = 0.42
        static let stageHeight: ClosedRange<CGFloat> = 220 ... 420
        static let sideBySideWidth: CGFloat = 700
    }

    var body: some View {
        GeometryReader { space in
            if space.size.width >= Metrics.sideBySideWidth, space.size.width > space.size.height {
                HStack(spacing: 0) {
                    stage
                    shelves
                }
            } else {
                VStack(spacing: 0) {
                    stage.frame(height: min(max(space.size.height * Metrics.stageShare, Metrics.stageHeight.lowerBound), Metrics.stageHeight.upperBound))
                    shelves
                }
            }
        }
        .skinBackdrop()
        .navigationTitle(Text(verbatim: "Piru"))
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .platformTopBarTrailing) {
                Button("Surprise Me", systemImage: "wand.and.sparkles") {
                    var generator = SystemRandomNumberGenerator()
                    change { $0.surprise(using: &generator); return [] }
                    tailoring = store.outfit.pieces.last
                }
            }
            ToolbarItem(placement: .platformTopBarTrailing) {
                Button("Take Everything Off", systemImage: "hanger") {
                    change { $0.pieces = []; return [] }
                    tailoring = nil
                }
                .disabled(store.outfit.pieces.isEmpty)
            }
        }
    }

    private var stage: some View {
        MascotView(outfit: store.outfit, mood: .current(), pleased: pleased)
            .overlay(alignment: .bottom) { WardrobeRoomNote(off: madeRoom) }
    }

    private var shelves: some View {
        VStack(spacing: 0) {
            WardrobeShelfPicker(shelf: $shelf)
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    if let piece = tailored { WardrobeTailor(piece: piece, choice: choice(of: piece.id)) }
                    WardrobeGrid(shelf: shelf, outfit: store.outfit, toggle: toggle, wear: wear, dye: dye)
                }
                .padding(.horizontal, Spacing.xxl)
                .padding(.top, Spacing.sm)
                .padding(.bottom, 80)
            }
        }
    }

    /// The piece to offer colors for: on Piru, and on the shelf in front.
    private var tailored: WardrobeCatalog.Piece? {
        guard let slot = shelf.slot else { return nil }
        let worn = store.outfit.pieces.compactMap { WardrobeCatalog.byID[$0] }.filter { $0.slot == slot }
        return worn.first { $0.id == tailoring } ?? worn.last
    }

    private func choice(of piece: String) -> Binding<Outfit.Choice> {
        Binding {
            store.outfit.choices[piece] ?? Outfit.Choice()
        } set: { choice in
            store.outfit.choices[piece] = choice
        }
    }

    private func toggle(_ piece: String) {
        change { outfit in
            if outfit.wears(piece) {
                outfit.takeOff(piece)
                return []
            }
            return outfit.putOn(piece)
        }
        tailoring = store.outfit.wears(piece) ? piece : nil
    }

    private func wear(_ look: WardrobeCatalog.Look) {
        change { $0.wear(look); return [] }
        tailoring = nil
    }

    private func dye(_ capsule: String) {
        change { $0.capsule = capsule; return [] }
    }

    private func change(_ change: (inout Outfit) -> [String]) {
        var outfit = store.outfit
        let off = change(&outfit)
        store.outfit = outfit
        withAnimation(.smooth) { madeRoom = off }
        pleased += 1
    }
}

extension MascotMood {
    /// How Piru feels when nothing in particular is going on: sleepy at night.
    static func current(at date: Date = .now, calendar: Calendar = .current) -> MascotMood {
        let hour = calendar.component(.hour, from: date)
        return hour >= 23 || hour < 6 ? .sleepy : .calm
    }
}

/// What came off to make room for the last piece put on.
private struct WardrobeRoomNote: View {
    let off: [String]

    var body: some View {
        if !off.isEmpty {
            let names = off.compactMap { WardrobeCatalog.byID[$0].map { String(localized: $0.title) } }
            Text("Took off \(names.formatted(.list(type: .and))) to make room.")
                .captionSecondary()
                .padding(.horizontal, Spacing.xl)
                .padding(.vertical, Spacing.sm)
                .background(Theme.cardBackground, in: Capsule())
                .padding(.bottom, Spacing.sm)
                .transition(.opacity)
        }
    }
}

/// The shelves the wardrobe is sorted into.
enum WardrobeShelf: String, CaseIterable, Identifiable {
    case looks
    case head
    case face
    case neck
    case back
    case tail
    case extra
    case capsule

    var id: String {
        rawValue
    }

    /// The shelf in front when the wardrobe opens. The screenshot tour picks another.
    static var opening: WardrobeShelf {
        #if DEBUG
            staged ?? .looks
        #else
            .looks
        #endif
    }

    #if DEBUG
        static var staged: WardrobeShelf?
    #endif

    /// The slot in `wardrobe.json`, for the shelves that hold pieces.
    var slot: String? {
        self == .looks || self == .capsule ? nil : rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .looks: "Looks"
        case .head: "Head"
        case .face: "Face"
        case .neck: "Neck"
        case .back: "Wings"
        case .tail: "Tail"
        case .extra: "Floating"
        case .capsule: "Capsule"
        }
    }
}

private struct WardrobeShelfPicker: View {
    @Binding var shelf: WardrobeShelf

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.md) {
                ForEach(WardrobeShelf.allCases) { each in
                    Button { shelf = each } label: {
                        Text(each.title)
                            .font(.subheadline.weight(.medium))
                            .selectableCapsule(isSelected: each == shelf)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Spacing.xxl)
            .padding(.vertical, Spacing.md)
        }
        .scrollIndicators(.hidden)
    }
}

private struct WardrobeGrid: View {
    let shelf: WardrobeShelf
    let outfit: Outfit
    let toggle: (String) -> Void
    let wear: (WardrobeCatalog.Look) -> Void
    let dye: (String) -> Void

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: Spacing.lg)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: Spacing.lg) {
            switch shelf {
            case .looks:
                ForEach(WardrobeCatalog.shared.looks) { look in
                    WardrobeTile(
                        title: WardrobeNames.looks[look.name], outfit: dressed(in: look), isWorn: Set(look.pieces) == Set(outfit.pieces),
                    ) { wear(look) }
                }
            case .capsule:
                ForEach(WardrobeCatalog.shared.skins) { capsule in
                    WardrobeTile(
                        title: WardrobeNames.capsules[capsule.id], outfit: Outfit(pieces: [], capsule: capsule.id),
                        isWorn: capsule.id == outfit.capsule,
                    ) { dye(capsule.id) }
                }
            default:
                ForEach(WardrobeCatalog.shared.pieces.filter { $0.slot == shelf.slot }) { piece in
                    WardrobeTile(title: piece.title, outfit: outfit, piece: piece.id, isWorn: outfit.wears(piece.id)) { toggle(piece.id) }
                }
            }
        }
    }

    private func dressed(in look: WardrobeCatalog.Look) -> Outfit {
        var dressed = Outfit(pieces: [], capsule: outfit.capsule)
        dressed.wear(look)
        return dressed
    }
}

private struct WardrobeTile: View {
    let title: LocalizedStringResource?
    let outfit: Outfit
    var piece: String?
    let isWorn: Bool
    let action: () -> Void

    private enum Metrics {
        static let picture: CGFloat = 84
        static let ring: CGFloat = 2
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: Spacing.xs) {
                MascotPicture(outfit: outfit, piece: piece, side: Metrics.picture)
                if let title {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2, reservesSpace: true)
                }
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity)
            .themeCard(cornerRadius: Theme.CornerRadius.container)
            .overlay {
                RoundedRectangle(cornerRadius: Theme.CornerRadius.container)
                    .strokeBorder(Theme.accent, lineWidth: Metrics.ring)
                    .opacity(isWorn ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isWorn ? .isSelected : [])
    }
}

/// The colors and styles of one worn piece.
private struct WardrobeTailor: View {
    let piece: WardrobeCatalog.Piece
    @Binding var choice: Outfit.Choice

    private enum Metrics {
        static let swatch: CGFloat = 26
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack {
                Text(piece.title).cardTitle()
                Spacer(minLength: Spacing.md)
                Text(WardrobeNames.colors[color] ?? "")
                    .captionSecondary()
            }
            if piece.styles.count > 1 {
                Picker(selection: style) {
                    ForEach(piece.styles) { style in
                        Text(WardrobeNames.styles[style.id] ?? "").tag(style.id)
                    }
                } label: {
                    Text(piece.title)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ScrollView(.horizontal) {
                HStack(spacing: Spacing.xxs) {
                    ForEach(piece.colors, id: \.name) { tint in
                        Button { choice.color = tint.name } label: {
                            WardrobeSwatch(tint: tint, side: Metrics.swatch, isSelected: tint.name == color)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(WardrobeNames.colors[tint.name] ?? ""))
                        .accessibilityAddTraits(tint.name == color ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
    }

    private var color: String {
        piece.colors[piece.colorIndex(choice.color)].name
    }

    private var style: Binding<String> {
        Binding { piece.style(choice.style).id } set: { choice.style = $0 }
    }
}

private struct WardrobeSwatch: View {
    let tint: WardrobeCatalog.Tint
    let side: CGFloat
    let isSelected: Bool

    var body: some View {
        Circle()
            .fill(LinearGradient(
                stops: [.init(color: color(0), location: 0.6), .init(color: color(1), location: 0.6)],
                startPoint: .topLeading, endPoint: .bottomTrailing,
            ))
            .overlay { Circle().strokeBorder(Color.platformQuaternaryLabel, lineWidth: 1) }
            .frame(width: side, height: side)
            .padding(3)
            .overlay { Circle().strokeBorder(Theme.accent, lineWidth: 2).opacity(isSelected ? 1 : 0) }
            .frame(width: IconSize.touchTarget, height: IconSize.touchTarget)
            .contentShape(Rectangle())
    }

    /// `#rrggbb`, or a role of the capsule Piru has on.
    private func color(_ index: Int) -> Color {
        let name = tint.swatch[index]
        if let role = WardrobeCatalog.shared.capsule(OutfitStore.shared.outfit.capsule).color(name) {
            return Color(.sRGB, red: Double(role.x), green: Double(role.y), blue: Double(role.z))
        }
        let value = Int(name.dropFirst(), radix: 16) ?? 0
        return Color(.sRGB, red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }
}

/// The way into the wardrobe from Tools: Piru as they are dressed today.
struct WardrobeToolCard: View {
    @State private var store = OutfitStore.shared

    private enum Metrics {
        static let picture: CGFloat = 104
    }

    var body: some View {
        GlanceCard(icon: "hanger", title: Text("Piru’s Wardrobe"), route: .wardrobe) {
            HStack(spacing: Spacing.xl) {
                MascotPicture(outfit: store.outfit, side: Metrics.picture)
                Text("Hats, ribbons, wings and tails for Piru")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
