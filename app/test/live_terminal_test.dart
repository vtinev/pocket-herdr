import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/ui/chat/widgets/live_terminal.dart';
import 'package:xterm/xterm.dart';

import 'support/fakes.dart';

Uint8List fixture(String name) =>
    File('../fixtures/hc/attach/$name').readAsBytesSync();

Terminal terminalOf(WidgetTester tester) =>
    tester.widget<TerminalView>(find.byType(TerminalView)).terminal;

/// The first buffer cell on the visible screen holding [codePoint], as (x, y).
(int, int)? find1(Terminal t, int codePoint) {
  final b = t.buffer;
  for (var y = 0; y < b.lines.length; y++) {
    final line = b.lines[y];
    for (var x = 0; x < t.viewWidth; x++) {
      if (line.getCodePoint(x) == codePoint) return (x, y);
    }
  }
  return null;
}

void main() {
  late StreamController<ScreenUpdate> updates;
  late List<String?> hashes;

  setUp(() {
    updates = StreamController<ScreenUpdate>();
    hashes = [];
  });
  tearDown(() {
    unawaited(
      updates.close(),
    ); // never listened to in the client test: do not await
  });

  Future<void> show(
    WidgetTester tester, {
    bool paused = false,
    String? note,
    double width = 400,
    double height = 800,
    TextScaler textScaler = TextScaler.noScaling,
  }) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(size: Size(width, height), textScaler: textScaler),
        child: Center(
          child: SizedBox(
            width: width,
            height: height,
            child: LiveTerminal(
              updates: updates.stream,
              paused: paused,
              note: note,
              onHash: hashes.add,
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('promptFixtureRendersIconsAndColours', (tester) async {
    await show(tester);
    updates.add(const ScreenStart(60, 30));
    updates.add(ScreenBytes(1, fixture('zsh-live.raw')));
    await tester.pump();
    await tester.pump();
    final t = terminalOf(tester);
    final at = find1(t, 0xE0B6);
    expect(at, isNotNull, reason: 'the powerline cap U+E0B6 is in the buffer');
    final fg = t.buffer.lines[at!.$2].getForeground(at.$1);
    expect(fg & CellColor.typeMask, CellColor.rgb);
    expect(fg & CellColor.valueMask, 0xD65D0E);
    expect(find1(t, 0xF08DA), isNotNull, reason: 'the Material icon is there');
  });

  testWidgets('theTerminalBackgroundIsOpaqueAndDark', (tester) async {
    // xterm draws its background with withOpacity(1): a translucent tint turns white.
    await show(tester);
    updates.add(const ScreenStart(60, 30));
    await tester.pump();
    final bg = tester
        .widget<TerminalView>(find.byType(TerminalView))
        .theme
        .background;
    expect(bg.a, 1.0, reason: 'opaque, so xterm draws exactly this');
    expect(
      bg.computeLuminance(),
      lessThan(0.2),
      reason: 'dark on the dark theme',
    );
  });

  testWidgets('claudeFixtureRendersAtTerminalWidth', (tester) async {
    await show(tester);
    updates.add(const ScreenStart(200, 120));
    updates.add(ScreenBytes(1, fixture('claude-attach.raw')));
    await tester.pump();
    await tester.pump();
    final t = terminalOf(tester);
    expect(t.viewWidth, 200);
    expect(t.viewHeight, 120);
    for (var y = 0; y < t.buffer.lines.length; y++) {
      expect(
        t.buffer.lines[y].isWrapped,
        isFalse,
        reason: 'line $y wrapped at the phone width',
      );
    }
  });

  testWidgets('a_prompt_at_the_top_of_a_tall_screen_is_in_view', (
    tester,
  ) async {
    // A fresh shell on a 120-row terminal: its prompt is on row 1, the rest is empty.
    await show(tester);
    updates.add(const ScreenStart(200, 120));
    updates.add(
      ScreenBytes(1, Uint8List.fromList('\$ echo hi\r\nhi\r\n\$ '.codeUnits)),
    );
    await tester.pump();
    await tester.pump();
    final scroll = tester
        .widget<TerminalView>(find.byType(TerminalView))
        .scrollController!;
    expect(
      scroll.position.maxScrollExtent,
      greaterThan(0),
      reason: 'taller than the view',
    );
    expect(scroll.offset, 0, reason: 'the cursor row is at the top');
  });

  // Seen on the owner's phone: `less` on a long file pushed rows into the history in one
  // write, and its prompt on the last row stayed under the keys until a swipe.
  testWidgets('a_write_that_grows_the_history_still_shows_the_cursor_row', (
    tester,
  ) async {
    await show(tester, height: 300);
    updates.add(const ScreenStart(200, 60));
    updates.add(
      ScreenBytes(1, Uint8List.fromList('\$ less notes.md'.codeUnits)),
    );
    await tester.pump();
    await tester.pump();
    final lines = [for (var i = 0; i < 100; i++) 'line $i'].join('\r\n');
    updates.add(
      ScreenBytes(2, Uint8List.fromList('\r\n$lines\r\n(END)'.codeUnits)),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    // The keyboard closes: the view grows, and the cursor row must still show.
    await show(tester, height: 600);
    await tester.pump();
    await tester.pump();
    final t = terminalOf(tester);
    final p = tester
        .widget<TerminalView>(find.byType(TerminalView))
        .scrollController!
        .position;
    final line = (p.maxScrollExtent + p.viewportDimension) / t.buffer.height;
    final bottomOfCursorRow = (t.buffer.absoluteCursorY + 1) * line;
    expect(
      bottomOfCursorRow,
      lessThanOrEqualTo(p.pixels + p.viewportDimension + 0.5),
      reason: 'the (END) row is in view',
    );
  });

  // Seen on the owner's phone: claude draws in the alternate screen, where xterm turns a
  // swipe into arrow keys for the program, and this view sends none: nothing moved.
  testWidgets('a_full_screen_app_still_scrolls_with_a_swipe', (tester) async {
    await show(tester);
    updates.add(const ScreenStart(200, 120));
    final lines = [for (var i = 0; i < 120; i++) 'row $i'].join('\r\n');
    updates.add(
      ScreenBytes(
        1,
        Uint8List.fromList('\x1b[?1049h\x1b[2J\x1b[H$lines\x1b[H'.codeUnits),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(terminalOf(tester).isUsingAltBuffer, isFalse);
    final scroll = tester
        .widget<TerminalView>(find.byType(TerminalView))
        .scrollController!;
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    final before = scroll.offset;
    // From the middle of what shows: the terminal itself is wider than the phone.
    await tester.dragFrom(
      tester.getCenter(find.byType(LiveTerminal)),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(before), reason: 'the swipe scrolled');
    // Leaving the full screen app is drawn by the next redraw; nothing switches.
    updates.add(ScreenBytes(2, Uint8List.fromList('\x1b[?1049l'.codeUnits)));
    await tester.pump();
    await tester.pump();
    expect(terminalOf(tester).isUsingAltBuffer, isFalse);
  });

  // An agent at work redraws its spinner many times a second, with the cursor at the
  // bottom: a swipe up to read what came before must stay where it was put.
  testWidgets('a_swipe_up_stays_while_the_agent_keeps_drawing', (tester) async {
    await show(tester);
    updates.add(const ScreenStart(200, 120));
    final lines = [for (var i = 0; i < 119; i++) 'row $i'].join('\r\n');
    updates.add(ScreenBytes(1, Uint8List.fromList('$lines\r\n> '.codeUnits)));
    await tester.pump();
    await tester.pump();
    final scroll = tester
        .widget<TerminalView>(find.byType(TerminalView))
        .scrollController!;
    expect(
      scroll.offset,
      scroll.position.maxScrollExtent,
      reason: 'at the cursor',
    );
    await tester.dragFrom(
      tester.getCenter(find.byType(LiveTerminal)),
      const Offset(0, 300),
    );
    await tester.pumpAndSettle();
    final read = scroll.offset;
    expect(read, lessThan(scroll.position.maxScrollExtent));
    for (var i = 2; i < 6; i++) {
      updates.add(
        ScreenBytes(i, Uint8List.fromList('\x1b[120;1H> spin $i'.codeUnits)),
      );
      await tester.pump();
      await tester.pump();
    }
    expect(scroll.offset, read, reason: 'the redraws left the view alone');
  });

  testWidgets('a_swipe_holds_while_the_agent_draws_under_the_finger', (
    tester,
  ) async {
    await show(tester);
    updates.add(const ScreenStart(200, 120));
    final lines = [for (var i = 0; i < 119; i++) 'row $i'].join('\r\n');
    updates.add(ScreenBytes(1, Uint8List.fromList('$lines\r\n> '.codeUnits)));
    await tester.pump();
    await tester.pump();
    final scroll = tester
        .widget<TerminalView>(find.byType(TerminalView))
        .scrollController!;
    final g = await tester.startGesture(
      tester.getCenter(find.byType(LiveTerminal)),
    );
    for (var i = 2; i < 8; i++) {
      await g.moveBy(const Offset(0, 60));
      updates.add(
        ScreenBytes(i, Uint8List.fromList('\x1b[120;1H> spin $i'.codeUnits)),
      );
      await tester.pump();
      await tester.pump();
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(
      scroll.offset,
      lessThan(scroll.position.maxScrollExtent - 200),
      reason: 'the writes during the swipe did not pull it back',
    );
  });

  testWidgets('scrolling_back_to_the_cursor_follows_it_again', (tester) async {
    await show(tester);
    updates.add(const ScreenStart(200, 120));
    final lines = [for (var i = 0; i < 119; i++) 'row $i'].join('\r\n');
    updates.add(ScreenBytes(1, Uint8List.fromList('$lines\r\n> '.codeUnits)));
    await tester.pump();
    await tester.pump();
    final scroll = tester
        .widget<TerminalView>(find.byType(TerminalView))
        .scrollController!;
    final center = tester.getCenter(find.byType(LiveTerminal));
    await tester.dragFrom(center, const Offset(0, 300));
    await tester.pumpAndSettle();
    await tester.dragFrom(center, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(scroll.offset, scroll.position.maxScrollExtent);
    // A clear and a prompt at the top: followed again, the view goes to it.
    updates.add(
      ScreenBytes(2, Uint8List.fromList('\x1b[2J\x1b[H> '.codeUnits)),
    );
    await tester.pump();
    await tester.pump();
    expect(scroll.offset, 0, reason: 'following the cursor again');
  });

  test('only_the_alternate_screen_modes_are_dropped', () {
    expect(dropAltScreen('a\x1b[?1049hb'), 'ab');
    expect(dropAltScreen('\x1b[?1049;25l'), '\x1b[?25l');
    expect(dropAltScreen('\x1b[?25;47h'), '\x1b[?25h');
    expect(dropAltScreen('\x1b[?2004h'), '\x1b[?2004h');
  });

  testWidgets('an_alternate_screen_switch_split_in_two_still_scrolls', (
    tester,
  ) async {
    await show(tester);
    updates.add(const ScreenStart(200, 120));
    final lines = [for (var i = 0; i < 120; i++) 'row $i'].join('\r\n');
    updates.add(ScreenBytes(1, Uint8List.fromList('\x1b[?10'.codeUnits)));
    await tester.pump();
    await tester.pump();
    updates.add(
      ScreenBytes(2, Uint8List.fromList('49h\x1b[2J\x1b[H$lines'.codeUnits)),
    );
    await tester.pump();
    await tester.pump();
    expect(terminalOf(tester).isUsingAltBuffer, isFalse);
  });

  // A phone set to large text made every cell wider than the fit allowed for: the right
  // side of the screen was cut off.
  testWidgets('the_phone_text_size_does_not_widen_the_cells', (tester) async {
    await show(tester, textScaler: const TextScaler.linear(1.15));
    updates.add(const ScreenStart(60, 30));
    await tester.pump();
    final view = tester.widget<TerminalView>(find.byType(TerminalView));
    expect(view.textScaler, TextScaler.noScaling);
  });

  test('every_fallback_font_is_bundled', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final family in terminalFallbackFonts) {
      expect(pubspec, contains('family: $family'));
    }
    // Claude Code's bullet and tool corner, a spinner, a check and braille: in no
    // monospace font the app ships, so each needs a fallback.
    expect(
      terminalFallbackFonts,
      containsAll(['Noto Sans Symbols 2', 'Noto Sans Symbols']),
    );
  });

  group('the terminal font size', () {
    const ratio = 0.6001;

    test('fits_the_width_in_whole_device_pixels', () {
      for (final dpr in [1.0, 2.0, 2.625, 3.0, 3.5]) {
        for (final cols in [80, 120, 200]) {
          final size = terminalFontSize(
            width: 412,
            cols: cols,
            ratio: ratio,
            dpr: dpr,
          );
          final cell = size * ratio * dpr;
          expect(
            cell,
            closeTo(cell.roundToDouble(), 1e-6),
            reason: '$dpr $cols',
          );
          // Too many columns for a readable size: the smallest one, scrolled across.
          if ((412 * dpr / cols).floor() >= (7 * ratio * dpr).ceil()) {
            expect(size * ratio * cols, lessThanOrEqualTo(412 + 1e-6));
          }
        }
      }
    });

    test('never_goes_below_the_smallest_readable_size', () {
      final size = terminalFontSize(
        width: 300,
        cols: 400,
        ratio: ratio,
        dpr: 3,
      );
      expect(size, greaterThanOrEqualTo(7));
      final cell = size * ratio * 3;
      expect(cell, closeTo(cell.roundToDouble(), 1e-6));
    });

    test('a_chosen_size_is_kept_near_and_snapped', () {
      final size = terminalFontSize(
        width: 412,
        cols: 200,
        ratio: ratio,
        dpr: 2.625,
        chosen: 11,
      );
      expect(size, closeTo(11, 0.5));
      final cell = size * ratio * 2.625;
      expect(cell, closeTo(cell.roundToDouble(), 1e-6));
    });
  });

  testWidgets('a_set_terminal_font_overrides_the_fit', (tester) async {
    Tk.terminalFont = 12;
    addTearDown(() => Tk.terminalFont = null);
    await show(tester);
    updates.add(const ScreenStart(200, 120));
    await tester.pump();
    await tester.pump();
    final view = tester.widget<TerminalView>(find.byType(TerminalView));
    expect(view.textStyle.fontSize, closeTo(12, 0.5), reason: 'snapped');
  });

  testWidgets('a_narrower_desk_keeps_each_drawn_row_on_its_row', (
    tester,
  ) async {
    await show(tester);
    updates.add(const ScreenStart(80, 3));
    final wide = 'a' * 70;
    updates.add(
      ScreenBytes(1, Uint8List.fromList('$wide\r\nrow2\r\nrow3'.codeUnits)),
    );
    await tester.pump();
    await tester.pump();
    updates.add(const ScreenResized(40, 3));
    await tester.pump();
    final b = terminalOf(tester).buffer;
    String row(int y) => b.lines[b.scrollBack + y].getText().trimRight();
    // The program redraws itself at the new size; a rewrap would push row2 down
    // under the overflow of row 1 and leave it there for any cell not redrawn.
    expect(row(0), 'a' * 40, reason: 'row 1 stays row 1, cut at the new width');
    expect(row(1), 'row2');
    expect(row(2), 'row3');
  });

  testWidgets('the_history_above_the_screen_can_be_scrolled_up_to', (
    tester,
  ) async {
    await show(tester);
    updates.add(const ScreenStart(80, 24));
    updates.add(ScreenHistory([for (var i = 0; i < 100; i++) 'old $i']));
    // The attach's redraw: the screen alone.
    updates.add(
      ScreenBytes(1, Uint8List.fromList('\x1b[H\x1b[2Jscreen top'.codeUnits)),
    );
    await tester.pump();
    await tester.pump();
    final b = terminalOf(tester).buffer;
    expect(b.scrollBack, greaterThanOrEqualTo(100));
    expect(b.lines[0].getText().trimRight(), 'old 0');
    expect(b.lines[b.scrollBack].getText().trimRight(), 'screen top');
    final scroll = tester
        .widget<TerminalView>(find.byType(TerminalView))
        .scrollController!;
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    await tester.dragFrom(
      tester.getCenter(find.byType(LiveTerminal)),
      const Offset(0, 300),
    );
    await tester.pumpAndSettle();
    expect(scroll.offset, lessThan(scroll.position.maxScrollExtent));
  });

  testWidgets('resizeChangesBufferNotRemote', (tester) async {
    final link = FakeLink();
    link.handlers['screen.subscribe'] = (_) => {
      'sub': 's1',
      'cols': 80,
      'rows': 24,
    };
    link.handlers['screen.unsubscribe'] = (_) => {};
    final client = PocketdClient(link);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(400, 800)),
          child: SizedBox(
            width: 400,
            height: 800,
            child: LiveTerminal(
              updates: client.screen('t1'),
              paused: false,
              onHash: hashes.add,
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    link.notify('screen.resize', {'sub': 's1', 'cols': 100, 'rows': 30});
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    final t = terminalOf(tester);
    expect((t.viewWidth, t.viewHeight), (100, 30));
    expect(link.calls.map((c) => c.$1), ['screen.read', 'screen.subscribe']);
  });

  testWidgets('hashOnlyAfterItsBytes', (tester) async {
    await show(tester);
    updates.add(const ScreenStart(60, 30));
    updates.add(ScreenBytes(3, Uint8List.fromList('abc'.codeUnits)));
    await tester.pump();
    await tester.pump();
    updates.add(const ScreenHash(5, 'h5'));
    await tester.pump();
    expect(
      hashes.whereType<String>(),
      isEmpty,
      reason: 'bytes 4-5 are not applied yet',
    );
    updates.add(ScreenBytes(5, Uint8List.fromList('de'.codeUnits)));
    await tester.pump();
    await tester.pump();
    expect(hashes.whereType<String>(), ['h5']);
  });

  testWidgets('resetDropsHash', (tester) async {
    await show(tester);
    updates.add(const ScreenStart(60, 30));
    updates.add(ScreenBytes(1, Uint8List.fromList('abc'.codeUnits)));
    updates.add(const ScreenHash(1, 'h1'));
    await tester.pump();
    await tester.pump();
    expect(hashes.whereType<String>(), ['h1']);
    updates.add(const ScreenReset('lagged'));
    await tester.pump();
    expect(hashes.last, isNull);
  });

  testWidgets('newStreamStartsCountingAgain', (tester) async {
    await show(tester);
    updates.add(const ScreenStart(60, 30));
    updates.add(ScreenBytes(5000, Uint8List.fromList('abc'.codeUnits)));
    await tester.pump();
    await tester.pump();
    final next = StreamController<ScreenUpdate>();
    addTearDown(next.close);
    updates = next;
    await show(tester);
    hashes.clear();
    next.add(const ScreenStart(60, 30));
    next.add(const ScreenHash(1, 'h1'));
    await tester.pump();
    await tester.pump();
    expect(
      hashes.whereType<String>(),
      isEmpty,
      reason: 'seq 1 of the new stream is not drawn yet',
    );
    next.add(ScreenBytes(1, Uint8List.fromList('x'.codeUnits)));
    await tester.pump();
    await tester.pump();
    expect(hashes.last, 'h1');
  });

  testWidgets('resetGivesAFreshTerminal', (tester) async {
    await show(tester);
    updates.add(const ScreenStart(60, 30));
    updates.add(ScreenBytes(1, Uint8List.fromList('\x1b[41mAB'.codeUnits)));
    await tester.pump();
    await tester.pump();
    expect(terminalOf(tester).buffer.lines[0].getBackground(0), isNot(0));
    updates.add(const ScreenReset('slow'));
    await tester.pump();
    updates.add(ScreenBytes(1, Uint8List.fromList('\x1b[H\x1b[2J'.codeUnits)));
    await tester.pump();
    await tester.pump();
    final t = terminalOf(tester);
    expect((t.viewWidth, t.viewHeight), (60, 30));
    expect(t.buffer.lines[0].getBackground(0), 0);
    expect(t.buffer.lines[0].getBackground(1), 0);
  });

  testWidgets('resetSaysTooFast', (tester) async {
    await show(tester);
    updates.add(const ScreenStart(60, 30));
    await tester.pump();
    const note = 'Too fast to show - showing the latest screen';
    expect(find.text(note), findsNothing);
    updates.add(const ScreenReset('slow'));
    await tester.pump();
    expect(find.text(note), findsOneWidget);
    updates.add(ScreenBytes(1, Uint8List.fromList('abc'.codeUnits)));
    updates.add(const ScreenHash(1, 'h1'));
    await tester.pump();
    await tester.pump();
    expect(find.text(note), findsNothing, reason: 'a hash arrived');
  });

  testWidgets('pausedDimsAndSaysOffline', (tester) async {
    await show(tester, paused: true);
    updates.add(const ScreenStart(60, 30));
    await tester.pump();
    expect(find.text('Offline - showing the last screen'), findsOneWidget);
    expect(hashes.last, isNull);
    final dim = tester.widget<Opacity>(
      find.descendant(
        of: find.byType(LiveTerminal),
        matching: find.byType(Opacity),
      ),
    );
    expect(dim.opacity, lessThan(1));
  });
}
