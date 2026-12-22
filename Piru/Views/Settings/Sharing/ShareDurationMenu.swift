import SwiftUI

/// Sharing Duration: the row that says how long a share lasts and lets it be
/// changed, wherever a share is made or shown (a person's page, What They See,
/// Add People). The caller holds what is chosen (``ShareLimitStore`` for a
/// share in force, its own state for one about to be made).
struct ShareDurationMenu: View {
    /// What the row shows as chosen.
    let value: Text
    let onPick: (ShareDuration) -> Void

    var body: some View {
        Menu {
            ForEach(ShareDuration.allCases) { duration in
                Button {
                    onPick(duration)
                } label: {
                    Text(duration.title)
                }
            }
        } label: {
            LabeledContent {
                value
            } label: {
                Text("Sharing Duration")
                    .foregroundStyle(Color.primary)
            }
            .contentShape(.rect)
        }
    }

    /// A share in force: "Until Dec 14, 03:00", or Until Turned Off with no end set.
    static func value(end: Date?) -> Text {
        end.map { Text("Until \($0.formatted(.dateTime.month(.abbreviated).day().hour().minute()))") }
            ?? Text(ShareDuration.untilOff.title)
    }
}
