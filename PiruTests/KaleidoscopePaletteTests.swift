import Foundation
import SwiftUI
import Testing
@testable import Piru

/// The Kaleidoscope's colors are computed for whatever hue the scene is at,
/// so the catalog builder's contrast gates cannot vouch for them. These run
/// the same gates over the whole wheel, in every appearance.
@Suite("Kaleidoscope palette")
struct KaleidoscopePaletteTests {
    private static let hues = Array(stride(from: 0.0, to: 360, by: 2))

    @Test(arguments: KaleidoscopePalette.Variant.all)
    func `Copy clears its floor on the card and on the page at every hue`(variant: KaleidoscopePalette.Variant) {
        let floor = KaleidoscopePalette.textFloor(variant) - 0.01
        for hue in Self.hues {
            let tokens = KaleidoscopePalette.tokens(hue: hue, variant: variant)
            for copy in [tokens.accentText, tokens.eyebrow, tokens.secondary] {
                #expect(KaleidoscopePalette.contrast(copy, tokens.card) >= floor, "hue \(hue)")
                #expect(KaleidoscopePalette.contrast(copy, tokens.background) >= floor, "hue \(hue)")
            }
            #expect(KaleidoscopePalette.contrast(tokens.titleFill, tokens.background) >= floor, "hue \(hue)")
        }
    }

    @Test(arguments: KaleidoscopePalette.Variant.all)
    func `A button's label clears its floor on the accent at every hue`(variant: KaleidoscopePalette.Variant) {
        let floor = KaleidoscopePalette.textFloor(variant) - 0.01
        for hue in Self.hues {
            let tokens = KaleidoscopePalette.tokens(hue: hue, variant: variant)
            #expect(KaleidoscopePalette.contrast(tokens.onAccent, tokens.accentText) >= floor, "hue \(hue)")
        }
    }

    @Test(arguments: KaleidoscopePalette.Variant.all)
    func `The accent's mark clears its floor on the card at every hue`(variant: KaleidoscopePalette.Variant) {
        let floor = KaleidoscopePalette.markFloor(variant) - 0.01
        for hue in Self.hues {
            let tokens = KaleidoscopePalette.tokens(hue: hue, variant: variant)
            #expect(KaleidoscopePalette.contrast(tokens.accentMark, tokens.card) >= floor, "hue \(hue)")
        }
    }

    /// The four semantic pairs stay the catalog's. They were gated there
    /// against the resting card, so the card must stay as light, or as dark,
    /// as that one at every hue for those gates to hold.
    @Test(arguments: [true, false])
    func `The card keeps the resting card's lightness at every hue`(dark: Bool) {
        let variant = KaleidoscopePalette.Variant(dark: dark, highContrast: false)
        let resting = KaleidoscopePalette.luminance(KaleidoscopePalette.tokens(hue: KaleidoscopeMotion.hueRest, variant: variant).card)
        for hue in Self.hues {
            let card = KaleidoscopePalette.luminance(KaleidoscopePalette.tokens(hue: hue, variant: variant).card)
            // Within a hundredth of a contrast step either way.
            #expect(abs((card + 0.05) / (resting + 0.05) - 1) < 0.04, "hue \(hue)")
        }
    }

    @Test
    func `Every color at every hue is one the display can show`() {
        for hue in Self.hues {
            for variant in KaleidoscopePalette.Variant.all {
                let tokens = KaleidoscopePalette.tokens(hue: hue, variant: variant)
                let all = [
                    tokens.background, tokens.card, tokens.input, tokens.stroke, tokens.shadow, tokens.eyebrow, tokens.secondary,
                    tokens.accentText, tokens.accentMark, tokens.onAccent, tokens.titleFill, tokens.titleStroke, tokens.titleShadow,
                ] + tokens.rim
                let fits = all.allSatisfy(\.isInDisplayP3)
                #expect(fits, "hue \(hue)")
            }
        }
    }

    /// Red is danger at every hue, so the accent may not be red.
    @Test
    func `The accent never comes near danger's red`() {
        for hue in stride(from: 0.0, to: 360, by: 0.5) {
            let accent = KaleidoscopePalette.accentHue(for: hue)
            let off = abs((accent - KaleidoscopePalette.dangerHue + 540).truncatingRemainder(dividingBy: 360) - 180)
            #expect(off >= KaleidoscopePalette.dangerClearance - 1e-9, "hue \(hue)")
        }
    }

