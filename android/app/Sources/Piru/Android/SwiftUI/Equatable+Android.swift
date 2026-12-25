// Android's `.equatable()`, which SkipUI's does not do.
//
// SkipUI's `EquatableView` evaluates its content every time the view around it is
// evaluated: its own `Evaluate` is the content's. So a view that asks to be skipped
// is not skipped, and the timeline's strip — hundreds of day slices, each a canvas
// recording, a program across the bridge and a decode on the Compose side — is
// rebuilt on every evaluation of the list around it: a tab switch, a navigation
// push, the clock's five-minute tick.
//
// `androidEquatable` keeps the evaluated content while the value it compares holds.
// The kept content is not re-evaluated while the comparison holds, so every
// environment value the content reads has to be part of that comparison: one left
// out is one the content keeps showing after it changed.

import SwiftUI

// Internal, not fileprivate: the call sites are in the upstream files this module
// compiles, and the module is what makes them see each other.
extension View where Self: Equatable {
    /// `.equatable()` on Android for `TimelineDayContent`: the content is kept while it
    /// and every environment value the slice reads compare equal.
    func androidEquatableGated() -> some View {
        AndroidEquatableGate(content: self)
    }

    /// `.equatable()` on Android for `TimelineGraphView`: skips re-recording the graph
    /// canvas over JNI while the graph inputs, color scheme, and lane settings hold.
    func androidEquatableTimelineGraphGated() -> some View {
        AndroidTimelineGraphEquatableGate(content: self)
    }

    /// `.equatable()` on Android for cards that read only the color scheme from the
    /// environment (e.g. `ProductCardView`).
    func androidEquatableColorGated() -> some View {
        AndroidColorEquatableGate(content: self)
    }
}

/// The gate: the content, and the environment values the content reads.
private struct AndroidEquatableGate<Content: View & Equatable>: View {
    /// The record open beside the list, which the slice marks.
    @Environment(\.selectedRecord) private var selectedRecord
    /// Whether a record opens beside the list or over it.
    @Environment(\.opensRecordsBesideList) private var opensRecordsBesideList
    /// The bubbles and the session envelopes take their colors from the theme.
    @Environment(\.colorScheme) private var colorScheme
    /// The hour pills' text size, which the canvas cannot scale itself.
    @ScaledMetric(relativeTo: .footnote) private var hourMarkFontSize = TimelineGutterFont.primary.size
    let content: Content

    var body: some View {
        content.androidEquatable(
            recomposeOverride: AndroidEquatableKey(
                content: content,
                selectedRecord: selectedRecord,
                opensRecordsBesideList: opensRecordsBesideList,
                colorScheme: colorScheme,
                hourMarkFontSize: hourMarkFontSize,
            ),
        )
    }
}

/// What the gate compares: the content's own equality — which is what `.equatable()`
/// compares on iOS — and the environment values the content reads.
private struct AndroidEquatableKey<Content: Equatable>: Equatable {
    let content: Content
    let selectedRecord: PushRoute?
    let opensRecordsBesideList: Bool
    let colorScheme: ColorScheme
    let hourMarkFontSize: CGFloat
}

private struct AndroidTimelineGraphEquatableGate<Content: View & Equatable>: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(LaneModeDefaults.enabledKey) private var laneModeEnabled = LaneModeDefaults.enabledDefault
    @AppStorage(LaneModeDefaults.thresholdKey) private var laneModeThreshold = LaneModeDefaults.thresholdDefault
    let content: Content

    var body: some View {
        content.androidEquatable(
            recomposeOverride: AndroidTimelineGraphEquatableKey(
                content: content,
                colorScheme: colorScheme,
                laneModeEnabled: laneModeEnabled,
                laneModeThreshold: laneModeThreshold,
            ),
        )
    }
}

private struct AndroidTimelineGraphEquatableKey<Content: Equatable>: Equatable {
    let content: Content
    let colorScheme: ColorScheme
    let laneModeEnabled: Bool
    let laneModeThreshold: Int
}

private struct AndroidColorEquatableGate<Content: View & Equatable>: View {
    @Environment(\.colorScheme) private var colorScheme
    let content: Content

    var body: some View {
        content.androidEquatable(
            recomposeOverride: AndroidColorEquatableKey(
                content: content,
                colorScheme: colorScheme,
            ),
        )
    }
}

private struct AndroidColorEquatableKey<Content: Equatable>: Equatable {
    let content: Content
    let colorScheme: ColorScheme
}
