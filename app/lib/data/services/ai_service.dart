import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../ui/ai/ai.dart';
import '../wire/project_context.dart';
import 'local_ai.dart';
import 'openai_compat.dart';
import 'pocketd_client.dart';

const _summarizeSystemPrompt =
    'Summarize this coding session for someone checking in from their phone. '
    'Reply with two short markdown bullet lists, at most 5 bullets each: '
    '**Done** (what was finished) and **Still going** (what is in progress or left). '
    'No preamble.';

const _askProjectSystemPrompt =
    "Answer the user's question about their coding project using ONLY the read-only "
    'project context below. Be concise, use short markdown, and cite file paths when '
    'relevant. If the context does not contain the answer, say so honestly.';

/// Remote `pocketd` calls needed by [AiService].
abstract interface class AiRemoteBackend {
  Future<String> summarize(
    String machineId,
    String terminal, {
    required String cli,
    required String model,
  });

  Future<String> transcript(
    String machineId,
    String terminal, {
    int maxChars = 12000,
  });

  Future<ProjectContext> projectContext(
    String machineId,
    String path,
    String query, {
    int maxBytes = 16000,
  });

  Future<ProjectAnswer> projectAsk(
    String machineId,
    String path,
    String query, {
    required String cli,
    required String model,
  });
}

/// Default [AiRemoteBackend] backed by per-machine [PocketdClient]s.
class PocketdAiRemote implements AiRemoteBackend {
  PocketdAiRemote(this._client);

  final PocketdClient Function(String machineId) _client;

  @override
  Future<String> summarize(
    String machineId,
    String terminal, {
    required String cli,
    required String model,
  }) => _client(machineId).summarize(terminal, cli: cli, model: model);

  @override
  Future<String> transcript(
    String machineId,
    String terminal, {
    int maxChars = 12000,
  }) => _client(machineId).transcript(terminal, maxChars: maxChars);

  @override
  Future<ProjectContext> projectContext(
    String machineId,
    String path,
    String query, {
    int maxBytes = 16000,
  }) => _client(machineId).projectContext(path, query, maxBytes: maxBytes);

  @override
  Future<ProjectAnswer> projectAsk(
    String machineId,
    String path,
    String query, {
    required String cli,
    required String model,
  }) => _client(machineId).projectAsk(path, query, cli: cli, model: model);
}

/// Routes experimental AI features (Summarize & Ask Project) across on-phone models,
/// custom OpenAI-compatible endpoints, and machine CLIs. Also caches the latest 1-line
/// summary headline per session for the home-screen widget.
class AiService extends ChangeNotifier {
  AiService({
    required this.remote,
    required this.localAi,
    required this.settings,
    OpenAiCompatClient? openAi,
  }) : openAi = openAi ?? OpenAiCompatClient();

  final AiRemoteBackend remote;
  final LocalAi localAi;
  final AiSettings settings;
  final OpenAiCompatClient openAi;

  final _summaries = <String, String>{};

  String? cachedSummaryLine(String machineId, String terminal) =>
      _summaries['$machineId/$terminal'];

  Map<String, String> get cachedSummaries => Map.unmodifiable(_summaries);

  /// Starts loading an open model while the machine gathers the prompt.
  void _warm(AiModel model) {
    final path = settings.liteRtModelPath;
    if (model.id == AiModel.phoneLiteRt.id && path != null) {
      unawaited(localAi.warm(path));
    }
  }

  Future<String> summarize({
    required String machineId,
    required String terminal,
    required AiModel model,
  }) async {
    final String text;
    if (model.onPhone) {
      // A model that finished downloading unseen is the one to use.
      await settleModelDownload(settings, localAi);
      _warm(model);
      final log = await remote.transcript(machineId, terminal);
      if (log.trim().isEmpty) {
        throw StateError('This session has no chat messages to summarize yet.');
      }
      text = await localAi.prompt(
        backend: model.model,
        system: _summarizeSystemPrompt,
        user: log,
        modelPath: settings.liteRtModelPath,
      );
    } else if (model.isCustomEndpoint) {
      final cfg = _requireCustomEndpoint();
      final log = await remote.transcript(machineId, terminal, maxChars: 24000);
      if (log.trim().isEmpty) {
        throw StateError('This session has no chat messages to summarize yet.');
      }
      text = await openAi.complete(
        baseUrl: cfg.baseUrl,
        model: cfg.model,
        token: cfg.token,
        system: _summarizeSystemPrompt,
        user: log,
      );
    } else {
      text = await remote.summarize(
        machineId,
        terminal,
        cli: model.cli,
        model: model.model,
      );
    }
    final headline = extractHeadline(text);
    if (headline != null) {
      _summaries['$machineId/$terminal'] = headline;
      notifyListeners();
    }
    return text;
  }

  Future<ProjectAnswer> askProject({
    required String machineId,
    required String path,
    required String query,
    required AiModel model,
    void Function(String stage)? onStage,
  }) async {
    final q = query.trim();
    if (q.isEmpty) {
      throw StateError('Type a question first.');
    }
    if (model.onPhone) {
      // A model that finished downloading unseen is the one to use.
      await settleModelDownload(settings, localAi);
      _warm(model);
      onStage?.call('Gathering project context…');
      final ctx = await remote.projectContext(machineId, path, q);
      onStage?.call('${model.label} is thinking…');
      final text = await localAi.prompt(
        backend: model.model,
        system: _askProjectSystemPrompt,
        user: '${ctx.formatForPrompt()}\n\nQuestion: $q',
        modelPath: settings.liteRtModelPath,
      );
      return ProjectAnswer(text: text, sources: ctx.sources);
    }
    if (model.isCustomEndpoint) {
      final cfg = _requireCustomEndpoint();
      onStage?.call('Gathering project context…');
      final ctx = await remote.projectContext(
        machineId,
        path,
        q,
        maxBytes: 24000,
      );
      onStage?.call('${cfg.model} is thinking…');
      final text = await openAi.complete(
        baseUrl: cfg.baseUrl,
        model: cfg.model,
        token: cfg.token,
        system: _askProjectSystemPrompt,
        user: '${ctx.formatForPrompt()}\n\nQuestion: $q',
      );
      return ProjectAnswer(text: text, sources: ctx.sources);
    }
    onStage?.call('${model.label} is reading the project…');
    return remote.projectAsk(
      machineId,
      path,
      q,
      cli: model.cli,
      model: model.model,
    );
  }

  CustomEndpointConfig _requireCustomEndpoint() {
    final cfg = settings.customEndpoint;
    if (cfg == null || !cfg.isValid) {
      throw StateError(
        'Configure your custom endpoint URL and model in Settings › AI first.',
      );
    }
    return cfg;
  }

  /// Extracts a compact 1-line headline from a markdown summary (first bullet line).
  static String? extractHeadline(String markdown) {
    for (final raw in markdown.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('- ') || line.startsWith('* ')) {
        final clean = line
            .substring(2)
            .replaceAll(RegExp(r'[*_`]+'), '')
            .trim();
        final lower = clean.toLowerCase();
        if (clean.isNotEmpty && lower != 'done' && lower != 'still going') {
          return clean.length > 90 ? '${clean.substring(0, 89)}…' : clean;
        }
      }
    }
    final first = markdown
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    if (first.isEmpty) return null;
    final clean = first.replaceAll(RegExp(r'[#*_`]+'), '').trim();
    if (clean.isEmpty) return null;
    return clean.length > 90 ? '${clean.substring(0, 89)}…' : clean;
  }
}
