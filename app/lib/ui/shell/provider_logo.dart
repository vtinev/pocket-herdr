import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data/wire/agent.dart';

/// A monochrome mark for an agent provider, drawn in one colour so the caller can
/// tint it (the home list tints it by phase). Simplified marks, not the vendors' art.
class ProviderLogo extends StatelessWidget {
  const ProviderLogo(
    this.kind, {
    super.key,
    this.size = 22,
    required this.color,
  });

  final AgentKind kind;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
    label: kind.wire,
    child: ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(size),
        painter: _LogoPainter(kind, color),
      ),
    ),
  );
}

class _LogoPainter extends CustomPainter {
  _LogoPainter(this.kind, this.color);

  final AgentKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = size.width * 0.11;
    final fill = Paint()..color = color;
    switch (kind) {
      case AgentKind.claude:
        // A burst of twelve uneven rays.
        for (var i = 0; i < 12; i++) {
          final a = i * math.pi / 6;
          final len = i.isEven ? r : r * 0.78;
          canvas.drawLine(
            c + Offset(math.cos(a), math.sin(a)) * (r * 0.16),
            c + Offset(math.cos(a), math.sin(a)) * len,
            stroke..strokeWidth = size.width * 0.12,
          );
        }
      case AgentKind.codex:
        // Six interlocking loops, as a rosette.
        for (var i = 0; i < 6; i++) {
          canvas.save();
          canvas.translate(c.dx, c.dy);
          canvas.rotate(i * math.pi / 3);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset(0, -r * 0.42),
                width: r * 0.62,
                height: r * 1.0,
              ),
              Radius.circular(r * 0.31),
            ),
            stroke..strokeWidth = size.width * 0.08,
          );
          canvas.restore();
        }
      case AgentKind.agy:
        // An arch: the Antigravity peak.
        final p = Path()
          ..moveTo(c.dx - r * 0.85, c.dy + r * 0.8)
          ..quadraticBezierTo(
            c.dx - r * 0.2,
            c.dy - r * 1.1,
            c.dx,
            c.dy - r * 0.95,
          )
          ..quadraticBezierTo(
            c.dx + r * 0.2,
            c.dy - r * 1.1,
            c.dx + r * 0.85,
            c.dy + r * 0.8,
          );
        canvas.drawPath(p, stroke..strokeWidth = size.width * 0.13);
      case AgentKind.gemini:
        // A four-point star.
        final p = Path()
          ..moveTo(c.dx, c.dy - r)
          ..quadraticBezierTo(c.dx, c.dy, c.dx + r, c.dy)
          ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + r)
          ..quadraticBezierTo(c.dx, c.dy, c.dx - r, c.dy)
          ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - r)
          ..close();
        canvas.drawPath(p, fill);
      case AgentKind.omp:
      case AgentKind.pi:
      case AgentKind.opencode:
      case AgentKind.other:
        // A prompt: chevron and cursor.
        final p = Path()
          ..moveTo(c.dx - r * 0.7, c.dy - r * 0.5)
          ..lineTo(c.dx - r * 0.1, c.dy)
          ..lineTo(c.dx - r * 0.7, c.dy + r * 0.5);
        canvas.drawPath(p, stroke..strokeWidth = size.width * 0.12);
        canvas.drawLine(
          Offset(c.dx + r * 0.1, c.dy + r * 0.6),
          Offset(c.dx + r * 0.8, c.dy + r * 0.6),
          stroke,
        );
    }
  }

  @override
  bool shouldRepaint(_LogoPainter old) =>
      old.kind != kind || old.color != color;
}
