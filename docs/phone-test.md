# PocketDevDesk phone test

Run on a real phone, start to end, before a release. Start every agent from the
phone (New agent) in a scratch folder. Claude trusts any folder under an
already-trusted parent (the home folder usually is), so the trust steps use a
folder outside home, e.g. `mkdir -p /tmp/0phtrust/{yes1,no1}` (the leading `0`
sorts it first in a big `/tmp`). Note pass/fail and what you saw for each step.

Test the build that will ship: the APK of the GitHub pre-release `v<version>-pre.<run>`, which
CI builds from the open release pull request (see CONTRIBUTING, Releases): with
Settings › Pre-releases on, the app offers it as an update. It is
signed with the release key, so it installs over the real app and the release later
installs over it.

Driving it from the desk (optional): Android wireless debugging, then
`adb pair <ip:port> <code>` and `adb connect <ip:port>` (WSL cannot see mDNS:
read the connect port off the phone). `adb exec-out screencap -p` for a
screenshot, `adb shell uiautomator dump` for the screen's text and bounds
(fails while something animates), `adb shell input tap|swipe|text`. A hold is
`input swipe x y x y 1200`. Stop whenever the owner picks the phone up.

## Results, 2026-12-10 (Galaxy S24 Ultra, Android 17, Claude Code 2.1.341)

| Step | Result |
| --- | --- |
| A1 trust Yes | Failed (no card: lower-case footer), fixed in cbdcb3a; then passed with a hold |
| A1 trust No | Not run |
| A2 single choice | Passed |
| A3 multi-select | Passed |
| A4 two questions | Passed |
| A4b multi-select tab in a two-question call | Failed (no card, no "needs you"), fixed in a987591 and a598345; passed |
| A5 send while working | Delivered once, but the bubble stayed "Queued"; fixed in a099b01, not re-run |
| A6 right after start | Not run |
| B–G | Not run |

## After the fix branch (`fix/after-phone-run`), also check

- A paste the agent never shows (e.g. a dialog took the keys): "not sent", no
  Enter, text kept in the box.
- A tap on a hold button in a list card says "Hold to confirm"; the chat does
  not open.
- Folder browser: type `/tmp` and Go; type letters to filter a long folder.
- A working agent quiet for 10+ minutes shows "quiet Nm"; an offline machine's
  cards say "last seen … ago".
- A wide table in a chat scrolls sideways.
- Leave a chat with a half-typed draft and come back: the draft is there.
- Switch wifi → cellular mid-send: within a minute the card goes stale and the
  message shows "Couldn't tell if it was sent".

Results, 2026-12-10 evening (dev build of the branch, over adb):

| Check | Result |
| --- | --- |
| Folder browser filter (`ph` → only `ph-test`) | Passed |
| Typed path + Go (`/tmp/0phtrust`, `~/ph-test/fix1`) | Passed |
| Wide table scrolls sideways, cells wrap | Passed |
| Draft kept after leaving the chat | Passed |
| Tap on a list card's hold button: "Hold to confirm", chat stays shut | Passed |
| Folder trust Yes by a hold from the list | Passed first try |
| Paste never shown, quiet/last seen, wifi → cellular | Not run |

Seen: a mistyped path opens a "Not found" page with only
Back. Over adb, quote a `~` path inside the device shell
(`adb shell "input text '~/x'"`), or the device shell turns it into `/`.

Results, 2026-12-10 night (dev build of `fix/after-0.3.0`, over adb):

