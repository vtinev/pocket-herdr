import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/data/wire/ask.dart';
import 'package:pocket_herdr/data/wire/chat_event.dart';
import 'package:pocket_herdr/data/wire/cursor.dart';
import 'package:pocket_herdr/data/wire/mods.dart';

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

  group('mod widgets', () {
    ModWidget? read(Map<String, Object?> widget) =>
        ModOutput.fromJson({'blocks': <Object?>[], 'widget': widget}).widget;

    test('rings_are_read_as_before', () {
      final w = read({
        'type': 'rings',
        'unit': 'used',
        'items': [
          {'label': 'Claude', 'logo': 'claude', 'value': 42},
        ],
      });
      expect(w, isA<RingsWidget>());
      final rings = w! as RingsWidget;
      expect(rings.unit, 'used');
      expect(rings.rings.single.max, 100);
      expect(rings.rings.single.logo, 'claude');
    });

    test('stat_takes_text_or_numbers_and_at_most_three', () {
      final w = read({
        'type': 'stat',
        'items': [
          {'label': 'Root', 'value': '26%', 'tone': 'warn'},
          {'label': 'Free', 'value': 693.0},
          {'label': 'no value'},
          {'value': 'no label'},
          {'label': 'Load', 'value': 1.5},
          {'label': 'Fourth', 'value': 'cut'},
        ],
      });
      final stat = w! as StatWidget;
      expect(stat.items.map((i) => i.label), ['Root', 'Free', 'Load']);
      expect(stat.items.map((i) => i.value), ['26%', '693', '1.5']);
      expect(stat.items[0].tone, ModTone.warn);
      expect(stat.items[1].tone, isNull);
    });

    test('list_takes_strings_or_text_objects_and_at_most_five', () {
      final w = read({
        'type': 'list',
        'items': [
          'plain',
          {'text': 'toned', 'tone': 'bad'},
          42,
          {'tone': 'ok'},
          'three',
          'four',
          'five',
          'six',
        ],
      });
      final list = w! as ListWidget;
      expect(list.items.map((i) => i.text), [
        'plain',
        'toned',
        'three',
        'four',
        'five',
      ]);
      expect(list.items[0].tone, isNull);
      expect(list.items[1].tone, ModTone.bad);
    });

    test('meters_take_numbers_a_unit_and_at_most_four', () {
      final w = read({
        'type': 'meters',
        'unit': 'used',
        'items': [
          {'label': 'Load', 'value': 3, 'max': 24},
          {'label': 'Memory', 'value': 95},
          {'label': 'text value', 'value': '9'},
          {'label': 'Disk', 'value': 10, 'tone': 'bad'},
          {'label': 'Swap', 'value': 1},
          {'label': 'Fifth', 'value': 1},
        ],
      });
      final meters = w! as MetersWidget;
      expect(meters.unit, 'used');
      expect(meters.items.map((i) => i.label), [
        'Load',
        'Memory',
        'Disk',
        'Swap',
      ]);
      expect(meters.items[0].fraction, 0.125);
      expect(meters.items[1].shownTone, ModTone.bad);
      expect(meters.items[2].shownTone, ModTone.bad, reason: 'its own tone');
      expect(meters.items[3].shownTone, ModTone.ok);
    });

    test('a_wrong_shape_or_an_unknown_kind_is_skipped', () {
      for (final bad in <Object?>[
        null,
        'stat',
        {'type': 'stat'},
        {'type': 'stat', 'items': 'x'},
        {'type': 'stat', 'items': <Object?>[]},
        {
          'type': 'list',
          'items': [1, 2],
        },
        {
          'type': 'meters',
          'items': [
            {'label': 'x'},
          ],
        },
        {
          'type': 'spark',
          'items': ['a'],
        },
      ]) {
        expect(
          ModOutput.fromJson({'widget': bad}).widget,
          isNull,
          reason: '$bad',
        );
      }
    });
  });
}
