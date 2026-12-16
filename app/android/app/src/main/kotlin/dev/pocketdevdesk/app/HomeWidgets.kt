package dev.pocketdevdesk.app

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
import android.os.Build
import android.os.Bundle
import android.util.TypedValue
import android.view.View
import android.widget.ArrayAdapter
import android.widget.ListView
import android.widget.RemoteViews
import android.widget.RemoteViewsService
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

    fun setScale(context: Context, id: Int, scale: Float) =
        prefs(context).edit().putFloat("scale_$id", scale).apply()

    fun scale(context: Context, id: Int): Float = prefs(context).getFloat("scale_$id", 1f)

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

/** How large a widget is drawn: its width against a four-cell one, within limits. */
private fun scaleOf(manager: AppWidgetManager, id: Int): Float {
    val width = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 320)
    return (width / 320f).coerceIn(0.85f, 1.25f)
}

private fun RemoteViews.textSize(id: Int, sp: Float) = setTextViewTextSize(id, TypedValue.COMPLEX_UNIT_SP, sp)

/** What needs the person first, then what works, in a list that scrolls; each card opens its chat. */
class NeedsYouWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) manager.updateAppWidget(id, views(context, manager, id))
        manager.notifyAppWidgetViewDataChanged(ids, R.id.agents_list)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        HomeWidgetStore.setScale(context, id, scaleOf(manager, id))
        manager.updateAppWidget(id, views(context, manager, id))
        manager.notifyAppWidgetViewDataChanged(intArrayOf(id), R.id.agents_list)
    }

    private fun views(context: Context, manager: AppWidgetManager, id: Int): RemoteViews {
        val scale = scaleOf(manager, id)
        HomeWidgetStore.setScale(context, id, scale)
        val views = RemoteViews(context.packageName, R.layout.widget_list)
        views.setOnClickPendingIntent(R.id.widget_root, HomeWidgetStore.open(context, 0, null))
        // The list: one service per widget (the data URI keeps their adapters apart).
        val service = Intent(context, AgentsWidgetService::class.java)
            .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
        service.data = Uri.parse(service.toUri(Intent.URI_INTENT_SCHEME))
        @Suppress("DEPRECATION")
        views.setRemoteAdapter(R.id.agents_list, service)
        // Each card fills in its own link; the template must stay mutable for that.
        val template = Intent(context, MainActivity::class.java)
            .setAction(Intent.ACTION_VIEW)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        views.setPendingIntentTemplate(
            R.id.agents_list,
            PendingIntent.getActivity(
                context, 1000 + id, template,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
            ),
        )
        views.setOnClickPendingIntent(
            R.id.widget_refresh,
            PendingIntent.getActivity(
                context, 2000 + id,
                Intent(context, WidgetRefreshActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            ),
        )
        views.textSize(R.id.widget_head, 17f * scale)
        views.textSize(R.id.widget_as_of, 13f * scale)
        val data = HomeWidgetStore.read(context, "needs_you") ?: return views
        val old = HomeWidgetStore.isOld(data)
        views.setInt(R.id.widget_bg, "setColorFilter", data.optInt("bg"))
        views.setTextViewText(R.id.widget_head, data.optString("head"))
        views.setTextColor(R.id.widget_head, data.optInt("headColor"))
        val asOf = data.optString("asOf")
        views.setTextViewText(R.id.widget_as_of, if (old && !asOf.startsWith("as of")) "as of $asOf" else asOf)
        views.setTextColor(R.id.widget_as_of, data.optInt("muted"))
        val askLink = data.text("askLink")
        views.setViewVisibility(R.id.widget_ask, if (askLink == null) View.GONE else View.VISIBLE)
        if (askLink != null) {
            views.setOnClickPendingIntent(R.id.widget_ask, HomeWidgetStore.open(context, 3000 + id, askLink))
        }
        return views
    }
}

/**
 * The agents widget's refresh button: an invisible activity, so it may open the app.
 * With the app running (often behind, its feed resting) the app looks once at every
 * machine and writes the widgets while the home screen stays; otherwise the app opens,
 * which does the same.
 */
class WidgetRefreshActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val app = MainActivity.running
        if (app != null) {
            // Says so at once; the app's write replaces it.
            val manager = AppWidgetManager.getInstance(this)
            val ids = manager.getAppWidgetIds(ComponentName(this, NeedsYouWidget::class.java))
            val views = RemoteViews(packageName, R.layout.widget_list)
            views.setTextViewText(R.id.widget_as_of, getString(R.string.widget_refreshing))
            for (id in ids) manager.partiallyUpdateAppWidget(id, views)
            app.invokeMethod("refresh", null)
        } else {
            startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }
}

/** The agents widget's list. */
class AgentsWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory = AgentsFactory(
        applicationContext,
        intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID),
    )
}

private class AgentsFactory(private val context: Context, private val id: Int) : RemoteViewsService.RemoteViewsFactory {
    private var data: JSONObject? = null
    private var rows = emptyList<JSONObject>()
    private var scale = 1f

    override fun onCreate() {}
    override fun onDestroy() {}

    override fun onDataSetChanged() {
        data = HomeWidgetStore.read(context, "needs_you")
        val list = data?.optJSONArray("rows")
        rows = (0 until (list?.length() ?: 0)).mapNotNull { list!!.optJSONObject(it) }
        scale = HomeWidgetStore.scale(context, id)
    }

    override fun getCount() = rows.size
    override fun getLoadingView(): RemoteViews? = null
    override fun getViewTypeCount() = 1
    override fun getItemId(position: Int) = position.toLong()
    override fun hasStableIds() = false

    override fun getViewAt(position: Int): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_agent_row)
        val row = rows.getOrNull(position) ?: return views
        val data = data ?: return views
        val old = HomeWidgetStore.isOld(data)
        val muted = data.optInt("muted")
        views.setInt(R.id.row_bg, "setColorFilter", data.optInt("card"))
        val icon = HomeWidgetStore.image(context, row.text("icon"))
        views.setViewVisibility(R.id.row_icon, if (icon == null) View.INVISIBLE else View.VISIBLE)
        if (icon != null) views.setImageViewBitmap(R.id.row_icon, icon)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            views.setViewLayoutWidth(R.id.row_icon, 34f * scale, TypedValue.COMPLEX_UNIT_DIP)
            views.setViewLayoutHeight(R.id.row_icon, 34f * scale, TypedValue.COMPLEX_UNIT_DIP)
        }
        views.setTextViewText(R.id.row_title, row.optString("title"))
        views.setTextColor(R.id.row_title, row.optInt("titleColor"))
        views.textSize(R.id.row_title, 16f * scale)
        val dot = row.optInt("dot")
        views.setViewVisibility(R.id.row_dot, if (dot == 0) View.GONE else View.VISIBLE)
        views.setInt(R.id.row_dot, "setColorFilter", dot)
        // An old age would say "2m" for hours: drop it, the header says "as of".
        views.setTextViewText(R.id.row_age, if (old) "" else row.optString("age"))
        views.setTextColor(R.id.row_age, muted)
        views.textSize(R.id.row_age, 13f * scale)
        val detail = row.text("detail")
        views.setViewVisibility(R.id.row_detail, if (detail == null) View.GONE else View.VISIBLE)
        views.setTextViewText(R.id.row_detail, detail ?: "")
        views.setTextColor(R.id.row_detail, row.optInt("detailColor"))
        views.textSize(R.id.row_detail, 13.5f * scale)
        row.text("link")?.let { views.setOnClickFillInIntent(R.id.row, Intent().setData(Uri.parse(it))) }
        return views
    }
}

