import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif

struct SettingsView: View {
    @Environment(\.appNavigator) private var navigator
    @State private var searchQuery = ""

    private var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        List {
            if !trimmedSearchQuery.isEmpty {
                SettingsSearchResultsSection(query: trimmedSearchQuery)
                    .listRowBackground(CardBackground())
            } else {
                Group {
                    #if !os(Android)
                        PiruProSettingsSection()
                    #endif
                    LanguageSection()
                    DetailLevelSection()
                    if LocalizedSubstanceName.isAvailable {
                        SubstanceNamesSection()
                    }
                    #if os(macOS)
                        MenuBarSection()
                    #endif
                    ScreensSection()
                    CommunitySection()
                    AboutSection()
                    AppVersionFooter()
                }
                .listRowBackground(CardBackground())
            }
        }
        .themedPage()
        .searchable(text: $searchQuery, placement: .automatic, prompt: Text("Search Settings"))
        .settingsSearchFieldAccessibility(
            label: String(localized: "Search Settings"),
            identifier: "settings.search",
        )
        .navigationTitle("Settings")
        .navigationDestination(for: SettingsScreen.self) { screen in
            SettingsScreenView(screen: screen)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    navigator.dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                }
                .accessibilityLabel(Text("Close"))
            }
        }
    }
}

// MARK: - Piru Pro

