import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/pages/web_mini_app_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const home = 'https://zcode.z.ai/';

  group('isSameOrigin', () {
    test('the app site, on any path', () {
      expect(isSameOrigin('https://zcode.z.ai/chat/abc?x=1', home), isTrue);
      expect(isSameOrigin('https://zcode.z.ai', home), isTrue);
      expect(isSameOrigin('HTTPS://ZCODE.Z.AI/chat', home), isTrue);
    });

    test('another site, port or scheme is not', () {
      expect(isSameOrigin('https://example.com/', home), isFalse);
      expect(isSameOrigin('https://zcode.z.ai.evil.com/', home), isFalse);
      expect(isSameOrigin('https://evil-zcode.z.ai/', home), isFalse);
      expect(isSameOrigin('https://zcode-z.ai/', home), isFalse);
      expect(isSameOrigin('http://zcode.z.ai/', home), isFalse);
      expect(isSameOrigin('https://zcode.z.ai:8443/', home), isFalse);
    });

    test('anything without a web origin is not', () {
      expect(isSameOrigin('about:blank', home), isFalse);
      expect(isSameOrigin('file:///tmp/x.html', home), isFalse);
      expect(isSameOrigin('not a url', home), isFalse);
      expect(isSameOrigin('', home), isFalse);
      expect(isSameOrigin(null, home), isFalse);
      expect(isSameOrigin('https://zcode.z.ai/', null), isFalse);
    });

    test('the local proxy of a tether session is its own site', () {
      const proxy = 'http://127.0.0.1:41234';
      expect(isSameOrigin('$proxy/settings', proxy), isTrue);
      expect(isSameOrigin('http://127.0.0.1:41235/', proxy), isFalse);
      expect(isSameOrigin('https://127.0.0.1:41234/', proxy), isFalse);
    });
  });

  group('originRule', () {
    test('anchors the origin and escapes what would match too much', () {
      final rule = originRule('https://zcode.z.ai/');
      // Written into a JavaScript string literal as is: each escape survives
      // the literal with its backslash.
      expect(rule, r'^https://zcode\\.z\\.ai$');
    });

    test('as the webview evaluates it, only the app origin matches', () {
      // The webview wraps the rule as new RegExp('<rule>'); reading the
      // literal turns each "\\" into "\".
      String pattern(String url) => originRule(url).replaceAll(r'\\', r'\');

      final zcode = RegExp(pattern('https://zcode.z.ai/'));
      expect(zcode.hasMatch('https://zcode.z.ai'), isTrue);
      expect(zcode.hasMatch('https://zcode-z.ai'), isFalse);
      expect(zcode.hasMatch('https://zcode.z.ai.evil.com'), isFalse);
      expect(zcode.hasMatch('http://zcode.z.ai'), isFalse);
      expect(zcode.hasMatch('https://evil.com/#https://zcode.z.ai'), isFalse);

      final proxy = RegExp(pattern('http://127.0.0.1:41234'));
      expect(proxy.hasMatch('http://127.0.0.1:41234'), isTrue);
      expect(proxy.hasMatch('http://127.0.0.1:412340'), isFalse);
    });

    test('an address without a web origin allows no origin', () {
      final none = RegExp(originRule('about:blank').replaceAll(r'\\', r'\'));
      expect(none.hasMatch('https://zcode.z.ai'), isFalse);
    });
  });

  group('initialWebAddress', () {
    test('opens where the user left it on the app site', () {
      const web = WebSpec(
        transport: WebTransportKind.direct,
        url: 'https://zcode.z.ai/',
        lastUrl: 'https://zcode.z.ai/chat/abc',
      );
      expect(initialWebAddress(web), 'https://zcode.z.ai/chat/abc');
    });

    test('ignores an address another site left behind', () {
      const web = WebSpec(
        transport: WebTransportKind.direct,
        url: 'https://zcode.z.ai/',
        lastUrl: 'https://evil.example/landing',
      );
      expect(initialWebAddress(web), 'https://zcode.z.ai/');
    });

    test('falls back to the entry address when nothing was saved', () {
      const web = WebSpec(
        transport: WebTransportKind.direct,
        url: 'https://zcode.z.ai/',
      );
      expect(initialWebAddress(web), 'https://zcode.z.ai/');
    });
  });
}
