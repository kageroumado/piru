import SwiftUI
import Testing
#if canImport(UIKit)
    import UIKit
#endif
@testable import Piru

/// Build-enforced contrast floors for the app's semantic and encoding colors.
///
/// Safety net for the color system.
/// Deliberately **pure computation** — it
/// resolves colors against a trait collection and does arithmetic, never
/// renders a view — so it is fast and cannot flake.
///
/// ## What this suite is and is not
///
/// It gates what is **already fixed** and pins what is **known broken** at its
/// measured value, so outstanding work can only improve. It does *not* assert
/// the migration's end state — a safety net that fails on scheduled future work
/// is noise, and noise gets disabled.
///
/// Every known-gap expectation is two-sided: it fails if the value regresses,
/// **and** it fails once the value clears its gate, prompting whoever fixed it
/// to promote the check. Gaps cannot rot silently in either direction.
///
/// ## Why these surface constants
///
/// The light card is **`#f5f5f5`**, not white: the card fill is
/// `.ultraThinMaterial` (`Theme.ThemedBackground`), and material blends what is
/// behind it, so its rendered color cannot be derived from source. `#f5f5f5` is
/// **measured from 43 screenshots** across every screen (`sampled.json`).
/// Testing against `#FFFFFF` is optimistic and lets real failures through —
/// that mistake put a wrong number in the audit's own findings once already.
@MainActor
@Suite("Color contrast")
struct ColorContrastTests {
    /// Measured `.ultraThinMaterial` card fill, light mode.
    static let cardLight = RGB(hex: "F5F5F5")
    /// `Theme.cardBackground` dark mode (its hardcoded `0.067`).
    static let cardDark = RGB(hex: "111111")

    /// WCAG AA, normal-size text.
    static let textGate = 4.5
    /// The alpha `ROAPill` uses for its capsule fill behind the route label.
    static let roaFillAlpha = 0.10

    // MARK: - Route tints (light) — FIXED, gated

