import 'package:material_ui/material_ui.dart';

/// The one toast. Anything that needs to tell the person something short says it here.
class Toasts extends ChangeNotifier {
  String? message;
  int _serial = 0;
  int get serial => _serial;

  void show(String text) {
    message = text;
    _serial++;
    notifyListeners();
  }
}

/// Shows [toasts] messages as a snack bar over [child].
class ToastHost extends StatefulWidget {
  const ToastHost({super.key, required this.toasts, required this.child});

  final Toasts toasts;
  final Widget child;

  @override
  State<ToastHost> createState() => _ToastHostState();
}

class _ToastHostState extends State<ToastHost> {
  @override
  void initState() {
    super.initState();
    widget.toasts.addListener(_show);
  }

  @override
  void dispose() {
    widget.toasts.removeListener(_show);
    super.dispose();
  }

  void _show() {
    final text = widget.toasts.message;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (text == null || messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 3)),
      );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
