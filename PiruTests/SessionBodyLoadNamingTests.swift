import Foundation
import SwiftUI
import Testing
@testable import Piru

/// The body-load card must call a substance what the dose rows above it call it.
/// A label from the canonical name alone turns a dose logged as 美金刚 (a Chinese
/// alias in the catalog) or Concerta into "Memantine" / "Methylphenidate"
/// underneath, one screen naming one substance two ways.
@Suite("Session body load naming")
@MainActor
struct SessionBodyLoadNamingTests {
    private func entry(
        _ substance: String,
        productName: String? = nil,
        amount: Double = 10,
        minutesAgo: Double = 30,
    ) -> DoseEntry {
        DoseEntry(
            substance: substance, amount: amount, unit: "mg", route: .oral,
            productName: productName,
            timestamp: Date().addingTimeInterval(-minutesAgo * 60),
        )
    }

    private func names(_ entries: [DoseEntry]) -> [String] {
        let model = SessionBodyLoadModel.make(entries: entries, colorMap: [:])
        return model.active.map(\.displayName) + model.cleared.map(\.displayName)
    }

    @Test
    func `A dose logged under an alias keeps that name in the body-load card`() {
        // The zh-Hans report: the dose row said 美金刚, this card said "Memantine".
        #expect(names([entry("Memantine", productName: "美金刚")]).contains("美金刚"))
    }

    @Test
    func `A brand-logged dose keeps its brand`() {
        #expect(names([entry("Methylphenidate", productName: "Concerta")]).contains("Concerta"))
    }

    @Test
    func `A dose logged under the canonical name is unchanged`() {
        #expect(names([entry("Memantine")]).contains("Memantine"))
    }

    @Test
    func `A group mixing products falls back to the canonical name`() {
        // One brand can't title a total that isn't all that brand.
        let resolved = names([
            entry("Methylphenidate", productName: "Concerta"),
            entry("Methylphenidate", productName: "Ritalin"),
        ])
        #expect(resolved.contains("Methylphenidate"))
        #expect(!resolved.contains("Concerta"))
        #expect(!resolved.contains("Ritalin"))
    }

    @Test
    func `A group where only some doses name a product falls back too`() {
        let resolved = names([
            entry("Methylphenidate", productName: "Concerta"),
            entry("Methylphenidate"),
        ])
        #expect(resolved.contains("Methylphenidate"))
        #expect(!resolved.contains("Concerta"))
    }

    @Test
    func `Doses that agree on one product keep it across a redose`() {
        let resolved = names([
            entry("Memantine", productName: "美金刚", minutesAgo: 90),
            entry("Memantine", productName: "美金刚", minutesAgo: 30),
        ])
        #expect(resolved.contains("美金刚"))
    }

    @Test
    func `Future-dated doses are excluded from Total in Your Body count and denominator until start time`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let taken = DoseEntry(
            substance: "Methylphenidate",
            amount: 10,
            unit: "mg",
            route: .oral,
            timestamp: now.addingTimeInterval(-20 * 60),
        )
        let planned = DoseEntry(
            substance: "Methylphenidate",
            amount: 10,
            unit: "mg",
            route: .oral,
            timestamp: now.addingTimeInterval(3 * 3_600),
        )
        let futureOnly = DoseEntry(
            substance: "Caffeine",
            amount: 100,
            unit: "mg",
            route: .oral,
            timestamp: now.addingTimeInterval(2 * 3_600),
        )

        let model = SessionBodyLoadModel.make(entries: [taken, planned, futureOnly], colorMap: [:], now: now)
        let mph = try #require(model.active.first { $0.active.name == "Methylphenidate" })
        #expect(mph.count == 1)
        #expect(mph.sessionTotal == 10)
        #expect(mph.remaining > 0 && mph.remaining <= 10)
        #expect(!model.active.contains { $0.active.name == "Caffeine" })
        #expect(!model.cleared.contains { $0.displayName == "Caffeine" })

        // Once the clock advances past the planned dose's timestamp, both doses count.
        let later = now.addingTimeInterval(3.5 * 3_600)
        let laterModel = SessionBodyLoadModel.make(entries: [taken, planned], colorMap: [:], now: later)
        let laterMph = try #require(laterModel.active.first { $0.active.name == "Methylphenidate" })
        #expect(laterMph.count == 2)
        #expect(laterMph.sessionTotal == 20)
    }
}
