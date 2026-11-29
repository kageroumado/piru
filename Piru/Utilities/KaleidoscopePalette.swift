import SwiftUI

/// The Kaleidoscope skin's colors, computed from one hue.
///
/// Every other skin's palette is a set of colorsets, seeded in Oklch and gated
/// for contrast when the catalog is built. This skin's colors travel round the
/// hue wheel with its scene, or sit at a hue the person picked, so the same
/// seeding and the same gates run here, on the device, for whatever hue is
/// asked for: the ground, the cards, the accent, the glow and the copy are all
/// one family with the light behind them.
///
/// At ``KaleidoscopeMotion/hueRest`` the seeds are the catalog's own
/// (`design-system/color/build_skin_palettes.py`), which the extensions still
/// read, so a widget shows the skin as it rests.
///
/// The four semantic pairs do not travel. Red is danger at every hue, and the
/// accent steps over red (``accentHue(for:)``) so a warning is never the color
/// of an ordinary button.
nonisolated enum KaleidoscopePalette {
    /// One appearance: light or dark, at standard or increased contrast.
    struct Variant: Hashable, Sendable {
        let dark: Bool
        let highContrast: Bool

        static let all = [
            Variant(dark: false, highContrast: false), Variant(dark: true, highContrast: false),
            Variant(dark: false, highContrast: true), Variant(dark: true, highContrast: true),
        ]
    }

    /// The gated colors for one hue in one appearance.
    struct Tokens: Sendable {
        var background: Oklch
        var card: Oklch
        var input: Oklch
        var stroke: Oklch
        var shadow: Oklch
        var eyebrow: Oklch
        var secondary: Oklch
        var accentText: Oklch
        var accentMark: Oklch
        var onAccent: Oklch
        var titleFill: Oklch
        var titleStroke: Oklch
        var titleShadow: Oklch
        /// The glazed cards' rim, round the card.
        var rim: [Oklch]
    }

    /// WCAG floors: copy, and marks and large type. Increased Contrast asks
    /// for the next grade up.
    static func textFloor(_ variant: Variant) -> Double {
        variant.highContrast ? 7 : 4.5
    }

    static func markFloor(_ variant: Variant) -> Double {
        variant.highContrast ? 4.5 : 3
    }

    /// A role's seed: lightness, chroma, and how far round the wheel from the
    /// scene's hue it sits.
    private struct Seed {
        let l: Double
        let c: Double
        let turn: Double

        func color(_ hue: Double) -> Oklch {
            Oklch(l: l, c: c, h: hue + turn)
        }
    }

    /// How far the accent leads the scene's hue: the far end of the arc of
    /// light and a little beyond, so it is the picture's brightest neighbor.
    static let accentTurn: Double = 70
    /// Danger's hue in this skin's catalog, and how near the accent may come.
    static let dangerHue: Double = 30
    static let dangerClearance: Double = 28

    /// The accent's hue for a scene at `hue`: ``accentTurn`` ahead of it,
    /// except that it never comes within ``dangerClearance`` of red. It waits
    /// at the near edge of that gap and then crosses it in one step.
    static func accentHue(for hue: Double) -> Double {
        let wanted = normalized(hue + accentTurn)
        let off = signedDistance(from: dangerHue, to: wanted)
        guard abs(off) < dangerClearance else { return wanted }
        return normalized(dangerHue + (off < 0 ? -dangerClearance : dangerClearance))
    }

    static func tokens(hue: Double, variant: Variant) -> Tokens {
        let dark = variant.dark
        let accent = accentHue(for: hue)
        let background = (dark ? Seed(l: 0.165, c: 0.050, turn: 25) : Seed(l: 0.960, c: 0.025, turn: 65)).color(hue).fittedToDisplayP3
        let card = (dark ? Seed(l: 0.225, c: 0.060, turn: 25) : Seed(l: 0.990, c: 0.010, turn: 65)).color(hue).fittedToDisplayP3
        let input = (dark ? Seed(l: 0.275, c: 0.065, turn: 25) : Seed(l: 0.935, c: 0.030, turn: 60)).color(hue).fittedToDisplayP3
        let onAccent = (dark ? Seed(l: 0.165, c: 0.050, turn: 25) : Seed(l: 0.990, c: 0.010, turn: 65)).color(hue).fittedToDisplayP3

        let text = textFloor(variant), mark = markFloor(variant)
        func copy(_ seed: Oklch) -> Oklch {
            gated(gated(seed, on: card, floor: text, darken: !dark), on: background, floor: text, darken: !dark)
        }

        let accentSeed = dark ? Oklch(l: 0.830, c: 0.150, h: accent) : Oklch(l: 0.500, c: 0.200, h: accent)
        let markSeed = dark ? Oklch(l: 0.730, c: 0.220, h: accent) : Oklch(l: 0.610, c: 0.240, h: accent)
        let rimTurns: [Double] = [70, 120, 48, 20, 70]
        return Tokens(
            background: background,
            card: card,
            input: input,
            stroke: (dark ? Seed(l: 0.580, c: 0.160, turn: 40) : Seed(l: 0.700, c: 0.110, turn: 50)).color(hue).fittedToDisplayP3,
            shadow: (dark ? Seed(l: 0.700, c: 0.250, turn: 60) : Seed(l: 0.780, c: 0.160, turn: 65)).color(hue).fittedToDisplayP3,
            eyebrow: copy((dark ? Seed(l: 0.830, c: 0.100, turn: 30) : Seed(l: 0.450, c: 0.140, turn: 25)).color(hue)),
            secondary: copy((dark ? Seed(l: 0.780, c: 0.040, turn: 40) : Seed(l: 0.480, c: 0.035, turn: 40)).color(hue)),
            // The accent is copy on a card and the fill under a button's
            // label, so it clears both.
            accentText: gated(copy(accentSeed), on: onAccent, floor: text, darken: !dark),
            accentMark: gated(markSeed, on: card, floor: mark, darken: !dark),
            onAccent: onAccent,
            titleFill: gated((dark ? Seed(l: 0.940, c: 0.070, turn: 65) : Seed(l: 0.320, c: 0.130, turn: 40)).color(hue), on: background, floor: text, darken: !dark),
            titleStroke: (dark ? Seed(l: 0.120, c: 0.030, turn: 25) : Seed(l: 0.200, c: 0.050, turn: 30)).color(hue).fittedToDisplayP3,
            titleShadow: (dark ? Seed(l: 0.150, c: 0.070, turn: 25) : Seed(l: 0.985, c: 0.015, turn: 65)).color(hue).fittedToDisplayP3,
            rim: rimTurns.map { KaleidoscopeLight.color(hue: hue + $0, dark: dark) },
        )
    }

    // MARK: - Contrast

    /// WCAG relative luminance. Read from the color's own linear light, so a
    /// color outside sRGB counts for what it is.
    static func luminance(_ color: Oklch) -> Double {
        let rgb = color.fittedToDisplayP3.extendedLinearRGB
        return 0.2126 * rgb.red + 0.7152 * rgb.green + 0.0722 * rgb.blue
    }

    static func contrast(_ a: Oklch, _ b: Oklch) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// `color` with its lightness moved, darker or lighter, until it clears
    /// `floor` against `ground`: the catalog builder's gate.
    static func gated(_ color: Oklch, on ground: Oklch, floor: Double, darken: Bool) -> Oklch {
        var candidate = color.fittedToDisplayP3
        var lightness = color.l
        for _ in 0 ..< 200 {
            if contrast(candidate, ground) >= floor { break }
            lightness += darken ? -0.005 : 0.005
            guard lightness > 0, lightness < 1 else { break }
            candidate = Oklch(l: lightness, c: color.c, h: color.h).fittedToDisplayP3
        }
        return candidate
    }

    // MARK: - Hue arithmetic

    private static func normalized(_ degrees: Double) -> Double {
        let wrapped = degrees.truncatingRemainder(dividingBy: 360)
        return wrapped < 0 ? wrapped + 360 : wrapped
    }

    /// Degrees from `a` round to `b` the short way, `-180 ..< 180`.
    private static func signedDistance(from a: Double, to b: Double) -> Double {
        normalized(b - a + 180) - 180
    }
}

