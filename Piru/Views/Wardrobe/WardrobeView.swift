import SwiftData
import SwiftUI

/// Piru's wardrobe: Piru on a stage, and everything they can wear below it.
///
/// Any number of pieces at once. Two are kept apart only when they sit in the
/// same place or one would go through the other; putting one on then takes the
/// other off, and the screen says which. A piece that is not theirs yet can be
/// tried on, and comes off again with the screen.
struct WardrobeView: View {
    @Environment(\.appNavigator) private var navigator
    @Query private var pages: [DiaryPage]
    @State private var store = OutfitStore.shared
    @State private var shelf = WardrobeShelf.opening
    /// The piece whose colors are on show: the last one put on.
    @State private var tailoring: String?
    /// What Piru is trying on, while it holds something that is not theirs yet.
    @State private var fitting: Outfit?
    @State private var note: WardrobeNote?
    @State private var pleased = 0

    private enum Metrics {
        static let stageShare = 0.42
        static let stageHeight: ClosedRange<CGFloat> = 220 ... 420
        static let sideBySideWidth: CGFloat = 700
    }

    private var access: WardrobeAccess {
        WardrobeAccess(pages: pages.count(where: \.isWritten))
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
                Button("Surprise Me", systemImage: "wand.and.sparkles", action: surprise)
            }
            ToolbarItem(placement: .platformTopBarTrailing) {
                WardrobeMenu(isBare: store.outfit.pieces.isEmpty) {
                    change { $0.pieces = []; return [] }
                    tailoring = nil
                }
            }
        }
        .onAppear { store.keepEarned(track: access.track) }
    }

    private var stage: some View {
        MascotStage(outfit: fitting ?? store.drawn, mood: .current(), pleased: pleased)
            .overlay(alignment: .bottom) { WardrobeNoteLabel(note: note) { navigator.present(.club(lead: .wardrobe)) } }
    }

    private var shelves: some View {
        VStack(spacing: 0) {
            WardrobeShelfPicker(shelf: $shelf)
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    if let piece = tailored { WardrobeTailor(piece: piece, choice: choice(of: piece.id)) }
                    if shelf == .looks { WardrobeSaved(store: store, wear: wear) }
                    WardrobeGrid(shelf: shelf, outfit: fitting ?? store.drawn, access: access, toggle: toggle, wear: wear, dye: dye)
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
        guard access.canWear(piece) else {
            var trial = fitting ?? store.drawn
            if trial.wears(piece) { trial.takeOff(piece) } else { trial.putOn(piece) }
            tryOn(trial)
            return
        }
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
        tailoring = nil
        guard look.pieces.allSatisfy(access.canWear) else {
            var trial = store.drawn
            trial.wear(look)
            tryOn(trial)
            return
        }
        change { $0.wear(look); return [] }
    }

    private func wear(_ saved: Outfit.Saved) {
        tailoring = nil
        change { outfit in
            outfit.pieces = saved.pieces
            outfit.choices.merge(saved.choices) { _, kept in kept }
            outfit.capsule = saved.capsule
            return []
        }
    }

    private func dye(_ capsule: String) {
        change { $0.capsule = capsule; return [] }
    }

    private func surprise() {
        var generator = SystemRandomNumberGenerator()
        let access = access
        let wearable = Set(WardrobeCatalog.shared.pieces.filter { access.lock(on: $0) == nil }.map(\.id))
        change { $0.surprise(from: wearable, using: &generator); return [] }
        tailoring = store.outfit.pieces.last
    }

    /// Shows an outfit without wearing it, and says what is missing.
    private func tryOn(_ trial: Outfit) {
        let access = access
        let missing = trial.pieces.filter { !access.canWear($0) }
        fitting = missing.isEmpty ? nil : trial
        withAnimation(.smooth) {
            note = access.furthest(of: missing).map { .trying($0, lock: access.lock(on: $0)) }
        }
        pleased += 1
    }

    private func change(_ change: (inout Outfit) -> [String]) {
        var outfit = store.outfit
        let off = change(&outfit)
        store.outfit = outfit
        fitting = nil
        withAnimation(.smooth) { note = off.isEmpty ? nil : .madeRoom(off) }
        pleased += 1
    }
}

