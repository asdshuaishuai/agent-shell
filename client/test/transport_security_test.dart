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
}
