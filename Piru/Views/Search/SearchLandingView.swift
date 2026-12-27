import SwiftData
import SwiftUI

#if canImport(UIKit)
    import UIKit
#endif

/// Reload trigger pairing search history with the active catalog mode so
/// switching Standard ↔ Medical immediately filters Recently Searched.
private struct SearchedReloadKey: Equatable {
    let names: [String]
    let mode: LibraryMode
}

/// The Search tab's at-rest browse screen (Apple-Music-style): recent searches,
/// recently-taken substances, a Help shortcut, and a grid of class cards. Shown
/// when the search field isn't focused; tapping the field swaps in the focused
/// activity list and raises the keyboard.
///
/// Laid out like the Library tab's browse flow — a `ScrollView` + `LazyVStack`
/// at a flush 16pt gutter — so its cards line up with the Library cards rather
/// than picking up an inset-grouped `List`'s extra section margins.
struct SearchLandingView: View {
    @State private var activity = SearchActivityModel()
    @State private var history = SearchHistoryStore.shared
    @State private var profileStore = UserProfileStore.shared
    @Query(SearchActivityModel.recentDoses(limit: Self.doseLimit)) private var recentEntries: [DoseEntry]

    private static let doseLimit = 3

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                RecentActivityGroups(activity: activity, history: history)
                HelpCard()
                ClassBrowseGroup()
            }
            .padding(.horizontal, Spacing.xxl)
            .padding(.top, Spacing.xs)
            .padding(.bottom, 28)
        }
        .themedPage()
        .task(id: SearchedReloadKey(names: history.recent, mode: profileStore.libraryMode)) {
            await activity.loadSearched(history.recent, mode: profileStore.libraryMode)
        }
        .task(id: DoseLogService.shared.shownRevision) { await activity.loadTaken(from: recentEntries, limit: Self.doseLimit) }
    }
}

/// The focused-empty state: the recent activity (searches + doses) shown above
/// the keyboard once the field has focus but nothing's typed yet — no browse
/// cards (they'd read oddly under the keyboard).
struct SearchActivityList: View {
    @State private var activity = SearchActivityModel()
    @State private var history = SearchHistoryStore.shared
    @State private var profileStore = UserProfileStore.shared
    @Query(SearchActivityModel.recentDoses(limit: Self.doseLimit)) private var recentEntries: [DoseEntry]

    private static let doseLimit = 8

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                RecentActivityGroups(activity: activity, history: history)
            }
            .padding(.horizontal, Spacing.xxl)
            .padding(.top, Spacing.md)
            .padding(.bottom, 28)
        }
        .themedPage()
        .task(id: SearchedReloadKey(names: history.recent, mode: profileStore.libraryMode)) {
            await activity.loadSearched(history.recent, mode: profileStore.libraryMode)
        }
        .task(id: DoseLogService.shared.shownRevision) { await activity.loadTaken(from: recentEntries, limit: Self.doseLimit) }
    }
}

// MARK: - Recent activity

/// What the two recent groups show, resolved off the warm substance cache.
///
/// Loaded from a `.task` on the screen's `ScrollView`, never on the groups
/// themselves: a group with nothing to show is an empty view, SwiftUI attaches
/// no task to an empty view, and a task that is the only thing able to make the
/// group non-empty then never runs — the screen stays blank forever.
@Observable
@MainActor
final class SearchActivityModel {
    /// Substances tapped from past searches, most recent first. Stale names
    /// that no longer resolve are dropped.
    private(set) var searched: [Substance] = []
    /// The most recently taken substances from the dose log.
    private(set) var taken: [Substance] = []

    /// Bounded: enough rows to surface `limit` distinct substances even with
    /// repeats, without faulting the entire dose log on the focus transition.
    static func recentDoses(limit: Int) -> FetchDescriptor<DoseEntry> {
        var descriptor = FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        descriptor.fetchLimit = max(limit * 15, 90)
        descriptor.propertiesToFetch = [\.substance]
        return descriptor
    }

    func loadSearched(_ names: [String], mode: LibraryMode? = nil) async {
        guard !names.isEmpty else {
            searched = []
            return
        }
        await SubstanceStore.shared.ensureAllLoaded()
        let medicalOnly = (mode ?? UserProfileStore.shared.libraryMode) == .medical
        let customs = CustomSubstanceStore.shared
        // Warm batch cache, not the heavy ~21-query resolve — the row only
        // renders name/category/subtitle/isStub, all on the projection.
        searched = names.compactMap { name in
            guard let substance = SubstanceLibrary.lookup(name) else { return nil }
            guard !medicalOnly || substance.isVisibleInMedicalSearch || customs.first(whereName: substance.name) != nil else {
                return nil
            }
            return substance
        }
    }

