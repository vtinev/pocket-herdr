import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:dartssh2/dartssh2.dart';

/// SSH key pairs the app makes for the person, in the formats `ssh` and `authorized_keys` use.
class Keys {
  const Keys._();

  static final _rng = Random.secure();
  static const _comment = 'pocketdevdesk';
  static const _type = 'ssh-ed25519';

  static Future<({String privatePem, String publicLine})>
  generateEd25519() async {
    final pair = await Ed25519().newKeyPair();
    final seed = await pair.extractPrivateKeyBytes();
    final pub = (await pair.extractPublicKey()).bytes;
    final pubBlob = _join([_string(utf8.encode(_type)), _string(pub)]);

    // The unencrypted private section: two equal check numbers, the key, a comment, padding.
    final check = Uint8List.fromList(
      List.generate(4, (_) => _rng.nextInt(256)),
    );
    final section = BytesBuilder()
      ..add(check)
      ..add(check)
      ..add(_string(utf8.encode(_type)))
      ..add(_string(pub))
      ..add(_string([...seed, ...pub]))
      ..add(_string(utf8.encode(_comment)));
    for (var pad = 1; section.length % 8 != 0; pad++) {
      section.addByte(pad);
    }

    final file = _join([
      utf8.encode('openssh-key-v1\x00'),
      _string(utf8.encode('none')),
      _string(utf8.encode('none')),
      _string(const []),
      _u32(1),
      _string(pubBlob),
      _string(section.toBytes()),
    ]);
    final b64 = base64.encode(file);
    final lines = [
      for (var i = 0; i < b64.length; i += 70)
        b64.substring(i, i + 70 > b64.length ? b64.length : i + 70),
    ];
    return (
      privatePem:
          '-----BEGIN OPENSSH PRIVATE KEY-----\n${lines.join('\n')}\n-----END OPENSSH PRIVATE KEY-----\n',
      publicLine: '$_type ${base64.encode(pubBlob)} $_comment',
    );
  }

  /// Whether the SSH client can use this text as a private key. An encrypted key counts:
  /// it is unlocked with its passphrase when it is used.
  static bool looksLikePrivateKey(String pem) {
    if (pem.trim().isEmpty) {
      return false;
    }
    try {
      if (SSHKeyPair.isEncryptedPem(pem)) {
        return true;
      }
      return SSHKeyPair.fromPem(pem).isNotEmpty;
    } on Object {
      return false;
    }
  }

  static List<int> _u32(int n) => [
    (n >> 24) & 255,
    (n >> 16) & 255,
    (n >> 8) & 255,
    n & 255,
  ];

  static List<int> _string(List<int> bytes) => [
    ..._u32(bytes.length),
    ...bytes,
  ];

  static Uint8List _join(List<List<int>> parts) =>
      Uint8List.fromList([for (final p in parts) ...p]);
}
