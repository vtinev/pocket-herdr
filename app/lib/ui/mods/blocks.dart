import 'package:material_ui/material_ui.dart';

import '../../data/wire/mods.dart';
import '../chat/widgets/markdown_style.dart';
import '../theme/tokens.dart';
import 'mod_logo.dart';

/// A tone's colour. Warn is not the attention colour: that is kept for what needs the
/// person, and a quota at 80% does not.
Color toneColor(ModTone t) => switch (t) {
  ModTone.ok => Tk.ok,
  ModTone.warn => Color.lerp(Tk.danger, Tk.textSoft, 0.35)!,
  ModTone.bad => Tk.danger,
  ModTone.muted => Tk.muted,
};

/// A mod's view blocks, top to bottom. Unknown blocks are skipped.
class ModBlocks extends StatelessWidget {
  const ModBlocks({
    super.key,
    required this.blocks,
    required this.onArg,
    this.clock = DateTime.now,
  });

  final List<Map<String, Object?>> blocks;

  /// A button with an `arg` runs collect again with it.
  final ValueChanged<String> onArg;
  final DateTime Function() clock;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: _gap([for (final b in blocks) ?_block(b)], Tk.s12),
  );

  Widget? _block(Map<String, Object?> b) {
    String str(String k) => b[k] is String ? b[k]! as String : '';
    List<Map<String, Object?>> kids() => [
      if (b['children'] case final List l)
        for (final c in l)
          if (c is Map) c.cast<String, Object?>(),
    ];
    return switch (b['type']) {
      'card' => _Card(
        title: str('title'),
        logo: b['logo'] is String ? b['logo']! as String : null,
        children: [for (final c in kids()) ?_block(c)],
      ),
      'row' => Wrap(
        spacing: Tk.s16,
        runSpacing: Tk.s8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [for (final c in kids()) ?_block(c)],
      ),
      'stat' => _Stat(label: str('label'), value: '${b['value'] ?? ''}'),
      'meter' => _Meter(
        label: str('label'),
        value: b['value'] is num ? (b['value'] as num).toDouble() : 0,
        max: b['max'] is num ? (b['max'] as num).toDouble() : 100,
        resetsAt: b['resets_at'] is num
            ? DateTime.fromMillisecondsSinceEpoch(
                ((b['resets_at']! as num) * 1000).round(),
              )
            : null,
        note: b['note'] is String ? b['note']! as String : null,
        suffix: b['suffix'] is String ? b['suffix']! as String : null,
        now: clock(),
      ),
      'chart' => _Chart(
        series: [
          if (b['series'] case final List l)
            for (final v in l)
              if (v is num) v.toDouble(),
        ],
      ),
      'list' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (b['items'] case final List l)
            for (final i in l)
              Padding(
                padding: const EdgeInsets.only(bottom: Tk.s4),
                child: Text('·  $i', style: TextStyle(color: Tk.textSoft)),
              ),
        ],
      ),
      'text' => Text(
        str('text'),
        style: TextStyle(
          color: b['tone'] == null ? Tk.text : toneColor(toneOf(b['tone'])),
        ),
      ),
      'markdown' => ChatMarkdown(str('text')),
      'badge' => Align(
        alignment: Alignment.centerLeft,
        child: _Badge(text: str('text'), tone: toneOf(b['tone'])),
      ),
      'button' => Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(
          onPressed: switch ((b['arg'], b['url'])) {
            (final String arg, _) => () => onArg(arg),
            (_, final String url) when url.startsWith('https://') =>
              () => openLink(url),
            _ => null,
          },
          child: Text(str('label')),
        ),
      ),
      _ => null,
    };
  }
}

List<Widget> _gap(List<Widget> ws, double gap) => [
  for (var i = 0; i < ws.length; i++) ...[
    if (i > 0) SizedBox(height: gap),
    ws[i],
  ],
];

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.children, this.logo});

  final String title;

  /// A logo or icon name shown before the title.
  final String? logo;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Tk.surface,
      borderRadius: BorderRadius.circular(Tk.radiusCard),
      border: Border.all(color: Tk.line),
    ),
    child: Padding(
      padding: const EdgeInsets.all(Tk.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _gap([
          if (title.isNotEmpty)
            Row(
              children: [
                if (modLogo(logo) case final l?) ...[
                  l,
                  const SizedBox(width: Tk.s8),
                ],
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ...children,
        ], Tk.s12),
      ),
    ),
  );
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: TextStyle(color: Tk.muted, fontSize: 12)),
      const SizedBox(height: 2),
      Text(
        value,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
      ),
    ],
  );
}

class _Meter extends StatelessWidget {
  const _Meter({
    required this.label,
    required this.value,
    required this.max,
    required this.resetsAt,
    required this.note,
    required this.now,
    this.suffix,
  });

  /// After the value: `used`, `left`.
  final String? suffix;

  final String label;
  final double value;
  final double max;
  final DateTime? resetsAt;
  final String? note;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final f = max <= 0 ? 0.0 : (value / max).clamp(0.0, 1.0);
    final tone = f >= 0.9
        ? ModTone.bad
        : f >= 0.75
        ? ModTone.warn
        : ModTone.ok;
    final pct = [
      max == 100 ? '${value.round()}%' : '${value.round()} / ${max.round()}',
      ?suffix,
    ].join(' ');
    final reset = resetsAt == null ? null : resetsIn(resetsAt!, now);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(label)),
            Text(
              pct,
              style: TextStyle(
                color: tone == ModTone.ok ? Tk.text : toneColor(tone),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: Tk.s4),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: f,
            minHeight: 6,
            color: tone == ModTone.ok ? Tk.accent : toneColor(tone),
            backgroundColor: Tk.codeBg,
          ),
        ),
        if (reset != null || note != null) ...[
          const SizedBox(height: Tk.s4),
          Text(
            [?reset, ?note].join(' · '),
            style: TextStyle(color: Tk.muted, fontSize: 12),
          ),
        ],
      ],
    );
  }
}

/// "Resets in 3 h 20 min", or "Resets now" once past.
String resetsIn(DateTime at, DateTime now) {
  final d = at.difference(now);
  if (d.inMinutes <= 0) return 'Resets now';
  if (d.inDays >= 1) return 'Resets in ${d.inDays} d ${d.inHours % 24} h';
  if (d.inHours >= 1) return 'Resets in ${d.inHours} h ${d.inMinutes % 60} min';
  return 'Resets in ${d.inMinutes} min';
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.tone});

  final String text;
  final ModTone tone;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: Tk.s8, vertical: 2),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(Tk.radiusChip),
      border: Border.all(color: toneColor(tone)),
    ),
    child: Text(text, style: TextStyle(color: toneColor(tone), fontSize: 12)),
  );
}

class _Chart extends StatelessWidget {
  const _Chart({required this.series});

  final List<double> series;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: CustomPaint(painter: _Bars(series, Tk.accent)),
  );
}

class _Bars extends CustomPainter {
  _Bars(this.series, this.color);

  final List<double> series;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (series.isEmpty) return;
    final top = series.reduce((a, b) => a > b ? a : b);
    if (top <= 0) return;
    final w = size.width / series.length;
    final p = Paint()..color = color;
    for (var i = 0; i < series.length; i++) {
      final h = size.height * (series[i] / top).clamp(0.0, 1.0);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * w + 1, size.height - h, w - 2, h),
          const Radius.circular(2),
        ),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_Bars old) => old.series != series || old.color != color;
}
