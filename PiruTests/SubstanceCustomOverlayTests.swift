import Foundation
import Testing
@testable import Piru

/// Verifies the per-substance overlay used when a user has a custom entry for
/// a substance the bundled library also knows about — the scenario that broke
/// after the multi-source DB merge dropped runtime PsychonautWiki fetches.
/// The bundled DB ships substances like 2-MMC with dose ranges but no
/// duration data; without this overlay the timeline silently demotes those
/// entries to marker dots.
@Suite("Substance custom overlay")
@MainActor
struct SubstanceCustomOverlayTests {
    private static func libraryStub() -> Substance {
        Substance(
            name: "2-MMC",
            aliases: ["2 mmc", "2mmc"],
            category: .stimulant,
            defaultRoute: .oral,
            routes: [
                SubstanceRoute(
                    route: .oral, unit: "mg",
                    doses: DoseRange(light: 20 ... 50, common: 50 ... 100, strong: 100 ... 150),
                    duration: nil,
                ),
                SubstanceRoute(
                    route: .insufflation, unit: "mg",
                    doses: DoseRange(light: 5 ... 15, common: 15 ... 30, strong: 30 ... 60),
                    duration: nil,
                ),
            ],
            effects: ["stimulation", "euphoria"],
            halfLifeMinutes: 90,
            sources: ["tripsit"],
            tags: ["cathinone", "research-chemical"],
        )
    }

    private static func customDuration() -> DurationProfile {
        DurationProfile(
            onset: DurationRange(min: 10, max: 20),
            comeup: DurationRange(min: 15, max: 30),
            peak: DurationRange(min: 60, max: 90),
            offset: DurationRange(min: 60, max: 90),
            afterglow: nil,
            total: DurationRange(min: 180, max: 240),
        )
    }

    @Test
    func `No-op when custom has no duration`() {
        let library = Self.libraryStub()
        let custom = CustomSubstanceEntry(name: "2-MMC", defaultRoute: .oral, duration: nil)
        let result = library.applyingOverride(from: custom)
        #expect(result.routes.count == 2)
        #expect(result.routes.allSatisfy { $0.duration == nil })
        #expect(!result.sources.contains(CustomSubstanceEntry.userDefinedSource))
    }

    @Test
    func `Custom duration replaces matching route's duration`() {
        let library = Self.libraryStub()
        let custom = CustomSubstanceEntry(
            name: "2-MMC", defaultRoute: .oral, duration: Self.customDuration(),
        )
        let result = library.applyingOverride(from: custom)

        let oral = result.routes.first { $0.route == .oral }
        #expect(oral?.duration?.peak?.midpoint == 75)
        #expect(oral?.doses.common == 50 ... 100, "Library dose range preserved")

        let insufflation = result.routes.first { $0.route == .insufflation }
        #expect(insufflation?.duration == nil, "Non-matching route untouched")
    }

    @Test
    func `Adds a new route when library has none for the custom's defaultRoute`() {
        let library = Self.libraryStub()
        let custom = CustomSubstanceEntry(
            name: "2-MMC", defaultRoute: .sublingual, unit: "mg", duration: Self.customDuration(),
        )
        let result = library.applyingOverride(from: custom)

        #expect(result.routes.count == 3)
        #expect(result.routes.contains { $0.route == .sublingual })
        let sublingual = result.routes.first { $0.route == .sublingual }
        #expect(sublingual?.duration?.peak?.midpoint == 75)
    }

    @Test
    func `Preserves library category, half-life, effects, tags`() {
        let library = Self.libraryStub()
        let custom = CustomSubstanceEntry(
            name: "2-MMC", defaultRoute: .oral, duration: Self.customDuration(),
        )
        let result = library.applyingOverride(from: custom)
        #expect(result.category == .stimulant)
        #expect(result.halfLifeMinutes == 90)
        #expect(result.effects == ["stimulation", "euphoria"])
        #expect(result.tags == ["cathinone", "research-chemical"])
    }

