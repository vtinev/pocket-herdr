import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/services/ai_service.dart';
import 'package:pocketdevdesk/data/services/cache_store.dart';
import 'package:pocketdevdesk/data/services/local_ai.dart';
import 'package:pocketdevdesk/data/wire/project_context.dart';
import 'package:pocketdevdesk/ui/ai/ai.dart';
import 'package:pocketdevdesk/ui/projects/project_ask_sheet.dart';
import 'package:pocketdevdesk/ui/projects/projects_view_model.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';

class _MemPrefs implements PrefStore {
  final _m = <String, String>{};
  @override
  Future<String?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String value) async => _m[key] = value;
}

class _FakeLocalAi implements LocalAi {
  bool shouldFail = false;
  @override
  Future<LocalAiStatus> status() async =>
      const LocalAiStatus(nano: NanoStatus.available, liteRtSupported: true);
  @override
  Future<void> downloadNano() async {}
  @override
  Future<String> prompt({
    required String backend,
    required String system,
    required String user,
    String? modelPath,
  }) async {
    if (shouldFail) throw StateError('model busy');
    return 'Uses **Flutter** and Rust.';
  }

  @override
  Future<String?> modelsDir() async => null;
  @override
  Future<int> download(PhoneModel model) async => 1;
  @override
  Future<ModelDownload?> downloadStatus(int id) async => null;
  @override
  Future<void> cancelDownload(int id) async {}

  @override
  Future<void> installEngine() async {}
  @override
  Future<void> removeEngine() async {}
  @override
  Future<void> warm(String modelPath) async {}

  @override
  Future<void> unload() async {}
}

class _FakeRemote implements AiRemoteBackend {
  @override
  Future<String> summarize(
    String machineId,
    String terminal, {
    required String cli,
    required String model,
  }) async => '';
  @override
  Future<String> transcript(
    String machineId,
    String terminal, {
    int maxChars = 12000,
  }) async => '';
  @override
  Future<ProjectContext> projectContext(
    String machineId,
    String path,
    String query, {
    int maxBytes = 16000,
  }) async => const ProjectContext(
    root: '/repo',
    tree: ['README.md'],
    docs: [],
    snippets: [],
    sources: ['README.md', 'lib/main.dart:10'],
  );
  @override
  Future<ProjectAnswer> projectAsk(
    String machineId,
    String path,
    String query, {
    required String cli,
    required String model,
  }) async => const ProjectAnswer(text: '', sources: []);
}

void main() {
  testWidgets('submits question, shows experimental pill, answer and sources', (
    tester,
  ) async {
    final ai = AiSettings(prefs: _MemPrefs());
    await ai.select(AiModel.phoneNano);
    final local = _FakeLocalAi();
    final svc = AiService(remote: _FakeRemote(), localAi: local, settings: ai);
    const project = Project(
      machineId: 'm1',
      machineName: 'devbox',
      path: '/repo',
      agents: [],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showProjectAskSheet(
                context,
                project: project,
                ai: ai,
                aiService: svc,
                toasts: Toasts(),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('ai-experimental-pill')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('project-ask-input')),
      'What stack is this?',
    );
    await tester.tap(find.byKey(const Key('project-ask-send')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('project-ask-answer')), findsOneWidget);
    expect(find.byKey(const Key('project-ask-sources-toggle')), findsOneWidget);
    await tester.tap(find.byKey(const Key('project-ask-sources-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project-ask-sources')), findsOneWidget);
  });
}
