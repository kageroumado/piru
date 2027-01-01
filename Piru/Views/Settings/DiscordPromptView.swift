import SwiftUI

/// A one-time invite to the community Discord, shown once the user is engaged (see
/// `LaunchSheetModifier`). Closing or joining both retire it — there's no repeat nag.
struct DiscordPromptView: View {
    @AppStorage(.discordPromptDismissedForever) private var dismissedForever
    @Environment(\.dismiss) private var dismiss
    @State private var contentHeight: CGFloat = 320

    var body: some View {
        VStack(spacing: Spacing.xxl) {
            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.piru(.title2))
                        .foregroundStyle(Theme.secondaryLabel)
                }
                .accessibilityLabel("Close")
            }

            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 54))
                .foregroundStyle(DiscordInvite.blurple)
                .padding(.top, Spacing.xs)
                .accessibilityHidden(true)

            Text("Piru on Discord")
                .font(.piru(.title2, weight: .bold))
                .accessibilityAddTraits(.isHeader)

            Text("Report bugs, suggest features, or compare notes with other users.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.md)

            Link(destination: DiscordInvite.url) {
                Label("Join Discord", systemImage: "arrow.up.right")
                    .cardTitle()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.xxl)
                    .background(DiscordInvite.blurple, in: skinChipShape())
                    .foregroundStyle(.white)
            }
            .accessibilityAddTraits(.isLink)
            .simultaneousGesture(TapGesture().onEnded {
                // Joining is strong intent — don't nag again.
                dismissedForever = true
            })
        }
        .padding(.horizontal, Spacing.xxxl)
        .padding(.top, Spacing.xxxl)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        // A height detent stops at the home bar, so Join sits right above it.
        .presentationDetents([.height(contentHeight)])
        .presentationDragIndicator(.visible)
    }
}
