"""Seed the skins from hex or Oklch, gate
them, and write Oklch into palette-skins.json.

Text roles are pushed in L until they clear 4.5:1 on that skin's own card
(darker in light mode, lighter in dark), marks until 3:1; everything else is
taken as seeded. ely.pink's tokens are the site's own hand-tuned values; only
its text roles move, so they also clear the page background.

    python3 build_skin_palettes.py && python3 build_generator_input.py \
      && python3 generate_colorsets.py palette-generator-input.json --out ../../Shared/Assets.xcassets
"""

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from colorimetry import (  # noqa: E402
    fit_chroma,
    hex_to_rgb,
    oklch,
    oklch_to_rgb,
    rgb_to_hex,
    wcag_ratio,
)

PALETTE_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "palette-skins.json")

TEXT, MARK = 4.5, 3.0
# name: {light: hex, dark: hex}
# The Glyph Garden theme's inks: `P` in its src/flowers.js, and the twig of its vine.
_GARDEN_INKS = {
    "red": "#ff2848",
    "deep": "#d21f4b",
    "wine": "#9c1f44",
    "rose": "#ff5c8a",
    "pink": "#ff8fb1",
    "pale": "#ffc6d6",
    "white": "#f6e6ea",
    "cream": "#ffd9aa",
    "gold": "#ffc27a",
    "mauve": "#c79cf0",
    "violet": "#a08cf2",
    "lilac": "#e3bdf6",
    "blue": "#93a9f5",
    "stem": "#46be8c",
    "leaf": "#37a67c",
    "moss": "#2e8566",
    "twig": "#b98a8f",
}


def _pressed(hexv):
    """An ink of the garden for pale paper. Darkening a bright ink by a share
    of its lightness makes mud of the pale ones (a pale pink at half its
    lightness and its own thin chroma is a gray mauve), so each is set to a
    lightness between .36 and .52 by how light it was among the others, and
    given at least the chroma a print ink has: a pale pink becomes a rose,
    and the near-white of a daisy a plum gray that still reads as its petal."""
    lightness, chroma, hue = oklch(hex_to_rgb(hexv))
    span = max(0.0, min(1.0, (lightness - 0.55) / 0.40))
    return (
        round(0.36 + 0.16 * span, 3),
        round(0.07 if chroma < 0.04 else min(0.24, max(0.135, chroma * 1.15)), 3),
        round(hue, 1),
    )


