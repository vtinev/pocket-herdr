import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/ui/chat/widgets/screen_text.dart';

void main() {
  test('blank_edges_and_trailing_spaces_go', () {
    expect(tidyScreen('\n\n  a   \nb  \n\n\n'), ['  a', 'b']);
  });

  test('a_full_width_rule_is_cut_to_the_text_it_frames', () {
    final rule = '─' * 200;
    expect(tidyScreen('$rule\n mcp servers\n$rule'), [
      '─' * 12,
      ' mcp servers',
      '─' * 12,
    ]);
  });

  test('a_screen_that_is_only_rules_keeps_them', () {
    expect(tidyScreen('────'), ['────']);
  });

  test('rules_split_the_screen_into_blocks_drawn_as_dividers', () {
    // null is a divider: a rule drawn as text wraps on a narrow screen.
    expect(screenBlocks(['─' * 50, 'a', 'b', '────', 'c']), [
      null,
      'a\nb',
      null,
      'c',
    ]);
  });

  test('text_shrinks_to_fit_the_widest_line_but_not_below_legible', () {
    // A mono cell is ~0.6 of the font size wide.
    expect(fitFontSize(width: 360, columns: 40), 12);
    expect(fitFontSize(width: 360, columns: 60), closeTo(10, 0.01));
    expect(fitFontSize(width: 360, columns: 200), 9);
  });

  test('blank_rows_inside_a_screen_collapse_to_one', () {
    // A 120-row terminal with a menu at the top and the input at the bottom: the
    // empty rows between were a phone-high gap in the panel.
    final screen = ['menu', ...List.filled(90, ''), 'input', '', '', 'hint'];
    expect(tidyScreen(screen.join('\n')), ['menu', '', 'input', '', 'hint']);
  });
}
