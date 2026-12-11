import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/data/wire/mods.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';
import 'package:pocket_herdr/ui/widgets/widget_painter.dart';

Future<(int, int)> _size(Uint8List png) async {
  final img = (await (await ui.instantiateImageCodec(
    png,
  )).getNextFrame()).image;
  return (img.width, img.height);
}

void main() {
  testWidgets('the_pictures_come_out_at_their_size_for_every_kind_of_logo', (
    tester,
  ) async {
    await tester.runAsync(() async {
      const w = ModWidget(
        rings: [
          ModRing(label: 'Claude', logo: 'claude', value: 42, max: 100),
          ModRing(label: 'Disk', logo: 'disk', value: 0, max: 100),
          ModRing(label: 'Unknown', logo: 'nope', value: 300, max: 100),
        ],
      );
      final pill = (pillSize.width * widgetScale).round();
      expect(await _size(await paintRings(w)), (
        pill,
        (pillSize.height * widgetScale).round(),
      ));
      expect((await _size(await paintRings(w, asOf: 'as of 15:53'))).$1, pill);
      final icon = (rowIconSize * widgetScale).round();
      expect(
        await _size(
          await paintRowIcon(
            const ProjectLook(name: 'shop'),
            AgentKind.claude,
            card: Tk.raised,
          ),
        ),
        (icon, icon),
      );
      // A logo that is not an image still gives an icon (the initial).
      expect(
        await _size(
          await paintRowIcon(
            ProjectLook(name: 'x', logo: Uint8List.fromList([1, 2, 3])),
            AgentKind.other,
            card: Tk.raised,
          ),
        ),
        (icon, icon),
      );
    });
  });
}
