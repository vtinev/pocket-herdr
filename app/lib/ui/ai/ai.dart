import 'package:material_ui/material_ui.dart';

import '../../data/services/cache_store.dart';
import '../../data/services/machine_store.dart';
import '../theme/tokens.dart';

/// Experimental AI features: each runs the model the person chose - on this phone,
/// through a custom OpenAI-compatible endpoint, or through a CLI on their own machine.
/// A new feature reads [AiSettings.model], shows [AiBadge] + [AiExperimentalPill]
/// beside its action and [aiCost] under it, and stays off while no model is chosen.

/// User-configured OpenAI-compatible endpoint (local or external).
class CustomEndpointConfig {
  const CustomEndpointConfig({
    required this.baseUrl,
    required this.model,
    this.token = '',
  });

  final String baseUrl;
  final String model;
  final String token;

  bool get hasToken => token.trim().isNotEmpty;

  bool get isValid => baseUrl.trim().isNotEmpty && model.trim().isNotEmpty;

  String get host {
    final uri = Uri.tryParse(baseUrl.trim());
    if (uri == null || uri.host.isEmpty) return baseUrl.trim();
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }
}

/// A model for AI features: on-phone, custom endpoint, or a CLI on the machine.
class AiModel {
  const AiModel(this.cli, this.model, this.label);

  final String cli;

  /// Empty: the CLI's own default.
  final String model;
  final String label;

  String get id => '$cli/$model';

  bool get onPhone => cli == 'phone';
  bool get isCustomEndpoint => cli == 'openai';
  bool get onMachine => !onPhone && !isCustomEndpoint;

  static const phoneNano = AiModel('phone', 'nano', 'On-phone (Gemini Nano)');
  static const phoneLiteRt = AiModel(
    'phone',
    'litert',
    'On-phone (Local model)',
  );
  static const customEndpoint = AiModel('openai', 'custom', 'Custom endpoint');

  static const machineAll = [
    AiModel('claude', 'haiku', 'Claude Haiku'),
    AiModel('claude', 'sonnet', 'Claude Sonnet'),
    AiModel('codex', '', 'Codex'),
    AiModel('opencode', '', 'OpenCode'),
  ];

  static const all = [...machineAll, phoneNano, phoneLiteRt, customEndpoint];
}

/// The model every AI feature uses; none until the person picks one.
class AiSettings extends ChangeNotifier {
  AiSettings({required this.prefs, this.secrets});

  static const _key = 'ai.model';
  static const _liteRtKey = 'ai.litert_path';
  static const _downloadKey = 'ai.litert_download';
  static const _customUrlKey = 'ai.custom_url';
  static const _customModelKey = 'ai.custom_model';
  static const _customTokenKey = 'ai.custom_token';

  final PrefStore prefs;
  final SecretStore? secrets;

  AiModel? model;
  String? liteRtModelPath;

  /// The model download under way, if any: Android's id for it and the file it writes.
  ({int id, String file})? download;
  CustomEndpointConfig? customEndpoint;

  Future<void> load() async {
    final saved = await prefs.read(_key);
    model = AiModel.all.where((m) => m.id == saved).firstOrNull;
    final lp = await prefs.read(_liteRtKey);
    liteRtModelPath = (lp != null && lp.isNotEmpty) ? lp : null;
    final d = (await prefs.read(_downloadKey))?.split(':');
    final id = int.tryParse(d?.first ?? '');
    download = id == null || d!.length != 2 ? null : (id: id, file: d[1]);
    final url = (await prefs.read(_customUrlKey)) ?? '';
    final mName = (await prefs.read(_customModelKey)) ?? '';
    String token = '';
    if (secrets case final s?) {
      try {
        final all = await s.readAll();
        token = all[_customTokenKey] ?? '';
      } on Object {
        token = '';
      }
    }
    if (url.isNotEmpty || mName.isNotEmpty) {
      customEndpoint = CustomEndpointConfig(
        baseUrl: url,
        model: mName,
        token: token,
      );
    }
    notifyListeners();
  }

  Future<void> select(AiModel? m) async {
    model = m;
    notifyListeners();
    await prefs.write(_key, m?.id ?? '');
  }

  Future<void> setLiteRtModelPath(String? path) async {
    liteRtModelPath = (path != null && path.isNotEmpty) ? path : null;
    notifyListeners();
    await prefs.write(_liteRtKey, liteRtModelPath ?? '');
  }

  Future<void> setDownload(({int id, String file})? d) async {
    download = d;
    notifyListeners();
    await prefs.write(_downloadKey, d == null ? '' : '${d.id}:${d.file}');
  }

  Future<void> setCustomEndpoint(CustomEndpointConfig? config) async {
    customEndpoint = config;
    notifyListeners();
    await prefs.write(_customUrlKey, config?.baseUrl.trim() ?? '');
    await prefs.write(_customModelKey, config?.model.trim() ?? '');
    if (secrets case final s?) {
      final t = config?.token.trim() ?? '';
      if (t.isEmpty) {
        await s.delete(_customTokenKey);
      } else {
        await s.write(_customTokenKey, t);
      }
    }
  }
}

/// What an AI action costs, said where it is offered.
String aiCost(AiModel m, {CustomEndpointConfig? custom}) {
  if (m.onPhone) return 'Runs on this phone · no tokens';
  if (m.isCustomEndpoint) {
    if (custom == null || !custom.isValid) {
      return 'Configure endpoint in Settings › AI';
    }
    return custom.hasToken
        ? 'Calls ${custom.host} · uses your token'
        : 'Calls ${custom.host}';
  }
  return 'Uses your ${m.label} tokens';
}

/// The mark of an AI feature: a small sparkle in the accent colour.
class AiBadge extends StatelessWidget {
  const AiBadge({super.key, this.size = 16});

  final double size;

  @override
  Widget build(BuildContext context) => Icon(
    Icons.auto_awesome,
    key: const Key('ai-badge'),
    size: size,
    color: Tk.accent,
    semanticLabel: 'Experimental AI feature',
  );
}

/// Subtle pill marking AI features as experimental.
class AiExperimentalPill extends StatelessWidget {
  const AiExperimentalPill({super.key});

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('ai-experimental-pill'),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: Tk.accent.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      'Experimental',
      style: TextStyle(
        color: Tk.accent,
        fontSize: 10,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
