// Keeps a touch inside a view while that view is using it (the timeline graph's hold-to-scrub,
// patch 0002). A SkipUI drag reads touches without consuming them, so an enclosing ScrollView or
// sheet still scrolls under a finger that is moving the scrub rule. The Compose side
// (Skip/AndroidTouchHoldComposer.kt) consumes each pointer change after the view has seen it,
// which ends the scroll of every ancestor while `holding` is true.

import SkipBridge
import SwiftUI

struct AndroidTouchHold<Content: View>: View {
    let holding: Bool
    @ViewBuilder let content: Content

    var body: some View {
        let children = content.Java_viewOrEmpty
        let holding = holding
        return ComposeView {
            try! AnyDynamicObject(className: "piru.module.AndroidTouchHoldComposer", holding, children)
        }
    }
}

extension View {
    /// Keeps the current touch from scrolling any ancestor while `holding` is true.
    func holdsTouch(_ holding: Bool) -> some View {
        AndroidTouchHold(holding: holding) { self }
    }
}
