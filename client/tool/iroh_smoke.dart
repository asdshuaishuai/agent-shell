import 'package:iroh_flutter/iroh_flutter.dart';

Future<void> main() async {
  await Iroh.init();
  final secret = SecretKey.generate();
  print(
    'iroh=${Iroh.irohVersion} abi=${Iroh.abiVersion} id=${secret.publicKey.toZ32()}',
  );
}
