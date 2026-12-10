import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/repositories/agents_repository.dart';
import 'package:pocket_herdr/data/services/drafts.dart';
import 'package:pocket_herdr/ui/chat/chat_view_model.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

void main() {
  MachineAgent item([String t = 't1']) => onMachine('m1', agent(t));

  ChatViewModel chat(Drafts drafts, [String t = 't1']) => ChatViewModel(
    backend: FakeBackend(),
    source: FakeSource([item(t)]),
    initial: item(t),
    toasts: Toasts(),
    drafts: drafts,
  );

  test('a_draft_outlives_the_app_being_closed', () async {
    final prefs = MemoryPrefs();
    final before = Drafts(prefs);
    await before.load();
    final vm = chat(before);
    vm.edit('half typed');
    chat(before, 't2').edit('other agent');
    vm.pause(); // leaving the chat writes it down
    await before.saved;

    // A new app run: the store is read again from disk.
    final after = Drafts(prefs);
    await after.load();
    expect(chat(after).draft, 'half typed');
    expect(chat(after, 't2').draft, 'other agent');
  });

  test('sending_or_emptying_forgets_the_draft', () async {
    final prefs = MemoryPrefs();
    final drafts = Drafts(prefs);
    await drafts.load();
    final vm = chat(drafts);
    vm.edit('run the tests');
    await vm.send();
    vm.suspend(); // the app going to the background writes too
    await drafts.saved;
    final after = Drafts(prefs);
    await after.load();
    expect(chat(after).draft, '');
    expect(prefs.values['chat.drafts'], '{}', reason: 'nothing left behind');
  });

  test('a_broken_store_starts_empty', () async {
    final prefs = MemoryPrefs()..values['chat.drafts'] = 'not json';
    final drafts = Drafts(prefs);
    await drafts.load();
    expect(chat(drafts).draft, '');
  });
}
