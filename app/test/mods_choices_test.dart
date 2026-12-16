import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/wire/mods.dart';
import 'package:pocketdevdesk/ui/mods/mods_controller.dart';
import 'package:pocketdevdesk/ui/mods/mods_settings.dart';
import 'package:pocketdevdesk/ui/shell/tabs.dart';

import 'mods_test.dart' show quotas;
import 'support/home_fakes.dart';
import 'support/mods_fakes.dart';

ModInfo withOptions() => ModInfo.fromJson({
  'name': 'disk',
  'title': 'Disk',
  'version': '1.0.0',
  'places': ['page', 'home_strip', 'tab'],
  'options': [
    {
      'key': 'compact',
      'label': 'Compact',
      'type': 'switch',
      'default': 'false',
    },
    {
      'key': 'unit',
      'label': 'Unit',
      'type': 'choice',
      'choices': ['mb', 'gb'],
      'default': 'mb',
    },
    {'key': 'bad', 'label': 'No type'},
  ],
});

void main() {
  test('options_parse_and_a_malformed_one_is_skipped', () {
    final m = withOptions();
    expect(m.hasTab, isTrue);
    expect([for (final o in m.options) o.key], ['compact', 'unit']);
    expect(m.options[1].choices, ['mb', 'gb']);
  });

  test('a_home_line_can_be_turned_off_and_options_reach_every_run', () async {
    final prefs = MemoryPrefs();
    final mods = FakeMods()
      ..mods['m1'] = [withOptions()]
      ..outputs['disk'] = quotas;
    final c = ModsController(
      backend: mods,
      prefs: prefs,
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await c.setEnabled('m1', 'disk', true);
    await c.setOption('m1', 'disk', 'unit', 'gb');
    await c.refreshStrips(force: true);
    expect(c.strips, hasLength(1));
    expect(mods.runOptions.last, {'unit': 'gb'});

    await c.setShowsStrip('m1', 'disk', false);
    expect(c.strips, isEmpty);
    final runs = mods.runs.length;
    await c.refreshStrips(force: true);
    // Nothing else wants it: no home line, no widget, so it does not run at all.
    expect(mods.runs, hasLength(runs));
    expect(c.strips, isEmpty);

    // Kept across restarts.
    final again = ModsController(
      backend: mods,
      prefs: prefs,
      machines: () => const [('m1', 'WSL')],
    );
    await again.load();
    expect(again.showsStrip('m1', 'disk'), isFalse);
    expect(again.options('m1', 'disk'), {'unit': 'gb'});
  });

  test('one_bottom_bar_button_and_it_goes_when_its_mod_is_off', () async {
    final prefs = MemoryPrefs();
    final c = ModsController(
      backend: FakeMods(),
      prefs: prefs,
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await c.setEnabled('m1', 'disk', true);
    await c.setTab('m1', withOptions(), true);
    await c.setTab('m1', modInfo('other', places: ['page', 'tab']), true);
    expect(c.tab?.name, 'other');
    expect(c.hasTab('m1', 'disk'), isFalse);

    final again = ModsController(
      backend: FakeMods(),
      prefs: prefs,
      machines: () => const [],
    );
    await again.load();
    expect(again.tab?.name, 'other');

    await c.setEnabled('m1', 'other', false);
    expect(c.tab, isNull);
  });

  testWidgets('settings_show_where_an_on_mod_appears_and_its_options', (
    tester,
  ) async {
    final mods = FakeMods()..mods['m1'] = [withOptions()];
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await tester.pumpWidget(MaterialApp(home: ModsSettings(controller: c)));
    await tester.pumpAndSettle();
    // Off: nothing to set.
    expect(find.byKey(const Key('mod-strip-m1-disk')), findsNothing);

    await tester.tap(find.byKey(const Key('mod-m1-disk')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mod-tab-m1-disk')));
    await tester.tap(find.byKey(const Key('mod-opt-m1-disk-compact')));
    await tester.pumpAndSettle();
    expect(c.hasTab('m1', 'disk'), isTrue);
    expect(c.options('m1', 'disk'), {'compact': 'true'});
    expect(find.byKey(const Key('mod-opt-m1-disk-unit')), findsOneWidget);
    expect(find.byKey(const Key('mod-opt-m1-disk-bad')), findsNothing);
  });

  testWidgets('the_bottom_bar_button_opens_without_changing_the_tab', (
    tester,
  ) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Tabs(
          agents: const Text('agents page'),
          projects: const SizedBox(),
          machines: const SizedBox(),
          settings: const SizedBox(),
          extra: (icon: Icons.bolt, label: 'Disk', onTap: () => opened++),
        ),
      ),
    );
    await tester.tap(find.text('Disk'));
    await tester.pump();
    expect(opened, 1);
    expect(find.text('agents page'), findsOneWidget);
  });
}
