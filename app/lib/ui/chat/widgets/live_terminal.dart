import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

import '../../../data/services/pocketd_client.dart';
import '../../theme/tokens.dart';

const _mono = 'JetBrains Mono';
const _symbols = 'Symbols Nerd Font Mono';
const _minFont = 7.0;

/// A terminal's screen drawn by a real emulator at the terminal's own size, fed by
/// [updates]. Read-only: input stays in the key row and the composer, and the emulator
/// never tells the remote its size.
class LiveTerminal extends StatefulWidget {
  const LiveTerminal({
    super.key,
    required this.updates,
    required this.paused,
    this.note,
    required this.onHash,
  });

  final Stream<ScreenUpdate> updates;

  /// Not streaming (offline, stale, reconnecting): dimmed, and says so.
  final bool paused;

  /// What to say while [paused]; the offline wording by default.
  final String? note;

  /// The hash of the screen as drawn, once every byte it covers is written; null when
  /// it cannot be trusted (reset, closed, paused).
  final ValueChanged<String?> onHash;

  @override
  State<LiveTerminal> createState() => _LiveTerminalState();
}

class _LiveTerminalState extends State<LiveTerminal> {
  // onResize stays unset: the phone never resizes the remote.
  final _terminal = Terminal(maxLines: 2000);
  final _scroll = ScrollController();
  final _utf8 = StringBuffer();
  late final _decoder = const Utf8Decoder(allowMalformed: true)
      .startChunkedConversion(StringConversionSink.fromStringSink(_utf8));

  StreamSubscription<ScreenUpdate>? _sub;
  var _cols = 80;
  var _wrote = 0;
  var _queuedSeq = 0;
  var _pending = <List<int>>[];
  ScreenHash? _hash;
  var _scheduled = false;
  double? _charRatio;

  @override
  void initState() {
    super.initState();
    _listen();
    if (widget.paused) widget.onHash(null);
  }

  @override
  void didUpdateWidget(LiveTerminal old) {
    super.didUpdateWidget(old);
    if (old.updates != widget.updates) {
      _sub?.cancel();
      _listen();
    }
    if (widget.paused && !old.paused) {
      _hash = null;
      widget.onHash(null);
    }
  }

  void _listen() {
    _sub = widget.updates.listen(_on, onError: (_) => _drop());
  }

  void _drop() {
    _hash = null;
    widget.onHash(null);
  }

  void _on(ScreenUpdate u) {
    switch (u) {
      case ScreenStart(:final cols, :final rows):
      case ScreenResized(:final cols, :final rows):
        _cols = cols;
        setState(() => _terminal.resize(cols, rows));
      case ScreenBytes(:final seq, :final bytes):
        _pending.add(bytes);
        _queuedSeq = seq;
        _schedule();
      case ScreenHash():
        _hash = u;
        _flushHash();
      case ScreenReset():
        _hash = null;
        widget.onHash(null);
      case ScreenClosed():
        _hash = null;
        widget.onHash(null);
    }
  }

  /// One write per frame, however many frames of bytes came in.
  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final chunks = _pending;
      _pending = [];
      for (final c in chunks) {
        _decoder.add(c);
      }
      if (_utf8.isNotEmpty) {
        _terminal.write(_utf8.toString());
        _utf8.clear();
      }
      _wrote = _queuedSeq;
      _flushHash();
      _followCursor();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _flushHash() {
    final h = _hash;
    if (h == null || h.seq > _wrote || widget.paused) return;
    _hash = null;
    widget.onHash(h.hash);
  }

  double _charWidth = 0;

  /// Narrower than the terminal: keep the cursor's column in view.
  void _followCursor() {
    if (!_scroll.hasClients || _scroll.position.maxScrollExtent <= 0) return;
    final x = _terminal.buffer.cursorX * _charWidth;
    final view = _scroll.position.viewportDimension;
    var to = _scroll.offset;
    if (x < to) to = x;
    if (x + _charWidth > to + view) to = x + _charWidth - view;
    _scroll.jumpTo(to.clamp(0, _scroll.position.maxScrollExtent));
  }

  /// Width of one cell per point of font size, measured once.
  double get _ratio => _charRatio ??= _measure();

  double _measure() {
    final p = TextPainter(
      text: const TextSpan(
        text: 'mmmmmmmmmm',
        style: TextStyle(fontFamily: _mono, fontSize: 100),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final w = p.width / 10 / 100;
    p.dispose();
    return w;
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  TerminalTheme get _theme {
    final a = Tk.palette.ansi;
    return TerminalTheme(
      cursor: Tk.accent,
      selection: Tk.accent.withValues(alpha: 0.3),
      foreground: Tk.text,
      background: Tk.codeBg,
      black: a[0],
      red: a[1],
      green: a[2],
      yellow: a[3],
      blue: a[4],
      magenta: a[5],
      cyan: a[6],
      white: a[7],
      brightBlack: a[8],
      brightRed: a[9],
      brightGreen: a[10],
      brightYellow: a[11],
      brightBlue: a[12],
      brightMagenta: a[13],
      brightCyan: a[14],
      brightWhite: a[15],
      searchHitBackground: Tk.accent,
      searchHitBackgroundCurrent: Tk.accentSoft,
      searchHitForeground: Tk.codeBg,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (widget.paused)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Tk.s4),
            child: Text(
              widget.note ?? 'Offline — showing the last screen',
              style: TextStyle(color: Tk.muted, fontSize: 13),
            ),
          ),
        Expanded(
          child: Opacity(
            opacity: widget.paused ? 0.5 : 1,
            child: LayoutBuilder(
              builder: (context, box) {
                final fit = box.maxWidth / (_cols * _ratio);
                // Whole quarter points, so the columns never spill by rounding.
                final size = math.max(_minFont, (fit * 4).floorToDouble() / 4);
                _charWidth = size * _ratio;
                final view = TerminalView(
                  _terminal,
                  readOnly: true,
                  autoResize: false,
                  hardwareKeyboardOnly: true,
                  theme: _theme,
                  textStyle: TerminalStyle(
                    fontSize: size,
                    fontFamily: _mono,
                    fontFamilyFallback: const [_symbols],
                  ),
                );
                final width = _charWidth * _cols;
                if (width <= box.maxWidth) return view;
                return SingleChildScrollView(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: width,
                    height: box.maxHeight,
                    child: view,
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
