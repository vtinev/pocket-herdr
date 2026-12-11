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
        data.put("head", "Not watching").put("headColor", data.optInt("muted"))
            .put("asOf", "as of " + data.optString("asOf").removePrefix("as of "))
        val rows = data.optJSONArray("rows")
        for (i in 0 until (rows?.length() ?: 0)) {
            rows!!.optJSONObject(i)?.put("dot", 0)?.put("age", "")
                ?.put("titleColor", data.optInt("muted"))?.put("detailColor", data.optInt("muted"))
        }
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
}

private fun JSONObject.text(key: String): String? = if (isNull(key)) null else optString(key).ifEmpty { null }

/** A header and up to six rows, each opening its own link; the same for both widgets. */
abstract class ListWidget(private val name: String, private val codes: Int) : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val views = RemoteViews(context.packageName, R.layout.widget_list)
        views.setOnClickPendingIntent(R.id.widget_root, HomeWidgetStore.open(context, codes, null))
        val data = HomeWidgetStore.read(context, name)
        if (data != null) paint(context, views, data)
        manager.updateAppWidget(ids, views)
    }

    private fun paint(context: Context, views: RemoteViews, data: JSONObject) {
        views.setInt(R.id.widget_bg, "setColorFilter", data.optInt("bg"))
        views.setTextViewText(R.id.widget_head, data.optString("head"))
        views.setTextColor(R.id.widget_head, data.optInt("headColor"))
        views.setTextViewText(R.id.widget_as_of, data.optString("asOf"))
        views.setTextColor(R.id.widget_as_of, data.optInt("muted"))
        val rows = data.optJSONArray("rows")
        val res = context.resources
        fun id(n: String) = res.getIdentifier(n, "id", context.packageName)
        for (i in 1..6) {
            val row = rows?.optJSONObject(i - 1)
            views.setViewVisibility(id("row_$i"), if (row == null) View.GONE else View.VISIBLE)
            if (row == null) continue
            val dot = row.optInt("dot")
            views.setTextColor(id("row_${i}_dot"), dot)
            views.setTextViewText(id("row_${i}_title"), row.optString("title"))
            views.setTextColor(id("row_${i}_title"), row.optInt("titleColor"))
            views.setTextViewText(id("row_${i}_age"), row.optString("age"))
            views.setTextColor(id("row_${i}_age"), data.optInt("muted"))
            val detail = row.text("detail")
            views.setViewVisibility(id("row_${i}_detail"), if (detail == null) View.GONE else View.VISIBLE)
            views.setTextViewText(id("row_${i}_detail"), detail ?: "")
            views.setTextColor(id("row_${i}_detail"), row.optInt("detailColor"))
            row.text("link")?.let {
                views.setOnClickPendingIntent(id("row_$i"), HomeWidgetStore.open(context, codes + i, it))
            }
        }
    }
}

/** The agents: what needs the person first, then what works; each opens its chat. */
class NeedsYouWidget : ListWidget("needs_you", 0)

/** The enabled mods' one-line strips; each opens its mod. */
class ModStripsWidget : ListWidget("mods", 10)
