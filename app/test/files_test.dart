import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/wire/fs.dart';
import 'package:pocketdevdesk/ui/files/file_viewer.dart';
import 'package:pocketdevdesk/ui/files/files_screen.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/files_fakes.dart';

FsEntry dir(String n) =>
    FsEntry(name: n, kind: FsKind.dir, size: null, hidden: n.startsWith('.'));
FsEntry file(String n, int size) =>
    FsEntry(name: n, kind: FsKind.file, size: size, hidden: n.startsWith('.'));

Future<void> show(WidgetTester tester, Widget w) async {
  await tester.pumpWidget(MaterialApp(theme: PocketTheme.current(), home: w));
  await tester.pumpAndSettle();
}

void main() {
  late FakeFiles files;
  setUp(() => files = FakeFiles());

  testWidgets('a_folder_lists_and_opens_what_is_in_it', (tester) async {
    files.dirs['/w'] = [dir('src'), file('notes.md', 2048)];
    files.dirs['/w/src'] = [file('main.rs', 10)];
    files.files['/w/notes.md'] = textFile('/w/notes.md', '# Title\n\nbody');
    await show(
      tester,
      FilesScreen(files: files, machineId: 'm', machineName: 'WSL', path: '/w'),
    );
    expect(find.text('src'), findsOneWidget);
    expect(find.text('2.0 KB'), findsOneWidget);
    await tester.tap(find.text('src'));
    await tester.pumpAndSettle();
    expect(find.text('main.rs'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('notes.md'));
    await tester.pumpAndSettle();
    expect(find.text('Title'), findsOneWidget, reason: 'Markdown is rendered');
  });

  testWidgets('back_from_a_file_or_a_pull_shows_the_folder_as_it_is_now', (
    tester,
  ) async {
    files.dirs['/w'] = [file('notes.md', 336)];
    files.files['/w/notes.md'] = textFile('/w/notes.md', 'body');
    await show(
      tester,
      FilesScreen(files: files, machineId: 'm', machineName: 'WSL', path: '/w'),
    );
    await tester.tap(find.text('notes.md'));
    await tester.pumpAndSettle();
    files.dirs['/w'] = [file('a.txt', 6), file('notes.md', 85)];
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.text('85 B'), findsOneWidget);

    files.dirs['/w'] = [
      file('a.txt', 6),
      file('b.rs', 13),
      file('notes.md', 85),
    ];
    await tester.fling(find.text('a.txt'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(find.text('b.rs'), findsOneWidget);
  });

  testWidgets('use_this_folder_waits_for_the_real_path', (tester) async {
    files
      ..resolved['~/x'] = '/home/me/x'
      ..dirs['/home/me/x'] = [dir('src')]
      ..listGate = Completer<void>();
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: FilesScreen(
          files: files,
          machineId: 'm',
          machineName: 'WSL',
          path: '~/x',
          onPick: (p) => picked = p,
        ),
      ),
    );
    await tester.pump();
    final button = find.byKey(const Key('use-folder'));
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    files.listGate!.complete();
    await tester.pumpAndSettle();
    await tester.tap(button);
    expect(picked, '/home/me/x');
  });

  testWidgets('the_folder_above_opens_from_the_title', (tester) async {
    // Picking starts at home; a folder outside it (/tmp) is reached by going up.
    files
      ..resolved['~'] = '/home/me'
      ..dirs['/home/me'] = [dir('x')]
      ..dirs['/home'] = [dir('me')]
      ..dirs['/'] = [dir('home'), dir('tmp')]
      ..dirs['/tmp'] = [dir('scratch')];
    String? picked;
    await show(
      tester,
      FilesScreen(
        files: files,
        machineId: 'm',
        machineName: 'WSL',
        path: '~',
        onPick: (p) => picked = p,
      ),
    );
    await tester.tap(find.text('WSL · /home'));
    await tester.pumpAndSettle();
    expect(find.text('me'), findsOneWidget);
    await tester.tap(find.text('WSL · /'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('tmp'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('use-folder')));
    expect(picked, '/tmp');
  });

  testWidgets('code_shows_with_line_numbers', (tester) async {
    files.files['/w/a.rs'] = textFile('/w/a.rs', 'fn main() {}\n// two');
    await show(
      tester,
      FileViewer(
        files: files,
        machineId: 'm',
        machineName: 'WSL',
        path: '/w/a.rs',
      ),
    );
    expect(find.textContaining('fn main() {}'), findsOneWidget);
    expect(find.text('1\n2'), findsOneWidget);
  });

  testWidgets('a_missing_path_says_so', (tester) async {
    await show(
      tester,
      FileViewer(
        files: files,
        machineId: 'm',
        machineName: 'WSL',
        path: '/w/x',
      ),
    );
    expect(find.textContaining('Not found on WSL'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('binary_files_are_not_shown_as_text', (tester) async {
    files.files['/w/a.out'] = const FsFile(
      path: '/w/a.out',
      size: 3200000,
      binary: true,
      image: false,
      truncated: true,
    );
    await show(
      tester,
      FileViewer(
        files: files,
        machineId: 'm',
        machineName: 'WSL',
        path: '/w/a.out',
      ),
    );
    expect(find.textContaining('Binary file, 3.2 MB'), findsOneWidget);
  });

  testWidgets('big_files_are_cut_with_a_note', (tester) async {
    files.files['/w/big.log'] = textFile('/w/big.log', 'x', truncated: true);
    await show(
      tester,
      FileViewer(
        files: files,
        machineId: 'm',
        machineName: 'WSL',
        path: '/w/big.log',
      ),
    );
    expect(find.textContaining('first 2 MB'), findsOneWidget);
  });

  testWidgets('a_folder_path_opens_the_folder', (tester) async {
    files.dirs['/w'] = [file('a', 1)];
    await show(
      tester,
      FileViewer(files: files, machineId: 'm', machineName: 'WSL', path: '/w'),
    );
    expect(find.byType(FilesScreen), findsOneWidget);
    expect(find.text('a'), findsOneWidget);
  });

  testWidgets('pictures_show_as_pictures', (tester) async {
    // A 1x1 transparent PNG.
    const png =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';
    files.files['/w/a.png'] = FsFile(
      path: '/w/a.png',
      size: 68,
      binary: true,
      image: true,
      truncated: false,
      bytes: base64Decode(png),
    );
    await show(
      tester,
      FileViewer(
        files: files,
        machineId: 'm',
        machineName: 'WSL',
        path: '/w/a.png',
      ),
    );
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('a_long_folder_filters_as_you_type', (tester) async {
    files.dirs['/w'] = [dir('src'), file('notes.md', 1), file('Makefile', 1)];
    await show(
      tester,
      FilesScreen(files: files, machineId: 'm', machineName: 'WSL', path: '/w'),
    );
    await tester.enterText(find.byKey(const Key('go-or-filter')), 'MA');
    await tester.pump();
    expect(find.text('Makefile'), findsOneWidget);
    expect(find.text('src'), findsNothing);
    expect(find.text('notes.md'), findsNothing);
  });

  testWidgets('a_typed_path_opens_that_folder', (tester) async {
    files.dirs['/w'] = [dir('src')];
    files.dirs['/etc/nginx'] = [file('nginx.conf', 10)];
    await show(
      tester,
      FilesScreen(files: files, machineId: 'm', machineName: 'WSL', path: '/w'),
    );
    await tester.enterText(find.byKey(const Key('go-or-filter')), '/etc/nginx');
    await tester.pump();
    expect(find.text('src'), findsOneWidget, reason: 'a path does not filter');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(find.text('nginx.conf'), findsOneWidget);
  });

  testWidgets('a_mistyped_path_stays_in_the_folder_with_its_text', (
    tester,
  ) async {
    files.dirs['/w'] = [dir('src')];
    files.dirs['/etc/nginx'] = [file('nginx.conf', 10)];
    await show(
      tester,
      FilesScreen(files: files, machineId: 'm', machineName: 'WSL', path: '/w'),
    );
    await tester.enterText(find.byKey(const Key('go-or-filter')), '/etc/ngnix');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(
      find.byType(FilesScreen, skipOffstage: false),
      findsOneWidget,
      reason: 'no screen is opened for a path that does not list',
    );
    expect(
      find.text('src'),
      findsOneWidget,
      reason: 'the last good folder stays',
    );
    expect(
      find.text('/etc/ngnix'),
      findsOneWidget,
      reason: 'the text stays editable',
    );
    expect(find.text('Not found on WSL.'), findsOneWidget);
    expect(find.byKey(const Key('go-retry')), findsOneWidget);

    // Fixing the text clears the error; Go then opens the folder.
    await tester.enterText(find.byKey(const Key('go-or-filter')), '/etc/nginx');
    await tester.pump();
    expect(find.byKey(const Key('go-error')), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(find.text('nginx.conf'), findsOneWidget);
  });

  testWidgets('try_again_opens_the_path_once_it_lists', (tester) async {
    files.dirs['/w'] = [dir('src')];
    await show(
      tester,
      FilesScreen(files: files, machineId: 'm', machineName: 'WSL', path: '/w'),
    );
    await tester.enterText(find.byKey(const Key('go-or-filter')), '/mnt/usb');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(find.text('Not found on WSL.'), findsOneWidget);
    files.dirs['/mnt/usb'] = [file('photo.jpg', 10)];
    await tester.tap(find.byKey(const Key('go-retry')));
    await tester.pumpAndSettle();
    expect(find.text('photo.jpg'), findsOneWidget);
  });

  testWidgets('a_second_go_while_checking_opens_one_screen', (tester) async {
    files.dirs['/w'] = [dir('src')];
    files.dirs['/etc/nginx'] = [file('nginx.conf', 10)];
    await show(
      tester,
      FilesScreen(files: files, machineId: 'm', machineName: 'WSL', path: '/w'),
    );
    files.listGate = Completer<void>();
    await tester.enterText(find.byKey(const Key('go-or-filter')), '/etc/nginx');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();
    files.listGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(FilesScreen, skipOffstage: false), findsNWidgets(2));
    expect(find.text('nginx.conf'), findsOneWidget);
  });
}
