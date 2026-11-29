import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../app/builtin_schemes.dart';
import '../app/controller.dart';
import '../app/options.dart';
import '../rust/api/core.dart' show GrammarModelItemDto;
import '../rust/api/types.dart' show BridgePlatform, PackageSchemaDto;
import 'git_scheme_dialog.dart';
import 'progress.dart';
import 'package_orphans.dart';
import 'package_schema_selection.dart';
import 'settings.dart' show SchemaSwitchesSection, showCloudPackageTransfer;
import 'theme.dart';
import 'user_words.dart';
import 'widgets.dart';

void _showLocalSchemeImportDialog(
  BuildContext context,
  AppController c, {
  String? schemeKey,
}) {
  void startImport({bool? fromArchive}) {
    unawaited(
      c.importLocalScheme(
        schemeKey: schemeKey,
        fromArchive: fromArchive,
        selectSchemas: (inspection) async => context.mounted
            ? showLocalImportSchemaSelection(context, inspection)
            : null,
      ),
    );
  }

  showFDialog<void>(
    context: context,
    builder: (dialogContext, _, animation) => AppDialog(
      title: schemeKey == null ? '添加本地方案' : '重新导入本地方案',
      animation: animation,
      actions: [
        ActionButton(
          AppStrings.cancel,
          onPress: () => Navigator.pop(dialogContext),
        ),
        if (c.supportsUnifiedLocalSchemePicker)
          ActionButton(
            '去选择',
            key: const ValueKey('import-local-source-button'),
            primary: true,
            icon: FLucideIcons.folderOpen,
            onPress: () {
              Navigator.pop(dialogContext);
              startImport();
            },
          )
        else
          FPopoverMenu(
            menuAnchor: Alignment.bottomRight,
            childAnchor: Alignment.topRight,
            menu: [
              FItemGroup(
                children: [
                  FItem(
                    key: const ValueKey('import-local-folder-item'),
                    prefix: const Icon(FLucideIcons.folderOpen, size: 15),
                    title: const Text('选择 Rime 文件夹'),
                    onPress: () {
                      Navigator.pop(dialogContext);
                      startImport(fromArchive: false);
                    },
                  ),
                  FItem(
                    key: const ValueKey('import-local-zip-item'),
                    prefix: const Icon(FLucideIcons.fileArchive, size: 15),
                    title: const Text('选择 .zip 压缩包'),
                    onPress: () {
                      Navigator.pop(dialogContext);
                      startImport(fromArchive: true);
                    },
                  ),
                ],
              ),
            ],
            builder: (context, controller, _) => ActionButton(
              '去选择',
              key: const ValueKey('import-local-source-button'),
              primary: true,
              icon: FLucideIcons.folderOpen,
              onPress: controller.toggle,
            ),
          ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '请导入纯 Rime 文件夹或 Rime 方案 .zip 压缩包，选择 .zip 压缩包后将自动解压。',
            style: dialogContext.theme.typography.body.sm,
          ),
          const SizedBox(height: 10),
          Text(
            '系统会自动过滤 build、sync、log 等运行目录。导入后的方案上限为 512 MB 和 10,000 个文件。'
            '${c.isMobile ? '手机端选取的 ZIP 文件另有 1 GB 上限。' : ''}',
            style: dialogContext.theme.typography.body.sm.copyWith(
              color: AppPalette.of(dialogContext).muted,
            ),
          ),
        ],
      ),
    ),
  );
}

void showChangelog(BuildContext context, AppController c, String body) {
  showFDialog<void>(
    context: context,
    builder: (context, _, animation) => AppDialog(
      title: c.changelogTitle!,
      animation: animation,
      actions: [
        ActionButton(
          AppStrings.close,
          primary: true,
          onPress: () => Navigator.pop(context),
        ),
      ],
      child: SizedBox(
        width: 560,
        child: SelectableText(
          body,
          style: context.theme.typography.body.sm.copyWith(
            fontFamily: 'monospace',
          ),
        ),
      ),
    ),
  );
}

class SchemePage extends StatelessWidget {
  const SchemePage({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final grid = HairlineGridSection(
      columnCount: 1,
      children: [
        if (c.deployWarning case final warning?)
          HairlineGridCell(
            child: StatusMessage(
              warning,
              icon: FLucideIcons.triangleAlert,
              color: warningColor(context),
            ),
          ),
        if (c.userWordsReport != null || c.userWordsReportError != null)
          UserWordsNotice(controller: c),
        if (c.info.platform != BridgePlatform.macOs)
          SchemeLibrarySections(controller: c),
        HairlineGridCell(
          child: Section(
            title: c.prefersLibjd ? '词库转换' : AppStrings.deploy,
            children: [
              if (c.packageError case final error?) ErrorMessage(error),
              if (c.schemeSyncError case final error?) ErrorMessage(error),
              if (!c.prefersLibjd)
                ValueRow(AppStrings.directory, c.activeSchemeDir),
              if (c.prefersLibjd)
                StatusMessage(c.isUsingLibjd ? '当前方案已转换' : '下载或导入方案后自动转换')
              else if (c.localStatusLine case final status?)
                StatusMessage(
                  '$status${c.localSchemaIds == null ? '' : ' ${c.localSchemaIds}'}',
                  icon: c.local!.deployed
                      ? FLucideIcons.circleCheck
                      : c.local!.installed
                      ? FLucideIcons.triangleAlert
                      : FLucideIcons.info,
                  color: c.local!.deployed
                      ? successColor(context)
                      : c.local!.installed
                      ? warningColor(context)
                      : null,
                ),
              ActionRow(
                children: [
                  if (c.canCancelDownload && !c.isManagingLibjd)
                    ActionButton(AppStrings.cancel, onPress: c.cancelDownload),
                  if (!c.prefersLibjd)
                    ActionButton(
                      c.isDeploying ? AppStrings.deploying : AppStrings.deploy,
                      icon: FLucideIcons.play,
                      tooltip: c.deployTooltip,
                      onPress: c.canDeploy ? c.deploy : null,
                    ),
                  ActionButton(
                    AppStrings.checkLocal,
                    icon: FLucideIcons.refreshCw,
                    onPress: c.busy ? null : c.refreshState,
                  ),
                  ActionButton(
                    AppStrings.openDirectory,
                    icon: FLucideIcons.folderOpen,
                    onPress: c.isAndroid || c.busy
                        ? null
                        : c.openActiveSchemeDirectory,
                  ),
                  if (!c.isMobile && !c.prefersLibjd)
                    ActionButton(
                      AppStrings.dictManager,
                      onPress: c.canOpenDictionaryManager
                          ? c.openDictionaryManager
                          : null,
                    ),
                ],
              ),
              if (c.installError case final error?) ErrorMessage(error),
              if (c.isInstalling || c.checkingStorage)
                InstallProgressView(
                  active: true,
                  progress: c.installProgress,
                  fraction: c.installFraction,
                  message: c.progress,
                ),
              if (!c.prefersLibjd && c.deploySteps.isNotEmpty)
                DeploySteps(controller: c),
              if (c.operationLogCount > 0)
                ActionRow(children: [OperationLogButton(controller: c)]),
            ],
          ),
        ),
        if (c.info.platform != BridgePlatform.macOs &&
            c.hasUsableBuild &&
            !c.usesLibjd(c.activeSchemeKey) &&
            (c.schemaSwitches.isNotEmpty || c.schemaSwitchError != null))
          HairlineGridCell(child: SchemaSwitchesSection(controller: c)),
        HairlineGridCell(
          child: const FTextField(
            hint: AppStrings.testInput,
            minLines: 3,
            maxLines: 5,
          ),
        ),
      ],
    );
    return AppPageBody(
      controller: c,
      page: AppPage.scheme,
      fullWidth: true,
      spacing: 0,
      children: [grid],
    );
  }
}

class SchemeLibrarySections extends StatefulWidget {
  const SchemeLibrarySections({super.key, required this.controller});
  final AppController controller;

  @override
  State<SchemeLibrarySections> createState() => _SchemeLibrarySectionsState();
}

class _SchemeLibrarySectionsState extends State<SchemeLibrarySections> {
  Future<List<BundledSchemeChoice>>? _bundled;
  late bool _storageReady;
  String? _addingBundled;
  String? _bundleError;

  void _resetBundled() {
    _storageReady = widget.controller.storageReady;
    _bundled = null;
  }

  Future<void> _addBundled(BundledSchemeChoice choice) async {
    if (_addingBundled != null || widget.controller.busy) return;
    setState(() {
      _addingBundled = choice.packageKey;
      _bundleError = null;
    });
    try {
      await widget.controller.addBundledScheme(choice);
    } catch (error) {
      if (mounted) setState(() => _bundleError = errorText(error));
    } finally {
      if (mounted) setState(() => _addingBundled = null);
    }
  }

  @override
  void initState() {
    super.initState();
    _resetBundled();
    widget.controller.addListener(_onControllerChanged);
    _onControllerChanged();
  }

