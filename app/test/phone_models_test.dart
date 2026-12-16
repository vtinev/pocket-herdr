import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/services/ai_service.dart';
import 'package:pocketdevdesk/data/services/local_ai.dart';
import 'package:pocketdevdesk/ui/ai/ai.dart';
import 'package:pocketdevdesk/ui/mods/mods_controller.dart';
import 'package:pocketdevdesk/ui/settings/settings_screen.dart';
import 'package:pocketdevdesk/ui/theme/theme_controller.dart';

import 'support/home_fakes.dart';
import 'support/mods_fakes.dart';

/// Android's download manager, played by hand: each status read returns the next step.
class _FakePhone implements LocalAi {
  _FakePhone(this.dir);

  final String dir;
  final steps = <ModelDownload?>[];
  final cancelled = <int>[];
  PhoneModel? started;
  int downloads = 0;
  Completer<void>? gate;
  bool engine = false;
  int engineInstalls = 0;

  @override
  Future<void> installEngine() async {
    engineInstalls++;
    engine = true;
  }

  @override
  Future<void> removeEngine() async => engine = false;

  @override
  Future<void> warm(String modelPath) async {}

  @override
  Future<String?> modelsDir() async => dir;

  @override
  Future<int> download(PhoneModel model) async {
    started = model;
    downloads++;
    await gate?.future;
    return 7;
  }

  @override
  Future<ModelDownload?> downloadStatus(int id) async {
    final s = steps.isEmpty ? null : steps.removeAt(0);
    if (s?.status == 'done') {
      File('$dir/${started!.file}').writeAsStringSync('x');
    }
    return s;
  }

  @override
  Future<void> cancelDownload(int id) async => cancelled.add(id);

  @override
  Future<LocalAiStatus> status() async => LocalAiStatus(
    nano: NanoStatus.unavailable,
    liteRtSupported: true,
    engineReady: engine,
  );

  @override
  Future<void> downloadNano() async {}

  @override
  Future<String> prompt({
    required String backend,
    required String system,
    required String user,
    String? modelPath,
  }) async => '';

