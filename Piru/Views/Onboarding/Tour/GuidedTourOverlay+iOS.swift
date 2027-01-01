import SwiftUI
import UIKit

/// Shows the guided tour's steps in a window of their own above the app's, so
/// a step can point into the quick log and its dock, which are presented
/// above everything the root view draws.
@MainActor
final class GuidedTourWindow {
    static let shared = GuidedTourWindow()

    private var window: TourPassthroughWindow?

    private init() {}

    func setShown(_ shown: Bool) {
        if shown { show() } else { hide() }
    }

    private func show() {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let window = TourPassthroughWindow(windowScene: scene)
        // Above the app and its sheets; below the privacy shield (`.alert + 1`).
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        let host = UIHostingController(rootView: GuidedTourOverlay(regions: window.regions) { [weak window] scheme in
            window?.overrideUserInterfaceStyle = scheme.interfaceStyle
        })
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.overrideUserInterfaceStyle = SkinStore.shared.colorScheme.interfaceStyle
        window.isHidden = false
        self.window = window
    }

    private func hide() {
        window?.isHidden = true
        window = nil
    }

    /// Where the app's bar item with `identifier` is, in screen points, or
    /// `nil` while no bar on screen shows it.
    func barItemFrame(_ identifier: String) -> CGRect? {
        guard let scene = window?.windowScene,
              let app = scene.windows.first(where: { !($0 is TourPassthroughWindow) && !$0.isHidden }),
              let root = app.rootViewController
        else { return nil }
        for navigation in Self.shownNavigationControllers(from: root) {
            guard let item = navigation.topViewController?.navigationItem else { continue }
            let items = item.trailingItemGroups.flatMap(\.barButtonItems)
                + item.leadingItemGroups.flatMap(\.barButtonItems)
                + (item.rightBarButtonItems ?? []) + (item.leftBarButtonItems ?? [])
            if let match = items.first(where: { $0.accessibilityIdentifier == identifier }),
               let frame = match.frame(in: app) {
                return app.convert(frame, to: scene.effectiveGeometry.coordinateSpace)
            }
        }
        return nil
    }

    private static func shownNavigationControllers(from controller: UIViewController) -> [UINavigationController] {
        guard controller.viewIfLoaded?.window != nil else { return [] }
        var found: [UINavigationController] = []
        if let navigation = controller as? UINavigationController { found.append(navigation) }
        for child in controller.children {
            found += shownNavigationControllers(from: child)
        }
        if let presented = controller.presentedViewController {
            found += shownNavigationControllers(from: presented)
        }
        return found
    }
}

/// Where the tour's window takes a touch, in screen points: on the coach card,
/// and on the scrim around a step's hole. Through the hole, and everywhere on
/// a step without a scrim, touches reach the app.
@MainActor
final class TourHitRegions {
    /// The window's bounds: the screen.
    var screen = CGRect.zero
    var card = CGRect.null
    var hole: CGRect?
    var hasScrim = false

    func catches(_ point: CGPoint) -> Bool {
        if card.contains(point) { return true }
        guard hasScrim else { return false }
        if let hole, hole.contains(point) { return false }
        return true
    }
}

final class TourPassthroughWindow: UIWindow {
    let regions = TourHitRegions()

    override func layoutSubviews() {
        super.layoutSubviews()
        regions.screen = bounds
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard regions.catches(point) else { return nil }
        return super.hitTest(point, with: event)
    }
}

private extension SkinColorScheme {
    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: .unspecified
        }
    }
}

/// Opens the tour's window while a scripted step shows. A leaf, so the root
/// is not re-run on every step.
struct GuidedTourWindowHost: View {
    @State private var tour = GuidedTour.shared

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: tour.isScripted, initial: true) { _, scripted in
                GuidedTourWindow.shared.setShown(scripted)
            }
    }
}

// MARK: - Overlay

private struct GuidedTourOverlay: View {
    let regions: TourHitRegions
    let onSchemeChange: (SkinColorScheme) -> Void