    @Test
    func `Appends user-defined source attribution`() {
        let library = Self.libraryStub()
        let custom = CustomSubstanceEntry(
            name: "2-MMC", defaultRoute: .oral, duration: Self.customDuration(),
        )
        let result = library.applyingOverride(from: custom)
        #expect(result.sources.contains(CustomSubstanceEntry.userDefinedSource))
        #expect(result.sources.contains("tripsit"))
    }

    @Test
    func `Source attribution not duplicated when applied twice`() {
        let library = Self.libraryStub()
        let custom = CustomSubstanceEntry(
            name: "2-MMC", defaultRoute: .oral, duration: Self.customDuration(),
        )
        let once = library.applyingOverride(from: custom)
        let twice = once.applyingOverride(from: custom)
        #expect(twice.sources.count(where: { $0 == CustomSubstanceEntry.userDefinedSource }) == 1)
    }

    @Test
    func `Display-name override sets displayTitle, keeps canonical name`() {
        let library = Self.libraryStub()
        let custom = CustomSubstanceEntry(name: "2-MMC", displayName: "joint", defaultRoute: .oral)
        let result = library.applyingOverride(from: custom)
        #expect(result.name == "2-MMC", "Canonical identity unchanged")
        #expect(result.displayTitle == "joint")
        #expect(result.sources.contains(CustomSubstanceEntry.userDefinedSource))
    }

    @Test
    func `Blank display name does not override`() {
        let library = Self.libraryStub()
        let custom = CustomSubstanceEntry(name: "2-MMC", displayName: "   ", defaultRoute: .oral)
        let result = library.applyingOverride(from: custom)
        #expect(result.displayTitle == "2-MMC")
    }

    @Test
    func `Dose-range override replaces matching route's doses`() {
        let library = Self.libraryStub()
        let custom = CustomSubstanceEntry(
            name: "2-MMC", defaultRoute: .oral, unit: "mg",
            doses: DoseRange(threshold: 10, light: 25 ... 60, common: 60 ... 120, strong: 120 ... 180, heavy: 200),
        )
        let result = library.applyingOverride(from: custom)
        let oral = result.routes.first { $0.route == .oral }
        #expect(oral?.doses.common == 60 ... 120, "Custom dose range applied")
        #expect(oral?.doses.threshold == 10)
        let insufflation = result.routes.first { $0.route == .insufflation }
        #expect(insufflation?.doses.common == 15 ... 30, "Non-matching route's doses untouched")
    }

    @Test
    func `Half-life override replaces library half-life`() {
        let library = Self.libraryStub()
        let custom = CustomSubstanceEntry(name: "2-MMC", defaultRoute: .oral, halfLifeMinutes: 200)
        let result = library.applyingOverride(from: custom)
        #expect(result.halfLifeMinutes == 200)
    }

    @Test
    func `Empty override is a true no-op`() {
        let library = Self.libraryStub()
        let custom = CustomSubstanceEntry(name: "2-MMC", defaultRoute: .oral)
        let result = library.applyingOverride(from: custom)
        #expect(result.halfLifeMinutes == 90)
        #expect(result.displayTitle == "2-MMC")
        #expect(!result.sources.contains(CustomSubstanceEntry.userDefinedSource))
    }