SKINS = {
    "tsuki": {
        "surface/background": ("#ece6f7", "#1f1733"),
        "surface/card": ("#fbf9ff", "#291f42"),
        "surface/input": ("#f1ecfa", "#382c59"),
        "stroke": ("#8f7bb8", "#8c73bf"),
        "shadow": ("#a08cd6", "#8c73bf"),  # the glow colour for a soft skin
        "eyebrow": ("#6b52a3", "#b3a3e0"),
        "text/secondary": ("#6d6484", "#a69ec0"),
        "accent/text": ("#5e46a0", "#b3a3e0"),
        "accent/mark": ("#7a5fc9", "#8c73bf"),
        "accent/on": ("#ffffff", "#1a1230"),
        "semantic/success/text": ("#1f7f5a", "#8fe0c0"),
        "semantic/success/accent": ("#2a9c72", "#7ad6bb"),
        "semantic/caution/text": ("#8a6410", "#e8cf7a"),
        "semantic/caution/accent": ("#c9a13d", "#d9b856"),
        "semantic/info/text": ("#2f5fae", "#9fbcf0"),
        "semantic/info/accent": ("#4a7fd0", "#7fa6e6"),
        "semantic/danger/text": ("#b8244f", "#ff8fa8"),
        "semantic/danger/accent": ("#d63a68", "#ff6b8f"),
        "title/stroke": ("#2a1f45", "#0d0818"),
        "title/shadow": ("#b8a7dd", "#4a3878"),
        "star/core": ("#ffffff", "#f2eeff"),
        "star/halo": ("#b8a7dd", "#9c8cff"),
    },
    "astrelia": {
        "surface/background": ("#cfdcf2", "#0f172e"),
        "surface/card": ("#f6f8fe", "#1a2140"),
        "surface/input": ("#e9eef9", "#242e54"),
        "stroke": ("#1b2444", "#47598e"),
        "shadow": ("#1b2444", "#070b16"),
        "eyebrow": ("#6a4a9c", "#b389d9"),
        "text/secondary": ("#5b6684", "#aebbdc"),
        "accent/text": ("#2f6f92", "#79a9c4"),
        "accent/mark": ("#3f8bb4", "#79a9c4"),
        "accent/on": ("#ffffff", "#070b16"),
        "semantic/success/text": ("#1f7f5a", "#7ad6bb"),
        "semantic/success/accent": ("#2a9c72", "#7ad6bb"),
        "semantic/caution/text": ("#8a6a1a", "#c9ab55"),
        "semantic/caution/accent": ("#b8922e", "#c9ab55"),
        "semantic/info/text": ("#2f5fae", "#9fbcf0"),
        "semantic/info/accent": ("#4a7fd0", "#79a9c4"),
        "semantic/danger/text": ("#b8244f", "#ff8fa8"),
        "semantic/danger/accent": ("#d63a68", "#ff5c7a"),
        "title/stroke": ("#070b16", "#070b16"),
        "title/shadow": ("#47598e", "#47598e"),
        "star/core": ("#ffffff", "#ffffff"),
        "star/halo": ("#79a9c4", "#79a9c4"),
        "title/fill": ("#1b2444", "#c9ab55"),
    },
    "graphite": {
        "surface/background": ("#F2F2F4", "#121214"),
        "surface/card": ("#FFFFFF", "#1C1C20"),
        "surface/input": ("#EBEBEE", "#26262C"),
        "stroke": ("#C8C8CE", "#3A3A42"),
        "shadow": ("#000000", "#000000"),
        "eyebrow": ("#5A5A66", "#A8A8B4"),
        "text/secondary": ("#6B6B76", "#9A9AA6"),
        "accent/text": ("#3A3A44", "#C8C8D2"),
        "accent/mark": ("#6E6E7A", "#9A9AA6"),
        "accent/on": ("#FFFFFF", "#121214"),
        "semantic/success/text": ("#2F7D5A", "#8FCBA8"),
        "semantic/success/accent": ("#4F9F78", "#6FB08A"),
        "semantic/caution/text": ("#8A6A1A", "#D9BC7A"),
        "semantic/caution/accent": ("#B8933A", "#C9A85A"),
        "semantic/info/text": ("#3A5F8A", "#9FB8D6"),
        "semantic/info/accent": ("#5A7FAA", "#7F9FC0"),
        "semantic/danger/text": ("#A83A44", "#E0929A"),
        "semantic/danger/accent": ("#C85A64", "#C87A82"),
        "title/fill": ("#1A1A1E", "#F0F0F4"),
        "title/stroke": ("#1A1A1E", "#000000"),
        "title/shadow": ("#C8C8CE", "#3A3A42"),
    },
    "linen": {
        "surface/background": ("#F4F0E8", "#1C1916"),
        "surface/card": ("#FBF8F2", "#26221E"),
        "surface/input": ("#EFEAE0", "#302B26"),
        "stroke": ("#D6CFC2", "#4A433C"),
        "shadow": ("#8C7A66", "#8C7A66"),
        "eyebrow": ("#6E5A48", "#C9B8A6"),
        "text/secondary": ("#6F675E", "#ADA294"),
        "accent/text": ("#6B4E3A", "#D8BFA6"),
        "accent/mark": ("#9C7A5E", "#B89478"),
        "accent/on": ("#FFFFFF", "#1C1916"),
        "semantic/success/text": ("#3D7A4E", "#9CC9A6"),
        "semantic/success/accent": ("#5F9A6E", "#7FB08C"),
        "semantic/caution/text": ("#8A6A1A", "#D9BC7A"),
        "semantic/caution/accent": ("#B8933A", "#C9A85A"),
        "semantic/info/text": ("#4A6A8A", "#A6BBD0"),
        "semantic/info/accent": ("#6A8AAA", "#8AA3BC"),
        "semantic/danger/text": ("#A0433F", "#DE9C96"),
        "semantic/danger/accent": ("#C0605A", "#C48078"),
        "title/fill": ("#2A2420", "#F1EBE2"),
        "title/stroke": ("#2A2420", "#0F0C0A"),
        "title/shadow": ("#D6CFC2", "#4A433C"),
    },
    "slate": {
        "surface/background": ("#EEF1F5", "#15191F"),
        "surface/card": ("#FFFFFF", "#1E242C"),
        "surface/input": ("#E6EBF2", "#28303A"),
        "stroke": ("#C5CEDA", "#3C4652"),
        "shadow": ("#5C7390", "#5C7390"),
        "eyebrow": ("#4E617A", "#AFBFD2"),
        "text/secondary": ("#66748A", "#9EACBE"),
        "accent/text": ("#3F5A7A", "#B9CBE0"),
        "accent/mark": ("#6A86A6", "#8CA4C0"),
        "accent/on": ("#FFFFFF", "#15191F"),
        "semantic/success/text": ("#2F7A5E", "#8FCBB0"),
        "semantic/success/accent": ("#4F9E7E", "#6FAF90"),
        "semantic/caution/text": ("#846A24", "#D6BE82"),
        "semantic/caution/accent": ("#B3934A", "#C4A664"),
        "semantic/info/text": ("#3A5F8A", "#9FB8D6"),
        "semantic/info/accent": ("#5A7FAA", "#7F9FC0"),
        "semantic/danger/text": ("#A63E50", "#E0929F"),
        "semantic/danger/accent": ("#C45C6C", "#C87A88"),
        "title/fill": ("#1E2630", "#EEF1F5"),
        "title/stroke": ("#1E2630", "#0A0D12"),
        "title/shadow": ("#C5CEDA", "#3C4652"),
    },
    "papergarden": {
        "surface/background": ("#F5F2ED", "#1F1B22"),
        "surface/card": ("#F7F5F0", "#2B262E"),
        "surface/input": ("#F5F0E0", "#36303A"),
        "stroke": ("#262630", "#F1EBE2"),
        "shadow": ("#8C6A4A", "#8C6A4A"),
        "eyebrow": ("#7A2E2A", "#E8B0A8"),
        "text/secondary": ("#6B665E", "#B8B0A4"),
        "accent/text": ("#B5231F", "#F08C84"),
        "accent/mark": ("#D9332E", "#F06A62"),
        "accent/on": ("#FFFFFF", "#1F1B22"),
        "semantic/success/text": ("#2E7A45", "#9FD9AE"),
        "semantic/success/accent": ("#40A659", "#7FCC92"),
        "semantic/caution/text": ("#8A6A1E", "#E8CB86"),
        "semantic/caution/accent": ("#D9B859", "#D9B859"),
        "semantic/info/text": ("#2F5FA0", "#9FBEEA"),
        "semantic/info/accent": ("#3373C7", "#7FA6E0"),
        "semantic/danger/text": ("#A8201C", "#F09C96"),
        "semantic/danger/accent": ("#C9302B", "#E8736C"),
        "title/fill": ("#262630", "#F1EBE2"),
        "title/stroke": ("#262630", "#0F0C12"),
        "title/shadow": ("#F5D1D9", "#5A3A44"),
        "garden/sand1": ("#DBCCB3", "#58513F"),
        "garden/sand2": ("#C2AD8F", "#4D4236"),
        "garden/groove": ("#8C6A4A", "#1A1614"),
        "garden/stone": ("#8C8780", "#5E5A55"),
        "garden/moss": ("#598C40", "#3F6B2E"),
        "garden/petal": ("#FFCCD9", "#E8A6B8"),
        "garden/firefly": ("#FFFF99", "#FFFF99"),
    },
    "hotaru": {
        "surface/background": ("#E6EEDF", "#050D08"),
        "surface/card": ("#F7FAF4", "#0E1811"),
        "surface/input": ("#EEF4E8", "#172219"),
        "stroke": ("#8FB07A", "#B3E64D"),
        "shadow": ("#B3E64D", "#B3E64D"),
        "eyebrow": ("#4A6B3A", "#C9E89A"),
        "text/secondary": ("#5C6B58", "#A9BFA4"),
        "accent/text": ("#2E6B3A", "#E6D98A"),
        "accent/mark": ("#3E8C4A", "#FFF2B3"),
        "accent/on": ("#FFFFFF", "#0A1208"),
        "semantic/success/text": ("#2F7A3A", "#B3E64D"),
        "semantic/success/accent": ("#4FA35A", "#B3E64D"),
        "semantic/caution/text": ("#8A6410", "#FFD166"),
        "semantic/caution/accent": ("#D9A93B", "#FFD166"),
        "semantic/info/text": ("#1E6E86", "#19B3CC"),
        "semantic/info/accent": ("#2E9BB8", "#19B3CC"),
        "semantic/danger/text": ("#B0304F", "#F07A9A"),
        "semantic/danger/accent": ("#D44A6C", "#CC4D80"),
        "title/fill": ("#1E2A1F", "#E8F2E6"),
        "title/stroke": ("#1E2A1F", "#020503"),
        "title/shadow": ("#B3E64D", "#FFF2B3"),
        "night/core": ("#FFFFFF", "#FFF2B3"),
        "night/glow": ("#C9DDB0", "#B3E64D"),
        "night/fog": ("#F4F8F0", "#16271F"),
        "night/tree": ("#A9C49B", "#010302"),
        # The lake: the range across it and its snow (by night what the
        # aurora lights), the water, and the warm band of the day's
        # nacreous cloud.
        "night/peak": ("#C2D3CB", "#06130E"),
        "night/snow": ("#FFFFFF", "#1B2E27"),
        "night/water": ("#D5E6E1", "#020705"),
        "night/pearl": ("#FFC98F", "#FFF2B3"),
        "night/aurora1": ("#1ACC4D", "#1ACC4D"),
        "night/aurora2": ("#1AB3CC", "#1AB3CC"),
        "night/aurora3": ("#8033CC", "#8033CC"),
        "night/aurora4": ("#CC4D80", "#CC4D80"),
    },
    "yuki": {
        "surface/background": ("#EDF2FA", "#14172E"),
        "surface/card": ("#FAFAFA", "#23263A"),
        "surface/input": ("#E3F2FC", "#2C3048"),
        "stroke": ("#C7D6EE", "#3E4460"),
        "shadow": ("#7887CC", "#7887CC"),
        "eyebrow": ("#4E5A9E", "#B7C0F2"),
        "text/secondary": ("#6A6F85", "#A6ACC4"),
        "accent/text": ("#5C6BBF", "#A3ADF0"),
        "accent/mark": ("#7887CC", "#8E9BE0"),
        "accent/on": ("#FFFFFF", "#14172E"),
        "semantic/success/text": ("#2F7A3C", "#8FD79A"),
        "semantic/success/accent": ("#66BA6B", "#7FCC85"),
        "semantic/caution/text": ("#8A6410", "#F2CC7A"),
        "semantic/caution/accent": ("#E0A93B", "#E8BE66"),
        "semantic/info/text": ("#3A5FA8", "#9FB6F0"),
        "semantic/info/accent": ("#5C7FD4", "#8FA8EA"),
        "semantic/danger/text": ("#B8383F", "#FF8C8C"),
        "semantic/danger/accent": ("#FF6B6B", "#FF7A7A"),
        "title/fill": ("#212121", "#EDEDED"),
        "title/stroke": ("#212121", "#0A0C1A"),
        "title/shadow": ("#E3F2FC", "#7887CC"),
        "snow/flake": ("#7887CC", "#FFFFFF"),
        "snow/frost": ("#FFFFFF", "#E3F2FC"),
        # The land outside: the far hill, the fresh snow on the near one, pines
        # and a cabin in silhouette, the moon (a low sun by day) and the
        # cabin's lit window.
        "snow/hill": ("#D5DFF3", "#1D2242"),
        "snow/drift": ("#FFFFFF", "#2B3158"),
        "snow/pine": ("#8D9CC2", "#0C0F22"),
        "snow/moon": ("#FFF1C2", "#F1F4FF"),
        "snow/window": ("#F0A93E", "#FFC766"),
    },
    "hebi": {
        "surface/background": ("#EFE9FF", "#0D0221"),
        "surface/card": ("#FFFFFF", "#150A33"),
        "surface/input": ("#F4F0FF", "#1E0F45"),
        "stroke": ("#A800A8", "#FF00FF"),
        "shadow": ("#FF00FF", "#FF00FF"),
        "eyebrow": ("#6E2E9E", "#C77DFF"),
        "text/secondary": ("#5F5878", "#B3A6CC"),
        "accent/text": ("#A800A8", "#FF5CFF"),
        "accent/mark": ("#00798A", "#00FFFF"),
        "accent/on": ("#FFFFFF", "#0D0221"),
        "semantic/success/text": ("#1E7A48", "#00FF88"),
        "semantic/success/accent": ("#00B36A", "#00FF88"),
        "semantic/caution/text": ("#8A6A00", "#FFDD00"),
        "semantic/caution/accent": ("#D9B800", "#FFDD00"),
        "semantic/info/text": ("#00798A", "#00FFFF"),
        "semantic/info/accent": ("#00A3B8", "#00FFFF"),
        "semantic/danger/text": ("#C0223F", "#FF4466"),
        "semantic/danger/accent": ("#E63356", "#FF4466"),
        "title/fill": ("#00798A", "#00FFFF"),
        "title/stroke": ("#1A1030", "#0D0221"),
        "title/shadow": ("#FF00FF", "#FF00FF"),
        "arcade/grid": ("#D9CCFF", "#1A0440"),
        "arcade/wall": ("#B08CFF", "#8800FF"),
        "arcade/border": ("#E066E0", "#FF00FF"),
        "arcade/snake": ("#00A3B8", "#00FFFF"),
        "arcade/snakeBody": ("#008B9E", "#00BBCC"),
        "arcade/food": ("#E066E0", "#FF00FF"),
        "arcade/star": ("#C7B8F5", "#FFFFFF"),
    },
    "kumo": {
        "surface/background": ("#DCEBFB", "#0D0B2B"),
        "surface/card": ("#FFFFFF", "#1A1448"),
        "surface/input": ("#EAF3FE", "#281F63"),
        "stroke": ("#FFFFFF", "#FFFFFF"),
        "shadow": ("#4A90D9", "#7B68EE"),
        "eyebrow": ("#3E5E8C", "#B8C4FF"),
        "text/secondary": ("#5A6A80", "#B3B3CC"),
        "accent/text": ("#2A6FB8", "#7FB8F0"),
        "accent/mark": ("#4A90D9", "#66D9F2"),
        "accent/on": ("#FFFFFF", "#0D0B2B"),
        "semantic/success/text": ("#2A7A55", "#66D9A0"),
        "semantic/success/accent": ("#3FAD78", "#66D9A0"),
        "semantic/caution/text": ("#8A6410", "#FFD159"),
        "semantic/caution/accent": ("#E6B040", "#FFD159"),
        "semantic/info/text": ("#5A4DB8", "#B0A3FF"),
        "semantic/info/accent": ("#7B68EE", "#9F8FFF"),
        "semantic/danger/text": ("#B83A5C", "#F2739F"),
        "semantic/danger/accent": ("#F27399", "#F2739F"),
        "title/fill": ("#14203A", "#FFFFFF"),
        "title/stroke": ("#14203A", "#05041A"),
        "title/shadow": ("#66D9F2", "#66D9F2"),
        # The sky is the ground: titles, chips and gray copy lie straight on it,
        # and the text roles sit at exactly 4.5:1 on surface/background
        # (L 0.934). So by day every sky stop is at least that light, and the
        # hour shows as hue: blue at noon, rose and peach at dusk, lavender at
        # night. Dark keeps Kumo's own deep sky for all three.
        "sky/night1": ((0.940, 0.032, 285.0), "#0D0A2B"),
        "sky/night2": ((0.972, 0.018, 285.0), "#140F40"),
        "sky/day1": ((0.938, 0.036, 245.0), "#3359B3"),
        "sky/day2": ((0.975, 0.016, 240.0), "#80B3F2"),
        "sky/sunset1": ((0.942, 0.036, 350.0), "#8C3366"),
        "sky/sunset2": ((0.955, 0.045, 70.0), "#E67340"),
        "sky/cloud": ("#FFFFFF", "#FFFFFF"),
        # White marks vanish on a pale sky: by day the stars, the moon and the
        # rain and snow are drawn in periwinkle ink.
        "sky/star": ((0.800, 0.070, 285.0), "#FFFFFF"),
        "sky/rain": ((0.740, 0.080, 250.0), "#FFFFFF"),
        "sky/sun": ("#FFD159", "#FFD159"),
        "sky/moon": ((0.840, 0.065, 285.0), "#F2F2FF"),
    },
    "jellyfish": {
        "surface/background": ("#bfe9ee", "#041a2a"),
        "surface/card": ("#f3fcfd", "#0b2b40"),
        "surface/input": ("#e3f6f8", "#113a52"),
        "stroke": ("#1f8f9c", "#4fd8e0"),
        "shadow": ("#5fd5dd", "#2fc9d3"),  # glow
        "eyebrow": ("#0f6f7a", "#9ee8ef"),
        "text/secondary": ("#4f7480", "#8fb3c4"),
        "accent/text": ("#0c7c8a", "#5fe3e0"),
        "accent/mark": ("#11a3b3", "#2fd3d8"),
        "accent/on": ("#ffffff", "#04202c"),
        "semantic/success/text": ("#1f7f4f", "#8fe6b8"),
        "semantic/success/accent": ("#2a9c66", "#6fe0a8"),
        "semantic/caution/text": ("#8a5a00", "#ffd98a"),
        "semantic/caution/accent": ("#d9962a", "#ffd166"),
        "semantic/info/text": ("#2b62b8", "#a8c8ff"),
        "semantic/info/accent": ("#3f7fd8", "#7fb4ff"),
        "semantic/danger/text": ("#c92a55", "#ff9bb0"),
        "semantic/danger/accent": ("#e0446c", "#ff6b8a"),
        "title/stroke": ("#0a3a44", "#03141f"),
        "title/shadow": ("#7fd8df", "#1f7f8a"),
        "water/deep": ("#7fd0da", "#02101c"),
        "water/shallow": ("#d6f4f7", "#0a3550"),
        "water/ray": ("#ffffff", "#7fe6f0"),
        "water/bubble": ("#ffffff", "#bff4f8"),
        "jelly/violet": ("#8b88ff", "#8b88ff"),
        "jelly/cyan": ("#58e0f5", "#58e0f5"),
        "jelly/pink": ("#ff9bdd", "#ff9bdd"),
    },
    "substancewiki": {
        # substance.wiki's own tokens (their CSS: black ground, --dc-paper ink,
        # --dc-cyan primary, --dc-signal lime, --dc-violet). The site is dark
        # only; the light side turns it inside out — their paper as the ground,
        # their black as the ink.
        "surface/background": ("#ebe8df", "#000000"),
        "surface/card": ("#f7f5ef", "#0d0e12"),
        "surface/input": ("#e0dcd0", "#181b20"),
        "stroke": ("#8a8678", "#393e46"),
        "shadow": ("#8a8678", "#393e46"),
        "eyebrow": ("#4d5f00", "#d7ff52"),
        "text/secondary": ("#5b6068", "#969ca8"),
        "accent/text": ("#0b6470", "#6ee7f2"),
        "accent/mark": ("#1298a8", "#6ee7f2"),
        "accent/on": ("#ffffff", "#0a0b0f"),
        "semantic/success/text": ("#1f7a4d", "#7ad6a5"),
        "semantic/success/accent": ("#2f9c68", "#7ad6a5"),
        "semantic/caution/text": ("#5f6b00", "#d7ff52"),
        "semantic/caution/accent": ("#8a9a10", "#d7ff52"),
        "semantic/info/text": ("#4a3bb8", "#9f8cff"),
        "semantic/info/accent": ("#6a5ae0", "#9f8cff"),
        "semantic/danger/text": ("#b8341a", "#ff8566"),
        "semantic/danger/accent": ("#e0553a", "#ff8566"),
        "title/fill": ("#0a0b0f", "#ebe8df"),
        "title/stroke": ("#0a0b0f", "#000000"),
        "title/shadow": ("#8a8678", "#393e46"),
    },
    "dosewiki": {
        # dose.wiki's own tokens (their CSS, brand hue 326, plum hue 318), oklch
        # converted with colorimetry.py. Dark is their default appearance.
        "surface/background": (
            "#fefdfe",
            "#110617",
        ),  # light: oklch(99.4% .002 326); dark: their body bg
        "surface/card": ("#faedfa", "#1f0527"),  # frosted-panel-primary / panel-base
        "surface/input": ("#f6e5f6", "#220c2a"),  # oklch(94% .03 326) / control-base
        "stroke": (
            "#e8d8e9",
            "#6c4973",
        ),  # card border: oklch(48% .13 326)/.2 and rgb(240 171 252)/.16, composited over the card
        "shadow": (
            "#ffffff",
            "#f0abfc",
        ),  # the frosted highlight along the card's top: white / fuchsia-300
        "eyebrow": ("#584560", "#bcb9be"),  # text-muted
        "text/secondary": ("#46314f", "#dcdcdc"),  # text-secondary
        "accent/text": ("#932998", "#f0abfc"),  # --theme-accent: oklch(49% .19 326) / fuchsia-300
        "accent/mark": ("#a854ab", "#f0abfc"),  # accent-soft / accent
        "accent/on": ("#ffffff", "#110617"),  # their filled button: light fuchsia with dark text
        # the semantic pairs are their dose-tier ramp: threshold, light, moderate, heavy
        "semantic/success/text": (
            "#007252",
            "#71cda7",
        ),  # oklch(58% .12 165) pushed darker so it clears 4.5 in P3 / oklch(78% .105 165)
        "semantic/success/accent": ("#0a9068", "#71cda7"),
        "semantic/caution/text": ("#9d7200", "#f0c36f"),  # oklch(58% .12 82) / oklch(84% .115 82)
        "semantic/caution/accent": ("#9d7200", "#f0c36f"),
        "semantic/info/text": ("#0e84b7", "#76c9f8"),  # oklch(58% .12 235) / oklch(80% .105 235)
        "semantic/info/accent": ("#0e84b7", "#76c9f8"),
        "semantic/danger/text": ("#b65962", "#fa979d"),  # oklch(58% .12 16) / oklch(78% .12 16)
        "semantic/danger/accent": ("#b65962", "#fa979d"),
        "title/fill": ("#351741", "#ffffff"),
        "title/stroke": ("#351741", "#110617"),
        "title/shadow": ("#e9b8ee", "#a21caf"),  # the title's fuchsia glow / fuchsia-700
        "molecule/ink": ("#932998", "#f0abfc"),  # the ring, drawn as a template at low alpha
        "halo/top": ("#9f2180", "#733f83"),  # home-glow-top / page-halo-top oklch(46% .12 318)
        "halo/left": ("#9f2180", "#744276"),  # page-halo-left oklch(46% .1 326)
        "halo/right": ("#7c3aed", "#584d8b"),  # page-halo-right oklch(46% .1 290)
        "halo/bottom": ("#7c3aed", "#d946ef"),  # home-glow-bottom
    },
    # Hanabi (花火), the co-op card game. Its five card suits are the semantic
    # pairs, as dose.wiki uses its dose-tier ramp, so a Piru warning reads in
    # colors a Hanabi player already knows. Dark is the game's own `Theme`; light
    # is invented (the valley at first light), since the game ships dark-only.
    # The wordmark's gold goes to `title/*`, as on the menu.
    "hanabi": {
        "surface/background": ("#EFEEF9", "#0F0F1F"),  # Theme.background 0.06/0.06/0.12
        "surface/card": ("#FFFFFF", "#24243D"),  # Theme.cardBackground 0.14/0.14/0.24
        "surface/input": ("#E6E5F3", "#1C1C33"),  # Theme.surface 0.11/0.11/0.20
        # Lamplight on an indigo night: the cards' hairline and glow are
        # warm, and the accent is persimmon, the color of a sodium lamp.
        # It sits between the red suit and the yellow one, a clear step from
        # each, so a button is never read as either.
        "stroke": ("#E2D6CC", "#4D4257"),
        "shadow": ("#FF9E3D", "#FF9E3D"),
        "eyebrow": ("#5B5E85", "#9AA6D9"),
        "text/secondary": ("#6A6C8C", "#A8A8C4"),
        "accent/text": ("#B8501A", "#FFAE70"),
        "accent/mark": ("#E8742E", "#FF9A4D"),
        "accent/on": ("#FFFFFF", "#1A0F0A"),
        # The five suits, in Piru's semantic order.
        "semantic/success/text": ("#1E8A3C", "#2EC752"),  # green 0.18/0.78/0.32
        "semantic/success/accent": ("#2EA34A", "#2EC752"),
        "semantic/caution/text": ("#8A6A0F", "#F2C72E"),  # yellow 0.95/0.78/0.18
        "semantic/caution/accent": ("#D9A81E", "#F2C72E"),
        # In dark mode the blue suit is too dark for copy on the night card,
        # so the lightened twin is seeded directly: letting the gate push it
        # lands 2.5% outside P3 and the catalog clips it.
        "semantic/info/text": ("#17369E", "#5788FB"),  # blue 0.22/0.42/0.95
        "semantic/info/accent": ("#1943C8", "#386BF2"),
        "semantic/danger/text": ("#C42323", "#EB3838"),  # red 0.92/0.22/0.22
        "semantic/danger/accent": ("#EB3838", "#EB3838"),
        # The menu's 76pt 花火: an orange→yellow gradient with a pulsing orange
        # glow over a red undershadow.
        "title/fill": ("#E07A1E", "#FFD24D"),
        "title/stroke": ("#1A1A2E", "#0F0F1F"),
        "title/shadow": ("#FF9E3D", "#FF9E3D"),
        # Scene only: the bursts are art at the game's full saturation, never
        # gated.
        "burst/red": ("#EB3838", "#EB3838"),
        "burst/yellow": ("#F2C72E", "#F2C72E"),
        "burst/green": ("#2EC752", "#2EC752"),
        "burst/blue": ("#386BF2", "#386BF2"),
        "burst/white": ("#E0E0F0", "#E0E0F0"),
        "burst/spark": ("#FFFFFF", "#FFFFFF"),  # the white core every burst ends on
        "burst/star": ("#8C93C4", "#FFFFFF"),
        # The valley: its lamps (amber at first light, sodium gold by night),
        # the hills and roofs as silhouettes, the powder's smoke lying over
        # it, and the smoke one shell leaves.
        "valley/lamp": ("#D9612A", "#FFB060"),
        "valley/hill": ("#A9A8C9", "#06060F"),
        "valley/haze": ("#F6F0F4", "#9A8F99"),
        "valley/smoke": ("#9C9ABF", "#8A8FB5"),
    },
    # Selenia (the natal-chart app; its source folder is named Ecliptica). Dark
    # is its own Theme; light is invented (the chart as an engraving on vellum),
    # since the app is `.preferredColorScheme(.dark)`.
    #
    # Its accent is the icon's engraved gold rather than its Theme's periwinkle,
    # which Astrelia shares (both come from Astrolabe). Gold measures 0.214 from
    # Astrelia's periwinkle, so the two skins stay distinct.
    #
    # Semantics come from its four elements, with one substitution: air
    # (#F2D980) sits 0.062 from the gold accent, so caution takes fire and
    # danger takes the chart's hard-aspect red. Tightest pair 0.126.
    "selenia": {
        "surface/background": ("#F2EBDC", "#1A1030"),  # vellum / plum night
        "surface/card": ("#FFFBF2", "#241640"),
        "surface/input": ("#EBE3D2", "#2E1B4E"),
        "stroke": ("#C9B89A", "#8A7448"),  # a gold rule, not a grey hairline
        "shadow": ("#C9A84E", "#E3C37C"),  # luminousSurface's gold glow
        "eyebrow": ("#6B5B45", "#B9A7D9"),
        "text/secondary": ("#6E6455", "#B5ACC9"),
        "accent/text": ("#8A6A1E", "#E8CE92"),
        "accent/mark": ("#A8822A", "#E3C37C"),  # the icon's engraved gold #E3C37C
        "accent/on": ("#FFFBF2", "#1A1030"),
        "semantic/success/text": ("#2E7A46", "#80D98C"),  # earth 0.5/0.85/0.55
        "semantic/success/accent": ("#3E9457", "#80D98C"),
        # Light gates the gold accent to a brown (#856618); fire has to run
        # redder than the app's own orange to clear it (0.073 -> 0.132).
        "semantic/caution/text": ("#BF3F1E", "#FF8066"),  # fire 1.0/0.5/0.4
        "semantic/caution/accent": ("#D9552A", "#FF8066"),
        "semantic/info/text": ("#2A5FA8", "#80BFFF"),  # water 0.5/0.75/1.0
        "semantic/info/accent": ("#3D7AC4", "#80BFFF"),
        "semantic/danger/text": ("#BE1A70", "#EE3D6E"),  # the hard-aspect red
        "semantic/danger/accent": ("#EE3D6E", "#EE3D6E"),
        "title/fill": ("#4A3A1E", "#E3C37C"),
        "title/stroke": ("#4A3A1E", "#0D0A1A"),
        "title/shadow": ("#C9A84E", "#E3C37C"),
        # Scene only — the engraved wheel and its dome.
        "wheel/ink": ("#8A6A1E", "#C9B27A"),  # the engraved rule
        "wheel/ring": ("#C9B89A", "#8A7448"),  # the concentric rings
        "wheel/air": ("#B08A20", "#F2D980"),  # air, which is not a semantic here
        "wheel/star": ("#9A8C74", "#E8E4F5"),
    },
    # The vanity skins below are seeded in Oklch (L, C, h).
    #
    # Gatsby: black lacquer and champagne gold, a night photograph behind
    # everything. The semantics are jewels — emerald, amber, ruby, sapphire —
    # with amber pushed toward orange (h 45) so it holds clear of the gold
    # accent (h 86) and short of the ruby (h 18). Light is ivory card stock with black ink.
    "gatsby": {
        "surface/background": ((0.955, 0.014, 88.0), (0.145, 0.006, 80.0)),
        "surface/card": ((0.988, 0.008, 90.0), (0.195, 0.010, 80.0)),
        "surface/input": ((0.930, 0.018, 88.0), (0.235, 0.014, 80.0)),
        "stroke": ((0.640, 0.100, 84.0), (0.720, 0.105, 86.0)),  # a gold rule
        "shadow": ((0.760, 0.120, 88.0), (0.860, 0.100, 92.0)),  # the frosted top highlight
        "eyebrow": ((0.450, 0.060, 80.0), (0.820, 0.075, 88.0)),
        "text/secondary": ((0.480, 0.018, 80.0), (0.760, 0.018, 85.0)),
        "accent/text": ((0.500, 0.100, 82.0), (0.850, 0.110, 88.0)),
        "accent/mark": ((0.640, 0.125, 85.0), (0.790, 0.125, 86.0)),
        "accent/on": ((0.988, 0.008, 90.0), (0.160, 0.008, 80.0)),
        "semantic/success/text": ((0.500, 0.110, 162.0), (0.790, 0.130, 162.0)),  # emerald
        "semantic/success/accent": ((0.580, 0.130, 162.0), (0.760, 0.140, 162.0)),
        "semantic/caution/text": ((0.540, 0.155, 45.0), (0.760, 0.150, 48.0)),  # amber
        "semantic/caution/accent": ((0.630, 0.170, 45.0), (0.740, 0.160, 48.0)),
        "semantic/info/text": ((0.480, 0.130, 258.0), (0.760, 0.100, 255.0)),  # sapphire
        "semantic/info/accent": ((0.560, 0.150, 258.0), (0.700, 0.130, 258.0)),
        "semantic/danger/text": ((0.520, 0.190, 18.0), (0.700, 0.180, 18.0)),  # ruby
        "semantic/danger/accent": ((0.600, 0.210, 18.0), (0.650, 0.210, 18.0)),
        "title/fill": ((0.200, 0.012, 80.0), (0.870, 0.110, 90.0)),
        "title/stroke": ((0.200, 0.012, 80.0), (0.120, 0.006, 80.0)),
        "title/shadow": ((0.760, 0.120, 88.0), (0.780, 0.130, 86.0)),
        # Scene and buttons only: the foil ramp a gilded button is cut from,
        # darkest to brightest, and the ink set on it. The same in both modes —
        # metal does not change with the room.
        "gilt/deep": ((0.600, 0.105, 78.0), (0.600, 0.105, 78.0)),
        "gilt/mid": ((0.760, 0.125, 86.0), (0.760, 0.125, 86.0)),
        "gilt/bright": ((0.930, 0.085, 96.0), (0.930, 0.085, 96.0)),
        "gilt/shine": ((0.985, 0.035, 100.0), (0.985, 0.035, 100.0)),
        "gilt/ink": ((0.220, 0.030, 70.0), (0.220, 0.030, 70.0)),
    },
    # Irie: Kingston velvet. A deep emerald ground, rasta gold foil, and the
    # red / gold / green tricolor as a pinstripe. The tricolor is the semantic
    # set — red danger, green success — with caution an orange (h 55) so it
    # holds clear of the gold accent (h 95), and info a lagoon teal.
    "irie": {
        "surface/background": ((0.955, 0.024, 112.0), (0.175, 0.040, 162.0)),
        "surface/card": ((0.988, 0.012, 110.0), (0.220, 0.048, 160.0)),
        "surface/input": ((0.930, 0.030, 112.0), (0.265, 0.056, 158.0)),
        "stroke": ((0.640, 0.120, 92.0), (0.780, 0.140, 92.0)),  # a gold hairline
        "shadow": ((0.700, 0.140, 150.0), (0.600, 0.160, 150.0)),  # the green glow
        "eyebrow": ((0.420, 0.090, 150.0), (0.840, 0.140, 95.0)),
        "text/secondary": ((0.470, 0.040, 150.0), (0.770, 0.040, 150.0)),
        "accent/text": ((0.500, 0.110, 90.0), (0.880, 0.160, 95.0)),
        "accent/mark": ((0.660, 0.150, 92.0), (0.830, 0.170, 93.0)),
        "accent/on": ((0.988, 0.012, 110.0), (0.175, 0.040, 162.0)),
        "semantic/success/text": ((0.490, 0.140, 146.0), (0.800, 0.180, 146.0)),
        "semantic/success/accent": ((0.580, 0.170, 146.0), (0.760, 0.190, 146.0)),
        "semantic/caution/text": ((0.550, 0.150, 50.0), (0.770, 0.150, 55.0)),
        "semantic/caution/accent": ((0.640, 0.170, 50.0), (0.750, 0.160, 55.0)),
        "semantic/info/text": ((0.480, 0.100, 225.0), (0.780, 0.100, 222.0)),
        "semantic/info/accent": ((0.560, 0.110, 225.0), (0.730, 0.110, 222.0)),
        "semantic/danger/text": ((0.520, 0.200, 27.0), (0.700, 0.190, 27.0)),
        "semantic/danger/accent": ((0.600, 0.220, 27.0), (0.650, 0.220, 27.0)),
        "title/fill": ((0.330, 0.090, 152.0), (0.880, 0.160, 95.0)),
        "title/stroke": ((0.200, 0.050, 155.0), (0.120, 0.030, 160.0)),
        "title/shadow": ((0.820, 0.150, 93.0), (0.560, 0.160, 150.0)),
        "gilt/deep": ((0.640, 0.135, 84.0), (0.640, 0.135, 84.0)),
        "gilt/mid": ((0.800, 0.160, 92.0), (0.800, 0.160, 92.0)),
        "gilt/bright": ((0.935, 0.120, 100.0), (0.935, 0.120, 100.0)),
        "gilt/shine": ((0.985, 0.050, 104.0), (0.985, 0.050, 104.0)),
        "gilt/ink": ((0.200, 0.050, 150.0), (0.200, 0.050, 150.0)),
        # Scene only: the tricolor pinstripe and the embossed leaves, art at full
        # saturation, never gated.
        "stripe/red": ((0.580, 0.210, 27.0), (0.620, 0.220, 27.0)),
        "stripe/gold": ((0.820, 0.165, 92.0), (0.860, 0.170, 93.0)),
        "stripe/green": ((0.560, 0.160, 148.0), (0.620, 0.180, 148.0)),
        "leaf/shade": ((0.900, 0.045, 135.0), (0.215, 0.055, 158.0)),
        "leaf/light": ((0.860, 0.065, 140.0), (0.290, 0.075, 152.0)),
    },
    # Kaleidoscope: a grape night and a pink pearl day. The scene's light is
    # not here: it goes round the whole hue wheel and is computed from Oklch
    # in `KaleidoscopeLight`. The semantic set is fruit, spread round the
    # wheel clear of the pink accent: blood orange danger, lemon caution, kiwi
    # success, blueberry info. The accent and the danger are the closest pair
    # (0.12 to 0.13 Oklab dE on text, as Hanabi's accent and blue suit are).
    # Glyph: the author's Glyph Garden theme for Discord
    # (`~/Developer/tools/glyph-garden-theme`, `src/theme.css` and the ink
    # palette `P` in `src/flowers.js`), on the bracketed panels of ely.pink's
    # glyph world. Near-black, iris lilac leading the accents, the theme's own
    # status colors as the semantic pairs. Dark is the theme's tokens; it has
    # no light side, so that one is made here: the same garden pressed on pale
    # paper, every ink brought down until it reads there (`_pressed`).
    "glyph": {
        "surface/background": ((0.945, 0.016, 320), "#09070A"),  # --gg-bg-4
        # A panel has no fill: the card is the ground itself, and its corner
        # brackets are what says where it is.
        "surface/card": ((0.945, 0.016, 320), "#09070A"),
        "surface/input": ((0.910, 0.024, 320), "#140E15"),
        "stroke": ((0.640, 0.085, 300), "#7F7596"),  # --gg-br, iris-pale, at the theme's strength
        "shadow": ((0.600, 0.160, 295), "#A995F5"),  # --gg-iris
        "eyebrow": ((0.450, 0.150, 295), "#CFBFFF"),  # --gg-accent-1
        "text/secondary": ((0.480, 0.035, 340), "#B3A0AA"),  # --gg-text-4
        "accent/text": ((0.450, 0.170, 295), "#CFBFFF"),  # --gg-accent-1, links: iris lilac
        "accent/mark": ((0.560, 0.180, 295), "#A995F5"),  # --gg-iris, the lead accent
        "accent/on": ("#FFFFFF", "#14090E"),  # --gg-text-on-light
        "semantic/success/text": ((0.450, 0.100, 165), "#72D8AB"),  # --gg-green-1
        "semantic/success/accent": ((0.560, 0.110, 165), "#46BE8C"),  # --gg-green-2, the stems
        "semantic/caution/text": ((0.470, 0.100, 70), "#FFD9AA"),  # --gg-yellow-1
        "semantic/caution/accent": ((0.640, 0.130, 70), "#FFC27A"),  # --gg-yellow-2, the anthers
        "semantic/info/text": ((0.450, 0.130, 275), "#BCC7FF"),  # --gg-blue-1
        "semantic/info/accent": ((0.560, 0.140, 275), "#93A9F5"),  # --gg-blue-2
        "semantic/danger/text": ((0.480, 0.200, 18), "#FF6F86"),  # --gg-red-1
        "semantic/danger/accent": ((0.580, 0.220, 18), "#FF4562"),  # --gg-red-2
        "title/fill": ((0.270, 0.050, 320), "#F3E1E8"),  # --gg-text-2
        "title/stroke": ((0.270, 0.050, 320), "#09070A"),
        "title/shadow": ((0.600, 0.160, 295), "#A995F5"),
        # Scene only: the theme's inks.
        **{f"garden/{name}": (_pressed(hexv), hexv) for name, hexv in _GARDEN_INKS.items()},
    },
    "kaleidoscope": {
        "surface/background": ((0.960, 0.025, 345.0), (0.165, 0.050, 305.0)),
        "surface/card": ((0.990, 0.010, 345.0), (0.225, 0.060, 305.0)),
        "surface/input": ((0.935, 0.030, 340.0), (0.275, 0.065, 305.0)),
        "stroke": ((0.700, 0.110, 330.0), (0.580, 0.160, 320.0)),  # an orchid hairline
        "shadow": ((0.780, 0.160, 345.0), (0.700, 0.250, 340.0)),  # the soft surface's glow
        "eyebrow": ((0.450, 0.140, 305.0), (0.830, 0.100, 310.0)),  # grape
        "text/secondary": ((0.480, 0.035, 320.0), (0.780, 0.040, 320.0)),
        "accent/text": ((0.500, 0.200, 352.0), (0.830, 0.150, 350.0)),  # dragonfruit
        "accent/mark": ((0.610, 0.240, 352.0), (0.730, 0.220, 352.0)),
        "accent/on": ((0.990, 0.010, 345.0), (0.165, 0.050, 305.0)),
        "semantic/success/text": ((0.520, 0.140, 142.0), (0.830, 0.170, 140.0)),  # kiwi
        "semantic/success/accent": ((0.600, 0.160, 142.0), (0.790, 0.180, 140.0)),
        "semantic/caution/text": ((0.530, 0.115, 95.0), (0.870, 0.150, 98.0)),  # lemon
        "semantic/caution/accent": ((0.700, 0.140, 95.0), (0.840, 0.160, 98.0)),
        "semantic/info/text": ((0.490, 0.150, 250.0), (0.770, 0.120, 245.0)),  # blueberry
        "semantic/info/accent": ((0.570, 0.170, 250.0), (0.700, 0.150, 248.0)),
        "semantic/danger/text": ((0.530, 0.190, 30.0), (0.750, 0.170, 32.0)),  # blood orange
        "semantic/danger/accent": ((0.610, 0.220, 30.0), (0.680, 0.210, 30.0)),
        "title/fill": ((0.320, 0.130, 320.0), (0.940, 0.070, 345.0)),
        "title/stroke": ((0.200, 0.050, 310.0), (0.120, 0.030, 305.0)),
        # The title sits straight on the glass in a thin storybook face: its
        # halo is the ground's own tone, to clear the glass from around it.
        "title/shadow": ((0.985, 0.015, 345.0), (0.150, 0.070, 305.0)),
        # The glazed cards' rim, at full saturation and never gated. Paler by
        # day.
        "glass/grape": ((0.740, 0.130, 300.0), (0.600, 0.250, 300.0)),
        "glass/dragonfruit": ((0.780, 0.150, 350.0), (0.720, 0.250, 350.0)),
        "glass/mango": ((0.870, 0.110, 65.0), (0.860, 0.165, 60.0)),
        "glass/orchid": ((0.760, 0.150, 328.0), (0.690, 0.260, 328.0)),
    },
}

