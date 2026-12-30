import SwiftUI

/// The Skins sheet: a short panel over the app, opened from the `•••` menu on
/// every tab, from the Tools tab's Skins card, and once by the app itself.
///
/// Trying a skin on re-dresses the whole app, so the best preview of a skin is
/// the app itself: the panel leaves the screen behind it in view, undimmed and
/// still scrollable, and the person watches their own journal change as the
/// carousel moves. Pulled up to full height, the same list goes on to every
/// skin at once.
struct SkinsSheet: View {
    @State private var detent: PresentationDetent = Self.opening
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    /// Tall enough for the carousel, its caption, its dots, its button, and
    /// two-line footer caption clear of the home indicator on 390pt phones.
    private static let panel: PresentationDetent = .height(480)

    private static var opening: PresentationDetent {
        #if DEBUG
            if SkinsStudioShot.wanted { return .large }
        #endif
        return panel
    }

    var body: some View {
        NavigationStack {
            SkinsView(isExpanded: detent == .large) { detent = .large }
        }
        .accessibilityAddTraits(.isModal)
        .presentationDetents([Self.panel, .large], selection: $detent)
        .presentationBackgroundInteraction(.enabled(upThrough: Self.panel))
        .onAppear { SkinsPickerRecord.markSeen() }
        // The grid under the panel shows every skin at once; their pictures
        // are made while the panel is being looked at.
        .task(id: colorScheme) {
            await SkinPreviewTimeline.shared.warm(dark: colorScheme == .dark, scale: displayScale)
        }
        // A skin that was only being looked at comes off when the sheet goes.
        .onDisappear { SkinStore.shared.tryOn(nil) }
    }
}

#if DEBUG
    /// Set by the screenshot tour's `skins-studio` screen: the sheet opens at
    /// full height, scrolled to the Kaleidoscope's controls, which sit below
    /// what the panel shows.
    @MainActor
    enum SkinsStudioShot {
        static var wanted = false
    }
#endif

/// Whether this person has had the Skins picker in front of them. The app
/// raises it once for whoever has not (``LaunchSheetModifier``).
enum SkinsPickerRecord {
    static var seen: Bool {
        Defaults[.skinsPickerSeen]
    }

    static func markSeen() {
        Defaults[.skinsPickerSeen] = true
    }
}

/// How the full-height picker lays every skin out.
enum SkinGridLayout: String, CaseIterable, Identifiable, Sendable {
    /// Pictures only, four across: all of them in one screen.
    case grid
    /// Two across, each with its name and what it costs.
    case large
    /// One row each.
    case list

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .grid: "Grid"
        case .large: "Large"
        case .list: "List"
        }
    }

    var systemImage: String {
        switch self {
        case .grid: "square.grid.3x3"
        case .large: "rectangle.grid.2x2"
        case .list: "list.bullet"
        }
    }

    fileprivate var columns: Int {
        switch self {
        case .grid: 4
        case .large: 2
        case .list: 1
        }
    }
}

/// The picker with the skin in front, then every skin at once, the shop, and
/// the decoration and light/dark settings. The picker fits the panel; the rest
/// scrolls under it.
struct SkinsView: View {
    /// Whether the sheet stands at full height.
    let isExpanded: Bool
    /// Pulls the sheet up to full height.
    let expand: () -> Void

    @State private var skins = SkinStore.shared
    @State private var shop = SkinShop.shared
    @State private var focused: Skin = {
        #if DEBUG
            if SkinsStudioShot.wanted { return .kaleidoscope }
        #endif
        return SkinStore.shared.current
    }()
    /// Whether the carousel and its button are on screen. Once they scroll
    /// away, the bar at the foot of the sheet stands in for them.
    @State private var wardrobeVisible = true
    /// Set by the All Skins button, so the list goes to the grid once the
    /// sheet has grown.
    @State private var opensGrid = false
    @AppStorage(.skinsGridLayout) private var layout: SkinGridLayout
    @Environment(\.appNavigator) private var navigator

    private enum Anchor {
        static let offer = "offer"
        static let studio = "studio"
        static let grid = "grid"
    }

    private var showsOffer: Bool {
        shop.ownsEverything || shop.everythingProduct != nil
    }

