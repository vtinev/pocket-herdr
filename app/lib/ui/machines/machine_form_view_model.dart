import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../data/models/machine_profile.dart';
import '../../data/repositories/machines_repository.dart';
import '../../data/services/backends_found.dart';
import '../../data/services/keys.dart';
import '../../data/services/link.dart';
import '../shell/toast.dart';

enum MachineField { name, host, port, user, jumpHost, hcSession, auth }

enum AuthMode { generate, importKey, password }

/// A pinned host key that did not match on the last Test.
class KeyChange {
  const KeyChange({
    required this.jump,
    required this.pinned,
    required this.presented,
  });

  /// True when it is the jump host's key; else the machine's.
  final bool jump;

  /// The key trusted until now (`type:hex`).
  final String pinned;

  /// The key presented instead (`type:hex`).
  final String presented;
}

/// The machine form's state. Everything typed stays here, so a failed Test or Save never
/// costs the person their input.
class MachineFormViewModel extends ChangeNotifier {
  MachineFormViewModel({required this.repository, this.editing, this.toasts}) {
    final e = editing;
    if (e != null) {
      _hostKeyPin = e.hostKey;
      _jumpKeyPin = e.jumpHostKey;
      name = e.name;
      host = e.host;
      portText = '${e.port}';
      user = e.user;
      jumpHost = e.jumpHost ?? '';
      hcSession = e.hcSession;
      _backend = e.backend;
      final auth = e.auth;
      if (auth is PasswordAuth) {
        mode = AuthMode.password;
        password = auth.password;
      } else if (auth is KeyAuth) {
        mode = AuthMode.importKey;
        privateKeyText = auth.privateKeyPem;
        passphrase = auth.passphrase ?? '';
      }
    }
  }

  final MachinesRepository repository;
  final MachineProfile? editing;
  final Toasts? toasts;

  String _name = '';
  String _host = '';
  String _portText = '22';
  String _user = '';
  String _jumpHost = '';
  String _hcSession = 'default';
  String _password = '';
  String _privateKeyText = '';
  String _passphrase = '';
  AuthMode mode = AuthMode.generate;
  MachineBackend _backend = MachineBackend.hc;
  String? publicKeyLine;

  /// The machine's key the last Test saw, and the host, port and jump host it saw it
  /// at: a key seen at one address is never pinned for another.
  String? _testHostKey;
  (String, int, String?)? _testHostKeyAt;

  /// The saved machine's pins, changed only by [trustNewKey].
  String? _hostKeyPin;
  String? _jumpKeyPin;

  /// The profile the last Test was run with.
  MachineProfile? _tested;

  /// A pinned key that did not match on the last Test, until it is trusted or tested again.
  KeyChange? get keyChange => _keyChange;
  KeyChange? _keyChange;

  /// True while [trustNewKey] writes the new key.
  bool trusting = false;

  List<TestProgress> testSteps = const [];
  bool testing = false;

  String get name => _name;
  set name(String v) => _set(() => _name = v);
  String get host => _host;
  set host(String v) => _set(() => _host = v);
  String get portText => _portText;
  set portText(String v) => _set(() => _portText = v);
  String get user => _user;
  set user(String v) => _set(() => _user = v);
  String get jumpHost => _jumpHost;
  set jumpHost(String v) => _set(() => _jumpHost = v);
  String get hcSession => _hcSession;
  set hcSession(String v) => _set(() => _hcSession = v);
  String get password => _password;
  set password(String v) => _set(() => _password = v);
  String get privateKeyText => _privateKeyText;
  set privateKeyText(String v) => _set(() => _privateKeyText = v);
  String get passphrase => _passphrase;
  set passphrase(String v) => _set(() => _passphrase = v);

  void _set(void Function() change) {
    change();
    notifyListeners();
  }

  void useAuth(AuthMode m) => _set(() => mode = m);

  /// What pocketd serves: the saved machine's, changed only by [chooseBackend]. A Test
  /// proposes one but never switches it.
  MachineBackend get backend => _backend;

  void chooseBackend(MachineBackend b) => _set(() => _backend = b);

  /// What the last Test found on the machine, once it got that far.
  BackendsFound? get found => testSteps.map((s) => s.found).nonNulls.lastOrNull;

