import SwiftData
import SwiftUI

/// The Library tab's browse surface: a flow of bold effect-family cards.
/// Single cards push straight to a substance list; umbrella cards expand in
/// place into their sub-classes.
struct LibraryBrowseView: View {
    @Query(sort: \FavoriteSubstance.createdAt, order: .reverse) private var favorites: [FavoriteSubstance]
    @State private var profileStore = UserProfileStore.shared
    @State private var expanded: Set<String> = []

    /// Resolved once the batch cache is warm, not per `body`. `visibleFamilies`
    /// calls `SubstanceLibrary.substances(in:)` for ~12 families and
    /// `favoriteSubstances` does a lookup per favorite — both are batch-cache
    /// dict hits once warm, but recomputing them on every body pass (and risking
    /// a cold full resolve on the main thread the first time) is wasted work.
    @State private var visibleFamilies: [LibraryFamily] = []
    @State private var favoriteSubstances: [Substance] = []
    /// Gates the card flow on the batch cache being warm, so the screen never
    /// flashes a half-built list (or pays a cold resolve in `body`). The browse
    /// data resolves off-main on its own connection, so this placeholder is
    /// brief — and it never blocks the rest of the UI.
    @State private var loaded = false

    private var modeBinding: Binding<LibraryMode> {
        Binding(
            get: { profileStore.libraryMode },
            set: { newMode in
                withAnimation(.snappy(duration: 0.25)) {
                    expanded.removeAll()
                    profileStore.setLibraryMode(newMode)
                }
            },
        )
    }

    var body: some View {
        ScrollView {
            if loaded {
                LazyVStack(spacing: Spacing.xl) {
                    Picker("Library Mode", selection: modeBinding) {
                        ForEach(LibraryMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel(Text("Library Mode"))

                    LibraryYoursCard(
                        favorites: favoriteSubstances,
                        isExpanded: expanded.contains("yours"),
                        toggle: { toggle("yours") },
                    )
                    ForEach(visibleFamilies) { family in
                        LibraryFamilyCard(
                            family: family,
                            isExpanded: expanded.contains(family.id),
                            toggle: { toggle(family.id) },
                        )
                    }
                }
                .padding(.horizontal, Spacing.xxl)
                .padding(.top, Spacing.xs)
                .padding(.bottom, 28)
            } else {
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
            }
        }
        .themedPage()
        .task(id: profileStore.libraryMode) {
            // Resolve against the warmed batch cache so the category counts
            // and favorite lookups are dict hits, not a cold main-thread resolve.
            await SubstanceStore.shared.ensureAllLoaded()
            // Families with empty sub-classes / single cards pruned, so a category
            // with nothing browsable never shows a dead card.
            visibleFamilies = LibraryFamily.browsable(for: profileStore.libraryMode)
            // Warm each card's exemplar line here (in the task) rather than on
            // first render: resolving it materializes the source's whole
            // substance list, so doing it per card inside `body` would repeat
            // that for every card on every render. After this the cards just
            // read the memo.
            for family in visibleFamilies {
                _ = LibraryFamily.exemplars(for: family.source)
            }
            rebuildFavorites()
            loaded = true
        }
        .onChange(of: favoritesSignature) { rebuildFavorites() }
    }

    /// Favorite identities, not just `count`, so a same-count swap still rebuilds
    /// the resolved favorite cards.
    private var favoritesSignature: Int {
        var hasher = Hasher()
        for favorite in favorites {
            hasher.combine(favorite.substance)
        }
        return hasher.finalize()
    }

    private func rebuildFavorites() {
        // The card shows titles and a count, so the batch shell serves it; the
        // full resolve covers custom-only favorites the batch cache lacks.
        favoriteSubstances = favorites.compactMap {
            SubstanceLibrary.shell($0.substance) ?? SubstanceLibrary.resolveFull($0.substance)
        }
    }

    private func toggle(_ id: String) {
        withAnimation(.snappy(duration: 0.3)) {
            if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        }
    }
}

// MARK: - Gradient Surface

/// The Library's signature card surface: a category-tinted diagonal gradient
/// with a faint hero graphic (molecule or glyph) bleeding off the top-trailing
/// edge, rounded and shadowed. Shared by the family cards, the favorites card,
/// and the Search screen's class mini-cards so the recipe lives in one place.
struct FamilyGradientCard<Hero: View, Content: View>: View {
    let color: Color
    var cornerRadius: CGFloat = 22
    var padding: CGFloat = 16
    @ViewBuilder var hero: () -> Hero
    @ViewBuilder var content: () -> Content

    var body: some View {
        let skin = SkinStore.shared.current
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content()
            // White text on a light gradient. The colors are deliberately vivid
            // and ungated (see `design-system/color/build_l2_scales.py`), so
            // legibility comes from lifting the text off the fill rather than
            // from darkening the fill — which for orange and green means brown.
            // Same treatment the count and chevron already used, a touch
            // stronger since this carries the title and blurb.
            .shadow(color: .black.opacity(0.32), radius: 3, x: 0, y: 1)
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topTrailing) { hero() }
            .background(
                LinearGradient(
                    colors: [color, color.mix(with: .white, by: 0.35)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing,
                ),
            )
            .clipShape(shape)
            .modifier(FamilyGradientCardEdge(shape: shape, color: color, surface: skin.surface))
    }
}

extension View {
    /// Holds a gradient card's blurb to `width` so it stays clear of the hero
    /// graphic at the card's top-trailing corner. At accessibility sizes the
    /// blurb takes the card's full width: held to the column it wrapped to a
    /// word or two per line, and the hero is decoration it may run over.
    func cardBlurbWidth(_ width: CGFloat) -> some View {
        modifier(CardBlurbWidth(width: width))
    }
}

private struct CardBlurbWidth: ViewModifier {
    let width: CGFloat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content.frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? nil : width, alignment: .leading)
    }
}

