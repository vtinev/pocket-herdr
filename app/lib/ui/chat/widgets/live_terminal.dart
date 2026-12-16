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
const _minFont = 7.0;

/// Where a character JetBrains Mono lacks is looked up, in order: Nerd Font icons, then
/// the symbols agents draw (Claude Code's ⏺ ⎿ ⏵ ✻, ✓, braille spinners). Without them
/// Android picks a system font of another size and shape.
const terminalFallbackFonts = [
  'Symbols Nerd Font Mono',
  'Noto Sans Symbols 2',
  'Noto Sans Symbols',
];

/// The font size for a terminal of [cols] columns in [width] points, with one cell
/// [ratio] of the size wide: the largest that fits, or [chosen], snapped so each cell is
/// a whole number of device pixels (fractional cells leave seams between them), and
/// never below the smallest readable size.
double terminalFontSize({
  required double width,
  required int cols,
  required double ratio,
  required double dpr,
  double? chosen,
}) {
  final least = (_minFont * ratio * dpr).ceilToDouble();
  final pixels = chosen != null
      ? (chosen * ratio * dpr).roundToDouble()
      : (width * dpr / cols).floorToDouble();
  return math.max(pixels, least) / dpr / ratio;
}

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
    this.onClosed,
  });

  final Stream<ScreenUpdate> updates;

  /// Not streaming (offline, stale, reconnecting): dimmed, and says so.
  final bool paused;

  /// What to say while [paused]; the offline wording by default.
  final String? note;

  /// The hash of the screen as drawn, once every byte it covers is written; null when
  /// it cannot be trusted (reset, closed, paused).
  final ValueChanged<String?> onHash;

  /// The stream ended, with pocketd's reason: `gone` (the terminal no longer exists),
  /// `lost`, or another.
  final ValueChanged<String>? onClosed;

  @override
  State<LiveTerminal> createState() => _LiveTerminalState();
}

/// Private modes set or reset in one sequence, such as `ESC[?1049h` or `ESC[?1049;25l`.
final _privateModes = RegExp(r'\x1b\[\?([\d;]*)([hl])');

/// The alternate screen's modes. Dropped: in it xterm turns a swipe into arrow keys for
/// the program, and this view sends none, so nothing would scroll. hc redraws the whole
/// screen anyway, so it looks the same in the normal one.
const _altModes = {'1049', '1047', '47'};

/// A private mode sequence cut off at the end of what came so far: held for the next
/// write, so a switch split across two frames is still seen whole.
final _cutOff = RegExp(r'\x1b(?:\[(?:\?[\d;]*)?)?$');

/// [text] without any switch to or from the alternate screen; other modes stay.
String dropAltScreen(String text) => text.replaceAllMapped(_privateModes, (m) {
  final kept = m[1]!.split(';').where((p) => !_altModes.contains(p)).toList();
  if (kept.length == m[1]!.split(';').length) return m[0]!;
  return kept.isEmpty ? '' : '\x1b[?${kept.join(';')}${m[2]}';
});

