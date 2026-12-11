package dev.pocketherdr.pocket_herdr

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject

/** What the app last wrote for each widget; the widgets never fetch anything themselves. */
object HomeWidgetStore {
    private const val PREFS = "home_widgets"

    fun write(context: Context, name: String, json: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(name, json).apply()
        val provider = when (name) {
            "needs_you" -> NeedsYouWidget::class.java
            "mods" -> ModStripsWidget::class.java
            else -> return
        }
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(ComponentName(context, provider))
        if (ids.isEmpty()) return
        context.sendBroadcast(
            Intent(context, provider)
                .setAction(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids),
        )
    }

    /** The app is closing for good: the count it last wrote is no longer watched. */
    fun notWatching(context: Context) {
        val data = read(context, "needs_you") ?: return
        for (key in listOf("title", "question", "link")) data.put(key, JSONObject.NULL)
        data.put("count", 0).put("rest", "Not watching")
        write(context, "needs_you", data.toString())
    }

    fun read(context: Context, name: String): JSONObject? =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(name, null)
            ?.let { runCatching { JSONObject(it) }.getOrNull() }

    /** Opens the app, at [link] when there is one (the same links notifications use). */
    fun open(context: Context, code: Int, link: String?): PendingIntent {
        val intent = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (link != null) intent.setAction(Intent.ACTION_VIEW).data = Uri.parse(link)
        return PendingIntent.getActivity(
            context, code, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    fun paint(views: RemoteViews, data: JSONObject) {
        views.setInt(R.id.widget_bg, "setColorFilter", data.optInt("bg"))
        views.setTextColor(R.id.widget_as_of, data.optInt("muted"))
        views.setTextViewText(R.id.widget_as_of, data.optString("asOf"))
    }
}

private fun JSONObject.text(key: String): String? = if (isNull(key)) null else optString(key).ifEmpty { null }

private fun RemoteViews.show(id: Int, text: String?, color: Int) {
    setViewVisibility(id, if (text == null) View.GONE else View.VISIBLE)
    if (text != null) {
        setTextViewText(id, text)
        setTextColor(id, color)
    }
}

/** How many agents wait on the person, and the one waiting longest. */
class NeedsYouWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val views = RemoteViews(context.packageName, R.layout.widget_needs_you)
        val data = HomeWidgetStore.read(context, "needs_you")
        if (data == null) {
            views.setOnClickPendingIntent(R.id.widget_root, HomeWidgetStore.open(context, 0, null))
            manager.updateAppWidget(ids, views)
            return
        }
        HomeWidgetStore.paint(views, data)
        val count = data.optInt("count")
        val attention = data.optInt("attention")
        views.show(R.id.needs_count, if (count > 0) count.toString() else null, attention)
        views.show(R.id.needs_title, data.text("title"), data.optInt("text"))
        views.show(R.id.needs_question, data.text("question"), attention)
        // Nothing waiting: the summary is the widget's one line, in the text colour.
        views.show(R.id.needs_rest, data.text("rest"), data.optInt(if (count > 0) "muted" else "text"))
        views.setOnClickPendingIntent(R.id.widget_root, HomeWidgetStore.open(context, 0, data.text("link")))
        manager.updateAppWidget(ids, views)
    }
}

/** The enabled mods' one-line strips; each opens its mod. */
class ModStripsWidget : AppWidgetProvider() {
    private val rowIds = intArrayOf(R.id.mod_row_1, R.id.mod_row_2, R.id.mod_row_3)

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val views = RemoteViews(context.packageName, R.layout.widget_mods)
        views.setOnClickPendingIntent(R.id.widget_root, HomeWidgetStore.open(context, 10, null))
        val data = HomeWidgetStore.read(context, "mods")
        if (data == null) {
            manager.updateAppWidget(ids, views)
            return
        }
        HomeWidgetStore.paint(views, data)
        val rows = data.optJSONArray("rows")
        val n = rows?.length() ?: 0
        views.show(R.id.mod_empty, if (n == 0) "No mod strips: turn one on in Settings › Mods" else null, data.optInt("muted"))
        rowIds.forEachIndexed { i, id ->
            val row = if (i < n) rows!!.optJSONObject(i) else null
            views.show(id, row?.text("text"), row?.optInt("color") ?: 0)
            if (row != null) {
                views.setOnClickPendingIntent(id, HomeWidgetStore.open(context, 11 + i, row.text("link")))
            }
        }
        manager.updateAppWidget(ids, views)
    }
}
