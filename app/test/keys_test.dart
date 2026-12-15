import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/services/keys.dart';

void main() {
  test('generated_key_is_openssh_ed25519', () async {
    final key = await Keys.generateEd25519();
    expect(key.publicLine, startsWith('ssh-ed25519 '));
    expect(key.publicLine, endsWith(' pocketdevdesk'));
    expect(key.privatePem, startsWith('-----BEGIN OPENSSH PRIVATE KEY-----'));
    expect(
      key.privatePem.trimRight(),
      endsWith('-----END OPENSSH PRIVATE KEY-----'),
    );

    // The private key loads in the SSH client, and is the pair of the public line.
    final pairs = SSHKeyPair.fromPem(key.privatePem);
    expect(pairs, hasLength(1));
    final blob = base64.encode(pairs.single.toPublicKey().encode());
    expect(key.publicLine.split(' ')[1], blob);
  });

  test('every generated key is different', () async {
    final a = await Keys.generateEd25519();
    final b = await Keys.generateEd25519();
    expect(a.publicLine, isNot(b.publicLine));
    expect(a.privatePem, isNot(b.privatePem));
  });

  test('looksLikePrivateKey accepts what the SSH client can load and rejects the rest', () async {
    expect(
      Keys.looksLikePrivateKey((await Keys.generateEd25519()).privatePem),
      isTrue,
    );
    expect(Keys.looksLikePrivateKey('hunter2'), isFalse);
    expect(
      Keys.looksLikePrivateKey(
        '-----BEGIN OPENSSH PRIVATE KEY-----\nnot a key\n-----END OPENSSH PRIVATE KEY-----',
      ),
      isFalse,
    );
    expect(Keys.looksLikePrivateKey(''), isFalse);
  });
}
