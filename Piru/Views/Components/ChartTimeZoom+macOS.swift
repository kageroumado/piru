import SwiftUI

extension View {
    /// Reports a trackpad pinch on this view: its scale since it began and where it began across
    /// the view.
    func chartPinch(changed: @escaping (_ scale: CGFloat, _ x: CGFloat) -> Void, ended: @escaping () -> Void) -> some View {
        simultaneousGesture(
            MagnifyGesture()
                .onChanged { changed($0.magnification, $0.startLocation.x) }
                .onEnded { _ in ended() },
        )
    }
}