    /// The row the All Skins button brings to the top: the offer that sits
    /// over the grid, so the grid's header lands under it and in view. A
    /// section header cannot be scrolled to, only a row.
    private var allSkinsTarget: AnyHashable {
        if showsOffer { Anchor.offer } else if layout == .list { Skin.available[0] } else { Anchor.grid }
    }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                Group {
                    Section {
                        SkinWardrobe(focused: $focused, use: wear, cardWidth: Self.panelCardWidth)
                            .onScrollVisibilityChange(threshold: 0.3) { wardrobeVisible = $0 }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    } footer: {
                        Text("Substance colors, timeline, and charts stay the same.")
                            .padding(.horizontal, skins.current.decorations?.scene.veilsDepth == true ? Spacing.sm : 0)
                            .padding(.vertical, skins.current.decorations?.scene.veilsDepth == true ? Spacing.xxs : 0)
                            .background {
                                if skins.current.decorations?.scene.veilsDepth == true {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(skins.current.background.opacity(0.82))
                                }
                            }
                            .wrappingFooter()
                    }

                    // Under the carousel and its button, so a change shows in
                    // the card and on the app behind the sheet as it is made.
                    if focused == .kaleidoscope {
                        Section {
                            KaleidoscopeColorRows().id(Anchor.studio)
                        } header: {
                            Text("Colors")
                        }
                        Section {
                            KaleidoscopePatternRows()
                        } header: {
                            Text("Pattern")
                        }
                    }

                    // What the skin in use is set to, over the shelf of all of them:
                    // under it they are a long scroll away.
                    //
                    // Always in the list, switched off for a skin with nothing to
                    // decorate. Rows that come and go with the skin in front resize
                    // the list under the carousel while it is being swiped.
                    Section {
                        Toggle(isOn: decorationsBinding) {
                            Label("Decorations", systemImage: "sparkles")
                        }
                        .tint(Theme.accent)
                        .disabled(skins.current.decorations == nil)
                    } footer: {
                        Text("Background stars, hearts, and stickers. Off automatically with Reduce Motion.")
                            .wrappingFooter()
                    }

                    Section {
                        Picker(selection: colorSchemeBinding) {
                            ForEach(SkinColorScheme.allCases) { scheme in
                                Text(scheme.displayName).tag(scheme)
                            }
                        } label: {
                            Label("Appearance", systemImage: "circle.lefthalf.filled")
                        }
                        .pickerStyle(.menu)
                    } footer: {
                        Text("Every skin supports light and dark modes. Follow System matches your device setting.")
                            .wrappingFooter()
                    }

                    if showsOffer {
                        Section { SkinEverythingOffer().id(Anchor.offer) }
                    }

                    Section {
                        if layout == .list {
                            ForEach(Skin.available) { skin in
                                SkinListRow(skin: skin, isFocused: skin == focused) { select(skin) }
                            }
                        } else {
                            SkinGrid(columns: layout.columns, showsCaptions: layout == .large, focused: focused, select: select)
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                                .id(Anchor.grid)
                        }
                    } header: {
                        HStack {
                            Text("All Skins")
                            Spacer()
                            Picker("Layout", selection: $layout) {
                                ForEach(SkinGridLayout.allCases) { layout in
                                    Image(systemName: layout.systemImage)
                                        .accessibilityLabel(Text(layout.title))
                                        .tag(layout)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: Self.layoutPickerWidth)
                        }
                    } footer: {
                        if shop.handover.channel == .testFlight {
                            Text("Paid skins are in the App Store version. You can still try any of them on here.")
                                .wrappingFooter()
                        } else {
                            Text("Buy once, keep forever. Skins keep Piru independent: no ads, no subscription, and every feature free.")
                                .wrappingFooter()
                        }
                    }

                    Section {
                        SkinRestoreButton()
                        if shop.handover.channel.redeemsCodes { SkinRedeemButton() }
                    }

                    // Last, so that it arriving with a partner's skin moves nothing
                    // above it.
                    if let partner {
                        Section {
                            Link(destination: partner.url) {
                                Label { Text(partner.title) } icon: { Image(systemName: "hexagon") }
                                    .font(.footnote)
                                    .foregroundStyle(Theme.secondaryLabel)
                            }
                        }
                    }
                }
                .listRowBackground(CardBackground())
            }
            .contentMargins(.top, 0, for: .scrollContent)
            .scrollContentBackground(.hidden)
            // Keyed on `skins.current` so switching away from a photo scene like
            // Gatsby discards its async Canvas texture on the same frame its
            // StainedGlass veil lifts, preventing raw photo bleed behind text.
            .background {
                SkinBackdrop()
                    .id(skins.current)
                    .ignoresSafeArea()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isExpanded, !wardrobeVisible {
                    SkinActionBar(skin: focused, use: wear)
                }
            }
            #if DEBUG
            .task {
                guard SkinsStudioShot.wanted else { return }
                SkinsStudioShot.wanted = false
                focused = .kaleidoscope
                skins.tryOn(.kaleidoscope)
                try? await Task.sleep(for: .milliseconds(700))
                proxy.scrollTo(Anchor.studio, anchor: .top)
                // As after a person's own scroll: see `opensGrid` below.
                wardrobeVisible = false
            }
            #endif
            .onChange(of: isExpanded) { _, expanded in
                guard expanded, opensGrid else { return }
                opensGrid = false
                withAnimation { proxy.scrollTo(allSkinsTarget, anchor: .top) }
                // The jump takes the carousel out of the list without a
                // visibility change being reported for it.
                wardrobeVisible = false
            }
        }
        .navigationTitle("Skins")
        // A large title would cost the panel a fifth of its height.
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    navigator.dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel(Text("Close"))
            }
            if !isExpanded {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        opensGrid = true
                        expand()
                    } label: {
                        Image(systemName: "square.grid.2x2")
                    }
                    .accessibilityLabel(Text("All Skins"))
                }
            }
        }
    }

    /// Small enough that the carousel, its caption, its dots, its button, and
    /// footer caption fit the panel at 390pt width without clipping.
    private static let panelCardWidth: CGFloat = 118
    private static let layoutPickerWidth: CGFloat = 132

    /// Puts a skin from the grid in front and on the app. The carousel may be
    /// scrolled out of the list by then, so the try-on cannot wait for it.
    private func select(_ skin: Skin) {
        focused = skin
        skins.tryOn(skin)
    }

    /// Closes the sheet, then wears the skin. Choosing a skin re-creates the
    /// app's root so navigation bars pick up the new title face, and a sheet
    /// still open across that comes back at full height — so it goes first.
    private func wear(_ skin: Skin) {
        navigator.dismiss()
        skins.setSkin(skin)
    }

    /// The encyclopedia a partnership skin is drawn from, and where it lives.
    private var partner: (title: LocalizedStringResource, url: URL)? {
        switch skins.current {
        case .doseWiki: ("In partnership with dose.wiki ↗", URL(string: "https://dose.wiki")!)
        case .substanceWiki: ("In partnership with substance.wiki ↗", URL(string: "https://substance.wiki")!)
        default: nil
        }
    }

    private var decorationsBinding: Binding<Bool> {
        Binding(
            get: { skins.decorationsEnabled },
            set: { skins.setDecorationsEnabled($0) },
        )
    }

    private var colorSchemeBinding: Binding<SkinColorScheme> {
        Binding(
            get: { skins.colorScheme },
            set: { skins.setColorScheme($0) },
        )
    }
}

