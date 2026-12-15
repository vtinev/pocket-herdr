import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/data/wire/mods.dart';
import 'package:pocket_herdr/ui/mods/blocks.dart';
import 'package:pocket_herdr/ui/mods/home_strips.dart';
import 'package:pocket_herdr/ui/mods/mod_icon.dart';
import 'package:pocket_herdr/ui/mods/mod_page.dart';
import 'package:pocket_herdr/ui/mods/mods_controller.dart';
import 'package:pocket_herdr/ui/mods/mods_settings.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';

import 'support/home_fakes.dart';
import 'support/mods_fakes.dart';

Future<void> show(WidgetTester tester, Widget w) async {
  await tester.pumpWidget(MaterialApp(theme: PocketTheme.current(), home: w));
  await tester.pumpAndSettle();
}

final quotas = {
  'strip': {'text': 'Claude 7-Day 82% used', 'tone': 'warn'},
  'blocks': [
    {
      'type': 'card',
      'title': 'Claude Code',
      'children': [
        {'type': 'badge', 'text': 'Max', 'tone': 'ok'},
        {
          'type': 'meter',
          'label': '7-Day',
          'value': 82,
          'max': 100,
          'note': 'Heading for 95% by reset',
        },
        {'type': 'stat', 'label': 'Credits', 'value': r'$12'},
        {'type': 'hologram', 'text': 'from the future'},
        {'type': 'button', 'label': 'Refresh', 'arg': 'refresh'},
      ],
    },
    {'type': 'text', 'text': 'Codex: signed out', 'tone': 'bad'},
  ],
};

