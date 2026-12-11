package dev.pocketherdr.pocket_herdr

import android.app.Activity
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Bundle
import android.view.View
import android.widget.ArrayAdapter
import android.widget.ListView
import android.widget.RemoteViews
import android.widget.TextView
import org.json.JSONObject
import java.io.File

/** What the app last wrote for the widgets; the widgets never fetch anything themselves. */
object HomeWidgetStore {
    private const val PREFS = "home_widgets"

    /** Older than this, a widget says "as of" instead of showing ages. */
    private const val OLD_MS = 15 * 60 * 1000L

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun write(context: Context, name: String, json: String) {
        prefs(context).edit().putString(name, json).apply()
        val provider = when {
            name == "needs_you" -> NeedsYouWidget::class.java
            name.startsWith("mod:") || name == "mod_list" -> ModWidget::class.java
            else -> return
        }
        val ids = AppWidgetManager.getInstance(context).getAppWidgetIds(ComponentName(context, provider))
        if (ids.isEmpty()) return
        context.sendBroadcast(
            Intent(context, provider)
                .setAction(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids),
        )
    }

    fun read(context: Context, name: String): JSONObject? =
        prefs(context).getString(name, null)?.let { runCatching { JSONObject(it) }.getOrNull() }

    fun isOld(data: JSONObject): Boolean =
        System.currentTimeMillis() - data.optLong("writtenAt") > OLD_MS

    /** The app is closing for good: what it last wrote is no longer watched. */
    fun notWatching(context: Context) {
        val data = read(context, "needs_you") ?: return
        val asOf = data.optString("asOf")
        data.put("asOf", if (asOf.startsWith("as of")) asOf else "as of $asOf")
        val rows = data.optJSONArray("rows")
        for (i in 0 until (rows?.length() ?: 0)) rows!!.optJSONObject(i)?.put("age", "")
        write(context, "needs_you", data.toString())
    }

    /** Which mod a placed mod widget shows. */
    fun modFor(context: Context, id: Int): String? {
        prefs(context).getString("widget_$id", null)?.let { return it }
        // With one mod to show there is nothing to choose.
        val mods = read(context, "mod_list")?.optJSONArray("mods")
        return if (mods?.length() == 1) mods.optJSONObject(0)?.optString("key") else null
    }

    fun choose(context: Context, id: Int, key: String?) {
        prefs(context).edit().apply { if (key == null) remove("widget_$id") else putString("widget_$id", key) }.apply()
    }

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

    /** A picture the app saved, and only from its own widgets folder. */
    fun image(context: Context, path: String?): Bitmap? {
        if (path.isNullOrEmpty()) return null
        val dir = File(context.filesDir, "widgets").canonicalFile
        val file = File(path).canonicalFile
        if (file.parentFile != dir || !file.isFile) return null
        return BitmapFactory.decodeFile(file.path)
    }
}

private fun JSONObject.text(key: String): String? = if (isNull(key)) null else optString(key).ifEmpty { null }

/** What needs the person first, then what works; each row card opens its chat. */
class NeedsYouWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val views = RemoteViews(context.packageName, R.layout.widget_list)
        views.setOnClickPendingIntent(R.id.widget_root, HomeWidgetStore.open(context, 0, null))
        HomeWidgetStore.read(context, "needs_you")?.let { paint(context, views, it) }
        manager.updateAppWidget(ids, views)
    }

    private fun paint(context: Context, views: RemoteViews, data: JSONObject) {
        val old = HomeWidgetStore.isOld(data)
        val muted = data.optInt("muted")
        views.setInt(R.id.widget_bg, "setColorFilter", data.optInt("bg"))
        views.setTextViewText(R.id.widget_head, data.optString("head"))
        views.setTextColor(R.id.widget_head, data.optInt("headColor"))
        val asOf = data.optString("asOf")
        views.setTextViewText(R.id.widget_as_of, if (old && !asOf.startsWith("as of")) "as of $asOf" else asOf)
        views.setTextColor(R.id.widget_as_of, muted)
        val rows = data.optJSONArray("rows")
        fun id(n: String) = context.resources.getIdentifier(n, "id", context.packageName)
        for (i in 1..6) {
            val row = rows?.optJSONObject(i - 1)
            views.setViewVisibility(id("row_$i"), if (row == null) View.GONE else View.VISIBLE)
            if (row == null) continue
            views.setInt(id("row_${i}_bg"), "setColorFilter", data.optInt("card"))
            val icon = HomeWidgetStore.image(context, row.text("icon"))
            views.setViewVisibility(id("row_${i}_icon"), if (icon == null) View.GONE else View.VISIBLE)
            if (icon != null) views.setImageViewBitmap(id("row_${i}_icon"), icon)
            views.setTextViewText(id("row_${i}_title"), row.optString("title"))
            views.setTextColor(id("row_${i}_title"), row.optInt("titleColor"))
            val dot = row.optInt("dot")
            views.setViewVisibility(id("row_${i}_dot"), if (dot == 0) View.GONE else View.VISIBLE)
            views.setInt(id("row_${i}_dot"), "setColorFilter", dot)
            // An old age would say "2m" for hours: drop it, the header says "as of".
            views.setTextViewText(id("row_${i}_age"), if (old) "" else row.optString("age"))
            views.setTextColor(id("row_${i}_age"), muted)
            val detail = row.text("detail")
            views.setViewVisibility(id("row_${i}_detail"), if (detail == null) View.GONE else View.VISIBLE)
            views.setTextViewText(id("row_${i}_detail"), detail ?: "")
            views.setTextColor(id("row_${i}_detail"), row.optInt("detailColor"))
            row.text("link")?.let {
                views.setOnClickPendingIntent(id("row_$i"), HomeWidgetStore.open(context, i, it))
            }
        }
    }
}