// MARK: - Every skin at once

/// Every skin as a tile, `columns` across.
///
/// Plain stacks rather than a lazy grid: the whole grid is one self-sizing
/// `List` row, where a lazy grid leaves rows undrawn after its column count
/// changes, and eighteen tiles are few enough to build at once.
private struct SkinGrid: View {
    let columns: Int
    let showsCaptions: Bool
    let focused: Skin
    let select: (Skin) -> Void

    @State private var width: CGFloat = 0

    private enum Metrics {
        static let spacing: CGFloat = 10
        static let rowSpacing: CGFloat = 14
        /// Keeps the outer column's selection stroke clear of the inset-grouped
        /// list section clip mask on all four sides.
        static let edgeInset: CGFloat = 3
    }

    private var rows: [[Skin]] {
        let skins = Skin.available
        return stride(from: 0, to: skins.count, by: columns).map { Array(skins[$0 ..< min($0 + columns, skins.count)]) }
    }

    var body: some View {
        let tile = max(0, (width - Metrics.edgeInset * 2 - Metrics.spacing * CGFloat(columns - 1)) / CGFloat(columns))
        VStack(alignment: .leading, spacing: Metrics.rowSpacing) {
            if tile > 0 {
                ForEach(rows, id: \.first) { row in
                    HStack(alignment: .top, spacing: Metrics.spacing) {
                        ForEach(row) { skin in
                            SkinTile(skin: skin, width: tile, isFocused: skin == focused, showsCaption: showsCaptions) {
                                select(skin)
                            }
                        }
                    }
                }
            }
        }
        .padding(Metrics.edgeInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }
}

/// One skin in the grid: its miniature, ringed when it is the one in front,
/// with a mark for the skin being worn or one still to be bought.
private struct SkinTile: View {
    let skin: Skin
    let width: CGFloat
    let isFocused: Bool
    let showsCaption: Bool
    let action: () -> Void

