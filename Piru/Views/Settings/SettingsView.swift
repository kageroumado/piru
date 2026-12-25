import SwiftUI

struct SettingsView: View {
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        List {
            Group {
                LanguageSection()
                DetailLevelSection()
                if LocalizedSubstanceName.isAvailable {
                    SubstanceNamesSection()
                }
                ScreensSection()
                CommunitySection()
                AboutSection()
                AppVersionFooter()
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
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
        }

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
        }
    }

    private var profileBinding: Binding<UserProfile> {
        Binding(
            get: { profileStore.disclosureTier },
            set: { profileStore.setDisclosureTier($0) },
        )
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
    @AppStorage(LocalizedSubstanceName.englishNamesKey) private var englishNames = false

    var body: some View {
        Section {
            Toggle(isOn: $englishNames) {
                Label("English Substance Names", systemImage: "character.book.closed")
            }
        } footer: {
            Text("Show substances by their English names instead of the names used in your language. Search finds both.")
        }
    }
}

// MARK: - Screens

/// The pushed screens. Bare titles: each name says what is behind it. A linked profile keeps
/// the ones about the app; the ones that edit the owner's own data are hidden there
/// (`ownRecordsOnly()`).
private struct ScreensSection: View {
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
                .ownRecordsOnly()
            }
            SettingsScreenLink(screen: .journal)
            SettingsScreenLink(screen: .privacy)
                .ownRecordsOnly()
            SettingsScreenLink(screen: .devicesBackup)
                .ownRecordsOnly()
            SettingsScreenLink(screen: .tabs)
            SettingsScreenLink(screen: .yourBody)
                .ownRecordsOnly()
            SettingsScreenLink(screen: .sourcePriority)
        }
    }
}

/// A screen Settings pushes. A row carries the value alone, so the screen and the models it
/// owns are made when it is pushed, and every row is one view type.
private enum SettingsScreen: Hashable {
    case sharing
    case profiles
    case notifications
    case mutedInteractions
    case journal
    case privacy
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
        case .privacy: "Privacy"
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
        case .privacy: "hand.raised"
        case .devicesBackup: "laptopcomputer.and.iphone"
        case .tabs: "dock.rectangle"
        case .yourBody: "scalemass"
        case .sourcePriority: "list.number"
        case .about: "info.circle"
        }
    }
}

private struct SettingsScreenLink: View {
    let screen: SettingsScreen

    var body: some View {
        NavigationLink(value: screen) {
            Label(screen.title, systemImage: screen.systemImage)
        }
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
        case .privacy: PrivacySettingsView()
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
    var body: some View {
        Section {
            SettingsScreenLink(screen: .about)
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
        }
    }

    private var appVersionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "Piru \(version) (\(build))"
    }
}
