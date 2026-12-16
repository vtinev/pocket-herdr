import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/ui/chat/widgets/markdown_style.dart';

Widget host(String md, void Function(String) onLink) => MaterialApp(
  home: Scaffold(body: ChatMarkdown(md, onLink: onLink)),
);

void main() {
  testWidgets('a_markdown_link_can_be_tapped', (tester) async {
    String? tapped;
    await tester.pumpWidget(
      host('[the docs](https://example.com/a)', (u) => tapped = u),
    );
    await tester.tap(find.text('the docs'));
    expect(tapped, 'https://example.com/a');
  });

  testWidgets('a_bare_url_can_be_tapped', (tester) async {
    String? tapped;
    await tester.pumpWidget(host('https://example.com/x', (u) => tapped = u));
    await tester.tap(find.text('https://example.com/x'));
    expect(tapped, 'https://example.com/x');
  });

  testWidgets('headings_stay_phone_sized', (tester) async {
    await tester.pumpWidget(host('# Big\n\ntext', (_) {}));
    final sizes = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((r) => r.text.style?.fontSize ?? 0);
    expect(sizes.every((s) => s <= 20), isTrue);
  });

  test('only_web_and_mail_links_are_launched', () async {
    // Any other scheme must return without touching the platform (no plugin in tests).
    for (final bad in [
      'file:///etc/passwd',
      'javascript:alert(1)',
      'intent://x#Intent;end',
      'tel:1',
      '',
    ]) {
      await openLink(bad);
    }
  });

  testWidgets('list_items_are_as_big_as_paragraphs_at_large_text', (
    tester,
  ) async {
    // Large system text once doubled the size of list items (WidgetSpan scaling).
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: Scaffold(body: ChatMarkdown('para\n\n- item')),
        ),
      ),
    );
    // On screen, after any scaling transform (getSize would miss it).
    double rendered(String text) =>
        tester.getRect(find.text(text, findRichText: true)).height;
    expect(rendered('item'), closeTo(rendered('para'), 1));
  });

  testWidgets('a_wide_table_scrolls_sideways_and_wraps_long_cells', (
    tester,
  ) async {
    const md =
        '| Repo | Task | Checks run |\n|---|---|---|\n'
        '| dropkeep | slugify() and nine tests for it | ruff format and pytest pass after the change |\n';
    await tester.pumpWidget(host(md, (_) {}));
    expect(tester.takeException(), isNull);
    final scroll = find.ancestor(
      of: find.byType(Table),
      matching: find.byType(SingleChildScrollView),
    );
    expect(scroll, findsOneWidget);
    expect(
      tester.widget<SingleChildScrollView>(scroll).scrollDirection,
      Axis.horizontal,
    );
    await tester.drag(scroll, const Offset(-400, 0));
    await tester.pump();
    expect(find.textContaining('ruff format'), findsOneWidget);
  });
}
