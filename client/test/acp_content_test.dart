import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('formatTokenCount keeps small values and compacts thousands', () {
    expect(formatTokenCount(999), '999');
    expect(formatTokenCount(1200), '1.2k');
    expect(formatTokenCount(12400), '12.4k');
    expect(formatTokenCount(128000), '128.0k');
    expect(formatTokenCount(1500000), '1.5M');
  });

  test('image and resource events carry their wire fields', () {
    const image = AcpImage(
      data: 'AAAA',
      mimeType: 'image/png',
      uri: 'file:///preview.png',
    );
    expect(image.mimeType, 'image/png');
    expect(image.uri, 'file:///preview.png');

    const resource = AcpResource(
      name: 'lib/main.dart',
      uri: 'file:///lib/main.dart',
      mimeType: 'text/x-dart',
      size: 2048,
    );
    expect(resource.name, 'lib/main.dart');
    expect(resource.size, 2048);
  });
}
