import ActivityKit
import SwiftUI
import WidgetKit

// The Live Activity with Hide Details on: "Piru" and how long it has run.
// The curves, the rings and the phase names all say what kind of thing was
// logged, so the hidden form draws none of them.

/// The Lock Screen and Apple Watch Smart Stack card.
struct HiddenLockScreenView: View {
    let state: PiruActivityAttributes.ContentState

    @Environment(\.activityFamily) private var activityFamily

    private var isSmall: Bool {
        activityFamily == .small
    }

    var body: some View {
        HStack(spacing: isSmall ? 6 : 8) {
            HiddenActivityMark()
            Text(verbatim: "Piru")
                .font(isSmall ? .subheadline.weight(.semibold) : .headline)
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: isSmall ? 6 : 12)
            HiddenElapsedView(state: state)
        }
        .padding(.horizontal, isSmall ? 10 : 16)
        .padding(.vertical, isSmall ? 6 : 12)
        .activityBackgroundTint(.black)
        .activitySystemActionForegroundColor(.white)
        .environment(\.colorScheme, .dark)
    }
}

/// The app's glyph in white, where the visible form draws the session rings
/// in the substances' colors.
struct HiddenActivityMark: View {
    var body: some View {
        Image(systemName: "pill")
            .font(.system(size: CompactMetrics.iconFontSize, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: CompactMetrics.iconSide, height: CompactMetrics.iconSide)
            .accessibilityLabel(Text(verbatim: "Piru"))
    }
}

/// Counts up while the session runs, then holds at its length.
struct HiddenElapsedView: View {
    let state: PiruActivityAttributes.ContentState

    var body: some View {
        elapsed
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: 50, alignment: .trailing)
    }

    private var elapsed: Text {
        if state.hasRunOut() {
            Text(SessionTiming.span(state), format: .hoursMinutes)
        } else {
            Text(.dateRange(startingAt: SessionTiming.earliestDose(state)), format: .hoursMinutes)
        }
    }
}
