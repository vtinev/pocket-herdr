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

## M. Ovchar (release 5)

1. Add a machine with "Agents from" Ovchar: the row shows the cottage icon and the
   Experimental pill; Test's "Found" line says whether a logout ends its sessions.
   The Machines card shows the icon, the full address, "Ovchar" and the pill.
2. New agent: Start is off with "Ovchar isn't running…" and Start Ovchar starts it.
   Each agent chip has its logo, also when selected. The line above Start says
   what runs, where and as whom.
3. Start Claude in `~/ph-test/ov`: send a message and get the reply; Terminal shows
   the live screen; ⇧Tab from the key bar changes Claude's mode (cycle it back).
4. Ask for an AskUserQuestion pick: the card shows, a tap answers it.
5. `sleep 60` in bash: Working, Stop interrupts it. End agent: a tap does nothing,
   the hold ends it.
6. A Terminal: typed commands run (`echo ovchar-$((6*7))` prints `ovchar-42`).
7. Crash the supervisor (`kill -KILL` its pid): the list says Ovchar isn't
   running on that machine, New agent offers Start Ovchar, and after it the
   crashed session is listed as lost with its reason.
8. Cleanup: end the sessions, stop the supervisor by its pid, `rm -r
   ~/.local/state/pocketdevdesk ~/ph-test/ov`.

### Results, 2026-12-19 (test build 0.19.90 `.rtest`)

| Step | Result |
| --- | --- |
| 1. Form, Test, Machines card | Pass after a fix: the link state squeezed the address to `kali_linux@1…`; it now sits beside the name |
| 2. Start Ovchar, logos, summary | Pass; the summary showed literal backticks, removed |
| 3. Chat, live screen, keys | Pass: "pong", Claude's 80x24 screen, ⇧Tab cycled all four modes |
| 4. Question card | Pass: Blue answered from the card, Claude replied "You picked blue." |
| 5. Stop, End | Pass: interrupted `sleep 60`; a tap did nothing, the hold ended Claude |
| 6. Terminal | Pass: `ovchar-42`; the shell ended with the supervisor, nothing orphaned |
| 7. After a crash | Pass after three fixes. The list said "No agents yet. Add a machine" and New agent offered no Start Ovchar: pocketd now sends `down` with agents updates, and the list names the machine. The lost session showed as "agent · ended": it now keeps its folder and says why ("PocketDevDesk restarted on this machine: …"), on two lines. An open terminal said "Lost the screen… Typing is off." |
| herdr-core | Pass: Test, the card's icon, the list, a scratch Terminal (`hc-42`), End with the hold |
| tmux | Pass: a Terminal in `pocket:0.0` (`tmux-42`); End closed it, and the tmux server it started with it |
| Both | Pass: both icons on the card, herdr-core's agents in the list |

Cleanup: End all test agents from the phone, then `rm -r ~/ph-test /tmp/0phtrust`. In
tmux, `tmux kill-session -t desk` and, if you keep nothing of your own there,
`tmux kill-session -t pocket`. Remove the test mods from Add mods (or
`rm -r ~/.config/pocketdevdesk/mods/<name>`).
