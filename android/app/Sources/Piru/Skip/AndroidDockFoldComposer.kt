// The Compose side of the dock's fold (Android/SwiftUI/TabAccessory+Android.swift): the tab view
// under a nested-scroll observer that tells Swift which way the content scrolls, as iOS's
// tabBarMinimizeBehavior(.onScrollDown) does. Scrolling toward the end folds the dock, scrolling
// back expands it. The observer sees every scroll inside the tabs first and consumes none of it.
package piru.module

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import kotlin.math.abs
import skip.ui.ComposeBuilder
import skip.ui.ComposeContext
import skip.ui.ContentComposer
import skip.ui.View

class AndroidDockFoldComposer(bridgedContent: Any) : ContentComposer {
    private val content = ComposeBuilder.from { bridgedContent as View }

    @Composable
    override fun Compose(context: ComposeContext) {
        val threshold = with(LocalDensity.current) { 24.dp.toPx() }
        val connection = remember(threshold) { DockFoldConnection(threshold) }
        val renderables = content.Evaluate(context = context, options = 0)
        val contentContext = context.content()
        Box(modifier = context.modifier.nestedScroll(connection)) {
            for (renderable in renderables) {
                renderable.Render(context = contentContext)
            }
        }
    }
}

/// Reports a direction once per gesture, after the content has moved `threshold` pixels that
/// way, so a scroll costs Swift one call rather than one per frame. A gesture ends when its
/// fling does, which every drag reaches, fling or not.
private class DockFoldConnection(private val threshold: Float) : NestedScrollConnection {
    private var travel = 0f
    private var reported: Boolean? = null

    override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
        val dy = available.y
        if (dy == 0f) return Offset.Zero
        // A drag toward the top of the screen scrolls the content toward its end: dy < 0.
        if (travel != 0f && (dy < 0f) != (travel < 0f)) travel = 0f
        travel += dy
        if (abs(travel) >= threshold) {
            val folded = travel < 0f
            if (reported != folded) {
                reported = folded
                AndroidDockFold.shared.setFolded(folded)
            }
        }
        return Offset.Zero
    }

    override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity {
        travel = 0f
        reported = null
        return Velocity.Zero
    }
}
