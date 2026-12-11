import SwiftUI

/// How two people trade invites: side by side, each scanning the other's; or apart, each sending
/// theirs and giving Piru the other's.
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
    @State private var code: PairingCode?
    @State private var codeFailed = false

    var body: some View {
        if ShareNameSection.isNeeded(directory.activeProfile) {
            ShareNameSection()
        } else {
            Section {
                Picker("Where", selection: $mode) {
                    Text("Together").tag(AddSomeoneMode.together)
                    Text("Apart").tag(AddSomeoneMode.apart)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .listRowBackground(Color.clear)
            .task(id: InviteKey(profile: directory.activeProfile, shownTo: shownTo)) { makeCode() }
            switch mode {
            case .together:
                AddTogetherSections(
                    code: code, codeFailed: codeFailed, intake: intake,
                    // Adding someone turns the switch on; the screen says so while it is off.
                    turnsSwitchOn: directory.showsSyncedOwnerJournal && !syncOn,
                )
            case .apart:
                AddApartSections(code: code, codeFailed: codeFailed, intake: intake)
            }
        }
    }

    private struct InviteKey: Hashable {
        let profile: PiruProfile
        let shownTo: UUID?
    }

    private func makeCode() {
        do {
            code = try PairingCode.invite(shownTo: shownTo, directory: directory)
            codeFailed = false
        } catch {
            codeFailed = true
        }
    }
}

/// Said wherever adding someone is about to turn the switch on.
struct SwitchTurnsOnLine: View {
    var body: some View {
        Text("Adding someone turns on Send & Receive Journal, so what they share can arrive.")
    }
}

/// Why this side has no invite to show.
struct InviteUnavailableLine: View {
    var body: some View {
        Text("Piru couldn't make your invite: the Keychain is locked or unavailable.")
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
                    Text("They scan your invite. Add theirs under Apart. Nothing is shared until you choose what.")
                #else
                    Text("Scan each other's invite. Nothing is shared until you choose what.")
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
                GlassPillButton(title: "Scan Their Invite") { scanning = true }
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
            Text("Each of you adds the other with their invite. Nothing is shared until you choose what.")
        }
        .listRowBackground(CardBackground())
    }
}

/// Settings ▸ Sharing with nobody added: the add screen itself, under what it is for, with the
/// way to Your Devices at the foot.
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
            #if os(Android)
                if !ShareNameSection.isNeeded(directory.activeProfile) {
                    OwnerNameSection()
                }
            #endif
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
            #if os(Android)
                Text("Setting up another device of yours? \(Text("Your Devices"))")
            #else
                Text("Setting up another device of yours? \(Text("Your Devices").foregroundStyle(Theme.accent))")
            #endif
        }
        .buttonStyle(.plain)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

/// The add screen as a sheet: from + in Sharing, and wherever an invite is shown back
/// (``SheetRoute/pairing(shownTo:)``). Once an invite is taken, the step it leads to takes the
/// sheet's place, and finishing it closes the sheet.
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
