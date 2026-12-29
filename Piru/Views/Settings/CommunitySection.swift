import SwiftUI

/// The community Discord server: the one invite link every screen that offers
/// it opens, and the brand color it is shown in.
enum DiscordInvite {
    static let url = URL(string: "https://discord.gg/hbpMZhPSdx")!
    static let blurple = Oklch(l: 0.5774, c: 0.2091, h: 273.85).displayP3.color
}

/// Where Piru lives outside the app: the source repository and its two
/// developers' X accounts.
enum CommunityLinks {
    static let repository = URL(string: "https://github.com/kageroumado/piru")!
    static let kageroumado = URL(string: "https://x.com/kageroumado")!
    static let pharmacykitty = URL(string: "https://x.com/pharmacykitty")!
}

/// Settings' standing links to the people behind Piru: a rating on the App
/// Store, the Discord server for help and suggestions, the GitHub repository,
/// and the developers on X. The launch invite (``DiscordPromptView``) shows
/// once; this section stays.
struct CommunitySection: View {
    var body: some View {
        Section {
            #if !os(Android)
                CommunityLinkRow(
                    destination: ReviewPrompt.writeReviewURL, systemImage: "star.fill", tint: .yellow,
                    title: Text("Rate Piru"), detail: Text("On the App Store"),
                )
            #endif
            CommunityLinkRow(
                destination: DiscordInvite.url, systemImage: "bubble.left.and.bubble.right.fill", tint: DiscordInvite.blurple,
                title: Text("Discord"), detail: Text("Help and suggestions"),
            )
            CommunityLinkRow(
                destination: CommunityLinks.repository, systemImage: "chevron.left.forwardslash.chevron.right", tint: Theme.secondaryLabel,
                title: Text("GitHub"), detail: Text("Source code and contributions"),
            )
            CommunityLinkRow(
                destination: CommunityLinks.kageroumado, systemImage: "at", tint: Theme.secondaryLabel,
                title: Text(verbatim: "@kageroumado"), detail: Text("On X"),
            )
            CommunityLinkRow(
                destination: CommunityLinks.pharmacykitty, systemImage: "at", tint: Theme.secondaryLabel,
                title: Text(verbatim: "@pharmacykitty"), detail: Text("On X"),
            )
        }
    }
}

/// One outbound link: icon, title over a caption, and the arrow that says it
/// leaves the app.
private struct CommunityLinkRow: View {
    let destination: URL
    let systemImage: String
    let tint: Color
    let title: Text
    let detail: Text

    var body: some View {
        Link(destination: destination) {
            HStack(spacing: Spacing.md) {
                Label {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        title
                            .foregroundStyle(Color.primary)
                        detail
                            .captionSecondary()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } icon: {
                    Image(systemName: systemImage)
                        .foregroundStyle(tint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                    .accessibilityHidden(true)
            }
        }
    }
}
