// The Compose side of the Canvas stand-in (Android/SwiftUI/Canvas+Android.swift): one node that
// replays a run of the renderer's fills, strokes and labels. The program is the numbers
// CanvasDrawing wrote, in points; its layout is documented there. Colors arrive as SkipUI colors
// and resolve here, in composition, where the theme and the asset catalog are in reach.
package piru.module

import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.Shader
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.SweepGradientShader
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.DrawStyle
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.drawText
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import java.nio.ByteBuffer
import java.nio.ByteOrder
import skip.ui.ComposeContext
import skip.ui.ContentComposer

class AndroidCanvasComposer(
    bridgedProgram: Any,
    bridgedColors: Any,
    bridgedPaths: Any,
    bridgedStrings: Any,
    private val width: Double,
    private val height: Double,
    private val blends: Boolean,
) : ContentComposer {
    private val program: FloatArray = (bridgedProgram as ByteArray).let { bytes ->
        val buffer = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer()
        FloatArray(buffer.remaining()).also { buffer.get(it) }
    }
    private val colors = (bridgedColors as List<*>).map { it as skip.ui.Color }
    private val paths = (bridgedPaths as List<*>).map { it as skip.ui.Path }
    private val strings = (bridgedStrings as List<*>).map { it as String }

    @Composable
    override fun Compose(context: ComposeContext) {
        val palette = colors.map { it.asComposeColor() }
        AndroidCanvasText.typography = MaterialTheme.typography
        var modifier = context.modifier.requiredSize(width.dp, height.dp)
        if (blends) {
            // A blend against the canvas's own earlier draws needs them in a layer of their own.
            modifier = modifier.graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
        }
        // The density and the direction as values: the text measurer keeps layouts by them,
        // and the scope the drawing is decoded in is one object whose font scale changes
        // under it.
        val density = LocalDensity.current
        val direction = LocalLayoutDirection.current
        // The drawing is decoded once and kept while it is the same one. SkipUI rebuilds a
        // canvas whenever the view around it is evaluated again — a tab switch, a navigation
        // push, the clock's tick — and decoding it again rebuilds every path as a Compose
        // path and lays every label out again. The timeline's strip is hundreds of canvases,
        // so that is the cost of a frame. The key is the drawing itself, so a canvas that
        // draws the same picture keeps the form it was decoded into.
        val draws = remember(CanvasKey(program, palette, paths, strings, density, direction)) {
            Decoder(program, palette, paths, strings, density, direction).draws()
        }
        val painting = remember(draws) {
            Modifier.drawWithCache {
                onDrawBehind {
                    // A canvas shows nothing past its edges, which the strip's tiles rely on.
                    clipRect {
                        for (draw in draws) {
                            draw.paint(this)
                        }
                    }
                }
            }
        }
        Spacer(modifier = modifier.then(painting))
    }
}

/**
 * What a canvas holds, as the key its decoded form is kept under: the program, the colors it
 * names, the strings it holds, the paths it points at, and the metrics it is drawn for. Two
 * canvases with the same key draw the same picture, so the second one keeps the first one's
 * decoded paths and text layouts.
 *
 * The type scale is part of it through [AndroidCanvasText.typographyGeneration]: a decoded
 * label holds the layout it was measured with, so a new type scale means a new decoding.
 */
private class CanvasKey(
    private val program: FloatArray,
    private val palette: List<Color>,
    private val paths: List<skip.ui.Path>,
    private val strings: List<String>,
    private val density: Density,
    private val direction: LayoutDirection,
) {
    /** Read when the key is made, so a new type scale is a new key. */
    private val typography: Int = AndroidCanvasText.typographyGeneration

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        val that = other as? CanvasKey ?: return false
        return program.contentEquals(that.program) &&
            palette == that.palette &&
            paths == that.paths &&
            strings == that.strings &&
            density == that.density &&
            direction == that.direction &&
            typography == that.typography
    }

    override fun hashCode(): Int {
        var result = program.contentHashCode()
        result = 31 * result + palette.hashCode()
        result = 31 * result + paths.hashCode()
        result = 31 * result + strings.hashCode()
        result = 31 * result + density.hashCode()
        result = 31 * result + direction.hashCode()
        result = 31 * result + typography
        return result
    }
}

private abstract class Draw(private val clip: Path?) {
    fun paint(scope: DrawScope) {
        if (clip == null) {
            draw(scope)
        } else {
            scope.clipPath(clip) { draw(this) }
        }
    }

