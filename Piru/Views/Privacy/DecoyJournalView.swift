import SwiftUI

/// Settings ▸ Privacy ▸ Decoy Journal: the switch, what the decoy shows, and
/// the ways into it. The page is reachable only from the user's own journal.
struct DecoyJournalView: View {
    @State private var decoy = DecoyJournal.shared
    @State private var settingPasscode = false
    @State private var confirmingOff = false
    @State private var failure: String?

    var body: some View {
        List {
            Group {
                Section {
                    AskingToggle(isOn: decoy.isEnabled, isAsking: confirmingOff) { on in
                        if on {
                            turnOn()
                        } else {
                            confirmingOff = true
                        }
                    } label: {
                        Label("Decoy Journal", systemImage: "book.closed")
                    }
                } footer: {
                    if !decoy.isEnabled {
                        Text("A second journal of coffee and vitamins that opens in place of yours.")
                    }
                }

                if decoy.isEnabled {
                    Section {
                        CaptionedRowLabel(title: "Everyday", caption: Text("Coffee and vitamins, most days"))
                    } header: {
                        Text("Shows")
                    }

                    WaysInSection(settingPasscode: $settingPasscode)
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Decoy Journal")
        .inlineNavigationTitle()
        .sheet(isPresented: $settingPasscode) {
            PasscodeSetupView(purpose: .decoy) { passcode in
                try await decoy.setPasscode(passcode)
            }
        }
        .confirmationDialog("Turn Off Decoy Journal?", isPresented: $confirmingOff, titleVisibility: .visible) {
            Button("Delete Decoy Journal", role: .destructive) { turnOff() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Turning it off deletes the decoy journal and everything logged in it.")
        }
        .alert("Couldn't Change Decoy Journal", isPresented: Binding(
            get: { failure != nil },
            set: { if !$0 { failure = nil } },
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func turnOn() {
        Task(name: "Turn on decoy journal") {
            do {
                try await decoy.turnOn()
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func turnOff() {
        Task(name: "Turn off decoy journal") {
            do {
                try await decoy.turnOff()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

/// The three ways into the decoy journal.
private struct WaysInSection: View {
    @Binding var settingPasscode: Bool
    @State private var decoy = DecoyJournal.shared
    @State private var lock = AppLockStore.shared

    var body: some View {
        Section {
            AskingToggle(isOn: decoy.usesPasscode, isAsking: settingPasscode) { on in
                if on {
                    settingPasscode = true
                } else {
                    removePasscode()
                }
            } label: {
                CaptionedRowLabel(title: "Decoy Passcode", caption: Text("At the lock screen"))
            }

            #if os(iOS)
                Toggle(isOn: Binding(
                    get: { decoy.allowsShortcut },
                    set: { decoy.setAllowsShortcut($0) },
                )) {
                    CaptionedRowLabel(title: "Back Tap", caption: Text("Set up in Shortcuts"))
                }
                .tint(Theme.accent)
            #endif

            Toggle(isOn: Binding(
                get: { decoy.showsEveryLaunch },
                set: { decoy.setShowsEveryLaunch($0) },
            )) {
                CaptionedRowLabel(title: "Every Launch", caption: Text("Until you enter your passcode"))
            }
            .tint(Theme.accent)
        } header: {
            Text("Open It With")
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Your passcode at the lock screen brings your journal back.")
                if let biometry = lock.biometry {
                    biometry.opensShowingJournal
                }
                #if os(iOS)
                    if decoy.allowsShortcut {
                        Text("For Back Tap, make a shortcut with Piru's Switch Journal action, then pick it in Settings ▸ Accessibility ▸ Touch ▸ Back Tap.")
                    }
                #endif
            }
        }
    }

    private func removePasscode() {
        Task(name: "Remove decoy passcode") { try? await decoy.setPasscode(nil) }
    }
}
