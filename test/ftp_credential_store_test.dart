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

  test('mergeProfiles keeps local password and restores a legacy cloud one', () {
    final local = {
      'Getty': {
        'host': 'ftp.example.com',
        'username': 'wire',
        'password': 'local-secret',
      },
      'Desk': {
        'host': 'desk.example.com',
        'username': 'desk',
      },
    };
    final cloud = {
      'Getty': {
        'host': '',
        'username': 'wire',
        'password': 'old-cloud-secret',
      },
      'Desk': {
        'host': 'desk.example.com',
        'username': 'desk',
        'password': 'from-before-keychain',
      },
    };

    final merged = FtpCredentialStore.mergeProfiles(
      local: local,
      cloud: cloud,
    );

    expect(merged['Getty']!['host'], 'ftp.example.com');
    expect(merged['Getty']!['password'], 'local-secret');
    expect(merged['Desk']!['password'], 'from-before-keychain');
  });

  test('mergeProfiles keeps a local-only profile', () {
    final merged = FtpCredentialStore.mergeProfiles(
      local: {
        'Only here': {'host': 'local.example.com', 'password': 'p'},
      },
      cloud: {},
    );

    expect(merged['Only here']!['host'], 'local.example.com');
    expect(merged['Only here']!['password'], 'p');
  });
}
