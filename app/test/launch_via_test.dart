import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/repositories/launch_repository.dart';
import 'package:pocket_herdr/data/wire/launch.dart';

import 'support/home_fakes.dart';

void main() {
  test('hello_says_where_new_agents_start', () {
    expect(LaunchVia.fromHello(null), LaunchVia.hc);
    expect(LaunchVia.fromHello({'pocketd_version': '0.1.0'}), LaunchVia.hc);
    expect(LaunchVia.fromHello({'launch': 'hc'}), LaunchVia.hc);
    expect(LaunchVia.fromHello({'launch': 'tmux'}), LaunchVia.tmux);
    expect(LaunchVia.fromHello({'launch': null}), LaunchVia.none);
    expect(LaunchVia.fromHello({'launch': 'zellij'}), LaunchVia.none);
  });

  test('the_launch_repository_reads_it_from_the_machines_link', () {
    final feed = FakeFeed();
    final link = feed.add('m1');
    final launch = LaunchRepository(feed: feed);
    expect(launch.via('m1'), LaunchVia.hc, reason: 'no hello yet');
    link.hello = {'launch': 'tmux'};
    expect(launch.via('m1'), LaunchVia.tmux);
    link.hello = {'launch': null};
    expect(launch.via('m1'), LaunchVia.none);
    expect(launch.via('nowhere'), LaunchVia.hc);
  });
}