    protected abstract fun draw(scope: DrawScope)
}

private class PathDraw(
    val path: Path,
    val color: Color,
    val brush: Brush?,
    val alpha: Float,
    val style: DrawStyle,
    val blendMode: BlendMode,
    clip: Path?,
) : Draw(clip) {
    override fun draw(scope: DrawScope) {
        if (brush == null) {
            scope.drawPath(path, color, alpha, style, blendMode = blendMode)
        } else {
            scope.drawPath(path, brush, alpha, style, blendMode = blendMode)
        }
    }
}

/**
 * A rectangle whose corners are quarter ellipses of one radius: a rectangle, rounded rectangle,
 * capsule or ellipse. Compose draws these as figures, which the renderer fills and strokes
 * without building a path's geometry.
 */
private class RoundRectDraw(
    val rect: Rect,
    val radius: CornerRadius,
    val color: Color,
    val brush: Brush?,
    val alpha: Float,
    val style: DrawStyle,
    val blendMode: BlendMode,
    clip: Path?,
) : Draw(clip) {
    override fun draw(scope: DrawScope) {
        if (brush == null) {
            scope.drawRoundRect(color, rect.topLeft, rect.size, radius, style, alpha, blendMode = blendMode)
        } else {
            scope.drawRoundRect(brush, rect.topLeft, rect.size, radius, alpha, style, blendMode = blendMode)
        }
    }
}

/** A label with its anchor on `anchor`, turned about it; `offset` leads from there to its top left. */
private class TextDraw(
    val layout: TextLayoutResult,
    val color: Color,
    val alpha: Float,
    val anchor: Offset,
    val offset: Offset,
    val degrees: Float,
    val blendMode: BlendMode,
    clip: Path?,
) : Draw(clip) {
    override fun draw(scope: DrawScope) {
        // Whole pixels, where Compose lays a text out as a view.
        val topLeft = Offset(Math.round(anchor.x + offset.x).toFloat(), Math.round(anchor.y + offset.y).toFloat())
        if (degrees == 0f) {
            scope.drawText(layout, color, topLeft, alpha, blendMode = blendMode)
        } else {
            scope.rotate(degrees, anchor) { drawText(layout, color, topLeft, alpha, blendMode = blendMode) }
        }
    }
}