  /// What was found, in one line for the person.
  static String foundText(BackendsFound f) {
    final parts = [
      if (f.hcInstalled)
        f.hcRunning ? 'herdr-core' : 'herdr-core (not running)',
      if (f.tmuxInstalled)
        [
          'tmux',
          ?f.tmuxVersion,
          if (!f.tmuxServer) '(no sessions yet)',
        ].join(' '),
    ];
    return parts.isEmpty
        ? 'Found neither herdr-core nor tmux.'
        : 'Found ${parts.join(' and ')}.';
  }

  /// Whether Ovchar's sessions outlive a logout there; `null` when pocketd did not say.
  static String? ovcharLogoutText(BackendsFound f) => switch (f.ovcharLogout) {
    'keeps' => 'Ovchar sessions keep running after you log out.',
    'ends' => [
      'Ovchar sessions end when you log out.',
      ?f.ovcharLogoutReason,
    ].join(' '),
    'unknown' => [
      "Couldn't tell whether Ovchar sessions outlive a logout.",
      ?f.ovcharLogoutReason,
    ].join(' '),
    _ => null,
  };

  Future<void> generateKey() async {
    final key = await Keys.generateEd25519();
    _set(() {
      mode = AuthMode.generate;
      _privateKeyText = key.privatePem;
      publicKeyLine = key.publicLine;
    });
  }

  int? get _port {
    final n = int.tryParse(_portText.trim());
    return n != null && n >= 1 && n <= 65535 ? n : null;
  }

  static final _session = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
  static final _jump = RegExp(r'^([^@\s]+@)?[^@:\s]+(:\d{1,5})?$');

  /// Why a field cannot be saved, or `null` when it is fine.
  String? errorFor(MachineField field) => switch (field) {
    MachineField.name =>
      _name.trim().isEmpty ? 'Give this machine a name.' : null,
    MachineField.host => _hostError(),
    MachineField.port =>
      _port == null ? 'The port is a number from 1 to 65535.' : null,
    MachineField.user => _user.trim().isEmpty ? 'Enter the user name.' : null,
    MachineField.jumpHost =>
      _jumpHost.trim().isEmpty || _jump.hasMatch(_jumpHost.trim())
          ? null
          : 'Use user@host or host:port.',
    MachineField.hcSession =>
      _session.hasMatch(_hcSession)
          ? null
          : 'Letters, digits, - and _ only, up to 64.',
    MachineField.auth => switch (mode) {
      AuthMode.password => _password.isEmpty ? 'Enter the password.' : null,
      AuthMode.generate =>
        Keys.looksLikePrivateKey(_privateKeyText)
            ? null
            : 'Generate a key, or choose another way to sign in.',
      AuthMode.importKey =>
        Keys.looksLikePrivateKey(_privateKeyText)
            ? null
            : 'That is not a private key the app can use.',
    },
  };

  static final _hostChars = RegExp(r'^[A-Za-z0-9._:\-\[\]]+$');

  String? _hostError() {
    final h = _host.trim();
    if (h.isEmpty) return 'Enter the machine address.';
    if (h.contains('://') || h.contains('/')) {
      return 'Enter the address without http:// or a path, like 192.168.1.5 or my-pc.local.';
    }
    // host:port belongs in the Port field; IPv6 literals have several colons.
    final colons = ':'.allMatches(h).length;
    if (!_hostChars.hasMatch(h) || (colons == 1)) {
      return 'Enter just the address. The port goes in the Port field.';
    }
    return null;
  }

  List<MachineField> get invalidFields => [
    for (final f in MachineField.values)
      if (errorFor(f) != null) f,
  ];

  bool get valid => invalidFields.isEmpty;

  MachineProfile _profile() {
    final e = editing;
    final sameAddress = e != null && e.host == _host.trim() && e.port == _port;
    return MachineProfile(
      id: e?.id ?? _newId,
      name: _name.trim(),
      host: _host.trim(),
      port: _port ?? 22,
      user: _user.trim(),
      auth: mode == AuthMode.password
          ? PasswordAuth(_password)
          : KeyAuth(
              privateKeyPem: _privateKeyText,
              passphrase: _passphrase.isEmpty ? null : _passphrase,
            ),
      jumpHost: _jumpHost.trim().isEmpty ? null : _jumpHost.trim(),
      hcSession: _hcSession,
      backend: _backend,
      // A key trusted for another address is not trusted for this one.
      hostKey: sameAddress
          ? _hostKeyPin
          : (_testHostKeyAt == _address ? _testHostKey : null),
      // Pinned on the first connection; a new jump host is not trusted with the old key.
      jumpHostKey: e != null && e.jumpHost == _jumpHost.trim()
          ? _jumpKeyPin
          : null,
    );
  }

