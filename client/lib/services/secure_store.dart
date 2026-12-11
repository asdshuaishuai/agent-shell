import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Small key/value hold for secrets that must not sit in preferences.
///
/// Keys are plain names; values are short strings such as a bridge token.
/// Nothing here is encrypted by the app: the protection comes from where the
/// value is kept (the device keychain, or a file only the owner can read).
abstract interface class SecureStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}

class MemorySecureStore implements SecureStore {
  final Map<String, String> _values = {};

  bool get isEmpty => _values.isEmpty;

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}

/// iOS keychain through the `agent_shell/secure_store` channel.
class KeychainSecureStore implements SecureStore {
  KeychainSecureStore([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel('agent_shell/secure_store');

  final MethodChannel _channel;

  @override
  Future<String?> read(String key) =>
      _channel.invokeMethod<String>('read', {'key': key});

  @override
  Future<void> write(String key, String value) =>
      _channel.invokeMethod<void>('write', {'key': key, 'value': value});

  @override
  Future<void> delete(String key) =>
      _channel.invokeMethod<void>('delete', {'key': key});
}

/// A JSON file with owner-only permissions, for desktop builds.
///
/// macOS keychain access is tied to the app's code-signing identity, which a
/// debug build changes on every compile; that would raise an authorization
/// prompt after each rebuild. The file gives the same protection level as the
/// bridge's own `bridge-token`: readable by this user only.
class FileSecureStore implements SecureStore {
  FileSecureStore({String? path, String? directory})
    : _fixedPath = path,
      _fixedDirectory = directory;

  final String? _fixedPath;
  final String? _fixedDirectory;
  final Map<String, String> _values = {};
  bool _loaded = false;

  Future<Directory?> _directory() async {
    final fixed = _fixedDirectory;
    if (fixed != null) return Directory(fixed);
    try {
      return await getApplicationSupportDirectory();
    } on Object {
      // No path provider (tests, unknown platform): keep values in memory.
      return null;
    }
  }

  Future<File?> _file() async {
    final fixed = _fixedPath;
    if (fixed != null) return File(fixed);
    final directory = await _directory();
    if (directory == null) return null;
    return File(p.join(directory.path, 'secrets.json'));
  }

  Future<void> _load(File file) async {
    if (_loaded) return;
    _loaded = true;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final value = entry.value;
          if (value is String) _values['${entry.key}'] = value;
        }
      }
    } on Object {
      // Missing or unreadable: start empty rather than failing the lookup.
    }
  }

  Future<void> _save(File file) async {
    final parent = file.parent;
    await parent.create(recursive: true);
    // Owner-only before the secret lands in it, so there is no moment where
    // a default-permission file holds a token.
    await _chmod(parent.path, '700');
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(_values), flush: true);
    await _chmod(temporary.path, '600');
    await temporary.rename(file.path);
  }

  static Future<void> _chmod(String path, String mode) async {
    try {
      await Process.run('chmod', [mode, path]);
    } on Object {
      // Best effort; the file is inside the app's own support directory.
    }
  }

  @override
  Future<String?> read(String key) async {
    final file = await _file();
    if (file == null) return _values[key];
    await _load(file);
    return _values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
    final file = await _file();
    if (file != null) await _save(file);
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
    final file = await _file();
    if (file != null) {
      await _load(file);
      await _save(file);
    }
  }
}

SecureStore? _shared;

/// Process-wide secret store: keychain on iOS, owner-only file on macOS, and
/// memory where neither exists.
SecureStore get secureStore => _shared ??= _platformDefault();

@visibleForTesting
set secureStoreForTesting(SecureStore? store) => _shared = store;

SecureStore _platformDefault() {
  if (Platform.isIOS) return KeychainSecureStore();
  if (Platform.isMacOS) return FileSecureStore();
  return MemorySecureStore();
}
