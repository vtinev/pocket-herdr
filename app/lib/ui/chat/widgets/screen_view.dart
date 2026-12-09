import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';
import 'screen_text.dart';

/// Asks a [ScreenView] to read the screen now, as after a key press.
class ScreenRefresh extends ChangeNotifier {
  void now() => notifyListeners();
}

/// The terminal screen as text, newest line at the bottom, sized to fit the width.
/// Refreshed every [every], and at once on [refresh], only while it is on screen.
class ScreenView extends StatefulWidget {
  const ScreenView({
    super.key,
    required this.read,
    this.note,
    this.refresh,
    this.every = const Duration(seconds: 2),
    this.paused = false,
  });

  final Future<String> Function() read;
  final String? note;
  final ScreenRefresh? refresh;
  final Duration every;

  /// No polling while true (the link is down): a read could only fail or show old text.
  final bool paused;

  @override
  State<ScreenView> createState() => _ScreenViewState();
}

class _ScreenViewState extends State<ScreenView> with WidgetsBindingObserver {
  Timer? _timer;
  Timer? _settle;
  List<String>? _lines;
  String? _error;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.refresh?.addListener(_now);
    _start();
  }

  void _start() {
    _timer?.cancel();
    _timer = null;
    if (widget.paused) return;
    unawaited(_refresh());
    _timer = Timer.periodic(widget.every, (_) => _refresh());
  }

  @override
  void didUpdateWidget(ScreenView old) {
    super.didUpdateWidget(old);
    if (old.paused != widget.paused) _start();
  }

  /// Read now, and once more shortly after: the program redraws a moment after a key.
  void _now() {
    unawaited(_refresh());
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 300), _refresh);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _start();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.refresh?.removeListener(_now);
    _timer?.cancel();
    _settle?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_reading) return;
    _reading = true;
    try {
      final t = await widget.read();
      if (mounted) {
        setState(() {
          _lines = tidyScreen(t);
          _error = null;
        });
      }
    } on Object {
      if (mounted) {
        setState(
          () => _error = "Couldn't read the screen. Showing the last copy.",
        );
      }
    } finally {
      _reading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final lines = _lines;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s8),
            child: Text(
              widget.note!,
              style: TextStyle(color: Tk.muted, fontSize: 12),
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s8),
            child: Text(
              _error!,
              style: TextStyle(color: Tk.attention, fontSize: 12),
            ),
          ),
        // As tall as the screen's text, up to the room there is.
        Flexible(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: Tk.s12),
            decoration: BoxDecoration(
              color: Tk.background,
              borderRadius: BorderRadius.circular(Tk.radiusCard),
              border: Border.all(color: Tk.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: lines == null
                ? const SizedBox(
                    height: 120,
                    child: Center(
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                : LayoutBuilder(
                    // A LayoutBuilder needs a bounded height to sit in a Flexible.
                    builder: (context, box) {
                      const pad = Tk.s12;
                      final columns = lines.fold(
                        0,
                        (w, l) => l.length > w ? l.length : w,
                      );
                      // Sized here with the person's text scale applied, then drawn
                      // unscaled, so the columns that fit are the columns drawn.
                      final k = MediaQuery.textScalerOf(context).scale(1);
                      final width = box.maxWidth - pad * 2;
                      final size =
                          k * fitFontSize(width: width / k, columns: columns);
                      final style = TextStyle(
                        fontFamily: Tk.fontMono,
                        fontSize: size,
                        height: 1.3,
                        color: Tk.textSoft,
                      );
                      final text = SelectionArea(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final b in screenBlocks(lines))
                              b == null
                                  ? Padding(
                                      padding: EdgeInsets.symmetric(
                                        vertical: Tk.s4,
                                      ),
                                      child: Divider(
                                        height: 1,
                                        color: Tk.muted,
                                      ),
                                    )
                                  : Text(
                                      b,
                                      textScaler: TextScaler.noScaling,
                                      style: style,
                                    ),
                          ],
                        ),
                      );
                      // Newest at the bottom, where a panel or prompt draws. Lines too
                      // long to fit even at the smallest size wrap: no sideways scroll.
                      return SingleChildScrollView(
                        reverse: true,
                        padding: const EdgeInsets.all(pad),
                        child: text,
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}