    @State private var tour = GuidedTour.shared
    @State private var skins = SkinStore.shared
    @State private var dock = DockPreferences.shared
    @State private var cardSize = CGSize.zero
    /// The step's bar item, read from UIKit while the step shows.
    @State private var barItemFrame: CGRect?

    private enum Metrics {
        static let cardWidth: CGFloat = 340
        static let holePadding: CGFloat = 6
        static let gap: CGFloat = 14
        static let margin: CGFloat = 16
        static let holeCornerRadius: CGFloat = 28
        /// The bar and the accessory under a tab, which a step about a whole
        /// screen keeps clear of when no + frame is known.
        static let fallbackBottomClearance: CGFloat = 100
        static let barItemPoll = Duration.milliseconds(250)
    }

    var body: some View {
        ZStack {
            if let step = tour.step, let index = tour.index, let profile = tour.profile {
                let hole = hole(for: step)
                if let hole {
                    TourScrim(hole: hole, cornerRadius: min(hole.height / 2, Metrics.holeCornerRadius))
                        .fill(.black.opacity(0.56), style: FillStyle(eoFill: true))
                        .ignoresSafeArea()
                        .accessibilityHidden(true)
                }
                // Within the safe area; the hole's frames are the screen's.
                GeometryReader { proxy in
                    let area = proxy.frame(in: .global)
                    let center = cardCenter(in: area, hole: hole)
                    CoachCard(
                        step: step,
                        index: index,
                        count: tour.steps.count,
                        profile: profile,
                        detail: step.detail(for: profile, dock: dock.shortcuts),
                    )
                    .frame(maxWidth: min(Metrics.cardWidth, area.width - Metrics.margin * 2))
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGSize.self, of: \.size) { cardSize = $0 }
                    .position(x: center.x - area.minX, y: center.y - area.minY)
                    .id(step)
                    .transition(.opacity)
                }
                .onChange(of: hole, initial: true) { _, hole in
                    regions.hole = hole
                    regions.hasScrim = hole != nil
                }
                .onChange(of: step) {
                    UIAccessibility.post(notification: .screenChanged, argument: nil)
                }
                .task(id: step) { await followBarItem(of: step) }
            }
        }
        .animation(.snappy, value: tour.step)
        .animation(.snappy, value: tour.step.flatMap { hole(for: $0) })
        .tint(Theme.accent)
        .fontDesign(skins.current.fontDesign)
        .preferredColorScheme(skins.colorScheme.colorScheme)
        .onChange(of: skins.colorScheme, initial: true) { _, scheme in
            onSchemeChange(scheme)
        }
    }

    /// The step's hole in screen points: around its control, or closed at the
    /// screen's center until the control reports where it is. `nil` for a step
    /// about a whole screen, which is left uncovered.
    private func hole(for step: GuidedTour.Step) -> CGRect? {
        step.anchor.map { anchor in
            let frame = anchor.barItemIdentifier == nil ? tour.frames[anchor] : barItemFrame
            return frame.map { $0.insetBy(dx: -Metrics.holePadding, dy: -Metrics.holePadding) }
                ?? CGRect(x: regions.screen.midX, y: regions.screen.midY, width: 0, height: 0)
        }
    }

    /// Keeps ``barItemFrame`` on the step's bar item, which no SwiftUI
    /// geometry reports, while the step shows.
    private func followBarItem(of step: GuidedTour.Step) async {
        barItemFrame = nil
        guard let identifier = step.anchor?.barItemIdentifier else { return }
        while !Task.isCancelled {
            let frame = GuidedTourWindow.shared.barItemFrame(identifier)
            if frame != barItemFrame { barItemFrame = frame }
            try? await Task.sleep(for: Metrics.barItemPoll)
        }
    }

    /// The card's center in screen points: beside the hole on whichever side
    /// has more room, at the top when neither fits it (a keyboard can rise
    /// over the bottom), and above the tab bar on a step about a whole screen.
    private func cardCenter(in area: CGRect, hole: CGRect?) -> CGPoint {
        let height = cardSize.height
        let top = area.minY + Metrics.margin
        let bottom = area.maxY - Metrics.margin
        let y: CGFloat
        if let hole, hole.height > 0 {
            let above = hole.minY - Metrics.gap - top
            let below = bottom - (hole.maxY + Metrics.gap)
            if above >= height, above >= below {
                y = hole.minY - Metrics.gap - height / 2
            } else if below >= height {
                y = hole.maxY + Metrics.gap + height / 2
            } else {
                y = top + height / 2
            }
        } else {
            let floor = tour.frames[.logButton].map { $0.minY - Metrics.gap * 2 }
                ?? area.maxY - Metrics.fallbackBottomClearance
            y = floor - height / 2
        }
        let clamped = min(max(y, top + height / 2), bottom - height / 2)
        let center = CGPoint(x: area.midX, y: clamped)
        regions.card = CGRect(
            x: center.x - cardSize.width / 2,
            y: center.y - height / 2,
            width: cardSize.width,
            height: height,
        )
        return center
    }
}

