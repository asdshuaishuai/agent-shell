import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_strings.dart';
import '../models/mini_app.dart';
import '../services/icon_resolver.dart';
import '../services/mini_app_store.dart';
import '../services/tether_client.dart';
import '../services/transport_security.dart';
import '../ui/app_widgets.dart';
import '../ui/haptics.dart';

class WebMiniAppPage extends StatefulWidget {
  const WebMiniAppPage({
    super.key,
    required this.app,
    required this.store,
    this.onClose,
  });

  final MiniApp app;
  final MiniAppStore store;

  /// When the page is kept alive in a host stack there is no route to pop.
  final VoidCallback? onClose;

  @override
  State<WebMiniAppPage> createState() => _WebMiniAppPageState();
}

/// The `scheme://host[:port]` that identifies the site serving [url].
String? _originOf(String? url) {
  if (url == null) return null;
  final uri = Uri.tryParse(url.trim());
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  return uri.origin;
}

/// Whether [url] is served by the mini app's own site, [home].
///
/// A page from another site that the user browsed to inside the mini app
/// does not speak for it: its address is neither restored on the next open
/// nor accepted from the injected script.
@visibleForTesting
bool isSameOrigin(String? url, String? home) {
  final origin = _originOf(url);
  return origin != null && origin == _originOf(home);
}

/// Where the mini app opens: where the user left it on its own site, or else
/// its entry address.
@visibleForTesting
String? initialWebAddress(WebSpec web) {
  final last = web.lastUrl;
  return last != null && isSameOrigin(last, web.url) ? last : web.url;
}