  /// Where the form points now: host, port and jump host.
  (String, int, String?) get _address {
    final jump = _jumpHost.trim();
    return (_host.trim(), _port ?? 22, jump.isEmpty ? null : jump);
  }

  static final _rng = Random.secure();

  /// Chosen once, so saving the same new machine twice updates it instead of adding another.
  late final String _newId = List.generate(
    8,
    (_) => _rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  /// The one line to show for a failed Test: what to do next.
  String? get testFailureText => testSteps
      .where((s) => s.status == TestStatus.failed)
      .map((s) => s.nextStep)
      .firstOrNull;

  String? get testFailureDetail => testSteps
      .where((s) => s.status == TestStatus.failed)
      .map((s) => s.detail)
      .firstOrNull;

  LinkFailure? get testFailure => testSteps
      .where((s) => s.status == TestStatus.failed)
      .map((s) => s.failure)
      .firstOrNull;

  Future<void> runTest() async {
    if (!valid || testing) {
      notifyListeners();
      return;
    }
    testing = true;
    testSteps = const [];
    _keyChange = null;
    final tested = _tested = _profile();
    _testHostKey = null;
    _testHostKeyAt = (tested.host, tested.port, tested.jumpHost);
    notifyListeners();
    try {
      await for (final p in repository.test(tested)) {
        testSteps = [...testSteps.where((s) => s.step != p.step), p];
        if (p.hostKey != null) {
          _testHostKey = p.hostKey;
        }
        final presented = p.presentedKey;
        final pinned = p.jump ? tested.jumpHostKey : tested.hostKey;
        if (p.failure == LinkFailure.hostKeyChanged &&
            presented != null &&
            pinned != null) {
          _keyChange = KeyChange(
            jump: p.jump,
            pinned: pinned,
            presented: presented,
          );
        }
        notifyListeners();
      }
    } finally {
      testing = false;
      notifyListeners();
    }
  }

  /// True when the new key can be trusted now: a saved machine, a [keyChange], and the
  /// address, port, user and jump host are still the tested ones, in the form and in
  /// the saved machine.
  bool get canTrustNewKey {
    final t = _tested;
    final e = editing;
    final jump = _jumpHost.trim();
    return _keyChange != null &&
        !testing &&
        !trusting &&
        t != null &&
        e != null &&
        t.host == e.host &&
        t.port == e.port &&
        t.user == e.user &&
        t.jumpHost == e.jumpHost &&
        t.host == _host.trim() &&
        t.port == _port &&
        t.user == _user.trim() &&
        t.jumpHost == (jump.isEmpty ? null : jump);
  }

  /// Trust the key in [keyChange]: write only that one pin, then Test again.
  Future<void> trustNewKey() async {
    final change = _keyChange;
    final tested = _tested;
    if (change == null || tested == null || !canTrustNewKey) return;
    trusting = true;
    notifyListeners();
    final result = await repository.repin(
      tested,
      jump: change.jump,
      presentedKey: change.presented,
    );
    trusting = false;
    switch (result) {
      case RepinResult.failed:
        toasts?.show(
          'The new key could not be saved. The old one is still trusted.',
        );
        notifyListeners();
      case RepinResult.changed:
        _keyChange = null;
        toasts?.show('This machine was changed meanwhile. Test again.');
        notifyListeners();
      case RepinResult.done:
        if (change.jump) {
          _jumpKeyPin = change.presented;
        } else {
          _hostKeyPin = change.presented;
        }
        _keyChange = null;
        notifyListeners();
        await runTest();
    }
  }

  /// Save the machine. `null` (and nothing saved) when a field is invalid.
  Future<MachineProfile?> save() async {
    if (!valid) {
      notifyListeners();
      return null;
    }
    final profile = _profile();
    await repository.save(profile);
    return profile;
  }
}
