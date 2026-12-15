# 13: Android layouts for stat, list and meters, and their docs

Release plan: `docs/superpowers/plans/2026-12-14-previews-gallery.md` §B2, second checkbox (Android half) and third checkbox (docs). Names from `00-contracts.md` (Android layouts: `widget_mod_stat.xml`, `widget_mod_list.xml`, `widget_mod_meters.xml` beside `widget_mod.xml`).

**Scope:** `app/android/app/src/main/kotlin/dev/pocketherdr/pocket_herdr/HomeWidgets.kt`, `app/android/app/src/main/res/layout/widget_mod_stat.xml` (new), `app/android/app/src/main/res/layout/widget_mod_list.xml` (new), `app/android/app/src/main/res/layout/widget_mod_meters.xml` (new), `docs/MODS.md`, `docs/TODO.md`. Do not touch anything else. Do not commit.

## Prerequisites

Plan 12 (the app writes `kind` and `items`). Proof (prints `ok`):

```sh
grep -q "'kind': kind," app/lib/ui/widgets/widget_feed.dart && echo ok
```

## What Android reads

Per placed mod widget, `HomeWidgetStore.read(context, "mod:<machine>/<name>")` gives the JSON that plan 12 writes: `kind` (`rings`, `stat`, `list`, `meters`; missing means `rings`, as an older app wrote), `items` for the text kinds, `rings` for rings, plus `link`, `title`, `asOf`, `writtenAt`, `bg`, `text`, `muted`. Each item has its text and `color` (ARGB int); meters also `bar` (a picture path in the app's widgets folder).

## Rules

1. `ModWidget.views` picks the layout by `kind`: `stat` → `widget_mod_stat`, `list` → `widget_mod_list`, `meters` → `widget_mod_meters`; anything else, and no data yet, → the rings code exactly as today (moved, not changed, into `ringViews`).
2. Text is native `TextView`s in `sp`, so it scales with the phone's font size and TalkBack reads it. No contentDescription on the text kinds' root: it would hide the texts from TalkBack.
3. How many items show: `stat` by width (`OPTION_APPWIDGET_MIN_WIDTH`), about 90 dp per figure at font scale 1, 1 to 3. `list` (20 dp per line) and `meters` (30 dp per row) by height (`OPTION_APPWIDGET_MAX_HEIGHT`), both times the font scale; with room for 3 rows or more the mod's title shows above them and takes one row. Always at least 1. The first items are the ones shown.
4. An old reading (`HomeWidgetStore.isOld`) shows its "as of" time at the bottom, and every text colour is dimmed to alpha 115 and every bar picture to image alpha 115, the same dimming as an old ring.
5. A tap opens the mod (`HomeWidgetStore.open(context, 100 + id, link)`), as rings do. The background is tinted with `bg`.
6. Bars are pictures from the app's widgets folder only (`HomeWidgetStore.image`); a missing picture leaves its row's text and hides the bar (INVISIBLE, so rows keep their height).

## Steps

There are no Kotlin unit tests in this project. The checks here are that the Dart tests still pass and that `flutter build apk --debug` compiles the Kotlin and the layouts. Looking at it on a phone is the owner's step (the end of this plan).

- [ ] 1. Create `app/android/app/src/main/res/layout/widget_mod_stat.xml` with exactly:

```xml
<?xml version="1.0" encoding="utf-8"?>
<!-- A mod's stat widget: up to three figures side by side, as text, on a pill. -->
<FrameLayout xmlns:android="http://schemas.android.com/apk/res/android"
    android:id="@+id/widget_root"
    android:layout_width="match_parent"
    android:layout_height="match_parent">

    <ImageView
        android:id="@+id/widget_bg"
        android:layout_width="match_parent"
        android:layout_height="match_parent"
        android:scaleType="fitXY"
        android:src="@drawable/widget_pill_bg"
        android:tint="#FF1C1B1A"
        android:importantForAccessibility="no" />

    <LinearLayout
        android:id="@+id/stat_items"
        android:layout_width="match_parent"
        android:layout_height="match_parent"
        android:orientation="horizontal"
        android:gravity="center"
        android:paddingStart="14dp"
        android:paddingEnd="14dp"
        android:paddingTop="4dp"
        android:paddingBottom="4dp">

        <LinearLayout
            android:id="@+id/stat_1"
            android:layout_width="0dp"
            android:layout_height="wrap_content"
            android:layout_weight="1"
            android:orientation="vertical"
            android:gravity="center"
            android:visibility="gone">

            <TextView
                android:id="@+id/stat_value_1"
                android:layout_width="wrap_content"
                android:layout_height="wrap_content"
                android:ellipsize="end"
                android:maxLines="1"
                android:textColor="#FFE8E4DE"
                android:textSize="20sp"
                android:textStyle="bold" />

            <TextView
                android:id="@+id/stat_label_1"
                android:layout_width="wrap_content"
                android:layout_height="wrap_content"
                android:ellipsize="end"
                android:maxLines="1"
                android:textColor="#FF9A948C"
                android:textSize="12sp" />
        </LinearLayout>

        <LinearLayout
            android:id="@+id/stat_2"
            android:layout_width="0dp"
            android:layout_height="wrap_content"
            android:layout_weight="1"
            android:orientation="vertical"
            android:gravity="center"
            android:visibility="gone">

            <TextView
                android:id="@+id/stat_value_2"
                android:layout_width="wrap_content"
                android:layout_height="wrap_content"
                android:ellipsize="end"
                android:maxLines="1"
                android:textColor="#FFE8E4DE"
                android:textSize="20sp"
                android:textStyle="bold" />

            <TextView
                android:id="@+id/stat_label_2"
                android:layout_width="wrap_content"
                android:layout_height="wrap_content"
                android:ellipsize="end"
                android:maxLines="1"
                android:textColor="#FF9A948C"
                android:textSize="12sp" />
        </LinearLayout>

        <LinearLayout
            android:id="@+id/stat_3"
            android:layout_width="0dp"
            android:layout_height="wrap_content"
            android:layout_weight="1"
            android:orientation="vertical"
            android:gravity="center"
            android:visibility="gone">

            <TextView
                android:id="@+id/stat_value_3"
                android:layout_width="wrap_content"
                android:layout_height="wrap_content"
                android:ellipsize="end"
                android:maxLines="1"
                android:textColor="#FFE8E4DE"
                android:textSize="20sp"
                android:textStyle="bold" />

            <TextView
                android:id="@+id/stat_label_3"
                android:layout_width="wrap_content"
                android:layout_height="wrap_content"
                android:ellipsize="end"
                android:maxLines="1"
                android:textColor="#FF9A948C"
                android:textSize="12sp" />
        </LinearLayout>
    </LinearLayout>

    <TextView
        android:id="@+id/mod_as_of"
        android:layout_width="wrap_content"
        android:layout_height="wrap_content"
        android:layout_gravity="bottom|center_horizontal"
        android:layout_marginBottom="3dp"
        android:textColor="#FF9A948C"
        android:textSize="10sp"
        android:visibility="gone" />
</FrameLayout>
```

- [ ] 2. Create `app/android/app/src/main/res/layout/widget_mod_list.xml` with exactly:

```xml
<?xml version="1.0" encoding="utf-8"?>
<!-- A mod's list widget: its title, then up to five lines of text. -->
<FrameLayout xmlns:android="http://schemas.android.com/apk/res/android"
    android:id="@+id/widget_root"
    android:layout_width="match_parent"
    android:layout_height="match_parent">

    <ImageView
        android:id="@+id/widget_bg"
        android:layout_width="match_parent"
        android:layout_height="match_parent"
        android:scaleType="fitXY"
        android:src="@drawable/widget_bg"
        android:tint="#FF1C1B1A"
        android:importantForAccessibility="no" />

    <LinearLayout
        android:layout_width="match_parent"
        android:layout_height="match_parent"
        android:orientation="vertical"
        android:gravity="center_vertical"
        android:paddingStart="16dp"
        android:paddingEnd="16dp"
        android:paddingTop="8dp"
        android:paddingBottom="8dp">

        <TextView
            android:id="@+id/mod_title"
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:layout_marginBottom="2dp"
            android:ellipsize="end"
            android:maxLines="1"
            android:textColor="#FF9A948C"
            android:textSize="12sp"
            android:textStyle="bold"
            android:visibility="gone" />

        <TextView
            android:id="@+id/line_1"
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:ellipsize="end"
            android:maxLines="1"
            android:textColor="#FFE8E4DE"
            android:textSize="14sp"
            android:visibility="gone" />

        <TextView
            android:id="@+id/line_2"
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:ellipsize="end"
            android:maxLines="1"
            android:textColor="#FFE8E4DE"
            android:textSize="14sp"
            android:visibility="gone" />

        <TextView
            android:id="@+id/line_3"
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:ellipsize="end"
            android:maxLines="1"
            android:textColor="#FFE8E4DE"
            android:textSize="14sp"
            android:visibility="gone" />

        <TextView
            android:id="@+id/line_4"
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:ellipsize="end"
            android:maxLines="1"
            android:textColor="#FFE8E4DE"
            android:textSize="14sp"
            android:visibility="gone" />

        <TextView
            android:id="@+id/line_5"
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:ellipsize="end"
            android:maxLines="1"
            android:textColor="#FFE8E4DE"
            android:textSize="14sp"
            android:visibility="gone" />
    </LinearLayout>

    <TextView
        android:id="@+id/mod_as_of"
        android:layout_width="wrap_content"
        android:layout_height="wrap_content"
        android:layout_gravity="bottom|center_horizontal"
        android:layout_marginBottom="3dp"
        android:textColor="#FF9A948C"
        android:textSize="10sp"
        android:visibility="gone" />
</FrameLayout>
```

- [ ] 3. Create `app/android/app/src/main/res/layout/widget_mod_meters.xml` with exactly:

```xml
<?xml version="1.0" encoding="utf-8"?>
<!-- A mod's meters widget: its title, then up to four bars, each under its label and percentage. -->
<FrameLayout xmlns:android="http://schemas.android.com/apk/res/android"
    android:id="@+id/widget_root"
    android:layout_width="match_parent"
    android:layout_height="match_parent">

    <ImageView
        android:id="@+id/widget_bg"
        android:layout_width="match_parent"
        android:layout_height="match_parent"
        android:scaleType="fitXY"
        android:src="@drawable/widget_bg"
        android:tint="#FF1C1B1A"
        android:importantForAccessibility="no" />

    <LinearLayout
        android:layout_width="match_parent"
        android:layout_height="match_parent"
        android:orientation="vertical"
        android:gravity="center_vertical"
        android:paddingStart="16dp"
        android:paddingEnd="16dp"
        android:paddingTop="8dp"
        android:paddingBottom="8dp">

        <TextView
            android:id="@+id/mod_title"
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:layout_marginBottom="2dp"
            android:ellipsize="end"
            android:maxLines="1"
            android:textColor="#FF9A948C"
            android:textSize="12sp"
            android:textStyle="bold"
            android:visibility="gone" />

        <LinearLayout
            android:id="@+id/meter_1"
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:layout_marginTop="2dp"
            android:orientation="vertical"
            android:visibility="gone">

            <LinearLayout
                android:layout_width="match_parent"
                android:layout_height="wrap_content"
                android:orientation="horizontal">

                <TextView
                    android:id="@+id/meter_label_1"
                    android:layout_width="0dp"
                    android:layout_height="wrap_content"
                    android:layout_weight="1"
                    android:ellipsize="end"
                    android:maxLines="1"
                    android:textColor="#FFE8E4DE"
                    android:textSize="13sp" />

                <TextView
                    android:id="@+id/meter_value_1"
                    android:layout_width="wrap_content"
                    android:layout_height="wrap_content"
                    android:layout_marginStart="8dp"
                    android:maxLines="1"
                    android:textColor="#FFE8E4DE"
                    android:textSize="13sp" />
            </LinearLayout>

            <ImageView
                android:id="@+id/meter_bar_1"
                android:layout_width="match_parent"
                android:layout_height="6dp"
                android:layout_marginTop="3dp"
                android:scaleType="fitXY"
                android:importantForAccessibility="no" />
        </LinearLayout>

        <LinearLayout
            android:id="@+id/meter_2"
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:layout_marginTop="2dp"
            android:orientation="vertical"
            android:visibility="gone">

            <LinearLayout
                android:layout_width="match_parent"
                android:layout_height="wrap_content"
                android:orientation="horizontal">

                <TextView
                    android:id="@+id/meter_label_2"
                    android:layout_width="0dp"
                    android:layout_height="wrap_content"
                    android:layout_weight="1"
                    android:ellipsize="end"
                    android:maxLines="1"
                    android:textColor="#FFE8E4DE"
                    android:textSize="13sp" />

                <TextView
                    android:id="@+id/meter_value_2"
                    android:layout_width="wrap_content"
                    android:layout_height="wrap_content"
                    android:layout_marginStart="8dp"
                    android:maxLines="1"
                    android:textColor="#FFE8E4DE"
                    android:textSize="13sp" />
            </LinearLayout>

            <ImageView
                android:id="@+id/meter_bar_2"
                android:layout_width="match_parent"
                android:layout_height="6dp"
                android:layout_marginTop="3dp"
                android:scaleType="fitXY"
                android:importantForAccessibility="no" />
        </LinearLayout>

        <LinearLayout
            android:id="@+id/meter_3"
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:layout_marginTop="2dp"
            android:orientation="vertical"
            android:visibility="gone">

            <LinearLayout
                android:layout_width="match_parent"
                android:layout_height="wrap_content"
                android:orientation="horizontal">

                <TextView
                    android:id="@+id/meter_label_3"
                    android:layout_width="0dp"
                    android:layout_height="wrap_content"
                    android:layout_weight="1"
                    android:ellipsize="end"
                    android:maxLines="1"
                    android:textColor="#FFE8E4DE"
                    android:textSize="13sp" />

                <TextView
                    android:id="@+id/meter_value_3"
                    android:layout_width="wrap_content"
                    android:layout_height="wrap_content"
                    android:layout_marginStart="8dp"
                    android:maxLines="1"
                    android:textColor="#FFE8E4DE"
                    android:textSize="13sp" />
            </LinearLayout>

            <ImageView
                android:id="@+id/meter_bar_3"
                android:layout_width="match_parent"
                android:layout_height="6dp"
                android:layout_marginTop="3dp"
                android:scaleType="fitXY"
                android:importantForAccessibility="no" />
        </LinearLayout>

        <LinearLayout
            android:id="@+id/meter_4"
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:layout_marginTop="2dp"
            android:orientation="vertical"
            android:visibility="gone">

            <LinearLayout
                android:layout_width="match_parent"
                android:layout_height="wrap_content"
                android:orientation="horizontal">

                <TextView
                    android:id="@+id/meter_label_4"
                    android:layout_width="0dp"
                    android:layout_height="wrap_content"
                    android:layout_weight="1"
                    android:ellipsize="end"
                    android:maxLines="1"
                    android:textColor="#FFE8E4DE"
                    android:textSize="13sp" />

                <TextView
                    android:id="@+id/meter_value_4"
                    android:layout_width="wrap_content"
                    android:layout_height="wrap_content"
                    android:layout_marginStart="8dp"
                    android:maxLines="1"
                    android:textColor="#FFE8E4DE"
                    android:textSize="13sp" />
            </LinearLayout>

            <ImageView
                android:id="@+id/meter_bar_4"
                android:layout_width="match_parent"
                android:layout_height="6dp"
                android:layout_marginTop="3dp"
                android:scaleType="fitXY"
                android:importantForAccessibility="no" />
        </LinearLayout>
    </LinearLayout>

    <TextView
        android:id="@+id/mod_as_of"
        android:layout_width="wrap_content"
        android:layout_height="wrap_content"
        android:layout_gravity="bottom|center_horizontal"
        android:layout_marginBottom="3dp"
        android:textColor="#FF9A948C"
        android:textSize="10sp"
        android:visibility="gone" />
</FrameLayout>
```

Check the three parse as XML:

```sh
python3 -c "import xml.dom.minidom as m; [m.parse('app/android/app/src/main/res/layout/widget_mod_' + k + '.xml') for k in ('stat', 'list', 'meters')]; print('xml ok')"
```

- [ ] 4. In `app/android/app/src/main/kotlin/dev/pocketherdr/pocket_herdr/HomeWidgets.kt`, class `ModWidget`, companion object. Find:

```kotlin
        fun views(context: Context, id: Int): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.widget_mod)
            val manager = AppWidgetManager.getInstance(context)
            val key = HomeWidgetStore.modFor(context, id)
            val data = key?.let { HomeWidgetStore.read(context, it) }
```

Replace those five lines with the block below. The rest of the old function body (from `views.setOnClickPendingIntent(R.id.widget_root, ...` to its `return views` and `}`) stays as it is and becomes the body of `ringViews`.

```kotlin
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
```

- [ ] 5. Same file. Find the end of the (now) `ringViews` function, which is also the end of the companion object and of the class:

```kotlin
            views.setViewVisibility(R.id.mod_as_of, if (old) View.VISIBLE else View.GONE)
            views.setTextViewText(R.id.mod_as_of, data.optString("asOf"))
            views.setTextColor(R.id.mod_as_of, data.optInt("muted"))
            return views
        }
    }
}
```

Insert the block below between the `        }` that closes `ringViews` and the `    }` that closes the companion object:

```kotlin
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
```

The helper is named `viewId`, not `id`, on purpose: every function here has a parameter `id: Int`, and a call `id(context, ...)` would not resolve to the helper.

- [ ] 6. Build the debug APK (this compiles the Kotlin and links the layouts):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Android/sdk}" JAVA_HOME="${JAVA_HOME:-$HOME/Android/jdk17}"
(cd app && flutter build apk --debug)
```

Expected: `✓ Built build/app/outputs/flutter-apk/app-debug.apk` (about 1–2 minutes; warnings about plugins and "Built-in Kotlin" are normal). A Kotlin error names the file and line: compare with the blocks above. `Unresolved reference: mod_title` (or another id) means a layout file was not saved under `res/layout/`.

- [ ] 7. Docs. In `docs/MODS.md`, find the paragraph that ends the widget section:

```
The widget is drawn when the home strips run and shows its time once it is older
than 15 minutes; a tap opens the mod's page.
```

and insert right after it (one blank line before and after):

````markdown
#### Stat, list and meters

Three more layouts are drawn with the phone's own text, so they follow its font
size and TalkBack reads them:

```json
{"widget": {"type": "stat", "items": [
  {"label": "Root", "value": "26%", "tone": "warn"},
  {"label": "Free", "value": "694 GiB"}
]}}
```

| Type | Items | Shows |
|---|---|---|
| `stat` | Up to 3 `{label, value, tone?}`; `value` is text or a number. | Figures side by side, each value large over its label. |
| `list` | Up to 5 lines, each a string or `{text, tone?}`. | One line each, under the mod's title when the widget is tall enough. |
| `meters` | Up to 4 `{label, value, max?, tone?}` (`max` defaults to 100), and an optional `unit` for the whole widget. | A bar each, with its label and percentage (then `unit`). |

Items past the limit are dropped and an item of the wrong shape is skipped. A
narrow or short widget shows the first items that fit. `tone: "bad"`, and a meter
from 90%, draws in the attention colour; `muted` is grey; everything else is white.
An old reading is dimmed with its time, as for rings.
````

Then in `docs/TODO.md`, find the line `## 6. Release` and insert right BEFORE it (keep a blank line before `## 6. Release`):

