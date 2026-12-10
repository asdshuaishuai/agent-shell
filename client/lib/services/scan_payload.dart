import 'dart:convert';

sealed class ScanOutcome {
  const ScanOutcome();
}

class ScanWeb extends ScanOutcome {
  const ScanWeb(this.uri, {this.name});

  final Uri uri;
  final String? name;
}

class ScanTether extends ScanOutcome {
  const ScanTether(this.pairing, {this.name});

  final String pairing;
  final String? name;
}

class ScanAcp extends ScanOutcome {
  const ScanAcp(this.target, {required this.websocket, this.name});

  final String target;
  final bool websocket;
  final String? name;
}

class ScanUnknown extends ScanOutcome {
  const ScanUnknown(this.raw);

  final String raw;
}

/// Parses the three QR payloads the shell understands:
/// - an http(s) URL -> direct Web mini-app
/// - `endpointId#123456` (also 64-hex endpoint) -> Tether mini-app
/// - JSON manifests (`type: web | tether | acp`)
ScanOutcome parseScanPayload(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return ScanUnknown(raw);

  if (value.startsWith('{')) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map) {
        final manifest = decoded.cast<String, dynamic>();
        final type = (manifest['type'] ?? manifest['kind'] ?? '')
            .toString()
            .toLowerCase();
        final name = manifest['name']?.toString();
        final url = manifest['url']?.toString();

        if (url != null &&
            (type == 'web' || type == 'lightapp' || type.isEmpty)) {
          final uri = Uri.tryParse(url);
          if (uri != null &&
              (uri.scheme == 'http' || uri.scheme == 'https') &&
              uri.host.isNotEmpty) {
            return ScanWeb(uri, name: name);
          }
        }

        final endpoint =
            manifest['pairing']?.toString() ?? manifest['endpoint']?.toString();
        if (endpoint != null && endpoint.isNotEmpty) {
          final code = manifest['code']?.toString();
          final pairing = code != null && code.isNotEmpty
              ? '$endpoint#$code'
              : endpoint;
          return ScanTether(pairing, name: name);
        }

        final acpTarget =
            manifest['acp']?.toString() ?? (type == 'acp' ? url : null);
        if (acpTarget != null && acpTarget.isNotEmpty) {
          final uri = Uri.tryParse(acpTarget);
          final websocket = uri?.scheme == 'ws' || uri?.scheme == 'wss';
          return ScanAcp(acpTarget, websocket: websocket, name: name);
        }
      }
    } on FormatException {
      // Fall through to the plain-text forms.
    }
  }

  final uri = Uri.tryParse(value);
  if (uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty) {
    return ScanWeb(uri);
  }

  final hash = value.lastIndexOf('#');
  if (hash > 0 &&
      RegExp(r'^\d{6}$').hasMatch(value.substring(hash + 1).trim())) {
    return ScanTether(value);
  }
  if (RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value)) {
    return ScanTether(value);
  }

  return ScanUnknown(raw);
}
