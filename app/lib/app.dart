import 'package:material_ui/material_ui.dart';

class PocketHerdrApp extends StatelessWidget {
  const PocketHerdrApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'pocket-herdr',
      theme: ThemeData.dark(useMaterial3: true),
      home: const Scaffold(body: Center(child: Text('pocket-herdr'))),
    );
  }
}
