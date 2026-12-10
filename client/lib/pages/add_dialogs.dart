import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../models/mini_app.dart';
import '../services/bridge_agents.dart';
import '../ui/adaptive_input.dart';
import '../ui/haptics.dart';
import '../widgets/insecure_transport_dialog.dart';

String _newId() => DateTime.now().microsecondsSinceEpoch.toString();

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
  name.dispose();
  url.dispose();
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
  name.dispose();
  pairing.dispose();
  return result;
}

Future<MiniApp?> showAddAcpDialog(BuildContext context) async {
  final s = AppStrings.current;
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController();
  final url = TextEditingController(text: 'wss://');

  Future<MiniApp?> build() async {
    if (formKey.currentState?.validate() != true) return null;
    if (!await confirmPlaintextTransport(context, url.text.trim())) {
      return null;
    }
    return MiniApp(
      id: _newId(),
      name: name.text.trim(),
      kind: MiniAppKind.acp,
      accentHex: '#7C3AED',
      acp: AcpSpec(
        transport: AcpTransportKind.websocket,
        target: url.text.trim(),
      ),
    );
  }

  final result = await showAdaptiveForm<MiniApp>(
    context: context,
    title: s.t('addAcp.title'),
    submitLabel: s.t('addWeb.add'),
    cancelLabel: s.t('common.cancel'),
    onSubmit: build,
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
            decoration: InputDecoration(
              labelText: s.t('addAcp.url'),
              hintText: s.t('addAcp.hint'),
            ),
            onFieldSubmitted: (_) => _submitFromKeyboard(routeContext, build),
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
        ],
      ),
    ),
  );
  name.dispose();
  url.dispose();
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
  name.dispose();
  url.dispose();
  return result;
}

Future<MiniApp?> showAddDshAcpDialog(BuildContext context) async {
  final s = AppStrings.current;
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController(text: 'dsh');
  final url = TextEditingController(text: 'ws://');

  Future<MiniApp?> build() async {
    if (formKey.currentState?.validate() != true) return null;
    if (!await confirmPlaintextTransport(context, url.text.trim())) {
      return null;
    }
    return MiniApp(
      id: _newId(),
      name: name.text.trim(),
      kind: MiniAppKind.acp,
      accentHex: '#0F766E',
      acp: AcpSpec(
        transport: AcpTransportKind.websocket,
        target: url.text.trim(),
      ),
    );
  }

  final result = await showAdaptiveForm<MiniApp>(
    context: context,
    title: s.t('addDsh.title'),
    submitLabel: s.t('addWeb.add'),
    cancelLabel: s.t('common.cancel'),
    onSubmit: build,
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
            decoration: InputDecoration(labelText: s.t('addDsh.url')),
            onFieldSubmitted: (_) => _submitFromKeyboard(routeContext, build),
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
        ],
      ),
    ),
  );
  name.dispose();
  url.dispose();
  return result;
}

Future<MiniApp?> showAddBridgeAgentDialog(
  BuildContext context,
  BridgeAgent agent,
) async {
  final s = AppStrings.current;
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController(text: agent.defaultName);
  final probe = await BridgeProbe.detect();
  if (!context.mounted) return null;
  final url = TextEditingController(
    text: probe != null && probe.has(agent) ? probe.urlFor(agent) : 'ws://',
  );

  Future<MiniApp?> build() async {
    if (formKey.currentState?.validate() != true) return null;
    if (!await confirmPlaintextTransport(context, url.text.trim())) {
      return null;
    }
    return MiniApp(
      id: _newId(),
      name: name.text.trim(),
      kind: MiniAppKind.acp,
      accentHex: agent.accentHex,
      acp: AcpSpec(transport: agent.transport, target: url.text.trim()),
    );
  }

  final result = await showAdaptiveForm<MiniApp>(
    context: context,
    title: s.t(agent.titleKey),
    submitLabel: s.t('addWeb.add'),
    cancelLabel: s.t('common.cancel'),
    onSubmit: build,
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
            decoration: InputDecoration(
              labelText: s.t(agent.urlKey),
              hintText: s.t(agent.hintKey),
            ),
            onFieldSubmitted: (_) => _submitFromKeyboard(routeContext, build),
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
        ],
      ),
    ),
  );
  name.dispose();
  url.dispose();
  return result;
}
