import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';

/// The places of the app: Agents, Projects, Machines, Settings. All stay alive,
/// so coming back to a tab shows it as it was.
class Tabs extends StatefulWidget {
  const Tabs({
    super.key,
    required this.agents,
    required this.projects,
    required this.machines,
    required this.settings,
    this.settingsDot,
    this.extra,
  });

  /// One more button after Settings (a mod's): it opens a page, it is not a tab.
  final ({IconData icon, String label, VoidCallback onTap})? extra;

  final Widget agents;
  final Widget projects;
  final Widget machines;
  final Widget settings;

  /// A quiet dot on Settings (a newer release is out); not the attention colour.
  final ValueListenable<bool>? settingsDot;

  @override
  State<Tabs> createState() => _TabsState();
}

class _TabsState extends State<Tabs> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          widget.agents,
          widget.projects,
          widget.machines,
          widget.settings,
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) =>
            i == 4 ? widget.extra?.onTap() : setState(() => _index = i),
        destinations: [
          NavigationDestination(
            icon: Icon(Icons.inbox_outlined),
            selectedIcon: Icon(Icons.inbox),
            label: 'Agents',
          ),
          NavigationDestination(
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder),
            label: 'Projects',
          ),
          NavigationDestination(
            icon: Icon(Icons.dns_outlined),
            selectedIcon: Icon(Icons.dns),
            label: 'Machines',
          ),
          NavigationDestination(
            icon: _Dotted(
              dot: widget.settingsDot,
              child: const Icon(Icons.settings_outlined),
            ),
            selectedIcon: _Dotted(
              dot: widget.settingsDot,
              child: const Icon(Icons.settings),
            ),
            label: 'Settings',
          ),
          if (widget.extra case final e?)
            NavigationDestination(
              key: const Key('tab-extra'),
              icon: Icon(e.icon),
              label: e.label,
            ),
        ],
      ),
    );
  }
}

class _Dotted extends StatelessWidget {
  const _Dotted({required this.dot, required this.child});

  final ValueListenable<bool>? dot;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final d = dot;
    if (d == null) return child;
    return ValueListenableBuilder(
      valueListenable: d,
      builder: (context, on, _) => Badge(
        isLabelVisible: on,
        smallSize: 8,
        backgroundColor: Tk.accent,
        child: child,
      ),
    );
  }
}
