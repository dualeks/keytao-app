import 'dart:async';

import 'package:flutter/foundation.dart' show Factory, ValueListenable;
import 'package:flutter/gestures.dart'
    show
        GestureBinding,
        LongPressGestureRecognizer,
        PointerDeviceKind,
        PointerScrollEvent,
        TapGestureRecognizer,
        VerticalDragGestureRecognizer;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:webview_core/webview_core.dart';

import '../app/controller.dart';
import '../app/operation_timing.dart';
import '../app/options.dart';
import '../rust/api/core.dart' as core;
import '../rust/api/timing.dart' show AppOperationName, AppOperationSpan;
import 'remix_icons.dart';
import 'widgets.dart';

const _sessionPath = '/api/auth/app-webview-session';
const _sessionHeader = 'X-KeyTao-App-Session';

class WebsitePage extends StatefulWidget {
  const WebsitePage({
    super.key,
    required this.controller,
    required this.active,
    required this.title,
    this.account,
    this.mobileToolbarVisible = true,
    this.mobileToolbarFraction,
    this.onScrollOffset,
  });

  final AppController controller;
  final bool active;
  final Widget title;
  final Widget? account;
  final bool mobileToolbarVisible;
  final ValueListenable<double>? mobileToolbarFraction;
  final ValueChanged<double>? onScrollOffset;

  @override
  State<WebsitePage> createState() => _WebsitePageState();
}

class _WebsitePageState extends State<WebsitePage> {
  Timer? _idleTimer;

  @override
  void didUpdateWidget(covariant WebsitePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active) {
      _idleTimer?.cancel();
      _idleTimer = null;
    } else if (oldWidget.active) {
      _idleTimer = Timer(
        const Duration(minutes: 5),
        () => setState(() => _idleTimer = null),
      );
    }
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active && _idleTimer == null) {
      return const Center(child: Text('网站'));
    }
    final controller = widget.controller;
    final origin = controller.websiteOrigin;
    final account = controller.accountUser;
    return _WebsiteBrowser(
      key: ValueKey((origin, account?.id)),
      controller: controller,
      origin: origin,
      active: widget.active,
      navigationRevision: controller.websiteNavigationRevision,
      title: widget.title,
      account: widget.account,
      mobileToolbarVisible: widget.mobileToolbarVisible,
      mobileToolbarFraction: widget.mobileToolbarFraction,
      onScrollOffset: widget.onScrollOffset,
    );
  }
}

class _WebsiteBrowser extends StatefulWidget {
  const _WebsiteBrowser({
    super.key,
    required this.controller,
    required this.origin,
    required this.active,
    required this.navigationRevision,
    required this.title,
    required this.account,
    required this.mobileToolbarVisible,
    required this.mobileToolbarFraction,
    required this.onScrollOffset,
  });

  final AppController controller;
  final String origin;
  final bool active;
  final int navigationRevision;
  final Widget title;
  final Widget? account;
  final bool mobileToolbarVisible;
  final ValueListenable<double>? mobileToolbarFraction;
  final ValueChanged<double>? onScrollOffset;

  @override
  State<_WebsiteBrowser> createState() => _WebsiteBrowserState();
}

class _WebsiteBrowserState extends State<_WebsiteBrowser> {
  static const _loadTimeout = Duration(seconds: 30);
  late WebViewController _browser;
  late String _currentUrl = widget.origin;
  Timer? _timeout;
  AppOperationSpan? _openOperation;
  bool _loading = true;
  bool _failed = false;
  bool _initializingSession = true;
  bool _navigatingInitialPath = false;
  double _scrollOffset = 0;

  @override
  void initState() {
    super.initState();
    _startBrowser();
  }

  @override
  void didUpdateWidget(covariant _WebsiteBrowser oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _publishScrollAfterFrame(_browser);
    if (widget.active &&
        (widget.navigationRevision != oldWidget.navigationRevision ||
            !oldWidget.active)) {
      if (_failed) {
        final previous = _browser;
        setState(() {
          _loading = true;
          _failed = false;
          _startBrowser();
        });
        unawaited(previous.dispose());
      } else if (!_initializingSession) {
        final pending = widget.controller.takePendingWebsitePath();
        if (pending != null) {
          unawaited(_navigateToPath(_browser, pending));
        }
      }
    }
  }

  void _startBrowser() {
    _openOperation = beginAppOperation(AppOperationName.openWebsite);
    final WebViewController browser;
    try {
      browser = WebViewController();
    } catch (_) {
      _finishOpenOperation();
      rethrow;
    }
    _browser = browser;
    _currentUrl = widget.origin;
    _initializingSession = true;
    _navigatingInitialPath = false;
    _scrollOffset = 0;
    _publishScrollAfterFrame(browser);
    unawaited(_initialize(browser));
    _trackLoad();
  }