/** A mod's own widget: a pill as wide as the widget, with as many rings as fit. */
class ModWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) manager.updateAppWidget(id, views(context, id))
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        manager.updateAppWidget(id, views(context, id))
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        for (id in ids) HomeWidgetStore.choose(context, id, null)
    }

    companion object {
        /** About how wide one ring needs to be, in dp. */
        private const val RING_DP = 74

        fun views(context: Context, id: Int): RemoteViews {
            val key = HomeWidgetStore.modFor(context, id)
            val data = key?.let { HomeWidgetStore.read(context, it) }
            if (data != null) {
                when (data.optString("kind")) {
                    "stat" -> return statViews(context, id, data)
                    "list" -> return listViews(context, id, data)
                    "meters" -> return metersViews(context, id, data)
                }
            }
            // "rings", and what an older app wrote without a kind.
            return ringViews(context, id, key, data)
        }

        private fun ringViews(context: Context, id: Int, key: String?, data: JSONObject?): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.widget_mod)
            val manager = AppWidgetManager.getInstance(context)
            views.setOnClickPendingIntent(R.id.widget_root, HomeWidgetStore.open(context, 100 + id, data?.text("link")))
            if (data == null) {
                if (key != null) views.setTextViewText(R.id.mod_empty_text, "Open PocketDevDesk to draw this mod")
                return views
            }
            views.setInt(R.id.widget_bg, "setColorFilter", data.optInt("bg"))
            val paths = data.optJSONArray("rings")
            val all = (0 until (paths?.length() ?: 0)).map { paths!!.optString(it) }
            val width = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
            val fit = ((width - 28) / RING_DP).coerceIn(1, 6)
            val old = HomeWidgetStore.isOld(data)
            var shown = 0
            for (i in 1..6) {
                val ring = context.resources.getIdentifier("ring_$i", "id", context.packageName)
                val bitmap = if (i <= fit) HomeWidgetStore.image(context, all.getOrNull(i - 1)) else null
                views.setViewVisibility(ring, if (bitmap == null) View.GONE else View.VISIBLE)
                if (bitmap == null) continue
                shown++
                views.setImageViewBitmap(ring, bitmap)
                // An old reading stays, dimmed, with its time under it.
                views.setInt(ring, "setImageAlpha", if (old) 115 else 255)
            }
            views.setViewVisibility(R.id.mod_empty_text, if (shown == 0) View.VISIBLE else View.GONE)
            if (shown == 0) views.setTextViewText(R.id.mod_empty_text, "Open PocketDevDesk to draw this mod")
            views.setContentDescription(R.id.rings, data.optString("title"))
            val density = context.resources.displayMetrics.density
            views.setViewPadding(
                R.id.rings, (14 * density).toInt(), (6 * density).toInt(),
                (14 * density).toInt(), ((if (old) 16 else 6) * density).toInt(),
            )
            views.setViewVisibility(R.id.mod_as_of, if (old) View.VISIBLE else View.GONE)
            views.setTextViewText(R.id.mod_as_of, data.optString("asOf"))
            views.setTextColor(R.id.mod_as_of, data.optInt("muted"))
            views.setOnClickPendingIntent(
                R.id.mod_as_of,
                PendingIntent.getActivity(
                    context, 4000 + id,
                    Intent(context, WidgetRefreshActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            return views
        }

        /** An old reading's colour: the same, dimmed like an old ring picture. */
        private fun dim(color: Int, old: Boolean): Int =
            if (old) (color and 0x00FFFFFF) or (115 shl 24) else color

        private fun items(data: JSONObject): List<JSONObject> {
            val list = data.optJSONArray("items")
            return (0 until (list?.length() ?: 0)).mapNotNull { list!!.optJSONObject(it) }
        }

        /** What every text kind shares: the tap, the background and the time when old. */
        private fun textBase(context: Context, id: Int, data: JSONObject, layout: Int): RemoteViews {
            val views = RemoteViews(context.packageName, layout)
            views.setOnClickPendingIntent(R.id.widget_root, HomeWidgetStore.open(context, 100 + id, data.text("link")))
            views.setInt(R.id.widget_bg, "setColorFilter", data.optInt("bg"))
            val old = HomeWidgetStore.isOld(data)
            views.setViewVisibility(R.id.mod_as_of, if (old) View.VISIBLE else View.GONE)
            views.setTextViewText(R.id.mod_as_of, data.optString("asOf"))
            views.setTextColor(R.id.mod_as_of, data.optInt("muted"))
            views.setOnClickPendingIntent(
                R.id.mod_as_of,
                PendingIntent.getActivity(
                    context, 4000 + id,
                    Intent(context, WidgetRefreshActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            return views
        }

        private fun viewId(context: Context, name: String) =
            context.resources.getIdentifier(name, "id", context.packageName)

        /** dp of the widget's [option], and the phone's font scale. */
        private fun size(context: Context, id: Int, option: String, fallback: Int): Pair<Int, Float> {
            val manager = AppWidgetManager.getInstance(context)
            return manager.getAppWidgetOptions(id).getInt(option, fallback) to
                context.resources.configuration.fontScale
        }

        /** Up to three figures side by side: as many as the width holds at this font size. */
        private fun statViews(context: Context, id: Int, data: JSONObject): RemoteViews {
            val views = textBase(context, id, data, R.layout.widget_mod_stat)
            val old = HomeWidgetStore.isOld(data)
            val all = items(data)
            val (width, font) = size(context, id, AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
            val fit = ((width - 28) / (90 * font)).toInt().coerceIn(1, 3)
            for (i in 1..3) {
                val item = if (i <= fit) all.getOrNull(i - 1) else null
                views.setViewVisibility(viewId(context, "stat_$i"), if (item == null) View.GONE else View.VISIBLE)
                if (item == null) continue
                views.setTextViewText(viewId(context, "stat_value_$i"), item.optString("value"))
                views.setTextColor(viewId(context, "stat_value_$i"), dim(item.optInt("color"), old))
                views.setTextViewText(viewId(context, "stat_label_$i"), item.optString("label"))
                views.setTextColor(viewId(context, "stat_label_$i"), dim(data.optInt("muted"), old))
            }
            return views
        }

        /**
         * How many rows of [rowDp] (at font size 1) the height holds, and whether the
         * title fits above them too.
         */
        private fun rows(context: Context, id: Int, rowDp: Float, most: Int): Pair<Int, Boolean> {
            val (height, font) = size(context, id, AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 40)
            val rows = ((height - 16) / (rowDp * font)).toInt()
            return if (rows >= 3) (rows - 1).coerceAtMost(most) to true else rows.coerceIn(1, most) to false
        }

        private fun title(views: RemoteViews, data: JSONObject, shown: Boolean, old: Boolean) {
            views.setViewVisibility(R.id.mod_title, if (shown) View.VISIBLE else View.GONE)
            views.setTextViewText(R.id.mod_title, data.optString("title"))
            views.setTextColor(R.id.mod_title, dim(data.optInt("muted"), old))
        }

        /** Up to five lines: as many as the height holds at this font size. */
        private fun listViews(context: Context, id: Int, data: JSONObject): RemoteViews {
            val views = textBase(context, id, data, R.layout.widget_mod_list)
            val old = HomeWidgetStore.isOld(data)
            val all = items(data)
            val (fit, showTitle) = rows(context, id, 20f, 5)
            title(views, data, showTitle, old)
            for (i in 1..5) {
                val line = viewId(context, "line_$i")
                val item = if (i <= fit) all.getOrNull(i - 1) else null
                views.setViewVisibility(line, if (item == null) View.GONE else View.VISIBLE)
                if (item == null) continue
                views.setTextViewText(line, item.optString("text"))
                views.setTextColor(line, dim(item.optInt("color"), old))
            }
            return views
        }

        /** Up to four bars with their label and percentage: as many as the height holds. */
        private fun metersViews(context: Context, id: Int, data: JSONObject): RemoteViews {
            val views = textBase(context, id, data, R.layout.widget_mod_meters)
            val old = HomeWidgetStore.isOld(data)
            val all = items(data)
            val (fit, showTitle) = rows(context, id, 30f, 4)
            title(views, data, showTitle, old)
            for (i in 1..4) {
                val item = if (i <= fit) all.getOrNull(i - 1) else null
                views.setViewVisibility(viewId(context, "meter_$i"), if (item == null) View.GONE else View.VISIBLE)
                if (item == null) continue
                views.setTextViewText(viewId(context, "meter_label_$i"), item.optString("label"))
                views.setTextColor(viewId(context, "meter_label_$i"), dim(data.optInt("text"), old))
                views.setTextViewText(viewId(context, "meter_value_$i"), item.optString("value"))
                views.setTextColor(viewId(context, "meter_value_$i"), dim(item.optInt("color"), old))
                val bar = viewId(context, "meter_bar_$i")
                val bitmap = HomeWidgetStore.image(context, item.text("bar"))
                views.setViewVisibility(bar, if (bitmap == null) View.INVISIBLE else View.VISIBLE)
                if (bitmap != null) {
                    views.setImageViewBitmap(bar, bitmap)
                    views.setInt(bar, "setImageAlpha", if (old) 115 else 255)
                }
            }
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
