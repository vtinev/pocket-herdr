/// How to sign in to a machine.
sealed class MachineAuth {
  const MachineAuth();

  factory MachineAuth.fromJson(Map<String, Object?> json) =>
      switch (json['type']) {
        'key' => KeyAuth(
          privateKeyPem: json['private_key_pem']! as String,
          passphrase: json['passphrase'] as String?,
        ),
        'password' => PasswordAuth(json['password']! as String),
        final other => throw FormatException('unknown auth type: $other'),
      };

  Map<String, Object?> toJson();
}

class KeyAuth extends MachineAuth {
  const KeyAuth({required this.privateKeyPem, this.passphrase});

  final String privateKeyPem;
  final String? passphrase;

  @override
  Map<String, Object?> toJson() => {
    'type': 'key',
    'private_key_pem': privateKeyPem,
    if (passphrase != null) 'passphrase': passphrase,
  };
}

class PasswordAuth extends MachineAuth {
  const PasswordAuth(this.password);

  final String password;

  @override
  Map<String, Object?> toJson() => {'type': 'password', 'password': password};
}

/// What pocketd watches on a machine: herdr-core, tmux, both, or Ovchar, the sessions
/// pocketd's own supervisor keeps (experimental).
enum MachineBackend {
  hc,
  tmux,
  both,
  ovchar;

  /// The value of pocketd's `--backend` flag, and of the profile's `backend` key.
  String get flag => name;

  /// A profile saved before release 2 has no `backend`: it is herdr-core.
  static MachineBackend parse(Object? s) => switch (s) {
    null || 'hc' => hc,
    'tmux' => tmux,
    'both' => both,
    'ovchar' => ovchar,
    final other => throw FormatException('unknown machine backend: $other'),
  };
}

/// A machine the person added. Holds secrets: it is stored only in secure storage.
class MachineProfile {
  const MachineProfile({
    required this.id,
    required this.name,
    required this.host,
    required this.user,
    required this.auth,
    this.port = 22,
    this.jumpHost,
    this.hcSession = 'default',
    this.hostKey,
    this.jumpHostKey,
    this.backend = MachineBackend.hc,
  });

  factory MachineProfile.fromJson(Map<String, Object?> json) {
    if (json['v'] != 1) {
      throw FormatException('unknown machine profile version: ${json['v']}');
    }
    return MachineProfile(
      id: json['id']! as String,
      name: json['name']! as String,
      host: json['host']! as String,
      port: json['port']! as int,
      user: json['user']! as String,
      auth: MachineAuth.fromJson(json['auth']! as Map<String, Object?>),
      jumpHost: json['jump_host'] as String?,
      hcSession: json['hc_session']! as String,
      hostKey: json['host_key'] as String?,
      jumpHostKey: json['jump_host_key'] as String?,
      backend: MachineBackend.parse(json['backend']),
    );
  }

  final String id;
  final String name;
  final String host;
  final int port;
  final String user;
  final MachineAuth auth;

  /// `[user@]host[:port]` of a machine to hop through.
  final String? jumpHost;
  final String hcSession;

  /// The host key trusted on first use, as `type:hex`. `null` until the first connection.
  final String? hostKey;

  /// The jump host's key, trusted on first use like [hostKey].
  final String? jumpHostKey;

  /// What pocketd serves on this machine. Chosen by the person after a Test.
  final MachineBackend backend;

  MachineProfile copyWith({
    String? name,
    String? host,
    int? port,
    String? user,
    MachineAuth? auth,
    String? jumpHost,
    String? hcSession,
    String? hostKey,
    String? jumpHostKey,
    MachineBackend? backend,
  }) => MachineProfile(
    id: id,
    name: name ?? this.name,
    host: host ?? this.host,
    port: port ?? this.port,
    user: user ?? this.user,
    auth: auth ?? this.auth,
    jumpHost: jumpHost ?? this.jumpHost,
    hcSession: hcSession ?? this.hcSession,
    hostKey: hostKey ?? this.hostKey,
    jumpHostKey: jumpHostKey ?? this.jumpHostKey,
    backend: backend ?? this.backend,
  );

  Map<String, Object?> toJson() => {
    'v': 1,
    'id': id,
    'name': name,
    'host': host,
    'port': port,
    'user': user,
    'auth': auth.toJson(),
    if (jumpHost != null) 'jump_host': jumpHost,
    'hc_session': hcSession,
    if (hostKey != null) 'host_key': hostKey,
    if (jumpHostKey != null) 'jump_host_key': jumpHostKey,
    'backend': backend.flag,
  };
}
