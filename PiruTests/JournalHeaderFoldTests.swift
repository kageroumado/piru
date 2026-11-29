import Foundation
import SwiftUI
import Testing
@testable import Piru

struct JournalHeaderFoldTests {
    /// A fold whose full and folded forms are 160 points apart, mid-drag. It
    /// folds at half the finger's speed, so 80 points of scrolling move it a
    /// quarter of the way.
    private func dragging() -> JournalHeaderFold {
        let fold = JournalHeaderFold()
        fold.fullHeight = 200
        fold.foldedHeight = 40
        fold.phase = .interacting
        return fold
    }

    @Test
    func `A drag folds the header by the distance scrolled`() {
        let fold = dragging()
        fold.scrolled(by: 80, insetMoved: false)
        #expect(fold.progress == 0.25)
        fold.scrolled(by: -80, insetMoved: false)
        #expect(fold.progress == 0)
    }

    @Test
    func `The header's own resize never moves the fold`() {
        let fold = dragging()
        fold.scrolled(by: 80, insetMoved: false)
        // Each fold step resizes the header, and the scroll view hands the
        // resize back as an offset change in a sample whose inset moved.
        for _ in 0 ..< 100 {
            fold.scrolled(by: 40, insetMoved: true)
        }
        #expect(fold.progress == 0.25)
    }

    @Test
    func `A programmatic scroll leaves the fold`() {
        let fold = dragging()
        fold.phase = .animating
        fold.scrolled(by: 40, insetMoved: false)
        #expect(fold.progress == 0)
    }
}