    func loadTaken(from entries: [DoseEntry], limit: Int) async {
        await SubstanceStore.shared.ensureAllLoaded()
        var seen = Set<String>()
        var result: [Substance] = []
        for entry in entries {
            let key = entry.substance.lowercased()
            if seen.insert(key).inserted, let substance = SubstanceLibrary.lookup(key) {
                result.append(substance)
                if result.count >= limit { break }
            }
        }
        taken = result
    }
}

/// "Recently Searched" (with Clear) and "Recent", each only when it has rows.
private struct RecentActivityGroups: View {
    let activity: SearchActivityModel
    let history: SearchHistoryStore

    var body: some View {
        if !activity.searched.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack {
                    Text("Recently Searched").sectionHeader()
                    Spacer()
                    Button("Clear") { history.clear() }
                        .sectionLabel()
                }
                .padding(.horizontal, Spacing.xs)
                SubstanceRowsCard(substances: activity.searched)
            }
        }
        if !activity.taken.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Recent").sectionHeader().padding(.horizontal, Spacing.xs)
                SubstanceRowsCard(substances: activity.taken)
            }
        }
    }
}

/// A grouped rounded card of substance rows with hairline dividers — the
/// grouped-list look at the library's 16pt gutter (an inset-grouped `List`
/// section would over-inset it). Each row pushes the substance detail.
private struct SubstanceRowsCard: View {
    let substances: [Substance]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(substances.enumerated()), id: \.element.id) { index, substance in
                if index > 0 {
                    Divider().padding(.leading, Spacing.xxl)
                }
                RouteLink(PushRoute.substance(name: substance.name)) {
                    HStack(spacing: Spacing.md) {
                        SubstanceRowView(substance: substance, isPersonalized: CustomSubstanceStore.shared.isPersonalized(substance.name))
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.secondaryLabel)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, Spacing.xxl)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .themeCard(cornerRadius: Theme.CornerRadius.container)
    }
}

// MARK: - Help card

