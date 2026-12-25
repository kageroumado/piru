import SwiftUI

/// The top 5 discoverability tips ranked by real user asks in `discoverability.md`.
/// Each tip triggers once, at the exact first moment the feature applies, and
/// persists its dismissal in `UserDefaults` so it never nags.
nonisolated enum ContextualTipKind: String, CaseIterable, Hashable, Identifiable, Sendable {
    /// Row #1: Combination products (My Meds ▸ Add a med ▸ combination product).
    case combinationProducts
    /// Row #2: Adding and deleting custom substances (Quick Log search / Library ▸ Custom Substances).
    case customSubstances
    /// Row #3: Tolerance recovery chart (Insights ▸ Modeled Tolerance).
    case toleranceRecovery
    /// Row #4: Official site and Android / Mac downloads (piruapp.com).
    case otherPlatformsLink
    /// Row #5: Body load (PK) curves on the Journal timeline (View Options ▸ Curves).
    case timelineCurves

    var id: String {
        rawValue
    }

    var defaultsKey: String {
        "contextualTip.dismissed.\(rawValue)"
    }

    var icon: String {
        switch self {
        case .combinationProducts: "pills.circle"
        case .customSubstances: "flask"
        case .toleranceRecovery: "chart.line.downtrend.xyaxis"
        case .otherPlatformsLink: "laptopcomputer.and.iphone"
        case .timelineCurves: "waveform.path.ecg"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .combinationProducts: "Combine substances taken together"
        case .customSubstances: "Add or remove your own substances"
        case .toleranceRecovery: "Modeled tolerance & recovery"
        case .otherPlatformsLink: "Piru on Android, Mac, and iPhone"
        case .timelineCurves: "Show body-load curves on the timeline"
        }
    }

    var message: LocalizedStringResource {
        switch self {
        case .combinationProducts: "Create a combination product in Add a Med to log multi-ingredient pills or stacks in one tap."
        case .customSubstances: "Create custom substances from Quick Log search or with +, and swipe left on any row in Custom Substances to delete it."
        case .toleranceRecovery: "You've logged this on multiple days. View estimated receptor adaptation and recovery in Insights ▸ Modeled Tolerance."
        case .otherPlatformsLink: "Download Android or Mac builds and check the latest release anytime at piruapp.com."
        case .timelineCurves: "Open View Options (the filter menu) in Timeline view to draw modeled body-load curves beside each dose."
        }
    }

    var actionTitle: LocalizedStringResource? {
        switch self {
        case .combinationProducts: "Add a Med"
        case .customSubstances: nil
        case .toleranceRecovery: "Open Tolerance"
        case .otherPlatformsLink: "Open piruapp.com"
        case .timelineCurves: "Turn On Curves"
        }
    }
}

