import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_model.dart';
import 'package:pocketdevdesk/ui/chat/widgets/composer.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

(ChatViewModel, FakeBackend, Toasts) vm({String draft = ''}) {
  final backend = FakeBackend();
  final toasts = Toasts();
  final item = onMachine('m1', agent('t1'));
  final vm = ChatViewModel(
    backend: backend,
    source: FakeSource([item]),
    initial: item,
    toasts: toasts,
  )..draft = draft;
  return (vm, backend, toasts);
}

final _png = Uint8List.fromList(const [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

void main() {
  test('photos_wait_beside_the_draft_and_go_with_it', () async {
    final (v, backend, _) = vm(draft: 'look at these');
    await v.attach(_png, 'a.jpg');
    await v.attach(_png, 'b.jpg');
    expect(v.draft, 'look at these', reason: 'not typed into the message');
    expect(v.attachments.map((a) => a.name), ['a.jpg', 'b.jpg']);
    expect(backend.sent, isEmpty, reason: 'attaching never sends');
    await v.send();
    expect(
      backend.sent.single,
      'look at these /files/t1/a.jpg /files/t1/b.jpg',
    );
    expect(v.attachments, isEmpty);
  });

  test('a_photo_alone_can_be_sent', () async {
    final (v, backend, _) = vm();
    await v.attach(_png, 'a.jpg');
    expect(v.canSend, isTrue);
    await v.send();
    expect(backend.sent.single, '/files/t1/a.jpg');
  });

  test('a_removed_photo_is_left_out', () async {
    final (v, backend, _) = vm(draft: 'one');
    await v.attach(_png, 'a.jpg');
    await v.attach(_png, 'b.jpg');
    v.removeAttachment(v.attachments.first);
    await v.send();
    expect(backend.sent.single, 'one /files/t1/b.jpg');
  });

  test('send_waits_for_uploads', () async {
    final (v, backend, _) = vm(draft: 'x');
    backend.putGate = Completer();
    final up = v.attach(_png, 'a.jpg');
    await pumpEventQueue();
    expect(v.attachments.single.uploading, isTrue, reason: 'shown at once');
    expect(v.canSend, isFalse);
    backend.putGate!.complete();
    await up;
    expect(v.canSend, isTrue);
  });

  test('a_failed_send_keeps_the_photos', () async {
    final (v, backend, _) = vm(draft: 'x');
    await v.attach(_png, 'a.jpg');
    backend.sendError = StateError('gone');
    await v.send();
    expect(v.attachments, hasLength(1));
    expect(v.draft, 'x');
  });

  test('too_big_photo_is_refused_before_upload', () async {
    final (v, backend, toasts) = vm();
    await v.attach(Uint8List(9 * 1024 * 1024), 'big.jpg');
    expect(backend.puts, isEmpty);
    expect(v.attachments, isEmpty);
    expect(toasts.message, contains('9.4 MB'));
  });

  test(
    'a_file_goes_with_the_message_with_spaces_kept_out_of_its_path',
    () async {
      final (v, backend, _) = vm(draft: 'read this');
      await v.attachFile(
        XFile.fromData(
          Uint8List.fromList('# notes'.codeUnits),
          path: '/cache/my notes.md',
        ),
      );
      expect(backend.puts.single.$1, 'my_notes.md');
      await v.send();
      expect(backend.sent.single, 'read this /files/t1/my_notes.md');
    },
  );

  test('too_big_file_is_refused_before_upload', () async {
    final (v, backend, toasts) = vm();
    await v.attachFile(
      XFile.fromData(Uint8List(9 * 1024 * 1024), path: '/cache/big.zip'),
    );
    expect(backend.puts, isEmpty);
    expect(v.attachments, isEmpty);
    expect(toasts.message, contains('9.4 MB'));
  });

  test('a_failed_upload_says_so_and_drops_the_photo', () async {
    final (v, backend, toasts) = vm(draft: 'keep me');
    backend.putError = StateError('This machine is not reachable.');
    await v.attach(_png, 'a.jpg');
    expect(v.attachments, isEmpty);
    expect(v.draft, 'keep me');
    expect(toasts.message, contains('not reachable'));
  });

  testWidgets('photos_show_above_the_input_with_a_remove_button', (
    tester,
  ) async {
    final (v, _, _) = vm();
    await v.attach(_png, 'a.jpg');
    await v.attach(_png, 'b.jpg');
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: v,
            builder: (_, _) => Composer(
              draft: () => v.draft,
              listenable: v,
              onChanged: v.edit,
              onSend: v.send,
              onStop: () {},
              canStop: false,
              sending: false,
              canSend: v.canSend,
              attachments: v.attachments,
              onRemoveAttachment: v.removeAttachment,
              onAttach: () {},
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('attachment')), findsNWidgets(2));
    final field = tester.getTopLeft(find.byKey(const Key('composer')));
    final thumb = tester.getTopLeft(find.byKey(const Key('attachment')).first);
    expect(thumb.dy, lessThan(field.dy), reason: 'above the input');
    await tester.tap(find.byTooltip('Remove').first);
    await tester.pump();
    expect(find.byKey(const Key('attachment')), findsOneWidget);
    expect(v.attachments.single.name, 'b.jpg');
  });

  testWidgets('a_file_that_is_not_a_photo_shows_its_extension', (tester) async {
    final (v, _, _) = vm();
    await v.attach(Uint8List.fromList('%PDF'.codeUnits), 'report.pdf');
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: Composer(
            draft: () => v.draft,
            listenable: v,
            onChanged: v.edit,
            onSend: v.send,
            onStop: () {},
            canStop: false,
            sending: false,
            canSend: v.canSend,
            attachments: v.attachments,
            onRemoveAttachment: v.removeAttachment,
            onAttach: () {},
          ),
        ),
      ),
    );
    expect(find.text('PDF'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });
}