  void _finishOpenOperation() {
    _openOperation?.dispose();
    _openOperation = null;
  }

  Future<void> _initialize(WebViewController browser) async {
    try {
      final delegate = browser.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (!request.isMainFrame) return NavigationDecision.navigate;
            if (!_isHttps(uri) ||
                (_initializingSession && uri!.origin != widget.origin)) {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageStarted: (_) {
            if (mounted && !_failed && identical(browser, _browser)) {
              _updateScroll(0);
              _trackLoad();
            }
          },
          onScrollChanged: (offset) {
            if (mounted &&
                !_loading &&
                !_failed &&
                identical(browser, _browser)) {
              _updateScroll(offset.dy);
            }
          },
          onPageFinished: (url) {
            if (!mounted || _failed || !identical(browser, _browser)) return;
            final uri = Uri.tryParse(url);
            if (!_isHttps(uri) || uri!.path == _sessionPath) return;
            if (_initializingSession &&
                (uri.origin != widget.origin ||
                    (uri.path.isNotEmpty && uri.path != '/'))) {
              return;
            }
            if (_initializingSession) {
              final pending = widget.controller.takePendingWebsitePath();
              if (pending != null) {
                setState(() {
                  _initializingSession = false;
                  _navigatingInitialPath = true;
                });
                unawaited(_navigateToPath(browser, pending));
                return;
              }
            }
            _currentUrl = url;
            _timeout?.cancel();
            setState(() {
              _initializingSession = false;
              _navigatingInitialPath = false;
              _loading = false;
            });
            _finishOpenOperation();
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true) _showFailure(browser);
          },
        ),
      );
      await Future.wait([delegate, _applySession(browser)]);
    } catch (_) {
      _showFailure(browser);
    }
  }

  Future<void> _applySession(WebViewController browser) async {
    final accountId = widget.controller.accountUser?.id;
    final grant = accountId == null
        ? 'clear'
        : await core.issueWebsiteSession(
            origin: widget.origin,
            accountId: accountId,
          );
    if (!mounted ||
        _failed ||
        !identical(browser, _browser) ||
        accountId != widget.controller.accountUser?.id ||
        widget.origin != widget.controller.websiteOrigin) {
      return;
    }
    await browser.loadRequest(
      Uri.parse(widget.origin).replace(path: _sessionPath),
      headers: {_sessionHeader: grant},
    );
  }

  Future<void> _navigateToPath(WebViewController browser, String path) async {
    final target = Uri.parse(widget.origin).replace(path: path);
    _currentUrl = target.toString();
    _trackLoad();
    try {
      await browser.loadRequest(target);
    } catch (_) {
      _showFailure(browser);
    }
  }

  bool _isHttps(Uri? uri) =>
      uri != null &&
      uri.isScheme('https') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;

  void _publishScrollAfterFrame(WebViewController browser) {
    if (widget.onScrollOffset == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.active && identical(browser, _browser)) {
        widget.onScrollOffset?.call(_scrollOffset);
      }
    });
  }

  void _updateScroll(double offset) {
    final next = offset < 0 ? 0.0 : offset;
    if (next == _scrollOffset) return;
    _scrollOffset = next;
    if (widget.active) widget.onScrollOffset?.call(next);
  }

  void _trackLoad() {
    if (!_loading) setState(() => _loading = true);
    _timeout?.cancel();
    final browser = _browser;
    _timeout = Timer(_loadTimeout, () => _showFailure(browser));
  }

  void _showFailure(WebViewController browser) {
    if (!mounted || !identical(browser, _browser)) return;
    _timeout?.cancel();
    setState(() {
      _loading = false;
      _failed = true;
    });
    _finishOpenOperation();
  }

  Future<void> _reload() async {
    final browser = _browser;
    if (_failed) {
      setState(() {
        _loading = true;
        _failed = false;
        _startBrowser();
      });
      await browser.dispose();
      return;
    }
    if (_initializingSession) return;
    _trackLoad();
    try {
      await browser.reload();
    } catch (_) {
      _showFailure(browser);
    }
  }

  Future<void> _goBack() async {
    if (_failed || _initializingSession) return;
    final browser = _browser;
    try {
      if (await browser.canGoBack()) await browser.goBack();
    } catch (_) {
      _showFailure(browser);
    }
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _finishOpenOperation();
    unawaited(_browser.dispose());
    super.dispose();
  }

  Widget _action(String label, IconData icon, VoidCallback action) => FTooltip(
    tipBuilder: (_, _) => Text(label),
    child: FButton.icon(
      variant: FButtonVariant.ghost,
      onPress: action,
      child: Icon(icon, size: 18, semanticLabel: label),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final webView = WebViewWidget(
      controller: _browser,
      gestureRecognizers: !controller.isMobile
          ? const {}
          : const {
              Factory<VerticalDragGestureRecognizer>(
                VerticalDragGestureRecognizer.new,
              ),
              Factory<TapGestureRecognizer>(TapGestureRecognizer.new),
              Factory<LongPressGestureRecognizer>(
                LongPressGestureRecognizer.new,
              ),
            },
    );
    final page = Column(
      key: const PageStorageKey('website'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (controller.isMobile)
          ScrollChrome(
            fraction: widget.mobileToolbarFraction,
            visible: widget.mobileToolbarVisible,
            alignment: Alignment.bottomCenter,
            child: _toolbar(controller),
          )
        else
          _toolbar(controller),
        if (controller.appUpdate?.hasUpdate == true)
          AppUpdateBanner(controller: controller),
        if (_loading) const FProgress(),
        Expanded(
          child: _failed
              ? const Center(child: Text('无法在 App 内加载网站'))
              : Opacity(
                  opacity: _initializingSession || _navigatingInitialPath ? 0 : 1,
                  child: ClipRect(
                    child: controller.isWindows
                        ? Listener(
                            // WebView2's texture host forwards scroll signals.
                            onPointerPanZoomUpdate: (event) {
                              final delta = event.panDelta;
                              if (!widget.active || delta == Offset.zero) {
                                return;
                              }
                              GestureBinding.instance.handlePointerEvent(
                                PointerScrollEvent(
                                  viewId: event.viewId,
                                  timeStamp: event.timeStamp,
                                  kind: event.kind,
                                  device: event.device,
                                  position: event.position,
                                  // Windows wheel axes use opposite signs.
                                  scrollDelta: Offset(delta.dx, -delta.dy),
                                ),
                              );
                            },
                            child: GestureDetector(
                              // The texture host forwards raw pointer events.
                              supportedDevices: const {
                                PointerDeviceKind.mouse,
                                PointerDeviceKind.stylus,
                                PointerDeviceKind.invertedStylus,
                              },
                              excludeFromSemantics: true,
                              onHorizontalDragUpdate: (_) {},
                              child: webView,
                            ),
                          )
                        : webView,
                  ),
                ),
        ),
      ],
    );
    return SafeArea(bottom: false, child: page);
  }

  Widget _toolbar(AppController controller) => LayoutBuilder(
    builder: (context, constraints) {
      final actions = [
        ('返回上一页', RemixIcons.arrowLeftLine, _goBack),
        ('刷新网站', RemixIcons.refreshLine, _reload),
        (
          '在浏览器中打开',
          RemixIcons.externalLinkLine,
          () => controller.open(_currentUrl),
        ),
      ];
      final compact = constraints.maxWidth < 440;
      return Padding(
        padding: EdgeInsets.symmetric(
          horizontal: controller.isMobile ? 12 : 24,
          vertical: controller.isMobile ? 4 : 8,
        ),
        child: Row(
          spacing: compact ? 4 : 8,
          children: [
            widget.title,
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: SizedBox(width: 230, child: _domainSelect(controller)),
              ),
            ),
            if (compact)
              FPopoverMenu(
                menuAnchor: Alignment.topRight,
                childAnchor: Alignment.bottomRight,
                menuBuilder: (_, popover, _) => [
                  FItemGroup(
                    children: [
                      for (final (label, icon, action) in actions)
                        FItem(
                          title: Text(label),
                          prefix: Icon(icon),
                          onPress: () {
                            popover.hide();
                            action();
                          },
                        ),
                    ],
                  ),
                ],
                builder: (_, popover, _) => SizedBox.square(
                  dimension: 44,
                  child: _action('网站操作', RemixIcons.moreLine, popover.toggle),
                ),
              )
            else
              for (final (label, icon, action) in actions)
                SizedBox.square(
                  dimension: 44,
                  child: _action(label, icon, action),
                ),
            if (widget.account case final account?)
              SizedBox.square(dimension: 44, child: account),
          ],
        ),
      );
    },
  );

  Widget _domainSelect(AppController controller) => Semantics(
    label: '网站域名',
    child: FSelect<String>(
      size: FTextFieldSizeVariant.sm,
      enabled: controller.canEditWebsiteSettings,
      control: FSelectControl.lifted(
        value: widget.origin,
        onChange: (origin) {
          if (origin != null && origin != widget.origin) {
            unawaited(controller.saveWebsiteSettings(origin: origin));
          }
        },
      ),
      items: {
        for (final origin in keytaoWebsiteOrigins)
          Uri.parse(origin).host: origin,
      },
    ),
  );
}