class _LiveTerminalState extends State<LiveTerminal>
    with WidgetsBindingObserver {
  // onResize stays unset: the phone never resizes the remote.
  var _terminal = Terminal(maxLines: 2000);
  final _scroll = ScrollController();
  final _rowsScroll = ScrollController();
  final _utf8 = StringBuffer();
  late var _decoder = _newDecoder();

  StreamSubscription<ScreenUpdate>? _sub;
  var _cols = 80;
  var _rows = 24;
  var _tooFast = false;
  var _wrote = 0;
  var _queuedSeq = 0;
  var _pending = <List<int>>[];
  ScreenHash? _hash;
  var _scheduled = false;
  double? _charRatio;

  /// The start of an escape sequence the next write completes.
  var _held = '';

  /// The person scrolled away from the cursor to read: redraws leave the view alone
  /// until they scroll back to it.
  var _reading = false;

  /// A drag moved the view since the last scroll ended.
  var _dragged = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listen();
    if (widget.paused) widget.onHash(null);
  }

  @override
  void didUpdateWidget(LiveTerminal old) {
    super.didUpdateWidget(old);
    if (old.updates != widget.updates) {
      _sub?.cancel();
      // The last screen stays (dimmed, if paused) until the new stream's start.
      _startClean(keepScreen: true);
      _listen();
    }
    if (widget.paused && !old.paused) {
      _hash = null;
      widget.onHash(null);
    }
  }

  ByteConversionSink _newDecoder() =>
      const Utf8Decoder(allowMalformed: true)
          .startChunkedConversion(StringConversionSink.fromStringSink(_utf8));

  /// A new stream, a start or a reset: nothing of the old screen carries over (colours,
  /// margins and modes survive a redraw otherwise, and its counters would mislead).
  void _startClean({bool keepScreen = false}) {
    if (!keepScreen) {
      _terminal = Terminal(maxLines: 2000)..resize(_cols, _rows);
    }
    _utf8.clear();
    _decoder = _newDecoder();
    _held = '';
    _reading = false;
    _wrote = 0;
    _queuedSeq = 0;
    _pending = [];
    _hash = null;
    widget.onHash(null);
  }

  /// No frames run in the background, so the owner's rebuild would come too late to
  /// stop the stream: stop listening at once. The owner hands over a new stream on resume.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached) {
      return;
    }
    _sub?.cancel();
    _sub = null;
    _drop();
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
        _cols = cols;
        _rows = rows;
        setState(() {
          _tooFast = false;
          _startClean();
        });
      case ScreenResized(:final cols, :final rows):
        _cols = cols;
        _rows = rows;
        setState(() => _terminal.resize(cols, rows));
      case ScreenBytes(:final seq, :final bytes):
        _pending.add(bytes);
        _queuedSeq = seq;
        _schedule();
      case ScreenHash():
        _hash = u;
        _flushHash();
      case ScreenReset():
        setState(() {
          _tooFast = true;
          _startClean();
        });
      case ScreenClosed(:final reason):
        _hash = null;
        widget.onHash(null);
        widget.onClosed?.call(reason);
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
        var text = _held + _utf8.toString();
        _utf8.clear();
        final cut = _cutOff.firstMatch(text);
        _held = cut?[0] ?? '';
        if (cut != null) text = text.substring(0, cut.start);
        _terminal.write(dropAltScreen(text));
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
    if (_tooFast) setState(() => _tooFast = false);
    widget.onHash(h.hash);
  }

  double _charWidth = 0;

  /// Keep the cursor in view: its row on a screen taller than the view (a fresh shell's
  /// prompt is at the top), its column on one wider.
  void _followCursor() {
    if (_reading) return;
    _followRow();
    if (!_scroll.hasClients || _scroll.position.maxScrollExtent <= 0) return;
    final x = _terminal.buffer.cursorX * _charWidth;
    final view = _scroll.position.viewportDimension;
    var to = _scroll.offset;
    if (x < to) to = x;
    if (x + _charWidth > to + view) to = x + _charWidth - view;
    _scroll.jumpTo(to.clamp(0, _scroll.position.maxScrollExtent));
  }

  void _followRow() {
    if (!_rowsScroll.hasClients) return;
    final p = _rowsScroll.position;
    final b = _terminal.buffer;
    if (p.maxScrollExtent <= 0 || b.height == 0) return;
    final line = (p.maxScrollExtent + p.viewportDimension) / b.height;
    final y = b.absoluteCursorY * line;
    // Out of view: bring it to the bottom edge, so what led up to it shows too.
    final shown = y >= p.pixels && y + line <= p.pixels + p.viewportDimension;
    if (shown) return;
    _rowsScroll.jumpTo(
      (y + line - p.viewportDimension).clamp(0, p.maxScrollExtent),
    );
  }

  /// Whether the cursor's cell is in view, across and down.
  bool _cursorShown() {
    final b = _terminal.buffer;
    if (_rowsScroll.hasClients && b.height > 0) {
      final p = _rowsScroll.position;
      final line = (p.maxScrollExtent + p.viewportDimension) / b.height;
      final y = b.absoluteCursorY * line;
      // Within a line: a fling stops between rows.
      if (y + line < p.pixels || y > p.pixels + p.viewportDimension) {
        return false;
      }
    }
    if (_scroll.hasClients) {
      final p = _scroll.position;
      final x = b.cursorX * _charWidth;
      if (x + _charWidth < p.pixels || x > p.pixels + p.viewportDimension) {
        return false;
      }
    }
    return true;
  }

  /// A swipe away from the cursor stops the following; one back to it starts it again.
  bool _onScroll(ScrollNotification n) {
    if (n is ScrollUpdateNotification && n.dragDetails != null) {
      _dragged = true;
    } else if (n is ScrollEndNotification && _dragged) {
      _dragged = false;
      _reading = !_cursorShown();
    }
    return false;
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
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    _scroll.dispose();
    _rowsScroll.dispose();
    super.dispose();
  }

  TerminalTheme get _theme {
    final a = Tk.palette.ansi;
    return TerminalTheme(
      cursor: Tk.accent,
      selection: Tk.accent.withValues(alpha: 0.3),
      foreground: Tk.text,
      // Opaque: xterm draws its background with withOpacity(1), which would turn the
      // translucent code tint into solid white.
      background: Color.alphaBlend(Tk.codeBg, Tk.surface),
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
      searchHitForeground: Color.alphaBlend(Tk.codeBg, Tk.surface),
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
        if (_tooFast && !widget.paused)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Tk.s4),
            child: Text(
              'Too fast to show — showing the latest screen',
              style: TextStyle(color: Tk.muted, fontSize: 13),
            ),
          ),
        Expanded(
          child: Opacity(
            opacity: widget.paused ? 0.5 : 1,
            child: LayoutBuilder(
              builder: (context, box) {
                final size = terminalFontSize(
                  width: box.maxWidth,
                  cols: _cols,
                  ratio: _ratio,
                  dpr: MediaQuery.devicePixelRatioOf(context),
                  chosen: Tk.terminalFont,
                );
                _charWidth = size * _ratio;
                final view = TerminalView(
                  _terminal,
                  key: ObjectKey(_terminal),
                  scrollController: _rowsScroll,
                  readOnly: true,
                  autoResize: false,
                  hardwareKeyboardOnly: true,
                  theme: _theme,
                  // The size is fitted here: the phone's text size would widen every
                  // cell past the fit and cut the right side off.
                  textScaler: TextScaler.noScaling,
                  textStyle: TerminalStyle(
                    fontSize: size,
                    fontFamily: _mono,
                    fontFamilyFallback: terminalFallbackFonts,
                  ),
                );
                final width = _charWidth * _cols;
                return NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: width <= box.maxWidth
                      ? view
                      : SingleChildScrollView(
                          controller: _scroll,
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: width,
                            height: box.maxHeight,
                            child: view,
                          ),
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
