import 'package:material_ui/material_ui.dart';

/// The icons a mod may name in its mod.json `icon`. A fixed set: a mod never ships
/// pictures to the phone. Keep docs/MODS.md in step.
const modIcons = <String, IconData>{
  'gauge': Icons.speed_rounded,
  'chart': Icons.show_chart_rounded,
  'bars': Icons.bar_chart_rounded,
  'disk': Icons.storage_rounded,
  'cpu': Icons.memory_rounded,
  'server': Icons.dns_rounded,
  'cloud': Icons.cloud_outlined,
  'network': Icons.lan_outlined,
  'battery': Icons.battery_std_rounded,
  'bolt': Icons.bolt_rounded,
  'thermometer': Icons.thermostat_rounded,
  'clock': Icons.schedule_rounded,
  'calendar': Icons.calendar_today_rounded,
  'money': Icons.payments_outlined,
  'git': Icons.call_split_rounded,
  'bug': Icons.bug_report_outlined,
  'test': Icons.science_outlined,
  'rocket': Icons.rocket_launch_outlined,
  'shield': Icons.shield_outlined,
  'key': Icons.key_rounded,
  'bell': Icons.notifications_none_rounded,
  'mail': Icons.mail_outline_rounded,
  'chat': Icons.chat_bubble_outline_rounded,
  'list': Icons.checklist_rounded,
  'box': Icons.inventory_2_outlined,
  'book': Icons.menu_book_rounded,
  'terminal': Icons.terminal_rounded,
  'robot': Icons.smart_toy_outlined,
  'star': Icons.star_outline_rounded,
  'heart': Icons.favorite_outline_rounded,
};

/// A mod's icon; the puzzle when it names none or one the app does not know.
IconData modIcon(String? name) => modIcons[name] ?? Icons.extension_outlined;
