import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keytao/src/app/controller.dart';
import 'package:keytao/src/rust/api/core.dart';
import 'package:keytao/src/rust/api/types.dart';
import 'package:keytao/src/rust/frb_generated.dart';
import 'package:keytao/src/ui/dictionary_editor.dart';
import 'package:keytao/src/ui/theme.dart';

import 'controller_parity_test.dart' show FakeCore, installedLocal;

class EditorCore extends FakeCore {
  EditorCore({this.package = 'keytao'});
  final String package;
  List<String> words = ['不高兴', '不敢想'];
  List<String>? saved;
  String? recoded;

  @override
  Future<void> crateApiCoreReleaseUserWordsStockCache() async {}

  @override
  Future<List<PackageSchemaDto>> crateApiCorePackageSchemas({
    required String schemeKey,
  }) async => const [
    PackageSchemaDto(id: 'keytao-yjl', name: '键道6语句流', selected: true),
  ];

  @override
  Future<DictionaryPageDto> crateApiCoreBrowseDictionary({
    required String package,
    required String schema,
    required String query,
    required bool exactCode,
    required int offset,
    required int limit,
    String? table,
    required bool modifiedOnly,
    required bool homographsOnly,
  }) async => DictionaryPageDto(
    rows: [
      for (final w in words)
        DictionaryRowDto(
          word: w,
          code: 'bgx',
          weight: '100',
          table: 'keytao.phrase',
          overridden: false,
        ),
    ],
    total: words.length,
    tables: const ['keytao.phrase'],
  );

  @override
  Future<void> crateApiCoreEditDictionary({
    required String package,
    required String schema,
    int? expectedAccountId,
    required String code,
    required List<String> expected,
    required List<String> ordered,
    String? recodeWord,
    String? newCode,
    required bool restore,
  }) async {
    expect(package, this.package);
    expect(schema, 'keytao-yjl');
    expect(code, 'bgx');
    expect(expected, words);
    saved = [...ordered];
    words = ordered.where((w) => w != recodeWord).toList();
    recoded = newCode;
  }

  @override
  Future<bool> crateApiCoreContributionEnabled() async => true;

  @override
  Future<String> crateApiCoreDictionaryContributionDrafts() async => '[]';

  @override
  Future<String> crateApiCoreDraftDictionaryContribution({
    required int expectedAccountId,
    required String schema,
    required String entriesJson,
    String? orderJson,
  }) async {
    calls.add('draftDictionaryContribution');
    return '{"message":"draft"}';
  }
}

void main() {
  testWidgets('switching accounts invalidates an open private overlay edit', (tester) async {
    final core = EditorCore();
    RustLib.initMock(api: core);
    final c = AppController(info: const BridgeInfo(
      platform: BridgePlatform.macOs, appVersion: 'test', userRoot: '/isolated/dictionary',
    ))
      ..accountUser = const AccountUserDto(id: 7)
      ..local = installedLocal;
    addTearDown(() async {
      c.dispose();
      await core.events.close();
      RustLib.dispose();
    });
    await tester.pumpWidget(KeyTaoTheme(platform: c.info.platform, home: DictionaryEditor(controller: c)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('不敢想'));
    await tester.tap(find.text('不敢想'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('编辑 不敢想'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('置顶'));
    await tester.pumpAndSettle();
    c.accountUser = const AccountUserDto(id: 8);
    c.showToast('account changed');
    await tester.pumpAndSettle();
    c.accountUser = const AccountUserDto(id: 7);
    c.showToast('account changed');
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存并部署'));
    await tester.pumpAndSettle();
    expect(core.saved, isNull);
    expect(core.calls, isNot(contains('deployActivePackage')));
    expect(find.textContaining('账号已切换'), findsOneWidget);
  });

  testWidgets('a local package reusing a KeyTao schema only edits locally', (tester) async {
    final core = EditorCore(package: 'local-keytao');
    RustLib.initMock(api: core);
    final c = AppController(info: const BridgeInfo(
      platform: BridgePlatform.macOs, appVersion: 'test', userRoot: '/isolated/dictionary',
    ))
      ..accountUser = const AccountUserDto(id: 7)
      ..local = const LocalSchemaDto(
        installed: true, deployed: true, installedScheme: 'local-keytao', schemas: ['keytao-yjl'],
      );
    addTearDown(() async {
      c.dispose();
      await core.events.close();
      RustLib.dispose();
    });
    await tester.pumpWidget(KeyTaoTheme(platform: c.info.platform, home: DictionaryEditor(controller: c)));
    await tester.pumpAndSettle();
    expect(find.text('自动创建公共词库草稿'), findsNothing);
    await tester.ensureVisible(find.text('不敢想'));
    await tester.tap(find.text('不敢想'));
    await tester.pumpAndSettle();
    expect(find.text('纳入公共词库草稿'), findsNothing);
    await tester.tap(find.byTooltip('编辑 不敢想'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('置顶'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存并部署'));
    await tester.pumpAndSettle();
    expect(core.saved, ['不敢想', '不高兴']);
    expect(core.calls, contains('deployActivePackage'));
    expect(core.calls, isNot(contains('draftDictionaryContribution')));
  });

  testWidgets(
    'offline editing preserves the initial chain and deploys reorder and recode',
    (tester) async {
      final core = EditorCore();
      RustLib.initMock(api: core);
      final c = AppController(
        info: const BridgeInfo(
          platform: BridgePlatform.macOs,
          appVersion: 'test',
          userRoot: '/isolated/dictionary',
        ),
      )
        ..local = installedLocal
        ..installedPackages = const [
          InstalledPackageDto(schemeKey: 'keytao', active: true, hasPackageZip: true, source: 'official'),
        ];
      addTearDown(() async {
        c.dispose();
        await core.events.close();
        RustLib.dispose();
      });
      await tester.pumpWidget(
        KeyTaoTheme(
          platform: c.info.platform,
          home: DictionaryEditor(controller: c),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('登录或注册'), findsOneWidget);
      expect(find.text('自动创建公共词库草稿'), findsNothing);
      await tester.ensureVisible(find.text('不敢想'));
      await tester.tap(find.text('不敢想'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('编辑 不敢想'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('置顶'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存并部署'));
      await tester.pumpAndSettle();
      expect(core.saved, ['不敢想', '不高兴']);
      expect(core.calls.where((v) => v == 'deployActivePackage'), hasLength(1));

      await tester.ensureVisible(find.text('不高兴'));
      await tester.tap(find.text('不高兴'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('编辑 不高兴'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('修改编码'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).last, 'bgxx');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存并部署'));
      await tester.pumpAndSettle();
      expect(core.recoded, 'bgxx');
      expect(core.calls.where((v) => v == 'deployActivePackage'), hasLength(2));
    },
  );
}
