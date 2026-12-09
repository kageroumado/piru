import SwiftUI

/// The check code for the pairing with `person`, which their phone shows the
/// same: matching codes mean neither phone took someone else's code, as a
/// code sent through a message could be. It is worked out with the key of the
/// local profile they paired with, whichever profile is active.
///
/// When that profile isn't known (a pairing recorded before it was kept, on a
/// phone with several profiles) or no longer exists, a code worked out with
/// another key could never match, so the section says when it will show
/// instead: a share they send names the profile it is sealed to.
struct PairingCheckSection: View {
    let person: PiruPerson
    @Environment(\.profileDirectory) private var directory
    @State private var check: Check = .computing

    enum Check: Equatable {
        case computing
        case code([String])
        /// Which of this phone's keys they hold is unknown until they send a
        /// session.
        case awaitingShare
        /// This side has no key yet: they cannot hold one.
        case none
    }

    var body: some View {
        if check != .none {
            Section {
                Group {
                    switch check {
                    case let .code(groups):
                        PairingCheckGrid(groups: groups)
                    case .awaitingShare:
                        Text("The check code shows here once \(person.profile.name) sends you a session.")
                            .foregroundStyle(Theme.secondaryLabel)
                    case .computing, .none:
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.sm)
                .task(id: person) { await compute() }
            } header: {
                Text("Check Code")
            } footer: {
                if case .code = check {
                    Text("Compare this with the code on \(person.profile.name)'s phone, in person or on a call. If they match, nobody swapped your codes on the way.")
                }
            }
            .listRowBackground(CardBackground())
        }
    }

    private func compute() async {
        guard let profileID = Self.profile(for: person, among: directory.profiles.map(\.id), active: directory.activeProfileID) else {
            check = .awaitingShare
            return
        }
        guard let own = ShareIdentityStore.shared.existingIdentity(for: profileID) else {
            check = .none
            return
        }
        check = await .code(PairingCheck.computeCode(PairingCheck.Party(own), PairingCheck.Party(person)))
    }

    /// The local profile whose key `person` holds: the one recorded, if it
    /// still exists; the active one for an older record on a phone with one
    /// profile; `nil` when it can't be told.
    static func profile(for person: PiruPerson, among profiles: [UUID], active: UUID) -> UUID? {
        if let pairedAs = person.pairedAs {
            return profiles.contains(pairedAs) ? pairedAs : nil
        }
        return profiles.count == 1 ? active : nil
    }
}

/// The twelve groups of a check code in rows, three to a row and fewer at
/// the accessibility text sizes, so no group is cut off. VoiceOver reads it
/// as one element, a group at a time, digit by digit.
private struct PairingCheckGrid: View {
    let groups: [String]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var perRow: Int {
        if dynamicTypeSize >= .accessibility3 {
            1
        } else if dynamicTypeSize.isAccessibilitySize {
            2
        } else {
            3
        }
    }

    private var rows: [String] {
        stride(from: 0, to: groups.count, by: perRow).map { start in
            groups[start ..< min(start + perRow, groups.count)].joined(separator: "  ")
        }
    }

    var body: some View {
        VStack(spacing: Spacing.xs) {
            let rows = rows
            ForEach(rows.indices, id: \.self) { index in
                Text(verbatim: rows[index])
                    .font(.title2.monospacedDigit().weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
    }

    private var spokenLabel: Text {
        #if os(Android)
            Text(verbatim: groups.joined(separator: ", "))
        #else
            Text(verbatim: groups.joined(separator: ", ")).speechSpellsOutCharacters()
        #endif
    }
}

/// Settings ▸ People ▸ someone: who they are, the check code for the
/// pairing, to compare again at any time, and the way to Sharing, where who
/// has the owner's journal is listed.
struct PairedPersonView: View {
    let person: PiruPerson
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        List {
            Section {
                VStack(spacing: Spacing.md) {
                    ProfileAvatarView(person.profile, diameter: 64)
                    Text(verbatim: person.profile.name)
                        .font(.title3.weight(.semibold))
                    Text("Paired \(person.pairedAt.formatted(date: .abbreviated, time: .omitted))")
                        .captionSecondary()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.md)
            }
            .listRowBackground(Color.clear)
            PairingCheckSection(person: person)
            if directory.offersSync {
                PairedPersonSharingSection(person: person)
            }
        }
        .themedPage()
        .navigationTitle(Text(verbatim: person.profile.name))
        .inlineNavigationTitle()
    }
}

/// A paired person's sharing: Share My Journal with what they read, their journal when they share
/// it with the owner, and Settings ▸ Sharing.
private struct PairedPersonSharingSection: View {
    let person: PiruPerson
    @State private var model = SyncPeopleModel.shared

    var body: some View {
        Section {
            NavigationLink {
                ShareJournalView(person: person)
            } label: {
                LabeledContent {
                    if let scope = model.scope(of: person.id) {
                        Text(scope.title)
                    } else {
                        Text("Off")
                    }
                } label: {
                    Label("Share My Journal", systemImage: "person.2")
                }
            }
            if model.sharesWithOwner(person.id) {
                NavigationLink {
                    LinkedJournalView(person: person)
                } label: {
                    Label("\(person.profile.name)'s Journal", systemImage: "book")
                }
            }
            NavigationLink {
                SharingView()
            } label: {
                Label("Sharing", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .listRowBackground(CardBackground())
        .task { await model.refreshWhileVisible() }
    }
}
