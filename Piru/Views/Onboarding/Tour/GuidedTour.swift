import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif

/// The guided tour over the demo journal (``DemoJournal``): a few scripted
/// steps, each a coach card pointing at one control, then free roam with a
/// Demo bar on top until Start My Journal.
///
/// The steps open the screens themselves (the quick log through
/// ``QuickLogCommand``, the tabs through ``AppNavigator``), so Next always
/// works whether or not the person taps the control. The overlay that draws
/// them is the phone's (`GuidedTourOverlay+iOS.swift`).
@Observable
@MainActor
final class GuidedTour {
    static let shared = GuidedTour()

    /// Whether this device gets the demo and its tour: a phone. Elsewhere the
    /// first run goes straight to setup.
    static var isAvailable: Bool {
        #if os(iOS)
            UIDevice.current.userInterfaceIdiom == .phone
        #else
            false
        #endif
    }

    enum Step: Hashable {
        case logButton
        case quickLogSearch
        case quickLogDetails
        case scanner
        case journalViews
        case tools
        case insights
        case search
    }

    enum Phase: Equatable {
        case off
        case scripted(Int)
        /// The steps are over and the demo journal is the person's to explore.
        case sandbox
    }

    /// A control a step points at: a view that reports its frame through
    /// ``SwiftUICore/View/tourAnchor(_:)``, or a toolbar button the overlay
    /// finds by ``barItemIdentifier``.
    enum Anchor: Hashable {
        case logButton
        case quickLogSearch
        case quickLogScanner
        case quickLogTray
        case journalViews

        /// The accessibility identifier of the toolbar button this anchor is.
        /// A toolbar button is a UIKit bar item, and SwiftUI measures its
        /// label away from the bar, so the tour finds it by this instead.
        var barItemIdentifier: String? {
            switch self {
            case .journalViews: "journal.options"
            case .logButton, .quickLogSearch, .quickLogScanner, .quickLogTray: nil
            }
        }
    }

    /// What the quick log does for a step. `id` tells a repeat from the last.
    struct QuickLogCommand: Equatable {
        enum Action: Equatable {
            /// Types the substance's name into the search, then stages it.
            case type(String)
            /// Stages the substance, if the tray is empty.
            case stage(String)
            /// Closes the quick log without saving.
            case close
        }

        let id: Int
        let action: Action
    }

    private(set) var phase = Phase.off
    private(set) var steps: [Step] = []
    private(set) var profile: OnboardingAudienceProfile?
    /// Where the anchors of the step on screen are, in screen points.
    private(set) var frames: [Anchor: CGRect] = [:]
    private(set) var quickLogCommand: QuickLogCommand?

    /// Every anchor's last frame, kept whether or not a step shows so a step
    /// finds its control's frame the moment it begins.
    @ObservationIgnored private var latestFrames: [Anchor: CGRect] = [:]
    /// Which view last reported each anchor. A rebuilt tree reports its
    /// control before the old one disappears, so only the reporter clears it.
    @ObservationIgnored private var reporters: [Anchor: UUID] = [:]
    @ObservationIgnored private var commandCount = 0
    @ObservationIgnored private var claimedCommand = 0
    @ObservationIgnored private let navigator: AppNavigator
    @ObservationIgnored private let layout: TabLayoutStore

    init(navigator: AppNavigator = .shared, layout: TabLayoutStore = .shared) {
        self.navigator = navigator
        self.layout = layout
    }

    var isScripted: Bool {
        if case .scripted = phase { true } else { false }
    }

    var isSandbox: Bool {
        phase == .sandbox
    }

    var index: Int? {
        if case let .scripted(index) = phase { index } else { nil }
    }

    var step: Step? {
        index.flatMap { steps.indices.contains($0) ? steps[$0] : nil }
    }

