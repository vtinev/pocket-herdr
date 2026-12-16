# On-phone AI: Summarize & Ask about a project

Status: shipped in 0.16.0, 2026-12-16; the LiteRT-LM part was taken out again.

**Change after release:** the LiteRT-LM engine doubled the APK (54 MB to 107 MB: its
native libraries ship in every install) and an imported model was copied twice. Nothing is
bundled now: on-phone means Gemini Nano, which Android (AICore) downloads only when the
person taps Download. Other local models run through the custom endpoint (Ollama, LM
Studio or Termux on the phone). Files imported by 0.16.x are deleted at start. minSdk is
back to Flutter's 24; the ML Kit GenAI libraries are allowed through
`tools:overrideLibrary` and never called below Android 8. Sections below that mention
LiteRT describe what was removed.

Adds on-phone LLM support (Gemini Nano via Android ML Kit GenAI / AICore first, with a
downloadable/importable LiteRT-LM fallback for other `arm64-v8a` phones) and a **Custom
OpenAI-compatible endpoint** (base URL + model + optional API token, for both local
servers like Ollama/LM Studio/PocketPal/Termux and external providers like
OpenAI/OpenRouter/Groq) into the unified `Settings › AI (Experimental)` model picker, and
enables two read-only AI workflows:

1. **Summarize** (existing session action) — now works with either an on-phone model or a
   machine CLI.
2. **Ask about a project** (new action on `ProjectPage`) — answers questions about a
   connected project using targeted, read-only context gathered by `pocketd`, with either
   an on-phone model or a machine CLI.

Check after every step: `tool/check.sh`. Format only touched Dart files (`dart format <file>`).

---

## 1. Constraints & Product Alignment

- **Read-only & safe by construction**: neither Summarize nor Ask Project writes files or
  runs arbitrary shell commands. `pocketd` gathers context with `std::fs` and argv-only
  `git` under short timeouts.
- **Honest about what the phone knows**: the Ask sheet shows which files/snippets were
  sent to the model ("Sources used") and stays disabled when offline or when no model is
  configured. Typed questions survive failures.
- **Battery, radio, and RAM**:
  - `pocketd` caps context payload to `16 KiB` (default) / `32 KiB` (max) so mobile radio
    transfers stay tiny and fit small phone context windows.
  - No model weights are bundled in the APK. Gemini Nano uses Android's system AICore;
    LiteRT models (`.litertlm` / `.task`) are imported or downloaded on-demand to app
    storage.
  - Native LiteRT engine is loaded lazily on a background thread and unloaded after 2
    minutes of idle or when the app backgrounds, avoiding Android LMK kills.
  - All inference runs off the UI thread (`Dispatchers.IO`).

---

## 2. `pocketd` (Rust): Read-Only Transcript & Project Context RPCs

### 2.1 `agent.transcript`
- **File:** `pocketd/crates/pocketd/src/summarize.rs`, `pocketd/crates/pocketd/src/serve.rs`
- **Params:** `{ "terminal": "<id>", "max_chars": 12000 }` (`max_chars` optional, default
  `12_000`, clamped to `1_000..=24_000`).
- **Behavior:** Opens the agent's session log the same way `agent.summarize` does, runs
  `summarize::log_text` (last 200 events, `Message` events formatted as `User:` / `Agent:`),
  and returns `{ "text": "<transcript>", "truncated": bool }`.
- **Errors:** Same terminal/no-log error codes as `agent.summarize`.

### 2.2 `project.context`
- **New file:** `pocketd/crates/pocketd/src/context.rs`
- **Wired in:** `pocketd/crates/pocketd/src/main.rs`, `pocketd/crates/pocketd/src/serve.rs`
- **Params:** `{ "path": "<abs or ~/>", "query": "<question>", "max_bytes": 16000 }`
  - `path`: validated with `fs::resolve` + `canonicalize`, NUL-rejected.
  - `query`: string, max 500 chars (NUL-rejected).
  - `max_bytes`: optional, default `16_000`, clamped to `4_000..=32_000`.
