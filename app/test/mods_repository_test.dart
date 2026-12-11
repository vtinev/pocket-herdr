import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/repositories/mods_repository.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/wire/mods.dart';

import 'support/home_fakes.dart';

void main() {
  FakeFeed feed(LinkState state) {
    final f = FakeFeed();
    f.add('m1', state: state).handlers['mods.run'] = (_) => {
      'blocks': {
        'strip': {'text': 'ok', 'tone': 'ok'},
      },
    };
    return f;
  }

  test('a_run_while_the_machine_reconnects_waits_for_it', () async {
    // A widget tap opens the app with its links closed: the mod page runs at once.
    final f = feed(LinkState.connecting);
    final run = ModsRepository(feed: f).run('m1', 'quota');
    await pumpEventQueue();
    f.setState('m1', LinkState.ready);
    expect((await run).strip?.text, 'ok');
  });

  test('a_machine_that_fails_to_connect_still_says_so', () async {
    final f = feed(LinkState.connecting);
    final run = ModsRepository(feed: f).run('m1', 'quota');
    await pumpEventQueue();
    f.setState('m1', LinkState.closed);
    await expectLater(
      run,
      throwsA(
        isA<ModException>().having((e) => e.kind, 'kind', ModErrorKind.offline),
      ),
    );
  });
}