/// The dimmed screen with one rounded hole cut out, which animates from one
/// control to the next.
private nonisolated struct TourScrim: Shape {
    var hole: CGRect
    var cornerRadius: CGFloat

    var animatableData: AnimatablePair<CGRect.AnimatableData, CGFloat> {
        get { AnimatablePair(hole.animatableData, cornerRadius) }
        set {
            hole.animatableData = newValue.first
            cornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRoundedRect(in: hole, cornerSize: CGSize(width: cornerRadius, height: cornerRadius), style: .continuous)
        return path
    }
}

private struct CoachCard: View {
    let step: GuidedTour.Step
    let index: Int
    let count: Int
    let profile: OnboardingAudienceProfile
    let detail: LocalizedStringResource?

    private enum Metrics {
        static let cornerRadius: CGFloat = 16
    }

    private var isLast: Bool {
        index == count - 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("Demo journal · \(index + 1) of \(count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                Spacer(minLength: Spacing.md)
                if !isLast {
                    Button("Skip") { DemoJournal.shared.leave() }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Skip the tour and start my journal"))
                }
            }
            Text(step.title(for: profile))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(step.body(for: profile))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if isLast {
                VStack(spacing: Spacing.sm) {
                    Button { GuidedTour.shared.explore() } label: {
                        Text("Explore Demo").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    Button { DemoJournal.shared.leave() } label: {
                        Text("Start My Journal").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.large)
                }
                .padding(.top, Spacing.xs)
            } else {
                HStack {
                    if index > 0 {
                        Button("Back") { GuidedTour.shared.back() }
                            .buttonStyle(.borderless)
                    }
                    Spacer()
                    Button("Next") { GuidedTour.shared.next() }
                        .buttonStyle(.glassProminent)
                }
                .padding(.top, Spacing.xs)
            }
        }
        .padding(Spacing.xxl)
        .background(Theme.cardBackground, in: .rect(cornerRadius: Metrics.cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Demo bar

/// Puts ``DemoJournalBar`` at the top of a screen while the demo journal
/// shows: each screen of a tab's stack, under the navigation bar.
struct DemoJournalBarInset: ViewModifier {
    @State private var demo = DemoJournal.shared

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if demo.isShowing {
                    DemoJournalBar()
                }
            }
    }
}

/// The bar over the demo journal while it shows: what it is, and the way to
/// the person's own.
struct DemoJournalBar: View {
    var body: some View {
        HStack(spacing: Spacing.md) {
            Text("Demo Mode")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, Spacing.xl)
                .padding(.vertical, Spacing.md)
                .glassEffect(.regular, in: .capsule)
            Spacer(minLength: Spacing.md)
            Button("Start My Journal") { DemoJournal.shared.leave() }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.glassProminent)
        }
        .padding(.horizontal, Spacing.xxl)
        .padding(.vertical, Spacing.sm)
    }
}
