import SwiftUI

/// How an invite gets from one person to the other: side by side, one scanning the other's; or
/// apart, one sending theirs or giving Piru the other's. Whoever takes an invite says hello to
/// its owner, who is then asked to add them, so one invite is enough.
enum AddSomeoneMode: Hashable {
    case together
    case apart
}

/// The add screen's sections, for a `List`: Together or Apart, then this side's invite and the
/// ways to take theirs. Asks for the owner's name first while it is still the default one.
struct AddSomeoneSections: View {
    let intake: InviteIntake
    /// The person just added, whom this side's invite is shown back to.
    var shownTo: UUID?
    @Environment(\.profileDirectory) private var directory
    @AppStorage(SyncCoordinator.enabledKey) private var syncOn = false
    @State private var mode = AddSomeoneMode.together
    @State private var invite = OwnInvite()
    @State private var introductions = SyncIntroductionsModel.shared

    var body: some View {
        if ShareNameSection.isNeeded(directory.activeProfile) {
            ShareNameSection()
        } else {
            Section {
                Picker("Where", selection: $mode) {
                    Text("In Person").tag(AddSomeoneMode.together)
                    Text("Remote").tag(AddSomeoneMode.apart)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .listRowBackground(Color.clear)
            .task(id: OwnInvite.Key(directory: directory, shownTo: shownTo)) {
                invite.load(shownTo: shownTo, directory: directory)
                introductions.load()
            }
            // While the invite is on screen, whoever takes it shows up here within seconds.
            .task(id: invite.code?.hello) {
                if invite.code?.hello != nil {
                    await SyncCoordinator.shared.watchHellosWhileInviteShows()
                }
            }
            // Asked here, in place, only as the owner: a profile kept on this device adds people
            // of its own.
            .task(id: introductions.nextToAsk?.person) {
                if directory.showsSyncedOwnerJournal, let next = introductions.nextToAsk, intake.step == nil, !intake.isAdding {
                    introductions.markAsked(next.person)
                    intake.take(next.code, scanned: false, asksFirst: true, introduced: true)
                }
            }
            switch mode {
            case .together:
                AddTogetherSections(
                    code: invite.code, codeFailed: invite.isUnavailable, intake: intake,
                    // Adding someone turns the switch on; the screen says so while it is off.
                    turnsSwitchOn: directory.showsSyncedOwnerJournal && !syncOn,
                )
            case .apart:
                AddApartSections(code: invite.code, codeFailed: invite.isUnavailable, intake: intake)
            }
        }
    }
}

/// Said wherever adding someone is about to turn the switch on.
struct SwitchTurnsOnLine: View {
    var body: some View {
        Text("Adding someone turns on Journal Sync so you can receive what they share.")
    }
}

/// Why this side has no invite to show.
struct InviteUnavailableLine: View {
    var body: some View {
        Text("Piru couldn't create your invite because Keychain is locked or unavailable.")
            .captionSecondary()
    }
}

/// Together: this side's invite as a QR code, and the camera for theirs.
private struct AddTogetherSections: View {
    let code: PairingCode?
    let codeFailed: Bool
    let intake: InviteIntake
    let turnsSwitchOn: Bool
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        Section {
            VStack(spacing: Spacing.lg) {
                if let code {
                    PairingQRCode(text: code.appURL.absoluteString)
                        .frame(maxWidth: 240)
                        .accessibilityLabel(Text("Your invite"))
                } else if codeFailed {
                    InviteUnavailableLine()
                } else {
                    ProgressView()
                }
                HStack(spacing: Spacing.md) {
                    ProfileAvatarView(directory.activeProfile, diameter: 28)
                        .accessibilityHidden(true)
                    Text("\(directory.activeProfile.name)'s invite")
                        .font(.headline)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.lg)
        } footer: {
            VStack(spacing: Spacing.sm) {
                #if os(macOS)
                    Text("They scan your invite. Nothing is shared until you choose what to share.")
                #else
                    Text("One of you scans the other's invite. Nothing is shared until you choose what to share.")
                #endif
                if turnsSwitchOn {
                    SwitchTurnsOnLine()
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(CardBackground())
        #if os(iOS) || os(Android)
            ScanInviteSection(intake: intake)
        #endif
    }
}

#if os(iOS) || os(Android)
    /// Scan Their Invite, and the camera it opens.
    private struct ScanInviteSection: View {
        let intake: InviteIntake
        @State private var scanning = false
        @State private var scanned: URL?

        var body: some View {
            Section {
                GlassPillButton(title: "Scan QR Code") { scanning = true }
                    // The step after the scan shows once the camera is gone, not over its exit.
                    .sheet(isPresented: $scanning, onDismiss: {
                        if let url = scanned {
                            scanned = nil
                            intake.take(url, scanned: true)
                        }
                    }) {
                        PairingScannerSheet { url in
                            scanned = url
                            scanning = false
                        }
                    }
            }
            .listRowBackground(Color.clear)
        }
    }
#endif

/// Apart: Send My Invite under Yours; Paste Their Invite and a photo of it under Theirs.
private struct AddApartSections: View {
    let code: PairingCode?
    let codeFailed: Bool
    let intake: InviteIntake

    var body: some View {
        Section {
            if let code {
                SendInviteRow(code: code)
            } else if codeFailed {
                InviteUnavailableLine()
            } else {
                ProgressView()
            }
        } header: {
            Text("Yours")
        }
        .listRowBackground(CardBackground())
        Section {
            #if os(iOS)
                // The system's paste control reads the pasteboard without asking first.
                PasteButton(payloadType: String.self) { @Sendable texts in
                    Task { @MainActor in intake.paste(texts.first) }
                }
                .labelStyle(.titleAndIcon)
                .buttonBorderShape(.capsule)
            #else
                Button {
                    intake.paste(PlatformPasteboard.string)
                } label: {
                    Label("Paste Their Invite", systemImage: "doc.on.clipboard")
                }
            #endif
            PairingPhotoButton(
                title: "Choose a Photo of Their Invite",
                onFound: { intake.take($0, scanned: false) },
                onMiss: { intake.notice = .notFound(.image) },
            )
        } header: {
            Text("Theirs")
        } footer: {
            Text("Send your invite, or add theirs. Nothing is shared until you choose what to share.")
        }
        .listRowBackground(CardBackground())
    }
}

#if os(Android)
    /// Settings ▸ Sharing on Android with nobody added: the add screen itself, under what it is
    /// for, with the way to Your Devices at the foot.
    struct SharingAddScreen: View {
        let intake: InviteIntake
        @Environment(\.profileDirectory) private var directory

        var body: some View {
            List {
                Section {
                    VStack(spacing: Spacing.sm) {
                        Text("Add someone to share with")
                            .font(.title2.weight(.semibold))
                        Text("Each of you chooses what the other sees.")
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
                AddSomeoneSections(intake: intake)
                if !ShareNameSection.isNeeded(directory.activeProfile) {
                    YourNameSection()
                }
                if directory.showsSyncedOwnerJournal {
                    Section {} footer: {
                        YourDevicesLinkLine()
                    }
                }
            }
        }
    }

    /// "Setting up another device of yours? Your Devices", opening Your Devices.
    private struct YourDevicesLinkLine: View {
        var body: some View {
            NavigationLink {
                YourDevicesView()
            } label: {
                Text("Setting up another device of yours? \(Text("Your Devices"))")
            }
            .buttonStyle(.plain)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
    }
#endif

/// The add screen as a sheet: from + in Profiles (Sharing on Android), and wherever an invite
/// is shown back (``SheetRoute/pairing(shownTo:)``). Once an invite is taken, the step it leads to
/// takes the sheet's place, and finishing it closes the sheet.
struct AddSomeoneSheet: View {
    var shownTo: UUID?
    @State private var intake = InviteIntake()
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        Group {
            if let step = intake.step {
                InviteStepView(step: step, intake: intake) { navigator.dismiss() }
            } else {
                List {
                    AddSomeoneSections(intake: intake, shownTo: shownTo)
                }
                .navigationTitle("Add Someone")
            }
        }
        .themedPage()
        .inlineNavigationTitle()
        .inviteNotices(intake)
    }
}
