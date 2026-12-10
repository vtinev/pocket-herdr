import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/services/pocketd_client.dart';
import 'package:pocket_herdr/data/wire/chat_event.dart';

import 'support/fakes.dart';

Map<String, Object?> message(String id, String text) => {
  'type': 'message',
  'id': id,
  'role': 'user',
  'text': text,
};

void main() {
  late FakeLink link;
  late PocketdClient client;
  setUp(() {
    link = FakeLink();
    client = PocketdClient(link);
  });

  test('an_ended_agent_is_a_gone_prompt', () async {
    link.handlers['ask.answer'] = (_) =>
        throw const RpcException(-32040, 'no agent on t1');
    await expectLater(client.answer('t1', 'a', '1'), throwsA(isA<NoPrompt>()));
  });

  test('maps_prompt_changed_error', () async {
    link.handlers['ask.answer'] = (_) =>
        throw const RpcException(-32020, 'the prompt changed');
    await expectLater(
      client.answer('t1', 'a', '1'),
      throwsA(isA<PromptChanged>()),
    );
    link.handlers['ask.answer'] = (_) =>
        throw const RpcException(-32021, 'no prompt');
    await expectLater(client.answer('t1', 'a', '1'), throwsA(isA<NoPrompt>()));
    link.handlers['agents.subscribe'] = (_) =>
        throw const RpcException(-32030, 'hc down', {'socket': '/run/x.sock'});
    await expectLater(
      client.subscribeAgents(),
      throwsA(
        isA<HcNotRunning>().having((e) => e.socket, 'socket', '/run/x.sock'),
      ),
    );
    link.handlers['agents.subscribe'] = (_) => throw const RpcException(
      -32010,
      'mismatch',
      {'pocketd_version': '0.1.1'},
    );
    await expectLater(
      client.subscribeAgents(),
      throwsA(
        isA<VersionMismatch>().having((e) => e.pocketdVersion, 'v', '0.1.1'),
      ),
    );
  });

  test('send says how it arrived, and a retry carries its offset', () async {
    Map<String, Object?>? asked;
    link.handlers['agent.send'] = (p) {
      asked = p;
      return {'sent': 'queued', 'log_offset': 7};
    };
    final r = await client.send('t1', 'hi', retry: true, since: 5);
    expect(r.outcome, SendOutcome.queued);
    expect(r.logOffset, 7);
    expect(asked!['retry'], true);
    expect(asked!['since'], 5);
  });

  test('an unsure send keeps the log offset to retry from', () async {
    link.handlers['agent.send'] = (_) => throw const RpcException(
      -32022,
      "Couldn't tell",
      {'kind': 'unconfirmed', 'log_offset': 9},
    );
    await expectLater(
      client.send('t1', 'hi'),
      throwsA(isA<Unconfirmed>().having((e) => e.logOffset, 'offset', 9)),
    );
  });

  test('other rpc errors keep their code', () async {
    link.handlers['agent.send'] = (_) => throw const RpcException(
      -32050,
      'blocked',
      {'kind': 'program_blocked'},
    );
    await expectLater(
      client.send('t1', 'hi'),
      throwsA(isA<RpcException>().having((e) => e.code, 'code', -32050)),
    );
  });

  test('routes_chat_notifications_by_sub', () async {
    final s1 = client.chatEvents('s1');
    final got = <String>[];
    final sub = s1.listen(
      (d) => got.addAll(d.events.map((e) => (e as ChatMessage).text)),
    );
    link.notify('chat.events', {
      'sub': 's2',
      'events': [message('a', 'other chat')],
      'cursor': {'file': 'f', 'offset': 1},
    });
    link.notify('chat.events', {
      'sub': 's1',
      'events': [message('b', 'mine')],
      'cursor': {'file': 'f', 'offset': 2},
    });
    link.notify('agents.changed', {'upsert': [], 'removed': []});
    await pumpEventQueue();
    expect(got, ['mine']);
    await sub.cancel();
  });

  test('subscribeChat parses the window and passes the cursor along', () async {
    link.handlers['chat.subscribe'] = (p) => {
      'sub': 's1',
      'events': [message('a', 'hello')],
      'cursor': {'file': 'f', 'offset': 9},
      'start': {'file': 'f', 'offset': 0},
      'has_older': true,
    };
    final w = await client.subscribeChat('t1');
    expect(w.sub, 's1');
    expect(w.hasOlder, isTrue);
    expect(w.cursor.offset, 9);
    expect(w.start.offset, 0);
    expect(link.calls.single.$2, {'terminal': 't1', 'window': 300});
    await client.subscribeChat('t1', cursor: w.cursor);
    expect(link.calls.last.$2['cursor'], {'file': 'f', 'offset': 9});
  });

  test('agent changes carry upserts and removals', () async {
    final next = client.agentChanges.first;
    link.notify('agents.changed', {
      'upsert': [],
      'removed': ['t2'],
    });
    expect((await next).removed, ['t2']);
  });
}
