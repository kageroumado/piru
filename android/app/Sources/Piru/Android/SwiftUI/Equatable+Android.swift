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
    /// `.equatable()` on Android: the content is kept while it compares equal.
    func androidEquatableGated() -> some View {
        AndroidEquatableGate(content: self)
    }
}

/// The gate: the content, and the environment values the content reads.
fileprivate struct AndroidEquatableGate<Content: View & Equatable>: View {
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
                hourMarkFontSize: hourMarkFontSize
            )
        )
    }
}

/// What the gate compares: the content's own equality — which is what `.equatable()`
/// compares on iOS — and the environment values the content reads.
fileprivate struct AndroidEquatableKey<Content: Equatable>: Equatable {
    let content: Content
    let selectedRecord: PushRoute?
    let opensRecordsBesideList: Bool
    let colorScheme: ColorScheme
    let hourMarkFontSize: CGFloat

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.content == rhs.content
            && lhs.selectedRecord == rhs.selectedRecord
            && lhs.opensRecordsBesideList == rhs.opensRecordsBesideList
            && lhs.colorScheme == rhs.colorScheme
            && lhs.hourMarkFontSize == rhs.hourMarkFontSize
    }
}
