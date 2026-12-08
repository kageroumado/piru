import SwiftUI

/// Settings ▸ Privacy: App Lock, what shows outside Piru, and how the journal
/// files are kept.
struct PrivacySettingsView: View {
    @State private var lock = AppLockStore.shared
    @State private var decoy = DecoyJournal.shared
    @State private var asking: PasscodeSetupView.Purpose?

    var body: some View {
        List {
            Group {
                AppLockSection(asking: $asking)
                // While the decoy journal shows, the page holds nothing that
                // names it or that reaches the real journal's backup.
                if !decoy.isShowing {
                    DecoyJournalSection()
                }
                OutsidePiruSection()
                if !decoy.isShowing {
                    FilesSection()
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Privacy")
        .inlineNavigationTitle()
        // On the page, never on a section: a sheet on a `Section` is
        // presented once per row, and the presentations collide.
        .sheet(item: $asking) { purpose in
            PasscodeSetupView(purpose: purpose) { passcode in
                switch purpose {
                case .turnOn: try await lock.enable(passcode: passcode)
                case .change: try await lock.changePasscode(to: passcode)
                case .turnOff: try await lock.disable()
                case .decoy, .confirm: break
                }
            }
        }
    }
}

// MARK: - App Lock

private struct AppLockSection: View {
    @Binding var asking: PasscodeSetupView.Purpose?
    @State private var lock = AppLockStore.shared

    var body: some View {
        Section {
            AskingToggle(isOn: lock.isEnabled, isAsking: asking != nil) { on in
                asking = on ? .turnOn : .turnOff
            } label: {
                Label("Lock Piru", systemImage: "lock")
            }

            if lock.isEnabled {
                if let biometry = lock.biometry {
                    Toggle(isOn: Binding(
                        get: { lock.usesBiometrics },
                        set: { lock.setUsesBiometrics($0) },
                    )) {
                        Label { biometry.name } icon: { Image(systemName: biometry.symbol) }
                    }
                    .tint(Theme.accent)
                }

                Button {
                    asking = .change
                } label: {
                    HStack {
                        Label("Change Passcode", systemImage: "circle.grid.3x3")
                        Spacer()
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.tertiaryLabel)
                            .accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)

                Picker(selection: Binding(
                    get: { lock.lockDelay },
                    set: { lock.setLockDelay($0) },
                )) {
                    ForEach(AppLockStore.LockDelay.allCases) { delay in
                        delay.label.tag(delay)
                    }
                } label: {
                    Label("Lock After", systemImage: "timer")
                }

                Button {
                    lock.lock(manual: true)
                } label: {
                    Label("Lock Now", systemImage: "lock.fill")
                }
            }
        } header: {
            Text("App Lock")
        } footer: {
            DevicePasscodeNote()
        }
    }
}

extension AppLockStore.LockDelay {
    var label: Text {
        switch self {
        case .immediately: Text("Immediately")
        case .oneMinute: Text("1 Minute")
        case .fifteenMinutes: Text("15 Minutes")
        }
    }
}

/// Says that the device's own passcode stays out of it, in the device's words.
private struct DevicePasscodeNote: View {
    var body: some View {
        #if os(macOS)
            Text("Your Mac password doesn't open Piru.")
        #elseif os(Android)
            Text("Your phone's screen lock doesn't open Piru.")
        #else
            if UIDevice.current.userInterfaceIdiom == .pad {
                Text("Your iPad passcode doesn't open Piru.")
            } else {
                Text("Your iPhone passcode doesn't open Piru.")
            }
        #endif
    }
}

// MARK: - Decoy Journal

/// The row into the Decoy Journal page. It needs App Lock: the passcode is
/// the way back.
private struct DecoyJournalSection: View {
    @State private var lock = AppLockStore.shared
    @State private var decoy = DecoyJournal.shared

    var body: some View {
        Section {
            if lock.isEnabled {
                NavigationLink {
                    DecoyJournalView()
                } label: {
                    HStack {
                        Label("Decoy Journal", systemImage: "book.closed")
                        Spacer()
                        Text(decoy.isEnabled ? "On" : "Off")
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }
            } else {
                HStack {
                    Label("Decoy Journal", systemImage: "book.closed")
                    Spacer()
                    Text("Needs App Lock")
                }
                .foregroundStyle(Theme.secondaryLabel)
            }
        }
    }
}

// MARK: - Outside Piru

private struct OutsidePiruSection: View {
    @State private var privacy = PrivacyStore.shared

    var body: some View {
        Section {
            Toggle(isOn: Binding(
                get: { privacy.hidesDetails },
                set: { privacy.setHidesDetails($0) },
            )) {
                Label("Hide Details", systemImage: "eye.slash")
            }
            .tint(Theme.accent)
            .disabled(privacy.sealsWhenLocked)

            #if os(iOS)
                Toggle(isOn: Binding(
                    get: { privacy.blursAppSwitcher },
                    set: { privacy.setBlursAppSwitcher($0) },
                )) {
                    Label("Blur in App Switcher", systemImage: "rectangle.on.rectangle")
                }
                .tint(Theme.accent)
            #endif
        } header: {
            Text("Outside Piru")
        } footer: {
            Text("Notifications, widgets and the Live Activity show the time, never what or how much.")
        }
    }
}

// MARK: - Files

private struct FilesSection: View {
    @State private var backups = BackupManager.shared
    @State private var privacy = PrivacyStore.shared

    var body: some View {
        #if os(iOS)
            Section {
                Toggle(isOn: Binding(
                    get: { privacy.sealsWhenLocked },
                    set: { privacy.setSealsWhenLocked($0) },
                )) {
                    Label(SealNote.title, systemImage: "lock.doc")
                }
                .tint(Theme.accent)
            } header: {
                Text("Files")
            } footer: {
                Text(SealNote.footer)
            }
        #endif
        Section {
            NavigationLink {
                DeviceBackupsView()
            } label: {
                HStack {
                    Label("Device Backups", systemImage: "externaldrive")
                    Spacer()
                    DeviceBackupChoiceValue(backups: backups)
                }
            }
        } header: {
            #if !os(iOS)
                Text("Files")
            #endif
        }
    }
}

#if os(iOS)
    /// Seal When iPhone Locks, named for the device in hand.
    private enum SealNote {
        static var isPad: Bool {
            UIDevice.current.userInterfaceIdiom == .pad
        }

        static var title: LocalizedStringKey {
            isPad ? "Seal When iPad Locks" : "Seal When iPhone Locks"
        }

        static var footer: LocalizedStringKey {
            isPad
                ? "Nothing reads your journal while iPad is locked. Details stay hidden, and Apple Watch doses arrive after you unlock."
                : "Nothing reads your journal while iPhone is locked. Details stay hidden, and Apple Watch doses arrive after you unlock."
        }
    }
#endif

/// What device backups carry now, as the Device Backups row's value.
struct DeviceBackupChoiceValue: View {
    let backups: BackupManager

    var body: some View {
        Group {
            if backups.deviceBackupChoice == .nothing {
                if backups.keepsSettingsInDeviceBackups {
                    Text("Settings Only")
                } else {
                    Text("Nothing Included")
                }
            } else if backups.journalExcludedFromDeviceBackups {
                Text("Journal Left Out")
            } else {
                Text("Journal Included")
            }
        }
        .foregroundStyle(Theme.secondaryLabel)
    }
}
