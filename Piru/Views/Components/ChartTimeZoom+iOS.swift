import SwiftUI
import UIKit

/// A two-finger pinch on a chart, reported as its scale since it began and where the fingers are
/// across the chart. A UIKit pinch recognizer begins only under two fingers, so one finger still
/// scrolls the page vertically and a zoomed chart sideways.
///
/// Never a SwiftUI `MagnifyGesture` here: one layered on a chart inside the Usage screen's
/// `ScrollView` took the page's own drag, and the page couldn't scroll past that chart.
struct ChartPinch: UIGestureRecognizerRepresentable {
    var changed: (_ scale: CGFloat, _ x: CGFloat) -> Void
    var ended: () -> Void

    func makeUIGestureRecognizer(context _: Context) -> UIPinchGestureRecognizer {
        UIPinchGestureRecognizer()
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            changed(recognizer.scale, context.converter.localLocation.x)
        case .ended, .cancelled, .failed:
            ended()
        default:
            break
        }
    }
}

extension View {
    /// Reports a two-finger pinch on this view. See ``ChartPinch``.
    func chartPinch(changed: @escaping (_ scale: CGFloat, _ x: CGFloat) -> Void, ended: @escaping () -> Void) -> some View {
        gesture(ChartPinch(changed: changed, ended: ended))
    }
}
