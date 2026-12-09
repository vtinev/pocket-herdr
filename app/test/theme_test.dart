import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/data/wire/chat_event.dart';
import 'package:pocket_herdr/ui/chat/widgets/message_view.dart';
import 'package:pocket_herdr/ui/chat/widgets/tool_row.dart';
import 'package:pocket_herdr/ui/theme/theme_controller.dart';
import 'package:pocket_herdr/ui/theme/themes.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';

import 'support/home_fakes.dart';

void main() {
  tearDown(() => Tk.use(Themes.dark));

  test('terminal_is_mono_and_square', () {
    Tk.use(Themes.terminal);
    expect(Tk.fontSans, Tk.fontMono);
    expect(Tk.radiusCard, lessThan(8));
    expect(Tk.terminal, isTrue);
    Tk.use(Themes.dark);
    expect(Tk.fontSans, isNot(Tk.fontMono));
    expect(Tk.terminal, isFalse);
  });

  test('attention_differs_from_accent_in_every_theme', () {
    for (final t in Themes.all) {
      expect(t.attention, isNot(t.accent), reason: t.id);
      expect(t.ansi, hasLength(16), reason: t.id);
    }
  });

  test('choice_survives_restart', () async {
    final prefs = MemoryPrefs();
    final c = ThemeController(prefs: prefs);
    await c.load();
    expect(c.palette.id, 'dark');
    await c.select('terminal');
    expect(Tk.background, Themes.terminal.background);
    final again = ThemeController(prefs: prefs);
    await again.load();
    expect(again.palette.id, 'terminal');
  });

  testWidgets('theme_switch_keeps_state', (tester) async {
    final c = ThemeController(prefs: MemoryPrefs());
    await c.load();
    await tester.pumpWidget(
      ThemedApp(
        controller: c,
        home: const Scaffold(body: TextField(key: Key('draft'))),
      ),
    );
    await tester.enterText(find.byKey(const Key('draft')), 'half a thought');
    await c.select('light');
    await tester.pumpAndSettle();
    expect(find.text('half a thought'), findsOneWidget);
    final bg = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(
      Theme.of(tester.element(find.byWidget(bg))).scaffoldBackgroundColor,
      Themes.light.background,
    );
  });

  testWidgets('terminal_draws_glyphs', (tester) async {
    Future<void> show() => tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        // Keyed by theme: a const subtree is otherwise not rebuilt (ThemedApp rebuilds
        // every element itself).
        home: Scaffold(
          key: ValueKey(Tk.palette.id),
          body: const Column(
            children: [
              MessageView(
                message: ChatMessage(id: 'u', role: Role.user, text: 'go'),
              ),
              ToolRow(
                tool: ChatTool(
                  id: 't',
                  name: 'Bash',
                  kind: ToolKind.bash,
                  title: 'ls',
                  status: ToolStatus.ok,
                  truncated: false,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    Tk.use(Themes.terminal);
    await show();
    expect(find.text('›'), findsOneWidget);
    expect(find.text('●'), findsOneWidget);
    Tk.use(Themes.dark);
    await show();
    expect(find.text('›'), findsNothing);
    expect(find.text('●'), findsNothing);
  });
}
