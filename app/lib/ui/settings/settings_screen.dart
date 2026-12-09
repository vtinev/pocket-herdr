import 'package:material_ui/material_ui.dart';

import '../../data/app_info.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          const ListTile(title: Text('Version'), trailing: Text(appVersion)),
          ListTile(
            title: const Text('Licences'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'pocket-herdr',
              applicationVersion: appVersion,
            ),
          ),
        ],
      ),
    );
  }
}
