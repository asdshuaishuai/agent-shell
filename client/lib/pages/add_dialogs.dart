import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../models/mini_app.dart';
import '../services/bridge_agents.dart';
import '../services/bridge_credentials.dart';
import '../ui/adaptive_input.dart';
import '../ui/haptics.dart';
import '../widgets/insecure_transport_dialog.dart';

String _newId() => DateTime.now().microsecondsSinceEpoch.toString();

/// Stores the token typed next to a bridge address.
///
/// A pasted address that still carries `?token=` hands its token over too, so
/// the saved app never contains one. Returns the address without the token.
/// When the secure store cannot be written the address is returned as it is:
/// the connection still needs the token, and the store gets another try the
/// next time the app is saved.
Future<String> _storeBridgeToken(
  BuildContext context,
  String address,
  String? typed,
) async {
  final uri = Uri.tryParse(address.trim());
  if (uri == null || uri.host.isEmpty) return address;
  final value = (typed ?? '').trim();
  // A `token` in the address only belongs to us when the address is one of
  // our bridges; another server may read it from its query string.
  final fromAddress = BridgeAgent.isBridgeTarget(address)
      ? uri.queryParameters['token']
      : null;
  final token = value.isNotEmpty ? value : fromAddress;
  if (token == null || token.isEmpty) return address;
  try {
    await BridgeCredentials.instance.save(uri, token);
  } on Object {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStrings.current.t('bridge.tokenSaveFailed'))),
      );
    }
    return address;
  }
  return BridgeCredentials.withoutTokenQuery(address);
}

/// Asks for the token of the bridge at [target]. Returns null when cancelled
/// or left empty; the caller stores the result.
Future<String?> showBridgeTokenDialog(
  BuildContext context, {
  required String target,
}) async {
  final s = AppStrings.current;
  final uri = Uri.tryParse(target.trim());
  final existing = uri == null
      ? null
      : await BridgeCredentials.instance.tokenFor(uri, bridge: true);
  if (!context.mounted) return null;
  final token = TextEditingController(text: existing ?? '');
  final result = await showAdaptiveForm<String>(
    context: context,
    title: s.t('bridge.updateTokenTitle'),
    submitLabel: s.t('common.save'),
    cancelLabel: s.t('common.cancel'),
    controllers: [token],
    onSubmit: () {
      final value = token.text.trim();
      return value.isEmpty ? null : value;
    },
    formBuilder: (routeContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (uri != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              uri.authority,
              style: Theme.of(routeContext).textTheme.bodySmall,
            ),
          ),
        BridgeTokenField(
          controller: token,
          autofocus: true,
          hint: s.t('bridge.updateTokenHint'),
          onFieldSubmitted: (_) {
            final value = token.text.trim();
            if (value.isNotEmpty) Navigator.of(routeContext).pop(value);
          },
        ),
      ],
    ),
  );
  return result;
}

