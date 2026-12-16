import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/services/incoming_share.dart';

const _channel = MethodChannel('dev.pocketdevdesk/share');

Map<String, Object?> _receipt(
  String id, {
  String? text,
  List<Object?> items = const [],
  List<Object?> rejected = const [],
}) => {'id': id, 'text': text, 'items': items, 'rejected': rejected, 'at': 1};

void _pending(Object? Function() reply) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async => reply());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  test('reads_pending_receipts_in_order', () async {
    _pending(
      () => jsonEncode([
        _receipt(
          'a',
          text: 'hello',
          items: [
            {
              'name': 'x.png',
              'mime': 'image/png',
              'path': '/s/x.png',
              'size': 12,
            },
          ],
          rejected: [
            {'name': 'big.zip', 'reason': 'over 8 MB'},
          ],
        ),
        _receipt('b'),
      ]),
    );
    final got = await IncomingShare().pending();
    expect(got.map((r) => r.id), ['a', 'b']);
    expect(got[0].text, 'hello');
    expect(got[0].items.single.size, 12);
    expect(got[0].items.single.path, '/s/x.png');
    expect(got[0].items.single.mime, 'image/png');
    expect(got[0].rejected.single.reason, 'over 8 MB');
    expect(got[1].text, '');
    expect(got[1].isEmpty, isTrue);
  });

  test('two_identical_shares_stay_two', () async {
    _pending(
      () => jsonEncode([
        _receipt('a', text: 'same'),
        _receipt('b', text: 'same'),
      ]),
    );
    expect(await IncomingShare().pending(), hasLength(2));
  });

  test('duplicate_ids_are_read_once', () async {
    _pending(
      () =>
          jsonEncode([_receipt('a', text: 'one'), _receipt('a', text: 'one')]),
    );
    expect(await IncomingShare().pending(), hasLength(1));
  });

  test('malformed_entries_are_skipped', () async {
    _pending(
      () => jsonEncode([
        'nonsense',
        42,
        {'text': 'no id'},
        _receipt(
          'ok',
          text: 'fine',
          items: [
            'bad',
            {'name': 'n'},
          ],
        ),
      ]),
    );
    final got = await IncomingShare().pending();
    expect(got.single.id, 'ok');
    expect(got.single.items.single.name, 'n');
    expect(got.single.items.single.size, 0);
  });

  test('a_broken_reply_means_nothing_pending', () async {
    _pending(() => 'not json');
    expect(await IncomingShare().pending(), isEmpty);
  });

  test('acknowledge_passes_the_id', () async {
    MethodCall? seen;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          seen = call;
          return null;
        });
    await IncomingShare().acknowledge('a');
    expect(seen?.method, 'acknowledge');
    expect(seen?.arguments, {'id': 'a'});
  });

  test('no_plugin_means_nothing_pending', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          throw MissingPluginException();
        });
    expect(await IncomingShare().pending(), isEmpty);
  });

  test('native_changed_reaches_the_stream', () async {
    final share = IncomingShare();
    final got = share.changes.first;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          _channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('changed'),
          ),
          (_) {},
        );
    await got;
  });
}
