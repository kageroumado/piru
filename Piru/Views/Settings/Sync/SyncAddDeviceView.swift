import SwiftUI

/// Add a Device, on the device that has the journal: the QR code and the code, a countdown, then
/// "Add <device>?": with the three words to compare for a typed code, without them for a scan.
struct SyncAddDeviceView: View {
    @Environment(\.appNavigator) private var navigator
    @State private var model = SyncAddDeviceModel()

    var body: some View {
        List {
            switch model.phase {
            case .starting, .adding:
                Section { ProgressView().frame(maxWidth: .infinity) }
                    .listRowBackground(CardBackground())
            case let .showing(invite, expires):
                SyncJoinCodeSection(invite: invite, expires: expires)
            case let .confirming(confirmation):
                SyncHostConfirmSection(confirmation: confirmation, model: model)
            case let .confirmingMerge(confirmation):
                // The merge question: the words are answered, so only Add is left to tap.
                SyncHostConfirmSection(confirmation: confirmation.provedByScan(), model: model)
            case let .added(name):
                SyncJoinOutcomeSection(
                    symbol: "checkmark.circle", title: "Device Added",
                    detail: "\(name) is getting your journal now.",
                )
            case let .asksToShare(name):
                SyncJoinShareAskSection(
                    name: name,
                    accept: { Task(name: "Accept sharing instead") { await model.acceptShare() } },
                    decline: { Task(name: "Decline sharing instead") { await model.declineShare() } },
                )
            case let .askedToShare(name):
                SyncJoinShareAskedSection(name: name)
            case let .sharedInstead(name):
                SyncJoinOutcomeSection(
                    symbol: "person.2", title: "Sharing Instead", detail: "\(name) is in People now. Nothing was joined.",
                )
            case .declined, .shareDeclined:
                SyncJoinOutcomeSection(
                    symbol: "xmark.circle", title: "Not Added",
                    detail: "Nothing was shared with the other device. To add it, start again with a new code.",
                )
            case let .stopped(problem):
                SyncJoinOutcomeSection(symbol: "exclamationmark.triangle", title: "Not Added", detail: problem.message)
            }
        }
        .themedPage()
        .navigationTitle("Add a Device")
        .inlineNavigationTitle()
        .toolbar {
            if case .added = model.phase {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { navigator.dismiss() }
                }
            } else {
                // Closing ends an exchange in flight; one that has ended has nothing left to cancel.
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) {
                        model.cancel()
                        navigator.dismiss()
                    }
                }
            }
        }
        .task { await model.start() }
        .onDisappear { model.cancel() }
    }
}

/// The QR code first, since scanning it is the whole join; then the code, large enough to read
/// across a table, and how long both have left.
private struct SyncJoinCodeSection: View {
    let invite: SyncJoinInvite
    let expires: Date

    var body: some View {
        Section {
            VStack(spacing: Spacing.xxl) {
                PairingQRCode(text: invite.url.absoluteString)
                    .frame(maxWidth: 240)
                    .accessibilityLabel(Text("Join code"))
                Text(verbatim: invite.code.text)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                Text("Expires in \(Text(timerInterval: Date.now ... max(expires, .now), countsDown: true))")
                    .monospacedDigit()
                    .captionSecondary()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.lg)
        } footer: {
            Text("On the new device, choose Join with a Code in Piru and type this code, or scan it.")
        }
        .listRowBackground(CardBackground())
    }
}

/// "Add <device>?": a scanned code proved itself, so one tap adds it; a typed code shows the words.
private struct SyncHostConfirmSection: View {
    let confirmation: SyncJoinConfirmation
    let model: SyncAddDeviceModel

    var body: some View {
        if confirmation.scanned {
            SyncConfirmSection(
                title: "Add \(confirmation.guest.name)?", words: nil,
                confirmTitle: "Add", declineTitle: nil,
                confirm: { Task(name: "Add the device") { await model.match() } },
                decline: { Task(name: "Decline the device") { await model.decline() } },
            )
        } else {
            SyncConfirmSection(
                title: "Add \(confirmation.guest.name)?", words: confirmation.words,
                instruction: "Check that the new device shows these three words.",
                confirm: { Task(name: "Add the device") { await model.match() } },
                decline: { Task(name: "Decline the device") { await model.decline() } },
            )
        }
    }
}