/// Pure, deterministic eligibility predicates for each contextual tip's first-moment trigger.
nonisolated enum ContextualTipRules {
    static let minimumSameSlotMeds = 2
    static let minimumCoLoggedPairs = 3
    static let minimumEmptySearchLength = 2
    static let minimumToleranceDays = 3

    /// Row #1: Combination products — trigger when the user already schedules
    /// multiple meds at the same time slot or repeatedly logs a pair together,
    /// and has not created any combination product yet.
    static func shouldShowCombinationProducts(
        onboardingComplete: Bool,
        isDismissed: Bool,
        hasExistingCombination: Bool,
        sameSlotMedCount: Int,
        coLoggedPairCount: Int = 0,
    ) -> Bool {
        guard onboardingComplete, !isDismissed, !hasExistingCombination else { return false }
        return sameSlotMedCount >= minimumSameSlotMeds || coLoggedPairCount >= minimumCoLoggedPairs
    }

    /// Row #2: Custom substances — trigger when the user views custom substances
    /// for the first time (learning swipe-to-delete / +) or hits an empty search.
    static func shouldShowCustomSubstances(
        onboardingComplete: Bool,
        isDismissed: Bool,
        customCount: Int,
        emptySearchQueryLength: Int = 0,
    ) -> Bool {
        guard onboardingComplete, !isDismissed else { return false }
        return customCount >= 1 || emptySearchQueryLength >= minimumEmptySearchLength
    }

    /// Row #3: Modeled tolerance recovery — trigger when a substance has been
    /// logged across at least 3 distinct calendar days and Tolerance hasn't been opened yet.
    static func shouldShowToleranceRecovery(
        onboardingComplete: Bool,
        isDismissed: Bool,
        hasVisitedTolerance: Bool,
        distinctDaysLogged: Int,
    ) -> Bool {
        guard onboardingComplete, !isDismissed, !hasVisitedTolerance else { return false }
        return distinctDaysLogged >= minimumToleranceDays
    }

    /// Row #4: Official site & Android/Mac download link — trigger on Devices & Backup
    /// before the user has synced another device.
    static func shouldShowOtherPlatformsLink(
        onboardingComplete: Bool,
        isDismissed: Bool,
        hasSyncedOtherDevice: Bool,
    ) -> Bool {
        guard onboardingComplete, !isDismissed, !hasSyncedOtherDevice else { return false }
        return true
    }

    /// Row #5: Timeline body-load (PK) curves — trigger on the Journal's Timeline
    /// view once entries exist and either Curves or the Timeline Axis is off.
    static func shouldShowTimelineCurves(
        onboardingComplete: Bool,
        isDismissed: Bool,
        isTimelineGrouping: Bool,
        hasEntries: Bool,
        pkCurvesEnabled: Bool,
        showsAxis: Bool,
    ) -> Bool {
        guard onboardingComplete, !isDismissed, isTimelineGrouping, hasEntries else { return false }
        return !pkCurvesEnabled || !showsAxis
    }

    /// Largest number of scheduled meds sharing the same reminder slot (minutes after midnight).
    static func maxSameSlotMedCount(reminderSlotsPerMed: [[Int]]) -> Int {
        var countsBySlot: [Int: Int] = [:]
        for slots in reminderSlotsPerMed {
            for slot in Set(slots) {
                countsBySlot[slot, default: 0] += 1
            }
        }
        return countsBySlot.values.max() ?? 0
    }

    /// Distinct local calendar days represented by `timestamps`.
    static func distinctCalendarDays(of timestamps: [Date], calendar: Calendar = .current) -> Int {
        Set(timestamps.map { calendar.startOfDay(for: $0) }).count
    }
}

/// Persisted dismissal and visit state for contextual first-moment tips.
/// Uses `UserDefaults` directly so dismissals survive launches across iOS, macOS, and Android.
@Observable
@MainActor
final class ContextualTipStore {
    static let shared = ContextualTipStore()
    static let visitedToleranceKey = "contextualTip.visitedTolerance"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let honorsScreenshotSuppression: Bool

    private(set) var dismissed: Set<ContextualTipKind>
    private(set) var hasVisitedTolerance: Bool

    init(defaults: UserDefaults = .standard, honorsScreenshotSuppression: Bool = true) {
        self.defaults = defaults
        self.honorsScreenshotSuppression = honorsScreenshotSuppression
        var loaded: Set<ContextualTipKind> = []
        for kind in ContextualTipKind.allCases where defaults.bool(forKey: kind.defaultsKey) {
            loaded.insert(kind)
        }
        dismissed = loaded
        hasVisitedTolerance = defaults.bool(forKey: Self.visitedToleranceKey)
    }

    var isOnboardingComplete: Bool {
        defaults.bool(forKey: OnboardingState.completedKey)
    }

    private var isSuppressedForScreenshots: Bool {
        guard honorsScreenshotSuppression else { return false }
        return ProcessInfo.processInfo.arguments.contains("-piruScreenshots")
    }

    func isDismissed(_ kind: ContextualTipKind) -> Bool {
        dismissed.contains(kind)
    }

