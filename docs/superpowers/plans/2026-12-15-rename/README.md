# Rename pocket-herdr to PocketDevDesk

Replaces the "keep every identifier" draft in `../2026-12-14-rename.md`. The owner has
picked the name, PocketDevDesk (`vtinev/pocketdevdesk-demo-mod` already uses it). There are
no users yet, so **everything changes and nothing is kept for compatibility**. That covers
the Android id, the Kotlin package, the folders on machines, the herdr-core label, the link
scheme and the repo. There are no shims, symlinks, one-time moves or old names accepted.
The owner cleans their own machines and phone by hand (Phase 8).

Not renamed, ever:
- herdr upstream names: `herdr`, `herdr-core`, `herdr-app`, `hc`, `herdr.dev`, `herdr.space`.
- `pocketd`: the companion keeps its name.
- The other `pocket-*` herdr-core labels: `pocket-kind`, `pocket-title`, `pocket-backend`,
  `pocket-stale`, `pocket-scratch`. Also `.pocket-origin.json`, the tmux session `pocket`,
  the `POCKET_*` env vars and `PocketTheme`. All of these still read as "Pocket".
- `CHANGELOG.md`, which release-please wrote and which is history.
- `docs/superpowers/plans/**`, the historical plans. They stay as written, apart from one
  "superseded" line added to `2026-12-14-rename.md`.
- `fixtures/codex/model-picker/00-idle-table.txt`, which was captured from a real agent and
  is never hand-edited.

## 1. Still open (owner)

1. **Release key alias.** *Recommendation: keep the alias `pocket-herdr`; rename only the
   files.* The alias is a label inside the keystore. Nobody sees it, and Android trusts the
   key and certificate, not the alias. Renaming it (`keytool -changealias`) rewrites the
   keystore and needs the CI secret changed in the same step. A mistake there blocks every
   release build, and the gain is nothing. Phase 8.5 has the exact steps if you want it
   anyway.
2. **Launcher label length.** "PocketDevDesk" is 13 characters, and some launchers cut
   labels at about 10–12. *Recommendation: use it and check on the phone* (Phase 8.3).
   Change it only if it shows truncated.
3. **A one-line "Formerly pocket-herdr." under the README title** helps anyone who knew or
   searched for the old name. *Recommendation: keep that one line*; it is not a shim. Delete
   it if you want no trace of the old name.

Settled, and no longer open:
- **Android id.** `applicationId` = `namespace` = Kotlin package = **`dev.pocketdevdesk.app`**.
  It is reverse-DNS, short, and leaves room for `dev.pocketdevdesk.*` siblings; it is not
  the Flutter-default doubled `pocketdevdesk.pocketdevdesk`. This makes it a new app, so
  the owner's phone must uninstall pocket-herdr, install PocketDevDesk, add the machines
  again, authorise the new SSH key on each one, and place the widgets again.
- **Repo.** Renamed to `vtinev/pocketdevdesk` in Phase 8.
- **Folders, label and scheme.** New names only.

## 2. Spellings

| Context | Spelling | Why |
|---|---|---|
| Display (launcher label, notifications, Licences, README, docs prose, art) | `PocketDevDesk` | the brand as the owner writes it |
| Repo slug, release APK, folders on machines, link scheme, herdr-core label, method channels, user agents, release-please package, SSH key comment | `pocketdevdesk` | Matches `pocketdevdesk-demo-mod`. Schemes and paths are case-sensitive, so lowercase is the safe form. One word keeps the slug and the scheme identical |
| Dart package (`app/pubspec.yaml` `name:`) | `pocketdevdesk` | Dart allows `lowercase_with_underscores`, and one lowercase word is valid, so `pocket_dev_desk` is not needed anywhere |
| Dart class | `PocketDevDeskApp` | UpperCamelCase |
| applicationId / namespace / Kotlin package | `dev.pocketdevdesk.app` | above |
| Kotlin source dir | `app/android/app/src/main/kotlin/dev/pocketdevdesk/app/` | follows the package |

## 3. Inventory

`git grep -n -i -E 'pocket[-_ ]?herdr'` at `db006b7` plus the working tree finds 908 hits
in about 230 files. Classes: **a** = safe text change. **b** = breaks what is installed, so
the owner does a manual step (there are no users, so there are no shims). **c** =
external, owner only. **d** = leave alone.

