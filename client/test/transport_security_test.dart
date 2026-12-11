import 'package:agent_shell_mvp/services/transport_security.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('loopback plaintext is treated as local', () {
    expect(
      TransportSecurity.isRemotePlaintext('ws://127.0.0.1:8790/zcode'),
      isFalse,
    );
    expect(TransportSecurity.isRemotePlaintext('ws://localhost:8790'), isFalse);
    expect(TransportSecurity.isRemotePlaintext('http://[::1]:8080/'), isFalse);
  });

  test('remote plaintext is flagged, TLS is not', () {
    expect(
      TransportSecurity.isRemotePlaintext('ws://192.168.1.8:8790/zcode'),
      isTrue,
    );
    expect(
      TransportSecurity.isRemotePlaintext('http://agent.example.com/'),
      isTrue,
    );
    expect(
      TransportSecurity.isRemotePlaintext('wss://agent.example.com/zcode'),
      isFalse,
    );
    expect(
      TransportSecurity.isRemotePlaintext('https://agent.example.com/'),
      isFalse,
    );
  });

  test('redaction removes credentials and secret query values', () {
    final redacted = TransportSecurity.redactUrl(
      'wss://user:pass@host.example/ws?token=abc123&cwd=/tmp&api_key=zzz',
    );
    expect(redacted, isNot(contains('abc123')));
    expect(redacted, isNot(contains('zzz')));
    expect(redacted, isNot(contains('user:pass')));
    expect(redacted, contains('cwd='));
    expect(redacted, contains('token='));
    expect(redacted, contains('***'));
  });

  test('free-form diagnostics redact token-like pairs', () {
    final text = TransportSecurity.redactText(
      'connect failed token=abc123 key=xyz code=123456',
    );
    expect(text, isNot(contains('abc123')));
    expect(text, isNot(contains('xyz')));
    expect(text, isNot(contains('123456')));
    expect(text, contains('token=***'));
  });

  test('secret-bearing URLs are refused for local persistence', () {
    expect(TransportSecurity.hasSecretQuery('https://x.test/?token=a'), isTrue);
    expect(TransportSecurity.hasSecretQuery('https://u:p@x.test/'), isTrue);
    expect(
      TransportSecurity.hasSecretQuery('https://x.test/path?q=1'),
      isFalse,
    );
  });
  privateHosts();
  redaction();
}

void privateHosts() {
  group('isPrivateHost', () {
    test('refuses loopback and private IPv4 ranges', () {
      for (final host in [
        '127.0.0.1',
        '127.8.8.8',
        '0.0.0.0',
        '10.1.2.3',
        '172.16.0.1',
        '172.31.255.254',
        '192.168.1.8',
        '169.254.169.254',
        '100.64.0.1',
        '198.18.0.1',
      ]) {
        expect(TransportSecurity.isPrivateHost(host), isTrue, reason: host);
      }
    });

    test('refuses IPv6 loopback, mapped, unique-local and link-local', () {
      for (final host in [
        '::1',
        '::',
        '[::1]',
        '0:0:0:0:0:0:0:1',
        '::ffff:127.0.0.1',
        '::ffff:10.0.0.1',
        '::ffff:a9fe:a9fe',
        '::127.0.0.1',
        'fd00::1',
        'fc00::',
        'fe80::1',
        'fe80::1%en0',
        '[fe80::1%25en0]',
        'ff02::1',
      ]) {
        expect(TransportSecurity.isPrivateHost(host), isTrue, reason: host);
      }
    });

    test('refuses local names and their trailing-dot forms', () {
      for (final host in [
        'localhost',
        'LOCALHOST.',
        'api.localhost',
        'printer.local',
        'db.internal',
        'nas.localdomain',
        'host.home.arpa',
        '',
      ]) {
        expect(TransportSecurity.isPrivateHost(host), isTrue, reason: host);
      }
    });

    test(
      'refuses the shortened, octal, hexadecimal and decimal IPv4 forms',
      () {
        for (final host in [
          '127.1',
          '0177.0.0.1',
          '0x7f.0.0.1',
          '0x7f.1',
          '2130706433',
          '0x7f000001',
          '10.1',
          '0300.0250.1.1',
          '2852039166',
        ]) {
          expect(TransportSecurity.isPrivateHost(host), isTrue, reason: host);
        }
      },
    );

    test('allows public addresses and ordinary names', () {
      for (final host in [
        '8.8.8.8',
        '1.1.1.1',
        '100.128.0.1',
        '172.32.0.1',
        '172.15.0.1',
        '2606:4700:4700::1111',
        '2001:db8::1',
        'example.com',
        'dead.beef',
        'example.com.',
      ]) {
        expect(TransportSecurity.isPrivateHost(host), isFalse, reason: host);
      }
    });
  });
}

void redaction() {
  group('redactText', () {
    test('removes bearer, basic and token credentials', () {
      final text = TransportSecurity.redactText(
        'Authorization: Bearer abcdefghij12345\n'
        'Proxy-Authenticate: Basic dXNlcjpwYXNzdzAwZA==\n'
        'X-Api-Key: 0123456789abcdef\n'
        '{"access_token": "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcdefghijklmnop", "cwd": "/tmp"}',
      );
      expect(text, isNot(contains('abcdefghij12345')));
      expect(text, isNot(contains('dXNlcjpwYXNzdzAwZA')));
      expect(text, isNot(contains('0123456789abcdef')));
      expect(text, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
      expect(text, contains('cwd'));
    });

    test('removes well-known provider key formats', () {
      for (final secret in [
        'sk-ant-api03-abcdefghijklmnopqrstuvwxyz',
        'ghp_abcdefghijklmnopqrstuvwxyz012345',
        'github_pat_abcdefghijklmnopqrstuvwxyz012345',
        'AKIAIOSFODNN7EXAMPLE',
        'AIzaSyA-1234567890abcdefghijklmnopqrstu',
        'xoxb-123456789012-abcdefghij',
      ]) {
        expect(
          TransportSecurity.redactText('error from $secret rejected'),
          isNot(contains(secret)),
          reason: secret,
        );
      }
    });

    test('keeps ordinary text intact', () {
      const text = 'connection refused: workspace /Users/me/project is busy';
      expect(TransportSecurity.redactText(text), text);
    });
  });
}
