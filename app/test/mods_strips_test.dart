import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/repositories/mods_repository.dart';
import 'package:pocketdevdesk/data/wire/mods.dart';
import 'package:pocketdevdesk/ui/mods/blocks.dart';
import 'package:pocketdevdesk/ui/mods/mods_controller.dart';

import 'support/home_fakes.dart';
import 'support/mods_fakes.dart';

/// Each mod answers when its gate opens; [started] says which have been asked.
class _GatedMods implements ModsBackend {
  final gates = <String, Completer<void>>{};
  final started = <String>[];
  final mods = <String, List<ModInfo>>{};

  @override
  Future<List<ModInfo>> list(String machineId) async => mods[machineId] ?? [];

  @override
  Future<ModOutput> run(
    String machineId,
    String name, {
    String? arg,
    Map<String, String> options = const {},
  }) async {
    started.add('$machineId/$name');
    await gates.putIfAbsent('$machineId/$name', Completer.new).future;
    return ModOutput.fromJson({
      'strip': {'text': name},
    });
  }
}

void main() {
  test('a machine that connects later is still read at once', () async {
    final mods = FakeMods()
      ..mods['m1'] = [modInfo('a')]
      ..mods['m2'] = [modInfo('b')]
      ..outputs['a'] = {
        'strip': {'text': 'A'},
      }
      ..outputs['b'] = {
        'strip': {'text': 'B'},
      };
    var now = DateTime(2026, 12, 9, 12);
    var machines = const [('m1', 'One')];
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => machines,
      clock: () => now,
    );
    await c.load();
    await c.setEnabled('m1', 'a', true);
    await c.setEnabled('m2', 'b', true);
    await c.refreshStrips();
    expect(mods.runs.map((r) => r.$2), ['a']);

    now = now.add(const Duration(minutes: 1));
    machines = const [('m1', 'One'), ('m2', 'Two')];
    await c.refreshStrips();
    expect(mods.runs.map((r) => r.$2), ['a', 'b'], reason: 'm1 is not re-run');
    expect(c.strips.map((s) => s.strip.text), ['A', 'B']);
  });

  test('a slow mod does not hold the others, and the order stays', () async {
    final mods = _GatedMods()..mods['m1'] = [modInfo('slow'), modInfo('fast')];
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'One')],
    );
    await c.load();
    await c.setEnabled('m1', 'slow', true);
    await c.setEnabled('m1', 'fast', true);
    final done = c.refreshStrips();
    // Both are asked before either answers.
    while (mods.started.length < 2) {
      await Future<void>.delayed(Duration.zero);
    }
    mods.gates['m1/fast']!.complete();
    mods.gates['m1/slow']!.complete();
    await done;
    expect(c.strips.map((s) => s.strip.text), ['slow', 'fast']);
  });

  test('a mod with a wrongly typed field still gives its output', () {
    final out = ModOutput.fromJson({
      'widget': {
        'type': 'rings',
        'items': [
          {'label': 'A', 'value': 40, 'max': '100', 'logo': 3},
        ],
      },
      'blocks': [
        {'type': 'meter', 'label': 'M', 'value': '5', 'max': '100'},
        {
          'type': 'meters',
          'items': [
            {'label': 'A', 'value': 1, 'max': '9'},
          ],
        },
      ],
    });
    expect((out.widget! as RingsWidget).rings.single.max, 100);
  });

  testWidgets('a meter block with a text max still draws', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ModBlocks(
          blocks: const [
            {'type': 'meter', 'label': 'M', 'value': '5', 'max': '100'},
          ],
          onArg: (_) {},
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('M'), findsOneWidget);
  });
}
