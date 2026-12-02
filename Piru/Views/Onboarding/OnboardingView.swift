import SwiftUI

/// First-run onboarding — a paged, progressive-commitment flow (welcome → privacy → feature
/// tour → personalize depth → Apple Health → reminders → sync → import → skins → done). The Apple
/// Health step appears only where Health data is available, and the sync step only in a build
/// that syncs; see ``OnboardingStep/deviceFlow``.
///
/// The design follows the health/wellness-app pattern: the earliest screens ask for *nothing*
/// (value prop, privacy reassurance, a feature tour) so the user is invested before any
/// permission is requested, and every step after the intro is skippable so nothing blocks the
/// user from reaching the app. Permissions are asked *just-in-time*, each next to the value it
/// unlocks, rather than batched into a wall of toggles.
struct OnboardingView: View {
    @AppStorage(OnboardingState.completedKey) private var hasCompletedOnboarding = false
    @Environment(\.dismiss) private var dismiss

    /// The pushed steps after the root welcome screen. Using a real `NavigationStack` gives us the
    /// system back button (a full-size Liquid Glass chevron) for free, plus edge-swipe back and the
    /// standard push/pop transitions — while the progress bar rides in the nav bar's principal
    /// (titlebar) slot.
    @State private var path: [OnboardingStep] = []

    var body: some View {
        NavigationStack(path: $path) {
            OnboardingWelcomeStep()
                .modifier(OnboardingStepChrome(step: .welcome))
                .navigationDestination(for: OnboardingStep.self) { step in
                    stepView(step)
                        .modifier(OnboardingStepChrome(step: step))
                }
        }
        .tint(Theme.accent)
        .environment(\.onboardingNav, nav)
        .interactiveDismissDisabled()
        .modifier(OnboardingProfileRestorePresenter())
    }

    @ViewBuilder
    private func stepView(_ step: OnboardingStep) -> some View {
        switch step {
        case .welcome: OnboardingWelcomeStep()
        case .privacy: OnboardingPrivacyStep()
        case .tour: OnboardingFeatureTour()
        case .depth: OnboardingDepthStep()
        case .health: OnboardingHealthStep()
        case .reminders: OnboardingRemindersStep()
        case .sync: OnboardingSyncStep()
        case .importData: OnboardingImportStep()
        case .skins: OnboardingSkinsStep()
        case .done: OnboardingDoneStep()
        }
    }

    // MARK: - Navigation

    private var nav: OnboardingNav {
        OnboardingNav(advance: advance, finish: finish)
    }

    private func advance() {
        let current = path.last ?? .welcome
        if let next = current.next() { path.append(next) } else { finish() }
    }

    private func finish() {
        // Here rather than on the skins step: choosing a skin re-creates the
        // app's root, which would restart this flow if it were still open.
        SkinStore.shared.settleTryOn()
        hasCompletedOnboarding = true
        OnboardingTips.markOnboardingComplete()
        dismiss()
    }
}

// MARK: - Step chrome

/// Wraps each step in the flow's shared nav-bar chrome: a transparent bar (so it blends into the
/// onboarding background), the progress bar in the principal slot for the counted middle steps, and
/// the OLED background. The system supplies the back button on every pushed step (none on the
/// welcome root), which is exactly the "come back a step" affordance we want.
private struct OnboardingStepChrome: ViewModifier {
    @Environment(\.onboardingNav) private var nav
    let step: OnboardingStep
    private let progressSteps = OnboardingStep.progressSteps()

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .skinBackdrop()
            .inlineNavigationTitle()
        #if canImport(UIKit)
            .toolbarBackground(.hidden, for: .navigationBar)
        #endif
            .toolbar {
                if let index = progressSteps.firstIndex(of: step) {
                    ToolbarItem(placement: .principal) {
                        OnboardingProgressBar(current: index + 1, total: progressSteps.count)
                            .frame(width: 210)
                    }
                }
                // A bail-out on the welcome screen for people who just want in.
                if step == .welcome {
                    ToolbarItem(placement: .platformTopBarTrailing) {
                        Button("Skip", action: nav.finish)
                            .tint(Theme.secondaryLabel)
                    }
                }
            }
    }
}

// MARK: - Steps

enum OnboardingStep: Int, CaseIterable {
    case welcome
    case privacy
    case tour
    case depth
    case health
    case reminders
    case sync
    case importData
    case skins
    case done

