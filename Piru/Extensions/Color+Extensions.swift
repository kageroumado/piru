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
