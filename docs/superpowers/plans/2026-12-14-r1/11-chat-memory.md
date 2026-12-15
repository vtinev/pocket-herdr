# 11: Bound the memory of left chats

Release plan: `docs/superpowers/plans/2026-12-14-reliability.md` §3 "Bound inactive chat memory" (the `canEvict` and eviction items, and the chat_view_models tests).

**Scope:** `app/lib/ui/chat/chat_view_model.dart` (one getter added), `app/lib/ui/chat/chat_view_models.dart`, `app/test/chat_view_models_test.dart`. Do not touch anything else. Do not commit.

## Prerequisites

Plan 09 (drafts in the chat) is done, which needs 08. This command must print `ready`:

```sh
grep -q 'Draft? get restoreOffer' app/lib/ui/chat/chat_view_model.dart && grep -q 'bool get dirty' app/lib/data/services/drafts.dart && echo ready
```

## Rules

1. `ChatViewModel.canEvict` is true only when ALL of these hold; any one false protects the chat:
   - the composer text is blank, or it is saved: `_drafts != null && !_drafts.dirty` (text on disk comes back from `Drafts` in a new model; with no `Drafts` any text protects);
   - no photos or files (`attachments.isEmpty`; an upload in progress is in this list too);
   - no first message waiting (`_sendWhenReady == null`);
   - no message on its way or unresolved (`outbox.isEmpty`: sending, queued, refused and unsure entries all protect);
   - nothing in flight: `!sending`, `!loadingOlder`, `!_loadingCommands`, `!answering`;
   - no stored draft still being matched (`_matching == null`, from plan 09).
2. `ChatViewModels` keeps `_kept` in last-use order, oldest first. On the FINAL close of a chat (its open count reaches 0), AFTER `vm.pause()` (which starts the draft save), move its key to the end of `_kept`, THEN prune.
3. Prune: list the keys of `_kept` whose model is not open (`!_open.containsKey(vm)`) and `canEvict`, oldest first. If there are more than `maxPaused` (8), remove the oldest extra ones from `_kept` and call `dispose()` on each once. A model removed from `_kept` is never disposed again. An open model, or one with `canEvict == false`, is never disposed and does not count toward the 8.
4. The next `open` of an evicted address builds a fresh model through the factory, as for a never-opened one. Nothing else in `open` changes.
5. `maxPaused = 8` is provisional (to be measured on the phone); it is a `static const` on `ChatViewModels`.

## Tests (append to `app/test/chat_view_models_test.dart`, group `memory`)

| Test | Rule |
|---|---|
| `the_oldest_of_nine_clean_chats_is_built_again_a_recent_one_is_reused` | 2, 3, 4 (disposed exactly once) |
| `opening_a_chat_again_makes_it_the_most_recent` | 2 |
| `a_chat_open_twice_and_closed_once_is_never_evicted` (shared open references) | 3 |
| `unsaved_text_keeps_a_chat` | 1 |
| `text_already_on_disk_does_not_keep_a_chat_and_comes_back` | 1, 4 |
| `photos_keep_a_chat` | 1 |
| `a_first_message_still_waiting_keeps_a_chat` (queued first send) | 1 |
| `a_message_of_uncertain_delivery_keeps_a_chat` (the unsure outbox entry stays intact) | 1 |

Style copied from the tests already in that file (`leaving_a_chat_keeps_its_draft_and_unsure_messages`). `_Counted` is a `ChatViewModel` that counts its `dispose()` calls. No clock: only awaiting `drafts.saved`.

Measured on a copy of the tree: with these tests and today's `chat_view_models.dart`, exactly three fail (`the_oldest_of_nine...`, `opening_a_chat_again...`, `text_already_on_disk...`); with `canEvict` forced to `true`, the four `..._keeps_a_chat` tests fail.

## Steps

- [x] 1. Test file imports. In `app/test/chat_view_models_test.dart` find the line `import 'dart:async';` and add directly below it:

  ```dart
  import 'dart:typed_data';
  ```

  Then find the line `import 'package:pocket_herdr/data/services/pocketd_client.dart';` and add directly ABOVE it:

  ```dart
  import 'package:pocket_herdr/data/services/drafts.dart';
  ```

- [x] 2. Same file: add this class directly ABOVE the line `class _Streamed extends FakeSource {`:

  ```dart
  /// Counts its disposals, to see each evicted chat disposed exactly once.
  class _Counted extends ChatViewModel {
    _Counted({
      required super.backend,
      required super.source,
      required super.initial,
      required super.toasts,
      super.sendWhenReady,
      super.drafts,
    });

    int disposals = 0;

    @override
    void dispose() {
      disposals++;
      super.dispose();
    }
  }
  ```

