import Foundation
import Testing
@testable import Piru

/// What the Sharing screens show, as far as it is decided outside a view body.
@Suite("Sharing screens")
@MainActor
struct SharingScreenTests {
    @Test
    func `Nothing is checked only once it was chosen`() {
        // Someone never shared with has made no choice yet.
        #expect(!PersonSeesSection.checksNothing(sees: nil, onRecord: false, chosenHere: false))
        // A stop on record, or Nothing tapped on the page, is a choice.
        #expect(PersonSeesSection.checksNothing(sees: nil, onRecord: true, chosenHere: false))
        #expect(PersonSeesSection.checksNothing(sees: nil, onRecord: false, chosenHere: true))
        // Anything shared checks its own row instead.
        #expect(!PersonSeesSection.checksNothing(sees: .everything, onRecord: true, chosenHere: true))
        #expect(!PersonSeesSection.checksNothing(sees: .sessions, onRecord: true, chosenHere: false))
    }
}
