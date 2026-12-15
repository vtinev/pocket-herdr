import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/repositories/files_repository.dart';
import 'package:pocketdevdesk/data/wire/fs.dart';
import 'package:pocketdevdesk/ui/files/file_viewer.dart';
import 'package:pocketdevdesk/ui/files/save_sheet.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/files_fakes.dart';

class FakeTarget implements SaveTarget {
  FakeTarget(this.dir);
  final Directory dir;
  final saved = <(String, List<int>)>[];
  bool accept = true;

  @override
  Future<File> tempFile(String name) async => File('${dir.path}/$name');

  @override
  Future<bool> save(File file, String name) async {
    if (!accept) return false;
    saved.add((name, await file.readAsBytes()));
    return true;
  }
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('dl'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('a_download_takes_every_piece_in_order', () async {
    final files = FakeFiles()
      ..blobs['/w/a.bin'] = Uint8List.fromList(List.generate(10, (i) => i));
    final out = File('${tmp.path}/a.bin');
    final seen = <(int, int)>[];
    final done = await download(
      files,
      'm',
      '/w/a.bin',
      out,
      progress: (got, size) => seen.add((got, size)),
    );
    expect(done, isTrue);
    expect(out.readAsBytesSync(), List.generate(10, (i) => i));
    expect(files.chunkCalls, [0, 4, 8]);
    expect(seen.last, (10, 10));
  });

  test('cancelling_stops_asking_and_leaves_no_file', () async {
    final files = FakeFiles()..blobs['/w/a.bin'] = Uint8List(10);
    final out = File('${tmp.path}/a.bin');
    var cancel = false;
    final done = await download(
      files,
      'm',
      '/w/a.bin',
      out,
      progress: (_, _) => cancel = true,
      cancelled: () => cancel,
    );
    expect(done, isFalse);
    expect(files.chunkCalls, [0]);
    expect(out.existsSync(), isFalse);
  });

  testWidgets('any_file_can_be_saved_to_the_phone', (tester) async {
    final files = FakeFiles()
      ..files['/w/a.out'] = const FsFile(
        path: '/w/a.out',
        size: 6,
        binary: true,
        image: false,
        truncated: false,
      )
      ..blobs['/w/a.out'] = Uint8List.fromList([1, 2, 3, 4, 5, 6]);
    final target = FakeTarget(tmp);
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: FileViewer(
          files: files,
          machineId: 'm',
          machineName: 'WSL',
          path: '/w/a.out',
          saveTarget: target,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Real file writes run outside the fake clock; poll until the save happened.
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Save to phone'));
      for (var i = 0; i < 400 && target.saved.isEmpty; i++) {
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pumpAndSettle();
    expect(target.saved.single.$1, 'a.out');
    expect(target.saved.single.$2, [1, 2, 3, 4, 5, 6]);
    expect(find.text('Saved to the phone.'), findsOneWidget);
  });
}