    private enum Metrics {
        static let ring: CGFloat = 3
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: Spacing.sm) {
                SkinPreviewCard(skin: skin, width: width)
                    .overlay(alignment: .bottomTrailing) {
                        SkinTileMark(skin: skin)
                            .padding(Spacing.sm)
                    }
                    .overlay {
                        if isFocused {
                            RoundedRectangle(cornerRadius: SkinPreviewCard.cornerRadius(width: width), style: .continuous)
                                .strokeBorder(Theme.accent, lineWidth: Metrics.ring)
                        }
                    }
                if showsCaption {
                    VStack(spacing: 0) {
                        Text(skin.displayName)
                            .font(.piru(.subheadline, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        SkinStatus(skin: skin)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isFocused ? .isSelected : [])
    }
}

/// A check on the skin being worn, a lock on one still to be bought.
private struct SkinTileMark: View {
    let skin: Skin
    @State private var skins = SkinStore.shared
    @State private var shop = SkinShop.shared

    var body: some View {
        if let systemImage {
            Image(systemName: systemImage)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(Spacing.xs)
                .background(.black.opacity(0.55), in: Circle())
                .accessibilityHidden(true)
        }
    }

    private var systemImage: String? {
        if skin == skins.chosen { "checkmark" } else if !shop.owns(skin) { "lock.fill" } else { nil }
    }
}

/// One skin as a row: a small miniature, the name, and what it costs.
private struct SkinListRow: View {
    let skin: Skin
    let isFocused: Bool
    let action: () -> Void

    @State private var skins = SkinStore.shared

    private enum Metrics {
        static let thumbnail: CGFloat = 40
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.xl) {
                SkinPreviewCard(skin: skin, width: Metrics.thumbnail)
                    .accessibilityHidden(true)
                Text(skin.displayName)
                    .font(.piru(.body, weight: isFocused ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: Spacing.md)
                if skin == skins.chosen {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                        .accessibilityLabel(Text("Current Skin"))
                }
                SkinStatus(skin: skin)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(CardBackground().overlay { if isFocused { Theme.accent.opacity(0.14) } })
        .accessibilityAddTraits(isFocused ? .isSelected : [])
    }
}

/// The skin in front and its button, at the foot of the full-height sheet
/// while the carousel is scrolled away. A card of glass afloat over the list,
/// like the Journal's dock: a bar from edge to edge is a slab across a wide
/// screen, and runs under an iPhone Duo's vertical bar.
private struct SkinActionBar: View {
    let skin: Skin
    let use: (Skin) -> Void

    private static let cornerRadius: CGFloat = 28

    var body: some View {
        VStack(spacing: Spacing.xs) {
            SkinCaption(skin: skin)
            SkinPrimaryAction(skin: skin, use: use)
                .padding(.horizontal, Spacing.xl)
        }
        .padding(.vertical, Spacing.md)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: Self.cornerRadius))
        .padding(.horizontal, Spacing.lg)
        .padding(.bottom, Spacing.sm)
    }
}