/** Reads a program front to back; every length is scaled from points to pixels as it is read. */
private class Decoder(
    private val program: FloatArray,
    private val palette: List<Color>,
    private val paths: List<skip.ui.Path>,
    private val strings: List<String>,
    private val density: Density,
    private val direction: LayoutDirection,
) {
    private val scale = density.density
    private var position = 0
    private var color = Color.Transparent
    private var brush: Brush? = null

    private fun number(): Float = program[position++]
    private fun count(): Int = number().toInt()
    private fun length(): Float = number() * scale
    private fun point(): Offset = Offset(length(), length())
    private fun color(): Color = palette.getOrElse(count()) { Color.Transparent }

    fun draws(): List<Draw> {
        val draws = ArrayList<Draw>()
        var alpha = 1f
        var clip: Path? = null
        var blendMode = BlendMode.SrcOver
        while (position < program.size) {
            when (count()) {
                1 -> alpha = number()
                2 -> clip = null
                3 -> clip = path()
                4 -> blendMode = blendMode(count())
                5 -> {
                    val evenOdd = count() == 1
                    shading()
                    draws.add(figure(Fill, evenOdd, alpha, blendMode, clip))
                }
                6 -> {
                    val width = length()
                    val cap = when (count()) {
                        1 -> StrokeCap.Round
                        2 -> StrokeCap.Square
                        else -> StrokeCap.Butt
                    }
                    val join = when (count()) {
                        1 -> StrokeJoin.Round
                        2 -> StrokeJoin.Bevel
                        else -> StrokeJoin.Miter
                    }
                    val miter = number()
                    val phase = length()
                    var dashes = FloatArray(count()) { length() }
                    // An odd pattern repeats to make its on and off lengths pair up.
                    if (dashes.size % 2 == 1) dashes += dashes
                    val effect = if (dashes.any { it > 0f }) PathEffect.dashPathEffect(dashes, phase) else null
                    shading()
                    draws.add(figure(Stroke(width, miter, cap, join, effect), false, alpha, blendMode, clip))
                }
                7 -> {
                    val string = strings.getOrElse(count()) { "" }
                    val anchor = point()
                    val offset = point()
                    val degrees = number()
                    val maxWidth = length()
                    val style = AndroidCanvasText.style(count(), number(), count(), count())
                    val layout = AndroidCanvasText.layout(string, style, maxWidth, density, direction)
                    draws.add(TextDraw(layout, color(), alpha, anchor, offset, degrees, blendMode, clip))
                }
                else -> return draws
            }
        }
        return draws
    }

    /** Sets `color`, and `brush` for a gradient. */
    private fun shading() {
        brush = null
        when (count()) {
            0 -> color = color()
            1 -> {
                val start = point()
                val end = point()
                val stops = stops()
                brush = if (stops.isEmpty()) null else Brush.linearGradient(colorStops = stops, start = start, end = end)
                color = Color.Transparent
            }
            2 -> {
                val center = point()
                val startRadius = length()
                val endRadius = length()
                // Compose's radial gradient starts at its center: the stops move outward to
                // begin at the start radius.
                val stops = stops().map { (location, color) ->
                    (if (endRadius > 0f) (startRadius + location * (endRadius - startRadius)) / endRadius else location) to color
                }.toTypedArray()
                brush = if (stops.isEmpty() || endRadius <= 0f) null else Brush.radialGradient(colorStops = stops, center = center, radius = endRadius)
                if (brush == null) color = stops.lastOrNull()?.second ?: Color.Transparent
            }
            3 -> {
                val center = point()
                val degrees = number()
                val stops = stops()
                brush = if (stops.isEmpty()) null else SweepBrush(center, degrees, stops)
                color = Color.Transparent
            }
        }
    }

    private fun stops(): Array<Pair<Float, Color>> {
        return Array(count()) {
            val color = color()
            number() to color
        }
    }

    private fun path(): Path {
        if (count() == 1) {
            return paths[count()].asComposePath(density)
        }
        return elements().path()
    }

    /** The next path with the shading just read, as the figure it traces or as the path. */
    private fun figure(style: DrawStyle, evenOdd: Boolean, alpha: Float, blendMode: BlendMode, clip: Path?): Draw {
        if (count() == 1) {
            val path = paths[count()].asComposePath(density)
            if (evenOdd) path.fillType = PathFillType.EvenOdd
            return PathDraw(path, color, brush, alpha, style, blendMode, clip)
        }
        val elements = elements()
        elements.roundRect()?.let { (rect, radius) ->
            return RoundRectDraw(rect, radius, color, brush, alpha, style, blendMode, clip)
        }
        val path = elements.path()
        if (evenOdd) path.fillType = PathFillType.EvenOdd
        return PathDraw(path, color, brush, alpha, style, blendMode, clip)
    }

    private fun elements(): Elements {
        val verbs = IntArray(count())
        var points = FloatArray(verbs.size * 6)
        var used = 0
        for (index in verbs.indices) {
            val verb = count()
            verbs[index] = verb
            val numbers = when (verb) {
                0, 1 -> 2
                2 -> 4
                3 -> 6
                else -> 0
            }
            repeat(numbers) { points[used++] = length() }
        }
        return Elements(verbs, points)
    }

    private fun blendMode(code: Int): BlendMode = when (code) {
        1 -> BlendMode.Multiply
        2 -> BlendMode.Screen
        3 -> BlendMode.Overlay
        4 -> BlendMode.Darken
        5 -> BlendMode.Lighten
        6 -> BlendMode.Plus
        7 -> BlendMode.Softlight
        8 -> BlendMode.Hardlight
        9 -> BlendMode.ColorDodge
        10 -> BlendMode.ColorBurn
        11 -> BlendMode.Color
        12 -> BlendMode.Difference
        13 -> BlendMode.DstOut
        14 -> BlendMode.DstIn
        15 -> BlendMode.SrcAtop
        16 -> BlendMode.DstOver
        else -> BlendMode.SrcOver
    }
}

/** A path's elements as read: each verb (0 move, 1 line, 2 quad, 3 cubic, 4 close) and its points in pixels. */
private class Elements(private val verbs: IntArray, private val points: FloatArray) {
    fun path(): Path {
        val path = Path()
        var at = 0
        for (verb in verbs) {
            when (verb) {
                0 -> path.moveTo(points[at], points[at + 1])
                1 -> path.lineTo(points[at], points[at + 1])
                2 -> path.quadraticBezierTo(points[at], points[at + 1], points[at + 2], points[at + 3])
                3 -> path.cubicTo(points[at], points[at + 1], points[at + 2], points[at + 3], points[at + 4], points[at + 5])
                4 -> path.close()
            }
            at += when (verb) {
                0, 1 -> 2
                2 -> 4
                3 -> 6
                else -> 0
            }
        }
        return path
    }

