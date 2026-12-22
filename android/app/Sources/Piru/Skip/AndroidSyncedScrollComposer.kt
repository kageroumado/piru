// The Compose side of the synced horizontal scroll (Android/SwiftUI/SyncedScroll+Android.swift).
// Every scroller inside a group uses the group's ScrollState, so dragging one of them moves all
// of them in the same frame. A table can then keep its rows in one lazy column, with a frozen
// cell and a scroller in each row.
package piru.module

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.rememberScrollState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import skip.ui.ComposeBuilder
import skip.ui.ComposeContext
import skip.ui.ContentComposer
import skip.ui.View

private val LocalSyncedScrollState = compositionLocalOf<ScrollState?> { null }

class AndroidSyncedScrollGroupComposer(bridgedContent: Any) : ContentComposer {
    private val content = ComposeBuilder.from { bridgedContent as View }

    @Composable
    override fun Compose(context: ComposeContext) {
        val renderables = content.Evaluate(context = context, options = 0)
        val scrollState = rememberScrollState()
        // The group adds no layout node, so it doesn't change how its content is sized.
        CompositionLocalProvider(LocalSyncedScrollState provides scrollState) {
            for (renderable in renderables) {
                renderable.Render(context = context)
            }
        }
    }
}

class AndroidSyncedScrollComposer(bridgedContent: Any) : ContentComposer {
    private val content = ComposeBuilder.from { bridgedContent as View }

    @Composable
    override fun Compose(context: ComposeContext) {
        val renderables = content.Evaluate(context = context, options = 0)
        val contentContext = context.content()
        // A scroller outside a group gets a ScrollState of its own.
        val scrollState = LocalSyncedScrollState.current ?: rememberScrollState()
        Box(modifier = context.modifier.horizontalScroll(scrollState)) {
            for (renderable in renderables) {
                renderable.Render(context = contentContext)
            }
        }
    }
}
