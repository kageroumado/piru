// Ways to support Piru on Android: a Settings row under Discord and one launch sheet some
// launches after the Discord invite, both opening kagerou.glass/refill/ (Ko-fi, Throne, Monero,
// Bitcoin). Google Play's payments policy forbids an in-app link to donations outside Play
// billing, so a copy Play installed shows neither; GitHub and Obtainium installs show both.
// Wired into upstream by patches/0039-support-piru.patch.

import Foundation
import SkipBridge
import SkipFuse
import SwiftUI

/// Where support goes, who is offered it, and when the launch sheet is due.
enum SupportPiru {
    static let url = URL(string: "https://kagerou.glass/refill/?from=piru-android")!
    static let pink = Color(hex: "EB4470")

    private static let inviteShownKey = "supportPromptShown"
    /// Well after the Discord invite (launch 6), so the two never come close together.
    private static let inviteLaunches = 15

    /// False on Google Play's copy.
    static let isOffered = !AndroidInstallSource.isGooglePlay

    static func inviteIsDue(launchCount: Int) -> Bool {
        isOffered && launchCount >= inviteLaunches && !UserDefaults.standard.bool(forKey: inviteShownKey)
    }

    /// The sheet shows once, whether it is followed or closed.
    static func markInviteShown() {
        UserDefaults.standard.set(true, forKey: inviteShownKey)
    }
}

/// Settings' standing way to support Piru, under the Discord row.
struct SupportSection: View {
    var body: some View {
        if SupportPiru.isOffered {
            Section {
                Link(destination: SupportPiru.url) {
                    HStack(spacing: Spacing.md) {
                        Label {
                            VStack(alignment: .leading, spacing: Spacing.xs) {
                                Text("Support Piru")
                                    .foregroundStyle(Color.primary)
                                Text("Ko-fi, Throne, Monero or Bitcoin")
                                    .captionSecondary()
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } icon: {
                            Image(systemName: "heart.fill")
                                .foregroundStyle(SupportPiru.pink)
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
    }
}

/// The one-time launch sheet, built like ``DiscordPromptView``.
struct SupportPromptView: View {
    @Environment(\.dismiss) private var dismiss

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

            Image(systemName: "heart.fill")
                .font(.system(size: 54))
                .foregroundStyle(SupportPiru.pink)
                .padding(.top, Spacing.xs)
                .accessibilityHidden(true)

            Text("Support Piru")
                .font(.piru(.title2, weight: .bold))
                .accessibilityAddTraits(.isHeader)

            Text("Piru is free, with no ads, no account and no subscription. If it's useful to you, you can help keep it going.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.md)

            Spacer(minLength: 12)

            Link(destination: SupportPiru.url) {
                Label("Ko-fi, Throne, Monero or Bitcoin", systemImage: "arrow.up.right")
                    .cardTitle()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.xxl)
                    .background(SupportPiru.pink, in: skinChipShape())
                    .foregroundStyle(.white)
            }
            .accessibilityAddTraits(.isLink)
        }
        .padding(.horizontal, Spacing.xxxl)
        .padding(.top, Spacing.xxxl)
        .presentationDetents([.height(340)])
        .presentationDragIndicator(.visible)
    }
}

/// Calls into Skip/AndroidPlatform.kt.
nonisolated enum AndroidInstallSource {
    /// Whether this copy is Google Play's. A failed check answers yes, so a Play copy never
    /// shows a donation link or a GitHub update because the lookup went wrong.
    static var isGooglePlay: Bool {
        let kotlin = try? AnyDynamicObject(forStaticsOfClassName: "piru.module.AndroidPlatform")
        return (try? kotlin?.installedFromGooglePlay() as Bool?) ?? true
    }
}
