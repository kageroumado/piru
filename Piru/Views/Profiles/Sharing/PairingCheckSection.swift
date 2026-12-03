import SwiftUI

/// The check code for the pairing with `person`, which their phone shows the
/// same: matching codes mean neither phone took someone else's code, as a
/// code sent through a message could be.
struct PairingCheckSection: View {
    let person: PiruPerson
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        if let own = ShareIdentityStore.shared.existingIdentity(for: directory.activeProfileID) {
            let lines = PairingCheck.lines(own, person)
            Section {
                VStack(spacing: Spacing.xs) {
                    ForEach(lines, id: \.self) { line in
                        Text(verbatim: line)
                            .font(.title2.monospacedDigit().weight(.semibold))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.sm)
                .accessibilityElement(children: .combine)
                #if !os(Android)
                    .speechSpellsOutCharacters()
                #endif
            } header: {
                Text("Check Code")
            } footer: {
                Text("Compare this with the code on \(person.profile.name)'s phone, in person or on a call. If they match, nobody swapped your codes on the way.")
            }
            .listRowBackground(CardBackground())
        }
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