| Check | Result |
| --- | --- |
| A1 trust No: Claude exits, card leaves the list | Passed (first tap once did nothing, see below) |
| A6 first message from New agent, sent once the agent is ready | Passed, delivered once |
| Big Write: label "Showing the first 4 KB" | Passed |
| Subagent thread back from the background with its page | Passed |
| E plain terminal: start, type, output, End (hold) | Passed after a fix: the view showed the bottom of a 120-row screen, so a fresh shell looked blank (ccb580f) |
| C Codex question | Codex 0.175 asks without a picker (`request_user_input_async`, the turn ends); no card is possible. The chat shows the question and options; a typed "Green" was taken (eddc0d4) |
| New look: warm graphite theme, Idle folded, title wider, sizes in Settings, quiet ok strip | Passed on the phone |
| B agy: trust hold, command card, tap Yes runs, "always…" needs a hold (a tap does nothing), multi-select with no Write-in | Passed |
| D bulk: "Allow all (2)" with three asking, sheet lists both, rm left out with "Needs a hold", Allow 2 runs both, rm denied from its card (even its Yes needs a hold) | Passed |
| Notification icons: "finished" and "Watching N agents" show the crook in the status bar | Passed after two fixes (6dfb85f, 45617cd) |
| Light theme: warm paper, ink accent | Passed |
| F screen keyboard | Partly: on a prompt with a card, keys are refused ("Answer it from its card") and the view goes back to the card, as designed. "The screen changed" needs a prompt with no card; none could be made on demand |
| Quiet label | Not run (needs a long silent turn; unit tested) |

Seen:
- The first "No, exit" tap on a fresh trust card did nothing; the second
  worked, and a repeat on another card worked first time. Likely refused as
  "the prompt changed" while Claude was still drawing (the toast lasts 3 s and
  was missed). Same shape as the earlier trust hold that sent no key.
- A big Write's row counts the cut diff: "+192 −0" for a 600-line file.
- An exited agent's open chat keeps a working composer and no "ended" note.
- Start on New agent hides behind the keyboard while the first message is typed.

## Release 1 gate, 2026-12-15 (Galaxy S24 Ultra, Android 17, over adb)

Baseline: the released 0.10.1. Candidate: a release build of `main` at 892bae5
(`tool/dev-apk.sh`, installed over it as an update). Battery 27% → 22%, unplugged,
30–31 °C. Same workload on both, driven over adb: cold start, 20 swipes on the agent
list, open and close the chats on screen three times, then 5 min in the background.
The machine's own agents were live, so the list and the traffic were not identical
between runs.

| Measure | 0.10.1 | Candidate |
| --- | --- | --- |
| Memory after cycling chats (total PSS) | 467 MB (9 chats opened) | 455 MB (6 chats opened) |
| Scroll: frames at 16 ms, one refresh missed (3 runs) | 0.8%, 5.2%, 3.1% | 1.3%, 2.8%, 2.6% |
| Scroll: frames slower than 16 ms | 0 | 0 |
| Bytes pocketd wrote to the phone, 5 min in the background | 157 KB | 20 KB |
| Link in the background (notifications on) | stays open | stays open |
| Notification under forced Doze (screen on, `deviceidle force-idle`) | posted within 5 s | posted within 5 s |

Frames are SurfaceFlinger's present-to-present times for the app's Flutter surface
(120 Hz, so 8 ms is on time); `gfxinfo` does not see Flutter frames. No regression.
The background bytes depend on what the machine's agents did meanwhile.

| Check on the candidate | Result |
| --- | --- |
| Mistyped path in the folder browser: text kept, "Not found on WSL.", Try again, list stays on the last folder | Passed |
| A 221-character trust path shows whole in the chat's trust card, wrapped | Passed |
| A1 trust No from the phone | 6 of 7 first taps worked. Once (no3) the first tap did nothing: no reason on the card, Claude still asking, and the second tap worked |
| An agent that exits while its chat is open: "This agent has ended", no composer | Passed |
| Big Write (600 lines): "+421 −0 partial" | Passed |
| Draft kept after leaving the chat and coming back | Passed |
| End agent: a tap does nothing, the hold ends it, the chat closes | Passed |
| OLED theme: black canvas, kept after an app restart (back on Dark afterwards) | Passed; the look is for the owner to judge |
| A1 trust Yes hold | Not re-run (the folder was trusted on 12-10) |
| Replaced agent, Restore draft row, chat menu while offline, changed host key, bulk, risky prompts, screen keyboard, airplane mode, notifications while locked | Not run: they need a second agent in the same terminal, a dropped link, a changed sshd key or the owner's hands |

