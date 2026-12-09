import 'package:material_ui/material_ui.dart';

import '../../../data/wire/chat_event.dart';
import 'message_view.dart';
import 'notice_view.dart';
import 'plan_view.dart';
import 'subagent_row.dart';
import 'tool_group.dart';
import 'tool_row.dart';

/// One run of the folded chat as a widget, the same in an agent's chat and in a subagent's
/// thread. [onSubagent] makes a subagent row open its thread.
Widget chatItem(
  List<ChatEvent> run, {
  ValueChanged<ChatSubagent>? onSubagent,
}) => run.length == 1
    ? switch (run.single) {
        final ChatMessage e => MessageView(message: e),
        final ChatThinking e => ThinkingView(thinking: e),
        final ChatTool e => ToolRow(tool: e),
        final ChatPlan e => PlanView(plan: e),
        final ChatSubagent e => SubagentRow(
          subagent: e,
          onTap: onSubagent == null ? null : () => onSubagent(e),
        ),
        final ChatNotice e => NoticeView(notice: e),
      }
    : ToolGroup(key: ValueKey('group/${run.first.id}'), steps: run);