    /**
     * The upright rectangle and corner radius the elements trace, when they are one closed
     * figure as SkipSwiftUI writes a rectangle, rounded rectangle, capsule or ellipse: clockwise
     * from the top edge, each corner one cubic for a quarter ellipse. Null for any other figure.
     */
    fun roundRect(): Pair<Rect, CornerRadius>? {
        if (verbs.size < 6 || verbs.first() != 0 || verbs.last() != 4) return null
        // Each corner's start and end, in order; a square corner has neither.
        val starts = ArrayList<Offset>(4)
        val ends = ArrayList<Offset>(4)
        val controls = ArrayList<Offset>(8)
        val corners = ArrayList<Offset>(5)
        var current = Offset(points[0], points[1])
        corners.add(current)
        var at = 2
        for (index in 1 until verbs.size - 1) {
            when (verbs[index]) {
                1 -> {
                    current = Offset(points[at], points[at + 1])
                    corners.add(current)
                    at += 2
                }
                3 -> {
                    starts.add(current)
                    controls.add(Offset(points[at], points[at + 1]))
                    controls.add(Offset(points[at + 2], points[at + 3]))
                    current = Offset(points[at + 4], points[at + 5])
                    ends.add(current)
                    at += 6
                }
                else -> return null
            }
        }
        if (starts.isEmpty()) {
            // Four straight sides, back to the start.
            if (corners.size != 5 || !near(corners[4], corners[0])) return null
            val (a, b, c, d) = corners
            if (!near(a.y, b.y) || !near(b.x, c.x) || !near(c.y, d.y) || !near(d.x, a.x)) return null
            if (b.x <= a.x || c.y <= b.y) return null
            return Rect(a.x, a.y, c.x, c.y) to CornerRadius.Zero
        }
        if (starts.size != 4) return null
        val rect = Rect(ends[2].x, starts[0].y, ends[0].x, ends[1].y)
        val rx = rect.right - starts[0].x
        val ry = ends[0].y - rect.top
        if (rx < 0f || ry < 0f || rect.width <= 0f || rect.height <= 0f) return null
        val expected = arrayOf(
            Offset(rect.right - rx, rect.top), Offset(rect.right, rect.top + ry), rect.topRight,
            Offset(rect.right, rect.bottom - ry), Offset(rect.right - rx, rect.bottom), rect.bottomRight,
            Offset(rect.left + rx, rect.bottom), Offset(rect.left, rect.bottom - ry), rect.bottomLeft,
            Offset(rect.left, rect.top + ry), Offset(rect.left + rx, rect.top), rect.topLeft,
        )
        for (corner in 0 until 4) {
            val start = expected[corner * 3]
            val end = expected[corner * 3 + 1]
            val vertex = expected[corner * 3 + 2]
            if (!near(starts[corner], start) || !near(ends[corner], end)) return null
            if (!near(controls[corner * 2], start + (vertex - start) * QUARTER) || !near(controls[corner * 2 + 1], end + (vertex - end) * QUARTER)) return null
        }
        return rect to CornerRadius(rx, ry)
    }

    private fun near(a: Float, b: Float): Boolean = kotlin.math.abs(a - b) < 0.02f
    private fun near(a: Offset, b: Offset): Boolean = near(a.x, b.x) && near(a.y, b.y)

    private companion object {
        /** How far along a quarter ellipse's tangent its cubic's control point sits. */
        const val QUARTER = 0.5522848f
    }
}

/** A conic gradient that starts at `degrees`, clockwise from the positive x axis. */
private class SweepBrush(
    private val center: Offset,
    private val degrees: Float,
    private val stops: Array<Pair<Float, Color>>,
) : ShaderBrush() {
    override fun createShader(size: Size): Shader {
        val shader = SweepGradientShader(center, stops.map { it.second }, stops.map { it.first })
        val matrix = android.graphics.Matrix()
        matrix.setRotate(degrees, center.x, center.y)
        shader.setLocalMatrix(matrix)
        return shader
    }
}