extension MascotMood {
    /// How Piru feels when nothing in particular is going on: sleepy at night.
    static func current(at date: Date = DebugClock.now, calendar: Calendar = .current) -> MascotMood {
        let hour = calendar.component(.hour, from: date)
        return hour >= 23 || hour < 6 ? .sleepy : .calm
    }
}

/// What the stage has to say about the last tap.
private enum WardrobeNote: Equatable {
    case madeRoom([String])
    case trying(WardrobeCatalog.Piece, lock: WardrobeAccess.Lock?)

    static func == (lhs: WardrobeNote, rhs: WardrobeNote) -> Bool {
        switch (lhs, rhs) {
        case let (.madeRoom(a), .madeRoom(b)): a == b
        case let (.trying(a, _), .trying(b, _)): a.id == b.id
        default: false
        }
    }
}

private struct WardrobeNoteLabel: View {
    let note: WardrobeNote?
    let openClub: () -> Void

    var body: some View {
        if let note {
            let content = HStack(spacing: Spacing.md) {
                switch note {
                case let .madeRoom(off):
                    let names = off.compactMap { WardrobeCatalog.byID[$0].map { String(localized: $0.title) } }
                    Text("Took off \(names.formatted(.list(type: .and))) to make room.")
                case let .trying(piece, lock):
                    switch lock {
                    case let .pages(pagesToGo):
                        Text("Trying on \(String(localized: piece.title)). Pages to go: \(pagesToGo)")
                    case .pro:
                        Text("Trying on \(String(localized: piece.title)). It comes with Piru Pro.")
                        ClubMark()
                    case .unsold, nil:
                        Text("Trying on \(String(localized: piece.title)).")
                    }
                }
            }
            .captionSecondary()
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.sm)
            .background(Theme.cardBackground, in: Capsule())
            .padding(.bottom, Spacing.sm)
            .transition(.opacity)

            if case .trying(_, lock: .pro) = note {
                Button(action: openClub) { content }
                    .buttonStyle(.plain)
            } else {
                content
            }
        }
    }
}

private struct WardrobeMenu: View {
    let isBare: Bool
    let undress: () -> Void

    @Environment(\.appNavigator) private var navigator

    var body: some View {
        Menu {
            Button("Share Piru", systemImage: "square.and.arrow.up") { navigator.present(.sharePiru) }
            SceneryMenu()
            #if os(iOS)
                Button("App Icon", systemImage: "app") { navigator.present(.appIcons) }
            #endif
            Button("Remove All", systemImage: "hanger", action: undress).disabled(isBare)
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(Text("More Options"))
    }
}

/// Outfits put away under a name, and the way to put this one away.
private struct WardrobeSaved: View {
    let store: OutfitStore
    let wear: (Outfit.Saved) -> Void

    @Environment(\.appNavigator) private var navigator
    @State private var isNaming = false
    @State private var name = ""