/// Full-width gradient card opening the Help sheet — same surface recipe as the
/// Library class cards.
private struct HelpCard: View {
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        Button { navigator.present(.help) } label: {
            FamilyGradientCard(color: Theme.accent) {
                Image(systemName: "lifepreserver")
                    .font(.system(size: 124, weight: .regular))
                    .foregroundStyle(.white.opacity(0.16))
                    .offset(x: 26, y: -4)
                    .accessibilityHidden(true)
            } content: {
                FamilyCardTitle(
                    icon: "lifepreserver",
                    title: Text("Help & Safety"),
                    blurb: Text("Crisis resources, safety basics, and what's active right now."),
                    blurbWidth: 240,
                    blurbTopPadding: 5,
                )
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Browse by Class

/// Two-per-row mini class cards reusing the Library family palette. Umbrella
/// families expand *in place*: the umbrella card is replaced by a fold-back
/// chevron card (where it was) followed by its sub-class cards — mirroring the
/// Library tab's expand-in-place umbrellas, but in a grid.
private struct ClassBrowseGroup: View {
    @Environment(\.appNavigator) private var navigator
    @Environment(\.opensRecordsBesideList) private var opensRecordsBesideList
    @State private var profileStore = UserProfileStore.shared
    @State private var expandedID: String?
    @State private var families: [LibraryFamily] = []

    private let columns = [
        GridItem(.flexible(), spacing: Spacing.xl),
        GridItem(.flexible(), spacing: Spacing.xl),
    ]

    private var modeBinding: Binding<LibraryMode> {
        Binding(
            get: { profileStore.libraryMode },
            set: { newMode in
                withAnimation(.snappy(duration: 0.25)) {
                    expandedID = nil
                    profileStore.setLibraryMode(newMode)
                }
            },
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack {
                Text("Browse by Class").sectionHeader()
                Spacer()
                Picker("Library Mode", selection: modeBinding) {
                    ForEach(LibraryMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            .padding(.horizontal, Spacing.xs)
            LazyVGrid(columns: columns, spacing: Spacing.xl) {
                ForEach(families) { family in
                    if family.id == expandedID {
                        // Fold-back card sits where the umbrella was, then its
                        // sub-classes follow.
                        ClassMiniCard(color: family.color) {
                            collapse()
                        } content: {
                            FoldBackLabel()
                        }
                        ForEach(family.subclasses) { sub in
                            ClassMiniCard(color: sub.color) {
                                navigator.openRecord(sub.route, besideList: opensRecordsBesideList)
                            } content: {
                                ClassLabel(icon: sub.icon, title: sub.title)
                            }
                        }
                    } else {
                        ClassMiniCard(color: family.color, molecule: family.molecule) {
                            tap(family)
                        } content: {
                            ClassLabel(icon: family.icon, title: family.title)
                        }
                    }
                }
            }
        }
        .task(id: profileStore.libraryMode) {
            // Resolve the family grid against the warmed batch cache — this
            // group can be on screen at first frame, before the store's
            // prewarm finishes, and `browsable` reads `SubstanceStore.all`.
            await SubstanceStore.shared.ensureAllLoaded()
            expandedID = nil
            families = LibraryFamily.browsable(for: profileStore.libraryMode)
        }
    }

    private func tap(_ family: LibraryFamily) {
        if family.isUmbrella {
            withAnimation(.snappy(duration: 0.28)) { expandedID = family.id }
        } else if let route = family.source?.route {
            navigator.openRecord(route, besideList: opensRecordsBesideList)
        }
    }

    private func collapse() {
        withAnimation(.snappy(duration: 0.28)) { expandedID = nil }
    }
}

/// One half-width gradient class card. Single families and sub-classes navigate;
/// umbrella families and the fold-back card toggle expansion.
private struct ClassMiniCard<Content: View>: View {
    let color: Color
    var molecule: String?
    let action: () -> Void
    @ViewBuilder var content: () -> Content

    init(
        color: Color,
        molecule: String? = nil,
        action: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content,
    ) {
        self.color = color
        self.molecule = molecule
        self.action = action
        self.content = content
    }

    var body: some View {
        Button(action: action) {
            FamilyGradientCard(color: color, cornerRadius: 18, padding: 14) {
                if let molecule {
                    MoleculeView(key: molecule)
                        .frame(width: 116, height: 116)
                        .opacity(0.22)
                        .offset(x: 14, y: -10)
                }
            } content: {
                content()
            }
        }
        .buttonStyle(.plain)
    }
}

/// Icon-over-title content for a class / sub-class card.
struct ClassLabel: View {
    let icon: String
    let title: LocalizedStringResource

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: icon)
                .font(.sectionTitle)
                .foregroundStyle(.white)
                .frame(height: 26, alignment: .leading)
                .accessibilityHidden(true)
            Spacer(minLength: 14)
            Text(title)
                .scaledSystemFont(size: 16, weight: .bold, relativeTo: .callout)
                .foregroundStyle(.white)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, Spacing.xs)
        }
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
    }
}

/// The fold-back card: a large chevron that collapses an expanded umbrella.
private struct FoldBackLabel: View {
    var body: some View {
        VStack {
            Spacer(minLength: 0)
            Image(systemName: "chevron.up")
                .font(.heroStat)
                .foregroundStyle(.white)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 78)
        .accessibilityElement()
        .accessibilityLabel(Text("Collapse"))
    }
}

#if canImport(UIKit)
    /// Applies explicit accessibility metadata to the Search tab's UIKit
    /// `UISearchTextField`, whether hosted in the navigation bar drawer or the
    /// iOS 26 search tab bar, so VoiceOver and automated UI tools can target it
    /// reliably by label or identifier.
    struct SearchBarAccessibilityConfigurator: UIViewRepresentable {
        let label: String
        let identifier: String

        func makeUIView(context _: Context) -> ConfigView {
            ConfigView(label: label, identifier: identifier)
        }

        func updateUIView(_ uiView: ConfigView, context _: Context) {
            uiView.label = label
            uiView.identifier = identifier
            uiView.apply()
        }

        final class ConfigView: UIView {
            var label: String
            var identifier: String

            init(label: String, identifier: String) {
                self.label = label
                self.identifier = identifier
                super.init(frame: .zero)
                isUserInteractionEnabled = false
            }

            @available(*, unavailable)
            required init?(coder _: NSCoder) {
                nil
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                apply()
                DispatchQueue.main.async { [weak self] in self?.apply() }
            }

            override func layoutSubviews() {
                super.layoutSubviews()
                apply()
            }

            func apply() {
                guard let searchBar = locateSearchBar() else { return }
                let field = searchBar.searchTextField
                if field.accessibilityIdentifier != identifier {
                    field.accessibilityIdentifier = identifier
                }
                if field.accessibilityLabel != label {
                    field.accessibilityLabel = label
                }
            }

            private func locateSearchBar() -> UISearchBar? {
                var responder: UIResponder? = next
                var controller: UIViewController?
                while let current = responder {
                    if let vc = current as? UIViewController {
                        if let bar = vc.navigationItem.searchController?.searchBar {
                            return bar
                        }
                        if controller == nil { controller = vc }
                    }
                    responder = current.next
                }
                if let navBar = controller?.navigationController?.navigationBar,
                   let found = findSearchBar(in: navBar) {
                    return found
                }
                if let tabBar = controller?.tabBarController?.tabBar,
                   let found = findSearchBar(in: tabBar) {
                    return found
                }
                if let root = window {
                    return findSearchBar(in: root)
                }
                return nil
            }

            private func findSearchBar(in view: UIView) -> UISearchBar? {
                if let bar = view as? UISearchBar { return bar }
                for subview in view.subviews {
                    if let found = findSearchBar(in: subview) { return found }
                }
                return nil
            }
        }
    }
#endif
