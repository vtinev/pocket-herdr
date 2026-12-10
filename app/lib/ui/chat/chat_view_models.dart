import 'package:flutter/widgets.dart';

import '../../data/repositories/agents_repository.dart';
import 'chat_view_model.dart';

/// One chat view model per agent for as long as the app runs. Leaving a chat pauses it
/// (no chat stream), so its draft, photos, messages on their way and a first message
/// waiting to go are there when it opens again, and that first message still goes.
class ChatViewModels with WidgetsBindingObserver {
  ChatViewModels(this._make);

  final ChatViewModel Function(MachineAgent item, String? sendWhenReady) _make;
  final _kept = <String, ChatViewModel>{};
  final _open = <ChatViewModel, int>{};

  // shortcut: chats of agents that are gone stay kept (small once paused); prune them
  // if memory shows up on the phone.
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
