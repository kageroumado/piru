import SwiftData
import SwiftUI
import TipKit

extension View {
    /// The tab bar's bottom accessory — Piru's "now logging" surface, the analog
    /// of Music's now-playing bar. It is always mounted and morphs
    /// between two faces: the live-session pill when a session is active, and an
    /// idle "Record an Entry" call-to-action otherwise. Anchoring the primary action
    /// here (rather than a floating button) keeps it pinned to the tab bar — it
    /// never looks orphaned, and it folds into the bar's inline placement for
    /// free when the tab bar minimizes on scroll.
    ///
    /// Never add a grow-from-button zoom to the sheets launched from here: iOS
    /// hosts accessory content in a context separate from the main view tree,
    /// so a `matchedTransitionSource` inside the accessory cannot anchor a
    /// sheet's zoom. The transition silently does nothing and the sheet slides
    /// up anyway. A zoom needs a source control in the main view tree, and
    /// keeping the primary action here is worth giving it up.
    @ViewBuilder
    func withSessionAccessory() -> some View {
        #if os(iOS)
            tabViewBottomAccessory {
                SessionAccessoryHost()
            }
        #else
            self
        #endif
    }
}

// MARK: - Session Accessory Host

#if os(iOS)
    /// Decides the accessory's face and wires its two actions. Reading the
    /// journal's path and the live session here, inside the accessory, is what
    /// keeps a push, a pop or a session update from re-rendering the tab tree.
    private struct SessionAccessoryHost: View {
        @Environment(\.appNavigator) private var navigator
        @Environment(\.modelContext) private var modelContext

        /// Whether the selected tab's top screen is the active session's detail —
        /// with Journal out of the bar, session links land on whatever tab is
        /// showing.
        /// Computed in `.task(id:)` so the membership `fetch` it needs never runs
        /// during a body pass.
        @State private var viewingActiveSessionDay = false

        var body: some View {
            BottomAccessoryContent(
                showSessionPill: sessionAccessoryActive,
                // The "log a dose" tip may only appear on the home root (Journal's,
                // or the first tab's when Journal is out of the bar) — the
                // accessory it anchors to is otherwise on every tab and every pushed
                // screen. Attaching the popover only here (rather than gating it with
                // a TipKit rule) is what dismisses it on navigate-away: TipKit
                // doesn't retract a shown popover when a rule flips false.
                showLogTip: onHomeRoot,
                // Plain actions, never sheetStack-reading bindings: a getter that
                // reads `sheetStack` subscribes this view to every sheet present and
                // dismiss. Closures read it only when tapped.
                onShowSessionDetail: {
                    guard navigator.sheetStack.isEmpty else { return }
                    navigator.revealOrPresentSessionDetail(
                        currentSessionID: ActiveSessionManager.shared.currentSession(in: modelContext)?.id,
                    )
                },
                onAdd: {
                    // Tapping the CTA retires the "log a dose" tip whether or not the
                    // log is completed — the point has been made.
                    OnboardingTips.logDoseInvoked()
                    guard navigator.sheetStack.isEmpty else { return }
                    navigator.present(.quickLog(routine: nil))
                },
            )
            // The key changes when the journal's top route, the selected tab, or
            // the active doses change — exactly when the answer can flip.
            .task(id: activeSessionDayKey) {
                viewingActiveSessionDay = computeViewingActiveSessionDay()
            }
        }

        /// Whether the accessory shows the live-session pill rather than the idle
        /// "Record an Entry" call-to-action. The accessory is always mounted; this only
        /// chooses its content. It falls back to the CTA while the journal already
        /// surfaces the live session — its day detail, or the journal root, where
        /// the hero card carries it — since the pill would only duplicate them.
        private var sessionAccessoryActive: Bool {
            ActiveSessionManager.shared.hasActiveSession
                && !viewingActiveSessionDay
                && !(onHomeRoot && home == .journal)
        }

        /// Where the first-run tip anchors (`TabLayout.accessoryHome`).
        private var home: TabID {
            TabLayoutStore.shared.layout.accessoryHome
        }

        /// The home tab's root screen — nothing pushed. Gates the first-run tip
        /// and, when home is Journal with a live session, stands in for the hero
        /// card that already carries it (the journal root is never a search
        /// surface, so this matches `EntryListView`'s own hero condition). No
        /// other root has that card, so elsewhere the pill stays.
        private var onHomeRoot: Bool {
            navigator.selectedTab == home && navigator.path(for: home).isEmpty
        }

        /// Identity for the `viewingActiveSessionDay` task: the selected tab, its
        /// top route and the active doses.
        private var activeSessionDayKey: String {
            let top = navigator.path(for: navigator.selectedTab).last.map { "\($0)" } ?? "none"
            let stamps = ActiveSessionManager.shared.activeSubstanceStates
                .map { "\($0.doseTimestamp.timeIntervalSince1970)" }
                .joined(separator: ",")
            return "\(navigator.selectedTab)|\(top)|\(stamps)"
        }

        /// True when the selected tab's top screen is the detail for the session
        /// the active doses belong to. Matches by membership: the viewed session
        /// holds any active dose — covering the current cluster even when a
        /// separate, overlapping session also has a still-active long-acting dose.
        private func computeViewingActiveSessionDay() -> Bool {
            guard case let .session(id) = navigator.path(for: navigator.selectedTab).last
            else { return false }
            let activeStamps = ActiveSessionManager.shared.activeSubstanceStates.map(\.doseTimestamp)
            guard !activeStamps.isEmpty else { return false }
            var descriptor = FetchDescriptor<Session>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            guard let session = try? modelContext.fetch(descriptor).first else { return false }
            return session.orderedDoses.contains { dose in
                activeStamps.contains { abs($0.timeIntervalSince(dose.timestamp)) < 1 }
            }
        }
    }
