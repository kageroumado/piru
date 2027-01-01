import SwiftData
import SwiftUI

/// What the Mac Journal's detail pane shows with nothing open beside the timeline:
/// the session that is running, else what is in the body now. Opening a record
/// replaces it, and closing the record brings it back.
struct JournalRestingDetail: View {
    @Environment(\.modelContext) private var modelContext
    @State private var sessionID: UUID?

    /// The running doses: the live session is read again when they change.
    private var runningDoses: [UUID] {
        ActiveSessionManager.shared.activeEntries.compactMap(\.snapshot.id)
    }

    var body: some View {
        Group {
            if let sessionID {
                PushRouteView(route: .session(id: sessionID))
            } else {
                PushRouteView(route: .insightGroup(.inYourBody))
            }
        }
        .task(id: runningDoses) {
            sessionID = ActiveSessionManager.shared.liveSession(in: modelContext)?.id
        }
    }
}