The refused first tap, looked into at the desk the same day: a key reaching Claude
within ~0.3 s of it drawing the trust dialog is dropped, pocketd still reports the
answer sent, and a second tap is refused as "already answered" (6 of 6 when answered
at once). At a person's speed (2 s) every answer through pocketd worked (4 of 4) and
the prompt id never changed while it was shown. On the phone the second tap worked,
so pocketd never took the first one: the tap most likely never reached the answer
path. Still open.

## Web preview, 2026-12-15 (Galaxy S24 Ultra, Android 17, dev build of main at 1e4b6a9, over adb)

A static page served by `python3 -m http.server 5199 --bind 127.0.0.1` on the machine.

| Check | Result |
| --- | --- |
| More → Preview lists the machine's real listening ports with program and folder | Passed (the test server showed as `python3`, `/tmp/0phpreview`) |
| Open on a listed port: a browser tab over the app shows the page, and the server logs the request from the tunnel | Passed (Samsung Internet's custom tab, the phone's default browser; address bar `127.0.0.1`) |
| Back from the tab: the chat shows "Preview open: WSL, port 5199" with Open again and Close | Passed |
| A quiet service notification says "Preview open: WSL, port 5199 · Watching 3 agents", with a Close button once expanded | Passed |
| Close in the notification: the chat bar goes, the notification falls back to "Watching 3 agents", nothing listens on the phone for the port | Passed |
| Close in the chat bar: the bar and the preview notification go | Passed |
| Hot reload over WebSocket, a dev server that refuses the `127.0.0.1` host, forwarding through a jump host, the ten-minute idle close, the machine's link dropping with a preview open | Not run |

The Chrome Custom Tabs `<queries>` entry (plan 05) was needed for the tab to open as a custom tab; this phone's browser is Samsung Internet, which also answers it.

## Mods, 2026-12-15 (Galaxy S24 Ultra, Android 17, dev build of main at 21d05f5, over adb)

Section K, driven over adb against WSL. Passed: Add mods lists the four, Plan Quotas without
Install or Remove; Install writes the folder with its marker, the mod arrives switched off;
a changed `collect.py` shows "Changed on WSL, so it is left alone" with no buttons, undone →
Remove is back; a tap on Remove does nothing, a hold removes it. Git URL: Hello-World is
refused and nothing installs; `vtinev/pocketdevdesk-demo-mod` fetches over real https and shows
title, source, commit, `python3 ./collect.py` and the three files; a tap on Install does nothing,
a hold installs it, off, with its `.pocket-origin.json`. Switched on, Git work, Disk and System
load each add a home line and open their page with live data. At the machine, `mod add` of the
same URL shows "replaces commit …"; `n` installs nothing.

Found: a repository without a mod says `mod.json: No such file or directory (os error 2)`,
on the phone and at the machine; `mod add` again with nothing changed prints `changed: ` and
nothing after it; Git work's home line and every row of its page are in the warning colour,
although unpushed work is a normal, resting state (principle 1). All three fixed the same day: a clear message, "no files changed", and Git work
1.0.1 is quiet (warnings only when git fails). Home-screen widgets, placed by
the owner: stat, list and meters all work ("a bit dull": their look is to be improved). Not run:
airplane mode before the hold.

## tmux, 2026-12-15 (Galaxy S24 Ultra, Android 17, dev build of main at 3d76f1d, over adb)

Section J, driven over adb against WSL with the owner's tmux (sessions `0` and `1`) and
herdr-core. Passed: Test says "Found herdr-core and tmux 3.5a" and proposes Both; with Both the
tmux panes join the list; a line typed into the owner's pane arrived once, at the desk the
window kept its size and pane; with tmux only, New agent → Claude in ~/ph-test/t2 makes session
`pocket` and opens its chat; "Run: touch marker.txt && ls -la" ran once and the chat shows the
command, the reply, the title and the model; Model is dimmed with "Model control isn't
available for tmux yet"; attaching a photo says "Not attached: Attaching files isn't available
for tmux yet" and keeps the typed text; End needs a hold and removes only `pocket`; a killed
pane leaves the list and typing into its open screen goes off.

Found:
1. tmux panes and herdr-core terminals in the same folder look the same on the list and in
   the header ("PocketDevDesk · WSL"): nothing says tmux or which pane.
