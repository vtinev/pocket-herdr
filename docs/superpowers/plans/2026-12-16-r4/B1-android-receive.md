# B1. Receive shares on Android

Files: `app/android/app/src/main/AndroidManifest.xml`, new `K/IncomingShare.kt`,
`K/MainActivity.kt`, `app/test/android_manifest_test.dart`. Read `MainActivity.kt` and
`HomeWidgets.kt` first and follow their style (comments say why, short).

## Manifest

Inside `.MainActivity`, after the launcher filter, two separate filters:

```xml
<!-- Shared from another app: it lands in a chat's composer and is never sent by itself. -->
<intent-filter>
    <action android:name="android.intent.action.SEND"/>
    <category android:name="android.intent.category.DEFAULT"/>
    <data android:mimeType="*/*"/>
</intent-filter>
<intent-filter>
    <action android:name="android.intent.action.SEND_MULTIPLE"/>
    <category android:name="android.intent.category.DEFAULT"/>
    <data android:mimeType="*/*"/>
</intent-filter>
```

## `IncomingShare.kt`

An `object IncomingShare` with:

- `const val MAX_FILE = 8L * 1024 * 1024`, `MAX_FILES = 10`, `MAX_TOTAL = 25L * 1024 * 1024`.
- `fun take(activity: Activity, intent: Intent?, done: () -> Unit)`:
  - Returns at once unless `intent.action` is `ACTION_SEND` or `ACTION_SEND_MULTIPLE`.
  - Ignores an intent with `FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY` (Recents relaunch after
    process death would deliver the same share again).
  - Marks it taken in this process: `intent.action = null` after reading what it needs
    (activity recreation would see it again otherwise).
  - Reads `EXTRA_TEXT` (CharSequence → String, may be null) and the URIs: `EXTRA_STREAM`
    (single `Uri` for SEND, `ArrayList<Uri>` for SEND_MULTIPLE; use the API-33
    `getParcelableExtra(name, Uri::class.java)` when available, the deprecated call
    otherwise) plus every `clipData` item's `uri`. Deduplicate by `uri.toString()`,
    keeping order.
  - Then on a single background thread (`Executors.newSingleThreadExecutor()`, one per
    object) does the copy below and calls `done` on the main thread
    (`activity.runOnUiThread`).
- Copy, for receipt id `UUID.randomUUID().toString()` into
  `File(context.filesDir, "shares/<id>")` (create it):
  - Only `uri.scheme == "content"`; anything else (file:, a path) → rejected `"Not a shared file"`.
  - Name: `OpenableColumns.DISPLAY_NAME` from the resolver (fallback `"shared"`), kept only
    for display; the stored file is `"<index>"` (generated, no user text on disk paths).
    MIME: `contentResolver.getType(uri)` or `"application/octet-stream"`.
  - Over `MAX_FILES` → rejected `"More than 10 files"`.
  - Stream with an 64 KiB buffer, counting bytes; over `MAX_FILE` → delete the partial
    file, rejected `"Over 8 MB"`; over `MAX_TOTAL` overall → rejected `"Over 25 MB in all"`.
  - `SecurityException`/`IOException` (revoked grant, provider gone) → delete partial,
    rejected `"Couldn't read it"`.
  - Nothing to keep (no text, no items, no rejections) → delete the dir, no receipt.
  - Last, write `receipt.json` atomically (write `receipt.json.tmp`, then rename):
    `{"id","text","items":[{"name","mime","path","size"}],"rejected":[{"name","reason"}],"at":<epoch ms>}`
    with `path` the absolute stored file path. Only a dir with `receipt.json` is a receipt.
- `fun pending(context): String` — a JSON array of every `shares/*/receipt.json`, oldest
  `at` first. Also deletes dirs without `receipt.json` older than one hour (a copy that
  died with the process).
- `fun acknowledge(context, id: String)` — validate `id` matches
  `^[0-9a-f-]{36}$`, then delete `shares/<id>` recursively. Anything else: no-op.

## `MainActivity.kt`

- A third channel `"dev.pocketdevdesk/share"` set up in `configureFlutterEngine`, kept in a
  field `share`. Methods: `pending` → `IncomingShare.pending(this)`; `acknowledge` with
  argument `id` → `IncomingShare.acknowledge(this, id)`, `result.success(null)`.
- In `configureFlutterEngine` (after the channel exists) call
  `IncomingShare.take(this, intent) { share?.invokeMethod("changed", null) }`.
- In `onNewIntent`, after the widget link handling:
  `IncomingShare.take(this, intent) { share?.invokeMethod("changed", null) }`.
- Widget links keep working: `widgetLink` only reads `pocketdevdesk:` data URIs; a SEND
  intent has none.

## Tests (first)

`android_manifest_test.dart`:
- `the_app_takes_shares_of_any_kind`: the manifest has a filter with `action.SEND` and a
  separate one with `action.SEND_MULTIPLE`, each with `category.DEFAULT` and
  `mimeType="*/*"` (parse with `RegExp` over `<intent-filter>…</intent-filter>` blocks and
  assert two distinct blocks).
- Existing tests keep passing (no old name, label PocketDev).

Kotlin has no unit test setup here: verify with `cd app && ~/development/flutter/bin/flutter build apk --debug`
(it must compile) and leave device checks to the owner's phone test.