```markdown
Mods:
- A mod widget built from the page's blocks: needs a painter for blocks in
  widget_painter.dart.

```

- [ ] 8. The Dart side still passes:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/widget_feed_test.dart test/wire_fixtures_test.dart test/widget_painter_test.dart && flutter analyze)
```

## On the phone (the owner, not the executing model)

With the gallery mods of plans 14–16 installed (Disk: `stat`, Git work: `list`, System load: `meters`), add a Mod widget for each and check: the smallest size (one cell high) and the largest; with the phone's largest font size the figures and lines stay readable and fewer show rather than clip; TalkBack reads each figure and line; after 15 minutes without the app the widget is dimmed with "as of"; a tap opens the mod's page. The bar picture (720 × 18 px) is stretched to the widget's width; check its round ends at the widest size. Record the result in `docs/phone-test.md`.

The Kotlin and the layouts were built with `flutter build apk --debug` in a copy of the repository with exactly these blocks (plans 11 and 12 applied): built clean.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Android/sdk}" JAVA_HOME="${JAVA_HOME:-$HOME/Android/jdk17}"
python3 -c "import xml.dom.minidom as m; [m.parse('app/android/app/src/main/res/layout/widget_mod_' + k + '.xml') for k in ('stat', 'list', 'meters')]"
K=app/android/app/src/main/kotlin/dev/pocketherdr/pocket_herdr/HomeWidgets.kt
grep -q '"stat" -> return statViews(context, id, data)' $K
grep -q '"list" -> return listViews(context, id, data)' $K
grep -q '"meters" -> return metersViews(context, id, data)' $K
grep -q 'private fun ringViews(context: Context, id: Int, key: String?, data: JSONObject?): RemoteViews' $K
grep -q 'R.layout.widget_mod_stat' $K
grep -q '#### Stat, list and meters' docs/MODS.md
grep -q 'A mod widget built from the page' docs/TODO.md
(cd app && flutter test test/widget_feed_test.dart test/wire_fixtures_test.dart test/widget_painter_test.dart)
(cd app && flutter analyze)
(cd app && flutter build apk --debug)
echo 'plan 13 ok'
```
