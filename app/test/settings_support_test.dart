import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/ui/mods/mods_controller.dart';
import 'package:pocketdevdesk/ui/settings/settings_screen.dart';
import 'package:pocketdevdesk/ui/theme/theme_controller.dart';

import 'support/home_fakes.dart';
import 'support/mods_fakes.dart';

void main() {
  testWidgets('support_opens_the_repo_issues_and_revolut', (tester) async {
    final prefs = MemoryPrefs();
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          theme: ThemeController(prefs: prefs),
          mods: ModsController(
            backend: FakeMods(),
            prefs: prefs,
            machines: () => const [],
          ),
          open: (url) async => opened.add(url),
        ),
      ),
    );
    for (final k in ['settings-donate', 'settings-github', 'settings-issue']) {
      await tester.scrollUntilVisible(
        find.byKey(Key(k)),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.byKey(Key(k)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(k)));
      await tester.pump();
    }
    expect(opened, [
      'https://revolut.me/vasiltinev',
      'https://github.com/vtinev/pocketdevdesk',
      'https://github.com/vtinev/pocketdevdesk/issues/new/choose',
    ]);
  });
}
