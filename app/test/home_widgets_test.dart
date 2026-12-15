import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/services/home_widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a_picture_saved_again_replaces_the_old_one', () async {
    // Names come from what a picture shows, not how it is drawn: after an update
    // that redraws (green rings turned white) the old file must not stay.
    final dir = await Directory.systemTemp.createTemp('widgets');
    addTearDown(() => dir.delete(recursive: true));
    final w = AndroidHomeWidgets(Directory('${dir.path}/widgets'));
    final path = await w.saveImage('r1', Uint8List.fromList([1, 2, 3]));
    expect(await w.saveImage('r1', Uint8List.fromList([4, 5])), path);
    expect(await File(path).readAsBytes(), [4, 5]);
    expect(Directory('${dir.path}/widgets').listSync(), hasLength(1));
  });

  test('cleaning_up_leaves_pictures_being_written', () async {
    final dir = await Directory.systemTemp.createTemp('widgets');
    addTearDown(() => dir.delete(recursive: true));
    final w = AndroidHomeWidgets(Directory('${dir.path}/widgets'));
    await w.saveImage('keep', Uint8List(1));
    await w.saveImage('old', Uint8List(1));
    File('${dir.path}/widgets/new.tmp').writeAsBytesSync([1]);
    await w.keepImages({'keep'});
    final left = Directory('${dir.path}/widgets')
        .listSync()
        .map((f) => f.uri.pathSegments.last)
        .toSet();
    expect(left, {'keep.png', 'new.tmp'});
  });
}