/// Origin rule for the webview's injected scripts: the mini app's own origin,
/// and nothing that merely contains or resembles it.
///
/// The webview writes each rule into a JavaScript string literal, where one
/// backslash disappears, so escapes are doubled here.
@visibleForTesting
String originRule(String url) {
  final origin = _originOf(url);
  // A pattern no origin matches.
  if (origin == null) return r'^$';
  final escaped = RegExp.escape(origin).replaceAll(r'\', r'\\');
  return '^$escaped\$';
}

class _WebMiniAppPageState extends State<WebMiniAppPage> {
  InAppWebViewController? _controller;
  TetherClient? _tether;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  String? _url;
  String? _title;
  String? _error;
  String? _approval;
  String? _pageError;
  TetherStatus? _tetherStatus;
  bool _loading = true;
  bool _firstLoad = true;
  bool _canGoBackWeb = false;
  bool _iconTried = false;
  int _progress = 0;
  int _tetherGeneration = 0;
  String? _currentUrl;

  @override
  void initState() {
    super.initState();
    final web = widget.app.web;
    if (web == null) {
      _error = AppStrings.current.t('web.missingWeb');
      _loading = false;
      return;
    }
    if (web.transport == WebTransportKind.tether) {
      unawaited(_startTether(web));
    } else {
      final candidate = initialWebAddress(web);
      final uri = candidate == null ? null : Uri.tryParse(candidate);
      if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
        _url = candidate;
        _currentUrl = candidate;
      } else {
        _error = AppStrings.current.t('web.missingUrl');
      }
      _loading = false;
    }
  }

  Future<void> _startTether(WebSpec web) async {
    final generation = ++_tetherGeneration;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    final previous = _tether;
    _tether = null;
    await previous?.dispose();

    if (!mounted || generation != _tetherGeneration) return;
    final pairing = web.pairing;
    if (pairing == null || pairing.isEmpty) {
      setState(() {
        _error = AppStrings.current.t('web.missingTether');
        _loading = false;
      });
      return;
    }
    final client = TetherClient();
    setState(() {
      _tether = client;
      _loading = true;
      _error = null;
    });
    _subscriptions.add(
      client.statuses.listen((status) {
        if (!mounted) return;
        setState(() => _tetherStatus = status);
      }),
    );
    _subscriptions.add(
      client.errors.listen((error) {
        if (!mounted) return;
        setState(() => _error = error);
      }),
    );
    _subscriptions.add(
      client.approvals.listen((approval) {
        if (!mounted) return;
        setState(
          () => _approval = approval.reason.isEmpty
              ? approval.toolName
              : '${approval.toolName} · ${approval.reason}',
        );
      }),
    );

    try {
      final support = await getApplicationSupportDirectory();
      if (!mounted || generation != _tetherGeneration) {
        await client.dispose();
        return;
      }
      await client.start(
        pairingString: pairing,
        deviceName: Platform.isMacOS ? 'Mac Agent Shell' : 'Agent Shell',
        identityPath: p.join(support.path, 'tether_identity.key'),
      );
      if (!mounted || generation != _tetherGeneration) {
        await client.dispose();
        return;
      }
      final parsed = TetherPairing.parse(pairing);
      if (parsed.code != null) {
        // The host whitelisted this device during pairing. Drop the one-time
        // code so later opens send Hello instead of an expired Pair.
        await widget.store.updateWeb(
          widget.app,
          WebSpec(
            transport: WebTransportKind.tether,
            pairing: parsed.endpointId,
            lastUrl: web.lastUrl,
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _url = client.proxyUrl;
        _currentUrl = client.proxyUrl;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted || generation != _tetherGeneration) {
        await client.dispose();
        return;
      }
      setState(() {
        _error = TransportSecurity.redactText(error.toString());
        _loading = false;
      });
    }
  }

  /// The app bar back button leaves the mini app. Browsing history has its own
  /// entry (and the native iOS swipe gesture).
  void _goBack() {
    unawaited(Haptics.tap());
    final close = widget.onClose;
    if (close != null) {
      close();
      return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _goBackInWeb() async {
    final controller = _controller;
    if (controller == null || !await controller.canGoBack()) return;
    unawaited(Haptics.tap());
    await controller.goBack();
    await _refreshWebHistory();
  }

  Future<void> _refreshWebHistory() async {
    final can = await _controller?.canGoBack() ?? false;
    if (!mounted || can == _canGoBackWeb) return;
    setState(() => _canGoBackWeb = can);
  }

  Future<void> _reload() async {
    if (_url == null) {
      final web = widget.app.web;
      if (web != null && web.transport == WebTransportKind.tether) {
        await _tether?.dispose();
        _tether = null;
        await _startTether(web);
      }
      return;
    }
    await _controller?.reload();
  }

  Future<void> _resolveIcon(Uri pageUri) async {
    final iconFile = await IconResolver.resolveForApp(
      widget.app,
      pageUri: pageUri,
    );
    if (iconFile == null) return;
    await widget.store.updateIcon(widget.app.id, iconFile);
  }

  void _saveVisitedUrl(String url) {
    if (!mounted) return;
    final web = widget.app.web;
    if (web == null || web.transport == WebTransportKind.tether) return;
    if (url == 'about:blank' || !_isHttpUrl(url)) return;
    // Only the app's own site decides where the app opens next time.
    if (!isSameOrigin(url, web.url)) return;
    // Never persist a URL that carries credentials or access tokens.
    if (TransportSecurity.hasSecretQuery(url)) return;
    unawaited(widget.store.saveLastUrl(widget.app, url));
  }

  Future<bool> _confirmExternal(Uri uri) async {
    if (!mounted) return false;
    final s = AppStrings.current;
    final opened = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(s.t('web.externalTitle')),
        content: Text(
          s.t(
            'web.externalBody',
            args: {'target': TransportSecurity.redactUrl(uri.toString())},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(s.t('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(s.t('web.openExternal')),
          ),
        ],
      ),
    );
    return opened == true;
  }

  void _onShellMessage(List<dynamic> args) {
    if (args.isEmpty) return;
    final raw = args.first;
    if (raw is! Map) return;
    final title = raw['title'];
    final url = raw['url'];
    if (!mounted) return;
    final nextTitle = title is String && title.isNotEmpty && title != _title
        ? title
        : null;
    final nextUrl =
        url is String &&
            _isHttpUrl(url) &&
            isSameOrigin(url, _url) &&
            url != _currentUrl
        ? url
        : null;
    if (nextTitle != null || nextUrl != null) {
      setState(() {
        if (nextTitle != null) _title = nextTitle;
        if (nextUrl != null) _currentUrl = nextUrl;
      });
    }
    if (nextUrl != null) _saveVisitedUrl(nextUrl);
  }

  static bool _isHttpUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
  }

  @override
  void dispose() {
    _tetherGeneration++;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    unawaited(_tether?.dispose() ?? Future<void>.value());
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final web = widget.app.web;
    final iconPath = IconResolver.pathFor(widget.app.iconFile);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: (66 * MediaQuery.textScalerOf(context).scale(1.0)).clamp(
          66.0,
          132.0,
        ),
        leadingWidth: 52,
        leading: Padding(
          padding: const EdgeInsets.only(left: 8),
          child: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
            onPressed: _goBack,
          ),
        ),
        title: Row(
          children: [
            if (iconPath != null) ...[
              AppAvatar(
                name: widget.app.name,
                accent: widget.app.accentHex,
                size: 30,
                iconPath: iconPath,
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _title ?? widget.app.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    web?.transport == WebTransportKind.tether
                        ? AppStrings.current.t('web.tetherRemote')
                        : _displayHost(_currentUrl ?? _url ?? web?.url ?? ''),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurface
                          .withValues(alpha: 0.45),
                      letterSpacing: 0.2,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: AppStrings.current.t('web.reload'),
            icon: const Icon(Icons.refresh_rounded, size: 20),
            onPressed: _reload,
          ),
          if (web?.transport == WebTransportKind.direct || _canGoBackWeb)
            PopupMenuButton<String>(
              tooltip: AppStrings.current.t('web.more'),
              icon: const Icon(Icons.more_horiz_rounded),
              onSelected: (value) async {
                final url = _currentUrl ?? _url;
                switch (value) {
                  case 'history':
                    await _goBackInWeb();
                  case 'external':
                    if (url == null) return;
                    await launchUrl(
                      Uri.parse(url),
                      mode: LaunchMode.externalApplication,
                    );
                  case 'copy':
                    if (url == null) return;
                    await Clipboard.setData(ClipboardData(text: url));
                    unawaited(Haptics.success());
                    if (!mounted) return;
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(
                        content: Text(AppStrings.current.t('web.linkCopied')),
                      ),
                    );
                }
              },
              itemBuilder: (context) => [
                if (_canGoBackWeb)
                  PopupMenuItem(
                    value: 'history',
                    child: Row(
                      children: [
                        const Icon(Icons.arrow_back_rounded, size: 18),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            AppStrings.current.t('web.historyBack'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (web?.transport == WebTransportKind.direct) ...[
                  PopupMenuItem(
                    value: 'copy',
                    child: Text(AppStrings.current.t('web.copyLink')),
                  ),
                  PopupMenuItem(
                    value: 'external',
                    child: Text(AppStrings.current.t('web.openInBrowser')),
                  ),
                ],
              ],
            ),
          const SizedBox(width: 4),
        ],
        bottom: _progress > 0 && _progress < 100
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(
                  value: _progress / 100,
                  minHeight: 2,
                ),
              )
            : _tetherStatus == TetherStatus.connecting
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (_approval != null)
              MaterialBanner(
                content: Text(
                  AppStrings.current.t(
                    'web.approval',
                    args: {'detail': _approval},
                  ),
                ),
                leading: const Icon(Icons.notifications_active_outlined),
                actions: [
                  TextButton(
                    onPressed: () => setState(() => _approval = null),
                    child: Text(AppStrings.current.t('web.approvalKnow')),
                  ),
                ],
              ),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  static String _displayHost(String value) {
    final uri = Uri.tryParse(value);
    return uri?.host.isNotEmpty == true ? uri!.host : value;
  }

  Widget _buildBody() {
    if (_error != null && _url == null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.link_off, size: 48),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              if (widget.app.web?.transport == WebTransportKind.tether)
                FilledButton(
                  onPressed: () {
                    final web = widget.app.web;
                    if (web == null) return;
                    setState(() {
                      _error = null;
                      _loading = true;
                    });
                    unawaited(_startTether(web));
                  },
                  child: Text(AppStrings.current.t('web.retry')),
                ),
            ],
          ),
        ),
      );
    }
    if (_url == null || _loading) {
      return _loadingView();
    }

    final webView = InAppWebView(
      key: ValueKey(_url),
      initialUrlRequest: URLRequest(url: WebUri(_url!)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        cacheEnabled: true,
        // Keep one mini app's cookies out of the next one. Tether auth is
        // injected by the local proxy on every response, so it does not need
        // the global cookie jar.
        sharedCookiesEnabled: false,
        useShouldOverrideUrlLoading: true,
        allowFileAccess: false,
        allowFileAccessFromFileURLs: false,
        allowUniversalAccessFromFileURLs: false,
        javaScriptCanOpenWindowsAutomatically: false,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
        supportZoom: false,
        allowsBackForwardNavigationGestures: true,
        isInspectable: kDebugMode,
        mediaPlaybackRequiresUserGesture: false,
        useOnDownloadStart: true,
      ),
      initialUserScripts: UnmodifiableListView([
        // Both scripts are for the app's own pages only.
        for (final source in [_mobileCss, _bridgeJs])
          UserScript(
            source: source,
            injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
            allowedOriginRules: {originRule(_url!)},
          ),
      ]),
      onWebViewCreated: (controller) {
        _controller = controller;
        controller.addJavaScriptHandler(
          handlerName: 'shell',
          callback: _onShellMessage,
        );
      },
      onLoadStart: (controller, url) {
        if (mounted) {
          setState(() {
            _pageError = null;
            _progress = 0;
          });
        }
      },
      onLoadStop: (controller, url) async {
        if (!mounted) return;
        final title = await controller.getTitle();
        if (mounted) {
          setState(() {
            _firstLoad = false;
            _progress = 100;
            if (title != null && title.isNotEmpty) _title = title;
          });
        }
        if (!mounted) return;
        if (url != null) _saveVisitedUrl(url.toString());
        await _refreshWebHistory();
        if (!mounted) return;
        if (!_iconTried && widget.app.iconFile == null && url != null) {
          _iconTried = true;
          unawaited(_resolveIcon(Uri.parse(url.toString())));
        }
      },
      onProgressChanged: (controller, progress) {
        // The WebView reports roughly every percent; bucket it so a normal
        // page load does not trigger ~100 rebuilds.
        final bucket = (progress ~/ 10) * 10;
        if (!mounted || bucket == _progress) return;
        setState(() => _progress = bucket);
      },
      onUpdateVisitedHistory: (controller, url, isReload) {
        if (!mounted) return;
        if (url != null) _saveVisitedUrl(url.toString());
        unawaited(_refreshWebHistory());
      },
      onReceivedError: (controller, request, error) {
        if (request.isForMainFrame != true || !mounted) return;
        setState(() {
          _firstLoad = false;
          _pageError = error.description;
        });
      },
      onReceivedHttpError: (controller, request, response) {
        final status = response.statusCode ?? 0;
        if (request.isForMainFrame != true || status < 400 || !mounted) return;
        setState(() {
          _firstLoad = false;
          _pageError = 'HTTP $status';
        });
      },
      onReceivedServerTrustAuthRequest: (controller, challenge) async {
        // A null sslError means the chain is valid; let the platform use its
        // default handling. Never let a WebView page bypass a broken chain.
        final error = challenge.protectionSpace.sslError;
        if (error == null) return null;
        return ServerTrustAuthResponse(
          action: ServerTrustAuthResponseAction.CANCEL,
        );
      },
      shouldOverrideUrlLoading: (controller, action) async {
        final uri = action.request.url;
        if (uri == null) return NavigationActionPolicy.CANCEL;
        if (uri.scheme == 'http' || uri.scheme == 'https') {
          return NavigationActionPolicy.ALLOW;
        }
        // Never hand an arbitrary custom scheme to the OS. Only the usual
        // contact links are forwarded, and only after confirmation.
        if (const {'mailto', 'tel', 'sms'}.contains(uri.scheme)) {
          if (await _confirmExternal(uri)) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
          }
        } else if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                AppStrings.current.t(
                  'web.blockedScheme',
                  args: {'scheme': uri.scheme},
                ),
              ),
            ),
          );
        }
        return NavigationActionPolicy.CANCEL;
      },
      onDownloadStarting: (controller, request) {
        if (!mounted) return null;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppStrings.current.t('web.download', args: {'url': request.url}),
            ),
          ),
        );
        return null;
      },
    );

    return Stack(
      children: [
        Positioned.fill(child: webView),
        if (_firstLoad && _pageError == null)
          Positioned.fill(child: _loadingView()),
        if (_pageError != null)
          Positioned.fill(child: _pageErrorOverlay(_pageError!)),
      ],
    );
  }

  /// Branded first paint: the site loads behind this, so the shell never
  /// flashes an unstyled white page.
  Widget _loadingView() {
    final theme = Theme.of(context);
    final iconPath = IconResolver.pathFor(widget.app.iconFile);
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (iconPath != null)
              AppAvatar(
                name: widget.app.name,
                accent: widget.app.accentHex,
                size: 56,
                iconPath: iconPath,
              )
            else
              const ShellMark(size: 52),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                widget.app.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: 132,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: const LinearProgressIndicator(minHeight: 4),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              _tetherStatus == TetherStatus.connecting
                  ? AppStrings.current.t('web.connectingTether')
                  : AppStrings.current.t('web.preparing'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pageErrorOverlay(String message) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.surface.withValues(alpha: 0.94),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: SurfaceCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.cloud_off_rounded,
                    size: 38,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    AppStrings.current.t('web.loadFailed'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      OutlinedButton(
                        onPressed: _goBack,
                        child: Text(AppStrings.current.t('common.back')),
                      ),
                      FilledButton(
                        onPressed: _retryPage,
                        child: Text(AppStrings.current.t('web.retry')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _retryPage() {
    setState(() {
      _pageError = null;
      _firstLoad = true;
    });
    final controller = _controller;
    if (controller != null) unawaited(controller.reload());
  }
}

const _mobileCss = r'''
html, body { -webkit-text-size-adjust: 100%; }
''';

const _bridgeJs = r'''
(function () {
  // Only supply a viewport when the page has none: pages that ship their own
  // mobile layout must keep it untouched.
  try {
    if (!document.querySelector('meta[name="viewport"]')) {
      var viewport = document.createElement('meta');
      viewport.name = 'viewport';
      viewport.content =
        'width=device-width, initial-scale=1, viewport-fit=cover';
      (document.head || document.documentElement).appendChild(viewport);
    }
  } catch (e) {}
  function post(type, data) {
    try {
      if (window.flutter_inappwebview) {
        window.flutter_inappwebview.callHandler(
          'shell', Object.assign({ type: type }, data || {})
        );
      }
    } catch (e) {}
  }
  function send() {
    post('state', { title: document.title, url: location.href });
  }
  var sendTimer = null;
  function scheduleSend() {
    if (sendTimer) clearTimeout(sendTimer);
    sendTimer = setTimeout(send, 180);
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', send);
  } else {
    send();
  }
  try {
    new MutationObserver(scheduleSend).observe(document.documentElement, {
      subtree: true, childList: true
    });
  } catch (e) {}
})();
''';
