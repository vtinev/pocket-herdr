import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/ui/chat/model_label.dart';

void main() {
  test('claude_ids_read_as_family_and_version', () {
    expect(modelLabel('claude-opus-5-5'), 'Opus 5.5');
    expect(modelLabel('claude-sonnet-4-5-20250929'), 'Sonnet 4.5');
    expect(modelLabel('claude-haiku-5-5[1m]'), 'Haiku 5.5');
    expect(modelLabel('claude-3-5-sonnet-20241022'), 'Sonnet 3.5');
    expect(modelLabel('claude-opus-4'), 'Opus 4');
  });

  test('other_ids_are_shown_as_they_are', () {
    expect(modelLabel('gpt-5.6-sol'), 'gpt-5.6-sol');
    expect(modelLabel('gpt-5-codex'), 'gpt-5-codex');
  });
}
