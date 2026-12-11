# Home-screen widgets: "Needs you" and mod strips

Owner picked two Android home-screen widgets (2026-12-11):

1. **Needs you**: how many agents wait on the person, the first one's title and
   question; a tap opens its chat. Nothing waiting: "All clear · N working".
2. **Mod strips**: the enabled mods' one-line strips (as on the home screen),
   tone-coloured; a tap opens that mod's page.

Out of scope: anything that acts from the home screen (answers, sends, model
switches). They need the app's live screen check. Android only.

## Principles that shape it

- **Battery and radio (8):** widgets never poll and never wake anything.
  `updatePeriodMillis="0"`. They show what the app last wrote. The app writes
  only when it already has fresh data: when the agents stream emits (the app is
  open, or the watcher keeps it alive in the background) and when mod strips
  refresh (at most every 5 min, while a machine is up). It writes only when the
  rendered content changed.
- **Honest (4):** both widgets always carry "as of HH:MM", in the theme's muted colour.
  When the app stops watching (no links open), the Needs-you widget says
  "Not watching · as of HH:MM" instead of a count, so a stale "All clear" never
  sits there pretending. A stale machine's agents are left out of the count, and
  the line says "<machine> offline".
- **Attention (1):** the count and first question use the attention colour; at rest
  the widget is plain muted text.
- **Theme:** colours come from the app's current theme (`Tk`), written with the data,
  so the widget matches Dark, Light, Terminal and the rest.

## Design

No new dependency. Same pattern as the update installer: a `MethodChannel` in
`MainActivity.kt`, plus two `AppWidgetProvider`s reading `SharedPreferences`.

### Dart

`app/lib/data/services/home_widgets.dart` (new)

```dart
/// What the home-screen widgets show; written by the app, read by Android.
abstract interface class HomeWidgets {
  Future<void> write(String widget, Map<String, Object?> data);
}

class AndroidHomeWidgets implements HomeWidgets {
  // MethodChannel('dev.pocketherdr/widgets'), method 'write' {widget, json}.
}
```

`app/lib/ui/widgets/widget_feed.dart` (new): pure functions, unit-tested.

```dart
/// The Needs-you widget's content from the agents list; null fields are hidden.
Map<String, Object?> needsYouData(List<MachineAgent> agents, {
  required bool watching, required DateTime now, required WidgetColors colors});

/// The mod widget's content: up to 3 strips.
Map<String, Object?> stripsData(List<HomeStrip> strips, {
  required DateTime now, required WidgetColors colors});
```

Needs-you data: `count`, `title` (first waiting agent, oldest `phaseSinceMs`
first), `question` (`ask.subject`, else "Needs you"), `link`
(`pocketherdr://agent/<m>/<t>`, the same as notifications), `rest` ("All clear ·
3 working" / "+2 more" / "Workstation offline" / "Not watching"), `asOf` ("14:02"),
colours as ARGB ints. Shells don't count.

Mod data: `rows: [{text, tone colour, link: pocketherdr://mod/<m>/<name>}]`,
`asOf`, colours.

`app/lib/ui/widgets/widget_controller.dart` (new): subscribes to
`services.agents.agents` and `ModsController` and the notify controller's
watching state, builds the data, and calls `write` only when the JSON differs
from the last write. Started from `AppServices.start()`.

`parseModLink` next to `parseAgentLink`, and `_openLink` in `app.dart` routes
`pocketherdr://mod/...` to `ModPage` (finding the `ModInfo` in `mods.strips`,
else "That mod isn't on this machine any more." toast).

### Android

- `MainActivity.kt`: channel `dev.pocketherdr/widgets`, `write` stores the JSON in
  `SharedPreferences("widgets")` under the widget name, then broadcasts
  `ACTION_APPWIDGET_UPDATE` to that provider's ids.
  A widget tap is a `PendingIntent` to `MainActivity` with the link as `data`.
  `onNewIntent` and the launch intent forward the link to Dart over the same
  channel (`link` method from Kotlin; `initialLink` from Dart), into the existing
  `notifyTaps` stream / `launchLink`.
- `NeedsYouWidget.kt`, `ModStripsWidget.kt`: `AppWidgetProvider`, `RemoteViews`
  from `res/layout/widget_needs_you.xml` / `widget_mods.xml`, colours set with
  `setTextColor` / `setInt(..., "setColorFilter")` on a rounded background drawable.
  Mod rows: three fixed `TextView`s, hidden when unused (no `RemoteViewsService`).
  Empty, never written: "Open pocket-herdr once to fill this in".
- `res/xml/widget_needs_you_info.xml` (2×1 min, resizable), `widget_mods_info.xml`
  (3×1 min, resizable), `updatePeriodMillis="0"`, preview layouts, labels
  "Needs you" and "Mod strips".
- `AndroidManifest.xml`: the two `<receiver>`s, `exported="false"`.

## Tests

- `test/widget_feed_test.dart`: count and order (oldest waiting first), shells
  skipped, stale machine left out and named, "Not watching", "All clear · N
  working", question falls back to "Needs you"; strips capped at 3 with links.
- `test/widget_controller_test.dart` with a fake `HomeWidgets` and an injected clock:
  writes on change, not on an identical emission; writes the "Not watching" form
  when watching stops in the background.
- `parseModLink` cases; `_openLink` opens `ModPage` for a mod link (app test with fakes).
- Kotlin: none automated; phone check below.

## Verification

1. `tool/check.sh` green.
2. `tool/dev-apk.sh`, install, add both widgets on the phone: a prompt in a scratch
   terminal (labelled, removed afterwards) shows on the widget; a tap opens its chat;
   answering clears it; swipe the app away → "Not watching"; a mod strip shows
   and opens its page; switching theme recolours both.
3. Note in `docs/phone-test.md` the widget checks.

## Commits

- `feat(app): a needs-you widget for the home screen`
- `feat(app): a mod strips widget for the home screen`
