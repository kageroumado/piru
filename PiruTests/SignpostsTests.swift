import Foundation
import Testing
@testable import Piru

@Suite("Signposts")
struct SignpostsTests {
    @Test
    func `A route's mark keeps a tool or an insight and drops what names a record`() {
        #expect(Signposts.caseName(PushRoute.library) == "library")
        #expect(Signposts.caseName(PushRoute.tool(.interactions)) == "tool.interactions")
        #expect(Signposts.caseName(PushRoute.insight(.adherence)) == "insight.adherence")
        #expect(Signposts.caseName(PushRoute.substance(name: "MDMA")) == "substance")
        #expect(Signposts.caseName(PushRoute.libraryTag("Molly")) == "libraryTag")
        #expect(Signposts.caseName(PushRoute.session(id: UUID())) == "session")
        #expect(Signposts.caseName(SheetRoute.settings) == "settings")
        #expect(Signposts.caseName(SheetRoute.personalizeSubstance(name: "MDMA")) == "personalizeSubstance")
    }

    @Test
    func `A tab back at its list is marked as the list until a record opens`() throws {
        let defaults = try #require(UserDefaults(suiteName: "SignpostsTests-\(UUID().uuidString)"))
        let navigator = AppNavigator(selectedTab: .stock(.insights), storage: defaults, layout: TabLayoutStore(defaults: defaults))
        let tab = navigator.selectedTab
        let name = tab.storageKey
        navigator.push(.insight(.adherence))
        #expect(navigator.frontScreen == "\(name) > insight.adherence")

        navigator.markPane(readingList: true, in: tab)
        #expect(navigator.frontScreen == name)
        navigator.setList([.insightGroup(.toleranceReceptors)], in: tab)
        #expect(navigator.frontScreen == "\(name) > insightGroup.toleranceReceptors")

        navigator.openRecord(.insight(.patterns), besideList: true)
        #expect(navigator.frontScreen == "\(name) > insight.patterns")
    }
}
