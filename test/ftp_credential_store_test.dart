import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/services/ftp_credential_store.dart';

void main() {
  test('stripPasswords removes password keys only', () {
    final input = {
      'Getty': {
        'host': 'ftp.example.com',
        'username': 'wire',
        'password': 'secret',
        'port': 21,
      },
      'AP': {
        'host': 'ap.example.com',
        'username': 'desk',
      },
    };

    final stripped = FtpCredentialStore.stripPasswords(input);

    expect(stripped['Getty']!.containsKey('password'), isFalse);
    expect(stripped['Getty']!['host'], 'ftp.example.com');
    expect(stripped['Getty']!['username'], 'wire');
    expect(stripped['Getty']!['port'], 21);
    expect(stripped['AP']!['host'], 'ap.example.com');
    // Original map unchanged.
    expect(input['Getty']!['password'], 'secret');
  });
}
