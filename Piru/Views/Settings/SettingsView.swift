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
            Text("Widgets switch at their next refresh.")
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
    }

    private var profileBinding: Binding<UserProfile> {
        Binding(
            get: { profileStore.disclosureTier },
            set: { profileStore.setDisclosureTier($0) },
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
    @Environment(\.profileDirectory) private var directory

    /// Sharing holds the people added from other phones. Profiles' footer leads to it where
    /// Profiles exists; Android has this row alone.
    private var showsSharing: Bool {
        #if os(Android)
            true
        #else
            directory.showsSyncedOwnerJournal
        #endif
    }

    var body: some View {
        Section {
            // Android keeps one journal, so Profiles has nothing to hold there, and Sharing is
            // the one way to the people added from other phones.
            #if !os(Android)
                NavigationLink {
                    ProfilesSettingsView()
                } label: {
                    Label("Profiles", systemImage: "person.crop.circle")
                }
            #endif
            if showsSharing {
                NavigationLink {
                    SharingView()
                } label: {
                    Label("Sharing", systemImage: "person.2")
                }
            }
            NavigationLink {
                NotificationSettingsView()
            } label: {
                Label("Notifications", systemImage: "bell.badge")
            }
            .ownRecordsOnly()
            NavigationLink {
                JournalSettingsView()
            } label: {
                Label("Journal", systemImage: "book")
            }
            NavigationLink {
                PrivacySettingsView()
            } label: {
                Label("Privacy", systemImage: "hand.raised")
            }
            .ownRecordsOnly()
            NavigationLink {
                DataStorageView()
            } label: {
                Label("Devices & Backup", systemImage: "laptopcomputer.and.iphone")
            }
            .ownRecordsOnly()
            NavigationLink {
                TabsSettingsView()
            } label: {
                Label("Tabs", systemImage: "dock.rectangle")
            }
            NavigationLink {
                YourBodyView()
            } label: {
                Label("Your Body", systemImage: "scalemass")
            }
            .ownRecordsOnly()
            NavigationLink {
                SourcePriorityView()
            } label: {
                Label("Source Priority", systemImage: "list.number")
            }
        }
    }
}

// MARK: - About

private struct AboutSection: View {
    var body: some View {
        Section {
            NavigationLink {
                AboutView()
            } label: {
                Label("About Piru", systemImage: "info.circle")
            }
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