    /// The steps for `profile` on this bar: the scanner only where a box is
    /// logged and a camera can read it, and each tab's step only while that
    /// tab is in the bar.
    static func steps(for profile: OnboardingAudienceProfile, visible: [TabID], scans: Bool) -> [Step] {
        var steps: [Step] = [.logButton, .quickLogSearch, .quickLogDetails]
        if profile.logsBoxedMeds, scans {
            steps.append(.scanner)
        }
        if visible.contains(.journal) { steps.append(.journalViews) }
        if visible.contains(.tools) { steps.append(.tools) }
        if visible.contains(.insights) { steps.append(.insights) }
        if visible.contains(.search) { steps.append(.search) }
        return steps
    }

    // MARK: - Running

    func start(_ profile: OnboardingAudienceProfile) {
        guard Self.isAvailable else {
            phase = .sandbox
            return
        }
        self.profile = profile
        steps = Self.steps(for: profile, visible: layout.layout.visible, scans: LabelScannerSupport.isAvailable)
        go(to: 0)
    }

    func next() {
        guard let index else { return }
        if index + 1 < steps.count {
            go(to: index + 1)
        } else {
            explore()
        }
    }

    func back() {
        guard let index, index > 0 else { return }
        go(to: index - 1)
    }

    /// The person tapped + while the first step pointed at it.
    func logButtonTapped() {
        guard step == .logButton else { return }
        next()
    }

    /// The steps are done or skipped: the demo journal stays, with its bar.
    func explore() {
        closeQuickLog()
        phase = .sandbox
        frames = [:]
    }

    /// The quick log takes `command` once: one opened later finds nothing to
    /// do, and a step's command reaches only the quick log that step opened.
    func claim(_ command: QuickLogCommand) -> QuickLogCommand.Action? {
        guard command.id > claimedCommand else { return nil }
        claimedCommand = command.id
        guard isScripted || command.action == .close else { return nil }
        return command.action
    }

    func stop() {
        phase = .off
        steps = []
        profile = nil
        frames = [:]
        quickLogCommand = nil
    }

    /// Where `anchor` is on screen, as the view `reporter` draws it.
    func report(_ anchor: Anchor, frame: CGRect, by reporter: UUID) {
        reporters[anchor] = reporter
        set(anchor, frame)
    }

    /// The view `reporter` left the screen; its anchor goes unless another
    /// view reports it now.
    func withdraw(_ anchor: Anchor, by reporter: UUID) {
        guard reporters[anchor] == reporter else { return }
        reporters[anchor] = nil
        set(anchor, nil)
    }

    private func set(_ anchor: Anchor, _ frame: CGRect?) {
        latestFrames[anchor] = frame
        guard isScripted, frames[anchor] != frame else { return }
        frames[anchor] = frame
    }

    private func go(to index: Int) {
        let previous = step
        phase = .scripted(index)
        frames = latestFrames
        guard let step, let profile else { return }
        let substance = profile.quickLogSubstance
        switch step {
        case .logButton:
            closeQuickLog()
            select(layout.layout.accessoryHome)
        case .quickLogSearch:
            openQuickLog()
            command(previous == .logButton ? .type(substance) : .stage(substance))
        case .quickLogDetails, .scanner:
            openQuickLog()
            command(.stage(substance))
        case .journalViews:
            leaveQuickLog(from: previous)
            select(.journal)
        case .tools:
            leaveQuickLog(from: previous)
            select(.tools)
        case .insights:
            select(.insights)
            navigator.open(profile.heroInsight, home: .insights)
        case .search:
            select(.search)
        }
    }

    private static func opensQuickLog(_ step: Step) -> Bool {
        [.quickLogSearch, .quickLogDetails, .scanner].contains(step)
    }

    private func openQuickLog() {
        guard !navigator.sheetStack.contains(where: \.isQuickLog) else { return }
        navigator.dismissAll()
        navigator.present(.quickLog(routine: nil))
    }

    private func leaveQuickLog(from previous: Step?) {
        if previous.map(Self.opensQuickLog) == true {
            closeQuickLog()
        } else {
            navigator.dismissAll()
        }
    }

