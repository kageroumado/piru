import SwiftUI

extension Color {
    /// The color as Display P3 components, the form a layout cache stores.
    /// Resolved in a default environment: cached colors are substance tints
    /// and shifts of them, which carry no appearance variants.
    nonisolated func cacheTint() -> P3Color {
        let resolved = resolve(in: EnvironmentValues())
        return Oklch(
            linearRed: Double(resolved.linearRed), green: Double(resolved.linearGreen), blue: Double(resolved.linearBlue),
        ).displayP3
    }
}

nonisolated extension Color {
    /// `0xRRGGBB`, so a color tuned by eye in rocuronium's prototypes is
    /// verbatim the same color here.
    init(jelly hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}
