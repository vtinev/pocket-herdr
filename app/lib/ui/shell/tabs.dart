import 'package:material_ui/material_ui.dart';

/// The places of the app: Agents, Projects, Machines, Settings. All stay alive,
/// so coming back to a tab shows it as it was.
class Tabs extends StatefulWidget {
  const Tabs({
    super.key,
    required this.agents,
    required this.projects,
    required this.machines,
    required this.settings,
  });

  final Widget agents;
  final Widget projects;
  final Widget machines;
  final Widget settings;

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
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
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
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
