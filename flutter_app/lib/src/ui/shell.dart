import 'package:flutter/gestures.dart'
    show
        DragStartBehavior,
        HorizontalDragGestureRecognizer,
        PointerDeviceKind,
        computePanSlop,
        kTouchSlop;
import 'package:flutter/widgets.dart';
import 'package:flutter/semantics.dart';
import 'package:forui/forui.dart';

import '../app/controller.dart';
import '../app/options.dart';
import '../rust/api/types.dart';
import 'about_page.dart';
import 'input_page.dart';
import 'keyboard_library.dart';
import 'library_page.dart';
import 'login.dart';
import 'progress.dart';
import 'remix_icons.dart';
import 'skin_page.dart';
import 'theme.dart';
import 'website_page.dart';
import 'widgets.dart';

const _mobileChromeTopExtent = 8.0;
const _mobileChromeCollapseExtent = 96.0;

const _primaryPages = [
  AppPage.input,
  AppPage.skin,
  AppPage.library,
  AppPage.settings,
];

extension PageIcon on AppPage {
  String get heading => switch (this) {
    AppPage.input => '输入工作台',
    AppPage.skin => '皮肤与键盘',
    AppPage.about => '关于 KeyTao',
    _ => title,
  };

  IconData get icon => switch (this) {
    AppPage.input => RemixIcons.keyboardLine,
    AppPage.scheme => RemixIcons.download2Line,
    AppPage.settings => RemixIcons.settings3Line,
    AppPage.skin => RemixIcons.paletteLine,
    AppPage.library => RemixIcons.bookShelfLine,
    AppPage.about => RemixIcons.informationLine,
    AppPage.website => RemixIcons.globalLine,
  };
}

bool _showSchemeUpdateIndicator(AppPage page, AppController controller) =>
    page == AppPage.input && controller.hasSchemeUpdates;

