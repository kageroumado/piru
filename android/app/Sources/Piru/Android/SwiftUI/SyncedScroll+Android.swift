// Horizontal scrollers that share one scroll offset, for a table with a frozen column (the
// pharma table, patch 0042). Upstream puts the frozen column and the data rows into a
// `LazyVStack` each, inside one vertical `ScrollView`, with a horizontal `ScrollView` around the
// data rows. Skip gives each lazy stack its own vertical scrolling, so the frozen cells scroll
// away from their data rows. On Android the table is therefore one lazy stack of rows, and each
// row holds its frozen cell and an `AndroidSyncedHorizontalScroll` with its data cells. Every
// scroller inside an `androidSyncedScrollGroup()` uses the same offset
// (Skip/AndroidSyncedScrollComposer.kt). A scroller is as wide as its content unless it is given
// a frame, and shows no scroll indicator.

import SkipBridge
import SwiftUI

struct AndroidSyncedHorizontalScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        let children = content.Java_viewOrEmpty
        return ComposeView {
            try! AnyDynamicObject(className: "piru.module.AndroidSyncedScrollComposer", children)
        }
    }
}

private struct AndroidSyncedScrollGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        let children = content.Java_viewOrEmpty
        return ComposeView {
            try! AnyDynamicObject(className: "piru.module.AndroidSyncedScrollGroupComposer", children)
        }
    }
}

extension View {
    /// Makes every `AndroidSyncedHorizontalScroll` inside this view scroll with the others.
    func androidSyncedScrollGroup() -> some View {
        AndroidSyncedScrollGroup { self }
    }
}
