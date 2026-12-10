# Viewing a terminal through a framed attach

Captured 2026-12-10 against herdr-core on desktop-arcpc with `probe.py`
(framed `hello`, `terminal.get`, then `terminal.attach` with the
terminal's own `cols`/`rows`; it sends nothing). Scratch terminals only,
labelled `pocket-scratch=1`, removed afterwards.

Files:

- `zsh-live.raw`: DATA bytes from a viewer on an interactive zsh (Nerd
  Font powerline prompt, truecolor). The first frame is the redraw; later
  frames are the line `echo probe-ok` typed by a second client, with its
  output and the redrawn prompt.
- `claude-attach.raw`: the redraw on attach to an idle Claude Code (200x120).
- `probe.py`: the probe. `--size CxR` attaches at another size, `--type HEX`
  types bytes (it acts as the desk), `--resumed false`.

Answers:

1. **Redraw first?** Yes. The attach's first DATA frame is a full redraw:
   `\x18\x1b[!p` (soft reset), every mode the program had turned off, then
   the screen with its colours (846 B on a short zsh screen, 3 KiB on
   Claude). No parameter is needed.
2. **Resize report?** None reached a viewer. `hello` lists the
   `resize_notifications` feature, but the attach answers
   `"resize_notifications": false`, even when `hello` asks for
   `resize_notifications: true`. A viewer finds a new size with
   `terminal.get` (`cols`, `rows`).
3. **Does a silent viewer change the desk?** At the terminal's own size:
   no. Before, during and after all read 200x120. At another size it
   depends on who is active. If no client has typed, the viewer's size
   wins while it is attached: 60x30 during, 200x120 after detach. If a desk
   client has typed, a 60x30 viewer changes nothing. So the viewer always
   attaches at `terminal.get`'s size and never at the phone's.
4. **`resumed: false`?** Claude redrew after the attach (a second frame,
   76 B: cursor moves and line clears). The program is told a client came
   back, so the desk flickers too. Viewing uses `resumed: true`, which gave
   only the redraw.
5. **Other frame kinds?** Only DATA (0) and CLOSE (2). When the terminal
   ends, the viewer gets CLOSE on its channel with a JSON payload
   `{"exit_code":1,"finished_ms":…,"reason":"killed","signal":null}`.
   Channel 0 carried only the RPC replies; no notifications arrived during
   viewing.

`"automatic_input": true` is in every attach reply. The probes typed
nothing through a viewing attach, and the shell's screen showed nothing
typed.