Widget _navigationIcon(AppPage page, AppController controller, double size) =>
    _showSchemeUpdateIndicator(page, controller)
    ? Semantics(
        label: AppStrings.checkUpdate,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(page.icon, size: size),
            Positioned(
              top: -2,
              right: -3,
              child: Builder(
                builder: (context) => Container(
                  key: const ValueKey('scheme-update-indicator'),
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: ChromeAccent.of(context),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ],
        ),
      )
    : Icon(page.icon, size: size);

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.controller});
  final AppController controller;
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  bool _cloudDialogOpen = false;
  bool _recommendedKeyboardDialogOpen = false;
  late AppPage _chromePage = widget.controller.activePage;
  final _mobileChrome = ValueNotifier(1.0);
  double? _scrollAnchor;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.setWindowTitle();
    widget.controller.addListener(_controllerChanged);
    _controllerChanged();
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    widget.controller.setWindowTitle();
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_controllerChanged);
      widget.controller.setWindowTitle();
      widget.controller.addListener(_controllerChanged);
      _controllerChanged();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_controllerChanged);
    _mobileChrome.dispose();
    super.dispose();
  }

  void _controllerChanged() {
    final c = widget.controller;
    if (_chromePage != c.activePage) {
      _chromePage = c.activePage;
      _mobileChrome.value = 1;
      _scrollAnchor = null;
    }
    if (c.isMobile &&
        !_recommendedKeyboardDialogOpen &&
        !_cloudDialogOpen &&
        !c.busy &&
        !c.loggingIn &&
        c.pendingRecommendedKeyboards.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted ||
            _recommendedKeyboardDialogOpen ||
            _cloudDialogOpen ||
            c.busy ||
            c.loggingIn) {
          return;
        }
        final recommended = c.pendingRecommendedKeyboards;
        if (recommended.isEmpty) return;
        _recommendedKeyboardDialogOpen = true;
        final selected = await showRecommendedKeyboardDialog(
          context,
          c,
          recommended,
        );
        _recommendedKeyboardDialogOpen = false;
        if (selected != null) {
          await c.applyKeyboardProfile(selected);
        } else {
          c.dismissRecommendedKeyboard();
        }
      });
      return;
    }
    if (_cloudDialogOpen ||
        c.busy ||
        (c.savingTheme && c.pendingCloudProfile != null) ||
        c.loggingIn ||
        (c.pendingCloudProfile == null && c.pendingCloudActiveScheme == null)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted ||
          _cloudDialogOpen ||
          c.busy ||
          (c.savingTheme && c.pendingCloudProfile != null) ||
          c.loggingIn) {
        return;
      }
      final profile = c.pendingCloudProfile;
      final active = c.pendingCloudActiveScheme;
      if (profile == null && active == null) return;
      _cloudDialogOpen = true;
      final confirmed = await showFDialog<bool>(
        context: context,
        builder: (context, _, animation) {
          final cloudScheme = profile?['active_scheme'] as String?;
          return AppDialog(
            title: profile != null
                ? '同步云端账号配置'
                : '启用${c.packageDisplayName(active!)}？',
            animation: animation,
            actions: [
              ActionButton(
                profile != null ? '暂不应用' : AppStrings.cancel,
                onPress: () => Navigator.pop(context, false),
              ),
              ActionButton(
                profile != null ? '下载并应用' : '启用',
                primary: true,
                onPress: () => Navigator.pop(context, true),
              ),
            ],
            child: profile != null
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 6,
                    children: [
                      const Text('检测到账号云端保存的输入方案、外观与输入设置与当前设备不同。'),
                      if (cloudScheme != null && cloudScheme.isNotEmpty)
                        Text('云端当前方案：${c.packageDisplayName(cloudScheme)}'),
                      const Text('点击「下载并应用」将用云端配置更新本机设置；点击「暂不应用」将保留当前设备设置。'),
                    ],
                  )
                : const SizedBox.shrink(),
          );
        },
      );
      if (profile != null) {
        if (confirmed == true) await c.applyCloudProfile();
        c.dismissCloudProfileOffer();
      } else {
        c.dismissCloudActiveScheme();
        if (confirmed == true) await c.activateSchemePackage(active!);
      }
      _cloudDialogOpen = false;
      if (mounted) _controllerChanged();
    });
  }

  void _mobileScrolled(AppPage page, double offset) {
    if (!widget.controller.isMobile ||
        page != widget.controller.activePage ||
        !offset.isFinite) {
      return;
    }
    final previous = _scrollAnchor ?? offset;
    _scrollAnchor = offset;
    if (offset <= _mobileChromeTopExtent) {
      _mobileChrome.value = 1;
    } else {
      _mobileChrome.value =
          (_mobileChrome.value -
                  (offset - previous) / _mobileChromeCollapseExtent)
              .clamp(0.0, 1.0);
    }
  }

  void _showMore(BuildContext context, AppController c) {
    showFDialog<void>(
      context: context,
      builder: (context, _, animation) => AppDialog(
        title: '更多',
        animation: animation,
        actions: [
          ActionButton(AppStrings.close, onPress: () => Navigator.pop(context)),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            for (final page in c.visiblePages.where(
              (page) => !_primaryPages.contains(page),
            ))
              ActionButton(
                page.heading,
                key: ValueKey('nav-${page.id}'),
                icon: page.icon,
                onPress: () {
                  Navigator.pop(context);
                  c.selectPage(page);
                },
              ),
            OperationLogButton(controller: c),
            _AccountButton(controller: c, showName: true),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      void select(AppPage page) {
        if (page == c.activePage) return;
        FocusScope.of(context).unfocus();
        c.selectPage(page);
      }

      final shell = LayoutBuilder(
        builder: (context, constraints) {
          final wide = !c.isMobile && constraints.maxWidth >= 720;
          final palette = AppPalette.of(context);
          final accent = ChromeAccent.of(context);
          final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
          final availableHeight = constraints.maxHeight - keyboardInset;
          final hideHeaderForKeyboard =
              keyboardInset > 0 && availableHeight < 160;
          final website = c.activePage == AppPage.website;
          final reduceMotion = MediaQuery.disableAnimationsOf(context);
          Widget heading(AppPage page) => Text(
            page.heading,
            style: context.theme.typography.display.xl2.copyWith(
              fontSize: wide ? 26 : 20,
              fontWeight: FontWeight.w700,
              color: palette.ink,
            ),
          );
          final deck = _PageDeck(
            activePage: c.activePage,
            animate: !reduceMotion,
            touchOnly: c.isMobile,
            nativeWebsiteOverlay: c.isLinux,
            onSelect: select,
            children: {
              AppPage.input: InputPage(controller: c),
              if (c.bridgeReady) ...{
                AppPage.skin: SkinPage(controller: c),
                AppPage.library: LibraryPage(controller: c),
                AppPage.settings: InputSettingsPage(controller: c),
                AppPage.about: AboutPage(controller: c),
                if (!c.websiteHidden)
                  AppPage.website: WebsitePage(
                    controller: c,
                    active: c.activePage == AppPage.website,
                    title: heading(AppPage.website),
                    account: wide ? null : _AccountButton(controller: c),
                    mobileToolbarVisible: !hideHeaderForKeyboard,
                    mobileToolbarFraction: _mobileChrome,
                    onScrollOffset: c.isMobile
                        ? (offset) => _mobileScrolled(AppPage.website, offset)
                        : null,
                  ),
              },
            },
            onScrollOffset: c.isMobile ? _mobileScrolled : null,
          );
          final header = Padding(
            padding: EdgeInsets.symmetric(
              horizontal: wide ? 24 : 16,
              vertical: wide ? 12 : 0,
            ),
            child: Row(
              children: [
                Expanded(child: heading(c.activePage)),
                if (c.activePage == AppPage.input) _ShellStatus(controller: c),
                if (!wide) _AccountButton(controller: c),
              ],
            ),
          );
          return FScaffold(
            scaffoldStyle: FScaffoldStyleDelta.delta(
              backgroundColor: palette.ground,
              headerDecoration: const DecorationDelta.value(BoxDecoration()),
              footerDecoration: const DecorationDelta.value(BoxDecoration()),
              systemOverlayStyle: c.isAndroid
                  ? AppSystemBars.styleOf(context)
                  : null,
            ),
            childPad: false,
            header: wide || hideHeaderForKeyboard || website
                ? null
                : SafeArea(
                    bottom: false,
                    child: ScrollChrome(
                      fraction: _mobileChrome,
                      alignment: Alignment.bottomCenter,
                      child: header,
                    ),
                  ),
            footer: wide
                ? null
                : SafeArea(
                    top: false,
                    child: ScrollChrome(
                      fraction: _mobileChrome,
                      alignment: Alignment.topCenter,
                      child: FBottomNavigationBar(
                        safeAreaBottom: true,
                        style: FBottomNavigationBarStyleDelta.delta(
                          decoration: DecorationDelta.value(
                            BoxDecoration(
                              color: palette.surface,
                              border: Border(
                                top: BorderSide(color: palette.hairline),
                              ),
                            ),
                          ),
                          padding: const EdgeInsetsGeometryDelta.value(
                            EdgeInsets.fromLTRB(4, 1, 4, 2),
                          ),
                          itemStyle: FBottomNavigationBarItemStyleDelta.delta(
                            padding: const EdgeInsetsGeometryDelta.value(
                              EdgeInsets.symmetric(vertical: 4),
                            ),
                            iconStyle: FVariants(
                              IconThemeData(color: palette.muted, size: 20),
                              variants: {
                                [FTappableVariant.selected]: IconThemeData(
                                  color: accent,
                                  size: 20,
                                ),
                              },
                            ),
                            textStyle: FVariants(
                              context.theme.typography.body.sm.copyWith(
                                fontSize: 12,
                                height: 1.2,
                                color: palette.muted,
                              ),
                              variants: {
                                [FTappableVariant.selected]: context
                                    .theme
                                    .typography
                                    .body
                                    .sm
                                    .copyWith(
                                      fontSize: 12,
                                      height: 1.2,
                                      color: palette.ink,
                                      fontWeight: FontWeight.w600,
                                    ),
                              },
                            ),
                          ),
                        ),
                        index: _primaryPages.contains(c.activePage)
                            ? _primaryPages.indexOf(c.activePage)
                            : _primaryPages.length,
                        onChange: (index) => index < _primaryPages.length
                            ? select(_primaryPages[index])
                            : _showMore(context, c),

                        children: [
                          for (final page in _primaryPages)
                            FBottomNavigationBarItem(
                              key: ValueKey('nav-${page.id}'),
                              icon: _navigationIcon(page, c, 20),
                              label: Text(
                                page == AppPage.settings
                                    ? '设置'
                                    : page == AppPage.library
                                    ? '词库'
                                    : page.title,
                                textAlign: TextAlign.center,
                              ),
                            ),
                          const FBottomNavigationBarItem(
                            key: ValueKey('nav-more'),
                            icon: Icon(RemixIcons.menuLine),
                            label: Text('更多'),
                          ),
                        ],
                      ),
                    ),
                  ),
            child: wide
                ? Row(
                    children: [
                      SizedBox(
                        width: 172,
                        child: _DesktopNavigation(
                          controller: c,
                          onSelect: select,
                        ),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            if (!website) header,
                            Expanded(child: deck),
                          ],
                        ),
                      ),
                    ],
                  )
                : deck,
          );
        },
      );
      return c.isAndroid ? AppSystemBars(child: shell) : shell;
    },
  );
}