    /// The steps a device walks, in order. Apple Health is offered only where Health data is
    /// available, so an iPad without Health, a Mac, or Android goes from depth to reminders. Sync
    /// is offered only in a build that links somewhere, and comes before import so a second
    /// device can bring the journal over first.
    static func flow(healthAvailable: Bool, syncAvailable: Bool) -> [OnboardingStep] {
        allCases.filter { ($0 != .health || healthAvailable) && ($0 != .sync || syncAvailable) }
    }

    /// This device's flow.
    static let deviceFlow = flow(
        healthAvailable: HealthKitBodyMass.shared.isAvailable, syncAvailable: SyncCoordinator.isConfigured,
    )

    /// The step after this one in `flow`, or `nil` at the end.
    func next(in flow: [OnboardingStep] = deviceFlow) -> OnboardingStep? {
        guard let index = flow.firstIndex(of: self), flow.indices.contains(index + 1) else { return nil }
        return flow[index + 1]
    }

    /// Steps that show the progress bar + back affordance. The bookend welcome/done screens are
    /// deliberately chromeless for a cleaner first and last impression.
    static func progressSteps(in flow: [OnboardingStep] = deviceFlow) -> [OnboardingStep] {
        flow.filter { $0 != .welcome && $0 != .done }
    }
}

// MARK: - Navigation environment

/// Lightweight closure bundle passed down so each step can drive the flow without owning it. Back
/// navigation is handled by the system nav bar, so only forward/finish are needed here.
struct OnboardingNav {
    var advance: () -> Void
    var finish: () -> Void
}

extension EnvironmentValues {
    @Entry var onboardingNav: OnboardingNav = .init(advance: {}, finish: {})
}

// MARK: - Shared chrome

/// Segmented progress indicator: filled capsules for completed/current steps.
struct OnboardingProgressBar: View {
    let current: Int
    let total: Int

    var body: some View {
        HStack(spacing: Spacing.sm) {
            ForEach(0 ..< total, id: \.self) { index in
                Capsule()
                    .fill(index < current ? Theme.accent : Theme.accent.opacity(Theme.Opacity.tintActive))
                    .frame(height: 4)
            }
        }
        .animation(.smooth(duration: 0.3), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Progress"))
        .accessibilityValue(Text("Step \(current) of \(total)"))
    }
}

/// Standard step scaffold: a hero visual, a bold title + subtitle, optional mid content, and a
/// footer of up to two buttons — so every step shares the same rhythm and spacing.
struct OnboardingLayout<Hero: View, Mid: View, Footer: View>: View {
    var title: LocalizedStringResource
    var subtitle: LocalizedStringResource?
    @ViewBuilder var hero: () -> Hero
    @ViewBuilder var mid: () -> Mid
    @ViewBuilder var footer: () -> Footer

    init(
        title: LocalizedStringResource,
        subtitle: LocalizedStringResource? = nil,
        @ViewBuilder hero: @escaping () -> Hero,
        @ViewBuilder mid: @escaping () -> Mid = { EmptyView() },
        @ViewBuilder footer: @escaping () -> Footer,
    ) {
        self.title = title
        self.subtitle = subtitle
        self.hero = hero
        self.mid = mid
        self.footer = footer
    }

    var body: some View {
        VStack(spacing: 0) {
            // The step's own content scrolls when it over-subscribes the screen;
            // the footer buttons stay pinned. Never pin the whole step to the
            // screen height without a `ScrollView`: an over-tall step — the Health
            // one, which carries the flow's biggest hero, longest subtitle, and a
            // ~200pt chart — gets a compressed height proposal, and the flexible
            // `Text` children absorb it by collapsing to one truncated line
            // ("Connect Apple Hea…"). `minHeight` keeps short steps centered, not
            // top-aligned, with no scrolling.
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        Spacer(minLength: 8)
                        hero()
                            .padding(.bottom, 28)
                        VStack(spacing: Spacing.lg) {
                            Text(title)
                                .font(.piru(.largeTitle, weight: .bold))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.isHeader)
                            if let subtitle {
                                Text(subtitle)
                                    .font(.body)
                                    .foregroundStyle(Theme.secondaryLabel)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.horizontal, 28)
                        mid()
                        Spacer(minLength: 8)
                    }
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            VStack(spacing: Spacing.xl) { footer() }
                .padding(.horizontal, Spacing.xxxl)
                .padding(.bottom, Spacing.xl)
        }
    }
}

#Preview {
    OnboardingView()
}
