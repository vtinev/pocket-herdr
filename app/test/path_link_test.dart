import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/ui/files/path_link.dart';

void main() {
  test('paths_and_file_names_look_like_paths', () {
    for (final p in [
      '/etc/hosts',
      '~/notes.md',
      'lib/main.dart',
      'README.md',
      './tool/dev-apk.sh',
    ]) {
      expect(looksLikePath(p), isTrue, reason: p);
    }
  });

  test('code_and_commands_do_not', () {
    for (final c in [
      'cargo build',
      'x = 1',
      'foo()',
      'v1.2',
      'https://example.com/a',
      'a/b c',
      'Phase.working',
      '',
    ]) {
      expect(looksLikePath(c), isFalse, reason: c);
    }
  });

  test('relative_paths_resolve_against_the_agents_folder', () {
    expect(resolvePath('lib/a.dart', '/w/p'), '/w/p/lib/a.dart');
    expect(resolvePath('./a.dart', '/w/p/'), '/w/p/a.dart');
    expect(resolvePath('/abs/x', '/w/p'), '/abs/x');
    expect(resolvePath('~/x', '/w/p'), '~/x');
    expect(resolvePath('../b.md', '/w/p'), '/w/b.md');
  });
}