class _PageDeck extends StatefulWidget {
  const _PageDeck({
    required this.activePage,
    required this.animate,
    required this.touchOnly,
    required this.nativeWebsiteOverlay,
    required this.onSelect,
    required this.children,
    required this.onScrollOffset,
  });

  final AppPage activePage;
  final bool animate;
  final bool touchOnly;
  final bool nativeWebsiteOverlay;
  final ValueChanged<AppPage> onSelect;
  final Map<AppPage, Widget> children;
  final void Function(AppPage, double)? onScrollOffset;

  @override
  State<_PageDeck> createState() => _PageDeckState();
}

enum _PageDragOwner { touch, precise }

class _PageDeckState extends State<_PageDeck>
    with SingleTickerProviderStateMixin {
  late final _slide =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 190),
        value: 1,
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed && _outgoing != null) {
          setState(() => _outgoing = null);
        }
      });
  AppPage? _outgoing;
  AppPage? _incoming;
  final _retainedConstraints = <AppPage, BoxConstraints>{};
  double _direction = 1;
  double _dragDistance = 0;
  _PageDragOwner? _dragOwner;

  @override
  void didUpdateWidget(covariant _PageDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    final switching = widget.activePage != oldWidget.activePage;
    // The GTK WebView is an independent overlay. Keep it in its final bounds.
    final switchingNativeWebsite =
        switching &&
        widget.nativeWebsiteOverlay &&
        (oldWidget.activePage == AppPage.website ||
            widget.activePage == AppPage.website);
    final targetRemoved =
        _incoming != null && !widget.children.containsKey(_incoming);
    if (targetRemoved ||
        switchingNativeWebsite ||
        (!widget.animate && (switching || _outgoing != null))) {
      _dragOwner = null;
      _outgoing = null;
      _incoming = null;
      _slide.value = 1;
    } else if (switching) {
      final progress = _incoming == widget.activePage ? _slide.value : 0.0;
      _dragOwner = null;
      _incoming = null;
      _outgoing = oldWidget.activePage;
      final pages = widget.children.keys.toList(growable: false);
      _direction =
          pages.indexOf(widget.activePage) > pages.indexOf(oldWidget.activePage)
          ? 1
          : -1;
      _slide.value = progress;
      if (progress == 1) {
        _outgoing = null;
      } else {
        _slide.animateTo(1, curve: Curves.easeOutCubic);
      }
    }
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  void _startDrag(_PageDragOwner owner) {
    if (_dragOwner != null && _dragOwner != owner) return;
    _dragOwner = owner;
    _dragDistance = 0;
    if (_outgoing != null || _incoming != null) {
      setState(() {
        _outgoing = null;
        _incoming = null;
      });
      _slide.value = 0;
    }
  }

  void _updateDrag(_PageDragOwner owner, DragUpdateDetails details) {
    if (_dragOwner != owner) return;
    final width = context.size?.width ?? 0;
    if (width <= 0) return;
    _dragDistance += details.primaryDelta ?? 0;
    final direction = _dragDistance < 0 ? 1 : -1;
    final pages = widget.children.keys.toList(growable: false);
    final adjacent = pages.indexOf(widget.activePage) + direction;
    final target =
        _dragDistance != 0 && adjacent >= 0 && adjacent < pages.length
        ? pages[adjacent]
        : null;
    if (_incoming != target) {
      setState(() {
        _incoming = target;
        _direction = direction.toDouble();
      });
    }
    _slide.value = target == null
        ? 0
        : (_dragDistance.abs() / width).clamp(0.0, 1.0);
  }

  void _endDrag(_PageDragOwner owner, DragEndDetails details) {
    if (_dragOwner != owner) return;
    final target = _incoming;
    final velocity = -(details.primaryVelocity ?? 0) * _direction;
    if (target != null &&
        (_slide.value >= .35 || (velocity > 500 && _slide.value > .06))) {
      _dragOwner = null;
      widget.onSelect(target);
    } else {
      _cancelDrag(owner);
    }
  }

  void _cancelDrag(_PageDragOwner owner) {
    if (_dragOwner != owner) return;
    _dragOwner = null;
    if (_incoming == null) return;
    if (!widget.animate || _slide.value == 0) {
      setState(() => _incoming = null);
      return;
    }
    _slide.animateBack(0, curve: Curves.easeOutCubic).then((_) {
      if (mounted) setState(() => _incoming = null);
    });
  }

  Widget _page(AppPage page, Widget child) {
    final active = page == widget.activePage;
    final entering =
        _incoming ?? (_outgoing == null ? null : widget.activePage);
    final leaving = _incoming == null ? _outgoing : widget.activePage;
    final moving = page == entering || page == leaving;
    final visible = active || moving;
    final offset = Offset(_direction, 0);
    return Positioned.fill(
      key: ValueKey(page),
      child: Visibility(
        visible: visible,
        maintainState: true,
        child: ConstraintsTransformBox(
          constraintsTransform: (constraints) {
            // Keep hidden pages from relaying out with every change in bar height.
            final previous = _retainedConstraints[page];
            if (visible || previous == null) {
              return _retainedConstraints[page] = constraints;
            }
            if (previous.minWidth == constraints.minWidth &&
                previous.maxWidth == constraints.maxWidth) {
              return previous;
            }
            return _retainedConstraints[page] = previous.copyWith(
              minWidth: constraints.minWidth,
              maxWidth: constraints.maxWidth,
            );
          },
          child: ExcludeSemantics(
            excluding: !active,
            child: ExcludeFocus(
              excluding: !active,
              child: IgnorePointer(
                ignoring: !active,
                child: TickerMode(
                  enabled: visible,
                  child: SlideTransition(
                    key: ValueKey('page-slide-${page.id}'),
                    position: moving
                        ? Tween(
                            begin: page == entering ? offset : Offset.zero,
                            end: page == leaving ? -offset : Offset.zero,
                          ).animate(_slide)
                        : const AlwaysStoppedAnimation(Offset.zero),
                    child: NotificationListener<Notification>(
                      onNotification: (notification) {
                        if (!active || widget.onScrollOffset == null) {
                          return false;
                        }
                        final metrics = switch (notification) {
                          ScrollStartNotification(depth: 0, :final metrics) ||
                          ScrollUpdateNotification(
                            depth: 0,
                            :final metrics,
                          ) => metrics,
                          // Resizing can return a short page to the top without
                          // firing any scroll updates.
                          ScrollMetricsNotification(depth: 0, :final metrics)
                              when metrics.extentBefore <=
                                  _mobileChromeTopExtent =>
                            metrics,
                          _ => null,
                        };
                        if (metrics != null && metrics.axis == Axis.vertical) {
                          widget.onScrollOffset?.call(
                            page,
                            metrics.extentBefore,
                          );
                        }
                        return false;
                      },
                      child: RepaintBoundary(child: child),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final deck = GestureDetector(
      behavior: HitTestBehavior.opaque,
      supportedDevices: const {PointerDeviceKind.touch},
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: (_) => _startDrag(_PageDragOwner.touch),
      onHorizontalDragUpdate: (details) =>
          _updateDrag(_PageDragOwner.touch, details),
      onHorizontalDragEnd: (details) => _endDrag(_PageDragOwner.touch, details),
      onHorizontalDragCancel: () => _cancelDrag(_PageDragOwner.touch),
      child: ClipRect(
        child: Stack(
          children: [
            for (final entry in widget.children.entries)
              _page(entry.key, entry.value),
          ],
        ),
      ),
    );
    if (widget.touchOnly) return deck;
    return RawGestureDetector(
      excludeFromSemantics: true,
      gestures: {
        _PageDeckPreciseDragRecognizer:
            GestureRecognizerFactoryWithHandlers<
              _PageDeckPreciseDragRecognizer
            >(() => _PageDeckPreciseDragRecognizer(debugOwner: this), (
              recognizer,
            ) {
              recognizer
                ..onlyAcceptDragOnThreshold = true
                ..dragStartBehavior = DragStartBehavior.down
                ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
                ..multitouchDragStrategy = ScrollConfiguration.of(context)
                    .getMultitouchDragStrategy(context);
              recognizer.onStart = (_) => _startDrag(_PageDragOwner.precise);
              recognizer.onUpdate = (details) =>
                  _updateDrag(_PageDragOwner.precise, details);
              recognizer.onEnd = (details) =>
                  _endDrag(_PageDragOwner.precise, details);
              recognizer.onCancel = () => _cancelDrag(_PageDragOwner.precise);
            }),
      },
      child: deck,
    );
  }
}

class _PageDeckPreciseDragRecognizer extends HorizontalDragGestureRecognizer {
  _PageDeckPreciseDragRecognizer({super.debugOwner})
    : super(
        supportedDevices: const {
          PointerDeviceKind.mouse,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
        },
      );

  // Give text selection, clicks, and scrollbar thumbs time to claim the drag.
  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    // A stylus needs kPanSlop before text selection starts.
    final panSlop = computePanSlop(pointerDeviceKind, gestureSettings);
    return globalDistanceMoved.abs() >
        (panSlop > kTouchSlop ? panSlop : kTouchSlop);
  }
}

class _DesktopNavigation extends StatelessWidget {
  const _DesktopNavigation({required this.controller, required this.onSelect});
  final AppController controller;
  final ValueChanged<AppPage> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = ChromeAccent.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(right: BorderSide(color: palette.hairline)),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ListView(
                  primary: false,
                  padding: const EdgeInsets.only(top: 16),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 0, 24),
                      child: Row(
                        spacing: 10,
                        children: [
                          Image.asset(logoAsset, width: 32, height: 32),
                          Flexible(
                            child: Text(
                              'KeyTao',
                              maxLines: 1,
                              style: context.theme.typography.body.md.copyWith(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Semantics(
                      key: const ValueKey('desktop-navigation'),
                      container: true,
                      role: SemanticsRole.tabBar,
                      label: '主导航',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 4,
                        children: [
                          for (final page in controller.visiblePages)
                            FTappable(
                              key: ValueKey('nav-${page.id}'),
                              semanticsButton: false,
                              semanticsRole: SemanticsRole.tab,
                              selected: controller.activePage == page,
                              onPress: () => onSelect(page),
                              builder: (context, variants, _) {
                                final selected = controller.activePage == page;
                                return Container(
                                  constraints: const BoxConstraints(
                                    minHeight: 44,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(10),
                                    color: selected
                                        ? accent.withValues(alpha: .12)
                                        : variants.contains(
                                            FTappableVariant.hovered,
                                          )
                                        ? palette.controlSurface
                                        : null,
                                  ),
                                  child: IconTheme.merge(
                                    data: IconThemeData(
                                      color: selected ? accent : palette.muted,
                                    ),
                                    child: Row(
                                      spacing: 10,
                                      children: [
                                        _navigationIcon(page, controller, 18),
                                        Flexible(
                                          child: Text(
                                            page.heading,
                                            style: context
                                                .theme
                                                .typography
                                                .body
                                                .sm
                                                .copyWith(
                                                  color: selected
                                                      ? palette.ink
                                                      : palette.muted,
                                                  fontWeight: selected
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              OperationLogButton(controller: controller, sidebar: true),
              _AccountButton(controller: controller, showName: true),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountButton extends StatelessWidget {
  const _AccountButton({required this.controller, this.showName = false});
  final AppController controller;
  final bool showName;

  @override
  Widget build(BuildContext context) {
    final label = controller.accountUser == null ? '账号' : '我的';
    return FTooltip(
      tipBuilder: (_, _) => Text(label),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: 44,
          minHeight: 44,
          maxWidth: 160,
        ),
        child: FButton(
          variant: FButtonVariant.ghost,
          semanticsLabel: label,
          mainAxisSize: MainAxisSize.min,
          style: FButtonStyleDelta.delta(
            contentStyle: FButtonContentStyleDelta.delta(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              padding: const EdgeInsetsGeometryDelta.value(
                EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              ),
              textStyle: FVariants.all(
                context.theme.typography.body.sm.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppPalette.of(context).ink,
                ),
              ),
            ),
          ),
          onPress: controller.bridgeReady
              ? () => showAccountDialog(context, controller)
              : null,
          prefix: const Icon(RemixIcons.userLine, size: 18),
          child: showName
              ? Flexible(
                  child: Text(
                    controller.accountName ?? label,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}

class _ShellStatus extends StatelessWidget {
  const _ShellStatus({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final macos = controller.info.platform == BridgePlatform.macOs;
    final mobile = controller.isMobile;
    final ready = switch (controller.info.platform) {
      BridgePlatform.macOs => controller.macosImeBadge == ImeBadgeState.ready,
      BridgePlatform.android =>
        controller.ime?['enabled'] == true &&
            controller.ime?['selected'] == true,
      BridgePlatform.ios => controller.iosKeyboardEnabled,
      _ => controller.hasUsableBuild,
    };
    if (ready) return const SizedBox.shrink();
    return StatusPill(
      macos
          ? controller.macosImeBadgeText
          : mobile
          ? '未启用'
          : controller.local == null
          ? AppStrings.checking
          : AppStrings.pendingDeploy,
      color: AppPalette.of(context).muted,
    );
  }
}