    @Test
    func `Pre-1.4 entries decode with nil overrides (backward compatible)`() throws {
        // Simulate a pre-1.4 stored entry by encoding a modern one and stripping
        // the fields added in v1.4 — decoding must tolerate their absence.
        let modern = CustomSubstanceEntry(name: "Foo", category: .stimulant, defaultRoute: .oral, unit: "mg")
        var obj = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(modern)) as? [String: Any])
        for key in ["displayName", "doses", "halfLifeMinutes"] {
            obj.removeValue(forKey: key)
        }
        let legacy = try JSONSerialization.data(withJSONObject: obj)
        let entry = try JSONDecoder().decode(CustomSubstanceEntry.self, from: legacy)
        #expect(entry.name == "Foo")
        #expect(entry.displayName == nil)
        #expect(entry.doses == nil)
        #expect(entry.halfLifeMinutes == nil)
    }

    @Test
    func `resolvedDisplayName prefers the personal label`() {
        #expect(CustomSubstanceEntry(name: "THC", displayName: "joint").resolvedDisplayName == "joint")
        #expect(CustomSubstanceEntry(name: "THC").resolvedDisplayName == "THC")
        #expect(CustomSubstanceEntry(name: "THC", displayName: "  ").resolvedDisplayName == "THC")
    }

    @Test
    func `ActiveSubstanceState.from succeeds for the overlaid substance`() {
        let library = Self.libraryStub()
        let custom = CustomSubstanceEntry(
            name: "2-MMC", defaultRoute: .oral, duration: Self.customDuration(),
        )
        let overlaid = library.applyingOverride(from: custom)
        let entry = DoseEntry(
            substance: "2-MMC", amount: 100, unit: "mg", route: .oral, timestamp: .now,
        )
        let state = ActiveSubstanceState(
            name: entry.substance,
            tint: P3Color(red: 0.952, green: 0.681, blue: 0.795),
            timestamp: entry.timestamp,
            amount: entry.amount,
            unit: entry.unit,
            routeDisplayName: entry.route.displayName,
            duration: overlaid.resolveDuration(for: entry.route),
            doseIntensity: 0.6,
        )
        #expect(state != nil, "Overlaid duration should produce a renderable curve state")
        #expect(state?.totalMinutes ?? 0 > 0)
    }

    // MARK: - Multi-route overrides (F020)

    @Test
    func `Multiple routes can be overlaid simultaneously without clobbering untouched routes`() {
        let library = Self.libraryStub()
        let insuffDuration = DurationProfile(
            onset: DurationRange(min: 2, max: 5),
            comeup: DurationRange(min: 5, max: 10),
            peak: DurationRange(min: 30, max: 60),
            offset: DurationRange(min: 30, max: 45),
            afterglow: nil,
            total: DurationRange(min: 90, max: 120),
        )
        let sublingualDoses = DoseRange(light: 10 ... 20, common: 20 ... 40, strong: 40 ... 70)
        let custom = CustomSubstanceEntry(
            name: "2-MMC",
            defaultRoute: .oral,
            unit: "mg",
            routeOverrides: [
                .oral: RouteOverride(duration: Self.customDuration()),
                .insufflation: RouteOverride(
                    doses: DoseRange(common: 20 ... 40, heavy: 90),
                    duration: insuffDuration,
                ),
                .sublingual: RouteOverride(doses: sublingualDoses),
            ],
        )

        let result = library.applyingOverride(from: custom)
        #expect(result.routes.count == 3)
        #expect(result.sources.contains(CustomSubstanceEntry.userDefinedSource))

        let oral = result.routes.first { $0.route == .oral }
        #expect(oral?.duration?.peak?.midpoint == 75)
        #expect(oral?.doses.common == 50 ... 100, "Oral library doses preserved when only duration is overridden")

        let insufflation = result.routes.first { $0.route == .insufflation }
        #expect(insufflation?.doses.common == 20 ... 40)
        #expect(insufflation?.doses.heavy == 90)
        #expect(insufflation?.duration?.peak?.midpoint == 45)

        let sublingual = result.routes.first { $0.route == .sublingual }
        #expect(sublingual?.doses.common == 20 ... 40)
        #expect(sublingual?.duration == nil)
    }

    @Test
    func `Net-new custom substance asSubstance exposes all routes in routeOverrides`() {
        let custom = CustomSubstanceEntry(
            name: "ZZMultiRoute",
            category: .stimulant,
            defaultRoute: .oral,
            unit: "mg",
            doses: DoseRange(common: 20 ... 40),
            routeOverrides: [
                .oral: RouteOverride(doses: DoseRange(common: 20 ... 40)),
                .sublingual: RouteOverride(unit: "mg", doses: DoseRange(common: 10 ... 20), duration: Self.customDuration()),
            ],
        )

        let substance = custom.asSubstance
        #expect(substance.routes.map(\.route) == [.oral, .sublingual])
        #expect(substance.doseRange(for: .oral)?.common == 20 ... 40)
        #expect(substance.doseRange(for: .sublingual)?.common == 10 ... 20)
        #expect(substance.duration(for: .sublingual)?.peak?.midpoint == 75)
    }

    @Test
    func `Multi-route overrides round-trip through Codable JSON and CustomSubstanceRecord`() throws {
        let original = CustomSubstanceEntry(
            name: "2-MMC",
            defaultRoute: .oral,
            unit: "mg",
            doses: DoseRange(common: 60 ... 100),
            routeOverrides: [
                .oral: RouteOverride(doses: DoseRange(common: 60 ... 100), duration: Self.customDuration()),
                .insufflation: RouteOverride(doses: DoseRange(common: 20 ... 40)),
            ],
        )

        let encoded = try JSONEncoder().encode(original)
        let json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let rawMap = try #require(json["routeOverrides"] as? [String: Any])
        #expect(Set(rawMap.keys) == ["oral", "insufflation"])

        let decoded = try JSONDecoder().decode(CustomSubstanceEntry.self, from: encoded)
        #expect(decoded.routeOverrides == original.routeOverrides)

        let record = CustomSubstanceRecord(original)
        #expect(record.routeOverridesData != nil)
        #expect(record.asEntry.routeOverrides == original.routeOverrides)
    }

    @Test
    func `CustomSubstanceDraft edits multiple routes and clears one route without losing others`() {
        let library = Self.libraryStub()
        let draft = CustomSubstanceDraft(existing: nil, initialName: nil, personalizing: library)
        #expect(draft.visibleRoutes == [.oral, .insufflation])
        #expect(!draft.isRouteCustomized(.oral))
        #expect(!draft.isRouteCustomized(.insufflation))

        // Edit oral duration without touching shipped oral doses.
        draft.selectedRoute = .oral
        draft.activeRoute.duration.hasDuration = true
        draft.activeRoute.duration.peakMin = 60
        draft.activeRoute.duration.peakMax = 90
        #expect(draft.isRouteCustomized(.oral))
        #expect(!draft.isRouteCustomized(.insufflation))

        // Switch to insufflation and edit common range.
        draft.selectedRoute = .insufflation
        draft.activeRoute.doses.commonMin = 20
        draft.activeRoute.doses.commonMax = 45
        #expect(draft.isRouteCustomized(.insufflation))

        // Add a brand-new sublingual route.
        draft.addAndSelectRoute(.sublingual)
        draft.activeRoute.doses.commonMin = 10
        draft.activeRoute.doses.commonMax = 25
        #expect(draft.isRouteCustomized(.sublingual))

        var saved = CustomSubstanceEntry(name: library.name)
        draft.apply(to: &saved)
        #expect(Set(saved.routeOverrides.keys) == [.oral, .insufflation, .sublingual])
        #expect(saved.routeOverrides[.oral]?.doses == nil, "Untouched shipped oral doses stay nil")
        #expect(saved.routeOverrides[.oral]?.duration?.peak?.midpoint == 75)
        #expect(saved.routeOverrides[.insufflation]?.doses?.common == 20 ... 45)
        #expect(saved.routeOverrides[.sublingual]?.doses?.common == 10 ... 25)
        #expect(saved.duration?.peak?.midpoint == 75, "Legacy defaultRoute duration stays synced")

        // Re-open with saved overrides and clear insufflation only.
        let editDraft = CustomSubstanceDraft(existing: saved, initialName: nil, personalizing: library)
        #expect(editDraft.isRouteCustomized(.oral))
        #expect(editDraft.isRouteCustomized(.insufflation))
        #expect(editDraft.isRouteCustomized(.sublingual))
        editDraft.clearOverride(for: .insufflation)
        #expect(!editDraft.isRouteCustomized(.insufflation))

        var resaved = saved
        editDraft.apply(to: &resaved)
        #expect(Set(resaved.routeOverrides.keys) == [.oral, .sublingual])
    }
}
