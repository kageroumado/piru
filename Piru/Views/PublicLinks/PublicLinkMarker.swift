import SwiftData
import SwiftUI

/// A quiet pill on the session screen while the session has a public link that has not ended,
/// so a link that is up is never forgotten. Tapping it opens the link's card.
struct PublicLinkMarker: View {
    let session: Session

    @Environment(\.profileDirectory) private var directory
    @Query private var rows: [PublishedShare]
    @State private var showsCard = false

    init(session: Session) {
        self.session = session
        let id = session.id
        _rows = Query(filter: #Predicate<PublishedShare> { $0.sessionID == id })
    }

    var body: some View {
        if let link = PublicShareService.shownLink(among: rows), !link.hasEnded(),
           PublicShareService.isOffered(for: session.id, directory: directory) {
            Button {
                showsCard = true
            } label: {
                Label(
                    link.autoUpdateWhileLive ? LocalizedStringKey("Live link") : "Link shared",
                    systemImage: link.autoUpdateWhileLive ? "dot.radiowaves.left.and.right" : "link",
                )
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, Spacing.xs)
                .background(Theme.accent.opacity(Theme.Opacity.tint), in: .capsule)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Shows the session's public web link"))
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            .sheet(isPresented: $showsCard) {
                PublicLinkSheet(session: session)
            }
        }
    }
}
