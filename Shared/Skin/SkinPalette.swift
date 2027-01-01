import SwiftUI

/// One skin's color tokens. Every member is a catalog symbol (or, for the
/// default skin, the un-namespaced token the app shipped with).
struct SkinPalette: Sendable {
    let accent: Color
    let accentMark: Color
    let onAccent: Color
    let secondaryLabel: Color
    let background: Color
    let cardBackground: Color
    let inputBackground: Color
    let eyebrow: Color
    /// Card edge (edged skins) or hairline (soft skins).
    let stroke: Color
    /// Hard offset shadow (edged skins) or glow (soft skins).
    let shadow: Color
    /// Large-title fill, read against the *background*, not the card.
    let titleFill: Color
    let titleStroke: Color
    let titleShadow: Color
    let danger: (text: Color, accent: Color)
    let caution: (text: Color, accent: Color)
    let success: (text: Color, accent: Color)
    let info: (text: Color, accent: Color)

    func semantic(_ role: SemanticRole, _ variant: SemanticVariant) -> Color {
        let pair = switch role {
        case .danger: danger
        case .caution: caution
        case .success: success
        case .info: info
        }
        return variant == .text ? pair.text : pair.accent
    }

    static let graphite = SkinPalette(
        accent: .Skin.Graphite.Accent.text, accentMark: .Skin.Graphite.Accent.mark, onAccent: .Skin.Graphite.Accent.on,
        secondaryLabel: .Skin.Graphite.Text.secondary,
        background: .Skin.Graphite.Surface.background, cardBackground: .Skin.Graphite.Surface.card, inputBackground: .Skin.Graphite.Surface.input,
        eyebrow: .Skin.Graphite.eyebrow, stroke: .Skin.Graphite.stroke, shadow: .Skin.Graphite.shadow,
        titleFill: .primary, titleStroke: .Skin.Graphite.Title.stroke, titleShadow: .Skin.Graphite.Title.shadow,
        danger: (.Skin.Graphite.Semantic.Danger.text, .Skin.Graphite.Semantic.Danger.accent),
        caution: (.Skin.Graphite.Semantic.Caution.text, .Skin.Graphite.Semantic.Caution.accent),
        success: (.Skin.Graphite.Semantic.Success.text, .Skin.Graphite.Semantic.Success.accent),
        info: (.Skin.Graphite.Semantic.Info.text, .Skin.Graphite.Semantic.Info.accent),
    )

    static let linen = SkinPalette(
        accent: .Skin.Linen.Accent.text, accentMark: .Skin.Linen.Accent.mark, onAccent: .Skin.Linen.Accent.on,
        secondaryLabel: .Skin.Linen.Text.secondary,
        background: .Skin.Linen.Surface.background, cardBackground: .Skin.Linen.Surface.card, inputBackground: .Skin.Linen.Surface.input,
        eyebrow: .Skin.Linen.eyebrow, stroke: .Skin.Linen.stroke, shadow: .Skin.Linen.shadow,
        titleFill: .primary, titleStroke: .Skin.Linen.Title.stroke, titleShadow: .Skin.Linen.Title.shadow,
        danger: (.Skin.Linen.Semantic.Danger.text, .Skin.Linen.Semantic.Danger.accent),
        caution: (.Skin.Linen.Semantic.Caution.text, .Skin.Linen.Semantic.Caution.accent),
        success: (.Skin.Linen.Semantic.Success.text, .Skin.Linen.Semantic.Success.accent),
        info: (.Skin.Linen.Semantic.Info.text, .Skin.Linen.Semantic.Info.accent),
    )

