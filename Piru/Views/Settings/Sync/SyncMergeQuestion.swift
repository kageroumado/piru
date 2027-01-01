import SwiftUI

/// One journal in the merge question: the device that holds it, whose it is, and how much is in it.
struct SyncJournalTile: View {
    let symbol: String
    let device: Text
    /// The journal owner's name, or empty when they have not named themselves.
    var owner = ""
    var holdings: SyncJoinHoldings?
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
    let share: any SyncShareInstead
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
                    } else if share.shareInsteadName != nil, confirmation.ownersDiffer {
                        GlassPillButton(title: "Not Mine: Share Instead") { share.run { await share.shareInstead() } }
                        GlassPillButton(title: "Merge Both Journals", prominence: .neutral, action: merge)
                    } else {
                        GlassPillButton(title: "Merge Both Journals", action: merge)
                        if share.shareInsteadName != nil {
                            GlassPillButton(title: "Not Mine: Share Instead", prominence: .neutral) { share.run { await share.shareInstead() } }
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
/// answer the same calls, and the sections read them straight from the model.
@MainActor
protocol SyncShareInstead: AnyObject {
    /// The other journal's owner, while the question on screen can end as a share.
    var shareInsteadName: String? { get }
    /// A share is on its way out or being saved.
    var isSharing: Bool { get }
    /// What the person answers before the other owner is saved.
    var shareQuestion: SyncJoinShareQuestion? { get }
    /// The exchange whose words are still to compare before a share is accepted.
    var shareWordsToConfirm: SyncJoinConfirmation? { get }
    func confirmWords()
    func shareInstead() async
    func acceptShare() async
    func answerShare(_ response: SyncJoinShareResponse) async
    func declineShare() async
}

extension SyncShareInstead {
    func run(_ step: @escaping () async -> Void) {
        Task(name: "Share instead of joining") { await step() }
    }
}

extension SyncAddDeviceModel: SyncShareInstead {}

extension SyncJoinModel: SyncShareInstead {}

/// The other journal's owner asked to share in place of the join. With a typed code the words
/// are compared here first: sharing with them trusts the device at the other end.
struct SyncShareAskSection: View {
    let name: String
    let share: any SyncShareInstead

    var body: some View {
        SyncJoinOutcomeSection(
            symbol: "person.2", title: "\(name) wants to share journals instead",
            detail: "No device joins. You each keep your own journal.",
        )
        if let words = share.shareWordsToConfirm {
            Section {
                SyncCheckWords(words: words.words)
                    .listRowInsets(EdgeInsets())
            } footer: {
                Text("Check that \(name) shows these three words.")
                    .wrappingFooter()
            }
            .listRowBackground(Color.clear)
        }
        Section {
            if share.isSharing {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                Button("Share with \(name)") {
                    share.confirmWords()
                    share.run { await share.acceptShare() }
                }
                Button("Don't Share", role: .cancel) { share.run { await share.declineShare() } }
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// The other owner looks like someone already under Sharing on this device: a name of their own
/// for the new one, or a new key for the one who is there.
struct SyncShareQuestionSection: View {
    let question: SyncJoinShareQuestion
    let share: any SyncShareInstead
    @State private var name = ""

    var body: some View {
        switch question {
        case let .lookalike(person):
            Section {
                TextField("Name", text: $name, prompt: Text("Name for this person"))
                    .wordsAutocapitalize()
                Button("Add") { share.run { await share.answerShare(.named(name.trimmingCharacters(in: .whitespaces))) } }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || share.isSharing)
                Button("Cancel", role: .cancel) { share.run { await share.answerShare(.stop) } }
            } header: {
                Text("You already share with someone called \(person.profile.name)")
            } footer: {
                Text("This is a different device. Choose a distinct name for this person.")
                    .wrappingFooter()
            }
            .listRowBackground(CardBackground())
        case let .keyChanged(person):
            Section {
                Button("Replace \(person.profile.name)") { share.run { await share.answerShare(.replaceKey) } }
                    .disabled(share.isSharing)
                Button("Cancel", role: .cancel) { share.run { await share.answerShare(.stop) } }
            } header: {
                Text("\(person.profile.name) is on a new phone or reinstalled Piru")
            } footer: {
                Text("Replace only if \(person.profile.name) is with you.")
                    .wrappingFooter()
            }
            .listRowBackground(CardBackground())
        }
    }
}

/// The one line under a merge question.
enum SyncMergeNote {
    static let text: LocalizedStringKey =
        "Entries, medications, inventory, and shortcuts that are on both will appear twice. Each device keeps a copy from before in Saved Copies."
}

/// The join ended with the other owner added as a person: what happened, and the way to what
/// they see of this journal, which nothing has chosen yet.
struct SyncSharedInsteadSection: View {
    let name: String
    @Environment(\.profileDirectory) private var directory

    /// Names the screen the person is listed on, which differs by platform.
    private var detail: LocalizedStringKey {
        #if os(Android)
            "\(name) is under Sharing now. No device was added."
        #else
            "\(name) is in Profiles now. No device was added."
        #endif
    }

    var body: some View {
        SyncJoinOutcomeSection(symbol: "person.2", title: "Sharing Instead", detail: detail)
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
