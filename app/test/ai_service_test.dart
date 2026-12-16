import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/services/ai_service.dart';
import 'package:pocketdevdesk/data/services/cache_store.dart';
import 'package:pocketdevdesk/data/services/local_ai.dart';
import 'package:pocketdevdesk/data/wire/project_context.dart';
import 'package:pocketdevdesk/ui/ai/ai.dart';

class _MemPrefs implements PrefStore {
  final _m = <String, String>{};
  @override
  Future<String?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String value) async => _m[key] = value;
}

class _FakeLocalAi implements LocalAi {
  String? lastBackend;
  String? lastUser;
  String reply = '- **Done**\n- Fixed login bug';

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
    lastBackend = backend;
    lastUser = user;
    return reply;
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
  int remoteSummarizeCalls = 0;
  int transcriptCalls = 0;
  int contextCalls = 0;
  int projectAskCalls = 0;

  @override
  Future<String> summarize(
    String machineId,
    String terminal, {
    required String cli,
    required String model,
  }) async {
    remoteSummarizeCalls++;
    return '- Remote summary';
  }

  @override
  Future<String> transcript(
    String machineId,
    String terminal, {
    int maxChars = 12000,
  }) async {
    transcriptCalls++;
    return 'User: fix bug\n\nAgent: done';
  }

  @override
  Future<ProjectContext> projectContext(
    String machineId,
    String path,
    String query, {
    int maxBytes = 16000,
  }) async {
    contextCalls++;
    return const ProjectContext(
      root: '/repo',
      tree: ['README.md', 'lib/main.dart'],
      docs: [ProjectDoc(path: 'README.md', text: 'Demo project')],
      snippets: [],
      sources: ['README.md'],
    );
  }

  @override
  Future<ProjectAnswer> projectAsk(
    String machineId,
    String path,
    String query, {
    required String cli,
    required String model,
  }) async {
    projectAskCalls++;
    return const ProjectAnswer(text: 'Remote answer', sources: ['README.md']);
  }
}

void main() {
  test(
    'on-phone summarize fetches transcript, calls LocalAi, caches headline',
    () async {
      final prefs = _MemPrefs();
      final settings = AiSettings(prefs: prefs);
      final local = _FakeLocalAi();
      final remote = _FakeRemote();
      final svc = AiService(remote: remote, localAi: local, settings: settings);

      final out = await svc.summarize(
        machineId: 'm1',
        terminal: 't1',
        model: AiModel.phoneNano,
      );
      expect(out, contains('Fixed login bug'));
      expect(remote.transcriptCalls, 1);
      expect(remote.remoteSummarizeCalls, 0);
      expect(local.lastBackend, 'nano');
      expect(svc.cachedSummaryLine('m1', 't1'), 'Fixed login bug');
    },
  );

  test(
    'on-phone askProject fetches projectContext and returns sources',
    () async {
      final prefs = _MemPrefs();
      final settings = AiSettings(prefs: prefs);
      final local = _FakeLocalAi()..reply = 'It is a demo project.';
      final remote = _FakeRemote();
      final svc = AiService(remote: remote, localAi: local, settings: settings);

      final ans = await svc.askProject(
        machineId: 'm1',
        path: '/repo',
        query: 'What does this do?',
        model: AiModel.phoneNano,
      );
      expect(ans.text, 'It is a demo project.');
      expect(ans.sources, ['README.md']);
      expect(remote.contextCalls, 1);
      expect(remote.projectAskCalls, 0);
      expect(local.lastUser, contains('Demo project'));
    },
  );

  test('machine CLI routes summarize and askProject remotely', () async {
    final prefs = _MemPrefs();
    final settings = AiSettings(prefs: prefs);
    final local = _FakeLocalAi();
    final remote = _FakeRemote();
    final svc = AiService(remote: remote, localAi: local, settings: settings);

    final sum = await svc.summarize(
      machineId: 'm1',
      terminal: 't1',
      model: AiModel.machineAll.first,
    );
    expect(sum, '- Remote summary');
    expect(remote.remoteSummarizeCalls, 1);

    final ans = await svc.askProject(
      machineId: 'm1',
      path: '/repo',
      query: 'How does it work?',
      model: AiModel.machineAll.first,
    );
    expect(ans.text, 'Remote answer');
    expect(remote.projectAskCalls, 1);
  });
}
