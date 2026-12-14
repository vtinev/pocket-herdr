import 'package:flutter/foundation.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/services/link.dart' show LinkError;
import '../../data/services/pocketd_client.dart';
import '../../data/wire/ask.dart';
import '../shell/toast.dart';

/// How an answer ended, for callers that count (the bulk sheet).
enum AnswerOutcome { ok, changed, failed }

/// One per app, shared by the home list and every chat, so an answer given anywhere is
/// known everywhere. Answers an agent's ask, once, with the same words everywhere (home card and chat).
/// One answer at a time per prompt; an answered or vanished prompt stays hidden until
/// the agent shows a different one.
class Answerer extends ChangeNotifier {
  Answerer({required this.source, required this.toasts});

  final AgentsSource source;
  final Toasts toasts;

  final _answering = <String>{};
  final _resolved = <String>{};

  static String _key(MachineAgent a) =>
      '${a.machineId}/${a.agent.terminal}/${a.agent.ask?.id}/${a.agent.phaseSinceMs}';

  Ask? askFor(MachineAgent a) =>
      _resolved.contains(_key(a)) ? null : a.agent.ask;

  bool isAnswering(MachineAgent a) => _answering.contains(_key(a));

  Future<AnswerOutcome> answer(
    MachineAgent a,
    String choiceId, {
    bool quiet = false,
  }) => _send(a, () => source.answer(a, choiceId), quiet);

  /// A multi-select question: the set of choices to end up ticked, then Submit.
  Future<AnswerOutcome> answerMany(MachineAgent a, List<String> choiceIds) =>
      _send(a, () => source.answerMany(a, choiceIds), false);

  Future<AnswerOutcome> _send(
    MachineAgent a,
    Future<void> Function() send,
    bool quiet,
  ) async {
    final key = _key(a);
    if (a.stale) {
      if (!quiet) {
        toasts.show(
          '${a.machineName} is not reachable, so it cannot be answered.',
        );
      }
      return AnswerOutcome.failed;
    }
    // Already answered, here or in another screen.
    if (_resolved.contains(key)) return AnswerOutcome.changed;
    if (!_answering.add(key)) return AnswerOutcome.failed;
    notifyListeners();
    try {
      await send();
      _resolved.add(key);
      return AnswerOutcome.ok;
    } on PromptChanged {
      _resolved.add(key);
      if (!quiet) toasts.show('Already answered at the desk');
      return AnswerOutcome.changed;
    } on Unconfirmed catch (e) {
      // The prompt may still be there: keep the card, pocketd pushes what is on screen now.
      if (!quiet) toasts.show(e.message);
      return AnswerOutcome.failed;
    } on NoPrompt {
      _resolved.add(key);
      if (!quiet) toasts.show('That prompt is gone');
      return AnswerOutcome.changed;
    } on AgentChanged {
      // The run this prompt was shown with is gone: answer again only after the person re-reads.
      _resolved.add(key);
      if (!quiet) toasts.show('A new agent started here');
      return AnswerOutcome.changed;
    } on LinkError {
      // The answer may have landed before the link dropped: never "try again".
      if (!quiet) toasts.show("Couldn't tell if it was answered — look again");
      return AnswerOutcome.failed;
    } on Object {
      if (!quiet) toasts.show("Couldn't send the answer. Try again.");
      return AnswerOutcome.failed;
    } finally {
      _answering.remove(key);
      notifyListeners();
    }
  }
}
