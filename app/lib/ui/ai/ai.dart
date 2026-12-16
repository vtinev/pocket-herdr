import 'package:material_ui/material_ui.dart';

import '../../data/services/cache_store.dart';
import '../theme/tokens.dart';

/// The AI features: each runs a model the person chose, through a CLI on their own
/// machine, on their own account. A new feature reads [AiSettings.model], shows
/// [AiBadge] beside its action and [aiCost] under it, and is off while no model is
/// chosen.

/// A model run through an agent CLI on the machine.
class AiModel {
  const AiModel(this.cli, this.model, this.label);

  final String cli;

  /// Empty: the CLI's own default.
  final String model;
  final String label;

  String get id => '$cli/$model';

  static const all = [
    AiModel('claude', 'haiku', 'Claude Haiku'),
    AiModel('claude', 'sonnet', 'Claude Sonnet'),
    AiModel('codex', '', 'Codex'),
    AiModel('opencode', '', 'OpenCode'),
  ];
}

/// The model every AI feature uses; none until the person picks one.
class AiSettings extends ChangeNotifier {
  AiSettings({required this.prefs});

  static const _key = 'ai.model';
  final PrefStore prefs;

  AiModel? model;

  Future<void> load() async {
    final saved = await prefs.read(_key);
    model = AiModel.all.where((m) => m.id == saved).firstOrNull;
    notifyListeners();
  }

  Future<void> select(AiModel? m) async {
    model = m;
    notifyListeners();
    await prefs.write(_key, m?.id ?? '');
  }
}

/// What an AI action costs, said where it is offered.
String aiCost(AiModel m) => 'Uses your ${m.label} tokens';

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
    semanticLabel: 'AI, uses your tokens',
  );
}