    static let slate = SkinPalette(
        accent: .Skin.Slate.Accent.text, accentMark: .Skin.Slate.Accent.mark, onAccent: .Skin.Slate.Accent.on,
        secondaryLabel: .Skin.Slate.Text.secondary,
        background: .Skin.Slate.Surface.background, cardBackground: .Skin.Slate.Surface.card, inputBackground: .Skin.Slate.Surface.input,
        eyebrow: .Skin.Slate.eyebrow, stroke: .Skin.Slate.stroke, shadow: .Skin.Slate.shadow,
        titleFill: .primary, titleStroke: .Skin.Slate.Title.stroke, titleShadow: .Skin.Slate.Title.shadow,
        danger: (.Skin.Slate.Semantic.Danger.text, .Skin.Slate.Semantic.Danger.accent),
        caution: (.Skin.Slate.Semantic.Caution.text, .Skin.Slate.Semantic.Caution.accent),
        success: (.Skin.Slate.Semantic.Success.text, .Skin.Slate.Semantic.Success.accent),
        info: (.Skin.Slate.Semantic.Info.text, .Skin.Slate.Semantic.Info.accent),
    )

    static let piru = SkinPalette(
        accent: .Accent.text, accentMark: .accent, onAccent: .Accent.on,
        secondaryLabel: .Text.secondary,
        background: .Surface.background, cardBackground: .Surface.card, inputBackground: .Surface.input,
        eyebrow: .Text.secondary, stroke: .Text.secondary, shadow: .black,
        titleFill: .primary, titleStroke: .black, titleShadow: .black,
        danger: (.Semantic.Danger.text, .Semantic.Danger.accent),
        caution: (.Semantic.Caution.text, .Semantic.Caution.accent),
        success: (.Semantic.Success.text, .Semantic.Success.accent),
        info: (.Semantic.Info.text, .Semantic.Info.accent),
    )

    static let elyPink = SkinPalette(
        accent: .Skin.Elypink.Accent.text, accentMark: .Skin.Elypink.Accent.mark, onAccent: .Skin.Elypink.Accent.on,
        secondaryLabel: .Skin.Elypink.Text.secondary,
        background: .Skin.Elypink.Surface.background, cardBackground: .Skin.Elypink.Surface.card, inputBackground: .Skin.Elypink.Surface.input,
        eyebrow: .Skin.Elypink.eyebrow, stroke: .Skin.Elypink.stroke, shadow: .Skin.Elypink.shadow,
        titleFill: .Skin.Elypink.Title.fill, titleStroke: .Skin.Elypink.Title.stroke, titleShadow: .Skin.Elypink.Title.shadow,
        danger: (.Skin.Elypink.Semantic.Danger.text, .Skin.Elypink.Semantic.Danger.accent),
        caution: (.Skin.Elypink.Semantic.Caution.text, .Skin.Elypink.Semantic.Caution.accent),
        success: (.Skin.Elypink.Semantic.Success.text, .Skin.Elypink.Semantic.Success.accent),
        info: (.Skin.Elypink.Semantic.Info.text, .Skin.Elypink.Semantic.Info.accent),
    )

    static let tsuki = SkinPalette(
        accent: .Skin.Tsuki.Accent.text, accentMark: .Skin.Tsuki.Accent.mark, onAccent: .Skin.Tsuki.Accent.on,
        secondaryLabel: .Skin.Tsuki.Text.secondary,
        background: .Skin.Tsuki.Surface.background, cardBackground: .Skin.Tsuki.Surface.card, inputBackground: .Skin.Tsuki.Surface.input,
        eyebrow: .Skin.Tsuki.eyebrow, stroke: .Skin.Tsuki.stroke, shadow: .Skin.Tsuki.shadow,
        titleFill: .primary, titleStroke: .Skin.Tsuki.Title.stroke, titleShadow: .Skin.Tsuki.Title.shadow,
        danger: (.Skin.Tsuki.Semantic.Danger.text, .Skin.Tsuki.Semantic.Danger.accent),
        caution: (.Skin.Tsuki.Semantic.Caution.text, .Skin.Tsuki.Semantic.Caution.accent),
        success: (.Skin.Tsuki.Semantic.Success.text, .Skin.Tsuki.Semantic.Success.accent),
        info: (.Skin.Tsuki.Semantic.Info.text, .Skin.Tsuki.Semantic.Info.accent),
    )