- [x] 3. Same file, the end. Find the last lines of the file:

  ```dart
      expect(vm.draft, 'fix the build');
      chats.close(vm);
    });
  }
  ```

  Replace with (the last test unchanged, then the new group, then the closing brace of `main`):

  ```dart
      expect(vm.draft, 'fix the build');
      chats.close(vm);
    });

    group('memory', () {
      late List<_Counted> made;
      Drafts? drafts;
      late ChatViewModels kept;
      MachineAgent at(String t, {Phase phase = Phase.idle}) =>
          onMachine('m1', agent(t, phase: phase));

      setUp(() {
        made = [];
        drafts = null;
        final source = _Streamed([at('t0')], agents.stream);
        kept = ChatViewModels((initial, sendWhenReady) {
          final vm = _Counted(
            backend: backend,
            source: source,
            initial: initial,
            toasts: Toasts(),
            sendWhenReady: sendWhenReady,
            drafts: drafts,
          );
          made.add(vm);
          return vm;
        });
      });

      /// Opens and leaves chats t1..t9: nine clean chats.
      void cycleNine() {
        for (var i = 1; i <= 9; i++) {
          kept.close(kept.open(at('t$i')));
        }
      }

      test(
        'the_oldest_of_nine_clean_chats_is_built_again_a_recent_one_is_reused',
        () {
          for (var i = 0; i <= 8; i++) {
            kept.close(kept.open(at('t$i')));
          }
          final oldest = made.first;
          final recent = made.last;
          expect(oldest.disposals, 1);
          expect([for (final vm in made.skip(1)) vm.disposals], everyElement(0));
          final again = kept.open(at('t0'));
          expect(again, isNot(same(oldest)));
          expect(kept.open(at('t8')), same(recent));
          expect(oldest.disposals, 1, reason: 'disposed exactly once');
          kept.close(again);
        },
      );

      test('opening_a_chat_again_makes_it_the_most_recent', () {
        for (var i = 0; i <= 7; i++) {
          kept.close(kept.open(at('t$i')));
        }
        final t0 = made[0];
        final t1 = made[1];
        kept.close(kept.open(at('t0')));
        kept.close(kept.open(at('t8')));
        expect(t1.disposals, 1);
        expect(t0.disposals, 0);
      });

      test('a_chat_open_twice_and_closed_once_is_never_evicted', () {
        final vm = kept.open(at('t0')) as _Counted;
        kept.open(at('t0'));
        kept.close(vm);
        cycleNine();
        expect(vm.disposals, 0);
        expect(kept.open(at('t0')), same(vm));
      });

      test('unsaved_text_keeps_a_chat', () {
        final vm = kept.open(at('t0')) as _Counted;
        vm.edit('half typed');
        kept.close(vm);
        cycleNine();
        expect(vm.disposals, 0);
        expect(kept.open(at('t0')).draft, 'half typed');
      });

      test('text_already_on_disk_does_not_keep_a_chat_and_comes_back', () async {
        drafts = Drafts(MemoryPrefs());
        final vm = kept.open(at('t0')) as _Counted;
        vm.edit('half typed');
        kept.close(vm);
        await drafts!.saved;
        cycleNine();
        expect(vm.disposals, 1);
        final again = kept.open(at('t0'));
        expect(again, isNot(same(vm)));
        expect(again.draft, 'half typed');
      });

      test('photos_keep_a_chat', () {
        final vm = kept.open(at('t0')) as _Counted;
        vm.attachments.add(Attachment(name: 'a.png', bytes: Uint8List(1)));
        kept.close(vm);
        cycleNine();
        expect(vm.disposals, 0);
      });

      test('a_first_message_still_waiting_keeps_a_chat', () {
        final vm = kept.open(
          at('t0', phase: Phase.needsYou),
          sendWhenReady: 'go',
        ) as _Counted;
        kept.close(vm);
        cycleNine();
        expect(vm.disposals, 0);
      });

      test('a_message_of_uncertain_delivery_keeps_a_chat', () async {
        final vm = kept.open(at('t0')) as _Counted;
        backend.sendError = const Unconfirmed("Couldn't tell if it was sent");
        vm.edit('run the tests');
        await vm.send();
        backend.sendError = null;
        expect(vm.outbox.single.state, OutgoingState.unsure);
        kept.close(vm);
        cycleNine();
        expect(vm.disposals, 0);
        expect(kept.open(at('t0')).outbox.single.state, OutgoingState.unsure);
      });
    });
  }
  ```

  If the end of the file differs (another plan added tests), put the `group('memory', ...)` block as the last statement inside `main()`.