/** A mod's own widget, as the app drew it; a tap opens the mod. */
class ModWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) manager.updateAppWidget(id, views(context, id))
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        for (id in ids) HomeWidgetStore.choose(context, id, null)
    }

    companion object {
        fun views(context: Context, id: Int): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.widget_mod)
            val key = HomeWidgetStore.modFor(context, id)
            val data = key?.let { HomeWidgetStore.read(context, it) }
            val image = data?.let {
                HomeWidgetStore.image(context, it.text(if (HomeWidgetStore.isOld(it)) "staleImage" else "image"))
            }
            views.setViewVisibility(R.id.mod_image, if (image == null) View.GONE else View.VISIBLE)
            views.setViewVisibility(R.id.mod_empty, if (image == null) View.VISIBLE else View.GONE)
            if (image != null) {
                views.setImageViewBitmap(R.id.mod_image, image)
                views.setContentDescription(R.id.mod_image, data.optString("title"))
            } else if (key != null) {
                views.setTextViewText(R.id.mod_empty_text, "Open pocket-herdr to draw this mod")
            }
            views.setOnClickPendingIntent(R.id.widget_root, HomeWidgetStore.open(context, 100 + id, data?.text("link")))
            return views
        }
    }
}

/** Shown when a mod widget is placed: which mod it shows. Nothing to choose with one. */
class ModWidgetConfigure : Activity() {
    override fun onCreate(saved: Bundle?) {
        super.onCreate(saved)
        val id = intent?.extras?.getInt(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
            ?: AppWidgetManager.INVALID_APPWIDGET_ID
        setResult(RESULT_CANCELED, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
        if (id == AppWidgetManager.INVALID_APPWIDGET_ID) return finish()
        val list = HomeWidgetStore.read(this, "mod_list")?.optJSONArray("mods")
        val mods = (0 until (list?.length() ?: 0)).mapNotNull { list!!.optJSONObject(it) }
        when (mods.size) {
            0 -> {
                setTitle(R.string.widget_mod)
                setContentView(TextView(this).apply {
                    setText(R.string.widget_mod_none)
                    val pad = (24 * resources.displayMetrics.density).toInt()
                    setPadding(pad, pad, pad, pad)
                })
            }
            1 -> pick(id, mods[0].optString("key"))
            else -> {
                setTitle(R.string.widget_mod_choose)
                val machines = mods.map { it.optString("machine") }.toSet().size
                val labels = mods.map {
                    if (machines > 1) "${it.optString("title")} · ${it.optString("machine")}" else it.optString("title")
                }
                setContentView(ListView(this).apply {
                    adapter = ArrayAdapter(this@ModWidgetConfigure, android.R.layout.simple_list_item_1, labels)
                    setOnItemClickListener { _, _, i, _ -> pick(id, mods[i].optString("key")) }
                })
            }
        }
    }

    private fun pick(id: Int, key: String) {
        HomeWidgetStore.choose(this, id, key)
        AppWidgetManager.getInstance(this).updateAppWidget(id, ModWidget.views(this, id))
        setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
        finish()
    }
}