    static let astrelia = SkinPalette(
        accent: .Skin.Astrelia.Accent.text, accentMark: .Skin.Astrelia.Accent.mark, onAccent: .Skin.Astrelia.Accent.on,
        secondaryLabel: .Skin.Astrelia.Text.secondary,
        background: .Skin.Astrelia.Surface.background, cardBackground: .Skin.Astrelia.Surface.card, inputBackground: .Skin.Astrelia.Surface.input,
        eyebrow: .Skin.Astrelia.eyebrow, stroke: .Skin.Astrelia.stroke, shadow: .Skin.Astrelia.shadow,
        titleFill: .Skin.Astrelia.Title.fill, titleStroke: .Skin.Astrelia.Title.stroke, titleShadow: .Skin.Astrelia.Title.shadow,
        danger: (.Skin.Astrelia.Semantic.Danger.text, .Skin.Astrelia.Semantic.Danger.accent),
        caution: (.Skin.Astrelia.Semantic.Caution.text, .Skin.Astrelia.Semantic.Caution.accent),
        success: (.Skin.Astrelia.Semantic.Success.text, .Skin.Astrelia.Semantic.Success.accent),
        info: (.Skin.Astrelia.Semantic.Info.text, .Skin.Astrelia.Semantic.Info.accent),
    )

    static let paperGarden = SkinPalette(
        accent: .Skin.Papergarden.Accent.text, accentMark: .Skin.Papergarden.Accent.mark, onAccent: .Skin.Papergarden.Accent.on,
        secondaryLabel: .Skin.Papergarden.Text.secondary,
        background: .Skin.Papergarden.Surface.background, cardBackground: .Skin.Papergarden.Surface.card, inputBackground: .Skin.Papergarden.Surface.input,
        eyebrow: .Skin.Papergarden.eyebrow, stroke: .Skin.Papergarden.stroke, shadow: .Skin.Papergarden.shadow,
        titleFill: .Skin.Papergarden.Title.fill, titleStroke: .Skin.Papergarden.Title.stroke, titleShadow: .Skin.Papergarden.Title.shadow,
        danger: (.Skin.Papergarden.Semantic.Danger.text, .Skin.Papergarden.Semantic.Danger.accent),
        caution: (.Skin.Papergarden.Semantic.Caution.text, .Skin.Papergarden.Semantic.Caution.accent),
        success: (.Skin.Papergarden.Semantic.Success.text, .Skin.Papergarden.Semantic.Success.accent),
        info: (.Skin.Papergarden.Semantic.Info.text, .Skin.Papergarden.Semantic.Info.accent),
    )

    static let hotaru = SkinPalette(
        accent: .Skin.Hotaru.Accent.text, accentMark: .Skin.Hotaru.Accent.mark, onAccent: .Skin.Hotaru.Accent.on,
        secondaryLabel: .Skin.Hotaru.Text.secondary,
        background: .Skin.Hotaru.Surface.background, cardBackground: .Skin.Hotaru.Surface.card, inputBackground: .Skin.Hotaru.Surface.input,
        eyebrow: .Skin.Hotaru.eyebrow, stroke: .Skin.Hotaru.stroke, shadow: .Skin.Hotaru.shadow,
        titleFill: .Skin.Hotaru.Title.fill, titleStroke: .Skin.Hotaru.Title.stroke, titleShadow: .Skin.Hotaru.Title.shadow,
        danger: (.Skin.Hotaru.Semantic.Danger.text, .Skin.Hotaru.Semantic.Danger.accent),
        caution: (.Skin.Hotaru.Semantic.Caution.text, .Skin.Hotaru.Semantic.Caution.accent),
        success: (.Skin.Hotaru.Semantic.Success.text, .Skin.Hotaru.Semantic.Success.accent),
        info: (.Skin.Hotaru.Semantic.Info.text, .Skin.Hotaru.Semantic.Info.accent),
    )

