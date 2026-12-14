import Foundation
import Testing
@testable import Piru

/// Show Everyone on Graph: other people's curves beside the owner's, each
/// under their own name so nothing of theirs merges with the owner's, and each
/// person switchable.
@Suite("Shared session graph")
@MainActor
struct SharedTimelineMixTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let tint = P3Color(red: 0.2, green: 0.4, blue: 0.8)

    private func state(_ name: String, canonical: String? = nil) -> ActiveSubstanceState {
        ActiveSubstanceState(
            substanceName: name, canonicalName: canonical, tint: tint, doseTimestamp: start, amount: 15, unit: "mg",
            route: "oral", onsetEndMinutes: 30, comeupEndMinutes: 60, peakEndMinutes: 180, offsetEndMinutes: 240,
            afterglowEndMinutes: nil, totalMinutes: 240,
        )
    }

    private func marker(_ name: String) -> DoseMarker {
        DoseMarker(substanceName: name, timestamp: start, tint: tint, amount: 1, unit: "mg")
    }

    private func person(_ name: String, states: [String], markers: [String] = []) -> SharedTimelinePerson {
        SharedTimelinePerson(
            id: UUID(), name: name, color: .ocean,
            states: states.map { state($0).titled(SharedTimelineMix.title($0, of: name)) },
            markers: markers.map { marker(SharedTimelineMix.title($0, of: name)) },
        )
    }

    @Test
    func `A retitled dose keeps its curve and takes the title as its whole name`() {
        let original = state("Acid", canonical: "LSD")
        let theirs = original.titled("Alice · Acid")
        #expect(theirs.substanceName == "Alice · Acid")
        #expect(theirs.canonicalName == "Alice · Acid")
        #expect(theirs.doseTimestamp == original.doseTimestamp)
        #expect(theirs.peakEndMinutes == original.peakEndMinutes)
        #expect(theirs.totalMinutes == original.totalMinutes)
        #expect(theirs.doseMagnitude == original.doseMagnitude)
        #expect(theirs.tint == original.tint)
    }

    @Test
    func `The same substance taken by two people never stacks into one curve`() {
        let alice = person("Alice", states: ["2C-B"])
        let mix = SharedTimelineMix.mix(ownStates: [state("2C-B")], ownMarkers: [], people: [alice], hidden: [])
        #expect(mix.states.count == 2)
        #expect(TimelineCurveModel.stackedGroups(of: mix.states).count == 2)
        #expect(mix.curveLaneCount == 2)
        #expect(mix.drawsOthers)
    }

    @Test
    func `With nobody else shown the graph is the owner's own`() {
        let own = [state("2C-B"), state("Caffeine")]
        let mix = SharedTimelineMix.mix(ownStates: own, ownMarkers: [marker("Vitamin")], people: [], hidden: [])
        #expect(mix.states == own)
        #expect(mix.curveLaneCount == 2)
        #expect(mix.markerLaneCount == 1)
        #expect(!mix.drawsOthers)
    }

    @Test
    func `A person switched off leaves the graph, and so can the owner`() {
        let alice = person("Alice", states: ["2C-B"], markers: ["Alcohol"])
        let bob = person("Bob", states: ["LSD"])
        let own = [state("2C-B")]

        let withoutAlice = SharedTimelineMix.mix(ownStates: own, ownMarkers: [], people: [alice, bob], hidden: [.person(alice.id)])
        #expect(withoutAlice.states.map(\.substanceName) == ["2C-B", "Bob · LSD"])
        #expect(withoutAlice.markers.isEmpty)

        let othersOnly = SharedTimelineMix.mix(ownStates: own, ownMarkers: [], people: [alice, bob], hidden: [.own])
        #expect(othersOnly.states.map(\.substanceName) == ["Alice · 2C-B", "Bob · LSD"])
        #expect(othersOnly.markers.map(\.substanceName) == ["Alice · Alcohol"])
        #expect(othersOnly.markerLaneCount == 1)
    }

    @Test
    func `Hiding the owner means nothing once the graph is the owner's alone again`() {
        let own = [state("2C-B")]
        let mix = SharedTimelineMix.mix(ownStates: own, ownMarkers: [], people: [], hidden: [.own])
        #expect(mix.states == own)
    }

    @Test
    func `The last person still showing cannot be switched off`() {
        let alice = UUID()
        let lanes: [SharedTimelineMix.Lane] = [.own, .person(alice)]
        let hiddenOwn = SharedTimelineMix.toggling(.own, in: [], curveLanes: lanes)
        #expect(hiddenOwn == [.own])
        #expect(SharedTimelineMix.toggling(.person(alice), in: hiddenOwn, curveLanes: lanes) == hiddenOwn)
        #expect(SharedTimelineMix.toggling(.own, in: hiddenOwn, curveLanes: lanes).isEmpty)
    }

    /// The owner has only markers, and the one person with curves is switched off: the graph
    /// would have no curve, so it and its chips would vanish with no way back.
    @Test
    func `The last curve stays on when everything else is markers`() {
        let alice = person("Alice", states: ["2C-B"])
        let hiddenAlice = SharedTimelineMix.toggling(.person(alice.id), in: [], curveLanes: [.person(alice.id)])
        #expect(hiddenAlice.isEmpty)

        let mix = SharedTimelineMix.mix(ownStates: [], ownMarkers: [marker("Vitamin")], people: [alice], hidden: [.person(alice.id)])
        #expect(mix.states.map(\.substanceName) == ["Alice · 2C-B"])

        let ownMarkersOff = SharedTimelineMix.toggling(.own, in: [], curveLanes: [.person(alice.id)])
        #expect(ownMarkersOff == [.own])
    }
}
