import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/repositories/project_info_repository.dart';
import 'package:pocketdevdesk/data/services/cache_store.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/wire/project_info.dart';
import 'package:pocketdevdesk/ui/home/home_screen.dart';
import 'package:pocketdevdesk/ui/home/home_view_model.dart';
import 'package:pocketdevdesk/ui/projects/projects_screen.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/projects/projects_view_model.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:pocketdevdesk/ui/projects/project_logo.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/home_fakes.dart';

/// A 1x1 PNG.
const png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

class FakeInfo implements ProjectInfoBackend {
  FakeInfo(this.info);
  final ProjectInfo? info;
  @override
  ProjectInfo? cached(String machineId, String path) => null;
  @override
  Future<ProjectInfo?> load(String machineId, String path) async => info;
  @override
  Stream<String> get machineReady => const Stream.empty();
}

class MemoryLogos implements LogoStore {
  final stored = <String, ({Uint8List logo, String name})>{};
  @override
  Future<Map<String, ({Uint8List logo, String name})>> loadAll() async => {
    ...stored,
  };
  @override
  Future<void> save(String key, Uint8List logo, String name) async =>
      stored[key] = (logo: logo, name: name);
  @override
  Future<void> remove(String key) async => stored.remove(key);
}

Future<void> show(WidgetTester tester, ProjectInfo? info) async {
  final vm = ProjectsViewModel(
    source: FakeSource([onMachine('m1', agent('t1', cwd: '/w/app'))]),
  )..start();
  addTearDown(vm.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: PocketTheme.current(),
      home: ProjectsScreen(
        viewModel: vm,
        info: FakeInfo(info),
        onOpenAgent: (_) {},
        onFiles: (_) {},
        onNewAgent: (_) {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  late FakeFeed feed;
  late var now = DateTime(2026, 1, 1);
  late int calls;
  setUp(() {
    now = DateTime(2026, 1, 1);
    calls = 0;
    feed = FakeFeed();
    feed.add('m1').handlers['project.info'] = (_) {
      calls++;
      return {'branch': 'main', 'ahead': 1, 'behind': 0, 'logo': png};
    };
  });
  ProjectInfoRepository repo() =>
      ProjectInfoRepository(feed: feed, clock: () => now);

  test('info_is_asked_once_and_cached', () async {
    final r = repo();
    final both = await Future.wait([r.load('m1', '/w'), r.load('m1', '/w')]);
    await r.load('m1', '/w');
    expect(calls, 1);
    expect(both.first?.branch, 'main');
    expect(both.first?.logo, isNotNull);
    expect(r.cached('m1', '/w')?.branchLabel, 'main ↑1');
  });

  test('it_is_asked_again_after_ten_minutes', () async {
    final r = repo();
    await r.load('m1', '/w');
    now = now.add(const Duration(minutes: 9, seconds: 59));
    await r.load('m1', '/w');
    expect(calls, 1);
    now = now.add(const Duration(seconds: 2));
    await r.load('m1', '/w');
    expect(calls, 2);
  });

  test('a_failure_is_quiet_and_not_retried_at_once', () async {
    feed.fakeLinks['m1']!.handlers['project.info'] = (_) {
      calls++;
      throw const RpcException(-32602, 'nope');
    };
    final r = repo();
    expect(await r.load('m1', '/w'), isNull);
    expect(await r.load('m1', '/w'), isNull);
    expect(calls, 1);
    expect(r.cached('m1', '/w'), isNull);
    now = now.add(const Duration(minutes: 11));
    await r.load('m1', '/w');
    expect(calls, 2);
  });

  test('a_failure_keeps_what_was_known', () async {
    final r = repo();
    await r.load('m1', '/w');
    feed.fakeLinks['m1']!.handlers['project.info'] = (_) {
      calls++;
      throw const RpcException(-32000, 'blip');
    };
    now = now.add(const Duration(minutes: 11));
    expect((await r.load('m1', '/w'))?.branch, 'main');
    expect(calls, 2);
    now = now.add(const Duration(minutes: 9));
    expect((await r.load('m1', '/w'))?.branch, 'main');
    expect(r.cached('m1', '/w')?.branch, 'main');
    expect(calls, 2, reason: 'not asked again within ten minutes');
  });

  test('an_offline_machine_gives_what_was_known_and_asks_nothing', () async {
    final r = repo();
    await r.load('m1', '/w');
    feed.setState('m1', LinkState.closed);
    now = now.add(const Duration(hours: 1));
    expect((await r.load('m1', '/w'))?.branch, 'main');
    expect(await r.load('m1', '/other'), isNull);
    expect(calls, 1);
  });

  test('a_bad_logo_or_missing_fields_do_not_break_decoding', () {
    final i = ProjectInfo.fromJson({'logo': '!!not base64!!'});
    expect(i.logo, isNull);
    expect(i.branchLabel, isNull);
    expect(base64Decode(png), isNotEmpty);
  });

  testWidgets('a_project_shows_its_logo_and_branch', (tester) async {
    await show(
      tester,
      ProjectInfo(branch: 'main', ahead: 2, behind: 0, logo: base64Decode(png)),
    );
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('main ↑2'), findsOneWidget);
  });

  testWidgets('an_agent_card_names_its_branch', (tester) async {
    final m = HomeViewModel(
      source: sourceOf([onMachine('m1', agent('t1', cwd: '/w/app'))]),
      prefs: MemoryPrefs(),
      toasts: Toasts(),
    );
    await m.load();
    addTearDown(m.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: HomeScreen(
          viewModel: m,
          onOpen: (_) {},
          info: FakeInfo(const ProjectInfo(branch: 'feat/x', ahead: 1)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('app · feat/x ↑1 · '), findsOneWidget);
  });

  testWidgets('without_a_logo_the_initial_shows', (tester) async {
    await show(tester, const ProjectInfo(branch: 'main'));
    expect(find.byType(Image), findsNothing);
    expect(find.text('A'), findsOneWidget);
    expect(find.text('main'), findsOneWidget);
  });

  testWidgets('ahead_and_behind_show_together', (tester) async {
    await show(tester, const ProjectInfo(branch: 'main', ahead: 2, behind: 3));
    expect(find.text('main ↑2 ↓3'), findsOneWidget);
  });

  testWidgets('behind_shows_when_it_is_not_zero', (tester) async {
    await show(tester, const ProjectInfo(branch: 'dev', ahead: 0, behind: 3));
    expect(find.text('dev ↓3'), findsOneWidget);
  });

  testWidgets('a_logo_is_decoded_at_its_display_size', (tester) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: ProjectLogo(
          info: ProjectInfo(logo: base64Decode(png)),
          name: 'zed',
          size: 24,
        ),
      ),
    );
    final provider = tester.widget<Image>(find.byType(Image)).image;
    expect(provider, isA<ResizeImage>());
    expect((provider as ResizeImage).width, 72);
  });

  testWidgets('a_broken_image_falls_back_to_the_initial', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: ProjectLogo(
          info: ProjectInfo(logo: base64Decode('AAAA')),
          name: 'zed',
          size: 24,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Z'), findsOneWidget);
  });

  testWidgets('an_svg_logo_is_drawn_as_svg', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: ProjectLogo(
          info: ProjectInfo(
            logo: utf8.encode(
              '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 8 8">'
              '<rect width="8" height="8" fill="#f00"/></svg>',
            ),
            logoName: 'public/favicon.svg',
          ),
          name: 'zed',
          size: 24,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SvgPicture), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(find.text('Z'), findsNothing);
  });

  testWidgets('a_broken_svg_logo_shows_the_initial', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: ProjectLogo(
          info: ProjectInfo(
            logo: utf8.encode('this is not svg'),
            logoName: 'favicon.svg',
          ),
          name: 'zed',
          size: 24,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Z'), findsOneWidget);
  });

  testWidgets('a_project_shows_its_logo_once_its_machine_connects', (
    tester,
  ) async {
    final f = FakeFeed();
    f.add('m1', state: LinkState.connecting).handlers['project.info'] = (_) => {
      'branch': 'main',
      'ahead': 2,
      'behind': 0,
      'logo': png,
    };
    final vm = ProjectsViewModel(
      source: FakeSource([onMachine('m1', agent('t1', cwd: '/w/app'))]),
    )..start();
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: ProjectsScreen(
          viewModel: vm,
          info: ProjectInfoRepository(feed: f),
          onOpenAgent: (_) {},
          onFiles: (_) {},
          onNewAgent: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('main ↑2'), findsNothing);
    f.setState('m1', LinkState.ready);
    await tester.pumpAndSettle();
    expect(find.text('main ↑2'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
  });

  test(
    'a_fetched_logo_is_stored_and_paints_after_a_cold_start_offline',
    () async {
      final logos = MemoryLogos();
      await ProjectInfoRepository(
        feed: feed,
        logos: logos,
        clock: () => now,
      ).load('m1', '/w');
      expect(logos.stored.length, 1);
      // Next start: the machine is not connected yet.
      feed.setState('m1', LinkState.connecting);
      final cold = ProjectInfoRepository(feed: feed, logos: logos);
      await cold.warm();
      expect(cold.cached('m1', '/w')?.logo, base64Decode(png));
      expect(cold.cached('m1', '/w')?.branch, isNull);
      expect((await cold.load('m1', '/w'))?.logo, isNotNull);
      expect(calls, 1);
      // Connected: the stored logo is due, so the branch is fetched at once.
      feed.setState('m1', LinkState.ready);
      expect((await cold.load('m1', '/w'))?.branch, 'main');
      expect(calls, 2);
    },
  );

  test('a_folder_that_lost_its_logo_loses_the_stored_one', () async {
    final logos = MemoryLogos();
    final r = ProjectInfoRepository(feed: feed, logos: logos, clock: () => now);
    await r.load('m1', '/w');
    feed.fakeLinks['m1']!.handlers['project.info'] = (_) => {'branch': 'main'};
    now = now.add(const Duration(minutes: 11));
    await r.load('m1', '/w');
    expect(logos.stored, isEmpty);
  });

  testWidgets('a_stored_logo_shows_offline_and_the_branch_follows', (
    tester,
  ) async {
    final f = FakeFeed();
    f.add('m1', state: LinkState.connecting).handlers['project.info'] = (_) => {
      'branch': 'main',
      'ahead': 2,
      'behind': 0,
      'logo': png,
    };
    final logos = MemoryLogos()
      ..stored['m1\u0000/w/app'] = (logo: base64Decode(png), name: 'a.png');
    final repo = ProjectInfoRepository(feed: f, logos: logos);
    await repo.warm();
    final vm = ProjectsViewModel(
      source: FakeSource([onMachine('m1', agent('t1', cwd: '/w/app'))]),
    )..start();
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: ProjectsScreen(
          viewModel: vm,
          info: repo,
          onOpenAgent: (_) {},
          onFiles: (_) {},
          onNewAgent: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsWidgets);
    expect(find.text('main ↑2'), findsNothing);
    f.setState('m1', LinkState.ready);
    await tester.pumpAndSettle();
    expect(find.text('main ↑2'), findsOneWidget);
  });
}
