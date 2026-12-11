import 'dart:io';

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
    'refresh_token',
    'api_key',
    'apikey',
  };

  static String _hostKey(String host) {
    var value = host.trim().toLowerCase();
    if (value.startsWith('[') && value.endsWith(']')) {
      value = value.substring(1, value.length - 1);
    }
    final zone = value.indexOf('%');
    if (zone > 0) value = value.substring(0, zone);
    while (value.endsWith('.')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  static bool isLoopbackHost(String host) {
    final value = _hostKey(host);
    if (value.isEmpty) return false;
    if (value == 'localhost' || value.endsWith('.localhost')) return true;
    final address = InternetAddress.tryParse(value);
    if (address == null) return false;
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return bytes.isNotEmpty && bytes[0] == 127;
    }
    if (address.type == InternetAddressType.IPv6) {
      return bytes.length == 16 &&
          bytes.take(15).every((byte) => byte == 0) &&
          bytes[15] == 1;
    }
    return false;
  }

  static bool _isPrivateV4(List<int> bytes) {
    if (bytes.length != 4) return false;
    final a = bytes[0];
    final b = bytes[1];
    return a == 0 ||
        a == 10 ||
        a == 127 ||
        (a == 100 && b >= 64 && b <= 127) ||
        (a == 169 && b == 254) ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168) ||
        (a == 198 && (b == 18 || b == 19));
  }

  /// The IPv4 that a pre-CIDR address form denotes, or null when [value] is
  /// not one. The system resolver behind dart:io still accepts `127.1`,
  /// `0177.0.0.1`, `0x7f.1` and the single number `2130706433`, all of which
  /// are loopback; a strict parser would wave them through as hostnames.
  static List<int>? _legacyV4(String value) {
    if (!RegExp(r'^[0-9a-fA-FxX.]+$').hasMatch(value)) return null;
    final parts = value.split('.');
    if (parts.length > 4 || parts.any((part) => part.isEmpty)) return null;
    final numbers = <int>[];
    for (final part in parts) {
      var radix = 10;
      var digits = part;
      if (digits.length > 2 && digits.substring(0, 2).toLowerCase() == '0x') {
        radix = 16;
        digits = digits.substring(2);
      } else if (digits.length > 1 && digits.startsWith('0')) {
        radix = 8;
      }
      final number = int.tryParse(digits, radix: radix);
      if (number == null) return null;
      numbers.add(number);
    }
    var address = numbers.last;
    for (var i = 0; i < numbers.length - 1; i += 1) {
      if (numbers[i] > 0xff) return null;
      address += numbers[i] << (8 * (3 - i));
    }
    if (address < 0 || address > 0xffffffff) return null;
    return [
      (address >> 24) & 0xff,
      (address >> 16) & 0xff,
      (address >> 8) & 0xff,
      address & 0xff,
    ];
  }

  /// Loopback, link-local, RFC1918, IPv6 ULA and mDNS names that
  /// agent-supplied media must not reach (SSRF / local service probing).
  static bool isPrivateHost(String host) {
    final value = _hostKey(host);
    if (value.isEmpty) return true;
    if (value == 'localhost' ||
        value.endsWith('.localhost') ||
        value.endsWith('.local') ||
        value.endsWith('.internal') ||
        value.endsWith('.localdomain') ||
        value.endsWith('.home.arpa')) {
      return true;
    }
    final address = InternetAddress.tryParse(value);
    if (address == null) {
      final legacy = _legacyV4(value);
      return legacy != null && _isPrivateV4(legacy);
    }
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) return _isPrivateV4(bytes);
    if (address.type == InternetAddressType.IPv6) {
      if (bytes.length != 16) return false;
      // Unspecified (`::`) and loopback (`::1`).
      if (bytes.take(15).every((byte) => byte == 0) && bytes[15] <= 1) {
        return true;
      }
      // IPv4-mapped (`::ffff:a.b.c.d`) and the older IPv4-compatible form.
      if ((bytes[10] == 0xff && bytes[11] == 0xff) ||
          bytes.take(10).every((byte) => byte == 0)) {
        return _isPrivateV4(bytes.sublist(12));
      }
      // Unique local (fc00::/7), link-local (fe80::/10), site-local (fec0::/10),
      // multicast (ff00::/8).
      if ((bytes[0] & 0xfe) == 0xfc) return true;
      if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) return true;
      if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0xc0) return true;
      if (bytes[0] == 0xff) return true;
      return false;
    }
    return false;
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

  /// Redacts token-like `key=value` pairs and common credential formats in
  /// free-form diagnostics. Diagnostics can contain agent stderr, proxy errors
  /// and URL fragments, so this is deliberately broad.
  static String redactText(String text) {
    // Auth schemes first: `Authorization: Bearer <token>` has to lose the
    // token, which a plain `key: value` rule would stop short of.
    var output = text.replaceAllMapped(
      RegExp(
        r'\b(Basic|Bearer|Token)\s+[A-Za-z0-9._~+/=-]{8,}',
        caseSensitive: false,
      ),
      (match) => '${match.group(1)} ***',
    );
    output = output.replaceAllMapped(
      RegExp(
        r'''((?:token|key|secret|code|password|authorization|api_key|apikey|access_token|refresh_token)\s*[=:]\s*)[^&\s"']+''',
        caseSensitive: false,
      ),
      (match) => '${match.group(1)}***',
    );
    output = output.replaceAllMapped(
      RegExp(
        r'("?(?:token|api[_-]?key|secret|password|authorization|access_token|refresh_token)"?\s*[:=]\s*"?)([^",\s}]+)',
        caseSensitive: false,
      ),
      (match) => '${match.group(1)}***',
    );
    for (final pattern in const [
      // Provider key prefixes: OpenAI/Anthropic `sk-`, GitHub, AWS, Google.
      r'\bsk-[A-Za-z0-9_-]{8,}',
      r'\bgh[pousr]_[A-Za-z0-9]{20,}',
      r'\bgithub_pat_[A-Za-z0-9_]{20,}',
      r'\bAKIA[0-9A-Z]{16}',
      r'\bAIza[0-9A-Za-z_-]{35}',
      r'\bxox[baprs]-[A-Za-z0-9-]{10,}',
      // Signed tokens, e.g. the ones a first-party CLI prints on failure.
      r'\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}',
    ]) {
      output = output.replaceAll(RegExp(pattern, caseSensitive: false), '***');
    }
    return output;
  }
}