    static let yuki = SkinPalette(
        accent: .Skin.Yuki.Accent.text, accentMark: .Skin.Yuki.Accent.mark, onAccent: .Skin.Yuki.Accent.on,
        secondaryLabel: .Skin.Yuki.Text.secondary,
        background: .Skin.Yuki.Surface.background, cardBackground: .Skin.Yuki.Surface.card, inputBackground: .Skin.Yuki.Surface.input,
        eyebrow: .Skin.Yuki.eyebrow, stroke: .Skin.Yuki.stroke, shadow: .Skin.Yuki.shadow,
        titleFill: .Skin.Yuki.Title.fill, titleStroke: .Skin.Yuki.Title.stroke, titleShadow: .Skin.Yuki.Title.shadow,
        danger: (.Skin.Yuki.Semantic.Danger.text, .Skin.Yuki.Semantic.Danger.accent),
        caution: (.Skin.Yuki.Semantic.Caution.text, .Skin.Yuki.Semantic.Caution.accent),
        success: (.Skin.Yuki.Semantic.Success.text, .Skin.Yuki.Semantic.Success.accent),
        info: (.Skin.Yuki.Semantic.Info.text, .Skin.Yuki.Semantic.Info.accent),
    )

    static let hebi = SkinPalette(
        accent: .Skin.Hebi.Accent.text, accentMark: .Skin.Hebi.Accent.mark, onAccent: .Skin.Hebi.Accent.on,
        secondaryLabel: .Skin.Hebi.Text.secondary,
        background: .Skin.Hebi.Surface.background, cardBackground: .Skin.Hebi.Surface.card, inputBackground: .Skin.Hebi.Surface.input,
        eyebrow: .Skin.Hebi.eyebrow, stroke: .Skin.Hebi.stroke, shadow: .Skin.Hebi.shadow,
        titleFill: .Skin.Hebi.Title.fill, titleStroke: .Skin.Hebi.Title.stroke, titleShadow: .Skin.Hebi.Title.shadow,
        danger: (.Skin.Hebi.Semantic.Danger.text, .Skin.Hebi.Semantic.Danger.accent),
        caution: (.Skin.Hebi.Semantic.Caution.text, .Skin.Hebi.Semantic.Caution.accent),
        success: (.Skin.Hebi.Semantic.Success.text, .Skin.Hebi.Semantic.Success.accent),
        info: (.Skin.Hebi.Semantic.Info.text, .Skin.Hebi.Semantic.Info.accent),
    )

    static let selenia = SkinPalette(
        accent: .Skin.Selenia.Accent.text, accentMark: .Skin.Selenia.Accent.mark, onAccent: .Skin.Selenia.Accent.on,
        secondaryLabel: .Skin.Selenia.Text.secondary,
        background: .Skin.Selenia.Surface.background, cardBackground: .Skin.Selenia.Surface.card, inputBackground: .Skin.Selenia.Surface.input,
        eyebrow: .Skin.Selenia.eyebrow, stroke: .Skin.Selenia.stroke, shadow: .Skin.Selenia.shadow,
        titleFill: .Skin.Selenia.Title.fill, titleStroke: .Skin.Selenia.Title.stroke, titleShadow: .Skin.Selenia.Title.shadow,
        danger: (.Skin.Selenia.Semantic.Danger.text, .Skin.Selenia.Semantic.Danger.accent),
        caution: (.Skin.Selenia.Semantic.Caution.text, .Skin.Selenia.Semantic.Caution.accent),
        success: (.Skin.Selenia.Semantic.Success.text, .Skin.Selenia.Semantic.Success.accent),
        info: (.Skin.Selenia.Semantic.Info.text, .Skin.Selenia.Semantic.Info.accent),
    )

