import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/data/wire/mods.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';
import 'package:pocketdevdesk/ui/widgets/widget_painter.dart';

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
      final ring = (ringSize * widgetScale).round();
      for (final r in const [
        ModRing(label: 'Claude', logo: 'claude', value: 42, max: 100),
        ModRing(label: 'Disk', logo: 'disk', value: 0, max: 100),
        ModRing(label: 'Unknown', logo: 'nope', value: 300, max: 100),
      ]) {
        expect(await _size(await paintRing(r, unit: 'used')), (ring, ring));
      }
      final bar = (
        (meterBarWidth * widgetScale).round(),
        (meterBarHeight * widgetScale).round(),
      );
      for (final m in const [
        ModRing(label: 'Empty', value: 0, max: 100),
        ModRing(label: 'Full', value: 300, max: 100),
        ModRing(label: 'Bad', value: 10, max: 100, tone: ModTone.bad),
      ]) {
        expect(await _size(await paintMeterBar(m)), bar);
      }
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
