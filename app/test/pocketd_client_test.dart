import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/data/wire/chat_event.dart';
import 'package:pocketdevdesk/data/wire/preview.dart';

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

  test('a_replaced_agent_is_agent_changed_everywhere', () async {
    link.handlers['agent.send'] = (_) =>
        throw const RpcException(-32044, 'a new agent started here');
    await expectLater(client.send('t1', 'hi'), throwsA(isA<AgentChanged>()));
    // Not a gone prompt: the answer path maps -32040 only.
    link.handlers['ask.answer'] = (_) =>
        throw const RpcException(-32044, 'a new agent started here');
    await expectLater(
      client.answer('t1', 'a', '1'),
      throwsA(isA<AgentChanged>()),
    );
    await expectLater(
      client.answerMany('t1', 'a', ['1']),
      throwsA(isA<AgentChanged>()),
    );
  });

  test('every_write_names_its_run_only_when_given_one', () async {
    link.handlers['agent.send'] = (_) => {'sent': 'seen'};
    link.handlers['agent.interrupt'] = (_) => <String, Object?>{};
    link.handlers['agent.end'] = (_) => <String, Object?>{};
    link.handlers['ask.answer'] = (_) => <String, Object?>{};
    link.handlers['agent.set_model'] = (_) => {'model': 'Opus'};
    link.handlers['agent.keys'] = (_) => <String, Object?>{};
    link.handlers['agent.put'] = (_) => {'path': '/f/a.png'};

    Future<void> both(
      String method,
      Future<Object?> Function(String? run) call,
    ) async {
      await call('p7-70');
      expect(link.calls.last.$1, method);
      expect(link.calls.last.$2['run_id'], 'p7-70', reason: method);
      await call(null);
      expect(link.calls.last.$1, method);
      expect(
        link.calls.last.$2.containsKey('run_id'),
        isFalse,
        reason: '$method without a run sends no key',
      );
    }

    await both('agent.send', (r) => client.send('t1', 'hi', runId: r));
    await both('agent.interrupt', (r) => client.interrupt('t1', runId: r));
    await both('agent.end', (r) => client.end('t1', runId: r));
    await both('ask.answer', (r) => client.answer('t1', 'a', '1', runId: r));
    await both(
      'ask.answer',
      (r) => client.answerMany('t1', 'a', ['1', '2'], runId: r),
    );
    await both('agent.set_model', (r) => client.setModel('t1', 'x', runId: r));
    await both('agent.keys', (r) => client.keys('t1', ['esc'], runId: r));
    await both('agent.put', (r) => client.put('t1', 'a.png', 'AQID', runId: r));
  });

  test('a_retry_keeps_its_since_and_adds_the_run', () async {
    link.handlers['agent.send'] = (_) => {'sent': 'queued'};
    await client.send(
      't1',
      'hi',
      retry: true,
      since: 5,
      sinceFile: 'a.jsonl',
      runId: 't123',
    );
    expect(link.calls.last.$2, {
      'terminal': 't1',
      'text': 'hi',
      'retry': true,
      'since': 5,
      'since_file': 'a.jsonl',
      'run_id': 't123',
    });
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
    final s1 = client.allChatEvents.where((d) => d.sub == 's1');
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

  test(
    'screen subscribes on listen, routes by sub, unsubscribes on cancel',
    () async {
      link.handlers['screen.subscribe'] = (p) => {
        'sub': 'v1',
        'cols': 60,
        'rows': 30,
      };
      link.handlers['screen.unsubscribe'] = (_) => {};
      final got = <ScreenUpdate>[];
      final sub = client.screen('t1').listen(got.add);
      await pumpEventQueue();
      final subscribe = link.calls.firstWhere(
        (c) => c.$1 == 'screen.subscribe',
      );
      expect(subscribe.$2, {'terminal': 't1'});
      link.notify('screen.data', {'sub': 'other', 'seq': 1, 'b64': 'eA=='});
      link.notify('screen.data', {'sub': 'v1', 'seq': 2, 'b64': 'aGk='});
      link.notify('screen.resize', {'sub': 'v1', 'cols': 90, 'rows': 20});
      link.notify('screen.hash', {'sub': 'v1', 'seq': 2, 'hash': 'abc'});
      link.notify('screen.reset', {'sub': 'v1', 'reason': 'lagged'});
      link.notify('screen.closed', {'sub': 'v1', 'reason': 'killed'});
      await pumpEventQueue();
      expect(got[0], isA<ScreenStart>().having((s) => s.cols, 'cols', 60));
      expect(
        got[1],
        isA<ScreenBytes>().having((b) => b.seq, 'seq', 2).having(
          (b) => b.bytes,
          'bytes',
          [104, 105],
        ),
      );
      expect(got[2], isA<ScreenResized>().having((s) => s.rows, 'rows', 20));
      expect(got[3], isA<ScreenHash>().having((s) => s.hash, 'hash', 'abc'));
      expect(got[4], isA<ScreenReset>().having((s) => s.reason, 'r', 'lagged'));
      expect(
        got[5],
        isA<ScreenClosed>().having((s) => s.reason, 'r', 'killed'),
      );
      expect(got, hasLength(6));
      await sub.cancel();
      expect(link.calls.last.$1, 'screen.unsubscribe');
      expect(link.calls.last.$2['sub'], 'v1');
    },
  );

  test('screen gives the lines above the screen before its bytes', () async {
    final link = FakeLink();
    link.handlers['screen.read'] = (_) => {
      'text': 'old 1\nold 2\nrow 1\nrow 2',
    };
    link.handlers['screen.subscribe'] = (_) => {
      'sub': 'v1',
      'cols': 80,
      'rows': 2,
    };
    link.handlers['screen.unsubscribe'] = (_) => {};
    final got = <ScreenUpdate>[];
    final sub = PocketdClient(link).screen('t1').listen(got.add);
    await pumpEventQueue();
    expect(got[0], isA<ScreenStart>());
    expect((got[1] as ScreenHistory).lines, ['old 1', 'old 2']);
    await sub.cancel();
  });

  test('a screen whose history cannot be read still streams', () async {
    final link = FakeLink();
    link.handlers['screen.subscribe'] = (_) => {
      'sub': 'v1',
      'cols': 80,
      'rows': 2,
    };
    link.handlers['screen.unsubscribe'] = (_) => {};
    final got = <ScreenUpdate>[];
    final sub = PocketdClient(link).screen('t1').listen(got.add);
    await pumpEventQueue();
    expect(got.single, isA<ScreenStart>());
    await sub.cancel();
  });
  test('preview_ports_are_read_and_unusable_entries_skipped', () async {
    link.handlers['preview.ports'] = (_) => {
      'ports': [
        {'port': 5173, 'address': '::1', 'program': 'node', 'cwd': '/w/app'},
        {'port': 8080, 'address': '127.0.0.1', 'program': null, 'cwd': null},
        {'port': 22, 'address': '10.0.0.5', 'program': 'sshd', 'cwd': '/'},
        {'port': 0, 'address': '127.0.0.1', 'program': 'x', 'cwd': '/'},
      ],
    };
    final ports = await client.previewPorts();
    expect([for (final p in ports) p.port], [5173, 8080]);
    expect(ports[0].address, PreviewAddress.v6);
    expect(ports[0].program, 'node');
    expect(ports[0].cwd, '/w/app');
    expect(ports[1].address, PreviewAddress.v4);
    expect(ports[1].program, isNull);
  });

  test('an_older_pocketd_without_preview_ports_gives_none', () async {
    link.handlers['preview.ports'] = (_) =>
        throw const RpcException(-32601, 'unknown method preview.ports');
    expect(await client.previewPorts(), isEmpty);
    link.handlers['preview.ports'] = (_) =>
        throw const RpcException(-32050, 'something else');
    await expectLater(
      client.previewPorts(),
      throwsA(isA<RpcException>().having((e) => e.code, 'code', -32050)),
    );
  });

  test('a_typed_port_is_decimal_and_in_range', () {
    const cases = {
      '5173': 5173,
      ' 3000 ': 3000,
      '1': 1,
      '65535': 65535,
      '00080': 80,
      '0': null,
      '65536': null,
      '-1': null,
      '+80': null,
      '0x50': null,
      '80.5': null,
      '8 0': null,
      '': null,
      '١٢٣': null,
    };
    for (final e in cases.entries) {
      expect(parsePreviewPort(e.key), e.value, reason: '"${e.key}"');
    }
  });
}