void main() {
  testWidgets('blocks_render_and_unknown_ones_are_skipped', (tester) async {
    final out = ModOutput.fromJson(quotas);
    await show(
      tester,
      Scaffold(
        body: ModBlocks(blocks: out.blocks, onArg: (_) {}),
      ),
    );
    for (final t in [
      'Claude Code',
      'Max',
      '7-Day',
      '82%',
      'Heading for 95% by reset',
      'Credits',
      r'$12',
      'Codex: signed out',
    ]) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(find.text('from the future'), findsNothing);
    expect(out.strip?.text, 'Claude 7-Day 82% used');
  });

  testWidgets('a_card_shows_its_logo_and_a_meter_says_what_its_value_is', (
    tester,
  ) async {
    await show(
      tester,
      Scaffold(
        body: ModBlocks(
          blocks: const [
            {
              'type': 'card',
              'title': 'Claude Code',
              'logo': 'claude',
              'children': [
                {
                  'type': 'meter',
                  'label': '5-Hour',
                  'value': 7,
                  'suffix': 'used',
                },
              ],
            },
            {'type': 'card', 'title': 'Other', 'logo': 'nope', 'children': []},
          ],
          onArg: (_) {},
        ),
      ),
    );
    expect(find.text('7% used'), findsOneWidget);
    expect(
      find.byType(SvgPicture),
      findsOneWidget,
      reason: 'unknown logos show none',
    );
  });

  testWidgets('a_button_runs_collect_with_its_arg', (tester) async {
    final mods = FakeMods()..outputs['plan-quotas'] = quotas;
    await show(
      tester,
      ModPage(
        mods: mods,
        machineId: 'm1',
        machineName: 'WSL',
        mod: modInfo('plan-quotas'),
      ),
    );
    expect(mods.runs, [('m1', 'plan-quotas', null)]);
    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();
    expect(mods.runs.last, ('m1', 'plan-quotas', 'refresh'));
  });

  testWidgets('a_mod_error_stays_in_its_space', (tester) async {
    final mods = FakeMods()
      ..error = const ModException(
        ModErrorKind.timeout,
        'took longer than 30 s',
      );
    await show(
      tester,
      ModPage(
        mods: mods,
        machineId: 'm1',
        machineName: 'WSL',
        mod: modInfo('plan-quotas'),
      ),
    );
    expect(find.textContaining('took too long'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    mods
      ..error = null
      ..outputs['plan-quotas'] = quotas;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Claude Code'), findsOneWidget);
  });

  test('a_disabled_mod_never_runs', () async {
    final mods = FakeMods()
      ..mods['m1'] = [modInfo('plan-quotas')]
      ..outputs['plan-quotas'] = quotas;
    var now = DateTime(2026, 12, 9, 12);
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
      clock: () => now,
    );
    await c.load();
    await c.refreshStrips();
    expect(mods.runs, isEmpty);
    expect(c.strips, isEmpty);

    await c.setEnabled('m1', 'plan-quotas', true);
    await c.refreshStrips();
    expect(mods.runs, hasLength(1));
    expect(c.strips.single.strip.text, 'Claude 7-Day 82% used');

    // At most every five minutes, unless asked for.
    await c.refreshStrips();
    expect(mods.runs, hasLength(1));
    now = now.add(const Duration(minutes: 6));
    await c.refreshStrips();
    expect(mods.runs, hasLength(2));
  });

  test('enabled_mods_are_remembered_per_machine', () async {
    final prefs = MemoryPrefs();
    final c = ModsController(
      backend: FakeMods(),
      prefs: prefs,
      machines: () => const [],
    );
    await c.load();
    await c.setEnabled('m1', 'plan-quotas', true);
    final again = ModsController(
      backend: FakeMods(),
      prefs: prefs,
      machines: () => const [],
    );
    await again.load();
    expect(again.isEnabled('m1', 'plan-quotas'), isTrue);
    expect(again.isEnabled('m2', 'plan-quotas'), isFalse);
  });

  testWidgets('settings_list_mods_per_machine_with_switches', (tester) async {
    final mods = FakeMods()
      ..mods['m1'] = [
        modInfo('plan-quotas'),
        modInfo('broken', error: 'mod.json: expected value at line 1'),
      ];
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await show(tester, ModsSettings(controller: c));
    expect(find.text('WSL'), findsOneWidget);
    expect(find.text('Plan Quotas'), findsOneWidget);
    expect(find.textContaining('expected value'), findsOneWidget);
    await tester.tap(find.byKey(const Key('mod-m1-plan-quotas')));
    await tester.pumpAndSettle();
    expect(c.isEnabled('m1', 'plan-quotas'), isTrue);
    expect(mods.runs, isEmpty, reason: 'turning it on runs nothing by itself');
  });

  testWidgets('a_home_strip_opens_its_mod', (tester) async {
    final mods = FakeMods()
      ..mods['m1'] = [modInfo('plan-quotas')]
      ..outputs['plan-quotas'] = quotas;
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await c.setEnabled('m1', 'plan-quotas', true);
    await c.refreshStrips();
    await show(tester, Scaffold(body: HomeStrips(controller: c)));
    expect(find.text('Claude 7-Day 82% used'), findsOneWidget);
    await tester.tap(find.text('Claude 7-Day 82% used'));
    await tester.pumpAndSettle();
    expect(find.text('Claude Code'), findsOneWidget, reason: 'its page');
  });

  testWidgets('a_mod_shows_its_icon_and_the_puzzle_otherwise', (tester) async {
    expect(modIcon('gauge'), Icons.speed_rounded);
    expect(modIcon('no-such-icon'), Icons.extension_outlined);
    expect(modIcon(null), Icons.extension_outlined);

    final mods = FakeMods()
      ..mods['m1'] = [modInfo('plan-quotas', icon: 'gauge'), modInfo('plain')]
      ..outputs['plan-quotas'] = quotas;
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await show(tester, ModsSettings(controller: c));
    expect(find.byIcon(Icons.speed_rounded), findsOneWidget);
    expect(find.byIcon(Icons.extension_outlined), findsOneWidget);

    await c.setEnabled('m1', 'plan-quotas', true);
    await c.refreshStrips();
    await show(tester, Scaffold(body: HomeStrips(controller: c)));
    expect(find.byIcon(Icons.speed_rounded), findsOneWidget);
  });

  testWidgets('a_fine_home_strip_stays_quiet', (tester) async {
    final mods = FakeMods()
      ..mods['m1'] = [modInfo('plan-quotas')]
      ..outputs['plan-quotas'] = {
        ...quotas,
        'strip': {'text': 'Claude 7-Day 20% used', 'tone': 'ok'},
      };
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await c.setEnabled('m1', 'plan-quotas', true);
    await c.refreshStrips();
    await show(tester, Scaffold(body: HomeStrips(controller: c)));
    final t = tester.widget<Text>(find.text('Claude 7-Day 20% used'));
    expect(
      t.style!.color,
      Tk.textSoft,
      reason: 'only what needs the person is loud',
    );
  });

  test('a_replaced_mod_starts_off', () async {
    final mods = FakeMods()
      ..mods['m1'] = [modInfo('disk', digest: 'd1')]
      ..outputs['disk'] = quotas;
    final prefs = MemoryPrefs();
    final c = ModsController(
      backend: mods,
      prefs: prefs,
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await c.setEnabled('m1', 'disk', true, digest: 'd1');
    expect(c.isEnabled('m1', 'disk', digest: 'd1'), isTrue);
    expect(
      c.isEnabled('m1', 'disk'),
      isFalse,
      reason: 'the name alone is not it',
    );
    await c.refreshStrips(force: true);
    expect(mods.runs, hasLength(1));

    // The machine now has another version of it: nothing of it runs.
    mods.mods['m1'] = [modInfo('disk', digest: 'd2')];
    await c.refreshStrips(force: true);
    expect(mods.runs, hasLength(1));
    expect(c.strips, isEmpty);
    expect(c.isEnabled('m1', 'disk', digest: 'd2'), isFalse);

    // Turned on again, only the new one is kept, also after a restart.
    await c.setEnabled('m1', 'disk', true, digest: 'd2');
    final again = ModsController(
      backend: mods,
      prefs: prefs,
      machines: () => const [('m1', 'WSL')],
    );
    await again.load();
    expect(again.isEnabled('m1', 'disk', digest: 'd2'), isTrue);
    expect(again.isEnabled('m1', 'disk', digest: 'd1'), isFalse);
  });

  test('switching_a_mod_off_stops_its_strip_and_widget_at_once', () async {
    final mods = FakeMods()
      ..mods['m1'] = [
        modInfo('plan-quotas', places: const ['page', 'home_strip', 'widget']),
      ]
      ..outputs['plan-quotas'] = {
        ...quotas,
        'widget': {
          'type': 'rings',
          'items': [
            {'label': 'Claude', 'value': 42, 'max': 100},
          ],
        },
      };
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await c.setEnabled('m1', 'plan-quotas', true);
    await c.refreshStrips(force: true);
    expect(c.strips, hasLength(1));
    expect(c.widgets, hasLength(1));
    await c.setEnabled('m1', 'plan-quotas', false);
    expect(c.strips, isEmpty);
    expect(c.widgets, isEmpty);
    await c.refreshStrips(force: true);
    expect(mods.runs, hasLength(1), reason: 'nothing runs once it is off');
  });

  testWidgets('the_settings_switch_is_kept_per_digest', (tester) async {
    final mods = FakeMods()..mods['m1'] = [modInfo('disk', digest: 'd1')];
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await show(tester, ModsSettings(controller: c));
    await tester.tap(find.byKey(const Key('mod-m1-disk')));
    await tester.pumpAndSettle();
    expect(c.isEnabled('m1', 'disk', digest: 'd1'), isTrue);
    expect(c.isEnabled('m1', 'disk'), isFalse);
  });
}