    @Test
    func `Away from red the accent leads the scene by its turn`() {
        #expect(KaleidoscopePalette.accentHue(for: 280) == 350)
        #expect(KaleidoscopePalette.accentHue(for: 100) == 170)
    }

    @Test
    func `At rest the palette is the catalog's seeds`() {
        let dark = KaleidoscopePalette.tokens(hue: KaleidoscopeMotion.hueRest, variant: .init(dark: true, highContrast: false))
        #expect(abs(dark.background.l - 0.165) < 1e-6 && abs(dark.background.h - 305) < 1e-6)
        #expect(abs(dark.accentMark.h - 350) < 1e-6)
        let light = KaleidoscopePalette.tokens(hue: KaleidoscopeMotion.hueRest, variant: .init(dark: false, highContrast: false))
        #expect(abs(light.background.l - 0.960) < 1e-6 && abs(light.background.h - 345) < 1e-6)
    }

    @Test
    func `The app's colors follow the scene in steps, hold at a picked hue, and rest when the scene is still`() {
        let travelling = KaleidoscopeSettings()
        let time = 817_000_123.0
        let stepped = KaleidoscopeTint.hue(for: travelling, at: time, travels: true)
        let exact = KaleidoscopeMotion.hue(at: time)
        #expect(stepped.truncatingRemainder(dividingBy: KaleidoscopeTint.stepDegrees) == 0)
        #expect(exact - stepped >= 0 && exact - stepped < KaleidoscopeTint.stepDegrees)
        #expect(KaleidoscopeTint.hue(for: travelling, at: time, travels: false) == KaleidoscopeMotion.hueRest)
        #expect(KaleidoscopeTint.hue(for: KaleidoscopeSettings(fixedHue: 123), at: time, travels: true) == 123)
        var held = KaleidoscopeScene.resting
        held.fixedHue = 123
        #expect(KaleidoscopeMotion(time: time, wallTime: time, scene: held).hue == 123)
    }

    @Test
    func `Settings survive a round trip through the defaults`() throws {
        let name = "kaleidoscope-settings-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(KaleidoscopeSettings.stored(in: defaults) == KaleidoscopeSettings())
        KaleidoscopeSettings(fixedHue: 200).store(in: defaults)
        #expect(KaleidoscopeSettings.stored(in: defaults).fixedHue == 200)
    }

    @Test
    func `A hex code gives its hue, and a gray or a wrong code gives none`() throws {
        let red = try #require(KaleidoscopeHex.hue(ofCode: "#FF0000"))
        #expect(abs(red - 29.23) < 0.5)
        let blue = try #require(KaleidoscopeHex.hue(ofCode: "0000ff"))
        #expect(abs(blue - 264.05) < 0.5)
        #expect(KaleidoscopeHex.hue(ofCode: "#808080") == nil)
        #expect(KaleidoscopeHex.hue(ofCode: "#FFF") == nil)
        #expect(KaleidoscopeHex.hue(ofCode: "grape") == nil)
    }

    @Test(arguments: [0.0, 45, 120, 200, 280, 330])
    func `The code shown for a hue names that hue`(hue: Double) throws {
        let code = KaleidoscopeHex.code(forHue: hue)
        #expect(code.count == 6)
        let back = try #require(KaleidoscopeHex.hue(ofCode: code))
        // The light is fitted to Display P3 and the code is sRGB, so the
        // clipped ones come back a few degrees off.
        #expect(abs((back - hue + 540).truncatingRemainder(dividingBy: 360) - 180) < 12)
    }

    #if canImport(UIKit)
        /// SwiftUI resolves a color on its render thread while it animates,
        /// so a provider that belonged to the main actor traps there.
        @Test
        func `A color answers to its appearance from any thread`() async {
            let page = KaleidoscopePalette.look(hue: 280).palette.background
            let lightness = await Task.detached {
                [UIUserInterfaceStyle.light, .dark].map { style in
                    var white: CGFloat = 0
                    UIColor(page).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getWhite(&white, alpha: nil)
                    return white
                }
            }.value
            #expect(lightness[0] > 0.8 && lightness[1] < 0.3)
        }
    #endif
}
