import Foundation

/// A color as encoded Display P3 components, each `0…1` — the numbers an Apple
/// panel shows and an asset catalog's `display-p3` entry holds. This is the
/// form a substance color is stored in and travels in: the SwiftData row, the
/// Live Activity payload, the watch manifest, widget entries and layout caches.
nonisolated struct P3Color: Hashable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    /// Components are clamped to `0…1` and a non-finite one reads as 0, so a
    /// stored row or an imported backup carrying a value outside the panel's
    /// range never reaches `Color(.displayP3, …)` as written.
    init(red: Double, green: Double, blue: Double) {
        self.red = Self.clamped(red)
        self.green = Self.clamped(green)
        self.blue = Self.clamped(blue)
    }

    /// Shown for a substance no color has been resolved for — a widget
    /// rendering a name the app has yet to mint a row for.
    static let neutral = P3Color(red: 0.62, green: 0.62, blue: 0.65)

    private static func clamped(_ component: Double) -> Double {
        component.isFinite ? min(max(component, 0), 1) : 0
    }
}

/// Encodes as `[r, g, b]` at four decimals: a quarter of the keyed form's
/// bytes, which matters inside ActivityKit's 4 KB content-state budget, and
/// finer than any panel's code values.
nonisolated extension P3Color: Codable {
    private static let precision = 10000.0

    init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        let red = try container.decode(Double.self)
        let green = try container.decode(Double.self)
        let blue = try container.decode(Double.self)
        self.init(red: red, green: green, blue: blue)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.unkeyedContainer()
        for component in [red, green, blue] {
            try container.encode(Self.encoded(component))
        }
    }

    /// The color as its encoding reads back, each component at four decimals: what a value
    /// that must equal its own decoded copy holds.
    var roundedToEncoding: P3Color {
        P3Color(red: Self.encoded(red), green: Self.encoded(green), blue: Self.encoded(blue))
    }

    private static func encoded(_ component: Double) -> Double {
        (component * precision).rounded() / precision
    }
}
