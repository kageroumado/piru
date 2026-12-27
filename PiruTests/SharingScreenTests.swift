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

    @Test
    func `A change to a profile moves the directory revision, and a write that changes nothing does not`() throws {
        let directory = try makeScratchProfileDirectory().0
        let start = directory.everyoneRevision
        let second = try directory.addProfile(name: "Second")
        #expect(directory.everyoneRevision != start)
        let afterAdd = directory.everyoneRevision
        // Writing a profile as it already is changes no one.
        try directory.update(second)
        #expect(directory.everyoneRevision == afterAdd)
        var renamed = second
        renamed.name = "Renamed"
        try directory.update(renamed)
        #expect(directory.everyoneRevision != afterAdd)
    }
}