    private enum Metrics {
        static let picture: CGFloat = 64
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.lg) {
                Button {
                    if PiruClub.isOpen { isNaming = true } else { navigator.present(.club(lead: .wardrobe)) }
                } label: {
                    VStack(spacing: Spacing.xs) {
                        Image(systemName: "plus").font(.title2).foregroundStyle(Theme.accent).frame(width: Metrics.picture, height: Metrics.picture)
                        Text("Save Outfit").font(.caption.weight(.medium)).lineLimit(1)
                        if !PiruClub.isOpen { ClubMark() }
                    }
                    .padding(Spacing.md)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .themeCard(cornerRadius: Theme.CornerRadius.container)
                .disabled(store.outfit.pieces.isEmpty)
                ForEach(store.outfit.saved) { saved in
                    Button { wear(saved) } label: {
                        VStack(spacing: Spacing.xs) {
                            MascotPicture(outfit: Outfit(pieces: saved.pieces, choices: saved.choices, capsule: saved.capsule), side: Metrics.picture)
                            Text(verbatim: saved.name).font(.caption.weight(.medium)).lineLimit(1)
                        }
                        .padding(Spacing.md)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .themeCard(cornerRadius: Theme.CornerRadius.container)
                    .contextMenu {
                        Button("Delete", systemImage: "trash", role: .destructive) { store.outfit.saved.removeAll { $0.id == saved.id } }
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .alert("Save Outfit", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { name = "" }
            Button("Save", action: save)
        }
    }

    private func save() {
        let outfit = store.outfit, trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        store.outfit.saved.append(Outfit.Saved(
            name: trimmed.isEmpty ? String(localized: "Outfit \(outfit.saved.count + 1)") : trimmed,
            pieces: outfit.pieces, choices: outfit.choices.filter { outfit.wears($0.key) }, capsule: outfit.capsule,
        ))
        name = ""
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
        case .looks: "Outfits"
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
    let access: WardrobeAccess
    let toggle: (String) -> Void
    let wear: (WardrobeCatalog.Look) -> Void
    let dye: (String) -> Void

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: Spacing.lg)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: Spacing.lg) {
            switch shelf {
            case .looks:
                // A look shows when every piece of it does, and waits for the one furthest away.
                ForEach(WardrobeCatalog.shared.looks.filter { $0.pieces.allSatisfy(access.shows) }) { look in
                    WardrobeTile(
                        title: WardrobeNames.looks[look.name], outfit: dressed(in: look), isWorn: Set(look.pieces) == Set(outfit.pieces),
                        lock: access.furthest(of: look.pieces).flatMap(access.lock),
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
                ForEach(WardrobeCatalog.shared.pieces.filter { $0.slot == shelf.slot && access.shows($0) }) { piece in
                    WardrobeTile(
                        title: piece.title, outfit: outfit, piece: piece.id, isWorn: outfit.wears(piece.id),
                        lock: access.lock(on: piece),
                    ) { toggle(piece.id) }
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
    /// What the piece still takes, or `nil` for one that can be worn.
    var lock: WardrobeAccess.Lock?
    let action: () -> Void

    private enum Metrics {
        static let picture: CGFloat = 84
        static let ring: CGFloat = 2
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: Spacing.xs) {
                MascotPicture(outfit: outfit, piece: piece, side: Metrics.picture)
                    .opacity(lock == nil ? 1 : 0.55)
                if let title {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2, reservesSpace: lock == nil)
                }
                switch lock {
                case let .pages(pagesToGo):
                    Label { Text(pagesToGo, format: .number) } icon: { Image(systemName: "lock.fill") }
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                        .accessibilityLabel(Text("Pages to go: \(pagesToGo)"))
                case .pro:
                    ClubMark()
                case .unsold, nil:
                    EmptyView()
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
                        Button {
                            choice.color = tint.name
                        } label: {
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

    private func color(_ index: Int) -> Color {
        switch tint.swatch[index] {
        case let .color(p3):
            return p3.color
        case let .role(name):
            // The capsule's colors are linear light, for the renderer; SwiftUI takes them encoded.
            let linear = WardrobeCatalog.shared.capsule(OutfitStore.shared.outfit.capsule).color(name) ?? .one
            return P3Color(red: Self.encoded(linear.x), green: Self.encoded(linear.y), blue: Self.encoded(linear.z)).color
        }
    }

    /// The transfer curve Display P3 shares with sRGB.
    private static func encoded(_ linear: Float) -> Double {
        let v = Double(min(max(linear, 0), 1))
        return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }
}

/// The way into the Diary from Tools: Piru as they are dressed today.
struct DiaryToolCard: View {
    @State private var store = OutfitStore.shared

    private enum Metrics {
        static let picture: CGFloat = 104
    }

    var body: some View {
        GlanceCard(icon: "heart", title: Text("Diary"), route: .diary) {
            HStack(spacing: Spacing.xl) {
                MascotPicture(outfit: store.drawn, side: Metrics.picture)
                Text("Daily check-ins and Piru’s wardrobe")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
