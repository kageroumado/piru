package piru.module

import android.app.Activity
import android.app.AlertDialog
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.widget.RemoteViews
import java.text.NumberFormat
import org.json.JSONObject

class QuickDrinksWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        ids.forEach { render(context, manager, it) }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context, manager: AppWidgetManager, id: Int, options: Bundle
    ) {
        render(context, manager, id)
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        preferences(context).edit().apply { ids.forEach { remove(it.toString()) } }.apply()
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_LOG) {
            super.onReceive(context, intent)
            return
        }
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
        val manager = AppWidgetManager.getInstance(context)
        if (!belongsToWidget(context, manager, id)) return
        val snapshot = intent.getStringExtra(EXTRA_SNAPSHOT) ?: return
        val index = intent.getIntExtra(EXTRA_INDEX, -1)
        val logged = AndroidDrinkWidget.shared.log(snapshot, index)
        val feedback = if (logged) R.string.widget_drinks_added else R.string.widget_drinks_failed
        render(context, manager, id, context.getString(feedback))
    }

    companion object {
        private const val ACTION_LOG = "piru.module.widget.LOG_DRINK"
        private const val EXTRA_SNAPSHOT = "snapshot"
        private const val EXTRA_INDEX = "index"

        private fun preferences(context: Context) =
            context.getSharedPreferences("quick_drinks_widgets", Context.MODE_PRIVATE)

        internal fun belongsToWidget(context: Context, manager: AppWidgetManager, id: Int) =
            manager.getAppWidgetInfo(id)?.provider == ComponentName(context, QuickDrinksWidget::class.java)

        internal fun setPlum(context: Context, id: Int, plum: Boolean) {
            preferences(context).edit().putBoolean(id.toString(), plum).apply()
            render(context, AppWidgetManager.getInstance(context), id)
        }

        internal fun usesPlum(context: Context, id: Int) =
            preferences(context).getBoolean(id.toString(), false)

        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, QuickDrinksWidget::class.java))
            ids.forEach { render(context, manager, it) }
        }

        private fun render(context: Context, manager: AppWidgetManager, id: Int, feedback: String? = null) {
            val snapshot = AndroidDrinkWidget.shared.snapshot()
            val payload = if (snapshot.isBlank()) null else JSONObject(snapshot)
            val servings = payload?.getJSONArray("servings")
            val plum = usesPlum(context, id)
            val dark = plum || context.resources.configuration.uiMode and
                Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
            val palette = if (plum) null else payload?.optJSONObject("colors")
            fun color(key: String, fallback: String) =
                palette?.optLong(key, Color.parseColor(fallback).toLong())?.toInt()
                    ?: Color.parseColor(fallback)
            val ink = color("ink", if (dark) "#F8F4FF" else "#302335")
            val muted = color("muted", if (dark) "#D0C2DC" else "#605367")
            val background = color("background", if (dark) "#170F21" else "#FAF6FA")
            val root = RemoteViews(context.packageName, R.layout.widget_quick_drinks)
            tint(root, R.id.drink_root, background)
            root.setTextViewText(R.id.drink_title, feedback ?: context.getString(R.string.widget_drinks_title))
            root.setTextColor(R.id.drink_title, ink)
            root.setTextColor(R.id.drink_other, ink)
            root.setTextColor(R.id.drink_feedback, muted)
            val open = PendingIntent.getActivity(
                context, id,
                Intent(Intent.ACTION_VIEW, Uri.parse("piru://quicklog?substance=Alcohol&route=oral"),
                    context, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )
            root.setOnClickPendingIntent(R.id.drink_other, open)
            val width = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH)
            val limit = if (width >= 245) 3 else 1
            val count = minOf(limit, servings?.length() ?: 0)
            root.removeAllViews(R.id.drink_cards)
            for (index in 0 until count) {
                val drink = requireNotNull(servings).getJSONObject(index)
                val emoji = drink.getString("emoji")
                val name = drink.getString("name")
                val volume = NumberFormat.getNumberInstance().format(drink.getDouble("volume"))
                val card = RemoteViews(context.packageName, R.layout.widget_quick_drink_card)
                val tone = when {
                    !plum -> if (dark) "#302038" else "#F1E5F0"
                    emoji == "🍷" || emoji == "🥂" -> "#3A2034"
                    emoji == "🍸" || emoji == "🍹" -> "#193436"
                    emoji == "🥃" -> "#352449"
                    else -> "#38282B"
                }
                tint(card, R.id.drink_card_surface, color("tile", tone))
                card.setTextViewText(R.id.drink_card_icon, emoji)
                card.setTextViewText(R.id.drink_card_name, name)
                card.setTextViewText(R.id.drink_card_volume, context.getString(R.string.widget_drink_volume, volume))
                card.setTextColor(R.id.drink_card_name, ink)
                card.setTextColor(R.id.drink_card_volume, muted)
                card.setTextColor(R.id.drink_card_plus, color("accent", if (plum) "#F6ADDF" else if (dark) "#F8F4FF" else "#302335"))
                card.setContentDescription(R.id.drink_card_surface,
                    context.getString(R.string.widget_drink_add, name, volume))
                val intent = Intent(context, QuickDrinksWidget::class.java)
                    .setAction(ACTION_LOG)
                    .setData(Uri.Builder().scheme("piru-widget").authority("drink")
                        .appendPath(id.toString()).appendPath(index.toString())
                        .appendPath(java.util.UUID.randomUUID().toString()).build())
                    .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
                    .putExtra(EXTRA_INDEX, index)
                    .putExtra(EXTRA_SNAPSHOT, snapshot)
                card.setOnClickPendingIntent(R.id.drink_card_surface, PendingIntent.getBroadcast(
                    context, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_ONE_SHOT
                ))
                root.addView(R.id.drink_cards, card)
            }
            val message = if (count == 0) context.getString(R.string.widget_drinks_open) else null
            root.setTextViewText(R.id.drink_feedback, message.orEmpty())
            root.setViewVisibility(R.id.drink_feedback, if (message == null) android.view.View.GONE else android.view.View.VISIBLE)
            root.setOnClickPendingIntent(R.id.drink_feedback, open)
            manager.updateAppWidget(id, root)
        }

        private fun tint(views: RemoteViews, id: Int, color: Int) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                views.setColorStateList(id, "setBackgroundTintList",
                    android.content.res.ColorStateList.valueOf(color))
            } else {
                views.setInt(id, "setBackgroundColor", color)
            }
        }
    }
}

class QuickDrinksWidgetSettings : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
        val result = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
        setResult(RESULT_CANCELED, result)
        if (!QuickDrinksWidget.belongsToWidget(this, AppWidgetManager.getInstance(this), id)) {
            finish()
            return
        }
        var selection = if (QuickDrinksWidget.usesPlum(this, id)) 1 else 0
        AlertDialog.Builder(this)
            .setTitle(R.string.widget_drinks_appearance)
            .setSingleChoiceItems(arrayOf(getString(R.string.widget_drinks_piru),
                getString(R.string.widget_drinks_plum)), selection) { _, selected -> selection = selected }
            .setPositiveButton(android.R.string.ok) { _, _ ->
                QuickDrinksWidget.setPlum(this, id, selection == 1)
                setResult(RESULT_OK, result)
                finish()
            }
            .setNegativeButton(android.R.string.cancel) { _, _ -> finish() }
            .setOnCancelListener { finish() }
            .show()
    }
}
