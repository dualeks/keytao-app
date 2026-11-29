import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:keytao/src/app/controller.dart';
import 'package:keytao/src/rust/api/core.dart';
import 'package:keytao/src/rust/api/types.dart';
import 'package:keytao/src/app/options.dart';
import 'package:keytao/src/ui/scheme_page.dart';
import 'package:keytao/src/ui/input_page.dart';
import 'package:keytao/src/ui/theme.dart';
import 'package:keytao/src/ui/widgets.dart';

import 'view_fixture.dart';

class _GrammarController extends ViewController {
  _GrammarController(super.platform) {
    wanxiang = const AddonStatusDto(
      installed: true,
      deployed: true,
      version: '1',
      englishAvailable: false,
    );
    wanxiangGrammar = WanxiangGrammarStatusDto(
      available: true,
      installed: false,
      version: '',
      size: BigInt.zero,
      enabledPackages: const [],
    );
  }

  final actions = <String>[];
  final schemaModels = <(String, String), String?>{};
  final schemaRerankers = <(String, String), bool>{};

  @override
  Future<List<PackageSchemaDto>> packageSchemas(String key) async => [
    PackageSchemaDto(
      id: key,
      name: key == 'keytao' ? '键道6' : key,
      selected: true,
    ),
    if (key == 'keytao') ...[
      const PackageSchemaDto(id: 'keytao-yjl', name: '键道6语句流', selected: true),
      const PackageSchemaDto(id: 'keytao-dz', name: '键道6单字', selected: false),
      const PackageSchemaDto(id: 'easy_en', name: 'English', selected: true),
    ],
  ];

  @override
  bool rerankerEnabledForSchema(String key, String schemaId) =>
      schemaRerankers[(key, schemaId)] ??
      super.rerankerEnabledForSchema(key, schemaId);

  @override
  Future<bool> setSchemaReranker(
    String key,
    String schemaId,
    bool enabled,
  ) async {
    schemaRerankers[(key, schemaId)] = enabled;
    actions.add('rerank:$key:$schemaId:$enabled');
    notifyListeners();
    return true;
  }

  @override
  Future<bool> manageWanxiangGrammar(bool installed) async {
    actions.add('grammar:$installed');
    return true;
  }

  @override
  String? grammarModelForSchema(String key, String schemaId) =>
      schemaModels.containsKey((key, schemaId))
      ? schemaModels[(key, schemaId)]
      : super.grammarModelForSchema(key, schemaId);

  @override
  Future<bool> setSchemaGrammarModel(
    String key,
    String schemaId,
    String? modelId,
  ) async {
    schemaModels[(key, schemaId)] = modelId;
    actions.add('schema-model:$key:$schemaId:${modelId ?? 'off'}');
    notifyListeners();
    return true;
  }

  @override
  Future<bool> manageGrammarModel(String modelId, bool installed) async {
    if (modelId == AppController.wanxiangHansModelId) {
      return manageWanxiangGrammar(installed);
    }
    actions.add('model:$modelId:$installed');
    return true;
  }

  @override
  Future<void> cancelWanxiangGrammarDownload() async {
    actions.add('cancel');
  }

  @override
  Future<void> cancelDownload() async {
    actions.add('cancel-scheme-download');
  }
}

