# 05. Preview: Custom Tabs query, no cleartext, README

**Scope:** `app/android/app/src/main/AndroidManifest.xml`, `app/test/android_manifest_test.dart`, `README.md`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §A, fifth checkbox: assert that no
cleartext or network-security change was added, and document what a preview exposes, how it
closes, and dev servers that refuse a `127.0.0.1` host.

One addition the release plan does not name: url_launcher's README says
`supportsLaunchMode(LaunchMode.inAppBrowserView)` returns false on Android 11+ unless the
manifest's `<queries>` holds the Custom Tabs service intent. Without it every preview would
fall back to the browser app (plan 04b). This plan adds that query; it is not a network
permission.

**Prerequisites:** plan 04c is done. Proof (must print `ok`):

```sh
grep -q "Key('menu-preview')" app/lib/ui/chat/chat_screen.dart && echo ok
```

## Behaviour (rules)

1. The main manifest has no `usesCleartextTraffic` and no `networkSecurityConfig`, and
   `app/android/app/src/main/res/xml/` holds no network security file. Why: the page is
   loaded by Chrome from the phone's own `127.0.0.1`, a secure origin; the app itself never
   loads http.
2. The main manifest's `<queries>` holds
   `<action android:name="android.support.customtabs.action.CustomTabsService"/>`.
3. README: one row in "What you can do" and a "Web preview" section after "Mods".

Today rule 1 already holds and rule 2 does not: the new test fails on the query line only
(checked 2026-12-14: the manifest's `<queries>` has PROCESS_TEXT and two VIEW intents).

## Steps

- [x] 1. **Add the failing test.** In `app/test/android_manifest_test.dart`, inside `main()`
  after the test `the_app_can_hand_its_update_to_the_installer` (its `  });`), add:

```dart

  test('a_preview_needs_no_cleartext_and_can_use_a_custom_tab', () {
    // Chrome loads the preview from the phone's own 127.0.0.1, a secure origin: the app
    // never loads http itself, so nothing may relax cleartext rules.
    final main = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(main, isNot(contains('usesCleartextTraffic')));
    expect(main, isNot(contains('networkSecurityConfig')));
    final xml = Directory('android/app/src/main/res/xml');
    final names = xml.existsSync()
        ? [for (final f in xml.listSync()) f.uri.pathSegments.last]
        : <String>[];
    expect(names.where((n) => n.contains('network_security')), isEmpty);
    // Without this query, supportsLaunchMode(inAppBrowserView) is false on Android 11+.
    expect(
      main,
      contains('android.support.customtabs.action.CustomTabsService'),
    );
  });
```

  Check: only this test fails, on the CustomTabsService line:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/android_manifest_test.dart) ; echo "exit=$?  (expected: non-zero, 1 failure)"
```

- [x] 2. **The query.** In `app/android/app/src/main/AndroidManifest.xml`, inside `<queries>`,
  after the last `<intent>` block (the one with `<data android:scheme="http"/>`) and before
  `</queries>`, add:

```xml
        <!-- Lets a web preview open in a browser tab over the app (Custom Tabs). -->
        <intent>
            <action android:name="android.support.customtabs.action.CustomTabsService"/>
        </intent>
```

  Check: `(cd app && flutter test test/android_manifest_test.dart)` passes (3 tests), with
  the PATH export first.

- [x] 3. **README.** In `README.md`:
  - in the table under `## What you can do`, after the row starting `| **Files and notes** |`,
    add the row:

```markdown
| **Web preview** | Open a dev server running on a machine in a browser tab on the phone, through the app's SSH connection. Pick a listening port or type one. |
```

  - insert this section just before the line `## Build from source`:

```markdown
## Web preview

In a chat, More → Preview lists the ports that programs of your user listen on, on that machine's loopback (`127.0.0.1` or `::1`), with the program and its folder. Pick one or type a port. The app forwards a port on the phone's own `127.0.0.1` to it over the machine's SSH connection and opens it in a browser tab over the app. Because the page comes from `127.0.0.1`, the browser treats it as a secure origin: service workers and hot reload over WebSocket work, and the app needs no cleartext exception.

What it exposes: while a preview is open, any app on the phone can reach the forwarded port on the phone's `127.0.0.1`, just as you can. Only that one port of that one machine is forwarded, and only one preview is open at a time.

How it closes: Close in the chat's "Preview open" bar or in the notification, opening another preview, the machine's connection dropping, or ten minutes without any connection through it. It never reopens by itself. While it is open, a quiet notification says so and keeps the connection up in the background.

If the dev server answers with a "blocked host" or "invalid host header" page, it checks the `Host` header, which is `127.0.0.1:<port>`: add `127.0.0.1` to its allowed hosts (Vite `server.allowedHosts`, webpack-dev-server `allowedHosts`, Django `ALLOWED_HOSTS`, Rails `config.hosts`). The phone uses the same port number as the machine when it is free and at least 1024; otherwise it picks another, and a page that hard-codes its own port (some hot-reload clients) then needs that port set to match.

```

- [x] 4. **Check.** Run the final check below.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/android_manifest_test.dart)
grep -q 'android.support.customtabs.action.CustomTabsService' app/android/app/src/main/AndroidManifest.xml
! grep -q 'usesCleartextTraffic' app/android/app/src/main/AndroidManifest.xml
! grep -q 'networkSecurityConfig' app/android/app/src/main/AndroidManifest.xml
grep -q '^## Web preview$' README.md
grep -q '| \*\*Web preview\*\* |' README.md
grep -q 'any app on the phone can reach the forwarded port' README.md
grep -q 'allowedHosts' README.md
echo "plan 05 ok"
```