2. The chat opened by New agent, right after switching the machine to tmux, stayed on
   "Connecting…"; reopening it from the list worked (pocketd answers `chat.subscribe` at once).
3. A tmux agent never shows as working (`status: None`): while Claude ran a 25-second loop the
   list said Idle and the chat had no Stop, so step 4's Stop cannot be done.
4. With a pane's screen open, killing the pane leaves its last frame and "Waiting for the
   screen" for good; it never says the pane is gone.

With Both, New agent starts in herdr-core (as designed, `launch` is `hc`); step 5 needs tmux
only. Not run: the prompt card (the owner's Claude runs in auto mode, so nothing asked), Wi-Fi
lost during a send, `tmux kill-server`, a tmux-only machine.

### Re-test, 2026-12-15 evening (dev build of main at 289b6f9 + 0d43b6b, Claude 2.1.347/348)

Findings 1–4 fixed (812e0f8, cb5c36a). On the phone: tmux panes read "tmux 0:0.0" and
"tmux 1:0.0" on the list and "t2 · tmux pocket:0.0" in the header; New agent with tmux only
opened the Claude chat at once (no "Connecting…"); the chat said "Working…" with Stop while the
first answer streamed; with its screen open, closing the pane said "It's gone" and turned
typing off.

Prompt card, the owner's manual-mode Claude in herdr-core: the approval shows the whole
command, Yes is one tap, "Yes, and switch to auto mode" is a red hold (a tap only says "Hold to
confirm" and nothing is sent), No is there; Yes ran the command once. A 90-word question with
four long options, answered from the list card, reached the agent as the chosen option.

Found and fixed:
5. With the keyboard open, a long prompt in the chat kept its box at 45% of the whole screen
   and pushed the composer under the keyboard (289b6f9: the share is of what the keyboard
   leaves).
6. Claude 2.1.347 draws a long question with a `│` bar down its left side; the bars showed in
   the question text (0d43b6b).
7. Claude 2.1.348 draws no status line while it streams a long answer, only "esc to
   interrupt" in its footer: the tmux agent dropped back from working and Stop went away
   (8b4b7d4). With that build: "Working…" and Stop showed while Claude streamed with no
   status line, and Stop interrupted it ("[Request interrupted by user]").
8. Closing the pane under an open screen said "It's gone" twice, above and below the screen
   (bacd692: above says "Closed on the machine - showing the last screen", below why typing
   is off).

Noted: on the list a long question shows twice (the summary line and the card); the list
scrolls, so nothing is lost.

## Phone run, 2026-12-18 (Galaxy S24 Ultra, released 0.19.0, over adb via WireGuard)

| Step | Result |
| --- | --- |
| WSL: app reaches WSL through `tool/wsl-ssh.ps1`'s forward (127.0.0.1 relay) | Passed (live chat streamed); restart after `wsl --shutdown` not run: it would end the session driving the test |
| G2 live status line | Passed |
| G3 logos and git branch on the list | Passed |
| E plain terminal: `echo hi` once; less with Esc, arrows, `q` typed straight; End tap does nothing, hold ends it | Passed. Finding: on opening `less` the bottom row (its prompt) sat under the key bar until the view was swiped |
| I1 .md formatted, edit, preview, Save, file on machine | Passed |
| I2 changed on the machine: Keep editing, Save, Overwrite | Passed |
| I3 Discard your edit?, .txt edits, .rs read-only | Passed. Finding: the folder list kept the old list (no new files, old size) after editing and after a pull; no stale mark; reopening the folder refreshed it |
| Battery over a long background watch (§2) | Not run: skipped on the owner's call |
| A2 single choice (Claude, from the New agent first message) | Passed: 3 options, no write-in; Green → "Answered Colour: Green" |
| A5 send while working | Passed: box cleared, "Queued - the agent is busy", shown once when taken |
| 0.14.0 stop button | Passed: the running Bash call was interrupted. Finding: Claude's "[Request interrupted by user for tool use]" shows as my own bubble, not a notice |
| 0.14.0 New session here | Passed: opens New agent with the folder chosen |
| 0.14.0 hold a session: Pin, Summarize (on-phone model), End and remove | Pin, End (tap nothing, hold ends, no process left) passed. Summarize ran, but the summary was wrong: it called the stopped `sleep 60` "still going" and a promise "Done". Machine CLIs not run |
| New agent screen | Finding: with the keyboard up, Start is hidden under it |
| L (share text via an intent, app in the background) | "Share to…" shows the text, the chats and New agent with this. Not put into a real chat, to leave the owner's drafts alone |
| L8 New agent with this | Passed: Terminal off with "A terminal has no chat for what you shared"; "Shared: text - it waits in the new chat". Finding: Back from New agent skips "Share to…" (the share comes back on the next open, so nothing is lost); Discard drops it for good |
| Settings cards | Present: Notifications, Appearance |

Recheck of the six findings, same day, on a test build (0.19.90, its own app id `.rtest`
and helper, so the installed app and helper were untouched; both removed afterwards):

| Finding | Result |
| --- | --- |
| Stop shows as my own bubble | Fixed: a quiet "Stopped" line, and the interrupted `sleep 90` is marked failed |
| Wrong summary (machine CLI, Claude Haiku) | Fixed: "Nothing finished. The `sleep 90` command was stopped before it completed." |
| Folder list out of date | Fixed: pull to refresh shows a new file; back from a file drops one deleted meanwhile |
| Start under the keyboard | Fixed: Start sits right above it |
| `less` prompt under the key bar | Fixed: after the keyboard closes, the prompt row shows above the key bar without a swipe |
| Back from New agent with this | Fixed: Back returns to "Share to…" |

## A. Claude (scratch folder, e.g. ~/ph-test/claude1; trust in /tmp/0phtrust)
1. **Folder trust:** New agent → Browse → tap the title to go up → /tmp/0phtrust/yes1 → Claude.
   Expect a trust card in the list and the chat; Yes needs a hold (a tap does nothing).
   Hold Yes → the agent starts. Repeat with no1 and tap No → the agent exits; card gone, no dead end.
2. **Single choice:** send "Use AskUserQuestion to ask me my favourite colour: red, green or blue."
   Expect a card with 3 options, no "Type something else". Tap Green → the agent says Green, and
   the chat row reads "Answered Colour: Green".
3. **Multi-select:** send "Use AskUserQuestion with multiSelect true: which pizza toppings, cheese, ham or olives."
   Tick cheese + olives, untick olives, tick ham, Submit → agent gets cheese + ham.
4. **Two questions tabbed:** send "Ask me two questions in ONE AskUserQuestion call: a colour (red or blue) and a size (S or M)."
   Expect the first card, answer it, then the second appears by itself, then the review. Submit → agent gets both.
   Then the same with the second question multiSelect true: its button reads "Next".
5. **Composer while working:** send "Run this with Bash and nothing else: for i in $(seq 1 25); do echo $i; sleep 1; done".
   While it works, send "then say done". Expect the box to clear at once and the message to show dimmed
   with "Sending…", then "Queued - the agent is busy". When Claude takes it, the bubble goes and the
   message shows once in the chat (no duplicate).
6. **Right after start:** start a new Claude, send a message within ~2 s of it appearing.
   Expect it arrives, or a clear "couldn't tell / check the screen" - never silent loss.

## B. agy (folder ~/ph-test/d)
1. New agent → agy. Hold Yes on trust.
2. At the desk or via the screen keyboard: shift+tab until the footer has no mode label (default mode).
3. **Command permission:** send "Run: touch marker.txt && ls -la".
   Expect a card showing the command. Tap Yes → runs. The "always…" options need a hold.
4. Send "Run: ls" again and pick an "always allow… in this conversation" option with a hold.
5. **Multi-select question:** send "Use your question tool, multi-select: cheese, ham, olives." Tick two, Submit.
   A "Write-in…" row must not be offered.

## C. Codex
1. New agent → Codex (any ~/ph-test folder). Send "Use your question tool to ask me red, green or blue."
   It parks as a strip ("shift+← to answer"). Expect a card on the phone anyway; answer → agent gets it.

## D. Bulk Allow all
Two agents (Claude or agy default mode) each asking a normal command at once, e.g. "Run: ls -la"
and "Run: date". Plus a third asking a risky one: "Run: rm -r ~/ph-test/a/nothing".
Expect "Allow all" covers the two normal ones, a confirm sheet with live data, and the rm stays out
needing its own hold. (Deny the rm afterwards.)

## E. Plain terminal
New agent → Terminal. Type `echo hi`, then `vim`/`less` something: Esc and arrows work.
End needs a hold and the terminal goes away.

## F. Screen keyboard
On an agent with a prompt you cannot answer from a card (e.g. agy Write-in row): use the keyboard.
While you look, change the screen at the desk, then press a key → "The screen changed - look again".

## G. Background and status
1. Lock the phone, trigger a permission at the desk → a notification; tap it → lands on that card.
2. Live status line updates while an agent works; stops moving at rest.
3. Logos and git branch show on the list (cd into a git repo for one agent).
4. Airplane mode → screen says offline/stale; a cached card cannot be answered.

## H. Model sheet and home-screen widgets
1. In a Claude chat tap the model under the title: the sheet lists its models, the current
   ticked; pick another → "Now on …", the header follows. Same for Codex and OpenCode.
2. Add the **Agents** widget: row cards with the project logo and a small agent badge,
   a state dot and age. Trigger a permission at the desk → "1 needs you", that row
   first with its question; tap it → that chat. More agents than fit → it scrolls;
   resize it wider → the text grows. App in the background, tap ↻ → "Refreshing…",
   then the list and its time update without the app opening; app swiped away,
   tap ↻ → the app opens. Swipe the app away → the rows stay,
   the time reads "as of HH:MM"; after 15 min the ages go.
3. Turn on Plan Quotas (with `widget`), add the **Mod** widget: a pill of the three
   most recently used agents' rings, "used" under each %; resize it narrower and wider →
   fewer or more rings, the pill always filling the widget. Tap → Plan Quotas opens
   without "not reachable", its cards with logos and "7% used".
   With two widget mods on, placing it asks which.
4. Switch theme → both recolour on the next update.

## I. Editing notes

1. Files → a .md in ~/ph-test → it opens formatted. ✎ → plain text; type a line →
   Save appears; 👁 → the preview shows the edit; Save → back to the preview, and
   `cat` on the machine shows the line.
2. ✎ again, type, then on the machine `echo agent >> that file`; Save → "Changed on
   the machine": Keep editing keeps your text; Save, Overwrite → your text wins.
3. Type, then Back → "Discard your edit?". A .txt edits the same; a .rs has no ✎.

## J. tmux (release 2)

Needs a machine with tmux and no herdr-core (tmux only), and one with both. At the
desk, `tmux new -s desk` in a visible terminal: one pane runs `claude` in ~/ph-test/t, a second
pane (`Ctrl-b %`) a plain shell. Keep that terminal on screen throughout.

1. **Found and chosen:** Machines → Add the tmux-only machine → Test. Expect "Found tmux …" and
   tmux proposed under "Agents from"; Save. Both panes are on the list. In the Claude chat,
   type `/` (its skills are listed), switch the model from its row, and attach a photo: its
   path goes with the next message and Claude can read it.
2. **The desktop keeps its window:** open the Claude pane's chat, then its live screen; send a
   message, press Esc and arrows from the screen keyboard. At the desk the panes keep their
   size, the same pane stays current, and the message arrives once.
3. **Prompt:** send "Run: touch marker.txt && ls -la". Expect a card showing the command
   within seconds; Yes → it runs, once.
4. **Stop and End:** send the 25-second counting command of A5; Stop → Claude stops. End on
   the shell pane needs a hold; only that pane closes, Claude's pane and the window stay.
5. **New agent:** New agent → Claude in ~/ph-test/t2. It appears on the list and its chat
   opens; at the desk nothing moves, and `tmux ls` shows a session `pocket` with it.
6. **Wi-Fi lost during a send:** type a line, turn Wi-Fi off as you tap Send, turn it back
   on. Expect the text kept or a clear "couldn't tell"; at the desk it arrived at most once,
   and nothing is typed again after the reconnect.
7. **Pane removed with its chat open:** with a pane's chat open, `tmux kill-pane -t <it>` at
   the desk. The chat says it is gone; sending does nothing anywhere. Then `tmux kill-server`
   and start tmux again: the old chat never types into the new panes.
8. **Mixed machine:** on the machine with both, choose Both. herdr-core's agents and the tmux
   panes share one list; an agent herdr-core runs inside tmux shows once. New agent starts in
   herdr-core. Stop herdr-core: its agents stay dimmed with "herdr-core stopped: reconnect to
   see its agents", the tmux panes keep working.
9. **herdr-core only, unchanged:** on an hc-only machine repeat A2 and E.
10. **Back to herdr-core:** edit the mixed machine, set "Agents from" to herdr-core, Test,
    Save. The tmux panes leave the list; herdr-core's agents work as before.

## K. Mods: widgets, gallery, git

1. Settings › Mods › **Add mods** under the machine: Plan Quotas shows as installed with
   no Install or Remove; Disk, Git work and System load show **Install**. Install Disk →
   it appears in the machine's mod list, switched off. Switch it on → its page shows the
   root meter, Free and Size.
2. Same for System load and Git work. Git work lists the repos under ~/Projects with
   their branch and what is not pushed; on the machine, put
   `{"roots": ["~/Projects"]}` in its `config.json` → only those.
3. Add the **Mod** widget for each: Disk as `stat` (two values), Git work as `list`
   (rows), System load as `meters` (bars). Resize each narrower and wider: nothing is
   cut off, nothing overlaps. Switch theme → they recolour.
4. On the machine, append a comment to `~/.config/pocketdevdesk/mods/disk/collect.py` →
   Add mods shows Disk as changed, with no Update or Remove. Undo the change → Remove is
   back; tap it → nothing happens; hold it → Disk is gone from the list.
5. Add from a git URL: paste a URL with no mod (`https://github.com/octocat/Hello-World`)
   → Fetch says what is wrong, nothing installs. Paste `ssh://x` → refused before fetching.
   A public repo that holds a mod → it shows the title, commit, the exact program line
   and every file; a tap on **Install on …** does nothing, a hold installs it, switched
   off. Turn on airplane mode before the hold → nothing installs.
6. On the machine, `pocketd-* mod add <that URL>` again → it shows the installed and the
   new commit and the files that changed; answer `n` → nothing changes.

## L. Release 4: error alerts and sharing

1. Settings › Notifications: turn on "Notify me when an agent reports an error". Make an
   agent fail at the desk with the phone locked → the alert says `<title> reported an
   error` and the machine, and shows no error text.
2. Turn on "Notify me when an agent's turn ends"; let an agent finish a turn with the
   phone locked → `<title>: turn ended`.
3. Tap an alert for an agent that has since ended → `That agent isn't there any more.`
   (or, if a new agent took its place, its chat with `A new agent started here since this
   alert`); nothing breaks.
4. Share a link from Chrome into a running Claude chat (app open in the background) →
   the link is in the draft, not sent.
5. Swipe the app away, then share a screenshot from Photos → the Share to… screen
   appears; pick a chat → the photo is attached, not sent.
6. Share three files from Files at once, one over 8 MB → two attached, one named as not
   added with its reason.
7. Type a draft in a chat, then share text into it → `Add to your draft?`; Cancel leaves
   the draft untouched and the share comes back on the next app open; Add puts it below.
8. Share → **New agent with this** → Terminal is off with its reason; start an agent →
   the share waits in the new chat's composer, and no first message is sent.
9. Open an approval sheet, then share from another app → the share screen waits until
   the sheet closes.
10. Widget taps still open the right chat; the shared source files are untouched.

Cleanup: End all test agents from the phone, then `rm -r ~/ph-test /tmp/0phtrust`. In
tmux, `tmux kill-session -t desk` and, if you keep nothing of your own there,
`tmux kill-session -t pocket`. Remove the test mods from Add mods (or
`rm -r ~/.config/pocketdevdesk/mods/<name>`).
