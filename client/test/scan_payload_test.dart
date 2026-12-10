import 'package:agent_shell_mvp/services/scan_payload.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses an http(s) URL as a direct web mini-app', () {
    final outcome = parseScanPayload('https://qoder.com/chat?x=1');
    expect(outcome, isA<ScanWeb>());
    expect((outcome as ScanWeb).uri.host, 'qoder.com');
  });

  test('parses a dsh pairing string', () {
    final outcome = parseScanPayload(
      '9afb78ab990a6a0d9b74ab074799a809a110d7a802117db36fc2f720a60a9c9b#556822',
    );
    expect(outcome, isA<ScanTether>());
    expect((outcome as ScanTether).pairing.endsWith('#556822'), isTrue);
  });

  test('parses a bare 64-hex endpoint as tether', () {
    final outcome = parseScanPayload(
      '9afb78ab990a6a0d9b74ab074799a809a110d7a802117db36fc2f720a60a9c9b',
    );
    expect(outcome, isA<ScanTether>());
  });

  test('parses a JSON web manifest', () {
    final outcome = parseScanPayload(
      '{"type":"web","name":"Qoder","url":"https://qoder.com/"}',
    );
    expect(outcome, isA<ScanWeb>());
    expect((outcome as ScanWeb).name, 'Qoder');
  });

  test('parses a JSON tether manifest with endpoint and code', () {
    final outcome = parseScanPayload(
      '{"type":"tether","name":"dsh","endpoint":"abc","code":"123456"}',
    );
    expect(outcome, isA<ScanTether>());
    expect((outcome as ScanTether).pairing, 'abc#123456');
    expect(outcome.name, 'dsh');
  });

  test('parses a JSON acp manifest', () {
    final outcome = parseScanPayload(
      '{"type":"acp","name":"Remote","url":"wss://example.com/acp"}',
    );
    expect(outcome, isA<ScanAcp>());
    expect((outcome as ScanAcp).target, 'wss://example.com/acp');
    expect(outcome.websocket, isTrue);
  });

  test('keeps unknown payloads for display', () {
    final outcome = parseScanPayload('just some text');
    expect(outcome, isA<ScanUnknown>());
    expect((outcome as ScanUnknown).raw, 'just some text');
  });
}
