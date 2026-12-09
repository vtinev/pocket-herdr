import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';

/// The terminal screen as text. Refreshed every 2 s, only while it is on screen.
class ScreenView extends StatefulWidget {
  const ScreenView({
    super.key,
    required this.read,
    this.note,
    this.every = const Duration(seconds: 2),
  });

  final Future<String> Function() read;
  final String? note;
  final Duration every;

  @override
  State<ScreenView> createState() => _ScreenViewState();
}

class _ScreenViewState extends State<ScreenView> with WidgetsBindingObserver {
  Timer? _timer;
  String? _text;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  void _start() {
    unawaited(_refresh());
    _timer?.cancel();
    _timer = Timer.periodic(widget.every, (_) => _refresh());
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
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final t = await widget.read();
      if (mounted) {
        setState(() {
          _text = t;
          _error = null;
        });
      }
    } on Object {
      if (mounted) {
        setState(
          () => _error = "Couldn't read the screen. Showing the last copy.",
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.note != null)
          Padding(
            padding: const EdgeInsets.all(Tk.s12),
            child: Text(widget.note!, style: const TextStyle(color: Tk.muted)),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Tk.s12),
            child: Text(_error!, style: const TextStyle(color: Tk.attention)),
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Tk.s12),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(
                _text ?? '',
                style: const TextStyle(fontFamily: Tk.fontMono, fontSize: 12),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
