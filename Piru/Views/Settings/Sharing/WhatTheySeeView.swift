import SwiftUI

/// "What they see", right after someone is added, with nothing chosen: Share Everything, Share
/// Only Sessions, or Not Now. Each row is the whole step, so adding someone only to see their
/// journal never shares the owner's.
struct WhatTheySeeView: View {
    let person: PiruPerson
    let reach: ShareReceiver.Reach
    let scanned: Bool
    /// Send & Receive Journal was left off for the owner to turn on.
    let asksSwitch: Bool
    let onDone: () -> Void
    @Environment(\.profileDirectory) private var directory
    @AppStorage(SyncCoordinator.enabledKey) private var syncOn = false
    @State private var devices = SyncDevicesModel.shared

    var body: some View {
        let shown = directory.person(id: person.id) ?? person
        let name = shown.profile.name
        List {
            SharingPersonHero(shown.profile, detail: Text("Added just now"))
            if let merge = devices.accountMerge {
                SyncAccountJournalSection(merge: merge, model: devices)
            } else if asksSwitch, !syncOn {
                SwitchOffCard(name: name)
            }
            if reach != .bothWays {
                InviteBackSection(personID: person.id, name: name, scanned: scanned)
            }
            if directory.showsSyncedOwnerJournal {
                // A share waits for the answer to the card above.
                if devices.accountMerge == nil {
                    ShareChoiceSection(personID: person.id, name: name, onDone: onDone)
                }
            } else {
                Section {
                    GlassPillButton(title: "Done", action: onDone)
                }
                .listRowBackground(Color.clear)
            }
        }
    }
}

/// Send & Receive Journal is off while this journal has other devices: what the person shares
/// can't arrive until it is on again.
private struct SwitchOffCard: View {
    let name: String
    @State private var devices = SyncDevicesModel.shared

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Send & Receive Journal is off, so what \(name) shares can't arrive.")
                Button {
                    Task(name: "Turn on Send & Receive Journal") { await devices.turnOn() }
                } label: {
                    SyncActionLabel(title: "Turn On Send & Receive Journal", isWorking: devices.isBusy)
                }
                .disabled(devices.isBusy)
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// This side's invite again, for a person who may not hold it yet: as a QR code to scan when they
/// are together, or the share sheet when they are apart.
private struct InviteBackSection: View {
    let personID: UUID
    let name: String
    let scanned: Bool
    @Environment(\.profileDirectory) private var directory
    @State private var code: PairingCode?
    @State private var codeFailed = false

    var body: some View {
        Group {
            if codeFailed {
                Section { InviteUnavailableLine() }
                    .listRowBackground(CardBackground())
            } else if let code {
                if scanned {
                    Section {
                        PairingQRCode(text: code.appURL.absoluteString)
                            .frame(maxWidth: 200)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Spacing.md)
                            .accessibilityLabel(Text("Your invite"))
                    } footer: {
                        Text("Let \(name) scan your invite too.")
                    }
                    .listRowBackground(CardBackground())
                } else {
                    Section {
                        SendInviteRow(code: code)
                    } header: {
                        Text("Yours")
                    }
                    .listRowBackground(CardBackground())
                }
            }
        }
        .task(id: personID) {
            code = try? PairingCode.invite(shownTo: personID, directory: directory)
            codeFailed = code == nil
        }
    }
}

/// Let <Name> See Your Journal?: the two ways to share and Not Now.
private struct ShareChoiceSection: View {
    let personID: UUID
    let name: String
    let onDone: () -> Void
    @State private var model = SyncPeopleModel.shared
    @State private var choosing: SyncShareScope?

    private var isWorking: Bool {
        model.working.contains(personID)
    }

    var body: some View {
        Section {
            ShareChoiceRow(
                title: "Share Everything", detail: "Every entry, session, and note. \(name) can add entries.",
                isAccented: true, isWorking: isWorking && choosing == .everything,
            ) { share(.everything) }
            ShareChoiceRow(
                title: "Share Only Sessions with \(name)",
                detail: "Just the sessions you add \(name) to. \(name) can add entries to them.",
                isAccented: true, isWorking: isWorking && choosing == .sessions,
            ) { share(.sessions) }
            ShareChoiceRow(
                title: "Not Now", detail: "You still get what \(name) shares with you.",
                isAccented: false, isWorking: false, action: onDone,
            )
        } header: {
            Text("Let \(name) See Your Journal?")
        } footer: {
            if let failure = model.failures[personID] {
                SyncFailureLine(text: failure.message)
            }
        }
        .listRowBackground(CardBackground())
        .disabled(isWorking)
    }

    private func share(_ scope: SyncShareScope) {
        choosing = scope
        Task(name: "Share my journal") {
            await model.share(with: personID, scope: scope)
            if model.failures[personID] == nil {
                onDone()
            }
        }
    }
}

/// A choice that is the whole step: its title, what it means, and a spinner while it runs.
private struct ShareChoiceRow: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let isAccented: Bool
    let isWorking: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                        .foregroundStyle(isAccented ? Theme.accent : Color.primary)
                    Text(detail)
                        .captionSecondary()
                }
                Spacer(minLength: 0)
                if isWorking {
                    ProgressView()
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
