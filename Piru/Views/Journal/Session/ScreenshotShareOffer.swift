import SwiftUI

#if os(iOS)
    import UIKit
#endif

/// After a screenshot of a session, a pill under the navigation bar offers the Share sheet,
/// whose image carries Piru's name where a bare screenshot carries none. It stays a few seconds.
/// A screen with nothing to share gets no pill; one covered by a sheet draws it under that sheet,
/// where it goes unseen and leaves on its own.
struct ScreenshotShareOffer: ViewModifier {
    /// Whether the screen has something to share and nothing presented over it.
    let isEnabled: Bool
    let share: () -> Void

    /// When the newest screenshot was taken, while its pill shows.
    @State private var offeredAt: Date?

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .overlay(alignment: .top) {
                    if offeredAt != nil {
                        pill
                            .padding(.top, Spacing.md)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .task(id: isEnabled) {
                    guard isEnabled else {
                        offeredAt = nil
                        return
                    }
                    for await _ in NotificationCenter.default.notifications(
                        named: UIApplication.userDidTakeScreenshotNotification,
                    ) {
                        withAnimation(.smooth(duration: 0.3)) { offeredAt = .now }
                    }
                }
                // Keyed by the screenshot's time, so a second screenshot restarts the wait.
                .task(id: offeredAt) {
                    guard offeredAt != nil else { return }
                    try? await Task.sleep(for: Timing.visible)
                    guard !Task.isCancelled else { return }
                    withAnimation(.smooth(duration: 0.3)) { offeredAt = nil }
                }
        #else
            content
        #endif
    }

    private var pill: some View {
        Button {
            offeredAt = nil
            share()
        } label: {
            Label("Share this session", systemImage: "square.and.arrow.up")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, Spacing.xxl)
                .padding(.vertical, Spacing.lg)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private enum Timing {
        /// About as long as the system's own screenshot thumbnail stays in the corner.
        static let visible: Duration = .seconds(5)
    }
}

extension View {
    /// Offers the Share sheet for a few seconds after the user takes a screenshot of this screen.
    func screenshotShareOffer(isEnabled: Bool, share: @escaping () -> Void) -> some View {
        modifier(ScreenshotShareOffer(isEnabled: isEnabled, share: share))
    }
}