// MARK: - As a palette

extension KaleidoscopePalette {
    /// The palette and the cards' rim at `hue`, as colors that answer to the
    /// appearance they are drawn in.
    static func look(hue: Double) -> SkinKaleidoscopeLook {
        var byVariant: [Variant: Tokens] = [:]
        for variant in Variant.all {
            byVariant[variant] = tokens(hue: hue, variant: variant)
        }
        func color(_ role: KeyPath<Tokens, Oklch>) -> Color {
            adaptive(byVariant.mapValues { $0[keyPath: role].displayP3 })
        }
        let resting = SkinPalette.kaleidoscope
        let palette = SkinPalette(
            accent: color(\.accentText), accentMark: color(\.accentMark), onAccent: color(\.onAccent),
            secondaryLabel: color(\.secondary),
            background: color(\.background), cardBackground: color(\.card), inputBackground: color(\.input),
            eyebrow: color(\.eyebrow), stroke: color(\.stroke), shadow: color(\.shadow),
            titleFill: color(\.titleFill), titleStroke: color(\.titleStroke), titleShadow: color(\.titleShadow),
            danger: resting.danger, caution: resting.caution, success: resting.success, info: resting.info,
        )
        let rim = (0 ..< 5).map { index in
            adaptive(byVariant.mapValues { $0.rim[index].displayP3 })
        }
        return SkinKaleidoscopeLook(palette: palette, rim: rim)
    }

    /// One color for the four appearances. A provider and not a colorset
    /// because the components are computed; it answers to contrast as well as
    /// to light and dark, which a provider that read the style alone would
    /// not.
    ///
    /// Nonisolated, and so are its closures: SwiftUI resolves a color on its
    /// render thread while it animates, and a provider that belonged to the
    /// main actor would trap there.
    private nonisolated static func adaptive(_ components: [Variant: P3Color]) -> Color {
        let pick: @Sendable (_ dark: Bool, _ highContrast: Bool) -> P3Color = { dark, highContrast in
            components[Variant(dark: dark, highContrast: highContrast)] ?? .neutral
        }
        #if canImport(UIKit)
            return Color(uiColor: UIColor { traits in
                let p3 = pick(traits.userInterfaceStyle == .dark, traits.accessibilityContrast == .high)
                return UIColor(displayP3Red: p3.red, green: p3.green, blue: p3.blue, alpha: 1)
            })
        #else
            return Color(nsColor: NSColor(name: nil) { appearance in
                let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
                let dark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
                let high = match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
                let p3 = pick(dark, high)
                return NSColor(displayP3Red: p3.red, green: p3.green, blue: p3.blue, alpha: 1)
            })
        #endif
    }
}