/// The question either device answers before a join: its title as the screen's title, the three
/// words large when there are words to compare, then the answer, the prominent one first.
struct SyncConfirmSection: View {
    let title: LocalizedStringKey
    let words: [String]?
    var instruction: LocalizedStringKey?
    var note: LocalizedStringKey?
    var confirmTitle: LocalizedStringResource = "They Match"
    /// `nil` when the toolbar's Cancel is the only way out, as after a scanned code.
    var declineTitle: LocalizedStringResource? = "They Don't Match"
    let confirm: () -> Void
    let decline: () -> Void

    var body: some View {
        Section {
            VStack(spacing: Spacing.xxl) {
                VStack(spacing: Spacing.md) {
                    Text(title)
                        .font(.title2.weight(.bold))
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    if let instruction {
                        Text(instruction)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }
                if let words {
                    SyncCheckWords(words: words)
                }
                if let note {
                    Text(note)
                        .font(.callout)
                        .multilineTextAlignment(.center)
                }
                VStack(spacing: Spacing.lg) {
                    GlassPillButton(title: confirmTitle, action: confirm)
                    if let declineTitle {
                        GlassPillButton(title: declineTitle, prominence: .neutral, action: decline)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.xxl)
        }
        .listRowBackground(Color.clear)
    }
}

/// The three check words, one per line, large.
struct SyncCheckWords: View {
    let words: [String]

    var body: some View {
        VStack(spacing: Spacing.md) {
            ForEach(words.indices, id: \.self) { index in
                Text(verbatim: words[index])
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.xxl)
        .background(CardBackground())
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// How a join ended: a symbol, a title and a line.
struct SyncJoinOutcomeSection: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        Section {
            VStack(spacing: Spacing.md) {
                Image(systemName: symbol)
                    .font(.largeTitle)
                    .foregroundStyle(Theme.accent)
                Text(title)
                    .font(.headline)
                Text(detail)
                    .multilineTextAlignment(.center)
                    .captionSecondary()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.lg)
        }
        .listRowBackground(CardBackground())
    }
}

/// The other journal's owner asked to share in place of the join: Share pairs back with them,
/// Don't Share ends it with nothing saved.
struct SyncJoinShareAskSection: View {
    let name: String
    let accept: () -> Void
    let decline: () -> Void

    var body: some View {
        SyncJoinOutcomeSection(
            symbol: "person.2", title: "\(name) wants to share journals instead",
            detail: "No device joins. You each keep your own journal.",
        )
        Section {
            Button("Share with \(name)", action: accept)
            Button("Don't Share", role: .cancel, action: decline)
        }
        .listRowBackground(CardBackground())
    }
}

/// This device asked to share in place of the join, and the other owner has yet to answer.
struct SyncJoinShareAskedSection: View {
    let name: String

    var body: some View {
        Section {
            Label { Text("Waiting for \(name) to accept…") } icon: { ProgressView() }
        }
        .listRowBackground(CardBackground())
    }
}

extension SyncJoinProblem {
    var message: LocalizedStringKey {
        switch self {
        case .unavailable: "Sync couldn't start on this device. Unlock it and try again."
        case .invalidCode: "A code is a number and three words, like 4 orange tiger lemon."
        case .expired: "The code expired. Start again with a new code."
        case .failed: "The code didn't work. Start again with a new code."
        case .notAdmitted: "The other device's answer didn't check out. Start again with a new code."
        case .noCopy: "Piru couldn't save a copy of this device's journal first, so nothing was merged. Free up storage and try again."
        case let .removedBefore(name):
            "\(name) was removed from this journal earlier. On \(name), go to Settings ▸ Sharing and tap Reset Sync, then add it again with a new code."
        }
    }
}