    func dismiss(_ kind: ContextualTipKind) {
        guard dismissed.insert(kind).inserted else { return }
        defaults.set(true, forKey: kind.defaultsKey)
    }

    func markToleranceVisited() {
        hasVisitedTolerance = true
        defaults.set(true, forKey: Self.visitedToleranceKey)
        dismiss(.toleranceRecovery)
    }

    func resetAll() {
        for kind in ContextualTipKind.allCases {
            defaults.removeObject(forKey: kind.defaultsKey)
        }
        defaults.removeObject(forKey: Self.visitedToleranceKey)
        dismissed = []
        hasVisitedTolerance = false
    }

    // MARK: - Eligibility helpers

    func shouldShowCombinationProducts(hasExistingCombination: Bool, sameSlotMedCount: Int, coLoggedPairCount: Int = 0) -> Bool {
        guard !isSuppressedForScreenshots else { return false }
        return ContextualTipRules.shouldShowCombinationProducts(
            onboardingComplete: isOnboardingComplete,
            isDismissed: isDismissed(.combinationProducts),
            hasExistingCombination: hasExistingCombination,
            sameSlotMedCount: sameSlotMedCount,
            coLoggedPairCount: coLoggedPairCount,
        )
    }

    func shouldShowCustomSubstances(customCount: Int, emptySearchQueryLength: Int = 0) -> Bool {
        guard !isSuppressedForScreenshots else { return false }
        return ContextualTipRules.shouldShowCustomSubstances(
            onboardingComplete: isOnboardingComplete,
            isDismissed: isDismissed(.customSubstances),
            customCount: customCount,
            emptySearchQueryLength: emptySearchQueryLength,
        )
    }

    func shouldShowToleranceRecovery(distinctDaysLogged: Int) -> Bool {
        guard !isSuppressedForScreenshots else { return false }
        return ContextualTipRules.shouldShowToleranceRecovery(
            onboardingComplete: isOnboardingComplete,
            isDismissed: isDismissed(.toleranceRecovery),
            hasVisitedTolerance: hasVisitedTolerance,
            distinctDaysLogged: distinctDaysLogged,
        )
    }

    func shouldShowOtherPlatformsLink(hasSyncedOtherDevice: Bool) -> Bool {
        guard !isSuppressedForScreenshots else { return false }
        return ContextualTipRules.shouldShowOtherPlatformsLink(
            onboardingComplete: isOnboardingComplete,
            isDismissed: isDismissed(.otherPlatformsLink),
            hasSyncedOtherDevice: hasSyncedOtherDevice,
        )
    }

    func shouldShowTimelineCurves(isTimelineGrouping: Bool, hasEntries: Bool, pkCurvesEnabled: Bool, showsAxis: Bool) -> Bool {
        guard !isSuppressedForScreenshots else { return false }
        return ContextualTipRules.shouldShowTimelineCurves(
            onboardingComplete: isOnboardingComplete,
            isDismissed: isDismissed(.timelineCurves),
            isTimelineGrouping: isTimelineGrouping,
            hasEntries: hasEntries,
            pkCurvesEnabled: pkCurvesEnabled,
            showsAxis: showsAxis,
        )
    }
}

/// Non-intrusive, dismissible inline contextual tip card matching Piru's card chrome.
struct ContextualTipBanner: View {
    let tip: ContextualTipKind
    var onAction: (() -> Void)?
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.lg) {
            Image(systemName: tip.icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32)
                .background(Theme.accent.opacity(Theme.Opacity.tint), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(tip.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(tip.message)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                if let actionTitle = tip.actionTitle, let onAction {
                    Button {
                        onAction()
                    } label: {
                        Text(actionTitle)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, Spacing.xxs)
                }
            }

            Spacer(minLength: 0)

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    onDismiss()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(width: IconSize.touchTarget, height: IconSize.touchTarget)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss tip")
            .padding(-Spacing.md)
        }
        .padding(.vertical, Spacing.xs)
    }
}