#if !os(Android)
    private struct PiruProSettingsSection: View {
        @Environment(\.appNavigator) private var navigator
        @State private var shop = SkinShop.shared

        private var statusText: LocalizedStringKey {
            switch PiruClub.standing {
            case .member, .open:
                "Active"
            case let .grace(daysLeft):
                "^[\(daysLeft) day](inflect: true) of Pro left"
            case .visitor:
                shop.isAnnualTrialEligible == false ? "Upgrade" : "14-day free trial"
            }
        }

        private var isAccentStatus: Bool {
            switch PiruClub.standing {
            case .open: false
            case .member, .grace, .visitor: true
            }
        }

        var body: some View {
            Section {
                Button {
                    navigator.present(.club())
                } label: {
                    HStack(spacing: Spacing.md) {
                        Label {
                            Text("Piru Pro").foregroundStyle(Color.primary)
                        } icon: {
                            // A catalog symbol in a Label draws nothing until it has a scale.
                            Image(symbol: Image.piruProSymbol).imageScale(.medium)
                        }
                        Spacer(minLength: Spacing.sm)
                        Text(statusText)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(isAccentStatus ? Theme.accent : Theme.secondaryLabel)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.row.piruPro")
            }
        }
    }
#endif

// MARK: - Language

/// The app's language, switched in place. Each language is named in itself so it
/// can be found from any other; System follows iOS.
private struct LanguageSection: View {
    @State private var language = AppLanguageModel.shared

    var body: some View {
        Section {
            Picker(selection: choiceBinding) {
                ForEach(AppLanguage.allCases) { choice in
                    if let name = choice.nativeName {
                        Text(verbatim: name).tag(choice)
                    } else {
                        Text("System").tag(choice)
                    }
                }
            } label: {
                Label("Language", systemImage: "globe")
            }
        } footer: {
            Text("Widgets update at their next refresh.")
                .wrappingFooter()
        }
    }

    private var choiceBinding: Binding<AppLanguage> {
        Binding(
            get: { language.choice },
            set: { language.select($0) },
        )
    }
}

// MARK: - Detail level

/// A title and a picker, with what it governs in the footer.
private struct DetailLevelSection: View {
    var body: some View {
        DetailLevelPickerSection()
        LibraryModePickerSection()
    }
}

private struct DetailLevelPickerSection: View {
    @State private var profileStore = UserProfileStore.shared

    var body: some View {
        Section {
            Picker(selection: profileBinding) {
                ForEach(UserProfile.allCases) { profile in
                    Text(profile.displayName).tag(profile)
                }
            } label: {
                Label("Detail Level", systemImage: "slider.horizontal.3")
            }
        } footer: {
            Text("How much pharmacology is shown by default on substance pages and in the Tolerance tool.")
                .wrappingFooter()
        }
    }

    private var profileBinding: Binding<UserProfile> {
        Binding(
            get: { profileStore.disclosureTier },
            set: { profileStore.setDisclosureTier($0) },
        )
    }
}

private struct LibraryModePickerSection: View {
    @State private var profileStore = UserProfileStore.shared

    var body: some View {
        Section {
            Picker(selection: libraryModeBinding) {
                ForEach(LibraryMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            } label: {
                Label("Substance Catalog", systemImage: "books.vertical")
            }
        } footer: {
            Text("Medical shows approved medicines and supplements with local brand names first, and hides recreational and research compounds from browsing and search.")
                .wrappingFooter()
        }
    }

    private var libraryModeBinding: Binding<LibraryMode> {
        Binding(
            get: { profileStore.libraryMode },
            set: { profileStore.setLibraryMode($0) },
        )
    }
}

// MARK: - Substance names

/// Shown only when the app runs in a language with localized substance names.
private struct SubstanceNamesSection: View {
    @AppStorage(.substanceNamesInEnglish) private var englishNames

    var body: some View {
        Section {
            Toggle(isOn: $englishNames) {
                Label("English Substance Names", systemImage: "character.book.closed")
            }
        } footer: {
            Text("Show English substance names in lists and titles. Search finds both.")
                .wrappingFooter()
        }
    }
}

// MARK: - Screens

/// The pushed screens. Bare titles: each name says what is behind it. A linked profile keeps
/// the ones about the app; the ones that edit the owner's own data are hidden there
/// (`ownRecordsOnly()`).
private struct ScreensSection: View {
    @Environment(\.appNavigator) private var navigator
    @State private var mutedInteractions = MutedInteractionPairsStore.shared

    var body: some View {
        Section {
            // Profiles lists everyone, the people added from their own device included. Android
            // keeps one journal and has no Profiles, so Sharing holds those people there.
            #if os(Android)
                SettingsScreenLink(screen: .sharing)
            #else
                SettingsScreenLink(screen: .profiles)
            #endif
            SettingsScreenLink(screen: .notifications)
                .ownRecordsOnly()
            if !mutedInteractions.isEmpty {
                NavigationLink(value: SettingsScreen.mutedInteractions) {
                    LabeledContent {
                        Text("\(mutedInteractions.pairs.count)")
                            .foregroundStyle(Theme.secondaryLabel)
                    } label: {
                        Label(SettingsScreen.mutedInteractions.title, systemImage: SettingsScreen.mutedInteractions.systemImage)
                    }
                }
                .accessibilityIdentifier(SettingsScreen.mutedInteractions.accessibilityIdentifier)
                .ownRecordsOnly()
            }
            SettingsScreenLink(screen: .journal)
            SettingsScreenLink(screen: .timeline)
            SettingsScreenLink(screen: .privacy)
                .ownRecordsOnly()
            // Agents and the Shortcuts actions are Apple's transports.
            #if !os(Android)
                SettingsScreenLink(screen: .agents)
            #endif
            SettingsScreenLink(screen: .devicesBackup)
                .ownRecordsOnly()
            SettingsScreenLink(screen: .tabs)
            #if os(iOS)
                Button {
                    navigator.present(.appIcons)
                } label: {
                    Label("App Icon", systemImage: "app")
                }
                .foregroundStyle(Color.primary)
                .accessibilityIdentifier("settings.row.appIcons")
            #endif
            SettingsScreenLink(screen: .yourBody)
                .ownRecordsOnly()
            SettingsScreenLink(screen: .sourcePriority)
        }
    }
}

/// A screen Settings pushes. A row carries the value alone, so the screen and the models it
/// owns are made when it is pushed, and every row is one view type.
nonisolated enum SettingsScreen: Hashable, Sendable {
    case sharing
    case profiles
    case notifications
    case mutedInteractions
    case journal
    case timeline
    case privacy
    case agents
    case devicesBackup
    case tabs
    case yourBody
    case sourcePriority
    case about

    var title: LocalizedStringKey {
        switch self {
        case .sharing: "Sharing"
        case .profiles: "Profiles"
        case .notifications: "Notifications"
        case .mutedInteractions: "Muted Interaction Warnings"
        case .journal: "Journal"
        case .timeline: "Timeline"
        case .privacy: "Privacy"
        case .agents: "AI & Agents"
        case .devicesBackup: "Devices & Backup"
        case .tabs: "Tabs"
        case .yourBody: "Your Body"
        case .sourcePriority: "Source Priority"
        case .about: "About Piru"
        }
    }

    var systemImage: String {
        switch self {
        case .sharing: "person.2"
        case .profiles: "person.crop.circle"
        case .notifications: "bell.badge"
        case .mutedInteractions: "bell.slash"
        case .journal: "book"
        case .timeline: "timeline.selection"
        case .privacy: "hand.raised"
        case .agents: "point.3.connected.trianglepath.dotted"
        case .devicesBackup: "laptopcomputer.and.iphone"
        case .tabs: "dock.rectangle"
        case .yourBody: "scalemass"
        case .sourcePriority: "list.number"
        case .about: "info.circle"
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .sharing: "settings.row.sharing"
        case .profiles: "settings.row.profiles"
        case .notifications: "settings.row.notifications"
        case .mutedInteractions: "settings.row.mutedWarnings"
        case .journal: "settings.row.journal"
        case .timeline: "settings.row.timeline"
        case .privacy: "settings.row.privacy"
        case .agents: "settings.row.agents"
        case .devicesBackup: "settings.row.backup"
        case .tabs: "settings.row.tabs"
        case .yourBody: "settings.row.yourBody"
        case .sourcePriority: "settings.row.sourcePriority"
        case .about: "settings.row.about"
        }
    }
}

private struct SettingsScreenLink: View {
    let screen: SettingsScreen

    var body: some View {
        NavigationLink(value: screen) {
            Label(screen.title, systemImage: screen.systemImage)
        }
        .accessibilityIdentifier(screen.accessibilityIdentifier)
    }
}

private struct SettingsScreenView: View {
    let screen: SettingsScreen

    var body: some View {
        switch screen {
        case .sharing, .profiles:
            #if os(Android)
                SharingView()
            #else
                ProfilesSettingsView()
            #endif
        case .notifications: NotificationSettingsView()
        case .mutedInteractions: MutedInteractionsSettingsView()
        case .journal: JournalSettingsView()
        case .timeline: TimelineSettingsView()
        case .privacy: PrivacySettingsView()
        case .agents:
            #if os(Android)
                EmptyView()
            #else
                AgentSettingsView()
            #endif
        case .devicesBackup: DataStorageView()
        case .tabs: TabsSettingsView()
        case .yourBody: YourBodyView()
        case .sourcePriority: SourcePriorityView()
        case .about: AboutView()
        }
    }
}

// MARK: - About

private struct AboutSection: View {
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        Section {
            SettingsScreenLink(screen: .about)
            if GuidedTour.isAvailable {
                Button(action: replayTour) {
                    Label("Replay Tour", systemImage: "play.circle")
                }
                .accessibilityIdentifier("settings.replayTour")
            }
        }
    }

    /// Settings closes first; the demo opens once it is gone.
    private func replayTour() {
        DemoJournal.shared.request(.remembered(), firstRun: false)
        navigator.dismissAll()
        Task(name: "Replay the tour") {
            try? await Task.sleep(for: UITiming.presentationTeardown)
            await DemoJournal.shared.open()
        }
    }
}

// MARK: - Version

private struct AppVersionFooter: View {
    var body: some View {
        Section {
            EmptyView()
        } footer: {
            Text(verbatim: appVersionString)
                .frame(maxWidth: .infinity, alignment: .center)
                .font(.footnote)
                .foregroundStyle(Theme.secondaryLabel)
                .wrappingFooter()
        }
    }

    private var appVersionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "Piru \(version) (\(build))"
    }
}

// MARK: - Search Results

private struct SettingsSearchResultsSection: View {
    let query: String

    @Environment(\.profileDirectory) private var directory
    @Environment(\.appNavigator) private var navigator

    private var entries: [SettingsSearchEntry] {
        #if os(Android)
            let showsPiruPro = false
            let showsLanguage = false
            let showsSkins = false
            let usesSharing = true
            let showsAgents = false
        #else
            let showsPiruPro = true
            let showsLanguage = true
            let showsSkins = true
            let usesSharing = false
            let showsAgents = true
        #endif
        #if os(macOS)
            let showsMenuBar = true
        #else
            let showsMenuBar = false
        #endif
        #if os(iOS)
            let showsAppIcons = true
        #else
            let showsAppIcons = false
        #endif
        return SettingsSearchIndex.entries(
            showsPiruPro: showsPiruPro,
            showsLanguage: showsLanguage,
            showsEnglishSubstanceNames: LocalizedSubstanceName.isAvailable,
            showsSkins: showsSkins,
            showsAppIcons: showsAppIcons,
            showsMenuBar: showsMenuBar,
            showsAgents: showsAgents,
            usesSharingInsteadOfProfiles: usesSharing,
            showsOwnRecords: !directory.showsLinkedProfile,
        )
    }

    var body: some View {
        let matches = SettingsSearchIndex.matches(query: query, in: entries)
        if matches.isEmpty {
            Section {
                ContentUnavailableView.search(text: query)
            }
        } else {
            let inlineTargets = matches.filter {
                switch $0.target {
                case .language, .detailLevel, .libraryMode, .englishSubstanceNames, .menuBar: true
                default: false
                }
            }
            let navigationTargets = matches.filter {
                switch $0.target {
                case .piruPro, .screen, .skins, .appIcons: true
                default: false
                }
            }
            let showsCommunity = matches.contains { $0.target == .community }

            ForEach(inlineTargets) { entry in
                switch entry.target {
                case .language:
                    #if !os(Android)
                        LanguageSection()
                    #endif
                case .detailLevel:
                    DetailLevelPickerSection()
                case .libraryMode:
                    LibraryModePickerSection()
                case .englishSubstanceNames:
                    SubstanceNamesSection()
                case .menuBar:
                    #if os(macOS)
                        MenuBarSection()
                    #endif
                default:
                    EmptyView()
                }
            }

            if !navigationTargets.isEmpty {
                Section {
                    ForEach(navigationTargets) { entry in
                        switch entry.target {
                        case .piruPro:
                            #if !os(Android)
                                Button {
                                    navigator.present(.club())
                                } label: {
                                    SettingsSearchResultLabel(entry: entry)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("settings.row.piruPro")
                            #endif
                        case let .screen(screen):
                            NavigationLink(value: screen) {
                                SettingsSearchResultLabel(entry: entry)
                            }
                            .accessibilityIdentifier(screen.accessibilityIdentifier)
                        case .skins:
                            #if !os(Android)
                                Button {
                                    navigator.present(.skins)
                                } label: {
                                    SettingsSearchResultLabel(entry: entry)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("settings.row.skins")
                            #endif
                        case .appIcons:
                            #if os(iOS)
                                Button {
                                    navigator.present(.appIcons)
                                } label: {
                                    SettingsSearchResultLabel(entry: entry)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("settings.row.appIcons")
                            #endif
                        default:
                            EmptyView()
                        }
                    }
                }
            }

            if showsCommunity {
                CommunitySection()
            }
        }
    }
}

private struct SettingsSearchResultLabel: View {
    let entry: SettingsSearchEntry

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(entry.title)
                    .foregroundStyle(Color.primary)
                Text(entry.subtitle)
                    .captionSecondary()
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            // A catalog symbol in a Label draws nothing until it has a scale.
            Image(symbol: entry.systemImage).imageScale(.medium)
        }
        .padding(.vertical, Spacing.xxs)
    }
}

// MARK: - Search Field Accessibility

extension View {
    /// Attaches an explicit accessibility label and identifier to the `.searchable`
    /// text field hosted by the enclosing navigation controller on UIKit.
    func settingsSearchFieldAccessibility(label: String, identifier: String) -> some View {
        #if canImport(UIKit)
            background {
                SearchFieldAccessibilityBridge(label: label, identifier: identifier)
            }
        #else
            self
        #endif
    }
}

#if canImport(UIKit)
    private struct SearchFieldAccessibilityBridge: UIViewControllerRepresentable {
        let label: String
        let identifier: String

        func makeUIViewController(context _: Context) -> BridgeController {
            BridgeController(label: label, identifier: identifier)
        }

        func updateUIViewController(_ controller: BridgeController, context _: Context) {
            controller.fieldLabel = label
            controller.fieldIdentifier = identifier
            controller.apply()
        }

        final class BridgeController: UIViewController {
            var fieldLabel: String
            var fieldIdentifier: String

            init(label: String, identifier: String) {
                fieldLabel = label
                fieldIdentifier = identifier
                super.init(nibName: nil, bundle: nil)
            }

            @available(*, unavailable)
            required init?(coder _: NSCoder) {
                fatalError("init(coder:) has not been implemented")
            }

            override func didMove(toParent parent: UIViewController?) {
                super.didMove(toParent: parent)
                apply()
                Task { [weak self] in self?.apply() }
            }

            override func viewDidAppear(_ animated: Bool) {
                super.viewDidAppear(animated)
                apply()
                Task { [weak self] in self?.apply() }
            }

            override func viewDidLayoutSubviews() {
                super.viewDidLayoutSubviews()
                apply()
            }

            func apply() {
                var current: UIViewController? = parent
                while let controller = current {
                    if let field = controller.navigationItem.searchController?.searchBar.searchTextField {
                        configure(field)
                        return
                    }
                    current = controller.parent
                }
                if let field = navigationController?.topViewController?.navigationItem.searchController?.searchBar.searchTextField {
                    configure(field)
                    return
                }
                if let navBar = navigationController?.navigationBar,
                   let searchBar = findSearchBar(in: navBar) {
                    configure(searchBar.searchTextField)
                }
            }

            private func configure(_ field: UISearchTextField) {
                if field.accessibilityLabel != fieldLabel {
                    field.accessibilityLabel = fieldLabel
                }
                if field.accessibilityIdentifier != fieldIdentifier {
                    field.accessibilityIdentifier = fieldIdentifier
                }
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