Future<void> _pump(WidgetTester tester, _GrammarController controller) async {
  await tester.pumpWidget(
    KeyTaoTheme(
      platform: controller.info.platform,
      home: FScaffold(
        child: SingleChildScrollView(
          child: SchemeLibrarySections(controller: controller),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  const rowKey = ValueKey('wanxiang-grammar');

  testWidgets(
    'the iOS reranker has its own shelf and per-scheme switch without Octagram',
    (tester) async {
      final c = _GrammarController(BridgePlatform.ios)
        ..grammarModels = GrammarModelsOverviewDto(
          available: false,
          models: [
            GrammarModelItemDto(
              id: AppController.rerankerModelId,
              name: '水杉候选重排',
              shortName: '水杉候选重排',
              description: '适合全拼、双拼整句。',
              repoUrl: '',
              installed: true,
              version: 'model-v1',
              size: BigInt.from(4486280),
            ),
          ],
          packageModels: const {},
          rerankerPackages: const ['wanxiang'],
        );
      c.schemaRerankers[('wanxiang', 'wanxiang')] = true;
      addTearDown(c.dispose);
      await _pump(tester, c);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('shelf-model-metasequoia-4m')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shelf-model-wanxiang-lts-zh-hans')),
        findsNothing,
      );
      final more = find.descendant(
        of: find.byKey(const ValueKey('addon-wanxiang')),
        matching: find.byIcon(FLucideIcons.ellipsis),
      );
      await tester.ensureVisible(more);
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('schema-model-settings-wanxiang')),
      );
      await tester.pumpAndSettle();
      final toggle = find.descendant(
        of: find.byKey(const ValueKey('schema-reranker')),
        matching: find.byType(FSwitch),
      );
      expect(tester.widget<FSwitch>(toggle).value, true);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(c.actions.last, 'rerank:wanxiang:wanxiang:false');
    },
  );

  testWidgets('grammar size and action fit a narrow macOS card', (
    tester,
  ) async {
    final c = _GrammarController(BridgePlatform.macOs);
    addTearDown(c.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(220, 1200);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final installed in [false, true]) {
      c.wanxiangGrammar = WanxiangGrammarStatusDto(
        available: true,
        installed: installed,
        version: '',
        size: BigInt.from(426770496),
        enabledPackages: const [],
      );
      await _pump(tester, c);
      final row = find.byKey(rowKey);
      final size = find.descendant(
        of: row,
        matching: find.text(c.wanxiangGrammarSize),
      );
      final action = find.descendant(
        of: row,
        matching: find.widgetWithText(ActionButton, installed ? '卸载' : '下载'),
      );
      expect(size, findsOneWidget);
      expect(action, findsOneWidget);
      expect(
        tester.getRect(size).intersect(tester.getRect(row)),
        tester.getRect(size),
      );
      expect(
        tester.getRect(action).intersect(tester.getRect(row)),
        tester.getRect(action),
      );
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(action);
      await tester.tap(action);
      expect(c.actions.last, 'grammar:${!installed}');
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'models section shows standalone Wanxiang model outside Wanxiang card, never iOS',
    (tester) async {
      for (final platform in BridgePlatform.values) {
        final c = _GrammarController(platform);
        addTearDown(c.dispose);
        await _pump(tester, c);
        expect(
          find.byKey(rowKey),
          platform == BridgePlatform.ios ? findsNothing : findsOneWidget,
        );
        if (platform != BridgePlatform.ios) {
          // Lives in the dedicated Models section, not inside Wanxiang card.
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('addon-models')),
              matching: find.byKey(rowKey),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('addon-wanxiang')),
              matching: find.byKey(rowKey),
            ),
            findsNothing,
          );
        }
        c.wanxiangGrammar = WanxiangGrammarStatusDto(
          available: false,
          installed: false,
          version: '',
          size: BigInt.zero,
          enabledPackages: const [],
        );
        await _pump(tester, c);
        expect(find.byKey(rowKey), findsNothing);
      }
      // Still visible when Wanxiang Pinyin itself is not installed, listing all 4 models.
      final c = _GrammarController(BridgePlatform.macOs)..wanxiang = null;
      addTearDown(c.dispose);
      await _pump(tester, c);
      expect(find.byKey(rowKey), findsOneWidget);
      expect(
        find.byKey(const ValueKey('grammar-model-wanxiang-lts-zh-hant')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('grammar-model-zh-hans-t-essay-bgw')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('grammar-model-zh-hant-t-essay-bgw')),
        findsOneWidget,
      );
    },
  );

  testWidgets('grammar row downloads, deletes and only cancels the download', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final c = _GrammarController(BridgePlatform.macOs);
    addTearDown(c.dispose);
    final row = find.byKey(rowKey);
    Finder action(String text) =>
        find.descendant(of: row, matching: find.text(text));
    await _pump(tester, c);
    expect(action(formatLogBytes(BigInt.from(390786092))), findsOneWidget);
    await tester.tap(action('下载'));
    expect(c.actions, ['grammar:true']);

    c.wanxiangGrammar = WanxiangGrammarStatusDto(
      available: true,
      installed: true,
      version: 'LTS',
      size: BigInt.from(1024),
      enabledPackages: const [],
    );
    await _pump(tester, c);
    expect(action('1.0 KB'), findsOneWidget);
    await tester.tap(action('卸载'));
    expect(c.actions.last, 'grammar:false');

    final idleHeight = tester.getSize(row).height;
    c.busy = true;
    c.operation = OperationKind.wanxiangGrammar;
    for (final stage in [
      'wanxiang-grammar-download',
      'wanxiang-grammar-deploy',
    ]) {
      c.wanxiangGrammarProgress = InstallProgressDto(
        stage: stage,
        percent: 40,
        message: '40%',
      );
      await _pump(tester, c);
      final button = tester.widget<ActionButton>(
        find.descendant(of: row, matching: find.byType(ActionButton)),
      );
      expect(
        button.label,
        stage == 'wanxiang-grammar-download' ? '取消 40%' : '部署中… 40%',
      );
      expect(button.onPress != null, stage == 'wanxiang-grammar-download');
      // Inline button progress never increases card height.
      expect(tester.getSize(row).height, idleHeight);
      if (button.onPress != null) await tester.tap(find.byWidget(button));
    }
    expect(c.actions.last, 'cancel');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'editing models targets one selected schema without switching the input method',
    (tester) async {
      final c = _GrammarController(BridgePlatform.macOs)
        ..currentSchemaId = 'keytao-yjl'
        ..wanxiangGrammar = WanxiangGrammarStatusDto(
          available: true,
          installed: true,
          version: 'LTS',
          size: BigInt.from(1024),
          enabledPackages: const ['keytao'],
        )
        ..installedPackages = [
          const InstalledPackageDto(
            schemeKey: 'keytao',
            version: '1.0.0',
            active: true,
            inUse: true,
            hasPackageZip: true,
            supportsUserWords: true,
            engine: 'rime',
          ),
          const InstalledPackageDto(
            schemeKey: 'local-demo',
            version: '1.0.0',
            active: false,
            inUse: false,
            hasPackageZip: true,
            supportsUserWords: true,
            displayName: '本地演示',
            engine: 'rime',
          ),
        ];
      addTearDown(c.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      Future<void> pumpSchemes() async {
        await tester.pumpWidget(
          KeyTaoTheme(
            platform: c.info.platform,
            home: FScaffold(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    SchemePackageRow(controller: c, schemeKey: 'keytao'),
                    SchemePackageRow(controller: c, schemeKey: 'local-demo'),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pumpSchemes();
      final moreButtons = find.byIcon(FLucideIcons.ellipsis);
      expect(moreButtons, findsNWidgets(2));

      c.schemaModels[('keytao', 'keytao-yjl')] =
          AppController.wanxiangHansModelId;
      c.grammarModels = GrammarModelsOverviewDto(
        available: true,
        packageModels: const {},
        models: [
          GrammarModelItemDto(
            id: AppController.wanxiangHansModelId,
            name: '万象语法模型（简体）',
            shortName: '万象简体',
            description: '根据上下文改善中文整句候选。',
            repoUrl: '',
            installed: true,
            version: 'LTS',
            size: BigInt.one,
          ),
          GrammarModelItemDto(
            id: AppController.rerankerModelId,
            name: '水杉候选重排',
            shortName: '水杉',
            description: '使用本地模型调整整句首选。',
            repoUrl: '',
            installed: true,
            version: '1',
            size: BigInt.one,
          ),
        ],
      );
      await tester.tap(moreButtons.first);
      await tester.pumpAndSettle();
      final cloudItem = find.byKey(
        const ValueKey('schema-model-settings-keytao'),
      );
      expect(cloudItem, findsOneWidget);
      await tester.tap(cloudItem);
      await tester.pumpAndSettle();
      expect(find.text('键道6语句流'), findsOneWidget);
      final reranker = find.descendant(
        of: find.byKey(const ValueKey('schema-reranker')),
        matching: find.byType(FSwitch),
      );
      await tester.tap(reranker);
      await tester.pumpAndSettle();
      expect(c.actions.last, 'rerank:keytao:keytao-yjl:true');
      await tester.tap(
        find.byKey(const ValueKey('grammar-model-option-keytao-off')),
      );
      await tester.pumpAndSettle();
      expect(c.actions.last, 'schema-model:keytao:keytao-yjl:off');
      await tester.tap(find.byKey(const ValueKey('model-schema-selector')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('edit-model-schema-keytao-dz')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('edit-model-schema-easy_en')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('edit-model-schema-keytao')));
      await tester.pumpAndSettle();
      expect(tester.widget<FSwitch>(reranker).value, false);
      await tester.tap(
        find.byKey(
          const ValueKey('grammar-model-option-keytao-wanxiang-lts-zh-hans'),
        ),
      );
      await tester.pumpAndSettle();
      expect(c.actions.last, 'schema-model:keytao:keytao:wanxiang-lts-zh-hans');
      expect(c.grammarModelForSchema('keytao', 'keytao-yjl'), isNull);
      expect(c.rerankerEnabledForSchema('keytao', 'keytao-yjl'), true);
      expect(c.currentSchemaId, 'keytao-yjl');
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      // Single-schema packages still identify the schema being edited.
      await tester.tap(moreButtons.last);
      await tester.pumpAndSettle();
      final localItem = find.byKey(
        const ValueKey('schema-model-settings-local-demo'),
      );
      expect(localItem, findsOneWidget);
      await tester.tap(localItem);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('model-schema-selector')), findsNothing);
      expect(find.text('local-demo'), findsOneWidget);
      await tester.tap(
        find.byKey(
          const ValueKey(
            'grammar-model-option-local-demo-wanxiang-lts-zh-hans',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        c.actions.last,
        'schema-model:local-demo:local-demo:wanxiang-lts-zh-hans',
      );
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      // In Libjd mode, the switch is hidden.
      c.inputEngine = 'libjd_engine';
      await pumpSchemes();
      await tester.tap(moreButtons.first);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('schema-model-settings-keytao')),
        findsNothing,
      );
    },
  );

  testWidgets('installed add-on schemes control their own grammar model', (
    tester,
  ) async {
    const model = 'zh-hans-t-essay-bgw';
    final c = _GrammarController(BridgePlatform.macOs)
      ..grammarModels = GrammarModelsOverviewDto(
        available: true,
        models: [
          GrammarModelItemDto(
            id: model,
            name: 'BGW',
            shortName: 'BGW',
            description: '',
            repoUrl: '',
            installed: true,
            version: '1',
            size: BigInt.one,
          ),
        ],
        packageModels: const {'rime_mint': model},
      );
    for (final slot in c.rimeAddons.values) {
      slot.status = c.wanxiang;
    }
    c.schemaModels[('rime_mint', 'rime_mint')] = model;
    addTearDown(c.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      KeyTaoTheme(
        platform: c.info.platform,
        home: FScaffold(child: InputPage(controller: c)),
      ),
    );
    await tester.pumpAndSettle();

    for (final (card, key) in [
      ('addon-wanxiang', 'wanxiang'),
      ('addon-rime-mint', 'rime_mint'),
      ('addon-rime-frost', 'rime_frost'),
      ('addon-rime-lssp', 'triple_pinyin_lssp'),
    ]) {
      final more = find.descendant(
        of: find.byKey(ValueKey(card)),
        matching: find.byIcon(FLucideIcons.ellipsis),
      );
      await tester.ensureVisible(more);
      await tester.tap(more);
      await tester.pumpAndSettle();
      final menu = find.byKey(ValueKey('schema-model-settings-$key'));
      expect(menu, findsOneWidget, reason: key);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      final prefix = 'grammar-model-option-$key';
      final off = find.byKey(ValueKey('$prefix-off'));
      final option = find.byKey(ValueKey('$prefix-$model'));
      final enabled = key == 'rime_mint';
      expect(tester.widget<FItem>(option).semanticsChecked, enabled);
      expect(tester.widget<FItem>(off).semanticsChecked, !enabled);
      await tester.tap(enabled ? off : option);
      await tester.pumpAndSettle();
      expect(
        c.actions.last,
        'schema-model:$key:$key:${enabled ? 'off' : model}',
      );
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('model shelf reports live catalogue size before download', (
    tester,
  ) async {
    final c = _GrammarController(BridgePlatform.macOs)
      ..grammarModels = GrammarModelsOverviewDto(
        available: true,
        models: [
          GrammarModelItemDto(
            id: AppController.wanxiangHansModelId,
            name: 'Test model',
            shortName: 'Test',
            description: 'Test description',
            repoUrl: '',
            installed: false,
            version: '',
            size: BigInt.from(1048576),
          ),
        ],
        packageModels: const {},
      );
    addTearDown(c.dispose);
    await _pump(tester, c);
    final model = find.byKey(rowKey);
    expect(
      find.descendant(
        of: model,
        matching: find.text(formatLogBytes(BigInt.from(1048576))),
      ),
      findsOneWidget,
    );
    final download = find.descendant(
      of: model,
      matching: find.widgetWithText(ActionButton, AppStrings.download),
    );
    await tester.ensureVisible(download);
    await tester.tap(download);
    await tester.pumpAndSettle();
    expect(c.actions, ['grammar:true']);
  });

  testWidgets(
    'downloading a cloud scheme keeps card height unchanged and puts cancel on button',
    (tester) async {
      final c = _GrammarController(BridgePlatform.macOs);
      addTearDown(c.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      Future<void> pumpCard() async {
        await tester.pumpWidget(
          KeyTaoTheme(
            platform: c.info.platform,
            home: FScaffold(
              child: HairlineGridSection(
                columnCount: 2,
                children: [
                  HairlineGridCell(
                    child: SchemePackageRow(controller: c, schemeKey: 'keydo'),
                  ),
                  HairlineGridCell(
                    child: SchemePackageRow(
                      controller: c,
                      schemeKey: 'snow_jiandao',
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pumpCard();
      final card = find.byKey(const ValueKey('scheme-package-keydo'));
      final idleHeight = tester.getSize(card).height;

      c
        ..busy = true
        ..operation = OperationKind.install
        ..installingSchemeKey = 'keydo'
        ..installProgress = const InstallProgressDto(
          stage: 'downloading',
          percent: 35,
          message: '正在下载…',
        );
      await pumpCard();

      expect(tester.getSize(card).height, closeTo(idleHeight, 1.0));
      final cancelBtn = find.descendant(
        of: card,
        matching: find.widgetWithText(ActionButton, '取消 35%'),
      );
      expect(cancelBtn, findsOneWidget);
      await tester.tap(cancelBtn);
      await tester.pumpAndSettle();
      expect(c.actions.last, 'cancel-scheme-download');
    },
  );
}