    /// Both appearances. Retuning hue can't fix a self-tinted pill: at a 0.16
    /// fill alpha a color on a tint of itself tops out around 4.5:1 whatever its
    /// lightness. Hence the 0.10 fill, and a gated `text` variant for the label
    /// separate from the `accent` fill.
    @Test
    func `Every route pill is legible as ~11pt text on its own fill`() {
        for route in RouteOfAdministration.allCases {
            for style in [InterfaceStyle.light, .dark] {
                let surface = style == .light ? Self.cardLight : Self.cardDark
                let text = RGB(route.tintTextColor, style: style)
                let accent = RGB(route.tintColor, style: style)
                let fill = accent.composited(alpha: Self.roaFillAlpha, over: surface)
                #expect(
                    text.contrastRatio(against: fill) >= Self.textGate,
                    """
                    Route \(route.rawValue) \(style == .light ? "light" : "dark") label \(text.hex) is \
                    \(text.contrastRatio(against: fill).to2dp):1 on its own \
                    \(Int(Self.roaFillAlpha * 100))% fill — below \(Self.textGate). Regenerate the \
                    `route` scale with design-system/color/build_l2_scales.py rather than hand-tuning.
                    """,
                )
                #expect(
                    accent.contrastRatio(against: surface) >= 3.0,
                    "Route \(route.rawValue) \(style == .light ? "light" : "dark") mark \(accent.hex) is below the 3:1 non-text floor",
                )
            }
        }
    }

    // MARK: - Semantic label colours — FIXED, gated

    @Test
    func `The caution tiers that carry a darkened text variant are legible`() {
        // `InteractionSeverity.labelColor` and `DoseLevel.labelColor` swap in a
        // darkened amber for `.caution` / `.common`. Raw `.color` / `.swiftUIColor`
        // are *fill* values and measure 1.39:1 as text — reaching for those at a
        // text call site is the exact bug this catches.
        // All three severities now — `.unsafe` graduated once the ladder got
        // its own L2 scale rather than being squeezed into the four-level
        // semantic set.
        for severity in InteractionSeverity.allCases {
            for style in [InterfaceStyle.light, .dark] {
                let surface = style == .light ? Self.cardLight : Self.cardDark
                let resolved = RGB(severity.labelColor, style: style)
                #expect(
                    resolved.contrastRatio(against: surface) >= Self.textGate,
                    "InteractionSeverity.\(severity) labelColor \(resolved.hex) regressed to a fill value",
                )
            }
        }

        let level = RGB(DoseLevel.common.labelColor, style: .light)
        #expect(
            level.contrastRatio(against: Self.cardLight) >= Self.textGate,
            "DoseLevel.common labelColor \(level.hex) regressed to a fill value",
        )
    }

    // MARK: - Generated P3 catalog tokens

    /// The `semantic/*` colorsets resolve **and** clear their gates at the
    /// precision they actually ship at.
    ///
    /// Resolution matters most: `Color("some/missing/name")` does
    /// not throw — it silently yields a fallback — so a typo in a namespace
    /// path or a missing `provides-namespace` marker would go unnoticed until
    /// someone saw the wrong color on screen. Asserting a real, non-fallback
    /// value catches that at build time.
    ///
    /// Values are Display-P3 and mostly outside the sRGB gamut, which is why
    /// `RGB.linear` is sign-preserving — see its note.
    @Test
    func `Generated semantic tokens resolve from the catalog and clear their gates`() {
        // Xcode's own asset-symbol extensions, not a hand-written accessor file:
        // these are compile-time checked, so a renamed or missing colorset is a
        // build error rather than a silent runtime fallback.
        let tokens: [(String, Color, Color)] = [
            ("danger", .Semantic.Danger.text, .Semantic.Danger.accent),
            ("caution", .Semantic.Caution.text, .Semantic.Caution.accent),
            ("success", .Semantic.Success.text, .Semantic.Success.accent),
            ("info", .Semantic.Info.text, .Semantic.Info.accent),
        ]
        for (name, textColor, accentColor) in tokens {
            // Proof the *appearance-aware* lookup works: a failed lookup yields
            // one flat fallback for every appearance, so light and dark would be
            // identical. Every token's text value genuinely differs across modes.
            //
            // Deliberately not comparing text against accent — in dark mode
            // `caution` and `success` legitimately resolve to the *same* value,
            // because against near-black the max-chroma color clearing the 3:1
            // accent gate also clears the 4.5:1 text gate, so both converge.
            #expect(
                RGB(textColor, style: .light).oklabDistance(to: RGB(textColor, style: .dark)) > 0.01,
                "semantic/\(name)/text resolved identically in light and dark — the catalog lookup probably failed",
            )

            for style in [InterfaceStyle.light, .dark] {
                let surface = style == .light ? Self.cardLight : Self.cardDark
                let text = RGB(textColor, style: style)
                let accent = RGB(accentColor, style: style)
                let fill = accent.composited(alpha: 0.10, over: surface)
                #expect(
                    text.contrastRatio(against: fill) >= Self.textGate,
                    "semantic/\(name)/text \(text.hex) is \(text.contrastRatio(against: fill).to2dp):1 on its own fill (\(style == .light ? "light" : "dark"))",
                )
                #expect(
                    text.contrastRatio(against: surface) >= Self.textGate,
                    "semantic/\(name)/text \(text.hex) is \(text.contrastRatio(against: surface).to2dp):1 on the card",
                )
                #expect(
                    accent.contrastRatio(against: surface) >= 3.0,
                    "semantic/\(name)/accent \(accent.hex) is \(accent.contrastRatio(against: surface).to2dp):1 on the card",
                )
            }
        }
    }

    // MARK: - L2 encoding scales

    /// The experience-phase scale, gated like the semantic tokens.
    ///
    /// It renders its color as `.caption` text on a capsule filled with that
    /// same color at 18% (`DosePhaseProgressBar`), which is the self-tint
    /// pattern.
    ///
    /// Keep exactly one ramp: two copies with unrelated values make "peak" flip
    /// from orange to green between editing a dose and reading it.
    @Test
    func `Experience-phase scale is legible as text and visible as a mark`() {
        let phases: [(String, Color, Color)] = [
            ("onset", .Phase.Onset.text, .Phase.Onset.accent),
            ("comeup", .Phase.Comeup.text, .Phase.Comeup.accent),
            ("peak", .Phase.Peak.text, .Phase.Peak.accent),
            ("offset", .Phase.Offset.text, .Phase.Offset.accent),
            ("afterglow", .Phase.Afterglow.text, .Phase.Afterglow.accent),
        ]
        for (name, textColor, accentColor) in phases {
            for style in [InterfaceStyle.light, .dark] {
                let surface = style == .light ? Self.cardLight : Self.cardDark
                let text = RGB(textColor, style: style)
                let accent = RGB(accentColor, style: style)
                let fill = accent.composited(alpha: 0.10, over: surface)
                #expect(
                    text.contrastRatio(against: fill) >= Self.textGate,
                    "phase/\(name)/text \(text.hex) is \(text.contrastRatio(against: fill).to2dp):1 on its own fill",
                )
                #expect(
                    text.contrastRatio(against: surface) >= Self.textGate,
                    "phase/\(name)/text \(text.hex) is \(text.contrastRatio(against: surface).to2dp):1 on the card",
                )
                #expect(
                    accent.contrastRatio(against: surface) >= 3.0,
                    "phase/\(name)/accent \(accent.hex) is \(accent.contrastRatio(against: surface).to2dp):1 on the card",
                )
            }
        }
    }

    /// Dose tiers and evidence grades, gated across every step.
    ///
    /// Every step has its own text variant. Never patch one tier over a fill
    /// value: a legible-yellow patch on `common` left `strong` and `heavy`
    /// failing as text at 2.04:1 and 3.23:1.
    @Test
    func `Dose and confidence scales are legible at every step`() {
        for style in [InterfaceStyle.light, .dark] {
            let surface = style == .light ? Self.cardLight : Self.cardDark
            for level in DoseLevel.allCases {
                let text = RGB(level.labelColor, style: style)
                let accent = RGB(level.swiftUIColor, style: style)
                #expect(
                    text.contrastRatio(against: accent.composited(alpha: 0.10, over: surface)) >= Self.textGate,
                    "DoseLevel.\(level) label \(text.hex) is below the gate on its own fill",
                )
                #expect(
                    accent.contrastRatio(against: surface) >= 3.0,
                    "DoseLevel.\(level) mark \(accent.hex) is below the 3:1 non-text floor",
                )
            }
        }
    }

    // MARK: - Increase Contrast

    /// The Any+HC / Dark+HC slots actually resolve and are actually stronger.
    ///
    /// The app had **no** response to Increase Contrast before the catalog
    /// migration, and could not have had one: `UIColor { traits }` closures
    /// branch on `userInterfaceStyle` alone and cannot express a contrast axis.
    /// These slots are the point of the whole migration, so this asserts both
    /// that they exist (a missing slot silently falls back to its non-HC
    /// sibling, which would look like success) and that they clear AAA.
    @Test
    func `High-contrast variants resolve and exceed the normal gates`() {
        let tokens: [(String, Color, Color)] = [
            ("severity/dangerous", .Severity.Dangerous.text, .Severity.Dangerous.accent),
            ("severity/caution", .Severity.Caution.text, .Severity.Caution.accent),
            ("dose/heavy", .Dose.Heavy.text, .Dose.Heavy.accent),
            ("phase/peak", .Phase.Peak.text, .Phase.Peak.accent),
            ("route/oral", .Route.Oral.text, .Route.Oral.accent),
        ]
        for (name, textColor, accentColor) in tokens {
            for style in [InterfaceStyle.light, .dark] {
                let surface = style == .light ? Self.cardLight : Self.cardDark
                let normal = RGB(textColor, style: style)
                let boosted = RGB(textColor, style: style, contrast: .high)
                #expect(
                    boosted.hex != normal.hex,
                    "\(name)/text has no high-contrast variant — it fell back to its normal value",
                )
                #expect(
                    boosted.contrastRatio(against: surface) >= 7.0,
                    "\(name)/text high-contrast \(boosted.hex) is \(boosted.contrastRatio(against: surface).to2dp):1, below AAA",
                )
                let boostedAccent = RGB(accentColor, style: style, contrast: .high)
                #expect(
                    boostedAccent.contrastRatio(against: surface) >= 4.5,
                    "\(name)/accent high-contrast \(boostedAccent.hex) is below the boosted mark floor",
                )
            }
        }
    }

    // MARK: - Skins

    /// Every skin's tokens clear the same floors as the default's, on that
    /// skin's own card. The default skin's light card is the measured material
    /// color; an edged skin's card is solid, so it resolves from the token.
    private static func card(for skin: Skin, style: InterfaceStyle) -> RGB {
        switch skin {
        case .piru: style == .light ? cardLight : cardDark
        default: RGB(skin.cardBackground, style: style)
        }
    }

    @Test
    func `Every skin's text tokens are legible on its card`() {
        for skin in Skin.allCases {
            for style in [InterfaceStyle.light, .dark] {
                let surface = Self.card(for: skin, style: style)
                let mode = style == .light ? "light" : "dark"
                let texts: [(String, Color)] = [
                    ("secondaryLabel", skin.secondaryLabel),
                    ("eyebrow", skin.eyebrow),
                    ("accent", skin.accent),
                ] + SemanticRole.allCases.map { ("\($0) text", skin.semantic($0, .text)) }
                for (name, color) in texts {
                    let resolved = RGB(color, style: style)
                    let ratio = resolved.contrastRatio(against: surface)
                    #expect(ratio >= Self.textGate, "\(skin.rawValue) \(name) \(resolved.hex) is \(ratio.to2dp):1 on its \(mode) card")
                }
            }
        }
    }

    /// Timeline hour labels, gutter marks and section eyebrows sit on the page
    /// background, not on a card — so text tokens are gated there as well.
    @Test
    func `Every skin's text tokens are legible on its page background`() {
        for skin in Skin.allCases {
            for style in [InterfaceStyle.light, .dark] {
                let surface = RGB(skin.background, style: style)
                let mode = style == .light ? "light" : "dark"
                let texts: [(String, Color)] = [
                    ("secondaryLabel", skin.secondaryLabel), ("eyebrow", skin.eyebrow), ("accent", skin.accent),
                ] + SemanticRole.allCases.map { ("\($0) text", skin.semantic($0, .text)) }
                for (name, color) in texts {
                    let resolved = RGB(color, style: style)
                    let ratio = resolved.contrastRatio(against: surface)
                    #expect(ratio >= Self.textGate, "\(skin.rawValue) \(name) \(resolved.hex) is \(ratio.to2dp):1 on its \(mode) background")
                }
            }
        }
    }

    @Test
    func `Every skin's marks clear the non-text floor on its card`() {
        for skin in Skin.allCases {
            for style in [InterfaceStyle.light, .dark] {
                let surface = Self.card(for: skin, style: style)
                let mode = style == .light ? "light" : "dark"
                var marks: [(String, Color)] = SemanticRole.allCases.map { ("\($0) accent", skin.semantic($0, .accent)) }
                if skin != .piru { marks.append(("accentMark", skin.accentMark)) }
                for (name, color) in marks {
                    let resolved = RGB(color, style: style)
                    let ratio = resolved.contrastRatio(against: surface)
                    #expect(ratio >= 3.0, "\(skin.rawValue) \(name) \(resolved.hex) is \(ratio.to2dp):1 on its \(mode) card")
                }
            }
        }
    }

    /// A gilded button's label sits on the foil, which runs from `mid` to
    /// `shine` across its face and dips to `deep` only near the foot. The ink
    /// is gated as text on `mid`, and as a mark even on `deep`.
    @Test
    func `A gilded button's ink is legible on its foil`() {
        for skin in Skin.allCases {
            guard let gilding = skin.gilding else { continue }
            for style in [InterfaceStyle.light, .dark] {
                let ink = RGB(gilding.ink, style: style)
                for (stop, color, floor) in [("mid", gilding.mid, Self.textGate), ("deep", gilding.deep, 3.0)] {
                    let ratio = ink.contrastRatio(against: RGB(color, style: style))
                    #expect(ratio >= floor, "\(skin.rawValue) gilt ink \(ink.hex) is \(ratio.to2dp):1 on \(stop)")
                }
            }
        }
    }

    // MARK: - Default accent Increase Contrast

    /// The default skin's `accent/text` clears AA in normal mode (gated across
    /// every skin above) and reaches AAA in light Increase Contrast. In dark
    /// Increase Contrast the pink lifts to stay legible as text on `#111`
    /// (5.75:1), and `accent/on` switches from white to dark ink (6.40:1) so
    /// small text on pink clears WCAG AA as well.
    @Test
    func `Default accent under Increase Contrast clears the text gate`() {
        let lightNormal = RGB(Skin.piru.accent, style: .light)
        let lightOnNormal = RGB(Skin.piru.onAccent, style: .light)
        #expect(
            lightOnNormal.contrastRatio(against: lightNormal) >= Self.textGate,
            "onAccent \(lightOnNormal.hex) on light accent \(lightNormal.hex) is \(lightOnNormal.contrastRatio(against: lightNormal).to2dp):1",
        )

        let light = RGB(Skin.piru.accent, style: .light, contrast: .high)
        let lightOnHC = RGB(Skin.piru.onAccent, style: .light, contrast: .high)
        #expect(light.hex != lightNormal.hex, "accent/text has no Any+HC slot")
        #expect(light.contrastRatio(against: Self.cardLight) >= 7.0, "HC accent \(light.hex) on the light card")
        #expect(
            lightOnHC.contrastRatio(against: light) >= 7.0,
            "onAccent \(lightOnHC.hex) on light HC accent \(light.hex) is \(lightOnHC.contrastRatio(against: light).to2dp):1",
        )

        let darkNormal = RGB(Skin.piru.accent, style: .dark)
        let darkOnNormal = RGB(Skin.piru.onAccent, style: .dark)
        let dark = RGB(Skin.piru.accent, style: .dark, contrast: .high)
        let darkOnHC = RGB(Skin.piru.onAccent, style: .dark, contrast: .high)
        #expect(dark.hex != darkNormal.hex, "accent/text has no Dark+HC slot")
        #expect(darkOnHC.hex != darkOnNormal.hex, "accent/on has no Dark+HC slot — fell back to white")
        #expect(dark.contrastRatio(against: Self.cardDark) >= Self.textGate, "HC accent \(dark.hex) on the dark card")
        #expect(
            darkOnHC.contrastRatio(against: dark) >= Self.textGate,
            "Dark HC onAccent \(darkOnHC.hex) on accent \(dark.hex) is \(darkOnHC.contrastRatio(against: dark).to2dp):1, below \(Self.textGate)",
        )
    }

    /// Kumo's light-mode sky gradient sits directly behind text outside cards
    /// (headers, timeline hour labels, eyebrows). Every sky stop and every
    /// blended hour across the 24-hour clock must clear WCAG AA against every
    /// Kumo light text token.
    @Test
    func `Kumo light sky clears the text gate at every hour`() throws {
        guard case let .sky(sky) = Skin.kumo.decorations?.scene else {
            Issue.record("Kumo scene is no longer .sky")
            return
        }
        let texts: [(String, RGB)] = [
            ("secondaryLabel", RGB(Skin.kumo.secondaryLabel, style: .light)),
            ("eyebrow", RGB(Skin.kumo.eyebrow, style: .light)),
            ("accent", RGB(Skin.kumo.accent, style: .light)),
        ] + SemanticRole.allCases.map { ("\($0) text", RGB(Skin.kumo.semantic($0, .text), style: .light)) }

        let stops: [(String, Color)] = [
            ("day1", sky.day.0), ("day2", sky.day.1),
            ("sunset1", sky.sunset.0), ("sunset2", sky.sunset.1),
            ("night1", sky.night.0), ("night2", sky.night.1),
        ]
        for (stopName, stopColor) in stops {
            let bg = RGB(stopColor, style: .light)
            for (textName, fg) in texts {
                let ratio = fg.contrastRatio(against: bg)
                #expect(
                    ratio >= Self.textGate,
                    "Kumo light \(textName) \(fg.hex) is \(ratio.to2dp):1 on \(stopName) \(bg.hex)",
                )
            }
        }

        // Sweep every 30 minutes across the 24-hour clock using the same blend
        // as `SceneRenderer.drawSky`.
        for step in 0 ..< 48 {
            let hour = Double(step) * 0.5
            let dawn = max(0, min(1, (hour - 5) / 2))
            let dusk = max(0, min(1, (hour - 17) / 3))
            let dayness: Double = if hour < 5 { 0 } else if hour < 7 { dawn } else if hour < 17 { 1 } else if hour < 20 { 1 - dusk } else { 0 }
            let sunset: Double = if hour >= 5 && hour < 7 { sin(dawn * .pi) } else if hour >= 17 && hour < 20 { sin(dusk * .pi) } else { 0 }
            let top = RGB(sky.night.0.mix(with: sky.day.0, by: dayness).mix(with: sky.sunset.0, by: sunset * 0.7), style: .light)
            let bottom = RGB(sky.night.1.mix(with: sky.day.1, by: dayness).mix(with: sky.sunset.1, by: sunset * 0.7), style: .light)
            for (edge, bg) in [("top", top), ("bottom", bottom)] {
                for (textName, fg) in texts {
                    let ratio = fg.contrastRatio(against: bg)
                    #expect(
                        ratio >= Self.textGate,
                        "Kumo light \(textName) \(fg.hex) at \(hour)h (\(edge)) is \(ratio.to2dp):1 on \(bg.hex)",
                    )
                }
            }
        }
    }

    /// `text/secondary` under Increase Contrast reaches AAA on both cards. It is
    /// also what placeholders and `Theme.tertiaryLabel` switch to under the
    /// setting, so this is their floor too.
    @Test
    func `Secondary label under Increase Contrast reaches AAA`() {
        for style in [InterfaceStyle.light, .dark] {
            let surface = style == .light ? Self.cardLight : Self.cardDark
            let boosted = RGB(Theme.secondaryLabel, style: style, contrast: .high)
            #expect(boosted.hex != RGB(Theme.secondaryLabel, style: style).hex, "text/secondary has no HC slot")
            #expect(boosted.contrastRatio(against: surface) >= 7.0, "HC secondary \(boosted.hex) is \(boosted.contrastRatio(against: surface).to2dp):1")
        }
    }

    /// `Theme.secondaryLabel` — graduated from known gap to real gate in
    /// migration phase 3.
    ///
    /// It measured **3.89:1** on the real card in light mode, a WCAG AA failure
    /// across ~566 call sites. The original audit reported 4.25 and thought it
    /// passed, because it computed against pure white — the exact mistake this
    /// suite's surface constants exist to prevent.
    ///
    /// Now `#6E6E73` light (4.65:1) and the system's `#BCBCC4` dark (9.97:1),
    /// resolved from `text/secondary` in the catalog.
    @Test
    func `Theme.secondaryLabel is legible in both appearances`() {
        for style in [InterfaceStyle.light, .dark] {
            let surface = style == .light ? Self.cardLight : Self.cardDark
            let resolved = RGB(Theme.secondaryLabel, style: style)
            let ratio = resolved.contrastRatio(against: surface)
            #expect(
                ratio >= Self.textGate,
                "Theme.secondaryLabel \(resolved.hex) is \(ratio.to2dp):1 on the \(style == .light ? "light" : "dark") card",
            )
        }
    }

    /// Route tints must stay as mutually distinct as they are today.
    ///
    /// The floor is the **observed** minimum, not an aspiration: 11 nominal
    /// categories share one hue wheel at a fixed lightness, so some crowding is
    /// unavoidable, and the two closest pairs are deliberate siblings —
    /// intravenous/intramuscular (0.041) and sublingual/buccal (0.048), the
    /// latter documented as siblings in `RouteOfAdministration` itself.
    /// 8 of 55 pairs sit below 0.10; median separation is 0.190.
    @Test
    func `Route tints stay at least as distinguishable as they are today`() {
        let all = RouteOfAdministration.allCases
        for outer in all.indices {
            for inner in all.indices where inner > outer {
                let a = RGB(all[outer].tintColor, style: .light)
                let b = RGB(all[inner].tintColor, style: .light)
                #expect(
                    a.oklabDistance(to: b) >= 0.040,
                    "Routes \(all[outer].rawValue) and \(all[inner].rawValue) became less distinguishable",
                )
            }
        }
    }
}

