import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/wire/agent.dart';
import '../../data/wire/mods.dart';
import '../mods/blocks.dart';
import '../mods/mod_icon.dart';
import '../shell/provider_logo.dart';
import '../theme/tokens.dart';

/// Pixels per dp in the widget pictures: sharp on any phone, small as files.
const widgetScale = 3.0;

/// Logo names a mod may use, beside its icon names: the app's provider logos.
const _logos = {
  'claude': 'claude',
  'openai': 'openai',
  'codex': 'openai',
  'gemini': 'gemini',
  'opencode': 'opencode',
  'agy': 'agy',
  'antigravity': 'agy',
  'terminal': 'terminal',
};

Future<PictureInfo> _svgAsset(String name) =>
    vg.loadPicture(SvgAssetLoader('assets/logos/$name.svg'), null);

/// Draws [info] into [rect], keeping its shape, in one [color].
void _drawSvg(Canvas c, PictureInfo info, Rect rect, Color color) {
  final s = math.min(
    rect.width / info.size.width,
    rect.height / info.size.height,
  );
  final w = info.size.width * s, h = info.size.height * s;
  c.saveLayer(
    rect,
    Paint()..colorFilter = ColorFilter.mode(color, BlendMode.srcIn),
  );
  c.translate(
    rect.left + (rect.width - w) / 2,
    rect.top + (rect.height - h) / 2,
  );
  c.scale(s);
  c.drawPicture(info.picture);
  c.restore();
}

void _text(
  Canvas c,
  String text,
  Offset center, {
  required double size,
  required Color color,
  FontWeight weight = FontWeight.w600,
  String? family,
}) {
  final b =
      ui.ParagraphBuilder(
          ui.ParagraphStyle(
            textAlign: TextAlign.center,
            fontFamily: family ?? Tk.fontSans,
            fontSize: size,
            fontWeight: weight,
            maxLines: 1,
          ),
        )
        ..pushStyle(ui.TextStyle(color: color))
        ..addText(text);
  final p = b.build()..layout(const ui.ParagraphConstraints(width: 400));
  c.drawParagraph(p, Offset(center.dx - 200, center.dy - p.height / 2));
}

Future<Uint8List> _png(double w, double h, void Function(Canvas) paint) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..scale(widgetScale);
  paint(c);
  final img = await rec.endRecording().toImage(
    (w * widgetScale).round(),
    (h * widgetScale).round(),
  );
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return bytes!.buffer.asUint8List();
}

/// A project's logo, as the Projects tab draws it: the logo file, or its initial.
class ProjectLook {
  const ProjectLook({required this.name, this.logo, this.logoIsSvg = false});

  final String name;
  final Uint8List? logo;
  final bool logoIsSvg;
}

/// Size of a row icon, in dp: the project tile and the agent badge over its corner.
const rowIconSize = 30.0;

/// A widget row's icon: the project's logo with the agent's provider logo as a badge
/// in its corner, on a ring of the row's [card] colour.
Future<Uint8List> paintRowIcon(
  ProjectLook project,
  AgentKind kind, {
  required Color card,
}) async {
  const tile = 24.0, radius = 6.0;
  final provider = await _svgAsset(
    ProviderLogo.assetFor(kind).split('/').last.replaceAll('.svg', ''),
  );
  ui.Image? bitmap;
  PictureInfo? svg;
  final logo = project.logo;
  if (logo != null) {
    try {
      if (project.logoIsSvg) {
        svg = await vg.loadPicture(SvgBytesLoader(logo), null);
      } else {
        final codec = await ui.instantiateImageCodec(
          logo,
          targetWidth: (tile * widgetScale).round(),
        );
        bitmap = (await codec.getNextFrame()).image;
      }
    } on Object {
      // A logo that does not decode: the initial, as in the app.
    }
  }
  final png = await _png(rowIconSize, rowIconSize, (c) {
    final r = RRect.fromRectAndRadius(
      const Rect.fromLTWH(0, 0, tile, tile),
      const Radius.circular(radius),
    );
    c.save();
    c.clipRRect(r);
    c.drawRect(r.outerRect, Paint()..color = Tk.sheet);
    if (bitmap != null) {
      final src = Rect.fromLTWH(
        0,
        0,
        bitmap.width.toDouble(),
        bitmap.height.toDouble(),
      );
      c.drawImageRect(
        bitmap,
        src,
        r.outerRect,
        Paint()..filterQuality = FilterQuality.medium,
      );
    } else if (svg != null) {
      final s = math.max(tile / svg.size.width, tile / svg.size.height);
      c.scale(s);
      c.drawPicture(svg.picture);
    } else {
      final name = project.name;
      _text(
        c,
        name.isEmpty ? '?' : name.characters.first.toUpperCase(),
        const Offset(tile / 2, tile / 2),
        size: 12,
        color: Tk.muted,
      );
    }
    c.restore();
    // The badge: a ring of the card's colour cut into the tile's corner.
    const center = Offset(23, 23), outer = 7.0, inner = 5.75;
    c.drawCircle(center, outer, Paint()..color = card);
    c.drawCircle(center, inner, Paint()..color = Tk.raised);
    _drawSvg(
      c,
      provider,
      Rect.fromCircle(center: center, radius: 3.75),
      Tk.text,
    );
  });
  bitmap?.dispose();
  provider.picture.dispose();
  svg?.picture.dispose();
  return png;
}

