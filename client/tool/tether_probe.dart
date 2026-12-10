import 'dart:convert';
import 'dart:io';

import 'package:agent_shell_mvp/services/tether_client.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: dart run tool/tether_probe.dart <endpointId#code>');
    exit(2);
  }
  final client = TetherClient();
  client.statuses.listen((status) => print('status: $status'));
  client.errors.listen((error) => print('error: $error'));
  try {
    await client.start(
      pairingString: args.first,
      deviceName: 'tether-probe',
      identityPath: '/tmp/tether-probe-identity.key',
    );
    print('proxy: ${client.proxyUrl}');
    final http = HttpClient();
    final request = await http.getUrl(Uri.parse(client.proxyUrl!));
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    print('HTTP ${response.statusCode}: ${body.trim()}');
    http.close();
  } finally {
    await client.dispose();
  }
}
