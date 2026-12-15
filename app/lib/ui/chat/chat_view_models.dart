import 'package:flutter/widgets.dart';

import '../../data/repositories/agents_repository.dart';
import 'chat_view_model.dart';

/// One chat view model per agent. Leaving a chat pauses it (no chat stream), so its
/// draft, photos, messages on their way and a first message waiting to go are there when
/// it opens again, and that first message still goes. At most [maxPaused] paused chats
/// that could lose nothing ([ChatViewModel.canEvict]) are kept, the most recently left;
/// older ones are disposed and built again on the next open.
class ChatViewModels with WidgetsBindingObserver {
  ChatViewModels(this._make);

  /// Provisional, until measured on the phone.
  static const maxPaused = 8;

  final ChatViewModel Function(MachineAgent item, String? sendWhenReady) _make;

  /// Oldest use first.
  final _kept = <String, ChatViewModel>{};
  final _open = <ChatViewModel, int>{};

  ChatViewModel open(MachineAgent item, {String? sendWhenReady}) {
    final key = '${item.machineId}\n${item.agent.terminal}';
    // A new agent with its first message: a kept chat for the same address is an older
    // agent's (hc may reuse addresses), so it goes.
    final old = _kept[key];
    if (sendWhenReady != null && old != null && !_open.containsKey(old)) {
      _kept.remove(key)!.dispose();
    }
    final vm = _kept[key] ??= _make(item, sendWhenReady);
    final n = _open[vm] = (_open[vm] ?? 0) + 1;
    if (n == 1) vm.start();
    return vm;
  }

  void close(ChatViewModel vm) {
    final n = (_open[vm] ?? 1) - 1;
    if (n > 0) {
      _open[vm] = n;
      return;
    }
    _open.remove(vm);
    vm.pause();
    // Last used now: to the end of the order.
    final key = '${vm.machineId}\n${vm.terminal}';
    if (identical(_kept[key], vm)) {
      _kept.remove(key);
      _kept[key] = vm;
    }
    _prune();
  }

  /// Disposes the oldest paused chats that can lose nothing, past [maxPaused] of them.
  /// An open chat, or one that would lose something, is never disposed.
  void _prune() {
    final evictable = [
      for (final e in _kept.entries)
        if (!_open.containsKey(e.value) && e.value.canEvict) e.key,
    ];
    if (evictable.length <= maxPaused) return;
    for (final key in evictable.take(evictable.length - maxPaused)) {
      _kept.remove(key)!.dispose();
    }
  }

  /// In the background open chats drop their streams (pocketd stops watching their
  /// logs and screens) and keep their page for the return.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      for (final vm in _open.keys) {
        vm.suspend();
      }
    } else if (state == AppLifecycleState.resumed) {
      for (final vm in _open.keys) {
        vm.unsuspend();
      }
    }
  }
}
