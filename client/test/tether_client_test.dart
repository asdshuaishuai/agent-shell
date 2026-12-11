import 'package:agent_shell_mvp/services/tether_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the proxy token never leaves the phone with the request cookies', () {
    expect(
      TetherClient.withoutProxyCookie(
        'dsh_session=abc; as_proxy=run-secret-token; theme=dark',
      ),
      'dsh_session=abc; theme=dark',
    );
    expect(TetherClient.withoutProxyCookie('as_proxy=run-secret-token'), '');
    expect(TetherClient.withoutProxyCookie('as_proxy=x; as_proxy=y'), '');
    expect(TetherClient.withoutProxyCookie(''), '');
    // A cookie that merely starts with the same letters is not the proxy's.
    expect(TetherClient.withoutProxyCookie('as_proxying=1'), 'as_proxying=1');
  });
}