    /// Closes the quick log a step opened, without saving and without asking.
    private func closeQuickLog() {
        guard navigator.sheetStack.contains(where: \.isQuickLog) else { return }
        command(.close)
    }

    private func select(_ tab: TabID) {
        navigator.select(tab)
        navigator.setPath([], in: tab)
    }

    private func command(_ action: QuickLogCommand.Action) {
        commandCount += 1
        quickLogCommand = QuickLogCommand(id: commandCount, action: action)
    }
}

private extension SheetRoute {
    var isQuickLog: Bool {
        if case .quickLog = self { true } else { false }
    }
}

// MARK: - Anchors

extension View {
    /// Reports where this control is on screen, for the tour step that points
    /// at it.
    func tourAnchor(_ anchor: GuidedTour.Anchor) -> some View {
        modifier(TourAnchorReporter(anchor: anchor))
    }
}

private struct TourAnchorReporter: ViewModifier {
    let anchor: GuidedTour.Anchor
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                GuidedTour.shared.report(anchor, frame: frame, by: id)
            }
            .onDisappear { GuidedTour.shared.withdraw(anchor, by: id) }
    }
}

// MARK: - Copy

extension GuidedTour.Step {
    /// The control the step points at, or `nil` for a step about a whole
    /// screen, which is left uncovered for the person to scroll.
    var anchor: GuidedTour.Anchor? {
        switch self {
        case .logButton: .logButton
        case .quickLogSearch: .quickLogSearch
        case .quickLogDetails: .quickLogTray
        case .scanner: .quickLogScanner
        case .journalViews: .journalViews
        case .tools, .insights, .search: nil
        }
    }

    func title(for profile: OnboardingAudienceProfile) -> LocalizedStringResource {
        switch self {
        case .logButton: "Log anything in one tap"
        case .quickLogSearch: "Search by name or brand"
        case .quickLogDetails: "Dose, time and context"
        case .scanner: "Or scan the box"
        case .journalViews: "Change the journal's view"
        case .tools: "Tools for what you take"
        case .insights:
            switch profile.heroInsight {
            case .diaryReview: "Compare your weeks"
            case .insight(.effectInsights): "See how each day went"
            case .insight(.hormoneLevels): "Track your hormone levels"
            default: "Know when it wears off"
            }
        case .search: "Find anything"
        }
    }

    /// A second line under the body, where the person's setup calls for one.
    func detail(for _: OnboardingAudienceProfile, dock: [DockShortcut]) -> LocalizedStringResource? {
        switch self {
        case .journalViews where dock.contains(.inventory):
            "The box on the left of the bar opens Inventory."
        default:
            nil
        }
    }

    func body(for profile: OnboardingAudienceProfile) -> LocalizedStringResource {
        switch self {
        case .logButton:
            "Tap + on any tab to record a medication, a supplement or a drink."
        case .quickLogSearch:
            "Type a few letters of a name or a brand. The demo typed one for you."
        case .quickLogDetails:
            "Set the amount and the time, and note food or tags. Stage several to log them together."
        case .scanner:
            "Point the camera at a medication box and Piru reads the name and strength."
        case .journalViews:
            "Show it as a timeline, by day or grouped by substance, and jump to any date."
        case .tools:
            if profile.sharesSessions {
                "Interactions, inventory, half-lives and more. Friends you share sessions with are in Settings ▸ Profiles."
            } else {
                "Interactions, inventory, half-lives and more, all working from your own journal."
            }
        case .insights:
            switch profile.heroInsight {
            case .diaryReview:
                "What Changed? shows two stretches of your diary ratings side by side."
            case .insight(.effectInsights):
                "7-Day Effects models the last week from your log: each day's effects, tolerance and sleep."
            case .insight(.hormoneLevels):
                "Hormone Levels models where your levels sit between doses."
            default:
                "In Your Body models what is active right now and how it fades."
            }
        case .search:
            "Look up any substance in the library, or any entry in your journal."
        }
    }
}
