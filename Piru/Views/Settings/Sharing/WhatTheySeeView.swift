import SwiftUI

/// "What they see", right after someone is added, with nothing chosen: Always Together, Share
/// Everything, Share Only Sessions, or Not Now. Each row is the whole step, so adding someone only to see their
/// journal never shares the owner's.
struct WhatTheySeeView: View {
    let person: PiruPerson
    let reach: ShareReceiver.Reach
    let scanned: Bool
    /// Send & Receive Journal was left off for the owner to turn on.
    let asksSwitch: Bool
    let onDone: () -> Void
    @Environment(\.profileDirectory) private var directory
    @AppStorage(.syncEnabled) private var syncOn
    private let devices = SyncDevicesModel.shared
    @State private var invite = OwnInvite()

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
                // An invite carries the owner's name, so it waits for one.
                if ShareNameSection.isNeeded(directory.invitingProfile) {
                    ShareNameSection()
                } else {
                    InviteBackSection(invite: invite, name: name, scanned: scanned, isNeeded: reach == .oneWay)
                }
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
        .task(id: OwnInvite.Key(directory: directory, shownTo: person.id)) {
            invite.load(shownTo: person.id, directory: directory)
        }
    }
}

/// Send & Receive Journal is off while this journal has other devices: what the person shares
/// can't arrive until it is on again.
struct SwitchOffCard: View {
    let name: String
    private let devices = SyncDevicesModel.shared

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Journal Sync is off, so you can't receive what \(name) shares.")
                Button {
                    Task(name: "Turn on Journal Sync") { await devices.turnOn() }
                } label: {
                    SyncActionLabel(title: "Turn On Journal Sync", isWorking: devices.isBusy)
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
    let invite: OwnInvite
    let name: String
    let scanned: Bool
    /// They do not hold this side's invite yet, so nothing shared reaches them until they do.
    let isNeeded: Bool

    var body: some View {
        if invite.isUnavailable {
            Section { InviteUnavailableLine() }
                .listRowBackground(CardBackground())
        } else if let code = invite.code {
            if scanned {
                Section {
                    PairingQRCode(text: code.appURL.absoluteString)
                        .frame(maxWidth: 200)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Spacing.md)
                        .accessibilityLabel(Text("Your invite"))
                } footer: {
                    Text("Let \(name) scan your invite too.")
                        .wrappingFooter()
                }
                .listRowBackground(CardBackground())
            } else {
                Section {
                    SendInviteRow(code: code)
                } header: {
                    Text("Yours")
                } footer: {
                    if isNeeded {
                        Text("\(name) needs your invite to add you back.")
                            .wrappingFooter()
                    }
                }
                .listRowBackground(CardBackground())
            }
        }
    }
}

/// Let <Name> See Your Journal?: the three ways to share and Not Now.
private struct ShareChoiceSection: View {
    let personID: UUID
    let name: String
    let onDone: () -> Void
    private let model = SyncPeopleModel.shared
    @State private var choosing: PersonSeesSection.Choice?
    @State private var duration = ShareDuration.untilOff

    private var isWorking: Bool {
        model.working.contains(personID)
    }

    var body: some View {
        Section {
            ShareChoiceRow(
                title: "Always Together",
                detail: "Every entry, session, and note, and \(name)'s doses show in your sessions from the same time.",
                isAccented: true, isWorking: isWorking && choosing == .together,
            ) { share(.everything, together: true) }
            ShareChoiceRow(
                title: "Share Everything", detail: "Every entry, session, and note. \(name) can add entries.",
                isAccented: true, isWorking: isWorking && choosing == .share(.everything),
            ) { share(.everything) }
            ShareChoiceRow(
                title: "Share Only Sessions with \(name)",
                detail: "Just the sessions you add \(name) to. \(name) can add entries to them.",
                isAccented: true, isWorking: isWorking && choosing == .share(.sessions),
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
                    .wrappingFooter()
            }
        }
        .listRowBackground(CardBackground())
        .disabled(isWorking)
        Section {
            ShareDurationMenu(value: Text(duration.title)) { duration = $0 }
        }
        .listRowBackground(CardBackground())
        .disabled(isWorking)
    }

    private func share(_ scope: SyncShareScope, together: Bool = false) {
        choosing = together ? .together : .share(scope)
        Task(name: "Share my journal") {
            if await model.share(with: personID, scope: scope) {
                ShareLimitStore.shared.setJournalEnd(duration.end(from: .now), for: personID)
                ShareLimitSweeper.refresh()
                if together { AlwaysTogether.start(personID) }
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
