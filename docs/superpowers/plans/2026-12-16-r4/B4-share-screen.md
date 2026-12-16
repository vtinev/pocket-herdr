# B4. Where a share goes

Files: new `app/lib/ui/share/share_screen.dart`, new `app/lib/ui/share/share_flow.dart`,
`app/lib/app.dart`, `app/lib/main.dart` (wire the service), `app/lib/ui/new_agent/new_agent_screen.dart`
and `new_agent_view_model.dart`, new `app/test/share_screen_test.dart`,
`app/test/share_flow_test.dart`, `app/test/new_agent_test.dart`. Read `app.dart` whole
(`_openLink`, `_openChat`, `_newAgent`, `_ChatRoute`) and `docs/design.md`'s colour/token
rules (`Tk` in `U/theme/tokens.dart`) first. Needs B3.

## `ShareScreen` (a page, not a sheet)

`ShareScreen({required ShareReceipt receipt, required List<MachineAgent> agents,
required bool canStartAgent, required void Function(MachineAgent) onAgent,
required VoidCallback onNewAgent, required VoidCallback onDiscard})`

- App bar title `Share to…`; a trailing `Discard` text button (`key: Key('share-discard')`).
- Top: what was shared — the text (max 4 lines, ellipsis), then each item's name and
  `formatSize(size)`, then rejected items dimmed with their reason. Plain `Text`; the text
  is never linkified or fetched.
- `New agent with this` tile (`key: Key('share-new-agent')`), enabled when
  `canStartAgent`, otherwise dimmed with `No machine is reachable right now.`
- Then the agents, grouped by machine name, non-shell only. A row is enabled when
  `a.agent.hasChat && a.agent.can('send') && !a.stale`. Otherwise it stays, dimmed, with
  the reason as subtitle: stale → `Offline`; no chat → `No chat — open its terminal at the
  desk`; can't send → `Can't take a message now`. Rows key `share-agent-<machine>/<terminal>`.
- Shell (plain terminal) agents are not listed at all.

## `ShareFlow` (`share_flow.dart`)

Owns the queue; no widgets inside beyond what it pushes.

```dart
class ShareFlow {
  ShareFlow({required IncomingShare source, required Future<void> Function(ShareReceipt) present});
  void start();          // reads pending() now and on every changes event
  void dispose();
}
```
- Presents one receipt at a time, oldest first; the next only after `present` completes.
- Remembers ids it has presented in this run and skips them until they are acknowledged
  or the app restarts (a `changed` while one is open must not stack a second screen).
- Never presents while an approval or any popup is on top: `present` is called only when
  `routeIsQuiet()` (injected `bool Function()`) is true; otherwise it retries on the next
  `changes` event and on app resume (`WidgetsBindingObserver`, resumed).

In `app.dart`:
- A `NavigatorObserver` `_TopRoute` that tracks whether the top route is a `PopupRoute`;
  `routeIsQuiet` = top is not a popup. Add it to `MaterialApp.navigatorObservers`.
- `AppServices` gets an optional `IncomingShare? shares` (null in tests that don't care);
  `main.dart` passes `IncomingShare()`.
- `present(r)`: if `r.isEmpty && r.rejected.isNotEmpty` → toast the rejection, acknowledge,
  return. Else push `ShareScreen` with the latest agents (`services.agents.agents.first`)
  and wait for it to pop:
  - **Discard**: `acknowledge(r.id)`, pop, toast `Discarded`.
  - **An agent**: pop, then open its chat like `_openChat` but pass `share: r` to
    `_ChatRoute`.
  - **New agent**: pop, then `_newAgent(context, share: r)`.
  - Back button: pop; the receipt stays pending and comes back on the next resume.
- `_ChatRoute` gets `ShareReceipt? share`. In `initState`, after `_vm` exists, on the next
  frame: `_vm.acceptShare(share, confirmMerge: <dialog>, acknowledge: services.shares!.acknowledge)`.
  The dialog: title `Add to your draft?`, body `What you shared goes below what you were
  typing.`, actions `Cancel` / `Add` (keys `share-merge-cancel`, `share-merge-add`).
- `_newAgent(context, {…, ShareReceipt? share})`: passes `share` to `NewAgentScreen`
  (shows a one-line strip `Shared: <n> file(s) and text — it waits in the new chat` under the
  form, key `new-agent-share`), and the terminal choice is disabled with the reason
  `A terminal has no chat for what you shared` when `share != null`. After start, the
  existing `pushReplacement` to `_ChatRoute` passes `share` along (and `sendWhenReady`
  stays whatever the form produced from its own message field — the share is not put in
  it). If the agent never shows up, the share stays pending.

## Tests (first)

`share_screen_test.dart` (widget):
- `lists_chats_and_dims_others_with_reasons` (one ready chat, one stale, one without chat,
  one shell: shell absent, two dimmed with `Offline` / `No chat…`, ready one tappable).
- `shows_text_items_and_rejections` (text, `photo.png 1.2 MB`, `big.zip — Over 8 MB`).
- `new_agent_disabled_without_a_machine`.
- `discard_and_agent_taps_call_back`.

`share_flow_test.dart` (fake `IncomingShare` via a fake channel or a small interface):
- `presents_one_at_a_time_oldest_first`.
- `a_changed_event_while_open_does_not_stack`.
- `waits_while_a_popup_is_on_top_and_presents_after`.
- `an_acknowledged_receipt_is_not_presented_again`.

`new_agent_test.dart`:
- `a_share_disables_terminal_with_reason_and_shows_the_strip`.
- `a_share_never_becomes_the_first_message` (start → `StartedAgent.sendWhenReady` is null
  when the message field is empty, even with a share).

End-to-end in `share_flow_test.dart` or `open_chat_test.dart` if its harness allows:
`sharing_into_a_chat_never_sends` (pick an agent → chat opens, draft has the text,
backend `send` count 0).
