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
      '/home/u/reports/Скрито LED осветление за перде.html',
      '~/My notes.md',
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
      '/bin/sh -c run.sh',
      '/home/u/my folder',
      'Phase.working',
      '',
    ]) {
      expect(looksLikePath(c), isFalse, reason: c);
    }
  });

  test('links_to_files_give_their_path_and_web_links_none', () {
    expect(
      linkedPath('file:///home/u/r/%D0%A1%20LED%20x.html'),
      '/home/u/r/С LED x.html',
    );
    expect(linkedPath('file:///home/u/r/С%20LED.html'), '/home/u/r/С LED.html');
    expect(linkedPath('/w/a%20b.html'), '/w/a b.html');
    expect(linkedPath('reports/a.html'), 'reports/a.html');
    expect(linkedPath('https://x.dev/a.html'), isNull);
    expect(linkedPath('mailto:a@b.c'), isNull);
    expect(linkedPath('file://host/x.html'), isNull);
    expect(linkedPath('%zz.md'), isNull);
  });

  test('relative_paths_resolve_against_the_agents_folder', () {
    expect(resolvePath('lib/a.dart', '/w/p'), '/w/p/lib/a.dart');
    expect(resolvePath('./a.dart', '/w/p/'), '/w/p/a.dart');
    expect(resolvePath('/abs/x', '/w/p'), '/abs/x');
    expect(resolvePath('~/x', '/w/p'), '~/x');
    expect(resolvePath('../b.md', '/w/p'), '/w/b.md');
  });
}
