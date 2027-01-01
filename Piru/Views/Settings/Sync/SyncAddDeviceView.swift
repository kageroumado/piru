import SwiftUI

/// Connect with a Code, on the device that shows its code: the QR code and the code, a countdown,
/// then "Add <device> to your devices?": with the three words to compare for a typed code, without
/// them for a scan. A device that holds entries of its own brings the merge question instead.
struct SyncAddDeviceView: View {
    /// Switches the sheet to taking the other device's code; `nil` on a device that only shows its own.
    var switchFace: (() -> Void)?
    /// Leaves for Sharing; `nil` where there is no Sharing to go to.
    var openSharing: (() -> Void)?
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
                if let switchFace {
                    Section {
                        Button(action: switchFace) {
                            Label("Scan or Enter a Code", systemImage: "qrcode.viewfinder")
                        }
                    }
                    .listRowBackground(CardBackground())
                }
                if let openSharing {
                    SyncWrongDoorSection(detail: "To let them see your journal, use Sharing.") {
                        model.cancel()
                        openSharing()
                    }
                }
            case let .confirming(confirmation):
                SyncHostConfirmSection(confirmation: confirmation, model: model)
            case let .awaitingGuest(confirmation):
                SyncHostWaitingSection(name: confirmation.guest.name)
            case let .confirmingMerge(confirmation):
                if let question = model.shareQuestion {
                    SyncShareQuestionSection(question: question, share: model)
                } else {
                    SyncMergeQuestionSection(confirmation: confirmation, isHost: true, share: model) {
                        Task(name: "Merge the journals") { await model.match() }
                    }
                }
            case let .added(name):
                if model.mergedJournals {
                    SyncJoinOutcomeSection(
                        symbol: "arrow.triangle.merge", title: "Journals Merged",
                        detail: "On this device and \(name). To undo, open Your Devices.",
                    )
                } else {
                    SyncJoinOutcomeSection(
                        symbol: "checkmark.circle", title: "Device Added",
                        detail: "\(name) is syncing your journal now.",
                    )
                }
            case let .asksToShare(name):
                if let question = model.shareQuestion {
                    SyncShareQuestionSection(question: question, share: model)
                } else {
                    SyncShareAskSection(name: name, share: model)
                }
            case let .askedToShare(name):
                SyncJoinShareAskedSection(name: name)
            case let .sharedInstead(name):
                SyncSharedInsteadSection(name: name)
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
        // The account's question comes before any code: its sheet takes this one's place.
        .onChange(of: model.phase) { _, phase in
            if phase == .stopped(.accountQuestion) {
                navigator.present(.syncAccountMerge, replacingTop: true)
            }
        }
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
                Text("Only for your own devices. The device receives your full journal and can edit it.")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                PairingQRCode(text: invite.url.absoluteString)
                    .frame(maxWidth: 240)
                    .accessibilityLabel(Text("Code"))
                Text(verbatim: invite.code.text)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                Text("Expires in \(Text(timerInterval: Date.now ... max(expires, .now), countsDown: true))")
                    .monospacedDigit()
                    .captionSecondary()
                // Typed words carry no server, so the person reads it here and sets the same
                // one on the other device.
                if case let .own(host) = invite.server {
                    Text("Server: \(host.name)")
                        .captionSecondary()
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.lg)
        } footer: {
            Text("On your other device, open Piru and go to Settings ▸ Devices & Backup ▸ Your Devices ▸ Connect with a Code.")
                .wrappingFooter()
        }
        .listRowBackground(CardBackground())
    }
}

/// "Add <device> to your devices?": a scanned code proved itself, so one tap adds it; a typed
/// code shows the words.
private struct SyncHostConfirmSection: View {
    let confirmation: SyncJoinConfirmation
    let model: SyncAddDeviceModel

    var body: some View {
        if confirmation.scanned {
            SyncConfirmSection(
                title: "Add \(confirmation.guest.name) to your devices?", words: nil,
                instruction: "It receives your journal and can edit it.",
                confirmTitle: "Add \(confirmation.guest.name)", declineTitle: nil,
                confirm: { Task(name: "Add the device") { await model.match() } },
                decline: { Task(name: "Decline the device") { await model.decline() } },
            )
        } else {
            // Every code this device shows has a QR code, so a reveal without its proof means the
            // code was typed: a person whose other device scanned it can tell something is wrong.
            SyncConfirmSection(
                title: "Add \(confirmation.guest.name) to your devices?", words: confirmation.words,
                instruction: "Check that \(confirmation.guest.name) shows these three words. It receives your journal and can edit it.",
                note: "\(confirmation.guest.name) typed the code.",
                confirmTitle: "Add \(confirmation.guest.name)", declineTitle: "The Words Don't Match",
                confirm: { Task(name: "Add the device") { await model.match() } },
                decline: { Task(name: "Decline the device") { await model.decline() } },
            )
        }
    }
}

/// This device said yes, and the new device's person has yet to: it is admitted once they do.
private struct SyncHostWaitingSection: View {
    let name: String

    var body: some View {
        Section {
            Label { Text("Waiting for \(name) to confirm…") } icon: { ProgressView() }
        }
        .listRowBackground(CardBackground())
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
    /// `nil` when the toolbar's Close is the only way out, as after a scanned code.
    var declineTitle: LocalizedStringResource? = "The Words Don't Match"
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
        case .unavailable: "Piru couldn't start syncing on this device. Unlock it and try again."
        case .invalidCode: "A code is a number and three words, like 4 orange tiger lemon."
        case .expired: "The code expired. Start again with a new code."
        case .failed: "The code didn't work. Start again with a new code."
        case .connection: "That didn't work. Check your connection and try again."
        case .notAdmitted: "The other device's response couldn't be verified. Start again with a new code."
        case .noCopy: "Piru couldn't save a copy of this device's journal first, so nothing was merged. Free up storage and try again."
        case .accountQuestion: "First choose whether to merge this device's journal with the one on your Apple Account."
        case .otherServer(.piru):
            "This code is from a device that uses Piru's server. To connect the two, choose the same server on both in Settings ▸ Devices & Backup ▸ Server."
        // The address a link names is never shown: the person reads it on their other device.
        case .otherServer(.own):
            "This code is from a device that uses its own server. To connect the two, choose the same server on both in Settings ▸ Devices & Backup ▸ Server. The other device shows its server under the code."
        case let .removedBefore(name):
            "\(name) was previously removed from your devices. On \(name), open Settings ▸ Devices & Backup ▸ Your Devices in Piru, tap that device, and choose Remove This Device. Then connect it again with a new code."
        }
    }
}
