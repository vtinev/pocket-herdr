import 'package:material_ui/material_ui.dart';

/// Leaving the app with the keyboard open lets go of the field while the window still
/// shows. Android hides the keyboard while the app is away without telling Flutter, and a
/// field focused again on return left a keyboard-sized gap until the keyboard reopened
/// (seen on the owner's phone). The typed text stays in its box.
AppLifecycleListener dropFocusWhenLeaving() => AppLifecycleListener(
  onInactive: () => FocusManager.instance.primaryFocus?.unfocus(),
);
