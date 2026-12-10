/// Transport security helpers shared by ACP, Step, Tether and WebView pages.
///
/// The app never terminates TLS itself; it can only help users avoid sending
/// prompts and workspace paths over plaintext connections, and keep secrets out
/// of logs and diagnostics.
final class TransportSecurity {
  const TransportSecurity._();

  static const _secretKeys = {
    'token',
    'key',
    'secret',
    'code',
    'password',
    'authorization',
    'access_token',
    'api_key',
  };

  static bool isLoopbackHost(String host) {
    final value = host.toLowerCase();
    return value == '127.0.0.1' ||
        value == '::1' ||
        value == 'localhost' ||
        value == '0:0:0:0:0:0:0:1';
  }

  /// Loopback, link-local, RFC1918 and mDNS names that agent-supplied media
  /// must not reach (SSRF / local service probing).
  static bool isPrivateHost(String host) {
    final value = host.toLowerCase();
    if (isLoopbackHost(value) || value.endsWith('.local')) return true;
    final parts = value.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((part) => part == null)) return false;
    final a = parts[0]!;
    final b = parts[1]!;
    return a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168) ||
        (a == 169 && b == 254) ||
        (a == 0);
  }

  static bool isSafeRemoteHttp(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.host.isEmpty) return false;
    if (uri.scheme != 'http' && uri.scheme != 'https') return false;
    return !isPrivateHost(uri.host);
  }

  static bool isPlaintextScheme(String scheme) {
    final value = scheme.toLowerCase();
    return value == 'ws' || value == 'http';
  }

  static bool isEncryptedScheme(String scheme) {
    final value = scheme.toLowerCase();
    return value == 'wss' || value == 'https';
  }

  /// True when traffic would leave the machine without TLS.
  ///
  /// Loopback plaintext is normal for local agents; a remote `ws://` or
  /// `http://` target is the case that needs an explicit confirmation.
  static bool isRemotePlaintext(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return false;
    if (!isPlaintextScheme(uri.scheme)) return false;
    return !isLoopbackHost(uri.host);
  }

  /// True when persisting this URL would write a credential to local storage.
  static bool hasSecretQuery(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return false;
    if (uri.userInfo.isNotEmpty) return true;
    final fragment = uri.fragment.toLowerCase();
    if (fragment.contains('access_token=') || fragment.contains('token=')) {
      return true;
    }
    return uri.queryParameters.keys.any(
      (key) => _secretKeys.contains(key.toLowerCase()),
    );
  }

  /// The same URL with credentials and secret query values replaced.
  static Uri redactUri(Uri uri) {
    var redacted = uri;
    if (redacted.userInfo.isNotEmpty) {
      redacted = redacted.replace(userInfo: '***');
    }
    if (redacted.queryParameters.isEmpty) return redacted;
    final params = <String, String>{};
    var changed = false;
    redacted.queryParameters.forEach((key, value) {
      if (_secretKeys.contains(key.toLowerCase())) {
        params[key] = '***';
        changed = true;
      } else {
        params[key] = value;
      }
    });
    return changed ? redacted.replace(queryParameters: params) : redacted;
  }

  static String redactUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || !uri.hasScheme) return redactText(rawUrl);
    return redactUri(uri).toString();
  }

  /// Redacts token-like `key=value` pairs in free-form diagnostics.
  static String redactText(String text) {
    return text.replaceAllMapped(
      RegExp(
        r'''((?:token|key|secret|code|password|authorization|api_key)=)[^&\s"']+''',
        caseSensitive: false,
      ),
      (match) => '${match.group(1)}***',
    );
  }
}