/// Password-style field for a bridge token.
class BridgeTokenField extends StatefulWidget {
  const BridgeTokenField({
    super.key,
    required this.controller,
    this.hint,
    this.onFieldSubmitted,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String? hint;
  final ValueChanged<String>? onFieldSubmitted;
  final bool autofocus;

  @override
  State<BridgeTokenField> createState() => _BridgeTokenFieldState();
}

class _BridgeTokenFieldState extends State<BridgeTokenField> {
  bool _obscured = true;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.current;
    return TextFormField(
      controller: widget.controller,
      autofocus: widget.autofocus,
      obscureText: _obscured,
      enableSuggestions: false,
      autocorrect: false,
      textInputAction: TextInputAction.done,
      onFieldSubmitted: widget.onFieldSubmitted,
      decoration: InputDecoration(
        labelText: s.t('bridge.tokenLabel'),
        helperText: widget.hint ?? s.t('bridge.tokenHint'),
        helperMaxLines: 4,
        suffixIcon: IconButton(
          tooltip: _obscured
              ? s.t('bridge.tokenShow')
              : s.t('bridge.tokenHide'),
          onPressed: () => setState(() => _obscured = !_obscured),
          icon: Icon(
            _obscured
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
            size: 20,
          ),
        ),
      ),
    );
  }
}

/// Pressing "done" on the software keyboard submits the same way the primary
/// button does, so the last field never dead-ends on a hidden button.
Future<void> _submitFromKeyboard(
  BuildContext context,
  FutureOr<MiniApp?> Function() build,
) async {
  final app = await build();
  if (app == null || !context.mounted) return;
  unawaited(Haptics.success());
  Navigator.of(context).pop(app);
}

Future<MiniApp?> showAddWebDialog(
  BuildContext context, {
  VoidCallback? onScan,
}) async {
  final s = AppStrings.current;
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController();
  final url = TextEditingController(text: 'https://');

  Future<MiniApp?> build() async {
    if (formKey.currentState?.validate() != true) return null;
    if (!await confirmPlaintextTransport(context, url.text.trim())) {
      return null;
    }
    return MiniApp(
      id: _newId(),
      name: name.text.trim(),
      kind: MiniAppKind.web,
      accentHex: '#4F46E5',
      web: WebSpec(transport: WebTransportKind.direct, url: url.text.trim()),
    );
  }

  final result = await showAdaptiveForm<MiniApp>(
    context: context,
    title: s.t('addWeb.title'),
    submitLabel: s.t('addWeb.add'),
    cancelLabel: s.t('common.cancel'),
    onSubmit: build,
    controllers: [name, url],
    formBuilder: (routeContext) => Form(
      key: formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: name,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: s.t('addWeb.name')),
            validator: (value) => (value == null || value.trim().isEmpty)
                ? s.t('addWeb.nameRequired')
                : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: url,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            autocorrect: false,
            decoration: InputDecoration(labelText: s.t('addWeb.url')),
            onFieldSubmitted: (_) => _submitFromKeyboard(routeContext, build),
            validator: (value) {
              final uri = Uri.tryParse(value?.trim() ?? '');
              if (uri == null ||
                  !uri.hasScheme ||
                  (uri.scheme != 'http' && uri.scheme != 'https') ||
                  uri.host.isEmpty) {
                return s.t('addWeb.urlInvalid');
              }
              return null;
            },
          ),
          if (onScan != null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () {
                  Navigator.of(routeContext).pop();
                  onScan();
                },
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                label: Text(s.t('home.scanAdd')),
              ),
            ),
          ],
        ],
      ),
    ),
  );
  return result;
}

Future<MiniApp?> showAddTetherDialog(BuildContext context) async {
  final s = AppStrings.current;
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController(text: 'dsh');
  final pairing = TextEditingController();

  MiniApp? build() {
    if (formKey.currentState?.validate() != true) return null;
    return MiniApp(
      id: _newId(),
      name: name.text.trim(),
      kind: MiniAppKind.web,
      accentHex: '#0E7490',
      web: WebSpec(
        transport: WebTransportKind.tether,
        pairing: pairing.text.trim(),
      ),
    );
  }

  final result = await showAdaptiveForm<MiniApp>(
    context: context,
    title: s.t('addTether.title'),
    submitLabel: s.t('addTether.connect'),
    cancelLabel: s.t('common.cancel'),
    onSubmit: build,
    controllers: [name, pairing],
    formBuilder: (routeContext) => Form(
      key: formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextFormField(
            controller: name,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: s.t('addWeb.name')),
            validator: (value) => (value == null || value.trim().isEmpty)
                ? s.t('addWeb.nameRequired')
                : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: pairing,
            minLines: 1,
            maxLines: 3,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: s.t('addTether.pairing'),
              hintText: 'endpointId#123456',
            ),
            validator: (value) => (value == null || value.trim().isEmpty)
                ? s.t('addTether.required')
                : null,
          ),
          const SizedBox(height: 12),
          Text(
            s.t('addTether.dshHint'),
            style: Theme.of(routeContext).textTheme.bodySmall,
          ),
        ],
      ),
    ),
  );
  return result;
}

