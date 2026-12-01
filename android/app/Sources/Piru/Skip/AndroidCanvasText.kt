// Text for the Canvas stand-in (Android/SwiftUI/Canvas+Android.swift). A canvas label is a
// string with its font as values; this file turns the values into the text style SkipUI gives
// a `Text` in that font, measures the label for the renderer while it records, and lays it out
// again for the node that draws it. Both go through one TextMeasurer, whose cache makes the
// second layout a lookup.
package piru.module

import android.content.Context
import android.os.Build
import androidx.compose.material3.Typography
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.font.createFontFamilyResolver
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp
import skip.foundation.ProcessInfo

class AndroidCanvasText {
    companion object {
        /// The theme's type scale, which a text style font is cut from. The canvas node sets
        /// it from the composition it draws in.
        @Volatile
        var typography = Typography()
            set(value) {
                if (field !== value) {
                    field = value
                    typographyGeneration++
                }
            }

        /// How many type scales the canvas has been drawn for. A decoded label holds the
        /// layout it was measured with, so a new type scale means the canvas is drawn anew:
        /// the composer keys the decoded drawing on this.
        @Volatile
        var typographyGeneration = 0
            private set

        private val context: Context get() = ProcessInfo.processInfo.androidContext

        /// What the system's Bold Text setting adds to every font weight.
        private val fontWeightAdjustment: Int
            get() = if (Build.VERSION.SDK_INT >= 31) context.resources.configuration.fontWeightAdjustment else 0

        private var kept: Pair<Int, TextMeasurer>? = null

        /// One measurer for as long as Bold Text holds: a font resolver reads the setting when
        /// it is made, so a change of it takes a new resolver.
        private val measurer: TextMeasurer
            @Synchronized get() {
                val adjustment = fontWeightAdjustment
                kept?.let { if (it.first == adjustment) return it.second }
                return TextMeasurer(createFontFamilyResolver(context), Density(context), LayoutDirection.Ltr, 1024)
                    .also { kept = Pair(adjustment, it) }
            }

        /// What a label's measurements hold for, as "density,scale,adjustment": pixels per
        /// point, how far the user's text size scales a font, and what Bold Text adds to a weight.
        @JvmStatic
        fun displayMetrics(): String {
            val resources = context.resources
            return "${resources.displayMetrics.density},${resources.configuration.fontScale},$fontWeightAdjustment"
        }

        /// The label's width, height and first baseline in points, as "width,height,baseline".
        /// `maxWidth` is the width it truncates at, or 0 for none; `rightToLeft` is 1 in a canvas
        /// whose layout runs from the right edge.
        @JvmStatic
        fun measure(
            string: String, kind: Double, value: Double, weight: Double, design: Double, maxWidth: Double, rightToLeft: Double,
        ): String {
            val density = Density(context)
            val style = style(kind.toInt(), value.toFloat(), weight.toInt(), design.toInt())
            val direction = if (rightToLeft != 0.0) LayoutDirection.Rtl else LayoutDirection.Ltr
            val layout = layout(string, style, (maxWidth * density.density).toFloat(), density, direction)
            val scale = density.density
            return "${layout.size.width / scale},${layout.size.height / scale},${layout.firstBaseline / scale}"
        }

        /// One line of text, cut with an ellipsis at `maxWidth` pixels when that is above 0.
        fun layout(string: String, style: TextStyle, maxWidth: Float, density: Density, direction: LayoutDirection): TextLayoutResult {
            val constraints = if (maxWidth > 0f) Constraints(maxWidth = maxWidth.toInt().coerceAtLeast(1)) else Constraints()
            return measurer.measure(
                text = string,
                style = style,
                overflow = TextOverflow.Ellipsis,
                softWrap = false,
                maxLines = 1,
                constraints = constraints,
                layoutDirection = direction,
                density = density,
            )
        }

        /// The style SkipUI's `Text` takes from a font: `Font.system(size:weight:design:)` for
        /// kind 0 with `value` the size, or the text style numbered `value` for kind 1, with the
        /// weight and design set over it when their code names one.
        fun style(kind: Int, value: Float, weight: Int, design: Int): TextStyle {
            var style = if (kind == 0) TextStyle(fontSize = value.sp) else textStyle(value.toInt())
            fontWeight(weight)?.let { style = style.copy(fontWeight = it) }
            fontFamily(design)?.let { style = style.copy(fontFamily = it) }
            return style.copy(lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.Both))
        }

        /// SwiftUI's text styles on Material's type scale, as SkipUI's `Font` maps them.
        private fun textStyle(code: Int): TextStyle {
            val type = typography
            return when (code) {
                0 -> adjust(type.titleLarge, 10f)
                1 -> adjust(type.headlineMedium, -2f)
                2 -> adjust(type.headlineSmall, -4f)
                3 -> adjust(type.headlineSmall, -6f)
                4 -> type.titleMedium
                5 -> type.titleSmall
                6 -> type.bodyLarge
                7 -> adjust(type.bodyMedium, 1f)
                8 -> type.bodySmall
                9 -> adjust(type.bodySmall, -0.75f)
                10 -> adjust(type.bodySmall, -1f)
                else -> type.bodyMedium
            }
        }

        private fun adjust(style: TextStyle, amount: Float): TextStyle {
            val lineHeight = if (style.lineHeight == TextUnit.Unspecified) style.lineHeight else (style.lineHeight.value + amount).sp
            return style.copy(fontSize = (style.fontSize.value + amount).sp, lineHeight = lineHeight)
        }

        private fun fontWeight(code: Int): FontWeight? = when (code) {
            -3 -> FontWeight.Thin
            -2 -> FontWeight.ExtraLight
            -1 -> FontWeight.Light
            0 -> FontWeight.Normal
            1 -> FontWeight.Medium
            2 -> FontWeight.SemiBold
            3 -> FontWeight.Bold
            4 -> FontWeight.ExtraBold
            5 -> FontWeight.Black
            else -> null
        }

        private fun fontFamily(code: Int): FontFamily? = when (code) {
            0 -> FontFamily.Default
            1 -> FontFamily.Serif
            2 -> FontFamily.SansSerif
            3 -> FontFamily.Monospace
            else -> null
        }
    }
}