    static let glyph = SkinPalette(
        accent: .Skin.Glyph.Accent.text, accentMark: .Skin.Glyph.Accent.mark, onAccent: .Skin.Glyph.Accent.on,
        secondaryLabel: .Skin.Glyph.Text.secondary,
        background: .Skin.Glyph.Surface.background, cardBackground: .Skin.Glyph.Surface.card, inputBackground: .Skin.Glyph.Surface.input,
        eyebrow: .Skin.Glyph.eyebrow, stroke: .Skin.Glyph.stroke, shadow: .Skin.Glyph.shadow,
        titleFill: .Skin.Glyph.Title.fill, titleStroke: .Skin.Glyph.Title.stroke, titleShadow: .Skin.Glyph.Title.shadow,
        danger: (.Skin.Glyph.Semantic.Danger.text, .Skin.Glyph.Semantic.Danger.accent),
        caution: (.Skin.Glyph.Semantic.Caution.text, .Skin.Glyph.Semantic.Caution.accent),
        success: (.Skin.Glyph.Semantic.Success.text, .Skin.Glyph.Semantic.Success.accent),
        info: (.Skin.Glyph.Semantic.Info.text, .Skin.Glyph.Semantic.Info.accent),
    )

    static let kaleidoscope = SkinPalette(
        accent: .Skin.Kaleidoscope.Accent.text, accentMark: .Skin.Kaleidoscope.Accent.mark, onAccent: .Skin.Kaleidoscope.Accent.on,
        secondaryLabel: .Skin.Kaleidoscope.Text.secondary,
        background: .Skin.Kaleidoscope.Surface.background, cardBackground: .Skin.Kaleidoscope.Surface.card, inputBackground: .Skin.Kaleidoscope.Surface.input,
        eyebrow: .Skin.Kaleidoscope.eyebrow, stroke: .Skin.Kaleidoscope.stroke, shadow: .Skin.Kaleidoscope.shadow,
        titleFill: .Skin.Kaleidoscope.Title.fill, titleStroke: .Skin.Kaleidoscope.Title.stroke, titleShadow: .Skin.Kaleidoscope.Title.shadow,
        danger: (.Skin.Kaleidoscope.Semantic.Danger.text, .Skin.Kaleidoscope.Semantic.Danger.accent),
        caution: (.Skin.Kaleidoscope.Semantic.Caution.text, .Skin.Kaleidoscope.Semantic.Caution.accent),
        success: (.Skin.Kaleidoscope.Semantic.Success.text, .Skin.Kaleidoscope.Semantic.Success.accent),
        info: (.Skin.Kaleidoscope.Semantic.Info.text, .Skin.Kaleidoscope.Semantic.Info.accent),
    )

    static let hanabi = SkinPalette(
        accent: .Skin.Hanabi.Accent.text, accentMark: .Skin.Hanabi.Accent.mark, onAccent: .Skin.Hanabi.Accent.on,
        secondaryLabel: .Skin.Hanabi.Text.secondary,
        background: .Skin.Hanabi.Surface.background, cardBackground: .Skin.Hanabi.Surface.card, inputBackground: .Skin.Hanabi.Surface.input,
        eyebrow: .Skin.Hanabi.eyebrow, stroke: .Skin.Hanabi.stroke, shadow: .Skin.Hanabi.shadow,
        titleFill: .Skin.Hanabi.Title.fill, titleStroke: .Skin.Hanabi.Title.stroke, titleShadow: .Skin.Hanabi.Title.shadow,
        danger: (.Skin.Hanabi.Semantic.Danger.text, .Skin.Hanabi.Semantic.Danger.accent),
        caution: (.Skin.Hanabi.Semantic.Caution.text, .Skin.Hanabi.Semantic.Caution.accent),
        success: (.Skin.Hanabi.Semantic.Success.text, .Skin.Hanabi.Semantic.Success.accent),
        info: (.Skin.Hanabi.Semantic.Info.text, .Skin.Hanabi.Semantic.Info.accent),
    )

