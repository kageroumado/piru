// The Compose side of the Canvas stand-in (Android/SwiftUI/Canvas+Android.swift): one node that
// replays a run of the renderer's fills and strokes. The program is the numbers CanvasDrawing
// wrote, in points; its layout is documented there. Colors arrive as SkipUI colors and resolve
// here, in composition, where the theme and the asset catalog are in reach.
package piru.module

import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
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
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import java.nio.ByteBuffer
import java.nio.ByteOrder
import skip.ui.ComposeContext
import skip.ui.ContentComposer

class AndroidCanvasComposer(
    bridgedProgram: Any,
    bridgedColors: Any,
    bridgedPaths: Any,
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

    @Composable
    override fun Compose(context: ComposeContext) {
        val palette = colors.map { it.asComposeColor() }
        var modifier = context.modifier.requiredSize(width.dp, height.dp)
        if (blends) {
            // A blend against the canvas's own earlier draws needs them in a layer of their own.
            modifier = modifier.graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
        }
        Spacer(
            modifier = modifier.drawWithCache {
                val draws = Decoder(program, palette, paths, this).draws()
                onDrawBehind {
                    // A canvas shows nothing past its edges, which the strip's tiles rely on.
                    clipRect {
                        for (draw in draws) {
                            draw.paint(this)
                        }
                    }
                }
            },
        )
    }
}

private class Draw(
    val path: Path,
    val color: Color,
    val brush: Brush?,
    val alpha: Float,
    val style: DrawStyle,
    val blendMode: BlendMode,
    val clip: Path?,
) {
    fun paint(scope: DrawScope) {
        if (clip == null) {
            fill(scope)
        } else {
            scope.clipPath(clip) { fill(this) }
        }
    }

    private fun fill(scope: DrawScope) {
        if (brush == null) {
            scope.drawPath(path, color, alpha, style, blendMode = blendMode)
        } else {
            scope.drawPath(path, brush, alpha, style, blendMode = blendMode)
        }
    }
}

/** Reads a program front to back; every length is scaled from points to pixels as it is read. */
private class Decoder(
    private val program: FloatArray,
    private val palette: List<Color>,
    private val paths: List<skip.ui.Path>,
    private val density: Density,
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
                    val path = path()
                    if (evenOdd) path.fillType = PathFillType.EvenOdd
                    draws.add(Draw(path, color, brush, alpha, Fill, blendMode, clip))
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
                    draws.add(Draw(path(), color, brush, alpha, Stroke(width, miter, cap, join, effect), blendMode, clip))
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
        val path = Path()
        repeat(count()) {
            when (count()) {
                0 -> path.moveTo(length(), length())
                1 -> path.lineTo(length(), length())
                2 -> path.quadraticBezierTo(length(), length(), length(), length())
                3 -> path.cubicTo(length(), length(), length(), length(), length(), length())
                4 -> path.close()
            }
        }
        return path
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