- **Behavior** (all blocking fs work in `tokio::task::spawn_blocking`, git under 2.5 s
  timeout, total deadline 5 s):
  1. **Tree (`tree: Vec<String>`)**: breadth-first walk up to depth 3, max 120 relative
     paths, skipping `.git`, `node_modules`, `target`, `build`, `.dart_tool`, `.venv`,
     `__pycache__`, `dist`, `.next`.
  2. **Git (`git: { branch, status, commits }`)**: argv-only `git -C <root>`:
     - `rev-parse --abbrev-ref HEAD`
     - `status --short` (capped at 40 lines)
     - `log -n 5 --oneline`
     Missing or non-git folder returns `git: null`.
  3. **Docs (`docs: Vec<{ path, text }>`)**: first present of `README.md`, `AGENTS.md`,
     `CLAUDE.md` (up to 2 500 bytes total).
  4. **Snippets (`snippets: Vec<{ path, line, text }>`)**:
     - Extract lowercase search terms from `query` (split on non-alphanumeric, drop words
       < 3 chars and common stop words, keep up to 8 terms).
     - Walk UTF-8 text files under `root` (skip binary files with NUL in first 4 KiB, skip
       files > 512 KiB, skip ignored dirs, scan cap 2 000 files).
     - Score files by distinct term hits; return up to 8 snippets (±8 lines around best
       match per file) until remaining `max_bytes` budget is reached.
- **Return shape:**
  ```json
  {
    "root": "/abs/path",
    "tree": ["app/lib/...", "..."],
    "git": { "branch": "main", "status": "M ...", "commits": ["abc1234 ..."] },
    "docs": [{ "path": "README.md", "text": "..." }],
    "snippets": [{ "path": "app/lib/ui/ai/ai.dart", "line": 12, "text": "..." }],
    "sources": ["README.md", "app/lib/ui/ai/ai.dart:12"]
  }
  ```

### 2.3 `project.ask` (for machine CLI models)
- **File:** `pocketd/crates/pocketd/src/summarize.rs`, `pocketd/crates/pocketd/src/serve.rs`
- **Params:** `{ "path": "<dir>", "query": "<question>", "cli": "claude|codex|opencode", "model": "<name>" }`
- **Behavior:** Validates `cli`/`model` via `summarize::check`, gathers `project.context`
  (24 KiB budget), formats a fixed read-only prompt + context + user question, and pipes
  it on **stdin** to the CLI in a fresh empty temp dir (same argv-only login-shell runner,
  120 s timeout, 64 KiB stdout cap as `agent.summarize`).
- **Return:** `{ "text": "<markdown>", "sources": [...] }`.

### 2.4 Rust Tests
- `pocketd/crates/pocketd/tests/context.rs`:
  - Builds a temp repo with README, nested source files, a binary file, and an ignored
    `node_modules/` file.
  - Verifies tree skips ignored dirs, binary files are skipped, keyword snippets match the
    right lines, `max_bytes` is respected, and NUL / relative paths are rejected.
  - Verifies `project.ask` with a fake CLI on `PATH`: `$(touch pwned)` in `query` stays
    literal text on stdin and cwd is a temp dir.
- `pocketd/crates/pocketd/tests/summarize.rs`:
  - Adds test for `agent.transcript` tail truncation and formatting.

---

## 3. Android Native Runtime (Kotlin)

