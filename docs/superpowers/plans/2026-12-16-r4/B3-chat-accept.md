# B3. A chat takes a share into its composer

Files: `app/lib/ui/chat/chat_view_model.dart`, `app/test/attach_test.dart` (or
`chat_view_model_test.dart`, whichever builds a `ChatViewModel` with a fake backend `put`).
Read `docs/answering.md` and the attachments part of `chat_view_model.dart` (`attach`,
`attachFile`, `canSend`, `send`) first. Needs B2.

## Code

```dart
/// Puts a share into the composer: its text into the draft, its files beside the agent
/// as attachments. Never sends. Returns false, and leaves everything as it was, when the
/// person declines to add it to a draft they already have.
/// [confirmMerge] is asked only when the draft is not empty.
Future<bool> acceptShare(
  ShareReceipt r, {
  required Future<bool> Function() confirmMerge,
  required Future<void> Function(String id) acknowledge,
})
```

1. If `!agent.can('send') || _ended` → toast `"This chat can't take it: <reason>"`
   (reuse the chat's existing ended/can't-send wording if there is one) and return false;
   the receipt stays pending.
2. If `draft.trim().isNotEmpty && r.text.trim().isNotEmpty` → `await confirmMerge()`;
   false → return false (receipt stays pending).
3. Text: `draft = draft.trim().isEmpty ? r.text : '${draft.trimRight()}\n\n${r.text}'`.
   The text is never parsed, run or fetched; a `/command` in it is only draft text.
4. Read every item's bytes first (`File(item.path).readAsBytes()`); an item that can't be
   read is reported in the toast below and skipped. Items over `maxAttachBytes` are
   skipped with the existing too-big toast.
5. Then `await acknowledge(r.id)` — the chat now owns the bytes; the staged copies go.
6. Then `attach(bytes, item.name)` for each (uploads beside the agent; never sends; an
   upload failure already toasts "Not attached: …").
7. If `r.rejected` is not empty: one toast
   `"Not added: <name> (<reason>)"` for one, `"Not added: N items (first reason)"` for more.
8. `notifyListeners()`; return true.

Nothing here calls `send`, `backend.send` or `sendWhenReady`.

## Tests (first)

With the existing fake backend (count `send` calls and `put` calls):
- `a_share_fills_an_empty_draft_and_attaches_without_sending` (text + 2 files → draft is
  the text, 2 attachments with paths, `put` ×2, `send` ×0, acknowledge called once).
- `a_draft_asks_before_adding_and_keeps_it_on_no` (confirmMerge → false: draft unchanged,
  no attachments, acknowledge not called, returns false).
- `a_draft_and_yes_appends_below` (`'mine\n\nshared'`).
- `files_only_never_ask` (non-empty draft, no text → no confirmMerge call).
- `a_vanished_staged_file_is_reported_and_the_rest_attach` (one path missing).
- `rejected_items_are_named` (toast text).
- `an_ended_chat_refuses_and_keeps_the_share` (acknowledge not called).
- `a_failed_upload_says_not_attached_and_never_sends`.
Files for tests go in a temp dir from `Directory.systemTemp.createTempSync`.