/// Size of the rings pill in dp: four home-screen cells wide, one tall.
const pillSize = Size(330, 96);

/// A mod's `rings` widget: a pill of up to three rings, each filled by its value, with
/// its logo and percentage inside. [asOf] (the stale variant) dims the rings and says
/// when they were read.
Future<Uint8List> paintRings(ModWidget w, {String? asOf}) async {
  final pictures = <int, PictureInfo>{};
  for (final (i, r) in w.rings.indexed) {
    final logo = _logos[r.logo];
    if (logo != null) pictures[i] = await _svgAsset(logo);
  }
  final png = await _png(pillSize.width, pillSize.height, (c) {
    final h = pillSize.height, wd = pillSize.width;
    c.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & pillSize, Radius.circular(h / 2)),
      Paint()..color = Tk.sheet,
    );
    final n = w.rings.length;
    const radius = 29.0, stroke = 6.0;
    final cy = asOf == null ? h / 2 : h / 2 - 6;
    // Each ring in the middle of its share of the pill.
    final xs = [for (var i = 0; i < n; i++) wd * (i + 0.5) / n];
    final fade = asOf == null ? 1.0 : 0.45;
    for (final (i, r) in w.rings.indexed) {
      final center = Offset(xs[i], cy);
      final tone = toneColor(r.shownTone);
      final rect = Rect.fromCircle(center: center, radius: radius);
      c.drawArc(
        rect,
        0,
        math.pi * 2,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = Tk.muted.withValues(alpha: 0.22),
      );
      if (r.fraction > 0) {
        c.drawArc(
          rect,
          -math.pi / 2,
          math.pi * 2 * r.fraction,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke
            ..strokeCap = StrokeCap.round
            ..color = tone.withValues(alpha: fade),
        );
      }
      final logoRect = Rect.fromCenter(
        center: center.translate(0, -8),
        width: 15,
        height: 15,
      );
      final ink = Tk.text.withValues(alpha: fade);
      if (pictures[i] case final p?) {
        _drawSvg(c, p, logoRect, ink);
      } else if (modIcons[r.logo] case final icon?) {
        _text(
          c,
          String.fromCharCode(icon.codePoint),
          logoRect.center,
          size: 15,
          color: ink,
          weight: FontWeight.w400,
          family: icon.fontFamily,
        );
      } else {
        _text(
          c,
          r.label.isEmpty ? '?' : r.label.characters.first.toUpperCase(),
          logoRect.center,
          size: 13,
          color: ink,
        );
      }
      _text(
        c,
        '${(r.fraction * 100).round()}%',
        center.translate(0, 9),
        size: 12.5,
        color: ink,
      );
    }
    if (asOf != null) {
      _text(
        c,
        asOf,
        Offset(wd / 2, h - 11),
        size: 10,
        color: Tk.muted,
        weight: FontWeight.w500,
      );
    }
  });
  for (final p in pictures.values) {
    p.picture.dispose();
  }
  return png;
}