/// The gradient card's edge, by skin: the soft tinted drop shadow the app
/// shipped with, or the edged skin's stroke and hard offset shadow — the same
/// treatment as every other card, so the gradient tiles stop reading as
/// imports from another app.
private struct FamilyGradientCardEdge: ViewModifier {
    let shape: RoundedRectangle
    let color: Color
    let surface: SkinSurface

    func body(content: Content) -> some View {
        switch surface {
        case .glass:
            #if os(Android)
                // Blurred drop shadows allocate an offscreen buffer per tile on Android.
                content
            #else
                content.shadow(color: color.opacity(0.3), radius: 10, x: 0, y: 5)
            #endif
        case let .soft(_, _, glowRadius):
            content.shadow(color: color.opacity(0.45), radius: glowRadius, x: 0, y: 5)
        case .frosted:
            content.shadow(color: color.opacity(0.35), radius: 10, x: 0, y: 5)
        case let .paper(stroke, _):
            content.overlay(shape.stroke(stroke.opacity(Theme.Opacity.emphasis), lineWidth: 1))
        case let .neon(stroke, glow):
            content
                .overlay(shape.stroke(stroke, lineWidth: 1.5))
                .shadow(color: glow.opacity(0.45), radius: 8)
        case let .edged(stroke, strokeWidth, shadow, shadowOffset):
            content
                .background(shape.fill(shadow).offset(shadowOffset))
                .overlay(shape.stroke(stroke, lineWidth: strokeWidth))
        }
    }
}

// MARK: - Family Card

