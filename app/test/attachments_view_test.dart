import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/ui/chat/widgets/attachments_view.dart';
import 'package:pocketdevdesk/ui/chat/widgets/markdown_style.dart';
import 'package:pocketdevdesk/ui/chat/widgets/message_view.dart';

const photo = '/home/u/.local/state/herdr-core/default/files/t7q/scaled_1.jpg';

Widget host(
  Widget child, {
  Future<Uint8List> Function(String)? bytes,
  void Function(String)? open,
}) => MaterialApp(
  home: Scaffold(
    body: PathLinks(open: open ?? (_) {}, bytes: bytes, child: child),
  ),
);

void main() {
  group('splitAttachments', () {
    test('paths at the end are attachments', () {
      final r = splitAttachments('did not work $photo');
      expect(r.words, 'did not work');
      expect(r.paths, [photo]);
    });

    test('a path inside a sentence stays in its words', () {
      final r = splitAttachments('look at /etc/app.conf first');
      expect(r.words, 'look at /etc/app.conf first');
      expect(r.paths, isEmpty);
    });

    test('only attachments, over lines', () {
      final r = splitAttachments('/a/x.png\n/b/report.pdf');
      expect(r.words, '');
      expect(r.paths, ['/a/x.png', '/b/report.pdf']);
    });

    test('words without paths are left as they are', () {
      expect(splitAttachments('fix it\nplease').words, 'fix it\nplease');
    });
  });

  testWidgets('a photo shows as a picture, its path leaves the words', (
    tester,
  ) async {
    final png = File('../docs/images/launch/thumb.png').readAsBytesSync();
    final asked = <String>[];
    final opened = <String>[];
    await tester.pumpWidget(
      host(
        UserBubble(text: 'did not work $photo'),
        bytes: (p) async {
          asked.add(p);
          return png;
        },
        open: opened.add,
      ),
    );
    await tester.pump();
    expect(find.text('did not work'), findsOneWidget);
    expect(find.textContaining('/home/u'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    expect(asked, [photo]);
    await tester.tap(find.byType(Image));
    expect(opened, [photo]);
  });

  testWidgets('a file that is not a photo shows its tile, nothing fetched', (
    tester,
  ) async {
    var fetched = false;
    await tester.pumpWidget(
      host(
        const UserBubble(text: 'the log /w/crash-log.txt'),
        bytes: (_) async {
          fetched = true;
          return Uint8List(0);
        },
      ),
    );
    expect(find.text('TXT'), findsOneWidget);
    expect(find.text('crash-log.txt'), findsOneWidget);
    expect(fetched, isFalse);
  });

  testWidgets('a photo that cannot be fetched keeps its name, still opens', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(
      host(
        const UserBubble(text: photo),
        bytes: (_) => Future.error(Exception('gone')),
        open: opened.add,
      ),
    );
    await tester.pump();
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    expect(find.text('scaled_1.jpg'), findsOneWidget);
    await tester.tap(find.text('scaled_1.jpg'));
    expect(opened, [photo]);
  });

  testWidgets('a message not sent yet shows the bytes the phone holds', (
    tester,
  ) async {
    final png = File('../docs/images/launch/thumb.png').readAsBytesSync();
    await tester.pumpWidget(
      host(UserBubble(text: 'see $photo', local: {photo: png})),
    );
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
  });
}
