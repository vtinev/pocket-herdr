import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/data/wire/ask.dart';
import 'package:pocket_herdr/data/wire/chat_event.dart';
import 'package:pocket_herdr/data/wire/cursor.dart';

/// `fixtures/wire/*.json` is the contract shared with pocketd's own tests.
Object? roundtrip(String name, Map<String, Object?> json) {
  if (name == 'agent') return Agent.fromJson(json).toJson();
  if (name == 'ask') return Ask.fromJson(json).toJson();
  if (name == 'cursor') return Cursor.fromJson(json).toJson();
  if (name.startsWith('chat-')) return ChatEvent.fromJson(json).toJson();
  fail('no Dart type for fixtures/wire/$name.json');
}

void main() {
  final files = Directory('../fixtures/wire')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.json'))
      .toList();

  test('there are wire fixtures to check', () {
    expect(files, isNotEmpty);
  });

  test('every_wire_fixture_roundtrips', () {
    for (final f in files) {
      final name = f.uri.pathSegments.last.replaceAll('.json', '');
      final original = jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
      expect(roundtrip(name, original), original, reason: name);
    }
  });

  test('an agent kind this app does not know is other, not a crash', () {
    final json = jsonDecode(
      File('../fixtures/wire/agent.json').readAsStringSync(),
    ) as Map<String, Object?>;
    json['kind'] = 'brand-new-agent';
    json['phase'] = 'brand-new-phase';
    final agent = Agent.fromJson(json);
    expect(agent.kind, AgentKind.other);
    expect(agent.phase, Phase.unknown);
  });

  test('an agent carries its run id when pocketd sends one', () {
    final json = jsonDecode(
      File('../fixtures/wire/agent.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final absent = Agent.fromJson(json);
    expect(absent.runId, isNull);
    expect(absent.toJson().containsKey('run_id'), isFalse);

    json['run_id'] = 'p4242-1796114800000';
    final present = Agent.fromJson(json);
    expect(present.runId, 'p4242-1796114800000');
    expect(present.toJson(), json);
  });

  test('chat events replace by type and id', () {
    final a = ChatEvent.fromJson({
      'type': 'tool',
      'id': 'x',
      'name': 'Bash',
      'kind': 'bash',
      'title': 't',
      'status': 'running',
      'truncated': false,
    });
    final b = ChatEvent.fromJson({
      'type': 'message',
      'id': 'x',
      'role': 'user',
      'text': 'hi',
    });
    expect(a.key, 'tool:x');
    expect(b.key, 'message:x');
    expect(a.key == b.key, isFalse);
  });
}
