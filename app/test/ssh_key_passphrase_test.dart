import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/services/ssh_link.dart';

// A throwaway ed25519 key, encrypted with the passphrase "secret".
const _pem = '''
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHIAAAAGYmNyeXB0AAAAGAAAABDzzmRvrU
UWrEK1t78kEWeZAAAAGAAAAAEAAAAzAAAAC3NzaC1lZDI1NTE5AAAAIKfw80zYUGgKuNVf
U7Q4avbkTHlNDSGzkaoskWEwZN3BAAAAkAzE7oAnQV6WIZqMYRKAjO9uVjQM1yyGXTgBhr
GdHKAJOZ0bluTpFlN9xC2Avl3pDlu1yIw3T7DTcl1vSGP68t4D6nzo4fQrDGaUfGmEi8Fh
krR/ctYXNABzyd+vDH+H3sxMhs83eJhYVseoXW6pNZJg39OOp3zDReWzqY99yG/Xk4s9d3
yxwQHD6mLgpnzAQg==
-----END OPENSSH PRIVATE KEY-----
''';

void main() {
  test('a_wrong_key_passphrase_is_an_auth_failure_not_unreachable', () {
    expect(parseIdentities(_pem, 'secret'), isNotEmpty);
    expect(
      () => parseIdentities(_pem, 'nope'),
      throwsA(
        isA<LinkError>()
            .having((e) => e.kind, 'kind', LinkFailure.authFailed)
            .having((e) => e.detail, 'detail', 'the key passphrase is wrong'),
      ),
    );
  });
}
