# B2. The shares service in Dart

Files: new `app/lib/data/services/incoming_share.dart`, new
`app/test/incoming_share_test.dart`. Look at `app/lib/data/services/home_widgets.dart` for
how this app wraps a MethodChannel and how its tests fake one. Needs B1 (channel names).

## Code

```dart
class SharedItem { final String name, mime, path; final int size; }
class Rejected { final String name, reason; }
class ShareReceipt {
  final String id;
  final String text;            // '' when none
  final List<SharedItem> items;
  final List<Rejected> rejected;
  bool get isEmpty => text.trim().isEmpty && items.isEmpty;
  factory ShareReceipt.fromJson(Map<String, Object?> j); // tolerant: missing fields → empty
}

/// Text and files shared into the app from other apps, staged on the phone until a chat
/// takes them or the person discards them. Never sends anything and never opens a URL.
class IncomingShare {
  IncomingShare([MethodChannel? channel]);   // default const MethodChannel('dev.pocketdevdesk/share')
  Stream<void> get changes;                  // native "changed" calls
  Future<List<ShareReceipt>> pending();      // decodes the JSON array; [] on MissingPluginException
  Future<void> acknowledge(String id);       // deletes the staged copies
}
```

- `pending()` returns receipts oldest first, de-duplicated by `id` (a "changed" racing an
  initial read must not show one twice). Two shares with identical content have different
  ids and both appear.
- A malformed entry is skipped, not thrown.
- The service holds no state besides the stream controller; the disk on the native side is
  the source of truth, so it survives engine and process recreation.

## Tests (first) — `incoming_share_test.dart`

Use `TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler`
on the channel.
- `reads_pending_receipts_in_order` (two receipts, text and items decode, sizes as int).
- `two_identical_shares_stay_two` (same text, different ids).
- `duplicate_ids_are_read_once`.
- `malformed_entries_are_skipped`.
- `acknowledge_passes_the_id`.
- `no_plugin_means_nothing_pending` (handler throws `MissingPluginException` → `[]`).
- `native_changed_reaches_the_stream` (simulate an incoming `changed` call via
  `handlePlatformMessage` with `StandardMethodCodec().encodeMethodCall(MethodCall('changed'))`).
