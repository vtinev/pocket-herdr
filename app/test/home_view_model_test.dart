import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/home/home_view_model.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';

import 'support/home_fakes.dart';

Future<HomeViewModel> vm(
  List<MachineAgent> list, {
  MemoryPrefs? prefs,
  AgentsSource? source,
  Toasts? toasts,
}) async {
  final model = HomeViewModel(
    source: source ?? sourceOf(list),
    prefs: prefs ?? MemoryPrefs(),
    toasts: toasts ?? Toasts(),
  );
  await model.load();
  await Future<void>.delayed(Duration.zero);
  return model;
}

List<String> titles(HomeSection s) =>
    s.items.map((a) => a.agent.terminal).toList();

void main() {
  test('projects_are_herdr_app_workspaces', () async {
    final model = await vm([
      onMachine('a', agent('t1', cwd: '/home/me', workspace: 'wsl-cleanup')),
      onMachine('a', agent('t2', cwd: '/w/onescan', workspace: 'dropkeep')),
      onMachine('a', agent('t3', cwd: '/w/dropkeep')),
    ]);
    model.sortMode = SortMode.projects;
    expect(model.sections.map((s) => s.title), ['dropkeep', 'wsl-cleanup']);
    expect(titles(model.sections.first), unorderedEquals(['t2', 't3']));
    expect(
      agent('t', cwd: '/home/me', workspace: 'wsl-cleanup').projectName,
      'wsl-cleanup',
    );
    expect(agent('t', cwd: '/w/app/').projectName, 'app');
  });

  test('needs_you_groups_and_orders', () async {
    final model = await vm([
      onMachine('a', agent('idle-new', phase: Phase.idle, since: 900)),
      onMachine(
        'a',
        agent('ask-new', phase: Phase.needsYou, since: 800, ask: ask()),
      ),
      onMachine('b', agent('work', phase: Phase.working, since: 500)),
      onMachine(
        'a',
        agent(
          'ask-old',
          phase: Phase.needsYou,
          since: 100,
          ask: ask(id: 'x'),
        ),
      ),
      onMachine('b', agent('done-old', phase: Phase.done, since: 200)),
      onMachine('b', agent('idle-old', phase: Phase.idle, since: 150)),
    ]);
    // herdr-core's done is a turn nobody looked at: Finished, not folded into Idle.
    expect(model.sections.map((s) => (s.title, s.count)), [
      ('Needs you', 2),
      ('Working', 1),
      ('Finished', 1),
      ('Idle', 2),
    ]);
    expect(titles(model.sections[0]), [
      'ask-old',
      'ask-new',
    ], reason: 'oldest waiting first');
    expect(titles(model.sections[3]), [
      'idle-new',
      'idle-old',
    ], reason: 'newest first');
  });

  test('empty sections are omitted', () async {
    final model = await vm([onMachine('a', agent('w', phase: Phase.working))]);
    expect(model.sections.map((s) => s.title), ['Working']);
    expect((await vm([])).sections, isEmpty);
  });

  test('unknown_sorts_last_in_idle', () async {
    final model = await vm([
      onMachine('a', agent('unk', phase: Phase.unknown, since: 9000)),
      onMachine('a', agent('err', phase: Phase.error, since: 10)),
      onMachine('a', agent('idle', phase: Phase.idle, since: 30)),
    ]);
    expect(titles(model.sections.single), ['idle', 'err', 'unk']);
  });

  test('projects_mode_groups_by_project_root_then_cwd', () async {
    final model = await vm([
      onMachine(
        'a',
        agent(
          '1',
          cwd: '/w/app/sub',
          projectRoot: '/w/app',
          phase: Phase.working,
        ),
      ),
      onMachine('b', agent('2', cwd: '/x/app/', phase: Phase.idle)),
      onMachine(
        'a',
        agent('3', cwd: '/w/zeta', phase: Phase.needsYou, ask: ask()),
      ),
      onMachine('a', agent('4', cwd: '/w/alpha', phase: Phase.idle)),
    ]);
    model.sortMode = SortMode.projects;
    expect(model.sections.map((s) => s.title), [
      'zeta',
      'alpha',
      'app',
    ], reason: 'needs-you project first, then by name');
    expect(
      model.sections.last.count,
      2,
      reason: 'project_root and a cwd with the same name group together',
    );
  });

  test('machines mode groups by machine name', () async {
    final model = await vm([
      onMachine('b', agent('1')),
      onMachine('a', agent('2')),
    ]);
    model.sortMode = SortMode.machines;
    expect(model.sections.map((s) => s.title), ['machine a', 'machine b']);
  });

  test('sort_mode_persists', () async {
    final prefs = MemoryPrefs();
    final first = await vm([], prefs: prefs);
    expect(first.sortMode, SortMode.needsYou);
    first.sortMode = SortMode.machines;
    await Future<void>.delayed(Duration.zero);
    final second = await vm([], prefs: prefs);
    expect(second.sortMode, SortMode.machines);
  });

  test('an_unconfirmed_answer_keeps_the_card', () async {
    final a = onMachine('a', agent('t', phase: Phase.needsYou, ask: ask()));
    final source = FakeSource([a])..answerError = const Unconfirmed();
    final toasts = Toasts();
    final model = await vm([a], source: source, toasts: toasts);
    await model.answer(a, '1');
    expect(toasts.message, "Couldn't confirm; look again");
    expect(model.askFor(a), isNotNull, reason: 'the prompt is still there');
    expect(model.isAnswering(a), isFalse);
  });

  test('a_failed_enter_says_check_the_desk', () async {
    final a = onMachine('a', agent('t', phase: Phase.needsYou, ask: ask()));
    final source = FakeSource([a])
      ..answerError = const Unconfirmed(
        "Couldn't tell if it was sent. Check the desk.",
      );
    final toasts = Toasts();
    final model = await vm([a], source: source, toasts: toasts);
    await model.answer(a, '1');
    expect(toasts.message, "Couldn't tell if it was sent. Check the desk.");
    expect(model.askFor(a), isNotNull, reason: 'the card stays');
  });

  test('answer_prompt_changed_shows_toast_and_clears_card', () async {
    final a = onMachine('a', agent('t', phase: Phase.needsYou, ask: ask()));
    final source = FakeSource([a])..answerError = PromptChanged();
    final toasts = Toasts();
    final model = await vm([a], source: source, toasts: toasts);
    expect(model.askFor(a), isNotNull);
    await model.answer(a, '1');
    expect(toasts.message, 'Already answered at the desk');
    expect(model.askFor(a), isNull);
    expect(model.isAnswering(a), isFalse);
  });

  test('a prompt that is gone says so', () async {
    final a = onMachine('a', agent('t', phase: Phase.needsYou, ask: ask()));
    final toasts = Toasts();
    final model = await vm(
      [a],
      source: FakeSource([a])..answerError = NoPrompt(),
      toasts: toasts,
    );
    await model.answer(a, '1');
    expect(toasts.message, 'That prompt is gone');
    expect(model.askFor(a), isNull);
  });

  test('a_replaced_agent_says_so_and_clears_the_card', () async {
    final a = onMachine('a', agent('t', phase: Phase.needsYou, ask: ask()));
    final toasts = Toasts();
    final source = FakeSource([a])..answerError = const AgentChanged();
    final model = await vm([a], source: source, toasts: toasts);
    await model.answer(a, '1');
    expect(toasts.message, 'A new agent started here');
    expect(model.askFor(a), isNull);
    expect(model.isAnswering(a), isFalse);
    expect(source.answers, hasLength(1), reason: 'never retried by itself');
  });

  test('another failure keeps the card so the person can try again', () async {
    final a = onMachine('a', agent('t', phase: Phase.needsYou, ask: ask()));
    final toasts = Toasts();
    final model = await vm(
      [a],
      source: FakeSource([a])..answerError = StateError('x'),
      toasts: toasts,
    );
    await model.answer(a, '1');
    expect(toasts.message, isNotNull);
    expect(model.askFor(a), isNotNull);
    expect(model.isAnswering(a), isFalse);
  });

  test('a second tap while an answer is in flight sends nothing', () async {
    final a = onMachine('a', agent('t', phase: Phase.needsYou, ask: ask()));
    final gate = Completer<void>();
    final source = FakeSource([a]);
    final model = await vm([a], source: _GatedSource(source, gate));
    final first = model.answer(a, '1');
    expect(model.isAnswering(a), isTrue);
    await model.answer(a, '2');
    gate.complete();
    await first;
    expect(source.answers, [('t', '1')]);
  });

  test(
    'an identical prompt asked again after a new phase shows its card again',
    () async {
      final first = onMachine(
        'a',
        agent('t', phase: Phase.needsYou, since: 100, ask: ask()),
      );
      final source = FakeSource([first]);
      final model = await vm([first], source: source);
      await model.answer(first, '2');
      expect(model.askFor(first), isNull);
      final again = onMachine(
        'a',
        agent('t', phase: Phase.needsYou, since: 900, ask: ask()),
      );
      expect(
        model.askFor(again),
        isNotNull,
        reason: 'same words, but a new moment: the person must see it',
      );
    },
  );

  test('an offline machine cannot be answered', () async {
    final a = onMachine(
      'a',
      agent('t', phase: Phase.needsYou, ask: ask()),
      stale: true,
      reason: 'Offline',
    );
    final source = FakeSource([a]);
    final model = await vm([a], source: source, toasts: Toasts());
    await model.answer(a, '1');
    expect(source.answers, isEmpty);
  });
}

class _GatedSource implements AgentsSource {
  @override
  List<String> ovcharDown = const [];

  _GatedSource(this.inner, this.gate);
  final FakeSource inner;
  final Completer<void> gate;
  @override
  Stream<List<MachineAgent>> get agents => inner.agents;
  @override
  Future<void> answer(MachineAgent a, String choiceId) async {
    await gate.future;
    await inner.answer(a, choiceId);
  }

  @override
  Future<void> answerMany(MachineAgent a, List<String> choiceIds) async {
    await gate.future;
    await inner.answerMany(a, choiceIds);
  }
}