private extension Double {
    var to2dp: String {
        String(format: "%.2f", self)
    }
}

// MARK: - Minimal colour maths

/// The appearance a color is resolved for, on either platform.
enum InterfaceStyle {
    case light
    case dark
}

/// Whether Increase Contrast is on.
enum InterfaceContrast {
    case normal
    case high
}

/// A resolved sRGB color plus the operations the contrast gates need.
///
/// Mirrors `design-system/color/colorimetry.py`, the reference
/// implementation, which carries the self-tests against published WCAG and
/// Oklab values.
struct RGB {
    let r: Double, g: Double, b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        r = Double((value >> 16) & 0xFF) / 255
        g = Double((value >> 8) & 0xFF) / 255
        b = Double(value & 0xFF) / 255
    }

    /// Resolves a (possibly dynamic) SwiftUI color for one interface style.
    init(_ color: Color, style: InterfaceStyle, contrast: InterfaceContrast = .normal) {
        #if canImport(UIKit)
            let traits = UITraitCollection { mutable in
                mutable.userInterfaceStyle = style == .light ? .light : .dark
                mutable.accessibilityContrast = contrast == .high ? .high : .normal
            }
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            UIColor(color).resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            r = Double(red); g = Double(green); b = Double(blue)
        #else
            var environment = EnvironmentValues()
            environment.colorScheme = style == .light ? .light : .dark
            environment._colorSchemeContrast = contrast == .high ? .increased : .standard
            let resolved = color.resolve(in: environment)
            r = Double(resolved.red); g = Double(resolved.green); b = Double(resolved.blue)
        #endif
    }

    var hex: String {
        let clamp = { (value: Double) in Int((min(1, max(0, value)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", clamp(r), clamp(g), clamp(b))
    }

    /// Encoded -> linear light, **sign-preserving**.
    ///
    /// `UIColor.getRed` reports *extended* sRGB for a Display-P3 asset: same
    /// primaries, but components outside `[0, 1]` to reach the wider gamut. A
    /// naive `pow` on a negative component returns NaN and silently poisons
    /// every ratio downstream. Mirroring the magnitude and restoring the sign
    /// keeps luminance correct for both plain and wide-gamut colors, because
    /// extended sRGB shares sRGB's primaries — the luminance coefficients still
    /// apply.
    private static func linear(_ channel: Double) -> Double {
        let sign: Double = channel < 0 ? -1 : 1
        let magnitude = abs(channel)
        return sign * (magnitude <= 0.04045 ? magnitude / 12.92 : pow((magnitude + 0.055) / 1.055, 2.4))
    }

    private static func encode(_ channel: Double) -> Double {
        let sign: Double = channel < 0 ? -1 : 1
        let magnitude = abs(channel)
        return sign * (magnitude <= 0.0031308 ? magnitude * 12.92 : 1.055 * pow(magnitude, 1 / 2.4) - 0.055)
    }

    var relativeLuminance: Double {
        0.2126 * Self.linear(r) + 0.7152 * Self.linear(g) + 0.0722 * Self.linear(b)
    }

    func contrastRatio(against other: RGB) -> Double {
        let a = relativeLuminance, b = other.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// `self.opacity(alpha)` over `background`. Blends in **linear** light,
    /// which is what the GPU does — blending encoded values instead skews
    /// midtones and would make every ratio here slightly wrong.
    func composited(alpha: Double, over background: RGB) -> RGB {
        func blend(_ top: Double, _ bottom: Double) -> Double {
            Self.encode(Self.linear(top) * alpha + Self.linear(bottom) * (1 - alpha))
        }
        return RGB(r: blend(r, background.r), g: blend(g, background.g), b: blend(b, background.b))
    }

    /// Perceptual distance in Oklab — the right space for "do these read as
    /// different colors", which sRGB euclidean distance answers badly.
    func oklabDistance(to other: RGB) -> Double {
        let a = oklab, b = other.oklab
        return sqrt(pow(a.0 - b.0, 2) + pow(a.1 - b.1, 2) + pow(a.2 - b.2, 2))
    }

    private var oklab: (Double, Double, Double) {
        let lr = Self.linear(r), lg = Self.linear(g), lb = Self.linear(b)
        let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        return (
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
        )
    }
}
