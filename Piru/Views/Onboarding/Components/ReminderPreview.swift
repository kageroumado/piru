import SwiftUI

/// A notification as it will arrive: who sends it, when, and what it says.
struct ReminderPreview: View {
    let title: String
    var message: String?
    let time: String

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.lg) {
            Image("AppIconArtwork")
                .resizable()
                .interpolation(.high)
                .frame(width: 38, height: 38)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: title)
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: Spacing.md)
                    Text(verbatim: time)
                        .captionSecondary()
                }
                if let message, !message.isEmpty {
                    Text(verbatim: message)
                        .font(.subheadline)
                }
            }
            .contentTransition(.opacity)
        }
        .accessibilityElement(children: .combine)
    }
}