    static let kumo = SkinPalette(
        accent: .Skin.Kumo.Accent.text, accentMark: .Skin.Kumo.Accent.mark, onAccent: .Skin.Kumo.Accent.on,
        secondaryLabel: .Skin.Kumo.Text.secondary,
        background: .Skin.Kumo.Surface.background, cardBackground: .Skin.Kumo.Surface.card, inputBackground: .Skin.Kumo.Surface.input,
        eyebrow: .Skin.Kumo.eyebrow, stroke: .Skin.Kumo.stroke, shadow: .Skin.Kumo.shadow,
        titleFill: .Skin.Kumo.Title.fill, titleStroke: .Skin.Kumo.Title.stroke, titleShadow: .Skin.Kumo.Title.shadow,
        danger: (.Skin.Kumo.Semantic.Danger.text, .Skin.Kumo.Semantic.Danger.accent),
        caution: (.Skin.Kumo.Semantic.Caution.text, .Skin.Kumo.Semantic.Caution.accent),
        success: (.Skin.Kumo.Semantic.Success.text, .Skin.Kumo.Semantic.Success.accent),
        info: (.Skin.Kumo.Semantic.Info.text, .Skin.Kumo.Semantic.Info.accent),
    )

    static let doseWiki = SkinPalette(
        accent: .Skin.Dosewiki.Accent.text, accentMark: .Skin.Dosewiki.Accent.mark, onAccent: .Skin.Dosewiki.Accent.on,
        secondaryLabel: .Skin.Dosewiki.Text.secondary,
        background: .Skin.Dosewiki.Surface.background, cardBackground: .Skin.Dosewiki.Surface.card, inputBackground: .Skin.Dosewiki.Surface.input,
        eyebrow: .Skin.Dosewiki.eyebrow, stroke: .Skin.Dosewiki.stroke, shadow: .Skin.Dosewiki.shadow,
        titleFill: .Skin.Dosewiki.Title.fill, titleStroke: .Skin.Dosewiki.Title.stroke, titleShadow: .Skin.Dosewiki.Title.shadow,
        danger: (.Skin.Dosewiki.Semantic.Danger.text, .Skin.Dosewiki.Semantic.Danger.accent),
        caution: (.Skin.Dosewiki.Semantic.Caution.text, .Skin.Dosewiki.Semantic.Caution.accent),
        success: (.Skin.Dosewiki.Semantic.Success.text, .Skin.Dosewiki.Semantic.Success.accent),
        info: (.Skin.Dosewiki.Semantic.Info.text, .Skin.Dosewiki.Semantic.Info.accent),
    )

    static let substanceWiki = SkinPalette(
        accent: .Skin.Substancewiki.Accent.text, accentMark: .Skin.Substancewiki.Accent.mark, onAccent: .Skin.Substancewiki.Accent.on,
        secondaryLabel: .Skin.Substancewiki.Text.secondary,
        background: .Skin.Substancewiki.Surface.background, cardBackground: .Skin.Substancewiki.Surface.card, inputBackground: .Skin.Substancewiki.Surface.input,
        eyebrow: .Skin.Substancewiki.eyebrow, stroke: .Skin.Substancewiki.stroke, shadow: .Skin.Substancewiki.shadow,
        titleFill: .Skin.Substancewiki.Title.fill, titleStroke: .Skin.Substancewiki.Title.stroke, titleShadow: .Skin.Substancewiki.Title.shadow,
        danger: (.Skin.Substancewiki.Semantic.Danger.text, .Skin.Substancewiki.Semantic.Danger.accent),
        caution: (.Skin.Substancewiki.Semantic.Caution.text, .Skin.Substancewiki.Semantic.Caution.accent),
        success: (.Skin.Substancewiki.Semantic.Success.text, .Skin.Substancewiki.Semantic.Success.accent),
        info: (.Skin.Substancewiki.Semantic.Info.text, .Skin.Substancewiki.Semantic.Info.accent),
    )

