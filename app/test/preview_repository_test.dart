import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/repositories/preview_repository.dart';
import 'package:pocketdevdesk/data/services/link.dart';

import 'support/home_fakes.dart';

void main() {
  late FakeFeed feed;
  late MemoryPrefs prefs;
  late PreviewRepository r;

  setUp(() {
    feed = FakeFeed();
    prefs = MemoryPrefs();
    r = PreviewRepository(feed: feed, prefs: prefs);
  });

  test('ports_come_from_the_machines_pocketd', () async {
    feed.add('m1').handlers['preview.ports'] = (_) => {
      'ports': [
        {'port': 5173, 'address': '127.0.0.1', 'program': 'node', 'cwd': '/w'},
      ],
    };
    final ports = await r.ports('m1');
    expect(ports.single.port, 5173);
  });

  test('a_machine_without_a_link_says_so', () async {
    await expectLater(r.ports('nope'), throwsA(isA<PreviewException>()));
  });

  test('recent_ports_are_per_machine_newest_first_without_repeats', () async {
    for (final p in [3000, 5173, 8080, 3000, 4000, 4001, 4002]) {
      await r.remember('m1', p);
    }
    await r.remember('m2', 9000);
    expect(await r.recent('m1'), [4002, 4001, 4000, 3000, 8080]);
    expect(await r.recent('m2'), [9000]);
    expect(await r.recent('m3'), isEmpty);
  });

  test('a_damaged_saved_list_keeps_what_is_valid', () async {
    prefs.values['preview.recent.m1'] = '5173,x,,70000,3000';
    expect(await r.recent('m1'), [5173, 3000]);
  });
}