#endif

// MARK: - Bottom Accessory Content

// The tab bar's bottom-accessory content, with two faces: the live-session
// pill and the idle action bar (shortcut slots · label · "+"), configured in
// the Log sheet's Edit surface (`DockPreferences`).
//
// Layout is one full-width body button with the "+" overlaid as its own
// button, so a tap anywhere logs a dose (idle) or opens the session (live)
// while the "+" still logs directly. The "+" sits outside the crossfading body,
// pinned trailing, so it stays solid between the two faces. No
// `matchedGeometryEffect` across the swap: iOS hosts accessory content in a
// context separate from the main view tree, so a geometry match there snaps
// rather than animates.
#if os(iOS)
    private struct BottomAccessoryContent: View {
        @Environment(\.tabViewBottomAccessoryPlacement) private var placement

        let showSessionPill: Bool
        /// Whether to offer the first-run "log a dose" tip — true only on the home
        /// root. See ``LogTipAnchor``.
        let showLogTip: Bool
        var onShowSessionDetail: () -> Void
        var onAdd: () -> Void

        /// The tab bar is minimized — the accessory is in its folded, inline slot.
        private var compact: Bool {
            placement == .inline
        }
        /// One control footprint for the leading glyph and the "+", shrunk when
        /// folded so the idle CTA keeps its label + glyph rather than collapsing.
        private var controlSide: CGFloat {
            compact ? 34 : IconSize.touchTarget
        }

        /// Med slots due right now — the "+" badge; set by the idle label's
        /// derivation so the badge and the "N due" label never disagree.
        @State private var dueCount = 0

        var body: some View {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let currentTime = DebugClock.override ?? context.date
                let activeStates = ActiveSessionManager.shared.activeSubstanceStates
                ZStack {
                    Button(action: showSessionPill ? onShowSessionDetail : onAdd) {
                        SessionAccessoryFace(
                            showSessionPill: showSessionPill,
                            states: activeStates,
                            currentTime: currentTime,
                            placement: placement,
                            controlSide: controlSide,
                            dueCount: $dueCount,
                        )
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(statusAccessibilityLabel(states: activeStates, currentTime: currentTime))
                    .accessibilityValue(statusAccessibilityValue)
                    .accessibilityIdentifier("accessory.status")
                    // The visible text changes every minute ("Next: … in 12h 2m"),
                    // so Voice Control gets names that hold still.
                    .accessibilityInputLabels(showSessionPill ? [Text("Session")] : [Text("Next dose"), Text("Log")])

                    HStack(spacing: 0) {
                        // Shortcuts need the width the session curve takes, so
                        // they show only on the idle face.
                        if !showSessionPill {
                            DockShortcutSlots(currentTime: currentTime, compact: compact, controlSide: controlSide)
                                .transition(.opacity)
                        }
                        Spacer()
                        SessionAccessoryPlusButton(compact: compact, controlSide: controlSide, dueCount: dueCount, onAdd: onAdd)
                    }
                }
                .padding(.leading, Spacing.xxl)
                .padding(.trailing, 11)
                .animation(.snappy, value: showSessionPill)
            }
            // Attached outside the periodic closure, because re-creating the anchor on
            // the 60 s tick resurrects a dismissed tip; and only while on the home
            // root, so leaving tears the popover down.
            .modifier(LogTipAnchor(active: showLogTip))
        }

        private func statusAccessibilityLabel(states: [ActiveSubstanceState], currentTime: Date) -> Text {
            if showSessionPill {
                Text(verbatim: SessionAccessoryInfo.accessibilitySummary(states: states, currentTime: currentTime))
            } else {
                Text("Record an Entry")
            }
        }

        private var statusAccessibilityValue: Text {
            if !showSessionPill, dueCount > 0 {
                Text(verbatim: SessionAccessoryInfo.medsDueText(dueCount))
            } else {
                Text(verbatim: "")
            }
        }
    }

    /// The accessory's body: the live session's summary, or the idle label
    /// centered between the shortcut slots and the "+", each with the room
    /// the overlaid controls take held clear.
    private struct SessionAccessoryFace: View {
        let showSessionPill: Bool
        let states: [ActiveSubstanceState]
        let currentTime: Date
        let placement: TabViewBottomAccessoryPlacement?
        let controlSide: CGFloat
        @Binding var dueCount: Int

        @State private var preferences = DockPreferences.shared
        @Environment(\.profileDirectory) private var directory

        private var compact: Bool {
            placement == .inline
        }

        var body: some View {
            HStack(spacing: Spacing.lg) {
                if showSessionPill {
                    SessionAccessoryInfo(
                        states: states,
                        currentTime: currentTime,
                        placement: placement,
                    )
                    .transition(.opacity)

                    Spacer(minLength: 0)
                } else {
                    // Reserve the width the overlaid shortcut slots occupy, so the
                    // label centers between them and the "+". No slots, no room.
                    Color.clear
                        .frame(
                            width: DockShortcutSlots.reservedWidth(
                                slots: DockShortcutSlots.visibleCount(
                                    of: preferences.shownShortcuts(linkedProfile: directory.showsLinkedProfile).count,
                                    compact: compact,
                                ),
                                controlSide: controlSide,
                            ),
                            height: controlSide,
                        )

                    Spacer(minLength: 0)

                    DockLabelText(currentTime: currentTime, compact: compact, dueCount: $dueCount)
                        .transition(.opacity)

                    Spacer(minLength: 0)
                }

                // Reserve the slot the overlaid "+" occupies, so the body's centered
                // label accounts for it and lands on true center.
                Color.clear
                    .frame(width: controlSide, height: controlSide)
            }
        }
    }

    /// Log another dose. Pinned trailing in every face — no background fill (a
    /// bare accent glyph avoids glass-on-glass concentricity issues against the
    /// accessory's own capsule); 11pt trailing so its center lines up with the
    /// tab bar's search button. Carries the meds-due count badge in both faces.
    private struct SessionAccessoryPlusButton: View {
        let compact: Bool
        let controlSide: CGFloat
        let dueCount: Int
        let onAdd: () -> Void

        var body: some View {
            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font((compact ? Font.subheadline : Font.title3).weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: controlSide, height: controlSide)
                    .contentShape(Circle())
                    .overlay(alignment: .topTrailing) {
                        if dueCount > 0 {
                            DockDueBadge(count: dueCount)
                                .accessibilityLabel(Text(verbatim: SessionAccessoryInfo.medsDueText(dueCount)))
                                .accessibilityHidden(true)
                                .offset(x: compact ? 2 : 0, y: compact ? -2 : 2)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Add Entry"))
            .accessibilityValue(dueCount > 0 ? Text(verbatim: SessionAccessoryInfo.medsDueText(dueCount)) : Text(verbatim: ""))
            .accessibilityIdentifier("accessory.quickLog")
            .accessibilityInputLabels([Text("Add Entry"), Text("Record an Entry"), Text("Record"), Text("Add")])
        }
    }
#endif

/// Attaches the first-run "log a dose" popover only while `active` (the home
/// root) and the journal on screen holds no dose. Removing the `.popoverTip`
/// modifier — rather than gating the tip with a TipKit rule — is what dismisses
/// the popover when the user navigates away: TipKit gates when a tip may first
/// appear, but won't retract one already on screen when a rule flips false.
///
/// The journal is read on each commit to it and each switch of profile, beside
/// the launch read (`AppLaunch.finishLaunching`'s engagement hook): a dose
/// reaches it by more than the accessory's button (My Meds, a widget, the
/// watch, Shortcuts, sync, an import, the debug seed after the launch read),
/// and the profile on screen may not be the one read at launch.
private struct LogTipAnchor: ViewModifier {
    let active: Bool
    @State private var journalHasDose = false

    func body(content: Content) -> some View {
        Group {
            if active, !journalHasDose {
                content.popoverTip(LogDoseTip(), arrowEdge: .bottom)
            } else {
                content
            }
        }
        .task(id: DoseLogService.shared.shownRevision) {
            var descriptor = FetchDescriptor<DoseEntry>()
            descriptor.fetchLimit = 1
            let count = (try? ProfileDirectory.shared.activeContainer.mainContext.fetchCount(descriptor)) ?? 0
            journalHasDose = count > 0
            if journalHasDose { OnboardingTips.journalHasDose() }
        }
    }
}

// MARK: - Session Accessory Info

/// The live-session summary shown in the accessory's pill face: a compact
/// timeline, the substance names, and elapsed/remaining times. Collapses to just
/// the names when the tab bar minimizes (`.inline`).
struct SessionAccessoryInfo: View {
    @AppStorage(.stackRedoses) private var stackRedoses

    let states: [ActiveSubstanceState]
    let currentTime: Date
    let placement: TabViewBottomAccessoryPlacement?

    var body: some View {
        HStack(spacing: Spacing.lg) {
            // The mini timeline stays in *both* placements — in the folded bar a
            // name + "+" alone read ambiguously; the graph anchors it as a live
            // session and balances the trailing glyph.
            TimelineGraphView(
                substances: states,
                currentTime: currentTime,
                compact: true,
                stackRedoses: stackRedoses,
            )
            .equatable()
            .frame(width: 60, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                let title = Self.titleParts(from: uniqueDisplayNames, compact: placement == .inline)
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    Text(verbatim: title.primary)
                        .sectionLabel()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if title.extraCount > 0 {
                        Text(verbatim: "+\(title.extraCount)")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.secondaryLabel)
                            .fixedSize()
                    }
                }

                if placement != .inline {
                    Text("\(elapsedText) ago \u{00B7} ~\(remainingText) left")
                        .captionSecondary()
                        .lineLimit(1)
                }
            }
        }
    }

    struct TitleParts: Equatable, Sendable {
        let primary: String
        let extraCount: Int
    }

    /// Formats active substance names for the accessory pill so 390pt widths show
    /// `FirstSubstance +N` instead of truncating a comma-joined list.
    nonisolated static func titleParts(from names: [String], compact: Bool) -> TitleParts {
        guard let first = names.first else { return TitleParts(primary: "", extraCount: 0) }
        guard names.count > 1 else { return TitleParts(primary: first, extraCount: 0) }
        if !compact, names.count == 2 {
            let joined = names.joined(separator: ", ")
            if joined.count <= 18 {
                return TitleParts(primary: joined, extraCount: 0)
            }
        }
        return TitleParts(primary: first, extraCount: names.count - 1)
    }

    /// Grammatically accurate due-meds count ("1 med due", "2 meds due").
    /// Foundation's English inflector leaves the informal noun "med" uninflected,
    /// so singular and plural forms are selected explicitly while keeping the
    /// localized `"%lld meds due"` string for plural counts.
    static func medsDueText(_ count: Int) -> String {
        if count == 1 {
            String(localized: "1 med due")
        } else {
            String(localized: "\(count) meds due")
        }
    }

    static func accessibilitySummary(states: [ActiveSubstanceState], currentTime: Date) -> String {
        let names = uniqueDisplayNames(from: states)
        guard !names.isEmpty else { return String(localized: "Session") }
        let elapsed = elapsedText(for: states, currentTime: currentTime)
        let remaining = remainingText(for: states, currentTime: currentTime)
        let timing = String(localized: "\(elapsed) ago \u{00B7} ~\(remaining) left")
        return "\(names.joined(separator: ", ")), \(timing)"
    }

    private var uniqueDisplayNames: [String] {
        Self.uniqueDisplayNames(from: states)
    }

    private static func uniqueDisplayNames(from states: [ActiveSubstanceState]) -> [String] {
        var seen = Set<String>()
        return states.compactMap { state in
            let key = state.substanceName.lowercased()
            guard !seen.contains(key) else { return nil }
            seen.insert(key)
            return state.displayLabel()
        }
    }

    private var elapsedText: String {
        Self.elapsedText(for: states, currentTime: currentTime)
    }

    private var remainingText: String {
        Self.remainingText(for: states, currentTime: currentTime)
    }

    private static func elapsedText(for states: [ActiveSubstanceState], currentTime: Date) -> String {
        guard let start = states.map(\.doseTimestamp).min() else { return String(localized: "0m") }
        return formatDuration(currentTime.timeIntervalSince(start))
    }

    private static func remainingText(for states: [ActiveSubstanceState], currentTime: Date) -> String {
        let end = states.map { $0.doseTimestamp.addingTimeInterval($0.totalMinutes * 60) }.max() ?? currentTime
        return formatDuration(max(0, end.timeIntervalSince(currentTime)))
    }

    private static func formatDuration(_ interval: TimeInterval) -> String {
        interval.durationHM
    }
}