/// One family card. Single families are a single navigation link; umbrella
/// families grow in place — their chips slide down and enlarge into described,
/// tappable sub-rows within the same gradient surface.
private struct LibraryFamilyCard: View {
    let family: LibraryFamily
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        if family.isUmbrella {
            umbrella
        } else if let source = family.source {
            RouteLink(source.route) {
                surface {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        header(count: groupCount)
                        if family.highlightsRisk {
                            riskBadge.padding(.top, 5)
                        } else {
                            exemplarsLine.padding(.top, 5)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var umbrella: some View {
        surface {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Button(action: toggle) {
                    header(count: umbrellaCount, chevronPointsDown: isExpanded)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))

                if isExpanded {
                    VStack(spacing: Spacing.md) {
                        ForEach(family.subclasses) { sub in
                            RouteLink(sub.route) {
                                FamilySubRow(
                                    icon: sub.icon,
                                    title: Text(sub.title),
                                    blurb: Text(sub.blurb),
                                    count: LibraryFamily.count(for: sub.source),
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    // Scale+fade grows the rows in place as a transform — the laid-out
                    // views never re-flow mid-flight (which is what made the matched-
                    // geometry morph flash a one-line description at the boundary).
                    .transition(.scale(scale: 0.92, anchor: .top).combined(with: .opacity))
                } else {
                    FlowLayout(spacing: Spacing.sm) {
                        ForEach(family.subclasses) { sub in
                            chip(sub)
                        }
                    }
                    .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
                }
            }
        }
    }

    // MARK: Pieces

    /// The class cards carry no blurb: the title and the example names say what
    /// the class holds.
    private func header(count: Int?, chevronPointsDown: Bool = false) -> some View {
        FamilyCardHeader(
            title: FamilyCardTitle(icon: family.icon, title: Text(family.title)),
            count: count,
            chevronPointsDown: chevronPointsDown,
        )
    }

    /// An umbrella's size: the sum of its sub-classes' counts, the same numbers
    /// its sub-rows show when open.
    private var umbrellaCount: Int {
        let standard = SubstanceLibrary.categorySummary()
        let medical = SubstanceStore.shared.medicalCategorySummary()
        return family.subclasses.reduce(0) {
            $0 + LibraryFamily.count(for: $1.source, standardSummary: standard, medicalSummary: medical)
        }
    }

    /// Substance count for a single navigating card (nil for umbrellas). Reads
    /// the cheap histogram for categories so a card's count never forces the
    /// full per-category `Substance` materialization.
    private var groupCount: Int? {
        family.source.map { LibraryFamily.count(for: $0) }
    }

    /// Two example names, or one when the pair would not fit whole beside the
    /// hero graphic: a name is never cut mid-word.
    private var exemplarsLine: some View {
        let names = LibraryFamily.exemplars(for: family.source)
        return ViewThatFits(in: .horizontal) {
            exemplarText(names)
            exemplarText(Array(names.prefix(1)))
        }
        .frame(maxWidth: 240, alignment: .leading)
    }

    private func exemplarText(_ names: [String]) -> some View {
        Text(verbatim: names.joined(separator: " · "))
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.legibleOpacity(0.92))
            .lineLimit(1)
            .fixedSize()
    }

    private var riskBadge: some View {
        Label("Highest overdose risk", systemImage: "exclamationmark.triangle.fill")
            .font(.caption2.weight(.bold))
            .textCase(CapsuleChipSize.compact.wordCase)
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.black.opacity(0.22), in: skinChipShape())
    }

    private func chip(_ sub: LibrarySubclass) -> some View {
        Text(sub.title)
            .font(.caption.weight(.semibold))
            .textCase(CapsuleChipSize.compact.wordCase)
            .foregroundStyle(.white)
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, 5)
            .background(.black.opacity(0.20), in: skinChipShape())
    }

    // MARK: Surface

    private func surface(@ViewBuilder _ content: @escaping () -> some View) -> some View {
        FamilyGradientCard(color: family.color) {
            // Anchored to the header (top-trailing in both states with one fixed
            // offset) so expanding doesn't slide it down — only the card grows
            // beneath it. Faint, lightly blurred when expanded so the rows read.
            MoleculeView(key: family.molecule)
                .frame(width: 178, height: 178)
                .opacity(isExpanded ? 0.16 : 0.28)
                .blur(radius: isExpanded ? 3 : 0)
                .offset(x: 20, y: -16)
        } content: {
            content()
        }
    }
}

// MARK: - Card Header

/// The title block that opens a gradient card: glyph, title and, when the card
/// has one, a blurb held clear of the hero graphic.
struct FamilyCardTitle: View {
    let icon: String
    let title: Text
    var blurb: Text?
    var blurbWidth: CGFloat = 210
    var blurbTopPadding: CGFloat = 0

    /// Reading `dynamicTypeSize` re-evaluates `Font.piru(size:relativeTo:)`
    /// whenever Dynamic Type changes so card headings always scale above subtitles and chips.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.white)
                .frame(height: 28, alignment: .leading)
                .accessibilityHidden(true)
            title
                .font(.piru(size: 20, weight: .bold, relativeTo: .title3))
                .foregroundStyle(.white)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                .fixedSize(horizontal: false, vertical: true)
            if let blurb {
                blurb
                    .font(.footnote)
                    .foregroundStyle(.white.legibleOpacity(0.93))
                    .fixedSize(horizontal: false, vertical: true)
                    .cardBlurbWidth(blurbWidth)
                    .padding(.top, blurbTopPadding)
            }
        }
    }
}

/// A Library card's header: the title block, then the trailing count and
/// chevron. The chevron points right on every card — fixed on cards that push
/// a screen (Apple's "navigates" cue), turning down while an expand-in-place
/// card is open. The expanded card's pushing sub-rows keep their own right
/// chevron.
private struct FamilyCardHeader: View {
    let title: FamilyCardTitle
    /// Group size, like the inner sub-rows show. Only on navigating cards:
    /// expand-in-place cards reveal their sub-rows' own counts.
    var count: Int?
    var chevronPointsDown = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            title
            Spacer(minLength: 8)
            HStack(spacing: Spacing.sm) {
                if let count {
                    Text("\(count)")
                        .sectionLabel()
                        .monospacedDigit()
                        .foregroundStyle(.white.legibleOpacity(0.9))
                }
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white.legibleOpacity(0.9))
                    .rotationEffect(.degrees(chevronPointsDown ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .padding(.top, Spacing.xs)
            // Lift the count/chevron off the hero graphic behind them.
            .shadow(color: .black.opacity(0.22), radius: 2.5, x: 0, y: 1)
        }
    }
}

// MARK: - Sub-row

/// One row of an expanded card: an icon tile, title and one-line blurb, the
/// count, and a trailing chevron so it reads as tappable.
private struct FamilySubRow: View {
    let icon: String
    let title: Text
    let blurb: Text
    let count: Int

