import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/app.dart';
import 'package:pocketdevdesk/data/models/machine_profile.dart';
import 'package:pocketdevdesk/data/services/notifier.dart';

void main() {
  test('an_ask_notification_is_private_on_the_lock_screen', () {
    expect(AndroidNotifier.asks.visibility, NotificationVisibility.private);
  });

  test('saving_the_trusted_host_key_is_not_a_reason_to_reconnect', () {
    const bare = MachineProfile(
      id: 'm',
      name: 'm',
      host: 'h',
      user: 'u',
      auth: PasswordAuth('p'),
    );
    final trusted = bare.copyWith(hostKey: 'k', jumpHostKey: 'j');
    expect(connectKey(trusted), connectKey(bare));
    expect(connectKey(bare.copyWith(host: 'other')), isNot(connectKey(bare)));
  });
}
