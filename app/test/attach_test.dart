import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/ui/chat/chat_view_model.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';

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

void main() {
  test('an_attached_photo_puts_its_path_in_the_draft', () async {
    final (v, backend, _) = vm(draft: 'look at this');
    await v.attach(Uint8List.fromList([1, 2, 3]), 'IMG_1.jpg');
    expect(backend.puts.single.$1, 'IMG_1.jpg');
    expect(v.draft, 'look at this /files/t1/IMG_1.jpg ');
    expect(backend.sent, isEmpty, reason: 'attaching never sends');
  });

  test('too_big_photo_is_refused_before_upload', () async {
    final (v, backend, toasts) = vm();
    await v.attach(Uint8List(9 * 1024 * 1024), 'big.jpg');
    expect(backend.puts, isEmpty);
    expect(toasts.message, contains('9.4 MB'));
    expect(v.draft, '');
  });

  test('a_failed_upload_says_so_and_keeps_the_draft', () async {
    final (v, backend, toasts) = vm(draft: 'keep me');
    backend.putError = StateError('This machine is not reachable.');
    await v.attach(Uint8List.fromList([1]), 'a.jpg');
    expect(v.draft, 'keep me');
    expect(toasts.message, contains('not reachable'));
  });
}
