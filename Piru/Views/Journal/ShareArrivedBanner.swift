import SwiftUI

/// The Journal's one-time notice that someone began sharing their journal with the owner: who,
/// opening their journal on a tap. It goes once that journal is opened or the notice is dismissed,
/// and the next person waiting, if any, takes its place.
struct ShareArrivedBanner: View {
    @AppStorage(SyncArrivedShares.key) private var stored = ""
    @Environment(\.profileDirectory) private var directory
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        if let person = SyncArrivedShares.ids(in: stored).lazy.compactMap(directory.person(id:))
            .first(where: { directory.isLinkedMirror($0.id) }) {
            HStack(spacing: Spacing.md) {
                Button {
                    SyncArrivedShares.acknowledge(person.id)
                    open(person.id)
                } label: {
                    HStack(spacing: Spacing.lg) {
                        ProfileAvatarView(person.profile, diameter: 28)
                            .accessibilityHidden(true)
                        Text("\(person.profile.name) shares their journal with you")
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Button {
                    withAnimation(.smooth(duration: 0.25)) { SyncArrivedShares.acknowledge(person.id) }
                } label: {
                    // A full 44-point target of its own. No chevron goes beside it: the two read as
                    // one cramped control.
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                        .frame(width: Layout.closeTarget, height: Layout.closeTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Dismiss"))
            }
            .padding(.leading, Spacing.xl)
            .padding(.trailing, Spacing.xs)
            .padding(.vertical, Spacing.xs)
            .themeCard()
        }
    }

    /// Opens the sharer's journal: their linked profile, or on Android, which keeps one journal,
    /// a sheet of it.
    private func open(_ sharer: UUID) {
        #if os(Android)
            navigator.present(.linkedJournal(sharer: sharer))
        #else
            Task(name: "Open linked profile") { await ProfileSwitcher.switchTo(sharer) }
        #endif
    }

    private enum Layout {
        static let closeTarget: CGFloat = 44
    }
}

/// The journal `sharer` shares with the owner, as the root of a sheet: where
/// ``ShareArrivedBanner`` lands on Android.
struct LinkedJournalSheet: View {
    let sharer: UUID
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        if let person = directory.person(id: sharer), directory.isLinkedMirror(sharer) {
            LinkedJournalView(person: person)
        } else {
            // The share ended while its notice waited: an empty page that still closes.
            Text("Nothing here yet.")
                .foregroundStyle(Theme.secondaryLabel)
        }
    }
}