- [x] 4. Run the file. It must compile but FAIL (no eviction yet):

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/chat_view_models_test.dart) && echo 'UNEXPECTED PASS' || echo 'fails as expected'
  ```

  Expected: `-3` (`the_oldest_of_nine_clean_chats_is_built_again_a_recent_one_is_reused`, `opening_a_chat_again_makes_it_the_most_recent`, `text_already_on_disk_does_not_keep_a_chat_and_comes_back`). A compile error means steps 1–3 are wrong.

- [x] 5. In `app/lib/ui/chat/chat_view_model.dart`, find the line

  ```dart
    bool _paused = false;
  ```

  (right above `/// The app went to the background: the chat stream goes, the page stays.`) and replace it with:

  ```dart
    bool _paused = false;

    /// Whether this paused chat can be dropped and built again later without losing
    /// anything: no text that is not on disk yet, no photos, no first message waiting,
    /// no message on its way or unresolved, nothing in flight, no parked draft being
    /// matched.
    bool get canEvict =>
        (_draft.trim().isEmpty || (_drafts != null && !_drafts.dirty)) &&
        attachments.isEmpty &&
        _sendWhenReady == null &&
        outbox.isEmpty &&
        !sending &&
        !loadingOlder &&
        !_loadingCommands &&
        !answering &&
        _matching == null;
  ```

  `_drafts`, `_loadingCommands`, `_sendWhenReady` and `_matching` are private fields of this class; `answering` is an existing getter. If the analyzer says `_matching` is undefined, plan 09 is not done: stop.

- [x] 6. In `app/lib/ui/chat/chat_view_models.dart`, find:

  ```dart
  /// One chat view model per agent for as long as the app runs. Leaving a chat pauses it
  /// (no chat stream), so its draft, photos, messages on their way and a first message
  /// waiting to go are there when it opens again, and that first message still goes.
  class ChatViewModels with WidgetsBindingObserver {
    ChatViewModels(this._make);

    final ChatViewModel Function(MachineAgent item, String? sendWhenReady) _make;
    final _kept = <String, ChatViewModel>{};
    final _open = <ChatViewModel, int>{};

    // shortcut: chats of agents that are gone stay kept (small once paused); prune them
    // if memory shows up on the phone.
    ChatViewModel open(MachineAgent item, {String? sendWhenReady}) {
  ```

  Replace with:

  ```dart
  /// One chat view model per agent. Leaving a chat pauses it (no chat stream), so its
  /// draft, photos, messages on their way and a first message waiting to go are there when
  /// it opens again, and that first message still goes. At most [maxPaused] paused chats
  /// that could lose nothing ([ChatViewModel.canEvict]) are kept, the most recently left;
  /// older ones are disposed and built again on the next open.
  class ChatViewModels with WidgetsBindingObserver {
    ChatViewModels(this._make);

    /// Provisional, until measured on the phone.
    static const maxPaused = 8;

    final ChatViewModel Function(MachineAgent item, String? sendWhenReady) _make;

    /// Oldest use first.
    final _kept = <String, ChatViewModel>{};
    final _open = <ChatViewModel, int>{};

    ChatViewModel open(MachineAgent item, {String? sendWhenReady}) {
  ```

- [x] 7. Same file, end of `close`. Find:

  ```dart
      _open.remove(vm);
      vm.pause();
    }
  ```

  Replace with:

  ```dart
      _open.remove(vm);
      vm.pause();
      // Last used now: to the end of the order.
      final key = '${vm.machineId}\n${vm.terminal}';
      if (identical(_kept[key], vm)) {
        _kept.remove(key);
        _kept[key] = vm;
      }
      _prune();
    }

    /// Disposes the oldest paused chats that can lose nothing, past [maxPaused] of them.
    /// An open chat, or one that would lose something, is never disposed.
    void _prune() {
      final evictable = [
        for (final e in _kept.entries)
          if (!_open.containsKey(e.value) && e.value.canEvict) e.key,
      ];
      if (evictable.length <= maxPaused) return;
      for (final key in evictable.take(evictable.length - maxPaused)) {
        _kept.remove(key)!.dispose();
      }
    }
  ```

- [x] 8. Run the tests and the analyzer:

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/chat_view_models_test.dart test/chat_view_model_test.dart test/drafts_test.dart test/draft_match_test.dart && flutter analyze)
  ```

  All pass, `No issues found!`. Run `dart format lib/ui/chat/chat_view_models.dart` (format-clean today). Never run `dart format` on `chat_view_model.dart` or `chat_view_models_test.dart`: neither is format-clean today and formatting would change unrelated lines. Never add `// ignore:`. `evictable.take(n)` with a negative `n` throws, which is why the `<= maxPaused` return comes first: keep it.

## Final check

Run from the repo root. It must print `11 OK` and exit 0.

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && dart format --output=none --set-exit-if-changed lib/ui/chat/chat_view_models.dart)
(cd app && flutter analyze)
(cd app && flutter test test/chat_view_models_test.dart test/chat_view_model_test.dart test/drafts_test.dart test/draft_match_test.dart)
grep -q 'bool get canEvict' app/lib/ui/chat/chat_view_model.dart
grep -q 'static const maxPaused = 8;' app/lib/ui/chat/chat_view_models.dart
grep -q 'void _prune()' app/lib/ui/chat/chat_view_models.dart
grep -q "group('memory'" app/test/chat_view_models_test.dart
echo '11 OK'
```