### 3.1 Gradle Dependencies (`app/android/app/build.gradle.kts`)
- Ensure `minSdk` for GenAI calls is guarded at runtime (`Build.VERSION.SDK_INT >= 26`;
  Flutter's current `minSdk` is already ≥ 24, so guard gracefully on API < 26).
- Add dependencies:
  ```kotlin
  implementation("com.google.mlkit:genai-summarization:1.0.0-beta1")
  implementation("com.google.mlkit:genai-prompt:1.0.0")
  implementation("com.google.ai.edge.litertlm:litertlm-android:0.20.1")
  implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.1")
  ```
  *(Note: verify `litertlm-android` ABI compatibility with `armeabi-v7a` during build; if
  `litertlm-android` ships `arm64-v8a` native libs only, guard its invocation with
  `Build.SUPPORTED_ABIS.contains("arm64-v8a")` so 32-bit devices report `unsupported_abi`
  cleanly instead of crashing.)*

### 3.2 `LocalAi.kt` (`app/android/app/src/main/kotlin/dev/pocketdevdesk/app/LocalAi.kt`)
- Registered in `MainActivity.kt` on `MethodChannel(..., "dev.pocketdevdesk/local_ai")`.
- Methods:
  - `status` → `{ "nano": "available|downloadable|unavailable", "litertSupported": bool, "litertPath": String? }`
  - `downloadNano` → triggers AICore feature download via `FeatureStatus.DOWNLOADABLE`
    callback; resolves when ready or returns structured error.
  - `summarize { "backend": "nano|litert", "text": "..." }` →
    - `nano`: uses ML Kit `Summarization` client (or `genai-prompt` with PocketDevDesk's
      Done / Still going prompt, truncating input to safe token budget).
    - `litert`: runs the fixed Done / Still going prompt against the loaded LiteRT engine
      on `Dispatchers.IO`.
  - `prompt { "backend": "nano|litert", "system": "...", "user": "..." }` →
    - `nano`: uses `com.google.mlkit:genai-prompt` `Generation.getClient().generateContent(...)`.
    - `litert`: runs inference on the loaded LiteRT engine with a 90 s timeout.
  - `unload` → closes any loaded LiteRT engine immediately (also called from
    `MainActivity.onTrimMemory` / `onStop` via idle timer).

---

## 4. Flutter Data & Service Layer

### 4.1 `AiModel`, `AiSettings` & Experimental Badge (`app/lib/ui/ai/ai.dart`)
- Mark AI features as **Experimental** in one shared place (`app/lib/ui/ai/ai.dart`) so
  Settings, Summarize, and Ask Project stay consistent:
  - Add an `AiExperimentalPill` (or subtle `Experimental` badge alongside `AiBadge`) for
    the Settings › AI section header and AI action sheets.
- Add location helpers on `AiModel`:
  - `bool get onPhone => cli == 'phone';`
  - `bool get isCustomEndpoint => cli == 'openai';`
- Add on-phone & custom endpoint entries to `AiModel.all`:
  ```dart
  static const phoneNano = AiModel('phone', 'nano', 'On-phone (Gemini Nano)');
  static const phoneLiteRt = AiModel('phone', 'litert', 'On-phone (Local model)');
  static const customEndpoint = AiModel('openai', 'custom', 'Custom endpoint');
  ```
- Update `aiCost(AiModel m, {CustomEndpointConfig? custom})`:
  - `m.onPhone` → `'Runs on this phone · no tokens'`
  - `m.isCustomEndpoint` → `'Calls ${custom.host}${custom.hasToken ? " · uses your token" : ""}'`
  - otherwise → `'Uses your ${m.label} tokens'`
- Extend `AiSettings`:
  - `String? liteRtModelPath` + `setLiteRtModelPath(String? path)` (pref `'ai.litert_path'`).
  - `CustomEndpointConfig? customEndpoint` (`baseUrl`, `model`, `hasToken`):
    - `baseUrl` and `model` saved in `prefs` (`'ai.custom_url'`, `'ai.custom_model'`).
    - API token stored in `flutter_secure_storage` (`'ai.custom_token'`), never in plain
      prefs; empty token is allowed for local servers (`127.0.0.1`, Ollama, LM Studio).

### 4.1b `OpenAiCompatClient` (`app/lib/data/services/openai_compat.dart`)
- Pure Dart `dart:io` `HttpClient` (no new dependencies), 90 s timeout, response capped at
  256 KiB.
- `Future<String> complete({required String baseUrl, required String model, String? token, required String system, required String user})`:
  - Normalizes `<baseUrl>` (strips trailing `/`, appends `/chat/completions`).
  - Sends `POST` with `Authorization: Bearer <token>` (omitted when blank) and standard
    `messages: [{role: system}, {role: user}]`.
  - Parses `choices[0].message.content`, surfacing HTTP status / provider error message
    cleanly.
- `Future<void> test({required String baseUrl, required String model, String? token})`:
  - Verifies reachability and auth (hits `GET <baseUrl>/models` or a minimal 1-token
    completion) for the Settings **Test** button.

### 4.2 `LocalAi` Client (`app/lib/data/services/local_ai.dart`)
- Abstract interface `LocalAi` + default `MethodChannelLocalAi` wrapping
  `dev.pocketdevdesk/local_ai` (gracefully returns `unavailable` on non-Android/desktop).
- Methods: `status()`, `downloadNano()`, `summarize(text, backend:)`,
  `prompt(system, user, backend:)`, `unload()`.
- Model file import helper: copies user-picked `.litertlm` / `.task` file (via existing
  `flutter_file_dialog`) into `<appSupportDir>/models/` and stores its path in
  `AiSettings`.

### 4.3 `PocketdClient` (`app/lib/data/services/pocketd_client.dart`)
- Add:
  - `Future<String> transcript(String terminal, {int maxChars = 12000})`
  - `Future<ProjectContext> projectContext(String path, String query, {int maxBytes = 16000})`
  - `Future<ProjectAnswer> projectAsk(String path, String query, {required String cli, required String model})`
- Add wire model `app/lib/data/wire/project_context.dart` (`ProjectContext`,
  `ProjectAnswer`).

### 4.4 `AiService` (`app/lib/data/services/ai_service.dart`)
- Single routing service used by UI (keeps UI free of backend branching):
  - `Future<String> summarize({required String machineId, required String terminal, required AiModel model})`
    - `model.onPhone`: fetches `transcript` from `PocketdClient`, calls `localAi.summarize`.
    - `model.isCustomEndpoint`: fetches `transcript` from `PocketdClient`, calls
      `openAiCompat.complete(...)` with the fixed Done / Still going prompt.
    - machine CLI: calls existing `ChatBackend.summarize`.
  - `Future<ProjectAnswer> askProject({required String machineId, required String path, required String query, required AiModel model})`
    - `model.onPhone`: fetches `projectContext(path, query)` from `PocketdClient`, builds
      a compact prompt (tree + git + docs + snippets), calls `localAi.prompt`, returns
      `ProjectAnswer(text, sources: ctx.sources)`.
    - `model.isCustomEndpoint`: fetches `projectContext(path, query)` from `PocketdClient`,
      calls `openAiCompat.complete(...)`, returns `ProjectAnswer(text, sources: ctx.sources)`.
    - machine CLI: calls `PocketdClient.projectAsk(...)`.

---

## 5. Flutter UI

### 5.1 Settings › AI (`app/lib/ui/settings/settings_screen.dart`)
- Label the Settings group **AI (Experimental)** (or show `AiExperimentalPill` beside the
  `AI` group title) and note in the off-state subtitle that AI features are experimental.
- Update `_chooseAiModel` to group choices into:
  - **On this phone**: `Gemini Nano`, `Local model (LiteRT)`
  - **Custom endpoint (OpenAI-compatible)**: user's own local or external URL + model +
    optional API token
  - **On your machine**: `Claude Haiku`, `Claude Sonnet`, `Codex`, `OpenCode`
  - **Off**
- Show live device status under `Gemini Nano` (`Ready`, `Tap to download`, or `Not
  supported on this phone` — dimmed when unavailable, Principle 7).
- When `Local model (LiteRT)` is selected, show a sub-row in Settings › AI to **Import
  model (.litertlm / .task)** or **Remove model** (showing filename and size).
- When `Custom endpoint` is selected, show a sub-row in Settings › AI to edit **Endpoint
  settings** (bottom sheet with Base URL, Model name, obscured API token field, plain-HTTP
  warning for non-loopback/non-private hosts, **Test** button, and **Save**).
- Subtitle on Settings › AI row reflects `Runs on this phone · no tokens`, `Calls <host>
  …`, or `Uses your own tokens`.

### 5.2 Summarize (`app/lib/ui/home/session_sheet.dart`)
- Switch `_Summary` from calling `ChatBackend.summarize` directly to `AiService.summarize`.
- Show the `Experimental` pill beside the Summarize title / summary sheet header.
- Update subtitle & loading copy:
  - Phone model: `'Runs on this phone · no tokens'` and `'${model.label} is reading the session…'`
  - Machine model: unchanged.

### 5.3 Ask about a project (`app/lib/ui/projects/project_ask_sheet.dart`, `projects_screen.dart`)
- On `ProjectPage` ([projects_screen.dart](file:///home/kali_linux/Projects/pocketdevdesk/app/lib/ui/projects/projects_screen.dart)),
  add an **Ask** button alongside **Files** / **New agent**, with `AiBadge`.
  - Disabled with clear reason when `ai.model == null` ("Choose an AI model in Settings")
    or `project.stale` ("Machine is offline").
- `showProjectAskSheet(...)` opens a scrollable bottom sheet:
  - Header with `AiBadge`, `Experimental` pill, project name, and model label.
  - Multiline question input (`TextField`) + Send button; typed text is preserved if the
    request fails.
  - Quick starter chips when empty: `"What does this project do?"`, `"What changed
    recently?"`, `"How is this structured?"`.
  - Loading indicator (`'Gathering project context…'` → `'${model.label} is thinking…'`).
  - Answer rendered with `ChatMarkdown` + **Copy** button + collapsible **Sources** list
    (file paths/lines returned by `pocketd`).
  - Error state with plain-English message and **Try again** button.

### 5.4 Existing Widget Polish (`widget_feed.dart`, `widget_controller.dart`, `HomeWidgets.kt`)
Keep the existing two widgets (`NeedsYouWidget`, `ModWidget`) without adding a third:
- **`Phase.done` dot**: map `Phase.done => Tk.ok` in `_dot()` (`app/lib/ui/widgets/widget_feed.dart`)
  so finished agents match the in-app card.
- **Honour pinned agents**: pass pinned keys into `widgetAgents()` so pinned agents sort
  first in `NeedsYouWidget`, matching `HomeViewModel`.
- **Cached summary line**: when a session is summarized in-app, cache its first **Done**
  bullet in memory (keyed by `machineId/terminal`) and show it as the `detail` line for
  idle/done rows in `NeedsYouWidget` (falling back to `project · machine`).
- **Quick Ask button in `NeedsYouWidget` header**: show a compact sparkle icon beside
  Refresh only when an AI model is configured; tapping deep-links `pocketdevdesk://ask`
  into the Ask Project sheet (picks the project if more than one).
- **Refresh button on `ModWidget`**: add a compact refresh icon wired to
  `WidgetRefreshActivity` so placed mod widgets can refresh on demand without opening the
  app.

---

## 6. Verification Plan

1. **Rust unit & integration tests:**
   - `cargo test --manifest-path pocketd/Cargo.toml`
   - Covers `agent.transcript`, `project.context`, and `project.ask` (including injection
     and path validation tests).
2. **Flutter tests:**
   - `app/test/openai_compat_test.dart`: local mock `HttpServer` verifying URL
     normalization, optional `Authorization` header, error reporting, and `test()`.
   - `app/test/ai_service_test.dart`: verifies routing across `LocalAi` fake,
     `OpenAiCompatClient` fake, and remote `PocketdClient` fake for both `summarize` and
     `askProject`.
   - `app/test/session_sheet_test.dart`: verifies on-phone summarize flow, copy, and retry.
   - `app/test/project_ask_sheet_test.dart`: verifies disabled states, question submission,
     markdown + sources display, and draft preservation on error.
   - `app/test/settings_screen_test.dart`: verifies phone model options and status display.
   - `app/test/widget_feed_test.dart`: verifies `Phase.done` dot, pinned agent ordering,
     cached summary detail line, and quick-ask header flag.
3. **Full repo check:**
   - `tool/check.sh` (fmt, clippy, cargo test, flutter analyze, flutter test).
4. **Android APK build check:**
   - `cd app && flutter build apk --debug` to verify Kotlin compilation and Gradle
     dependency resolution for ML Kit GenAI + LiteRT-LM.
5. **Real-phone checklist (add to `docs/phone-test.md`):**
   - Gemini Nano status/download + Summarize + Ask Project on an AICore-capable phone.
   - LiteRT `.litertlm` import + Summarize + Ask Project + verify memory release after
     backgrounding.
