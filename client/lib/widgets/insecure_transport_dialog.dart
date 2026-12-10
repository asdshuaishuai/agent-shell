import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../services/transport_security.dart';

/// Blocks a save until the user acknowledges remote plaintext transport.
///
/// Loopback, `wss://` and `https://` targets return immediately.
Future<bool> confirmPlaintextTransport(
  BuildContext context,
  String target,
) async {
  if (!TransportSecurity.isRemotePlaintext(target)) return true;
  final s = AppStrings.current;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      scrollable: true,
      icon: const Icon(Icons.lock_open_rounded),
      title: Text(s.t('security.plaintextTitle')),
      content: Text(
        s.t(
          'security.plaintextBody',
          args: {'target': TransportSecurity.redactUrl(target)},
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(s.t('common.cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(s.t('security.continue')),
        ),
      ],
    ),
  );
  return confirmed == true;
}
