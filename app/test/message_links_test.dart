import 'package:flutter_test/flutter_test.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/ui/chat/widgets/markdown_style.dart';

Widget host(String md, void Function(String) onLink) => MaterialApp(
  home: Scaffold(
    body: MarkdownBlock(
      data: md,
      config: chatMarkdownConfig(onLink: onLink),
      selectable: false,
    ),
  ),
);

void main() {
  testWidgets('a_markdown_link_can_be_tapped', (tester) async {
    String? tapped;
    await tester.pumpWidget(
      host('[the docs](https://example.com/a)', (u) => tapped = u),
    );
    await tester.tapAt(
      tester.getTopLeft(find.byType(RichText).first) + const Offset(30, 10),
    );
    expect(tapped, 'https://example.com/a');
  });

  testWidgets('a_bare_url_can_be_tapped', (tester) async {
    String? tapped;
    await tester.pumpWidget(host('https://example.com/x', (u) => tapped = u));
    await tester.tapAt(
      tester.getTopLeft(find.byType(RichText).first) + const Offset(30, 10),
    );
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
}
