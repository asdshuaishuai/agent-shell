import 'dart:io';

import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MemorySecureStore', () {
    test('keeps values for the life of the process', () async {
      final store = MemorySecureStore();
      expect(await store.read('k'), isNull);
      await store.write('k', 'v');
      expect(await store.read('k'), 'v');
      await store.delete('k');
      expect(await store.read('k'), isNull);
    });
  });

  group('FileSecureStore', () {
    test('keeps values in a file only their owner can read', () async {
      final dir = await Directory.systemTemp.createTemp('agent-shell-');
      addTearDown(() => dir.delete(recursive: true));
      final path = p.join(dir.path, 'support', 'secrets.json');
      final store = FileSecureStore(path: path);

      expect(await store.read('bridge-token:h:1'), isNull);
      await store.write('bridge-token:h:1', 'one');
      await store.write('bridge-token:h:2', 'two');

      // A new instance (a later launch) reads the same values back.
      final reopened = FileSecureStore(path: path);
      expect(await reopened.read('bridge-token:h:1'), 'one');
      expect(await reopened.read('bridge-token:h:2'), 'two');

      expect(File(path).existsSync(), isTrue);
      // Read and write for the owner: 0o600 for the file, 0o700 for its folder.
      expect(File(path).statSync().mode & 0x1ff, 0x180);
      expect(Directory(p.dirname(path)).statSync().mode & 0x1ff, 0x1c0);
      // The temporary file of the atomic write never lingers.
      expect(File('$path.tmp').existsSync(), isFalse);

      await reopened.delete('bridge-token:h:1');
      final afterDelete = FileSecureStore(path: path);
      expect(await afterDelete.read('bridge-token:h:1'), isNull);
      expect(await afterDelete.read('bridge-token:h:2'), 'two');
    });

    test('a missing or damaged file reads as empty', () async {
      final dir = await Directory.systemTemp.createTemp('agent-shell-');
      addTearDown(() => dir.delete(recursive: true));
      final path = p.join(dir.path, 'secrets.json');
      await File(path).writeAsString('{not json');
      expect(await FileSecureStore(path: path).read('k'), isNull);
    });

    test(
      'falls back to memory when no support directory is available',
      () async {
        final store = FileSecureStore();
        await store.write('k', 'v');
        expect(await store.read('k'), 'v');
      },
      skip: Platform.isMacOS || Platform.isLinux ? false : 'desktop only',
    );
  });
}
