import SwiftUI

/// The check code for the pairing with `person`, which their phone shows the
/// same: matching codes mean neither phone took someone else's code, as a
/// code sent through a message could be. It is worked out with the key of the
/// local profile they paired with, whichever profile is active.
struct PairingCheckSection: View {
    let person: PiruPerson
    @Environment(\.profileDirectory) private var directory
    @State private var groups: [String]?
    @State private var unavailable = false

    var body: some View {
        if !unavailable {
            Section {
                Group {
                    if let groups {
                        PairingCheckGrid(groups: groups)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.sm)
                .task(id: person) { await compute() }
            } header: {
                Text("Check Code")
            } footer: {
                Text("Compare this with the code on \(person.profile.name)'s phone, in person or on a call. If they match, nobody swapped your codes on the way.")
            }
            .listRowBackground(CardBackground())
        }
    }

    private func compute() async {
        let profileID = person.pairedAs ?? directory.activeProfileID
        guard let own = ShareIdentityStore.shared.existingIdentity(for: profileID) else {
            unavailable = true
            return
        }
        groups = await PairingCheck.computeCode(PairingCheck.Party(own), PairingCheck.Party(person))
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

/// Settings ▸ People ▸ someone: who they are and the check code for the
/// pairing, to compare again at any time.
struct PairedPersonView: View {
    let person: PiruPerson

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
        }
        .themedPage()
        .navigationTitle(Text(verbatim: person.profile.name))
        .inlineNavigationTitle()
    }
}