    var body: some View {
        HStack(spacing: Spacing.xl) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(.white.opacity(0.24), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                title
                    .sectionLabel()
                    .foregroundStyle(.white)
                blurb
                    .font(.caption2)
                    .foregroundStyle(.white.legibleOpacity(0.85))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Text("\(count)")
                .sectionLabel()
                .foregroundStyle(.white.legibleOpacity(0.92))
                .monospacedDigit()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.legibleOpacity(Theme.Opacity.strong))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity)
        .background(.white.opacity(0.17), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(.white.opacity(Theme.Opacity.tintActive), lineWidth: 0.5),
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Yours Card (favorites · colors · custom substances · custom units)

/// The user's own layer over the library as one umbrella card in the family
/// style: a gradient surface with a star hero that expands in place into four
/// sub-rows — favorites, substance colors, custom substances, custom units — each pushing its
/// own list. Always present, counts included, so each row has somewhere to go
/// before it has anything to count.
private struct LibraryYoursCard: View {
    let favorites: [Substance]
    let isExpanded: Bool
    let toggle: () -> Void

    @Query(sort: \SubstanceColor.substance) private var substanceColors: [SubstanceColor]
    @Environment(\.profileDirectory) private var directory

    /// Raspberry — distinct from the warm Stimulants orange and the cool Common blue.
    private static let accent = Color(red: 0.85, green: 0.26, blue: 0.47)

    private var customCount: Int {
        CustomSubstanceStore.shared.all.count
    }

    /// The rows a linked profile shows leave out what only the owner's own journals keep.
    private var rows: [YoursRow] {
        directory.showsLinkedProfile ? allRows.filter { !$0.route.keepsOwnRecords } : allRows
    }

    private var allRows: [YoursRow] {
        [
            .init(
                id: "favorites",
                icon: "star.fill",
                title: "Favorites",
                blurb: favorites.isEmpty
                    ? Text("Star a substance to keep it here")
                    : Text(verbatim: favorites.prefix(3).map(\.displayTitle).joined(separator: " · ")),
                count: favorites.count,
                route: .libraryFavorites,
            ),
            .init(
                id: "colors",
                icon: "paintpalette.fill",
                title: "Colors",
                blurb: Text("A color for every substance you log"),
                count: substanceColors.count,
                route: .libraryColors,
            ),
            .init(
                id: "custom",
                icon: "sparkles",
                title: "Custom Substances",
                blurb: Text("Substances you added or customized"),
                count: customCount,
                route: .libraryCustom,
            ),
            .init(
                id: "units",
                icon: "ruler.fill",
                title: "Custom Units",
                blurb: Text("Units you defined for your doses"),
                count: CustomUnitStore.shared.all.count,
                route: .libraryUnits,
            ),
        ]
    }

    var body: some View {
        FamilyGradientCard(color: Self.accent) {
            Image(systemName: "star.fill")
                .font(.system(size: 152))
                .foregroundStyle(.white.opacity(isExpanded ? 0.08 : 0.16))
                .rotationEffect(.degrees(8))
                .offset(x: 30, y: -18)
                .accessibilityHidden(true)
        } content: {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Button(action: toggle) {
                    FamilyCardHeader(
                        title: FamilyCardTitle(icon: "person.crop.circle.fill", title: Text("Yours")),
                        chevronPointsDown: isExpanded,
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))

                if isExpanded {
                    VStack(spacing: Spacing.md) {
                        ForEach(rows) { row in
                            RouteLink(row.route) {
                                FamilySubRow(icon: row.icon, title: Text(row.title), blurb: row.blurb, count: row.count)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .transition(.scale(scale: 0.92, anchor: .top).combined(with: .opacity))
                } else if let summary {
                    // One line of text: the folded card is a single button, so
                    // its counts must not look like separate ones.
                    Text(summary)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.legibleOpacity(0.92))
                        .transition(.opacity)
                }
            }
        }
    }

    /// "4 favorites · 8 colors", leaving out every row at zero; nil when all are.
    private var summary: String? {
        let parts = rows.filter { $0.count > 0 }.map(\.countPhrase)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// One row of the Yours card: its chip when folded, its sub-row when open.
private struct YoursRow: Identifiable {
    let id: String
    let icon: String
    let title: LocalizedStringKey
    let blurb: Text
    let count: Int
    let route: PushRoute

    /// The count with its noun, inflected: "1 favorite", "8 colors".
    var countPhrase: String {
        switch id {
        case "favorites": String(inflecting: "^[\(count) favorite](inflect: true)")
        case "colors": String(inflecting: "^[\(count) color](inflect: true)")
        case "custom": String(inflecting: "^[\(count) custom substance](inflect: true)")
        default: String(inflecting: "^[\(count) custom unit](inflect: true)")
        }
    }
}
