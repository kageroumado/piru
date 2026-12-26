import Foundation
import Testing
@testable import Piru

@MainActor
@Suite("Tools and accessory bar")
struct ToolsAndAccessoryTests {
    // MARK: - Tools ▸ Interactions Summary Card

    @Test
    func `Active caution interactions surface on the Tools card instead of None flagged`() {
        let cautions = [
            InteractionResult(
                severity: .caution,
                substanceA: "Alcohol",
                substanceB: "MDMA",
                description: "Dehydration and cardiovascular strain.",
            ),
            InteractionResult(
                severity: .caution,
                substanceA: "Amphetamine",
                substanceB: "MDMA",
                description: "Combined stimulant load on heart rate and blood pressure.",
            ),
            InteractionResult(
                severity: .caution,
                substanceA: "Caffeine",
                substanceB: "Amphetamine",
                description: "Additive jitteriness and elevated pulse.",
            ),
            InteractionResult(
                severity: .caution,
                substanceA: "Nicotine",
                substanceB: "Amphetamine",
                description: "Additive vasoconstriction.",
            ),
        ]

        let summary = InteractionsSummaryCard.Summary.make(activeCount: 7, results: cautions)
        #expect(!summary.showsNoneFlagged)
        #expect(summary.top.count == InteractionsSummaryCard.maxShown)
        #expect(summary.moreCount == 1)
        #expect(summary.top.allSatisfy { $0.severity == .caution })
    }

    @Test
    func `Notable findings prioritize above cautions while cautions stay in the more count`() {
        let mixed = [
            InteractionResult(
                severity: .dangerous,
                substanceA: "Morphine",
                substanceB: "Diazepam",
                description: "Severe respiratory depression risk.",
            ),
            InteractionResult(
                severity: .caution,
                substanceA: "Alcohol",
                substanceB: "MDMA",
                description: "Dehydration and strain.",
            ),
        ]

        let summary = InteractionsSummaryCard.Summary.make(activeCount: 4, results: mixed)
        #expect(!summary.showsNoneFlagged)
        #expect(summary.top.count == 1)
        #expect(summary.top.first?.severity == .dangerous)
        #expect(summary.moreCount == 1)
    }

    @Test
    func `None flagged only appears when two or more active substances have zero interactions`() {
        let none = InteractionsSummaryCard.Summary.make(activeCount: 2, results: [])
        #expect(none.showsNoneFlagged)
        #expect(none.top.isEmpty)
        #expect(none.moreCount == 0)

        let single = InteractionsSummaryCard.Summary.make(activeCount: 1, results: [])
        #expect(!single.showsNoneFlagged)
        #expect(single.top.isEmpty)
    }

    // MARK: - Tools ▸ Library Strip Catalog Mode

    @Test
    func `Tools Library strip shows clinical medical classes in Medical mode`() async {
        await SubstanceStore.shared.ensureAllLoaded()

        let medicalClasses = ToolsLibraryClass.classes(for: .medical)
        let fullClasses = ToolsLibraryClass.classes(for: .full)

        #expect(!medicalClasses.isEmpty)
        #expect(!fullClasses.isEmpty)

        // Medical mode must not expose recreational or research-chemical categories.
        let bannedMedicalRoutes: Set<PushRoute> = [
            .libraryCategory(.empathogen),
            .libraryCategory(.psychedelic),
            .libraryCategory(.dissociative),
            .libraryCategory(.deliriant),
            .libraryTag("research-chemical"),
        ]
        for item in medicalClasses {
            #expect(!bannedMedicalRoutes.contains(item.route), "Medical Tools Library strip leaked \(item.id)")
        }

        // Medical mode exposes clinical medical-category routes.
        let hasMedicalRoutes = medicalClasses.contains {
            if case .libraryMedicalCategory = $0.route { true } else { false }
        }
        #expect(hasMedicalRoutes)
    }

    // MARK: - Bottom Accessory Bar Formatting & Pluralization

    @Test
    func `Accessory pill formats multi-substance sessions as FirstSubstance plus count`() {
        let twoLong = SessionAccessoryInfo.titleParts(from: ["Methylphenidate", "Acetaminophen"], compact: false)
        #expect(twoLong == .init(primary: "Methylphenidate", extraCount: 1))

        let twoShortCompact = SessionAccessoryInfo.titleParts(from: ["LSD", "MDMA"], compact: true)
        #expect(twoShortCompact == .init(primary: "LSD", extraCount: 1))

        let twoShortExpanded = SessionAccessoryInfo.titleParts(from: ["LSD", "MDMA"], compact: false)
        #expect(twoShortExpanded == .init(primary: "LSD, MDMA", extraCount: 0))

        let many = SessionAccessoryInfo.titleParts(from: ["Caffeine", "L-Theanine", "Magnesium"], compact: false)
        #expect(many == .init(primary: "Caffeine", extraCount: 2))

        let single = SessionAccessoryInfo.titleParts(from: ["Lisdexamfetamine"], compact: true)
        #expect(single == .init(primary: "Lisdexamfetamine", extraCount: 0))
    }

    @Test
    func `Accessory due badge text uses singular for 1 med and plural for multiple`() {
        #expect(SessionAccessoryInfo.medsDueText(1) == "1 med due")
        #expect(SessionAccessoryInfo.medsDueText(2) == "2 meds due")
        #expect(SessionAccessoryInfo.medsDueText(5) == "5 meds due")
    }

    @Test
    func `Settings root screens expose unique stable accessibility identifiers`() {
        let screens: [SettingsScreen] = [
            .sharing, .profiles, .notifications, .mutedInteractions,
            .journal, .privacy, .devicesBackup, .tabs,
            .yourBody, .sourcePriority, .about,
        ]
        let identifiers = screens.map(\.accessibilityIdentifier)
        #expect(Set(identifiers).count == screens.count)
        #expect(SettingsScreen.profiles.accessibilityIdentifier == "settings.row.profiles")
        #expect(SettingsScreen.mutedInteractions.accessibilityIdentifier == "settings.row.mutedWarnings")
        #expect(SettingsScreen.devicesBackup.accessibilityIdentifier == "settings.row.backup")
        #expect(SettingsScreen.journal.accessibilityIdentifier == "settings.row.journal")
        #expect(SettingsScreen.yourBody.accessibilityIdentifier == "settings.row.yourBody")
        #expect(SettingsScreen.about.accessibilityIdentifier == "settings.row.about")
    }
}
