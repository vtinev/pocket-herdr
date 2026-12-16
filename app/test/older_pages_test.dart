import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/data/wire/chat_event.dart';
import 'package:pocketdevdesk/ui/chat/older_pages.dart';

import 'support/chat_fakes.dart';

ChatMessage msg(String id) => ChatMessage(id: id, role: Role.agent, text: id);

void main() {
  test('older_pages_stay_above_every_live_update', () {
    final pages = OlderPages();
    var shown = ChatState(
      events: [msg('b')],
      cursor: cur(20),
      start: cur(10),
      hasOlder: true,
    );
    shown = pages.add(
      shown,
      OlderPage(events: [msg('a')], start: cur(0), hasOlder: false),
    );
    expect(shown.events.map((e) => e.key), [msg('a').key, msg('b').key]);
    final live = ChatState(
      events: [msg('b'), msg('c')],
      cursor: cur(30),
      start: cur(10),
      hasOlder: true,
    );
    final next = pages.over(live, wasFile: 'a.jsonl');
    expect(next.events.length, 3);
    expect(next.hasOlder, isFalse);
  });

  test('another_log_drops_the_old_pages', () {
    final pages = OlderPages();
    final shown = ChatState(
      events: [msg('b')],
      cursor: cur(20),
      start: cur(10),
      hasOlder: true,
    );
    pages.add(
      shown,
      OlderPage(events: [msg('a')], start: cur(0), hasOlder: false),
    );
    final other = ChatState(
      events: [msg('x')],
      cursor: cur(5, 'b.jsonl'),
      hasOlder: true,
    );
    expect(pages.over(other, wasFile: 'a.jsonl').events.length, 1);
  });
}
