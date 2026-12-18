import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/models/machine_profile.dart';
import 'package:pocketdevdesk/data/repositories/machines_repository.dart';
import 'package:pocketdevdesk/data/services/machine_store.dart';
import 'package:pocketdevdesk/ui/ai/ai.dart';
import 'package:pocketdevdesk/ui/machines/backend_icon.dart';
import 'package:pocketdevdesk/ui/machines/machines_screen.dart';

import 'support/fakes.dart';
import 'support/memory_store.dart';

void main() {
  testWidgets('each_machine_leads_with_its_source_icon_and_names_it', (
    tester,
  ) async {
    final repository = MachinesRepository(
      store: MachineStore(MemorySecretStore()),
      linkFactory: FakeLink.new,
    );
    for (final b in MachineBackend.values) {
      await repository.save(
        MachineProfile(
          id: b.flag,
          name: 'Desk ${b.flag}',
          host: 'desk.local',
          user: 'me',
          auth: const PasswordAuth('pw'),
          hostKey: 'ssh-ed25519:aa',
          backend: b,
        ),
      );
    }
    await tester.pumpWidget(
      MaterialApp(home: MachinesScreen(repository: repository)),
    );
    await tester.pump();
    for (final b in MachineBackend.values) {
      final card = find.byKey(Key('machine-${b.flag}'));
      await tester.ensureVisible(card);
      final icon = tester.widget<BackendIcon>(
        find.descendant(of: card, matching: find.byType(BackendIcon)),
      );
      expect(icon.backend, b);
      expect(
        find.descendant(of: card, matching: find.text(b.label)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('me@desk.local:22')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.byType(AiExperimentalPill)),
        b == MachineBackend.ovchar ? findsOneWidget : findsNothing,
      );
    }
  });
}