  @override
  void didUpdateWidget(covariant SchemeLibrarySections oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _resetBundled();
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _onControllerChanged();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (widget.controller.isAndroid &&
        widget.controller.storageReady != _storageReady) {
      setState(_resetBundled);
    }
    if (!widget.controller.hasPendingSchemaSelectionPrompt) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final prompt = widget.controller.takePendingSchemaSelectionPrompt();
      if (prompt == null) return;
      unawaited(
        showPackageSchemaSelection(
          context,
          widget.controller,
          prompt.packageKey,
          activateOnConfirm: prompt.activateOnConfirm,
          convert: prompt.convert,
        ),
      );
    });
  }

  Future<void> _activate(String key) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await widget.controller.activateSchemePackage(key);
  }

  Widget _package(String key) => SchemePackageRow(
    controller: widget.controller,
    schemeKey: key,
    showSource: false,
    onActivate: () => _activate(key),
  );

  void _showAddSchemes() {
    final c = widget.controller;
    final pageContext = context;
    showFDialog<void>(
      context: pageContext,
      builder: (dialogContext, _, animation) => ListenableBuilder(
        listenable: c,
        builder: (_, _) {
          final optional = _addonCells(dialogContext, c, compact: true);
          final hidden = {
            ...schemes.keys,
            ...optional.keys,
            for (final package in c.installedPackages) package.schemeKey,
          }.where(c.isSchemeHidden);
          final remembered = c.rememberedGitSchemes.where(
            (package) => c.installedPackageFor(package.schemeKey) == null,
          );
          void open(VoidCallback action) {
            Navigator.pop(dialogContext);
            action();
          }

          return AppDialog(
            title: '添加方案',
            animation: animation,
            constraints: const BoxConstraints(minWidth: 280, maxWidth: 720),
            actions: [
              ActionButton(
                AppStrings.close,
                onPress: () => Navigator.pop(dialogContext),
              ),
            ],
            child: Column(
              key: const ValueKey('scheme-add-menu'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                const EyebrowLabel('自行导入'),
                ActionRow(
                  children: [
                    ActionButton(
                      '导入本地方案',
                      key: const ValueKey('add-local-scheme'),
                      icon: FLucideIcons.folderOpen,
                      onPress: c.busy
                          ? null
                          : () => open(
                              () =>
                                  _showLocalSchemeImportDialog(pageContext, c),
                            ),
                    ),
                    ActionButton(
                      '从 Git 添加',
                      key: const ValueKey('add-custom-scheme'),
                      icon: FLucideIcons.gitBranch,
                      onPress: c.busy
                          ? null
                          : () =>
                                open(() => showGitSchemeDialog(pageContext, c)),
                    ),
                  ],
                ),
                if (hidden.isNotEmpty) ...[
                  const EyebrowLabel('已隐藏方案'),
                  ActionRow(
                    children: [
                      for (final key in hidden)
                        ActionButton(
                          c.packageDisplayName(key),
                          key: ValueKey('add-hidden-scheme-$key'),
                          icon: FLucideIcons.eye,
                          onPress: c.busy
                              ? null
                              : () => c.setSchemeHidden(key, false),
                        ),
                    ],
                  ),
                ],
                if (remembered.isNotEmpty) ...[
                  const EyebrowLabel('已保存的 Git 来源'),
                  ActionRow(
                    children: [
                      for (final package in remembered)
                        ActionButton(
                          package.displayName ?? package.schemeKey,
                          key: ValueKey(
                            'add-remembered-git-scheme-${package.schemeKey}',
                          ),
                          icon: FLucideIcons.gitBranch,
                          onPress: c.busy
                              ? null
                              : () => open(
                                  () => showGitSchemeDialog(
                                    pageContext,
                                    c,
                                    existing: package,
                                  ),
                                ),
                        ),
                    ],
                  ),
                ],
                const EyebrowLabel('可选方案'),
                HairlineGridSection(
                  key: const ValueKey('addon-schemes'),
                  minCellWidth: 248,
                  children: [
                    for (final entry in optional.entries)
                      if (!c.isSchemeHidden(entry.key)) entry.value,
                  ],
                ),
                const EyebrowLabel('方案维护'),
                ActionRow(
                  children: [
                    _SchemeSource(controller: c),
                    ActionButton(
                      AppStrings.checkUpdate,
                      key: const ValueKey('scheme-update-button'),
                      icon: FLucideIcons.refreshCw,
                      onPress: c.busy || c.schemeUpdatesLoading
                          ? null
                          : c.refreshSchemeUpdates,
                    ),
                    ActionButton(
                      AppStrings.checkLocal,
                      key: const ValueKey('input-check-local-button'),
                      icon: FLucideIcons.refreshCw,
                      onPress: c.busy ? null : c.refreshState,
                    ),
                    ActionButton(
                      '清理残留文件',
                      icon: FLucideIcons.trash2,
                      onPress: c.busy
                          ? null
                          : () =>
                                open(() => showPackageOrphans(pageContext, c)),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<List<BundledSchemeChoice>>(
        future: _bundled ??= widget.controller.listBundledSchemes(),
        builder: (context, result) => _library(context, result),
      );

  Widget _library(
    BuildContext context,
    AsyncSnapshot<List<BundledSchemeChoice>> result,
  ) {
    final c = widget.controller;
    final xmjdScheme = c.schemeFamily == 'xmjd'
        ? c.scheme
        : c.activeSchemeKey == 'xmjd-feiding'
        ? 'xmjd-feiding'
        : 'xmjd';
    String visibleKey(String key) =>
        xmjdVariantSchemes.containsKey(key) ? xmjdScheme : key;
    final installedAddons = {
      if (c.addon?.installed == true) 'easy_en',
      if (c.wanxiang?.installed == true) 'wanxiang',
      for (final entry in c.rimeAddons.entries)
        if (entry.value.installed) entry.key,
      for (final pkg in c.isolatedPackages)
        if (c.rimeAddons.containsKey(pkg.packageKey) ||
            pkg.packageKey == 'wanxiang')
          pkg.packageKey,
    };
    final addons = _addonCells(context, c, keys: installedAddons);
    final accountPackages = {
      if (c.accountUser != null)
        for (final p in c.cloudPackages)
          if (p['schemeKey'] is String && p['id'] is String)
            p['schemeKey'] as String: p,
    };
    final schemeKeys = <String>{
      for (final key in schemes.keys) visibleKey(key),
      for (final pkg in c.installedPackages) visibleKey(pkg.schemeKey),
      ...addons.keys,
      ...accountPackages.keys.map(visibleKey),
    };
    final activeKey = visibleKey(c.activeSchemeKey);
    final downloaded = {
      for (final package in c.installedPackages)
        if (package.hasPackageZip) visibleKey(package.schemeKey),
      for (final package in c.isolatedPackages) visibleKey(package.packageKey),
      ...addons.keys,
      if (c.activeSchemeDownloaded || c.isUsingLibjd) activeKey,
    };
    final ordered = {
      if (schemeKeys.contains(activeKey) && downloaded.contains(activeKey))
        activeKey,
      ...schemeKeys.where(downloaded.contains),
      ...schemeKeys,
    }.where((key) => !c.isSchemeHidden(key));
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: MediaQuery.sizeOf(context).width >= 720 ? 20 : 0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardShelf(
            id: 'scheme',
            title: '方案库',
            noun: '方案',
            action: ActionButton(
              '添加方案',
              key: const ValueKey('add-scheme-button'),
              compact: true,
              primary: true,
              icon: FLucideIcons.plus,
              onPress: _showAddSchemes,
            ),
            children: [
              for (final key in ordered)
                _ShelfCard(
                  key: ValueKey('shelf-scheme-$key'),
                  active: key == activeKey && c.hasUsableBuild,
                  child:
                      addons[key] ??
                      (accountPackages.containsKey(key) &&
                              !schemes.containsKey(key) &&
                              c.installedPackageFor(key) == null
                          ? _accountPackage(accountPackages[key]!)
                          : _package(key)),
                ),
              for (final choice in result.data ?? const <BundledSchemeChoice>[])
                if (!schemeKeys.contains(choice.packageKey))
                  _ShelfCard(
                    key: ValueKey('shelf-scheme-${choice.packageKey}'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 9,
                      children: [
                        _CardStamp(label: choice.name.characters.first),
                        Text(
                          choice.name,
                          style: context.theme.typography.body.lg.copyWith(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const EyebrowLabel('应用内置'),
                        ActionButton(
                          _addingBundled == choice.packageKey
                              ? AppStrings.installing
                              : '添加',
                          icon: FLucideIcons.plus,
                          onPress: c.busy || _addingBundled != null
                              ? null
                              : () => _addBundled(choice),
                        ),
                      ],
                    ),
                  ),
            ],
          ),
          if (c.showModelLibrary) ...[
            const SizedBox(height: 22),
            _ModelsSection(controller: c),
          ],
          if (result.hasError && result.connectionState == ConnectionState.done)
            ActionRow(
              children: [
                ErrorMessage(errorText(result.error!)),
                ActionButton(
                  '重试加载内置方案',
                  key: const ValueKey('retry-bundled-schemes'),
                  icon: FLucideIcons.refreshCw,
                  onPress: () => setState(_resetBundled),
                ),
              ],
            ),
          if (_bundleError case final error?) ErrorMessage(error),
          if (c.schemeUpdatesLoading) const FProgress(),
          if (c.installError != null ||
              c.schemeSyncError != null ||
              c.packageError != null ||
              (c.canCancelDownload && !c.isManagingLibjd))
            Padding(
              key: const ValueKey('scheme-library-status'),
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  for (final error in {
                    c.installError,
                    c.schemeSyncError,
                    c.packageError,
                  }.nonNulls)
                    ErrorMessage(error),
                  if (c.canCancelDownload && !c.isManagingLibjd)
                    ActionButton(AppStrings.cancel, onPress: c.cancelDownload),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _accountPackage(Map<String, dynamic> package) {
    final c = widget.controller;
    final key = package['schemeKey'] as String;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        const EyebrowLabel('账号方案'),
        Text(
          c.packageDisplayName(key),
          style: context.theme.typography.body.lg.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        ActionButton(
          AppStrings.download,
          icon: FLucideIcons.download,
          onPress: c.busy
              ? null
              : () => showCloudPackageTransfer(
                  context,
                  c,
                  schemeKey: key,
                  packageId: package['id'] as String,
                  totalBytes: (package['size'] as num?)?.toInt() ?? 0,
                ),
        ),
      ],
    );
  }
}

class _CardShelf extends StatefulWidget {
  const _CardShelf({
    required this.id,
    required this.title,
    required this.noun,
    this.action,
    required this.children,
  });
  final String id;
  final String title;
  final String noun;
  final Widget? action;
  final List<Widget> children;

  @override
  State<_CardShelf> createState() => _CardShelfState();
}

class _CardShelfState extends State<_CardShelf> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final width = bounds.maxWidth;
      final cardWidth = width < 700
          ? 198.0
          : (width * .244).clamp(210.0, 278.0);
      const gap = 12.0;
      final maxOffset =
          ((cardWidth + gap) * widget.children.length - gap - width).clamp(
            0.0,
            double.infinity,
          );
      Widget arrow(int dir) => AnimatedBuilder(
        animation: _scroll,
        builder: (_, _) {
          final offset = _scroll.hasClients ? _scroll.offset : 0.0;
          final enabled = dir < 0 ? offset > 1 : offset < maxOffset - 1;
          final label = '${dir < 0 ? '上一组' : '下一组'}${widget.noun}';
          return IconButton(
            key: ValueKey('${widget.id}-${dir < 0 ? 'previous' : 'next'}'),
            tooltip: label,
            visualDensity: VisualDensity.compact,
            onPressed: enabled
                ? () {
                    final target = (_scroll.offset + dir * width * .75).clamp(
                      0.0,
                      _scroll.position.maxScrollExtent,
                    );
                    if (MediaQuery.disableAnimationsOf(context)) {
                      _scroll.jumpTo(target);
                    } else {
                      _scroll.animateTo(
                        target,
                        duration: const Duration(milliseconds: 210),
                        curve: Curves.easeOut,
                      );
                    }
                  }
                : null,
            icon: Icon(
              dir < 0 ? FLucideIcons.chevronLeft : FLucideIcons.chevronRight,
              size: 18,
            ),
          );
        },
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (width < MediaQuery.textScalerOf(context).scale(230))
            Column(
              key: ValueKey('${widget.id}-toolbar'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    widget.title,
                    style: context.theme.typography.display.sm.copyWith(
                      fontSize: width < 700 ? 21 : 24,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [?widget.action, arrow(-1), arrow(1)],
                ),
              ],
            )
          else
            Row(
              key: ValueKey('${widget.id}-toolbar'),
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      widget.title,
                      style: context.theme.typography.display.sm.copyWith(
                        fontSize: width < 700 ? 21 : 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                ?widget.action,
                arrow(-1),
                arrow(1),
              ],
            ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            key: ValueKey('${widget.id}-shelf'),
            primary: false,
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: gap,
              children: [
                for (final card in widget.children)
                  SizedBox(
                    key: ValueKey(card.key),
                    width: cardWidth,
                    child: card,
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

class _ShelfCard extends StatelessWidget {
  const _ShelfCard({super.key, required this.child, this.active = false});
  final Widget child;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = ChromeAccent.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 152),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: active
            ? Color.alphaBlend(accent.withValues(alpha: .06), palette.surface)
            : palette.surface,
        border: Border.all(
          color: active
              ? Color.lerp(accent, palette.hairline, .4)!
              : palette.hairline,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: child,
    );
  }
}

class _CardStamp extends StatelessWidget {
  const _CardStamp({this.label, this.icon, this.child});
  final String? label;
  final IconData? icon;
  final Widget? child;
  @override
  Widget build(BuildContext context) {
    final accent = ChromeAccent.of(context);
    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          accent.withValues(alpha: .12),
          AppPalette.of(context).surface,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child:
          child ??
          (icon == null
              ? Text(
                  label!,
                  style: context.theme.typography.body.lg.copyWith(
                    color: AppPalette.of(context).ink,
                    fontWeight: FontWeight.w700,
                  ),
                )
              : Icon(icon, size: 20, color: accent)),
    );
  }
}

class _SchemeCardMenu extends StatefulWidget {
  const _SchemeCardMenu({super.key, required this.builder});

  final Widget Function(BuildContext, FPopoverController) builder;

  @override
  State<_SchemeCardMenu> createState() => _SchemeCardMenuState();
}

class _SchemeCardMenuState extends State<_SchemeCardMenu>
    with SingleTickerProviderStateMixin {
  late final _popover = FPopoverController(vsync: this);

  @override
  void dispose() {
    _popover.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onSecondaryTap: _popover.show,
    child: widget.builder(context, _popover),
  );
}

class _SchemeMoreButton extends StatelessWidget {
  const _SchemeMoreButton({required this.onPress});

  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) => FTooltip(
    longPress: false,
    tipBuilder: (_, _) => const Text('更多操作'),
    child: FButton.icon(
      variant: FButtonVariant.outline,
      onPress: onPress,
      style: FButtonStyleDelta.delta(
        decoration: FVariants.all(
          ShapeDecoration(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(999),
              side: BorderSide(
                color: AppPalette.of(context).hairline,
                width: 1.5,
              ),
            ),
          ),
        ),
        iconContentStyle: FButtonIconContentStyleDelta.delta(
          constraints: switch (context.platformVariant) {
            .android ||
            .iOS => const BoxConstraints(minWidth: 48, minHeight: 48),
            _ => null,
          },
        ),
      ),
      child: const Icon(FLucideIcons.ellipsis, semanticLabel: '更多操作'),
    ),
  );
}

FItem _hideSchemeMenuItem(
  AppController controller,
  String schemeKey,
  FPopoverController popover,
) => FItem(
  key: ValueKey('hide-scheme-$schemeKey'),
  title: const Text('隐藏方案'),
  subtitle: Text(
    controller.isSchemeDeployed(schemeKey) ? '已部署的方案不能隐藏' : '可从「添加方案」恢复',
  ),
  prefix: const Icon(FLucideIcons.eyeOff),
  enabled: controller.canHideScheme(schemeKey),
  onPress: controller.canHideScheme(schemeKey)
      ? () {
          popover.hide();
          controller.setSchemeHidden(schemeKey, true);
        }
      : null,
);

class _SchemeCardHeader extends StatelessWidget {
  const _SchemeCardHeader({required this.metadata, required this.heading});

  final Widget metadata;
  final Widget heading;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28),
        child: metadata,
      ),
      const SizedBox(height: 4),
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Align(alignment: Alignment.centerLeft, child: heading),
      ),
    ],
  );
}

class SchemePackageRow extends StatelessWidget {
  const SchemePackageRow({
    super.key,
    required this.controller,
    required this.schemeKey,
    this.onActivate,
    this.compact = false,
    this.showSource = true,
  });
  final AppController controller;
  final String schemeKey;
  final VoidCallback? onActivate;
  final bool compact;
  final bool showSource;

  @override
  Widget build(BuildContext context) =>
      _SchemeCardMenu(key: ValueKey(schemeKey), builder: _build);

  Future<void> _confirmCacheRelease(
    BuildContext context,
    String label,
    BigInt bytes, {
    required bool imeJd,
  }) async {
    final confirmed = await showFDialog<bool>(
      context: context,
      builder: (context, _, animation) => AppDialog(
        title: label,
        animation: animation,
        actions: [
          ActionButton(
            AppStrings.cancel,
            onPress: () => Navigator.pop(context, false),
          ),
          ActionButton(
            '确认释放',
            primary: true,
            onPress: () => Navigator.pop(context, true),
          ),
        ],
        child: Text(
          '${controller.packageDisplayName(schemeKey)}可释放 ${formatLogBytes(bytes)}。'
          '此次释放仅涉及可重新生成的文件。'
          '${imeJd ? '切换到 ime-jd 后可重新转换词库。' : '下次在 App 中启用方案时将重新部署。'}',
        ),
      ),
    );
    if (confirmed == true) {
      await controller.releasePackageCache(schemeKey, imeJd: imeJd);
    }
  }

  Widget _build(BuildContext context, FPopoverController menu) {
    final c = controller;
    final palette = AppPalette.of(context);
    final desktop = MediaQuery.sizeOf(context).width >= 720;
    final mobile = c.isMobile;
    final package = c.installedPackageFor(schemeKey);
    final version = package == null
        ? c.latestSchemeVersionFor(schemeKey)
        : package.version?.trim();
    final isLocal = c.isLocalScheme(schemeKey);
    final update = c.schemeUpdateFor(schemeKey);
    final active = package?.active == true;
    final buildCache = active
        ? BigInt.zero
        : package?.buildCacheBytes ?? BigInt.zero;
    final imeJdCache = c.prefersLibjd
        ? BigInt.zero
        : package?.imeJdCacheBytes ?? BigInt.zero;
    final cacheBytes = buildCache + imeJdCache;
    final cacheSize = cacheBytes > BigInt.zero
        ? Text(
            '可释放 ${formatLogBytes(cacheBytes)}',
            style: context.theme.typography.body.sm.copyWith(
              color: palette.muted,
              fontSize: mobile ? 12 : 13,
            ),
          )
        : null;
    final local = c.local;
    final checksCurrentPackage =
        local?.installedScheme == null || local?.installedScheme == schemeKey;
    final inUse = c.prefersLibjd
        ? c.isUsingLibjd && c.activeSchemeKey == schemeKey
        : active && package!.inUse && checksCurrentPackage && c.hasUsableBuild;
    if ((package == null || !package.hasPackageZip) &&
        c.shouldFetchRemoteSchemeLogo(schemeKey)) {
      unawaited(c.ensureRemoteSchemeLogo(schemeKey));
    }
    final hasLogo = c.effectiveSchemeLogoPath(schemeKey) != null;
    final legacyDownload =
        active && !isLocal && !package!.hasPackageZip && update == null;
    final deployLabel = c.hasPackageDeployProgress
        ? c.packageDeployLabel(schemeKey)
        : c.isDeploying && c.deployingSchemeKey == schemeKey
        ? AppStrings.deploying
        : null;
    final deploying =
        deployLabel == AppStrings.packageDeploying ||
        deployLabel == AppStrings.deploying;
    final installing = c.installingSchemeKey == schemeKey;
    final changelogBody = schemeKey == 'keytao' ? c.changelogBody : null;
    final failures = c.deploySteps.where(
      (step) => step.state == DeployStepState.failed,
    );
    final hasPackageFailure = failures.any((step) => step.packageKey != null);
    final failedDeploySteps = failures.where(
      (step) =>
          step.packageKey == schemeKey ||
          step.packageKey == 'builtin/$schemeKey' ||
          (active && !hasPackageFailure && step.packageKey == null),
    );
    final deployFailed = failedDeploySteps.isNotEmpty;
    final needsDeploy =
        active &&
        !c.prefersLibjd &&
        !c.isDeploying &&
        (deployFailed || (checksCurrentPackage && local?.deployed == false));
    final installingDownload = installing && !c.isImportingLibjd;
    final installPercent = c.installProgress?.percent;
    final actions = ActionRow(
      keepPairTogether: mobile && !compact,
      children: [
        if (schemeKey == 'keytao' && showSource) _SchemeSource(controller: c),
        if (update != null && !installingDownload)
          ActionButton(
            '更新',
            compact: mobile && !compact,
            primary: !needsDeploy,
            icon: FLucideIcons.arrowUpCircle,
            onPress: c.busy ? null : () => c.updateSchemePackage(schemeKey),
          ),
        if (installingDownload)
          ActionButton(
            c.canCancelDownload
                ? (installPercent != null && installPercent > 0
                      ? '${AppStrings.cancel} $installPercent%'
                      : AppStrings.cancel)
                : (installPercent != null && installPercent > 0
                      ? '${AppStrings.installing} $installPercent%'
                      : AppStrings.installing),
            compact: mobile && !compact,
            icon: c.canCancelDownload ? FLucideIcons.x : null,
            onPress: c.canCancelDownload ? c.cancelDownload : null,
          )
        else if (deployLabel != null)
          ActionButton(deployLabel, primary: true, compact: mobile && !compact)
        else if (!isLocal && package == null)
          ActionButton(
            '下载',
            compact: mobile && !compact,
            primary: false,
            icon: FLucideIcons.download,
            onPress: c.busy ? null : () => c.installSchemePackage(schemeKey),
          )
        else if (mobile && inUse)
          const _InUseLabel()
        else if (package != null && (active || package.hasPackageZip))
          ActionButton(
            inUse
                ? '使用中'
                : needsDeploy
                ? AppStrings.deploy
                : '使用',
            primary: !inUse && (needsDeploy || update == null),
            compact: mobile && !compact,
            success: inUse,
            icon: inUse ? FLucideIcons.check : FLucideIcons.play,
            onPress: c.busy || inUse
                ? null
                : needsDeploy
                ? () => c.deploy(schemeKey: schemeKey)
                : onActivate ?? () => c.activateSchemePackage(schemeKey),
          )
        else if (package != null && !isLocal)
          ActionButton(
            '下载',
            compact: mobile && !compact,
            icon: FLucideIcons.download,
            onPress: c.busy ? null : () => c.downloadSchemePackage(schemeKey),
          ),
        if (!isLocal || package != null)
          FPopoverMenu(
            control: FPopoverControl.managed(controller: menu),
            menuAnchor: Alignment.topRight,
            childAnchor: Alignment.bottomRight,
            menuBuilder: (_, popover, _) => [
              FItemGroup(
                children: [
                  if (changelogBody != null)
                    FItem(
                      title: const Text(AppStrings.changelog),
                      prefix: const Icon(FLucideIcons.scrollText),
                      onPress: () {
                        popover.hide();
                        showChangelog(context, c, changelogBody);
                      },
                    ),
                  if ((schemeRepositoryUrls[schemeKey] ?? package?.git?.repoUrl)
                      case final url?)
                    FItem(
                      title: const Text('仓库地址'),
                      prefix: const Icon(FLucideIcons.externalLink),
                      enabled: true,
                      onPress: () {
                        popover.hide();
                        c.open(url);
                      },
                    ),
                  if (package != null) ...[
                    if (package.git != null ||
                        schemeRepositoryUrls.containsKey(schemeKey))
                      _checkSchemeUpdateItem(c, schemeKey, popover),
                    if (legacyDownload)
                      FItem(
                        title: const Text('下载'),
                        prefix: const Icon(FLucideIcons.download),
                        onPress: c.busy
                            ? null
                            : () {
                                popover.hide();
                                c.downloadSchemePackage(schemeKey);
                              },
                      ),
                    if (active && !c.prefersLibjd)
                      FItem(
                        title: const Text('重新部署'),
                        prefix: const Icon(FLucideIcons.refreshCw),
                        onPress: c.canDeploy
                            ? () {
                                popover.hide();
                                c.deploy(schemeKey: schemeKey);
                              }
                            : null,
                      ),
                    if (!c.prefersLibjd &&
                        (deployFailed ||
                            c.packageDeployError(schemeKey) != null))
                      FItem(
                        title: Text(isLocal ? '修复并重新部署' : '备份并重下修复'),
                        prefix: const Icon(FLucideIcons.wrench),
                        onPress: c.busy
                            ? null
                            : () {
                                popover.hide();
                                c.repairSchemePackage(schemeKey);
                              },
                      ),
                    if (!c.prefersLibjd || package.hasPackageZip)
                      FItem(
                        title: Text(
                          c.prefersLibjd
                              ? selectConversionSchemaLabel
                              : AppStrings.selectSchemas,
                        ),
                        prefix: const Icon(FLucideIcons.listChecks),
                        onPress: c.busy
                            ? null
                            : () {
                                popover.hide();
                                showPackageSchemaSelection(
                                  context,
                                  c,
                                  schemeKey,
                                  convert: c.prefersLibjd,
                                );
                              },
                      ),
                    if (!c.isMobile)
                      FItem(
                        title: const Text('打开方案目录'),
                        prefix: const Icon(FLucideIcons.folderOpen),
                        onPress: () {
                          popover.hide();
                          c.openSchemeDirectory(schemeKey);
                        },
                      ),
                    if (!c.prefersLibjd && c.showModelLibrary)
                      _schemaModelMenuItem(context, c, schemeKey, popover),
                    if (package.supportsUserWords)
                      FItem(
                        title: const Text('自造词'),
                        prefix: const Icon(FLucideIcons.bookOpen),
                        onPress: c.busy
                            ? null
                            : () {
                                popover.hide();
                                openUserWords(context, c, schemeKey: schemeKey);
                              },
                      ),
                    if (active && c.accountUser != null)
                      FItem(
                        title: const Text('上传'),
                        prefix: const Icon(FLucideIcons.upload),
                        enabled: !c.busy && package.hasPackageZip,
                        onPress: c.busy || !package.hasPackageZip
                            ? null
                            : () {
                                popover.hide();
                                showCloudPackageTransfer(
                                  context,
                                  c,
                                  schemeKey: schemeKey,
                                );
                              },
                      ),
                    if (package.git != null) ...[
                      FItem(
                        title: const Text('同步更新'),
                        prefix: const Icon(FLucideIcons.download),
                        onPress: c.busy
                            ? null
                            : () {
                                popover.hide();
                                c.downloadSchemePackage(schemeKey);
                              },
                      ),
                      FItem(
                        title: const Text('配置 Git 来源'),
                        prefix: const Icon(FLucideIcons.slidersHorizontal),
                        onPress: c.busy
                            ? null
                            : () {
                                popover.hide();
                                showGitSchemeDialog(
                                  context,
                                  c,
                                  existing: package,
                                );
                              },
                      ),
                    ] else if (isLocal)
                      FItem(
                        title: const Text('重新导入'),
                        prefix: const Icon(FLucideIcons.folderOpen),
                        onPress: c.busy
                            ? null
                            : () {
                                popover.hide();
                                _showLocalSchemeImportDialog(
                                  context,
                                  c,
                                  schemeKey: schemeKey,
                                );
                              },
                      ),
                    if (c.accountUser != null)
                      FItem(
                        title: const Text('随账号同步'),
                        semanticsChecked: c.syncedSchemes.contains(schemeKey),
                        suffix: c.syncedSchemes.contains(schemeKey)
                            ? const Icon(FLucideIcons.check)
                            : null,
                        onPress: c.busy
                            ? null
                            : () {
                                popover.hide();
                                c.setSchemeAccountSync(
                                  schemeKey,
                                  !c.syncedSchemes.contains(schemeKey),
                                );
                              },
                      ),
                    for (final (imeJd, bytes, label) in [
                      (false, buildCache, '释放编译缓存'),
                      (true, imeJdCache, '释放 ime-jd 词典'),
                    ])
                      if (bytes > BigInt.zero)
                        FItem(
                          title: Text(label),
                          suffix: Text(formatLogBytes(bytes)),
                          onPress: c.busy
                              ? null
                              : () {
                                  popover.hide();
                                  _confirmCacheRelease(
                                    context,
                                    label,
                                    bytes,
                                    imeJd: imeJd,
                                  );
                                },
                        ),
                    FItem(
                      title: const Text(AppStrings.uninstall),
                      variant: FItemVariant.destructive,
                      prefix: const Icon(FLucideIcons.trash2),
                      enabled: !c.busy,
                      onPress: c.busy
                          ? null
                          : () {
                              popover.hide();
                              c.removeSchemePackage(schemeKey);
                            },
                    ),
                  ],
                  if (!isLocal && schemeKey != 'keytao')
                    _hideSchemeMenuItem(c, schemeKey, popover),
                ],
              ),
            ],
            builder: (_, popover, _) =>
                _SchemeMoreButton(onPress: popover.toggle),
          ),
      ],
    );
    final name = c.packageDisplayName(schemeKey);
    const xmjdVariants = {'xmjd': '顶功', 'xmjd-feiding': '非顶'};
    final xmjdVariant = xmjdVariants[schemeKey];
    Widget titleButton(VoidCallback onPress) => Semantics(
      selected: c.scheme == schemeKey,
      hint: xmjdVariant == null ? null : '切换顶功或非顶',
      child: FButton(
        variant: FButtonVariant.ghost,
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.start,
        style: const FButtonStyleDelta.delta(
          contentStyle: FButtonContentStyleDelta.delta(
            padding: EdgeInsetsGeometryDelta.value(EdgeInsets.zero),
          ),
        ),
        onPress: c.busy ? null : onPress,
        onSecondaryPress: menu.show,
        suffix: xmjdVariant == null
            ? null
            : const Icon(FLucideIcons.chevronDown, size: 14),
        child: Flexible(
          child: Text(
            xmjdVariant != null && package?.displayName == null
                ? schemes['xmjd']!
                : name,
            semanticsLabel: name,
            maxLines: mobile ? 1 : null,
            overflow: mobile ? TextOverflow.ellipsis : null,
            style: context.theme.typography.body.sm.copyWith(
              fontSize: 17,
              height: 1.1,
              fontWeight: FontWeight.w700,
              letterSpacing: compact ? 0 : -.34,
            ),
          ),
        ),
      ),
    );
    final title = xmjdVariant == null
        ? titleButton(() => c.selectScheme(schemeKey))
        : FPopoverMenu(
            menuAnchor: Alignment.topLeft,
            childAnchor: Alignment.bottomLeft,
            menuBuilder: (_, popover, _) => [
              FItemGroup(
                enabled: !c.busy,
                children: [
                  for (final MapEntry(key: key, value: label)
                      in xmjdVariants.entries)
                    FItem(
                      title: Text(label),
                      semanticsChecked: key == schemeKey,
                      suffix: key == schemeKey
                          ? const Icon(FLucideIcons.check)
                          : null,
                      onPress: () {
                        popover.hide();
                        if (key != schemeKey) c.selectScheme(key);
                      },
                    ),
                ],
              ),
            ],
            builder: (_, popover, _) => titleButton(popover.toggle),
          );
    final state =
        !c.prefersLibjd && !c.isDeploying && (deployFailed || needsDeploy)
        ? AppBadge(
            deployFailed
                ? AppStrings.deployFailed
                : c.autoDeployQueued && active
                ? AppStrings.packageDeployQueued
                : AppStrings.pendingDeploy,
            background: deployFailed
                ? palette.error.withValues(alpha: .12)
                : null,
            foreground: deployFailed ? palette.error : null,
          )
        : c.prefersLibjd &&
              package?.hasPackageZip == true &&
              !inUse &&
              update == null
        ? AppBadge(c.usesImportedLibjd(schemeKey) ? '已转换' : '待转换')
        : !inUse && deployLabel == null && update != null
        ? StatusPill('可更新', color: ChromeAccent.of(context))
        : null;
    final metadata = Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ?cacheSize,
        if (version != null && version.isNotEmpty)
          Text(
            version,
            style: context.theme.typography.body.sm.copyWith(
              color: palette.muted,
            ),
          ),
        if (package == null && schemeAssets[schemeKey] != null)
          Text(
            schemeAssets[schemeKey]!,
            style: context.theme.typography.body.sm.copyWith(
              color: palette.muted,
            ),
          ),
        if (update != null)
          Text(
            '→ ${update.latestVersion}',
            style: context.theme.typography.body.sm.copyWith(
              color: palette.muted,
            ),
          ),
        if (compact && state != null) state,
      ],
    );
    final heading = compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                spacing: 8,
                children: [
                  if (hasLogo)
                    SchemaLogo(
                      controller: c,
                      size: 24,
                      schemeKey: schemeKey,
                      appLogoFallback: false,
                    ),
                  Flexible(child: title),
                ],
              ),
              metadata,
            ],
          )
        : Row(
            spacing: 6,
            children: [
              Flexible(child: title),
              if (!mobile) ?state,
            ],
          );
    return Column(
      key: ValueKey('scheme-package-$schemeKey'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (compact)
          heading
        else
          _SchemeCardHeader(
            heading: heading,
            metadata: Row(
              children: [
                _CardStamp(
                  label: name.characters.first,
                  child: hasLogo
                      ? SchemaLogo(
                          controller: c,
                          size: 28,
                          schemeKey: schemeKey,
                          appLogoFallback: false,
                        )
                      : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      ?cacheSize,
                      if (version != null && version.isNotEmpty)
                        Text(
                          version,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.theme.typography.body.sm.copyWith(
                            color: inUse && !mobile
                                ? palette.successForeground
                                : palette.muted,
                            fontSize: mobile ? 12 : 13,
                            fontWeight: inUse && !mobile
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      if (update != null)
                        Text(
                          '→ ${update.latestVersion}',
                          style: context.theme.typography.body.sm.copyWith(
                            color: palette.muted,
                            fontSize: mobile ? 12 : 13,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (!compact && (package?.git != null || isLocal))
          Text(
            package?.git != null ? 'Git' : '本地',
            style: context.theme.typography.body.xs.copyWith(
              color: palette.muted,
            ),
          ),
        SizedBox(height: mobile ? 6 : 10),
        if (!compact && !desktop && !mobile && active && !showSource)
          Row(
            spacing: 8,
            children: [
              for (final action in actions.children)
                if (action is ActionButton)
                  Expanded(child: action)
                else
                  SizedBox(width: 44, child: action),
            ],
          )
        else
          actions,
        if (mobile && !compact && state != null) ...[
          const SizedBox(height: 6),
          Align(alignment: Alignment.centerLeft, child: state),
        ],
        if (c.packageDeployError(schemeKey) case final error?) ...[
          const SizedBox(height: 8),
          ErrorMessage(error),
        ],
        if (!deploying && c.packageDeployError(schemeKey) == null)
          for (final step in failedDeploySteps) ...[
            const SizedBox(height: 8),
            ErrorMessage(step.message),
          ],
        if (installing && c.isImportingLibjd) ...[
          const SizedBox(height: 8),
          InstallProgressView(
            active: true,
            progress: c.installProgress,
            fraction: c.installFraction,
            message: c.progress,
          ),
        ] else if (c.scheme == schemeKey && c.releaseLoading) ...[
          const SizedBox(height: 8),
          const FProgress(),
        ],
        if (c.scheme == schemeKey && c.releaseError != null) ...[
          const SizedBox(height: 8),
          ErrorMessage(c.releaseError!),
        ],
      ],
    );
  }
}

class _InUseLabel extends StatelessWidget {
  const _InUseLabel();

  @override
  Widget build(BuildContext context) => Text(
    '使用中',
    style: context.theme.typography.body.xs.copyWith(
      color: AppPalette.of(context).muted,
      fontWeight: FontWeight.w600,
    ),
  );
}

class _SchemeSource extends StatelessWidget {
  const _SchemeSource({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Semantics(
      key: const ValueKey('scheme-source'),
      label: '下载来源',
      enabled: !c.busy,
      child: FPopoverMenu(
        menuAnchor: Alignment.topRight,
        childAnchor: Alignment.bottomRight,
        menuBuilder: (_, popover, _) => [
          FItemGroup(
            enabled: !c.busy,
            children: [
              for (final entry in downloadSources.entries)
                FItem(
                  title: Text(entry.value),
                  semanticsChecked: c.source == entry.key,
                  suffix: c.source == entry.key
                      ? const Icon(FLucideIcons.check)
                      : null,
                  onPress: c.busy
                      ? null
                      : () {
                          popover.hide();
                          c.selectSource(entry.key);
                        },
                ),
            ],
          ),
        ],
        builder: (_, popover, _) => FButton(
          variant: FButtonVariant.ghost,
          mainAxisSize: MainAxisSize.min,
          onPress: popover.toggle,
          child: Flexible(
            child: Text(
              '来源 · ${downloadSources[c.source] ?? c.source}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }
}

class SchemeSelection extends StatelessWidget {
  const SchemeSelection({super.key, required this.controller});
  final AppController controller;
  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 560 ? 4 : 2;
            final width = (constraints.maxWidth - (columns - 1) * 8) / columns;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final entry in schemes.entries)
                  SizedBox(
                    width: width,
                    child: FTooltip(
                      tipBuilder: (_, _) => Text(
                        !c.isAndroid && c.schemeFamily == entry.key
                            ? c.selectedSchemeAsset
                            : schemeAssets[entry.key]!,
                      ),
                      child: Semantics(
                        selected: c.schemeFamily == entry.key,
                        child: FButton(
                          variant: c.schemeFamily == entry.key
                              ? FButtonVariant.primary
                              : FButtonVariant.outline,
                          onPress: c.busy || (c.isAndroid && c.releaseLoading)
                              ? null
                              : () => c.selectSchemeFamily(entry.key),
                          child: Flexible(
                            child: Column(
                              children: [
                                Text(entry.value),
                                const SizedBox(height: 3),
                                Text(
                                  c.schemeFamily == entry.key
                                      ? c.releaseVersion ??
                                            c.selectedSchemeAsset
                                      : schemeAssets[entry.key]!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        // 星猫键道发了顶功 / 非顶功两个包，选中后再列一次具体文件。
        if (c.schemeFamily == 'xmjd') ...[
          const SizedBox(height: 12),
          ChoiceSetting<String>(
            label: '具体文件',
            value: c.scheme,
            options: xmjdVariantSchemes,
            hint: '两包词库内容相同，只差顶功开关',
            onChanged: c.busy || (c.isAndroid && c.releaseLoading)
                ? null
                : c.selectScheme,
          ),
        ],
        const SizedBox(height: 10),
        StatusMessage(c.schemeSelectionText, icon: FLucideIcons.download),
      ],
    );
  }
}

class VersionPicker extends StatelessWidget {
  const VersionPicker({
    super.key,
    required this.controller,
    this.showScheme = false,
  });
  final AppController controller;
  final bool showScheme;
  @override
  Widget build(BuildContext context) {
    final c = controller;
    final sources = c.sourceVersions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (c.scheme == 'keytao' && sources.length > 1) ...[
          ChoiceSetting<String>(
            label: '下载来源',
            value: c.source,
            options: {
              for (final entry in sources.entries)
                entry.key: '${downloadSources[entry.key]} ${entry.value}',
            },
            onChanged: c.selectSource,
          ),
          const SizedBox(height: 12),
        ],
        SettingRow(
          showScheme ? '${schemeDisplayName(c.scheme)} · 最新版本' : '最新版本',
          child: ActionRow(
            children: [
              if (c.scheme == 'keytao' &&
                  sources.length == 1 &&
                  sources.containsKey('github'))
                ActionButton(
                  '${downloadSources[sources.keys.single]} ${sources.values.single}',
                  onPress: () => c.selectSource(sources.keys.single),
                )
              else
                FBadge(
                  child: Text(
                    c.scheme != 'keytao' && c.releaseVersion != null
                        ? '${c.releaseVersion} · ${c.selectedSchemeAsset}'
                        : c.latestRelease?.github == null
                        ? c.latestRelease?.version ?? '—'
                        : c.releaseVersion ?? '—',
                  ),
                ),
              FTooltip(
                tipBuilder: (_, _) => const Text(AppStrings.checkUpdate),
                child: FButton.icon(
                  variant: FButtonVariant.ghost,
                  onPress: c.releaseLoading ? null : c.refreshRelease,
                  child: const Icon(
                    FLucideIcons.refreshCw,
                    size: 16,
                    semanticLabel: AppStrings.checkUpdate,
                  ),
                ),
              ),
              if (c.changelogBody != null)
                ActionButton(
                  AppStrings.changelog,
                  tooltip: AppStrings.changelog,
                  onPress: () => showChangelog(context, c, c.changelogBody!),
                ),
            ],
          ),
        ),
        if (c.releaseLoading) ...[const SizedBox(height: 8), const FProgress()],
        if (c.releaseError case final error?) ...[
          const SizedBox(height: 8),
          ErrorMessage(error),
        ],
      ],
    );
  }
}

class AddonCard extends StatelessWidget {
  const AddonCard({super.key, required this.controller});
  final AppController controller;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Padding(
        padding: EdgeInsets.only(bottom: 8),
        child: EyebrowLabel(AppStrings.schemesSectionTitle),
      ),
      HairlineGridSection(
        minCellWidth: 320,
        columnCount: controller.isMobile ? 2 : null,
        children: _addonCells(context, controller).values.toList(),
      ),
      if (controller.showModelLibrary) ...[
        const SizedBox(height: 16),
        _ModelsSection(controller: controller),
      ],
    ],
  );
}

FItem _checkSchemeUpdateItem(
  AppController c,
  String key,
  FPopoverController menu,
) {
  final checking = c.checkingSchemePackages.contains(key);
  final enabled = !c.busy && !checking;
  return FItem(
    title: Text(checking ? AppStrings.checking : AppStrings.checkUpdate),
    prefix: const Icon(FLucideIcons.refreshCw),
    enabled: enabled,
    onPress: enabled
        ? () {
            menu.hide();
            c.checkSchemePackageUpdate(key);
          }
        : null,
  );
}

FItem _schemaModelMenuItem(
  BuildContext context,
  AppController c,
  String key,
  FPopoverController popover,
) => FItem(
  key: ValueKey('schema-model-settings-$key'),
  title: const Text('输入方案模型设置'),
  prefix: const Icon(FLucideIcons.cpu),
  enabled: !c.busy,
  onPress: c.busy
      ? null
      : () {
          popover.hide();
          showFDialog<void>(
            context: context,
            builder: (_, _, animation) => _SchemaModelDialog(
              controller: c,
              packageKey: key,
              animation: animation,
            ),
          );
        },
);

class _SchemaModelDialog extends StatefulWidget {
  const _SchemaModelDialog({
    required this.controller,
    required this.packageKey,
    required this.animation,
  });
  final AppController controller;
  final String packageKey;
  final Animation<double> animation;

  @override
  State<_SchemaModelDialog> createState() => _SchemaModelDialogState();
}

class _SchemaModelDialogState extends State<_SchemaModelDialog> {
  late Future<List<PackageSchemaDto>> _schemas = widget.controller
      .packageSchemas(widget.packageKey);
  String? _editing;

  @override
  Widget build(BuildContext context) => AppDialog(
    title: '输入方案模型设置',
    animation: widget.animation,
    actions: [
      ActionButton('完成', primary: true, onPress: () => Navigator.pop(context)),
    ],
    child: FutureBuilder<List<PackageSchemaDto>>(
      future: _schemas,
      builder: (context, result) {
        if (result.hasError) {
          return Column(
            children: [
              ErrorMessage(errorText(result.error!)),
              ActionButton(
                '重试',
                onPress: () => setState(() {
                  _schemas = widget.controller.packageSchemas(
                    widget.packageKey,
                  );
                }),
              ),
            ],
          );
        }
        if (!result.hasData) {
          return const Center(child: CircularProgressIndicator.adaptive());
        }
        final schemas = result.requireData
            .where((s) => s.selected && s.id != 'easy_en')
            .toList();
        if (schemas.isEmpty) return const Text('此方案包中没有可配置的输入方案。');
        return ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) => _settings(context, schemas),
        );
      },
    ),
  );

  Widget _settings(BuildContext context, List<PackageSchemaDto> schemas) {
    final c = widget.controller;
    final key = widget.packageKey;
    final active = c.activeIsolatedPackageKey == key || c.activeSchemeKey == key
        ? c.currentSchemaId
        : null;
    final schema =
        schemas.where((s) => s.id == (_editing ?? active)).firstOrNull ??
        schemas.first;
    final model = c.grammarModelForSchema(key, schema.id);
    final reranker = c.rerankerModel;
    final enabled = c.rerankerEnabledForSchema(key, schema.id);
    String name(PackageSchemaDto item) =>
        item.name.isEmpty ? item.id : item.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text(
          '方案包 · ${c.packageDisplayName(key)}',
          style: context.theme.typography.body.sm.copyWith(
            color: context.theme.colors.mutedForeground,
          ),
        ),
        if (schemas.length == 1)
          Text(name(schema), style: context.theme.typography.body.lg)
        else
          FSelect<String>.rich(
            key: const ValueKey('model-schema-selector'),
            label: const Text('编辑输入方案'),
            enabled: !c.busy,
            control: FSelectControl.lifted(
              value: schema.id,
              onChange: (id) {
                if (id != null) setState(() => _editing = id);
              },
            ),
            format: (id) => name(schemas.firstWhere((s) => s.id == id)),
            children: [
              for (final item in schemas)
                FSelectItem(
                  key: ValueKey('edit-model-schema-${item.id}'),
                  value: item.id,
                  title: Text(name(item)),
                  subtitle: Text(item.id),
                ),
            ],
          ),
        if (c.canToggleWanxiangGrammarOnPackages) ...[
          Text('语法模型', style: context.theme.typography.body.sm),
          FItemGroup(
            children: [
              FItem(
                key: ValueKey('grammar-model-option-$key-off'),
                title: const Text(AppStrings.grammarModelOff),
                semanticsChecked: model == null,
                suffix: model == null ? const Icon(FLucideIcons.check) : null,
                enabled: !c.busy,
                onPress: c.busy || model == null
                    ? null
                    : () => c.setSchemaGrammarModel(key, schema.id, null),
              ),
              for (final option in c.effectiveGrammarModels.where(
                (m) => m.id != AppController.rerankerModelId,
              ))
                FItem(
                  key: ValueKey('grammar-model-option-$key-${option.id}'),
                  title: Text(option.name),
                  subtitle: Text(
                    option.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  semanticsChecked: model == option.id,
                  enabled: !c.busy && option.installed,
                  suffix: model == option.id
                      ? const Icon(FLucideIcons.check)
                      : !option.installed
                      ? const Text('未下载')
                      : null,
                  onPress: c.busy || !option.installed || model == option.id
                      ? null
                      : () =>
                            c.setSchemaGrammarModel(key, schema.id, option.id),
                ),
            ],
          ),
        ],
        if (reranker != null)
          SwitchSetting(
            '水杉候选重排',
            key: const ValueKey('schema-reranker'),
            value: enabled,
            hint: reranker.installed
                ? reranker.description
                : '请先在「语法模型」中下载水杉模型。',
            onChanged: c.busy || (!reranker.installed && !enabled)
                ? null
                : (value) => c.setSchemaReranker(key, schema.id, value),
          ),
        if (c.busy) const LinearProgressIndicator(),
        if (c.wanxiangGrammarError case final failure?) ErrorMessage(failure),
      ],
    );
  }
}

class _ModelsSection extends StatelessWidget {
  const _ModelsSection({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final models = c.effectiveGrammarModels.where(
      (model) =>
          model.id == AppController.rerankerModelId || c.showWanxiangGrammar,
    );
    return Column(
      key: const ValueKey('addon-models'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CardShelf(
          id: 'model',
          title: '语法模型',
          noun: '模型',
          children: [
            for (final model in [
              ...models.where((model) => model.installed),
              ...models.where((model) => !model.installed),
            ])
              _ShelfCard(
                key: ValueKey('shelf-model-${model.id}'),
                child: _modelCard(context, c, model),
              ),
          ],
        ),
        if (c.wanxiangGrammarError case final error?) ...[
          const SizedBox(height: 8),
          ErrorMessage(error),
        ],
      ],
    );
  }

  Widget _modelCard(
    BuildContext context,
    AppController c,
    GrammarModelItemDto model,
  ) {
    final id = model.id;
    final installed = model.installed;
    final isWanxiangHans = id == AppController.wanxiangHansModelId;
    final managing = c.isManagingGrammarModel(id);
    final sizeText = formatLogBytes(model.size);
    final pct = c.wanxiangGrammarProgress?.percent ?? 0;
    final canCancel = c.canCancelWanxiangGrammarDownload;
    return HairlineGridCell(
      key: isWanxiangHans
          ? const ValueKey('wanxiang-grammar')
          : ValueKey('grammar-model-$id'),
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 8,
            children: [
              _CardStamp(icon: FLucideIcons.cpu),
              Expanded(
                child: Text(
                  sizeText,
                  textAlign: TextAlign.end,
                  style: context.theme.typography.body.xs.copyWith(
                    color: AppPalette.of(context).muted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            model.shortName,
            semanticsLabel: model.name,
            style: context.theme.typography.body.lg.copyWith(
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          Tooltip(
            message: model.description,
            child: Text(
              model.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.theme.typography.body.xs.copyWith(
                color: AppPalette.of(context).muted,
              ),
            ),
          ),
          const SizedBox(height: 9),
          ActionRow(
            children: [
              if (managing)
                ActionButton(
                  canCancel
                      ? (pct > 0
                            ? '${AppStrings.cancel} $pct%'
                            : AppStrings.cancel)
                      : (pct > 0
                            ? '${AppStrings.deploying} $pct%'
                            : AppStrings.deploying),
                  icon: canCancel ? FLucideIcons.x : null,
                  onPress: canCancel ? c.cancelWanxiangGrammarDownload : null,
                )
              else
                ActionButton(
                  installed ? AppStrings.uninstall : AppStrings.download,
                  icon: installed ? FLucideIcons.trash2 : FLucideIcons.download,
                  onPress: c.canManageGrammarModel(model)
                      ? () => c.manageGrammarModel(id, !installed)
                      : null,
                ),
              FPopoverMenu(
                menuAnchor: Alignment.topRight,
                childAnchor: Alignment.bottomRight,
                menuBuilder: (_, popover, _) => [
                  FItemGroup(
                    children: [
                      FItem(
                        title: const Text('仓库地址'),
                        prefix: const Icon(FLucideIcons.externalLink),
                        onPress: () {
                          popover.hide();
                          c.open(model.repoUrl);
                        },
                      ),
                    ],
                  ),
                ],
                builder: (_, popover, _) =>
                    _SchemeMoreButton(onPress: popover.toggle),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Map<String, Widget> _addonCells(
  BuildContext context,
  AppController c, {
  bool compact = false,
  Iterable<String>? keys,
}) {
  final allowedKeys = keys?.toSet();
  Widget addon({
    required String key,
    required String packageKey,
    required String title,
    required String repositoryUrl,
    required String label,
    required String tooltip,
    required bool showInstall,
    required VoidCallback? install,
    required bool installed,
    required VoidCallback? uninstall,
    required bool active,
    required int? progressPercent,
    required String? error,
    Widget? extra,
  }) {
    final overlay = packageKey == 'easy_en';
    final currentPackage = c.local?.installedScheme;
    final englishEnabled = c.local?.easyEnglishEnabled;
    final isolatedPackage = c.isolatedPackages
        .where((package) => package.packageKey == packageKey)
        .firstOrNull;
    final rime = c.rimeAddons[packageKey];
    final info = overlay
        ? c.addon
        : packageKey == 'wanxiang'
        ? c.wanxiang
        : rime?.status;
    final hasUpdate = overlay
        ? c.addonHasUpdate
        : packageKey == 'wanxiang'
        ? c.wanxiangHasUpdate
        : rime?.hasUpdate == true;
    final inUse = c.prefersLibjd && !overlay
        ? c.isUsingLibjd && c.activeSchemeKey == packageKey
        : isolatedPackage?.active == true &&
              (isolatedPackage?.ready == true ||
                  (currentPackage == packageKey && c.hasUsableBuild));
    final importing = c.isImportingLibjd && c.installingSchemeKey == packageKey;
    final uninstalled = !inUse && !installed && info != null;
    final latestVersion = overlay
        ? c.addonLatestVersion
        : packageKey == 'wanxiang'
        ? c.wanxiangLatestVersion
        : rime?.latestVersion;
    final version = (installed ? info?.version : latestVersion)?.trim();
    final deployKey = overlay && active
        ? currentPackage ?? packageKey
        : packageKey;
    final deployLabel = c.hasPackageDeployProgress
        ? c.packageDeployLabel(deployKey)
        : c.deployingSchemeKey == deployKey && (c.isDeploying || active)
        ? AppStrings.deploying
        : null;
    final cardError = c.packageDeployError(packageKey) ?? error;
    final palette = AppPalette.of(context);
    final mobile = c.isMobile;
    final titleStyle = context.theme.typography.body.sm.copyWith(
      fontSize: mobile
          ? 16
          : MediaQuery.sizeOf(context).width >= 720
          ? 22
          : 24,
      height: 1.1,
      fontWeight: FontWeight.w700,
      letterSpacing: -.34,
    );
    if (c.shouldFetchRemoteSchemeLogo(
      packageKey,
      repoUrl: repositoryUrl,
      addonInstalled: installed,
    )) {
      unawaited(
        c.ensureRemoteSchemeLogo(
          packageKey,
          repoUrl: repositoryUrl,
          addonInstalled: installed,
        ),
      );
    }
    final hasAddonLogo = c.effectiveSchemeLogoPath(packageKey) != null;
    final cardState =
        !inUse &&
            !uninstalled &&
            (info == null ||
                hasUpdate ||
                (!c.prefersLibjd && !info.deployed) ||
                (c.prefersLibjd && !overlay))
        ? StatusPill(
            info == null
                ? AppStrings.checking
                : hasUpdate
                ? '可更新'
                : c.prefersLibjd && !overlay
                ? (c.usesImportedLibjd(packageKey) ? '已转换' : '待转换')
                : AppStrings.pendingDeploy,
            color: hasUpdate
                ? ChromeAccent.of(context)
                : installed
                ? palette.success
                : palette.muted,
          )
        : null;
    final titleText = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      strutStyle: !mobile
          ? StrutStyle.fromTextStyle(titleStyle, forceStrutHeight: true)
          : null,
      style: !mobile && title.length > 10
          ? titleStyle.copyWith(fontSize: 18)
          : titleStyle,
    );
    final name = hasAddonLogo
        ? Row(
            spacing: 6,
            mainAxisSize: MainAxisSize.min,
            children: [
              SchemaLogo(
                controller: c,
                size: !mobile
                    ? (MediaQuery.sizeOf(context).width >= 720 ? 32 : 30)
                    : 24,
                schemeKey: packageKey,
                appLogoFallback: false,
              ),
              Flexible(child: titleText),
            ],
          )
        : titleText;
    return HairlineGridCell(
      key: ValueKey(key),
      padding: compact ? const EdgeInsets.all(12) : EdgeInsets.zero,
      child: _SchemeCardMenu(
        builder: (context, menu) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SchemeCardHeader(
              metadata: Row(
                children: [
                  _CardStamp(label: title.characters.first),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      version ?? '',
                      textAlign: TextAlign.end,
                      style: context.theme.typography.body.sm.copyWith(
                        color: inUse && !mobile
                            ? palette.successForeground
                            : palette.muted,
                        fontSize: mobile ? 12 : 13,
                        fontWeight: inUse && !mobile
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
              heading: Row(
                spacing: 6,
                children: [
                  Flexible(child: name),
                  if (!mobile) ?cardState,
                ],
              ),
            ),
            SizedBox(height: mobile ? 6 : 10),
            ActionRow(
              keepPairTogether: mobile,
              children: [
                if (overlay && installed)
                  ActionButton(
                    englishEnabled == true ? '从当前方案移除' : '加入当前方案',
                    compact: mobile,
                    primary: englishEnabled != true,
                    onPress:
                        c.busy ||
                            currentPackage == null ||
                            englishEnabled == null
                        ? null
                        : () => c.setPackageEasyEnglish(
                            currentPackage,
                            !englishEnabled,
                          ),
                  ),
                if (active)
                  ActionButton(
                    (progressPercent ?? 0) > 0
                        ? '下载中 $progressPercent%'
                        : AppStrings.installing,
                    compact: mobile,
                    onPress: null,
                  )
                else if (showInstall &&
                    (overlay
                        ? !installed || hasUpdate
                        : label != AppStrings.deploy))
                  ActionButton(
                    label,
                    compact: mobile,
                    primary: installed,
                    icon: FLucideIcons.download,
                    tooltip: overlay ? null : tooltip,
                    onPress: install,
                  ),
                if (!active &&
                    !overlay &&
                    inUse &&
                    mobile &&
                    deployLabel == null)
                  const _InUseLabel()
                else if (!active &&
                    !overlay &&
                    (installed || deployLabel != null))
                  ActionButton(
                    deployLabel ?? (inUse ? '使用中' : '使用'),
                    compact: mobile,
                    primary: !inUse,
                    success: inUse && deployLabel == null,
                    icon: inUse ? FLucideIcons.check : FLucideIcons.play,
                    onPress: c.busy || inUse || deployLabel != null
                        ? null
                        : () => c.switchPackage(packageKey),
                  ),
                FPopoverMenu(
                  control: FPopoverControl.managed(controller: menu),
                  menuAnchor: Alignment.topRight,
                  childAnchor: Alignment.bottomRight,
                  menuBuilder: (_, popover, _) => [
                    FItemGroup(
                      children: [
                        if (packageKey == 'wanxiang')
                          FSubmenuItem(
                            key: const ValueKey('wanxiang-variant-submenu'),
                            title: const Text('版本切换'),
                            prefix: const Icon(FLucideIcons.layers),
                            suffix: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 4,
                              children: [
                                Text(
                                  AppStrings.wanxiangVariants[c
                                          .selectedWanxiangVariant] ??
                                      c.selectedWanxiangVariant,
                                  style: context.theme.typography.body.xs
                                      .copyWith(
                                        color: context
                                            .theme
                                            .colors
                                            .mutedForeground,
                                      ),
                                ),
                                const Icon(FLucideIcons.chevronRight, size: 14),
                              ],
                            ),
                            enabled: !c.busy,
                            submenuMaxHeight: 320,
                            submenu: [
                              FItemGroup(
                                enabled: !c.busy,
                                children: [
                                  for (final entry
                                      in AppStrings.wanxiangVariants.entries)
                                    FItem(
                                      key: ValueKey(
                                        'wanxiang-variant-${entry.key}',
                                      ),
                                      title: Text(entry.value),
                                      semanticsChecked:
                                          c.selectedWanxiangVariant ==
                                          entry.key,
                                      suffix:
                                          c.selectedWanxiangVariant == entry.key
                                          ? const Icon(FLucideIcons.check)
                                          : null,
                                      onPress: c.busy
                                          ? null
                                          : () {
                                              popover.hide();
                                              c.selectWanxiangVariant(
                                                entry.key,
                                              );
                                            },
                                    ),
                                ],
                              ),
                            ],
                          ),
                        if (!overlay && installed && !c.prefersLibjd)
                          FItem(
                            title: const Text('重新部署'),
                            prefix: const Icon(FLucideIcons.refreshCw),
                            onPress: c.canDeploy
                                ? () {
                                    popover.hide();
                                    c.deploy(schemeKey: packageKey);
                                  }
                                : null,
                          ),
                        if (!overlay && installed)
                          FItem(
                            title: Text(
                              c.prefersLibjd
                                  ? selectConversionSchemaLabel
                                  : AppStrings.selectSchemas,
                            ),
                            prefix: const Icon(FLucideIcons.listChecks),
                            enabled: !c.busy,
                            onPress: c.busy
                                ? null
                                : () {
                                    popover.hide();
                                    showPackageSchemaSelection(
                                      context,
                                      c,
                                      packageKey,
                                      convert: c.prefersLibjd,
                                    );
                                  },
                          ),
                        if (!overlay && installed && !c.isMobile)
                          FItem(
                            title: const Text('打开方案目录'),
                            prefix: const Icon(FLucideIcons.folderOpen),
                            enabled: !c.busy,
                            onPress: c.busy
                                ? null
                                : () {
                                    popover.hide();
                                    c.openSchemeDirectory(packageKey);
                                  },
                          ),
                        if (!overlay &&
                            installed &&
                            !c.prefersLibjd &&
                            c.showModelLibrary)
                          _schemaModelMenuItem(context, c, packageKey, popover),
                        if (installed)
                          _checkSchemeUpdateItem(c, packageKey, popover),
                        FItem(
                          title: const Text('仓库地址'),
                          prefix: const Icon(FLucideIcons.externalLink),
                          onPress: () {
                            popover.hide();
                            c.open(repositoryUrl);
                          },
                        ),
                        if (installed)
                          FItem(
                            title: const Text(AppStrings.uninstall),
                            variant: FItemVariant.destructive,
                            prefix: const Icon(FLucideIcons.trash2),
                            enabled: uninstall != null,
                            onPress: uninstall == null
                                ? null
                                : () {
                                    popover.hide();
                                    uninstall();
                                  },
                          ),
                        _hideSchemeMenuItem(c, packageKey, popover),
                      ],
                    ),
                  ],
                  builder: (_, popover, _) =>
                      _SchemeMoreButton(onPress: popover.toggle),
                ),
              ],
            ),
            if (mobile && cardState != null) ...[
              const SizedBox(height: 6),
              Align(alignment: Alignment.centerLeft, child: cardState),
            ],
            if (importing) ...[
              const SizedBox(height: 12),
              InstallProgressView(
                active: true,
                progress: c.installProgress,
                message: c.progress,
              ),
            ],
            if (cardError != null) ...[
              const SizedBox(height: 8),
              ErrorMessage(cardError),
            ],
          ],
        ),
      ),
    );
  }

  Widget rimeAddon(String id, RimeAddonSlot slot) {
    final repositoryKey = id == 'triple_pinyin_lssp' ? 'rime_lssp' : id;
    final active = c.operation == slot.operation;
    return addon(
      key: 'addon-${repositoryKey.replaceAll('_', '-')}',
      packageKey: id,
      title: slot.title,
      repositoryUrl: schemeRepositoryUrls[repositoryKey]!,
      label: slot.buttonLabel,
      tooltip: slot.tooltip,
      showInstall: slot.showInstall,
      install: c.canInstallAddon ? () => c.manageRimeAddon(id, true) : null,
      installed: slot.installed,
      uninstall: !c.busy && slot.installed
          ? () => c.manageRimeAddon(id, false)
          : null,
      active: active,
      progressPercent: slot.progress?.percent,
      error: slot.error,
    );
  }

  return {
    if (allowedKeys == null || allowedKeys.contains('easy_en'))
      'easy_en': addon(
        key: 'addon-easy-en',
        packageKey: 'easy_en',
        title: schemeDisplayName('easy_en'),
        repositoryUrl: schemeRepositoryUrls['easy_en']!,
        label: c.addonButtonLabel,
        tooltip: c.addonTooltip,
        showInstall: c.showAddonInstall,
        install: c.canInstallAddon ? c.installAddon : null,
        installed: c.addon?.installed == true,
        uninstall: c.canUninstallAddon ? c.uninstallAddon : null,
        active: c.isManagingAddon,
        progressPercent: c.addonProgress?.percent,
        error: c.addonError,
      ),
    if (allowedKeys == null || allowedKeys.contains('wanxiang'))
      'wanxiang': addon(
        key: 'addon-wanxiang',
        packageKey: 'wanxiang',
        title: AppStrings.wanxiang,
        repositoryUrl: schemeRepositoryUrls['wanxiang']!,
        label: c.wanxiangButtonLabel,
        tooltip: c.wanxiangTooltip,
        showInstall: c.showWanxiangInstall,
        install: c.canInstallWanxiang ? () => c.manageWanxiang(true) : null,
        installed: c.wanxiang?.installed == true,
        uninstall: c.canUninstallWanxiang
            ? () => c.manageWanxiang(false)
            : null,
        active: c.isManagingWanxiang,
        progressPercent: c.wanxiangProgress?.percent,
        error: c.wanxiangError,
      ),
    for (final entry in c.rimeAddons.entries)
      if (allowedKeys == null || allowedKeys.contains(entry.key))
        entry.key: rimeAddon(entry.key, entry.value),
  };
}
