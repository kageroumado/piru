// The Compose side of `holdsTouch` (Android/SwiftUI/HoldsTouch+Android.swift). In the Main pass a
// child sees a pointer change before its ancestors, so consuming it here, after the wrapped view's
// own gestures, reads as a consumed drag to every scrollable above: one waiting for touch slop
// gives up, and one already scrolling stops.
package piru.module

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import skip.ui.ComposeBuilder
import skip.ui.ComposeContext
import skip.ui.ContentComposer
import skip.ui.View

class AndroidTouchHoldComposer(
    private val holding: Boolean,
    bridgedContent: Any,
) : ContentComposer {
    private val content = ComposeBuilder.from { bridgedContent as View }

    @Composable
    override fun Compose(context: ComposeContext) {
        val renderables = content.Evaluate(context = context, options = 0).filter { !it.isSwiftUIEmptyView }
        val contentContext = context.content()
        // Read inside the pointer loop, so a change of `holding` mid-touch applies to that touch.
        val isHolding by rememberUpdatedState(holding)
        Box(
            modifier = context.modifier.pointerInput(Unit) {
                awaitPointerEventScope {
                    while (true) {
                        val event = awaitPointerEvent(PointerEventPass.Main)
                        if (isHolding) {
                            event.changes.forEach { it.consume() }
                        }
                    }
                }
            },
        ) {
            for (renderable in renderables) {
                renderable.Render(context = contentContext)
            }
        }
    }
}
