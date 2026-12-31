import Foundation
import Testing
@testable import Piru

/// The personalize sheet resolves its substance name the way the detail page
/// does, so every substance whose page offers Personalize opens a form.
@Suite("Personalize substance target")
@MainActor
struct PersonalizeSubstanceTargetTests {
    private static let testamine = Substance(
        name: "Testamine", aliases: ["TSTA"], category: .other, defaultRoute: .oral,
        routes: [], effects: [], sources: ["psychonautwiki"],
    )

    /// Stands in for the shell, then the full alias-aware read.
    private static func library(_ name: String) -> Substance? {
        ["testamine", "tsta"].contains(name.lowercased()) ? testamine : nil
    }

    @Test
    func `A library substance found by alias personalizes its canonical entry`() throws {
        let override = CustomSubstanceEntry(name: "Testamine", displayName: "Mine")
        let target = try #require(PersonalizeSubstanceTarget.resolve(
            "TSTA",
            library: Self.library,
            custom: { $0 == "Testamine" ? override : nil },
        ))
        guard case let .personalize(base, existing) = target else {
            Issue.record("Expected the personalize form, got \(target)")
            return
        }
        #expect(base.name == "Testamine")
        #expect(existing == override)
    }

    @Test
    func `A library substance with no override personalizes from scratch`() throws {
        let target = try #require(PersonalizeSubstanceTarget.resolve(" Testamine ", library: Self.library, custom: { _ in nil }))
        guard case let .personalize(base, existing) = target else {
            Issue.record("Expected the personalize form, got \(target)")
            return
        }
        #expect(base.name == "Testamine")
        #expect(existing == nil)
    }

    @Test
    func `A substance the person made opens in its own editor`() throws {
        let made = CustomSubstanceEntry(name: "ZZ Homebrew")
        let byName: (String) -> CustomSubstanceEntry? = { $0 == made.name ? made : nil }

        let fromLibrary = try #require(PersonalizeSubstanceTarget.resolve(
            made.name, library: { $0 == made.name ? made.asSubstance : nil }, custom: byName,
        ))
        let fromStore = try #require(PersonalizeSubstanceTarget.resolve(made.name, library: { _ in nil }, custom: byName))

        for target in [fromLibrary, fromStore] {
            guard case let .edit(entry) = target else {
                Issue.record("Expected the custom substance editor, got \(target)")
                continue
            }
            #expect(entry == made)
        }
    }

    @Test
    func `A name nothing knows resolves to nothing`() {
        #expect(PersonalizeSubstanceTarget.resolve("Nothing Like It", library: Self.library, custom: { _ in nil }) == nil)
        #expect(PersonalizeSubstanceTarget.resolve("   ", library: Self.library, custom: { _ in nil }) == nil)
    }
}
