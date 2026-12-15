import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/notify/notify_policy.dart';

import 'support/home_fakes.dart';

final t0 = DateTime(2026, 12, 9, 12);

List<String> shown(List<NotifyAction> a) => [
  for (final x in a)
    if (x is Show) x.key,
];
List<String> cancelled(List<NotifyAction> a) => [
  for (final x in a)
    if (x is Cancel) x.key,
];

MachineAgent blocked(String t) => onMachine(
  'm1',
  agent(
    t,
    phase: Phase.needsYou,
    ask: ask(command: 'rm -rf build'),
  ),
);
MachineAgent working(String t) =>
    onMachine('m1', agent(t, phase: Phase.working));
MachineAgent idle(String t) => onMachine('m1', agent(t));

void main() {
  late NotifyPolicy p;
  setUp(() => p = NotifyPolicy());

  test('announces_a_new_ask', () {
    p.update([working('t1')], t0, foreground: false);
    final a = p.update([blocked('t1')], t0, foreground: false);
    final s = a.single as Show;
    expect(s.key, 'm1/t1');
    expect(s.body, contains('rm -rf build'), reason: 'what it wants, seen');
    expect(s.link, 'pocketdevdesk://agent/m1/t1');
  });

  test('needs_you_without_a_prompt_still_notifies', () {
    final blind = onMachine(
      'm1',
      agent('t1', phase: Phase.needsYou, title: 'Fix it'),
    );
    p.update([working('t1')], t0, foreground: false);
    final a = p.update([blind], t0, foreground: false);
    final s = a.single as Show;
    expect(s.title, 'Fix it needs you');
    expect(s.body, 'machine m1');
    expect(s.link, 'pocketdevdesk://agent/m1/t1');
  });

  test('already_blocked_is_not_announced', () {
    expect(p.update([blocked('t1')], t0, foreground: false), isEmpty);
    expect(p.update([blocked('t1')], t0, foreground: false), isEmpty);
  });

  test('three_then_a_summary', () {
    final ids = ['t1', 't2', 't3', 't4', 't5'];
    p.update([for (final t in ids) working(t)], t0, foreground: false);
    final a = p.update(
      [for (final t in ids) blocked(t)],
      t0,
      foreground: false,
    );
    expect(shown(a), ['m1/t1', 'm1/t2', 'm1/t3', NotifyPolicy.summaryKey]);
    final summary = a.whereType<Show>().last;
    expect(summary.title, '2 more agents need you');
  });

  test('a_flapping_agent_is_announced_once_a_minute', () {
    p.update([working('t1')], t0, foreground: false);
    expect(
      shown(p.update([blocked('t1')], t0, foreground: false)),
      hasLength(1),
    );
    final t1 = t0.add(const Duration(seconds: 10));
    p.update([working('t1')], t1, foreground: false);
    expect(shown(p.update([blocked('t1')], t1, foreground: false)), isEmpty);
    final t2 = t0.add(const Duration(seconds: 70));
    p.update([working('t1')], t2, foreground: false);
    expect(
      shown(p.update([blocked('t1')], t2, foreground: false)),
      hasLength(1),
    );
  });

  test('withdrawn_when_answered', () {
    p.update([working('t1')], t0, foreground: false);
    p.update([blocked('t1')], t0, foreground: false);
    final a = p.update([working('t1')], t0, foreground: false);
    expect(cancelled(a), ['m1/t1']);
  });

  test('withdrawn_when_the_agent_is_gone', () {
    p.update([working('t1')], t0, foreground: false);
    p.update([blocked('t1')], t0, foreground: false);
    expect(cancelled(p.update([], t0, foreground: false)), ['m1/t1']);
  });

  test('finished_only_when_asked_for', () {
    p.update([working('t1')], t0, foreground: false);
    expect(p.update([idle('t1')], t0, foreground: false), isEmpty);
    final q = NotifyPolicy(finished: true);
    q.update([working('t1')], t0, foreground: false);
    final s = q.update([idle('t1')], t0, foreground: false).single as Show;
    expect(s.title, contains('finished'));
  });

  test('a_turn_that_ends_as_done_is_announced_as_finished', () {
    // herdr-core reports a finished, unseen turn as done; idle only once looked at.
    final q = NotifyPolicy(finished: true);
    q.update([working('t1')], t0, foreground: false);
    final a = q.update(
      [onMachine('m1', agent('t1', phase: Phase.done))],
      t0,
      foreground: false,
    );
    expect((a.single as Show).title, contains('finished'));
  });

  test('opening_the_app_clears_them_and_nothing_is_announced_while_open', () {
    p.update([working('t1'), working('t2')], t0, foreground: false);
    p.update([blocked('t1'), working('t2')], t0, foreground: false);
    final a = p.update([blocked('t1'), blocked('t2')], t0, foreground: true);
    expect(shown(a), isEmpty, reason: 'the board shows it');
    expect(cancelled(a), ['m1/t1']);
  });

  test('a_notification_link_names_its_agent', () {
    final l = (
      p.update([working('t1')], t0, foreground: false),
      p.update([blocked('t1')], t0, foreground: false).single as Show,
    ).$2.link!;
    expect(parseAgentLink(l), (machineId: 'm1', terminal: 't1', runId: null));
    expect(parseAgentLink('pocketdevdesk://agent/m%201/t2'), (
      machineId: 'm 1',
      terminal: 't2',
      runId: null,
    ));
    expect(parseAgentLink('https://example.com/agent/m/t'), isNull);
    expect(parseAgentLink('pocketdevdesk://agent/m'), isNull);
    expect(parseAgentLink('pocketherdr://agent/m1/t1'), isNull);
  });

  test('a_link_carries_the_run_when_the_agent_has_one', () {
    final ran = onMachine(
      'm1',
      Agent.fromJson({...agent('t1').toJson(), 'run_id': 'p12-34'}),
    );
    expect(agentLink(ran), 'pocketdevdesk://agent/m1/t1?run=p12-34');
    expect(
      agentLink(onMachine('m1', agent('t1'))),
      'pocketdevdesk://agent/m1/t1',
    );
    expect(parseAgentLink(agentLink(ran)), (
      machineId: 'm1',
      terminal: 't1',
      runId: 'p12-34',
    ));
    expect(parseAgentLink('pocketdevdesk://agent/m1/t1?run='), (
      machineId: 'm1',
      terminal: 't1',
      runId: null,
    ), reason: 'an empty run is no run');
    expect(parseAgentLink('pocketdevdesk://agent/m1?run=p1-1'), isNull);
  });

  test('an_alert_links_to_the_run_it_was_about', () {
    MachineAgent run(MachineAgent a) => onMachine(
      'm1',
      Agent.fromJson({...a.agent.toJson(), 'run_id': 'p5-6'}),
    );
    p.update([run(working('t1'))], t0, foreground: false);
    final s =
        p.update([run(blocked('t1'))], t0, foreground: false).single as Show;
    expect(s.link, 'pocketdevdesk://agent/m1/t1?run=p5-6');
  });

  test('a_tmux_address_round_trips_through_a_link', () {
    MachineAgent onTmux(MachineAgent a) => onMachine(
      'm1',
      Agent.fromJson({
        ...a.agent.toJson(),
        'terminal': 'tmux-7',
        'run_id': 'p42-1700',
        'backend': 'tmux',
        'capabilities': ['screen', 'history'],
      }),
    );
    final link = agentLink(onTmux(working('t1')));
    expect(link, 'pocketdevdesk://agent/m1/tmux-7?run=p42-1700');
    expect(parseAgentLink(link), (
      machineId: 'm1',
      terminal: 'tmux-7',
      runId: 'p42-1700',
    ));
    p.update([onTmux(working('t1'))], t0, foreground: false);
    final s =
        p.update([onTmux(blocked('t1'))], t0, foreground: false).single as Show;
    expect(s.link, 'pocketdevdesk://agent/m1/tmux-7?run=p42-1700');
  });
}