Future<MiniApp?> showAddAcpDialog(BuildContext context) async {
  final s = AppStrings.current;
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController();
  final url = TextEditingController(text: 'wss://');
  final token = TextEditingController();

  Future<MiniApp?> build() async {
    if (formKey.currentState?.validate() != true) return null;
    final address = url.text.trim();
    if (!await confirmPlaintextTransport(context, address)) {
      return null;
    }
    if (!context.mounted) return null;
    final target = await _storeBridgeToken(context, address, token.text);
    if (!context.mounted) return null;
    return MiniApp(
      id: _newId(),
      name: name.text.trim(),
      kind: MiniAppKind.acp,
      accentHex: '#7C3AED',
      acp: AcpSpec(transport: AcpTransportKind.websocket, target: target),
    );
  }

  final result = await showAdaptiveForm<MiniApp>(
    context: context,
    title: s.t('addAcp.title'),
    submitLabel: s.t('addWeb.add'),
    cancelLabel: s.t('common.cancel'),
    onSubmit: build,
    controllers: [name, url, token],
    formBuilder: (routeContext) => Form(
      key: formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: name,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: s.t('addWeb.name')),
            validator: (value) => (value == null || value.trim().isEmpty)
                ? s.t('addWeb.nameRequired')
                : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: url,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: s.t('addAcp.url'),
              hintText: s.t('addAcp.hint'),
            ),
            validator: (value) {
              final uri = Uri.tryParse(value?.trim() ?? '');
              if (uri == null ||
                  (uri.scheme != 'ws' && uri.scheme != 'wss') ||
                  uri.host.isEmpty) {
                return s.t('addAcp.invalid');
              }
              return null;
            },
          ),
          const SizedBox(height: 12),
          BridgeTokenField(
            controller: token,
            onFieldSubmitted: (_) => _submitFromKeyboard(routeContext, build),
          ),
        ],
      ),
    ),
  );
  return result;
}

Future<MiniApp?> showAddZCodeDialog(BuildContext context) async {
  final s = AppStrings.current;
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController(text: 'ZCode');
  final url = TextEditingController(text: 'https://zcode.z.ai/');

  Future<MiniApp?> build() async {
    if (formKey.currentState?.validate() != true) return null;
    if (!await confirmPlaintextTransport(context, url.text.trim())) {
      return null;
    }
    return MiniApp(
      id: _newId(),
      name: name.text.trim(),
      kind: MiniAppKind.web,
      accentHex: '#52525B',
      web: WebSpec(transport: WebTransportKind.direct, url: url.text.trim()),
    );
  }

  final result = await showAdaptiveForm<MiniApp>(
    context: context,
    title: s.t('addZcode.title'),
    submitLabel: s.t('addWeb.add'),
    cancelLabel: s.t('common.cancel'),
    onSubmit: build,
    controllers: [name, url],
    formBuilder: (routeContext) => Form(
      key: formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: name,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: s.t('addWeb.name')),
            validator: (value) => (value == null || value.trim().isEmpty)
                ? s.t('addWeb.nameRequired')
                : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: url,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            autocorrect: false,
            decoration: InputDecoration(labelText: s.t('addZcode.url')),
            onFieldSubmitted: (_) => _submitFromKeyboard(routeContext, build),
            validator: (value) {
              final uri = Uri.tryParse(value?.trim() ?? '');
              if (uri == null ||
                  (uri.scheme != 'http' && uri.scheme != 'https') ||
                  uri.host.isEmpty) {
                return s.t('addZcode.invalid');
              }
              return null;
            },
          ),
        ],
      ),
    ),
  );
  return result;
}