TEXT_ROLES = {
    "eyebrow",
    "text/secondary",
    "accent/text",
    "semantic/success/text",
    "semantic/caution/text",
    "semantic/info/text",
    "semantic/danger/text",
}
MARK_ROLES = {
    "accent/mark",
    "semantic/success/accent",
    "semantic/caution/accent",
    "semantic/info/accent",
    "semantic/danger/accent",
}


def seed_rgb(seed):
    """A seed is hex (the skins ported from an app's own values) or an Oklch
    (L, C, h) tuple (skins authored here)."""
    if isinstance(seed, str):
        return hex_to_rgb(seed)
    return oklch_to_rgb(fit_chroma(tuple(seed)))


def gate(lch, bg, floor, darken):
    """Move L until wcag(fg, bg) >= floor. darken=True lowers L (light mode)."""
    L, C, h = lch
    for _ in range(200):
        rgb = oklch_to_rgb(fit_chroma((L, C, h)))
        if wcag_ratio(rgb, bg) >= floor:
            return (L, C, h), rgb
        L += -0.005 if darken else 0.005
        if not 0 < L < 1:
            break
    return (L, C, h), oklch_to_rgb(fit_chroma((L, C, h)))


with open(PALETTE_PATH) as f:
    out = json.load(f)
report = []
for skin, tokens in SKINS.items():
    entry = {}
    for mode_i, mode in enumerate(("light", "dark")):
        card = seed_rgb(tokens["surface/card"][mode_i])
        bg = seed_rgb(tokens["surface/background"][mode_i])
        darken = mode == "light"
        for name, pair in tokens.items():
            rgb = seed_rgb(pair[mode_i])
            lch = oklch(rgb)
            if name in TEXT_ROLES:
                lch, rgb = gate(lch, card, TEXT, darken)
                lch, rgb = gate(lch, bg, TEXT, darken)
            elif name in MARK_ROLES:
                lch, rgb = gate(lch, card, MARK, darken)
            elif name == "accent/on":
                acc = oklch_to_rgb(fit_chroma(oklch(seed_rgb(tokens["accent/text"][mode_i]))))
                r = wcag_ratio(rgb, acc)
                report.append(f"  {skin} {mode} accent/on on accent/text = {r:.2f}")
            entry.setdefault(name, {})[mode] = [round(x, 5) for x in lch]
            if name in TEXT_ROLES or name in MARK_ROLES:
                report.append(
                    f"  {skin} {mode} {name:26s} {rgb_to_hex(rgb)} card {wcag_ratio(rgb, card):.2f} bg {wcag_ratio(rgb, bg):.2f}"
                )
    out["skins"][skin] = entry

# ely.pink's tokens are the site's own, hand-tuned against the card; push only its text
# roles' L until they also clear the page background, as the other skins are gated.
ely = out["skins"]["elypink"]
for mode in ("light", "dark"):
    card = oklch_to_rgb(fit_chroma(tuple(ely["surface/card"][mode])))
    bg = oklch_to_rgb(fit_chroma(tuple(ely["surface/background"][mode])))
    for name in TEXT_ROLES:
        lch = tuple(ely[name][mode])
        lch, rgb = gate(lch, card, TEXT, mode == "light")
        lch, rgb = gate(lch, bg, TEXT, mode == "light")
        ely[name][mode] = [round(x, 5) for x in lch]
        report.append(
            f"  elypink {mode} {name:26s} {rgb_to_hex(rgb)} card {wcag_ratio(rgb, card):.2f} bg {wcag_ratio(rgb, bg):.2f}"
        )
with open(PALETTE_PATH, "w") as f:
    json.dump(out, f, indent=1)
    f.write("\n")
print("\n".join(report))