  @override
  Future<void> unload() async {}
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('models'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<AiSettings> open(WidgetTester tester, _FakePhone phone) async {
    final prefs = MemoryPrefs();
    final ai = AiSettings(prefs: prefs);
    await ai.select(AiModel.phoneLiteRt);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          theme: ThemeController(prefs: prefs),
          ai: ai,
          localAi: phone,
          mods: ModsController(
            backend: FakeMods(),
            prefs: prefs,
            machines: () => const [],
          ),
        ),
      ),
    );
    final row = find.byKey(const Key('ai-litert-model'));
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    return ai;
  }

  testWidgets('a listed model downloads with progress, then is the one used', (
    tester,
  ) async {
    final phone = _FakePhone(dir.path);
    final ai = await open(tester, phone);
    final qwen = PhoneModel.all.firstWhere((m) => m.file.startsWith('Qwen3'));

    phone.steps.addAll([
      const ModelDownload(status: 'running', bytes: 50, total: 100),
      const ModelDownload(status: 'paused', bytes: 50, total: 100, reason: 3),
      const ModelDownload(status: 'done', bytes: 100, total: 100),
    ]);
    final row = find.byKey(Key('phone-model-${qwen.file}'));
    await tester.tap(find.descendant(of: row, matching: find.text('Download')));
    await tester.pump();
    await tester.pump();
    expect(phone.started, qwen);
    expect(
      phone.engineInstalls,
      1,
      reason: 'the first model brings the engine',
    );
    expect(find.text('On this phone · runs every open model'), findsOneWidget);
    expect(ai.download?.file, qwen.file);
    expect(find.text('50%'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Waiting for Wi-Fi'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(ai.download, isNull);
    expect(ai.liteRtModelPath, '${dir.path}/${qwen.file}');

    // Deleting the model in use frees the space and clears the choice.
    await tester.tap(find.byTooltip('Delete from the phone'));
    await tester.pumpAndSettle();
    expect(File('${dir.path}/${qwen.file}').existsSync(), isFalse);
    expect(ai.liteRtModelPath, isNull);
  });

  testWidgets('a failed download says why and leaves nothing behind', (
    tester,
  ) async {
    final phone = _FakePhone(dir.path);
    final ai = await open(tester, phone);
    phone.steps.add(
      const ModelDownload(status: 'failed', bytes: 0, total: 0, reason: 1006),
    );
    await tester.tap(find.text('Download').first);
    await tester.pumpAndSettle();
    expect(find.text('Not enough free space on the phone'), findsOneWidget);
    expect(phone.cancelled, [7]);
    expect(ai.download, isNull);
    expect(ai.liteRtModelPath, isNull);
  });

  test('only the listed models run on the GPU', () {
    final dir = '/data/models';
    for (final m in PhoneModel.all) {
      expect(PhoneModel.gpuTested('$dir/${m.file}'), isTrue, reason: m.file);
    }
    // The int8 Qwen file of 0.17.0 answered garbage on the GPU; imports are unknown.
    expect(PhoneModel.gpuTested('$dir/Qwen3-0.6B.litertlm'), isFalse);
    expect(PhoneModel.gpuTested('$dir/mine.task'), isFalse);
    expect(PhoneModel.gpuTested(null), isFalse);
  });

  test('a download that finished while nobody looked is picked up', () async {
    final phone = _FakePhone(dir.path)..started = PhoneModel.all.first;
    final ai = AiSettings(prefs: MemoryPrefs());
    await ai.setDownload((id: 7, file: PhoneModel.all.first.file));
    phone.steps.add(const ModelDownload(status: 'done', bytes: 1, total: 1));
    final r = await settleModelDownload(ai, phone);
    expect(r.error, isNull);
    expect(ai.download, isNull);
    expect(ai.liteRtModelPath, '${dir.path}/${PhoneModel.all.first.file}');

    // Nothing recorded: nothing is asked of the phone.
    expect((await settleModelDownload(ai, phone)).running, isNull);
  });

  test('a failed unseen download is cleared and says why', () async {
    final phone = _FakePhone(dir.path);
    final ai = AiSettings(prefs: MemoryPrefs());
    await ai.setDownload((id: 7, file: 'x.litertlm'));
    phone.steps.add(
      const ModelDownload(status: 'failed', bytes: 0, total: 0, reason: 1006),
    );
    final r = await settleModelDownload(ai, phone);
    expect(r.error, 'Not enough free space on the phone');
    expect(phone.cancelled, [7]);
    expect(ai.download, isNull);
  });

  test('an on-phone prompt first takes a finished download', () async {
    final phone = _FakePhone(dir.path)..started = PhoneModel.all.first;
    final ai = AiSettings(prefs: MemoryPrefs());
    await ai.setDownload((id: 7, file: PhoneModel.all.first.file));
    phone.steps.add(const ModelDownload(status: 'done', bytes: 1, total: 1));
    final service = AiService(
      remote: _NoRemote(),
      localAi: phone,
      settings: ai,
    );
    await service
        .summarize(machineId: 'm', terminal: 't', model: AiModel.phoneLiteRt)
        .catchError((_) => '');
    expect(ai.liteRtModelPath, '${dir.path}/${PhoneModel.all.first.file}');
  });

  test('importing never overwrites a model of the same name', () async {
    final src = File(
      '${Directory.systemTemp.createTempSync('src').path}/m.task',
    )..writeAsStringSync('new');
    addTearDown(() => src.parent.deleteSync(recursive: true));
    File('${dir.path}/m.task').writeAsStringSync('old');
    await expectLater(
      importModelFile(src.path, dir.path),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'A model with this name is already on the phone.',
        ),
      ),
    );
    expect(File('${dir.path}/m.task').readAsStringSync(), 'old');
  });

  testWidgets('a second tap on Download does not start a second download', (
    tester,
  ) async {
    final phone = _FakePhone(dir.path)..gate = Completer();
    await open(tester, phone);
    final button = find.text('Download').first;
    await tester.tap(button);
    await tester.tap(button, warnIfMissed: false);
    phone.gate!.complete();
    await tester.pumpAndSettle();
    expect(phone.downloads, 1);
  });
}

class _NoRemote implements AiRemoteBackend {
  @override
  dynamic noSuchMethod(Invocation i) => throw StateError('no remote');
}
