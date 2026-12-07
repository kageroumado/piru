import SwiftUI

/// Add a Device, on the device that has the journal: the code and its QR, a countdown, then the
/// three words and "Add <device>?".
struct SyncAddDeviceView: View {
    @Environment(\.appNavigator) private var navigator
    @State private var model = SyncAddDeviceModel()

    var body: some View {
        List {
            switch model.phase {
            case .starting:
                Section { ProgressView().frame(maxWidth: .infinity) }
                    .listRowBackground(CardBackground())
            case let .showing(code, expires):
                SyncJoinCodeSection(code: code, expires: expires)
            case let .confirming(confirmation):
                SyncMatchSection(confirmation: confirmation, model: model)
            case .adding:
                Section { ProgressView().frame(maxWidth: .infinity) }
                    .listRowBackground(CardBackground())
            case let .added(name):
                SyncJoinOutcomeSection(
                    symbol: "checkmark.circle", title: "Device Added",
                    detail: "\(name) is getting your journal now.",
                )
            case .declined:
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
            ToolbarItem(placement: .cancellationAction) {
                if model.isFinished {
                    Button("Done") { navigator.dismiss() }
                } else {
                    Button("Cancel", role: .cancel) {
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

private extension SyncAddDeviceModel {
    var isFinished: Bool {
        switch phase {
        case .added, .declined, .stopped: true
        default: false
        }
    }
}

/// The code, large enough to read across a table, its QR, and how long it has left.
private struct SyncJoinCodeSection: View {
    let code: SyncJoinCode
    let expires: Date

    var body: some View {
        Section {
            VStack(spacing: Spacing.lg) {
                Text(verbatim: code.text)
                    .font(.title.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                PairingQRCode(text: code.url.absoluteString)
                    .frame(maxWidth: 220)
                    .accessibilityLabel(Text("Join code"))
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

/// "Add <device>?" with the three words, They Match and They Don't Match.
private struct SyncMatchSection: View {
    let confirmation: SyncJoinConfirmation
    let model: SyncAddDeviceModel

    var body: some View {
        Section {
            SyncCheckWords(words: confirmation.words)
            Button("They Match") {
                Task(name: "Add the device") { await model.match() }
            }
            .frame(maxWidth: .infinity)
            Button("They Don't Match", role: .destructive) {
                Task(name: "Decline the device") { await model.decline() }
            }
            .frame(maxWidth: .infinity)
        } header: {
            Text("Add \(confirmation.guest.name)?")
                .font(.headline)
                .textCase(nil)
        } footer: {
            Text("Check that the new device shows these three words.")
        }
        .listRowBackground(CardBackground())
    }
}

/// The three check words, one per line, large.
struct SyncCheckWords: View {
    let words: [String]

    var body: some View {
        VStack(spacing: Spacing.sm) {
            ForEach(words.indices, id: \.self) { index in
                Text(verbatim: words[index])
                    .font(.title2.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.md)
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

extension SyncJoinProblem {
    var message: LocalizedStringKey {
        switch self {
        case .unavailable: "Sync couldn't start on this device. Unlock it and try again."
        case .invalidCode: "A code is a number and three words, like 4 orange tiger lemon."
        case .expired: "The code expired. Start again with a new code."
        case .failed: "The code didn't work. Start again with a new code."
        case .notAdmitted: "The other device's answer didn't check out. Start again with a new code."
        }
    }
}