    static let gatsby = SkinPalette(
        accent: .Skin.Gatsby.Accent.text, accentMark: .Skin.Gatsby.Accent.mark, onAccent: .Skin.Gatsby.Accent.on,
        secondaryLabel: .Skin.Gatsby.Text.secondary,
        background: .Skin.Gatsby.Surface.background, cardBackground: .Skin.Gatsby.Surface.card, inputBackground: .Skin.Gatsby.Surface.input,
        eyebrow: .Skin.Gatsby.eyebrow, stroke: .Skin.Gatsby.stroke, shadow: .Skin.Gatsby.shadow,
        titleFill: .Skin.Gatsby.Title.fill, titleStroke: .Skin.Gatsby.Title.stroke, titleShadow: .Skin.Gatsby.Title.shadow,
        danger: (.Skin.Gatsby.Semantic.Danger.text, .Skin.Gatsby.Semantic.Danger.accent),
        caution: (.Skin.Gatsby.Semantic.Caution.text, .Skin.Gatsby.Semantic.Caution.accent),
        success: (.Skin.Gatsby.Semantic.Success.text, .Skin.Gatsby.Semantic.Success.accent),
        info: (.Skin.Gatsby.Semantic.Info.text, .Skin.Gatsby.Semantic.Info.accent),
    )

    static let irie = SkinPalette(
        accent: .Skin.Irie.Accent.text, accentMark: .Skin.Irie.Accent.mark, onAccent: .Skin.Irie.Accent.on,
        secondaryLabel: .Skin.Irie.Text.secondary,
        background: .Skin.Irie.Surface.background, cardBackground: .Skin.Irie.Surface.card, inputBackground: .Skin.Irie.Surface.input,
        eyebrow: .Skin.Irie.eyebrow, stroke: .Skin.Irie.stroke, shadow: .Skin.Irie.shadow,
        titleFill: .Skin.Irie.Title.fill, titleStroke: .Skin.Irie.Title.stroke, titleShadow: .Skin.Irie.Title.shadow,
        danger: (.Skin.Irie.Semantic.Danger.text, .Skin.Irie.Semantic.Danger.accent),
        caution: (.Skin.Irie.Semantic.Caution.text, .Skin.Irie.Semantic.Caution.accent),
        success: (.Skin.Irie.Semantic.Success.text, .Skin.Irie.Semantic.Success.accent),
        info: (.Skin.Irie.Semantic.Info.text, .Skin.Irie.Semantic.Info.accent),
    )

    static let jellyfish = SkinPalette(
        accent: .Skin.Jellyfish.Accent.text, accentMark: .Skin.Jellyfish.Accent.mark, onAccent: .Skin.Jellyfish.Accent.on,
        secondaryLabel: .Skin.Jellyfish.Text.secondary,
        background: .Skin.Jellyfish.Surface.background, cardBackground: .Skin.Jellyfish.Surface.card, inputBackground: .Skin.Jellyfish.Surface.input,
        eyebrow: .Skin.Jellyfish.eyebrow, stroke: .Skin.Jellyfish.stroke, shadow: .Skin.Jellyfish.shadow,
        titleFill: .primary, titleStroke: .Skin.Jellyfish.Title.stroke, titleShadow: .Skin.Jellyfish.Title.shadow,
        danger: (.Skin.Jellyfish.Semantic.Danger.text, .Skin.Jellyfish.Semantic.Danger.accent),
        caution: (.Skin.Jellyfish.Semantic.Caution.text, .Skin.Jellyfish.Semantic.Caution.accent),
        success: (.Skin.Jellyfish.Semantic.Success.text, .Skin.Jellyfish.Semantic.Success.accent),
        info: (.Skin.Jellyfish.Semantic.Info.text, .Skin.Jellyfish.Semantic.Info.accent),
    )
}

/// The Kaleidoscope's palette and its glazed cards' rim at one hue. See
/// `KaleidoscopePalette`.
struct SkinKaleidoscopeLook: Sendable {
    let palette: SkinPalette
    let rim: [Color]
}

/// The L1 status roles. A closed set — see `design-system/README.md`.
enum SemanticRole: CaseIterable, Sendable {
    case danger
    case caution
    case success
    case info
}

/// `text` is small copy (gated 4.5:1); `accent` is a standalone mark (3:1).
enum SemanticVariant: CaseIterable, Sendable {
    case text
    case accent
}