| Location | Hits | What | Class |
|---|---|---|---|
| `app/pubspec.yaml:1` `name: pocket_herdr` | 1 | Dart package | a |
| `app/test/**` `package:pocket_herdr/` (`app/lib` uses relative imports: 0) | ~500 in 73 files | imports | a |
| `PocketHerdrApp` / `_PocketHerdrAppState` in `app/lib/app.dart`, `app/lib/main.dart`, `app/test/{open_chat,smoke}_test.dart` | ~15 | class | a |
| `app/README.md:1` | 1 | title | a |
| `app/pocket_herdr.iml` | file | ignored (`*.iml`), IDE only | d (the IDE remakes it) |
| `app/android/app/build.gradle.kts:19,38` namespace, applicationId | 2 | app identity | **b**: new app, reinstall (Phase 8.3) |
| `app/android/app/src/main/kotlin/dev/pocketherdr/pocket_herdr/{MainActivity,HomeWidgets}.kt` (dir + `package` lines) | 2 files | Kotlin package | b (same step) |
| `app/android/app/src/main/res/xml/widget_mod_info.xml:8` `dev.pocketherdr.pocket_herdr.ModWidgetConfigure` | 1 | widget configure class FQN | b (same step) |
| `AndroidManifest.xml` components (`.MainActivity`, `.NeedsYouWidget`, `.ModWidget`, …) | 0 literal | relative to `namespace` | follows automatically |
| `AndroidManifest.xml:112` `${applicationId}.updates` | 0 literal | FileProvider authority | follows automatically |
| `AndroidManifest.xml:13` `android:label="pocket-herdr"` | 1 | launcher label | a |
| `AndroidManifest.xml:61` + `app/lib/data/services/notifier.dart:156` `dev.pocketherdr.STAT_ICON` | 2 | meta-data, both sides in one APK | a |
| `MainActivity.kt:22,42` + `app/lib/data/services/home_widgets.dart:32` + `update_installer.dart:35` `dev.pocketherdr/{widgets,update}` | 4 | method channels | a (both sides together) |
| `MainActivity.kt:103`, `app/lib/ui/notify/notify_policy.dart:17,157,168`, `app/lib/ui/widgets/widget_feed.dart:150,152,208,211`, `notifier.dart:60` `pocketherdr` scheme | 9 | link scheme | a (new scheme only) |
| `HomeWidgets.kt:299,320`, `res/values/widgets.xml:47` | 3 | widget text | a |
| `notifier.dart` channel ids `watching`, `needs_you` | 0 | no name inside | d |
| `notifier.dart:89,142,153` | 3 | notification text | a |
| `app/lib/data/services/installer.dart:45` `$HOME/.pocket-herdr/bin` (+ `app/test/installer_test.dart:76,88,116,148`) | 1+4 | pocketd install dir | b (old dir removed by hand, Phase 8.4) |
| `app/lib/data/services/keys.dart:13` SSH key comment (+ `app/test/keys_test.dart:11`) | 1+1 | new key (the new app makes one anyway) | a; old `authorized_keys` line removed by hand |
| `app/lib/data/services/update_check.dart:75` API URL | 1 | update discovery | c: works after the repo rename |
| `update_check.dart:91` User-Agent | 1 | header | a |
| `app/lib/ui/mods/gallery_page.dart:343`, `app/lib/ui/mods/mods_settings.dart:35` (+ `app/test/mods_test.dart:465`) | 2+1 | mods path text | a |
| `app/lib/ui/notify/notify_controller.dart:80`, `notify_policy.dart:131`, `app/lib/ui/settings/settings_screen.dart:149`, `app/lib/ui/theme/theme_controller.dart:58`, `app/lib/ui/update/update_tile.dart:124` (+ `app/test/update_test.dart:182`) | 5+1 | display | a |
| `app/test/{update,update_download}_test.dart` sample URLs and APK names | ~10 | test data | a |
| `pocketherdr://` in `app/test/{notify_policy,open_chat,widget_feed}_test.dart` | ~30 | link tests | a |
| `pocketd/crates/pocketd/src/mods.rs:1,43`, `gallery.rs:230`, `mod_source.rs:171,634,870`, `main.rs:58`; `pocketd/crates/pocketd/tests/mods.rs:19,527,867,898` | 7+4 | `~/.config/pocket-herdr/{mods,mods-work}` | b (old dir handled by hand) |
| `pocketd/crates/agents/src/opencode/db.rs:14,21`, `opencode/mod.rs:3` | 3 | `~/.pocket-herdr/opencode` mirrors | b (rebuilt from OpenCode's DB in the new dir; old dir removed by hand) |
| `pocketd/crates/pocketd/src/serve.rs:789,2310`, `layout.rs:205`, `pocketd/crates/agents/src/agent.rs:23,419,424`, `pocketd/crates/pocketd/tests/start.rs:65,113,154` | 9 | herdr-core label `pocket-herdr` | b: terminals the old app started show as ordinary terminals |
| `pocketd/crates/pocketd/src/fs.rs:179` temp suffix | 1 | transient | a |
| `pocketd/crates/pocketd/src/starter/collect.py:2,4` | 2 | `mod new` template | a |
| `pocketd/mods/{disk,git-work,system-load}/collect.py:2` | 3 | gallery mod comments (digests change) | a + regenerate `app/assets/gallery.json` |
| `pocketd/mods/plan-quotas/collect.py:2,91,106,176` (comment, User-Agent, `~/.cache/pocket-herdr/plan-quotas/`) | 4 | bundled mod | a (written fresh into the new folder; no version bump needed) |
| `POCKET_*` env vars | ~40 | test/dev knobs | d |
| `.github/workflows/release.yml:76` `out/pocket-herdr-${TAG#v}.apk` | 1 | release asset; the updater takes any `*.apk` | a |
| `.github/workflows/release.yml:45-47` secrets `ANDROID_KEYSTORE_B64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` (and `ANDROID_KEY_PASSWORD` in gradle) | 0 literal | names have no product name. `ANDROID_KEY_ALIAS`'s value is the alias | d (only the value changes, and only if the alias is renamed) |
| `app/android/app/build.gradle.kts:14-77` signing from env | 0 literal | — | d |
| `tool/dev-apk.sh:3,11,12` `~/pocket-herdr-release.jks`, `~/pocket-herdr-release.txt`; `:16` `ANDROID_KEY_ALIAS=pocket-herdr`; `:20,21` `~/pocket-herdr-dev.apk` | 6 | owner's local keystore files (**not opened**) | a for the paths and the APK; the alias as Open 1 |
| `release-please-config.json:6` `package-name` | 1 | release PR title, changelog header (tags have no component) | a |
| `.github/ISSUE_TEMPLATE/config.yml:4,7` | 2 | repo URLs | a |
| `.release-please-manifest.json`, `.github/workflows/{ci,release-please}.yml`, `tool/check*.sh`, `tool/build-*.sh`, `Cargo.toml` | 0 | — | d |
| `README.md` | 14 | title, badges, URLs, images, prose, paths, APK name | a |
| `AGENTS.md:1` (`CLAUDE.md` is a symlink to it) | 1 | title | a |
| `CONTRIBUTING.md:1,24`, `SECURITY.md:3,12,36`, `CODE_OF_CONDUCT.md:40` | 6 | prose, URLs, path | a |
| `docs/design.md` | 9 | name, repo, paths, scheme, app id | a |
| `docs/MODS.md` | 11 | paths, prose, image | a |
| `docs/phone-test.md:1,180,315,329` | 4 | header, paths | a |
| `docs/brand/icon.svg:2` comment | 1 | comment | a |
| `docs/brand/icon-512.png`, launcher mipmaps, `ic_stat_crook` | 0 | the crook mark, no text | d |
| `docs/brand/pingcollie-concept.png` | untracked | not this work | d |
| `docs/images/pocket-herdr-{hero,mods,notes,themes,widgets}.png` | 5 names | from `tool/previews.sh`; hero shows the name and URL, mods shows the path | a (git mv); pixels: owner |
| `docs/images/launch/{1-needs-you,2-chat,3-widgets,4-private,5-notes-mods,thumb}.png` | 6 | from `tool/launch.sh`; slide head reads "pocket-herdr" (`tool/launch/kit.js:16`) | owner re-renders |
| `docs/images/screens/*.png`, `docs/images/launch/screens/*.png` | 15 | Flutter previews; the name shows only on the Licences page (not captured) | owner checks |
| `tool/previews.sh:14`, `tool/previews/hero.html:4,14`, `tool/previews/mods.html:13`, `tool/launch/kit.js:16` | 5 | art sources | a |
| `fixtures/codex/model-picker/00-idle-table.txt:15` | 1 | captured | d |
| `CHANGELOG.md` | 234 | history | d |
| `docs/superpowers/plans/**` | 228 in 50 files | history | d (+ one superseded line) |
| GitHub repo name, description, homepage, topics; local `origin` remote; store or Product Hunt listings | — | — | c (owner) |

## 4. Phases

Rules for every phase:
- Start from a clean tree with everything else committed. At the time of writing, another
  process has about 35 uncommitted files, many of them listed here.
- One Conventional Commit per phase, authored by the owner, with no trailer.
- Do not touch the `d` rows.
- Phases 1–7 are mechanical and suit a cheaper model. Phase 8 is the owner's.
- Do not publish a release between Phase 4 and the repo rename (8.1). Until then the new
  update URL returns 404.

### Phase 1: pocketd names (pocketd/)

Commit: `refactor(pocketd): use the pocketdevdesk folders and label`

1. Change the paths:
   ```bash
   cd pocketd
   sed -i 's#\.config/pocket-herdr/#.config/pocketdevdesk/#g' \
     crates/pocketd/src/mods.rs crates/pocketd/src/gallery.rs crates/pocketd/src/mod_source.rs \
     crates/pocketd/src/main.rs crates/pocketd/tests/mods.rs
   sed -i 's#\.pocket-herdr/opencode#.pocketdevdesk/opencode#g' crates/agents/src/opencode/db.rs crates/agents/src/opencode/mod.rs
   sed -i 's#\.{}\.pocket-herdr-{}#.{}.pocketdevdesk-{}#' crates/pocketd/src/fs.rs
   ```
   Affected lines: `mods.rs:1,43`, `gallery.rs:230`, `mod_source.rs:171,634,870`,
   `main.rs:58`, `tests/mods.rs:19,527,867,898`, `db.rs:14,21`, `opencode/mod.rs:3`,
   `fs.rs:179`. Re-read each after the sed.
2. The label. In `crates/agents/src/agent.rs`, add
   `pub const STARTED_LABEL: &str = "pocketdevdesk";` with the doc comment
   `/// herdr-core label on terminals the phone started.` and export it from the crate root
   if `pocketd` cannot reach it. Then use it everywhere:
   - `agent.rs:23` `contains_key("pocket-herdr")` → `contains_key(STARTED_LABEL)`.
   - `crates/pocketd/src/layout.rs:205` `t.labels.get("pocket-herdr")` → `t.labels.get(agents::STARTED_LABEL)` (match the path `layout.rs` uses for other `agents::` items).
   - `crates/pocketd/src/serve.rs:789` `json!({"pocket-herdr": "1"})` → build the map with `agents::STARTED_LABEL` as the key. The `json!` macro accepts a `(expr): value` key: `json!({ (agents::STARTED_LABEL): "1" })`.
   - `serve.rs:2310` `"pocket-herdr".into()` → `agents::STARTED_LABEL.into()`.
   - Tests: `sed -i 's/"pocket-herdr"/"pocketdevdesk"/g' crates/agents/src/agent.rs crates/pocketd/tests/start.rs` (`agent.rs:419,424`, `start.rs:65,113,154`).

Verify (only when the tree is free):
```bash
cd pocketd && cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test
git grep -n -i -E 'pocket[-_ ]?herdr' -- pocketd/crates   # expect: nothing
```

### Phase 2: bundled and gallery mods

Commit: `chore(mods): name PocketDevDesk in the bundled mods`

```bash
sed -i 's/for pocket-herdr/for PocketDevDesk/' pocketd/mods/{plan-quotas,disk,git-work,system-load}/collect.py pocketd/crates/pocketd/src/starter/collect.py
sed -i 's/the pocket-herdr repository/the PocketDevDesk repository/' pocketd/crates/pocketd/src/starter/collect.py
sed -i 's/"pocket-herdr-plan-quotas\/1.0"/"pocketdevdesk-plan-quotas\/1.0"/; s/at(".cache", "pocket-herdr",/at(".cache", "pocketdevdesk",/g' pocketd/mods/plan-quotas/collect.py
tool/build-gallery.sh            # rewrites app/assets/gallery.json (digests change)
```
Leave the `mod.json` versions alone. With no users, every copy is written fresh into the
new folder.

Verify: `tool/build-gallery.sh --check`;
`(cd pocketd && cargo test -p pocketd --test mods)`;
`git grep -n -i -E 'pocket[-_ ]?herdr' -- pocketd` → nothing.

### Phase 3: Flutter package and app class

Commit: `refactor(app): rename the Dart package to pocketdevdesk`

```bash
cd app
sed -i 's/^name: pocket_herdr$/name: pocketdevdesk/' pubspec.yaml
sed -i 's/^description: A new Flutter project\.$/description: PocketDevDesk, supervise coding agents from your phone./' pubspec.yaml
git grep -l 'package:pocket_herdr/' -- . | xargs sed -i 's#package:pocket_herdr/#package:pocketdevdesk/#g'
git grep -l 'PocketHerdrApp' -- . | xargs sed -i 's/PocketHerdrApp/PocketDevDeskApp/g'
sed -i '1s/.*/# pocketdevdesk/' README.md
```
Then run `flutter pub get`, which rewrites the ignored `.dart_tool/`.

Verify: `git grep -n -E 'pocket_herdr|PocketHerdr' -- app` → nothing. Then run
`$FLUTTER analyze && $FLUTTER test` with `FLUTTER=~/development/flutter/bin/flutter`.

### Phase 4: Android id, app text, channels, scheme

Commit: `feat(app)!: become PocketDevDesk, a new app id` (the `!` is optional; drop it if
you do not want a major bump from release-please. With no users, `feat` alone is enough.)

Android:
```bash
cd app/android/app
sed -i 's/"dev\.pocketherdr\.pocket_herdr"/"dev.pocketdevdesk.app"/g' build.gradle.kts          # :19 namespace, :38 applicationId
mkdir -p src/main/kotlin/dev/pocketdevdesk
git mv src/main/kotlin/dev/pocketherdr/pocket_herdr src/main/kotlin/dev/pocketdevdesk/app
rmdir src/main/kotlin/dev/pocketherdr 2>/dev/null || true
sed -i '1s/^package dev\.pocketherdr\.pocket_herdr$/package dev.pocketdevdesk.app/' src/main/kotlin/dev/pocketdevdesk/app/*.kt
sed -i 's/dev\.pocketherdr\.pocket_herdr\.ModWidgetConfigure/dev.pocketdevdesk.app.ModWidgetConfigure/' src/main/res/xml/widget_mod_info.xml
sed -i 's/android:label="pocket-herdr"/android:label="PocketDevDesk"/; s/dev\.pocketherdr\.STAT_ICON/dev.pocketdevdesk.STAT_ICON/' src/main/AndroidManifest.xml
sed -i 's#"dev\.pocketherdr/widgets"#"dev.pocketdevdesk/widgets"#; s#"dev\.pocketherdr/update"#"dev.pocketdevdesk/update"#; s/it\.scheme == "pocketherdr"/it.scheme == "pocketdevdesk"/' src/main/kotlin/dev/pocketdevdesk/app/MainActivity.kt
sed -i 's/Open pocket-herdr/Open PocketDevDesk/g' src/main/kotlin/dev/pocketdevdesk/app/HomeWidgets.kt src/main/res/values/widgets.xml
```
Then `grep -rn 'pocketherdr\|pocket_herdr' src/ build.gradle.kts` must print nothing. Any
import of `dev.pocketherdr.pocket_herdr.R` or `BuildConfig` is covered by the namespace
change; fix any that is left.

Dart (`app/lib`):
```bash
cd app/lib
sed -i "s#r'\$HOME/.pocket-herdr/bin'#r'\$HOME/.pocketdevdesk/bin'#" data/services/installer.dart
sed -i "s/_comment = 'pocket-herdr'/_comment = 'pocketdevdesk'/" data/services/keys.dart
sed -i "s#repos/vtinev/pocket-herdr/releases#repos/vtinev/pocketdevdesk/releases#; s/userAgentHeader, 'pocket-herdr'/userAgentHeader, 'pocketdevdesk'/" data/services/update_check.dart
sed -i "s#'dev\.pocketherdr/widgets'#'dev.pocketdevdesk/widgets'#" data/services/home_widgets.dart
sed -i "s#'dev\.pocketherdr/update'#'dev.pocketdevdesk/update'#" data/services/update_installer.dart
sed -i "s/dev\.pocketherdr\.STAT_ICON/dev.pocketdevdesk.STAT_ICON/" data/services/notifier.dart
git grep -l 'pocketherdr' -- . | xargs sed -i 's/pocketherdr/pocketdevdesk/g'      # scheme: notify_policy, widget_feed, notifier doc
git grep -l 'pocket-herdr' -- . | xargs sed -i 's#~/.config/pocket-herdr/#~/.config/pocketdevdesk/#g; s/pocket-herdr/PocketDevDesk/g'
```
Check the result by hand on these lines: `notifier.dart:89,142,153`,
`notify_controller.dart:80`, `notify_policy.dart:131`, `settings_screen.dart:149`,
`theme_controller.dart:58`, `update_tile.dart:124`, `gallery_page.dart:343`,
`mods_settings.dart:35`.

Tests (`app/test`):
```bash
cd app/test
git grep -l 'pocketherdr://' -- . | xargs sed -i 's#pocketherdr://#pocketdevdesk://#g'
sed -i "s#\$HOME/.pocket-herdr/bin#\$HOME/.pocketdevdesk/bin#" installer_test.dart
sed -i "s/' pocket-herdr'/' pocketdevdesk'/" keys_test.dart
sed -i 's#~/.config/pocket-herdr/mods#~/.config/pocketdevdesk/mods#' mods_test.dart
sed -i 's#vtinev/pocket-herdr#vtinev/pocketdevdesk#g; s#pocket-herdr-#pocketdevdesk-#g; s/Allow installs from pocket-herdr/Allow installs from PocketDevDesk/' update_test.dart update_download_test.dart
```
Add to `android_manifest_test.dart`: the label is `PocketDevDesk`, and the manifest and
`build.gradle.kts` contain no `pocketherdr`. Add to `notify_policy_test.dart`: a link with
another scheme (`pocketherdr://agent/m1/t1`) parses to null.

Verify: `$FLUTTER analyze && $FLUTTER test`;
`git grep -n -i -E 'pocket[-_ ]?herdr' -- app` → only the negative test's `pocketherdr://` line.

### Phase 5: build, CI, release, keystore paths

Commit: `build: name the release APK and keystore files pocketdevdesk`

```bash
sed -i 's#out/pocket-herdr-\${TAG\#v}\.apk#out/pocketdevdesk-${TAG#v}.apk#' .github/workflows/release.yml
sed -i 's/"package-name": "pocket-herdr"/"package-name": "pocketdevdesk"/' release-please-config.json
sed -i 's#vtinev/pocket-herdr#vtinev/pocketdevdesk#g' .github/ISSUE_TEMPLATE/config.yml
sed -i 's#pocket-herdr-release\.jks#pocketdevdesk-release.jks#g; s#pocket-herdr-release\.txt#pocketdevdesk-release.txt#g; s#pocket-herdr-dev\.apk#pocketdevdesk-dev.apk#g' tool/dev-apk.sh
```
This touches `release.yml:76`, `release-please-config.json:6`, `config.yml:4,7` and
`tool/dev-apk.sh:3,11,12,20,21`. Leave `tool/dev-apk.sh:16`
`ANDROID_KEY_ALIAS=pocket-herdr` as it is (Open 1). Add the comment
`# The key alias keeps the old name: the key must never change.` above it. `dev-apk.sh`
now expects the renamed files, so the owner renames them in Phase 8.5 before using it.

Verify: `git grep -n -i -E 'pocket[-_ ]?herdr' -- .github release-please-config.json tool/dev-apk.sh`
→ only `tool/dev-apk.sh:16`. Then `bash -n tool/dev-apk.sh`.

### Phase 6: docs

Commit: `docs: rename pocket-herdr to PocketDevDesk`

```bash
F="README.md AGENTS.md CONTRIBUTING.md SECURITY.md CODE_OF_CONDUCT.md docs/design.md docs/MODS.md docs/phone-test.md docs/brand/icon.svg"
sed -i 's#vtinev/pocket-herdr#vtinev/pocketdevdesk#g; s#docs/images/pocket-herdr-#docs/images/pocketdevdesk-#g; s#images/pocket-herdr-#images/pocketdevdesk-#g; s#~/\.pocket-herdr/#~/.pocketdevdesk/#g; s#\.config/pocket-herdr/#.config/pocketdevdesk/#g; s#pocketherdr://#pocketdevdesk://#g; s#pocket-herdr-<version>\.apk#pocketdevdesk-<version>.apk#g; s#cd pocket-herdr#cd pocketdevdesk#g' $F
sed -i 's/pocket-herdr/PocketDevDesk/g' $F
```
Then fix by hand:
- `README.md`: after the `# PocketDevDesk` title, add `Formerly pocket-herdr.` (Open 3).
- `docs/design.md:5,420`: the repo is named `` `pocketdevdesk` `` in lowercase (the sed made it `PocketDevDesk`). `:433`: `- App id: \`dev.pocketdevdesk.app\`.`
- `CONTRIBUTING.md:24` and `README.md` code blocks: check that URLs and paths are lowercase.
- `docs/superpowers/plans/2026-12-14-rename.md`: add one line at the top, `Superseded by 2026-12-15-rename/README.md (name chosen: PocketDevDesk; everything renamed, no users yet).`
- `CHANGELOG.md` and every other plan stay untouched.

Verify: `git grep -n -i -E 'pocket[-_ ]?herdr' -- '*.md' '*.svg' ':!docs/superpowers' ':!CHANGELOG.md'`
→ only the README "Formerly" line. `git grep -n 'PocketDevDesk' -- docs/design.md README.md CONTRIBUTING.md | grep -E 'github\.com|~/|\.config'`
→ nothing (no capitalised name in URLs or paths).

### Phase 7: preview and launch sources, image file names

Commit: `docs(brand): rename preview images and their sources`

```bash
for p in hero mods notes themes widgets; do git mv docs/images/pocket-herdr-$p.png docs/images/pocketdevdesk-$p.png; done
sed -i 's#docs/images/pocket-herdr-#docs/images/pocketdevdesk-#' tool/previews.sh
sed -i 's#<b>pocket-herdr</b>#<b>PocketDevDesk</b>#; s#github.com/vtinev/pocket-herdr#github.com/vtinev/pocketdevdesk#' tool/previews/hero.html
sed -i 's#~/.config/pocket-herdr/#~/.config/pocketdevdesk/#' tool/previews/mods.html
sed -i 's#${crook(34)}pocket-herdr<#${crook(34)}PocketDevDesk<#' tool/launch/kit.js
```
Verify: `git grep -n -i -E 'pocket[-_ ]?herdr' -- tool docs/images` → nothing. The PNG
pixels still show the old name until 8.6.

### Phase 8: owner only

1. **Repo.** On GitHub, go to Settings, Rename, and rename `pocket-herdr` to `pocketdevdesk`. Then:
   ```bash
   git remote set-url origin git@github.com:vtinev/pocketdevdesk.git
   gh repo edit vtinev/pocketdevdesk --homepage https://github.com/vtinev/pocketdevdesk/releases/latest
   ```
   Update the description and topics if wanted. GitHub redirects the old web, git and API
   URLs. **Never create a new `vtinev/pocket-herdr`**: that breaks the redirect for every
   old link, clone and badge.
2. **Release.** Merge Phases 1–7 and let release-please open its PR. Publish the draft only
   after step 1. Check that the assets are `pocketdevdesk-<version>.apk` and `SHA256SUMS`.
3. **Phone.** The new app id makes this a separate app.
   - Uninstall pocket-herdr.
   - Install `pocketdevdesk-<version>.apk`.
   - Add each machine again and authorise the new SSH key (comment `pocketdevdesk`).
   - Place the widgets again; turn mods and notifications on again.
   - Check that the launcher label is not truncated (Open 2), that a notification tap and
     a widget tap open the right chat or mod, and that Settings > Updates finds the release.
4. **Each machine, after the new pocketd has run once there** (it creates
   `~/.pocketdevdesk/bin/pocketd-<version>` and `~/.config/pocketdevdesk/mods/plan-quotas`):
   ```bash
   ls ~/.config/pocket-herdr/mods      # any mod you wrote or installed yourself: move it first
   mv ~/.config/pocket-herdr/mods/<your-mod> ~/.config/pocketdevdesk/mods/   # per own mod; gallery mods: reinstall from the app instead
   rm -r ~/.config/pocket-herdr        # old mods + mods-work
   rm -r ~/.pocket-herdr               # old pocketd binaries (bin/) + OpenCode mirrors (opencode/)
   rm -r ~/.cache/pocket-herdr         # Plan Quotas cache
   grep -n ' pocket-herdr$' ~/.ssh/authorized_keys   # then delete that line (the old phone key)
   ```
   Terminals that the old app started in herdr-core carry the label `pocket-herdr=1`. They
   now show as ordinary terminals. End them in herdr-core if they are no longer needed. The
   tmux session `pocket` is unchanged.
5. **Keystore files** (on the dev machine; do not change the key).
   - Rename the files with
     `mv ~/pocket-herdr-release.jks ~/pocketdevdesk-release.jks` and
     `mv ~/pocket-herdr-release.txt ~/pocketdevdesk-release.txt`.
     `tool/dev-apk.sh` expects these names after Phase 5. `POCKET_KEYSTORE` and
     `POCKET_KEYSTORE_INFO` still override them.
   - The CI secret `ANDROID_KEYSTORE_B64` holds the keystore's bytes, not its name, so it
     stays. `ANDROID_KEYSTORE_PASSWORD` and `ANDROID_KEY_PASSWORD` stay too.
   - Only if you decide to rename the alias (Open 1; not recommended):
     1. Back up the `.jks`.
     2. Run `keytool -list -v -keystore ~/pocketdevdesk-release.jks` and note the SHA-256
        fingerprint.
     3. Run `keytool -changealias -alias pocket-herdr -destalias pocketdevdesk -keystore ~/pocketdevdesk-release.jks`.
     4. List the keystore again: the fingerprint must be identical.
     5. In the same sitting, set the repo secret `ANDROID_KEY_ALIAS` to `pocketdevdesk`,
        and change `tool/dev-apk.sh:16` to `ANDROID_KEY_ALIAS=pocketdevdesk`.
     6. Run `tool/dev-apk.sh` and `apksigner verify --print-certs` on the result: the
        certificate digest must equal the previous release's.
   - Also delete `~/pocket-herdr-dev.apk`.
6. **Art.**
   - Run `tool/previews.sh` and `tool/launch.sh` (both need Chromium) and check each image
     with the house-taste checks (launch art is dark).
   - Re-capture `docs/images/screens/*` only if a screen shows the name or a path.
   - Update any store or Product Hunt listing text and images.
7. **Local folder, last, if wanted.** Rename `~/Projects/pocket-herdr` to
   `~/Projects/pocketdevdesk`. In the same step, move
   `~/.claude/projects/-home-kali-linux-Projects-pocket-herdr/` to
   `~/.claude/projects/-home-kali-linux-Projects-pocketdevdesk/`, or Claude's memory for
   this project is lost.

## 5. Final check (after Phase 7)

```bash
git grep -n -i -E 'pocket[-_ ]?herdr' -- ':!docs/superpowers' ':!CHANGELOG.md' ':!fixtures'
```
Expected output, and nothing else:
- `README.md`: `Formerly pocket-herdr.` (Open 3).
- `tool/dev-apk.sh:16`: `ANDROID_KEY_ALIAS=pocket-herdr` (Open 1).
- `app/test/notify_policy_test.dart`: the one negative test that a `pocketherdr://` link is refused.

Then run `tool/check.sh` with `FLUTTER=~/development/flutter/bin/flutter`. It must pass in
full.
