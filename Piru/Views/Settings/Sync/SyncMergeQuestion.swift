import SwiftUI

/// One journal in the merge question: the device that holds it, whose it is, and how much is in it.
struct SyncJournalTile: View {
    let symbol: String
    let device: Text
    /// The journal owner's name, or empty when they have not named themselves.
    var owner = ""
    var holdings: SyncJoinHoldings?
    /// What stands under the device when there are no counts to show.
    var caption: LocalizedStringKey?
    /// The two journals name different owners.
    var flagged = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Label { device } icon: { Image(systemName: symbol) }
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
            if !owner.isEmpty {
                Text("\(owner)'s Journal")
                    .font(.footnote.weight(flagged ? .semibold : .regular))
                    .foregroundStyle(flagged ? AnyShapeStyle(.orange) : AnyShapeStyle(Theme.secondaryLabel))
            }
            if let holdings {
                Text(holdings.entries, format: .number)
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Entries")
                    Text("^[\(holdings.sessions) session](inflect: true)")
                    Text("^[\(holdings.medications) medication](inflect: true)")
                }
                .font(.footnote)
                .foregroundStyle(Theme.secondaryLabel)
            } else if let caption {
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(Spacing.xxl)
        .background(CardBackground())
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// "Are both of these yours?": the two journals side by side, then Merge, Share Instead when the
/// other journal's owner can be shared with, and the way out. When the journals name different
/// owners, sharing is the first answer.
struct SyncMergeQuestionSection: View {
    let confirmation: SyncJoinConfirmation
    /// This device is the one the other joins.
    let isHost: Bool
    let share: SyncShareControls
    let merge: () -> Void

    private var mine: SyncJoinHoldings {
        isHost ? confirmation.hostHoldings : confirmation.guestHoldings
    }

    private var theirs: SyncJoinHoldings {
        isHost ? confirmation.guestHoldings : confirmation.hostHoldings
    }

    private var other: SyncJoinParty {
        isHost ? confirmation.guest : confirmation.host
    }

    var body: some View {
        Section {
            VStack(spacing: Spacing.xxl) {
                Text("Are both of these yours?")
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .top, spacing: Spacing.xl) {
                    SyncJournalTile(
                        symbol: ThisDevice.symbol, device: Text(ThisDevice.title), owner: mine.owner, holdings: mine,
                        flagged: confirmation.ownersDiffer,
                    )
                    SyncJournalTile(
                        symbol: other.symbol, device: Text(verbatim: other.name), owner: theirs.owner, holdings: theirs,
                        flagged: confirmation.ownersDiffer,
                    )
                }
                Text(SyncMergeNote.text)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryLabel)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: Spacing.lg) {
                    if share.isSharing {
                        ProgressView()
                    } else if share.name != nil, confirmation.ownersDiffer {
                        GlassPillButton(title: "Not Mine: Share Instead") { share.run(share.share) }
                        GlassPillButton(title: "Merge Both Journals", prominence: .neutral, action: merge)
                    } else {
                        GlassPillButton(title: "Merge Both Journals", action: merge)
                        if share.name != nil {
                            GlassPillButton(title: "Not Mine: Share Instead", prominence: .neutral) { share.run(share.share) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.xxl)
        }
        .listRowBackground(Color.clear)
    }
}

extension SyncJoinParty {
    var symbol: String {
        switch platform {
        case "macOS": "laptopcomputer"
        case "Android": "smartphone"
        default: "iphone"
        }
    }
}

/// What either join screen needs to end a join as a share between two people: both join models
/// answer the same calls.
struct SyncShareControls {
    /// The other journal's owner, while the question on screen can end as a share.
    let name: String?
    /// A share is on its way out or being saved.
    let isSharing: Bool
    /// What the person answers before the other owner is saved.
    let question: SyncJoinShareQuestion?
    /// The exchange whose words are still to compare before a share is accepted.
    let wordsToConfirm: SyncJoinConfirmation?
    let confirmWords: () -> Void
    let share: () async -> Void
    let accept: () async -> Void
    let answer: (SyncJoinShareResponse) async -> Void
    let decline: () async -> Void

    func run(_ step: @escaping () async -> Void) {
        Task(name: "Share instead of joining") { await step() }
    }
}

extension SyncAddDeviceModel {
    var shareControls: SyncShareControls {
        SyncShareControls(
            name: shareInsteadName, isSharing: isSharing, question: shareQuestion, wordsToConfirm: shareWordsToConfirm,
            confirmWords: confirmWords, share: shareInstead, accept: acceptShare, answer: answerShare, decline: declineShare,
        )
    }
}

extension SyncJoinModel {
    var shareControls: SyncShareControls {
        SyncShareControls(
            name: shareInsteadName, isSharing: isSharing, question: shareQuestion, wordsToConfirm: shareWordsToConfirm,
            confirmWords: confirmWords, share: shareInstead, accept: acceptShare, answer: answerShare, decline: declineShare,
        )
    }
}

/// The other journal's owner asked to share in place of the join. With a typed code the words
/// are compared here first: sharing with them trusts the device at the other end.
struct SyncShareAskSection: View {
    let name: String
    let share: SyncShareControls

    var body: some View {
        SyncJoinOutcomeSection(
            symbol: "person.2", title: "\(name) wants to share journals instead",
            detail: "No device joins. You each keep your own journal.",
        )
        if let words = share.wordsToConfirm {
            Section {
                SyncCheckWords(words: words.words)
                    .listRowInsets(EdgeInsets())
            } footer: {
                Text("Check that \(name) shows these three words.")
            }
            .listRowBackground(Color.clear)
        }
        Section {
            if share.isSharing {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                Button("Share with \(name)") {
                    share.confirmWords()
                    share.run(share.accept)
                }
                Button("Don't Share", role: .cancel) { share.run(share.decline) }
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// The other owner looks like someone already under Sharing on this device: a name of their own
/// for the new one, or a new key for the one who is there.
struct SyncShareQuestionSection: View {
    let question: SyncJoinShareQuestion
    let share: SyncShareControls
    @State private var name = ""

    var body: some View {
        switch question {
        case let .lookalike(person):
            Section {
                TextField("Name", text: $name, prompt: Text("Name for the new one"))
                    .wordsAutocapitalize()
                Button("Add") { share.run { await share.answer(.named(name.trimmingCharacters(in: .whitespaces))) } }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || share.isSharing)
                Button("Cancel", role: .cancel) { share.run { await share.answer(.stop) } }
            } header: {
                Text("You already share with someone called \(person.profile.name)")
            } footer: {
                Text("This is a different phone. Give the new one a name you can tell apart.")
            }
            .listRowBackground(CardBackground())
        case let .keyChanged(person):
            Section {
                Button("Replace \(person.profile.name)") { share.run { await share.answer(.replaceKey) } }
                    .disabled(share.isSharing)
                Button("Cancel", role: .cancel) { share.run { await share.answer(.stop) } }
            } header: {
                Text("\(person.profile.name) is on a new phone or reinstalled Piru")
            } footer: {
                Text("Replace only if \(person.profile.name) is with you.")
            }
            .listRowBackground(CardBackground())
        }
    }
}

/// The one line under a merge question.
enum SyncMergeNote {
    static let text: LocalizedStringKey =
        "Medications, inventory, and shortcuts that are on both will appear twice. Each device keeps a copy from before in Saved Copies."
}

/// The join ended with the other owner under Sharing: what happened, and the way to what they
/// see of this journal, which nothing has chosen yet.
struct SyncSharedInsteadSection: View {
    let name: String
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        SyncJoinOutcomeSection(
            symbol: "person.2", title: "Sharing Instead",
            detail: "\(name) is under Sharing now. No device was added.",
        )
        // Found by the name they were added under; two people showing under it give no link.
        let matches = directory.people.filter { $0.profile.name == name }
        if matches.count == 1, let person = matches.first {
            Section {
                NavigationLink {
                    PersonPageView(personID: person.id)
                } label: {
                    Text("Choose What \(name) Sees")
                }
            }
            .listRowBackground(CardBackground())
        }
    }
}