Future<MiniApp?> showAddDshAcpDialog(BuildContext context) async {
  final s = AppStrings.current;
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController(text: 'dsh');
  final url = TextEditingController(text: 'ws://');
  final token = TextEditingController();

  Future<MiniApp?> build() async {
    if (formKey.currentState?.validate() != true) return null;
    final address = url.text.trim();
    if (!await confirmPlaintextTransport(context, address)) {
      return null;
    }
    if (!context.mounted) return null;
    final target = await _storeBridgeToken(context, address, token.text);
    if (!context.mounted) return null;
    return MiniApp(
      id: _newId(),
      name: name.text.trim(),
      kind: MiniAppKind.acp,
      accentHex: '#0F766E',
      acp: AcpSpec(transport: AcpTransportKind.websocket, target: target),
    );
  }

  final result = await showAdaptiveForm<MiniApp>(
    context: context,
    title: s.t('addDsh.title'),
    submitLabel: s.t('addWeb.add'),
    cancelLabel: s.t('common.cancel'),
    onSubmit: build,
    controllers: [name, url, token],
    formBuilder: (routeContext) => Form(
      key: formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: name,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: s.t('addWeb.name')),
            validator: (value) => (value == null || value.trim().isEmpty)
                ? s.t('addWeb.nameRequired')
                : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: url,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            decoration: InputDecoration(labelText: s.t('addDsh.url')),
            validator: (value) {
              final uri = Uri.tryParse(value?.trim() ?? '');
              if (uri == null ||
                  (uri.scheme != 'ws' && uri.scheme != 'wss') ||
                  uri.host.isEmpty) {
                return s.t('addDsh.invalid');
              }
              return null;
            },
          ),
          const SizedBox(height: 12),
          BridgeTokenField(
            controller: token,
            onFieldSubmitted: (_) => _submitFromKeyboard(routeContext, build),
          ),
        ],
      ),
    ),
  );
  return result;
}

Future<MiniApp?> showAddBridgeAgentDialog(
  BuildContext context,
  BridgeAgent agent,
) async {
  final s = AppStrings.current;
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController(text: agent.defaultName);
  final token = TextEditingController();
  final probe = await BridgeProbe.detect();
  if (!context.mounted) return null;
  final url = TextEditingController(
    text: probe != null && probe.has(agent) ? probe.urlFor(agent) : 'ws://',
  );

  Future<MiniApp?> build() async {
    if (formKey.currentState?.validate() != true) return null;
    final address = url.text.trim();
    if (!await confirmPlaintextTransport(context, address)) {
      return null;
    }
    if (!context.mounted) return null;
    final target = await _storeBridgeToken(context, address, token.text);
    if (!context.mounted) return null;
    return MiniApp(
      id: _newId(),
      name: name.text.trim(),
      kind: MiniAppKind.acp,
      accentHex: agent.accentHex,
      acp: AcpSpec(transport: agent.transport, target: target),
    );
  }

  final result = await showAdaptiveForm<MiniApp>(
    context: context,
    title: s.t(agent.titleKey),
    submitLabel: s.t('addWeb.add'),
    cancelLabel: s.t('common.cancel'),
    onSubmit: build,
    controllers: [name, url, token],
    formBuilder: (routeContext) => Form(
      key: formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: name,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: s.t('addWeb.name')),
            validator: (value) => (value == null || value.trim().isEmpty)
                ? s.t('addWeb.nameRequired')
                : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: url,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: s.t(agent.urlKey),
              hintText: s.t(agent.hintKey),
            ),
            validator: (value) {
              final uri = Uri.tryParse(value?.trim() ?? '');
              if (uri == null ||
                  (uri.scheme != 'ws' && uri.scheme != 'wss') ||
                  uri.host.isEmpty) {
                return s.t(agent.invalidKey);
              }
              return null;
            },
          ),
          const SizedBox(height: 12),
          BridgeTokenField(
            controller: token,
            onFieldSubmitted: (_) => _submitFromKeyboard(routeContext, build),
          ),
        ],
      ),
    ),
  );
  return result;
}
