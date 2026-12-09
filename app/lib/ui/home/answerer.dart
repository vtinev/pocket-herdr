import 'package:flutter/foundation.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/services/pocketd_client.dart';
import '../../data/wire/ask.dart';
import '../shell/toast.dart';

/// Answers an agent's ask, once, with the same words everywhere (home card and chat).
/// One answer at a time per prompt; an answered or vanished prompt stays hidden until
/// the agent shows a different one.
class Answerer {
  Answerer({
    required this.source,
    required this.toasts,
    required this.onChange,
  });

  final AgentsSource source;
  final Toasts toasts;
  final VoidCallback onChange;

  final _answering = <String>{};
  final _resolved = <String>{};

  static String _key(MachineAgent a) =>
      '${a.machineId}/${a.agent.terminal}/${a.agent.ask?.id}';

  Ask? askFor(MachineAgent a) =>
      _resolved.contains(_key(a)) ? null : a.agent.ask;

  bool isAnswering(MachineAgent a) => _answering.contains(_key(a));

  Future<void> answer(MachineAgent a, String choiceId) async {
    final key = _key(a);
    if (a.stale) {
      toasts.show(
        '${a.machineName} is not reachable, so it cannot be answered.',
      );
      return;
    }
    if (!_answering.add(key)) return;
    onChange();
    try {
      await source.answer(a, choiceId);
      _resolved.add(key);
    } on PromptChanged {
      _resolved.add(key);
      toasts.show('Already answered at the desk');
    } on NoPrompt {
      _resolved.add(key);
      toasts.show('That prompt is gone');
    } on Object {
      toasts.show("Couldn't send the answer. Try again.");
    } finally {
      _answering.remove(key);
      onChange();
    }
  }
}
