import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/wire/fs.dart';
import 'package:pocketdevdesk/ui/files/file_viewer.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/files_fakes.dart';

Future<void> open(WidgetTester tester, FakeFiles files, String path) async {
  // A page under another, so leaving can be tried.
  await tester.pumpWidget(
    MaterialApp(
      theme: PocketTheme.current(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => FileViewer(
                  files: files,
                  machineId: 'm',
                  machineName: 'WSL',
                  path: path,
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  late FakeFiles files;
  setUp(() => files = FakeFiles());

  testWidgets('a_note_opens_formatted_and_saves_an_edit', (tester) async {
    files.files['/w/notes.md'] = textFile('/w/notes.md', '# Plan\n\nold line');
    await open(tester, files, '/w/notes.md');
    expect(find.text('Plan'), findsOneWidget, reason: 'formatted');
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Save'), findsNothing);

    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '# Plan\n\nnew line');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(files.writes.single.$2, '# Plan\n\nnew line');
    expect(files.writes.single.$3, const FsVersion(16, 1));
    expect(find.byType(TextField), findsNothing, reason: 'back to the preview');
    expect(find.text('new line'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
  });

  testWidgets('a_file_an_agent_changed_meanwhile_is_not_overwritten_silently', (
    tester,
  ) async {
    files.files['/w/a.txt'] = textFile('/w/a.txt', 'v1');
    await open(tester, files, '/w/a.txt');
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'mine');
    await tester.pump();
    // The agent writes it meanwhile.
    files.files['/w/a.txt'] = textFile('/w/a.txt', 'v2 agent', mtime: 7);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Changed on the machine'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('mine'), findsOneWidget, reason: 'the edit stays');
    expect(files.files['/w/a.txt']!.text, 'v2 agent');

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Overwrite'));
    await tester.pumpAndSettle();
    expect(files.files['/w/a.txt']!.text, 'mine');
    expect(files.writes.last.$3, const FsVersion(8, 7));
  });

  testWidgets('a_failed_save_keeps_the_text_and_says_why', (tester) async {
    files.files['/w/a.txt'] = textFile('/w/a.txt', 'v1');
    await open(tester, files, '/w/a.txt');
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'mine');
    await tester.pump();
    files.writeError = const FsException(
      FsErrorKind.offline,
      'This machine is not reachable.',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not saved: This machine'), findsOneWidget);
    expect(find.text('mine'), findsOneWidget);
  });

  testWidgets('leaving_with_an_unsaved_edit_asks_first', (tester) async {
    files.files['/w/a.md'] = textFile('/w/a.md', 'v1');
    await open(tester, files, '/w/a.md');
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'mine');
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Discard your edit?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('mine'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
    expect(files.writes, isEmpty);
  });

  testWidgets('only_whole_notes_and_text_files_can_be_edited', (tester) async {
    files.files['/w/main.rs'] = textFile('/w/main.rs', 'fn main() {}');
    files.files['/w/big.txt'] = textFile('/w/big.txt', 'x', truncated: true);
    files.files['/w/old.md'] = textFile('/w/old.md', 'x', mtime: null);
    for (final p in ['/w/main.rs', '/w/big.txt', '/w/old.md']) {
      await open(tester, files, p);
      expect(find.byTooltip('Edit'), findsNothing, reason: p);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });
}
