import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

/// What the live terminal on screen holds (it paints cells, not Text widgets).
String shown(WidgetTester tester) => tester
    .widget<TerminalView>(find.byType(TerminalView))
    .terminal
    .buffer
    .getText();
