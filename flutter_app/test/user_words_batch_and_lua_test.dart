import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keytao/src/app/controller.dart';
import 'package:keytao/src/rust/api/core.dart';
import 'package:keytao/src/rust/api/types.dart';
import 'package:keytao/src/rust/frb_generated.dart';
import 'package:keytao/src/ui/theme.dart';
import 'package:keytao/src/ui/user_words.dart';

import 'controller_parity_test.dart' show FakeCore, installedLocal;

class _BatchLuaCore extends FakeCore {
  final addedSingles = <(String, String, String)>[];
  final addedBatches = <(String, String)>[];
  final submittedPreviews = <String>[];
  LuaActionDto? pendingLuaAction;

  @override
  Future<UserWordComparisonDto> crateApiCoreLookupUserWord({
    required String schemeKey,
    required String word,
    required String code,
  }) async => UserWordComparisonDto(
    entry: UserWordDto(id: 0, word: word, code: code),
    status: 'none',
    words: const [],
    codes: const [],
  );

  @override
  Future<UserWordMutationDto> crateApiCoreAddUserWord({
    required String schemeKey,
    required String word,
    required String code,
    String? weight,
  }) async {
    addedSingles.add((schemeKey, word, code));
    return const UserWordMutationDto(alreadyExists: false);
  }

  @override
  Future<BatchAddUserWordsDto> crateApiCoreAddUserWordsBatch({
    required String schemeKey,
    required String text,
  }) async {
    addedBatches.add((schemeKey, text));
    return BatchAddUserWordsDto(
      addedCount: BigInt.from(2),
      duplicateCount: BigInt.zero,
      invalidLines: const [],
      addedEntries: const [
        UserWordDto(id: 1, word: '语句流', code: 'yjlu', weight: '100'),
        UserWordDto(id: 2, word: '键道输入', code: 'jdsr'),
      ],
    );
  }

  @override
  Future<String> crateApiCoreAccountPrepareSubmission({
    required String entriesJson,
  }) async {
    final entries = jsonDecode(entriesJson) as List<dynamic>;
    return jsonEncode({
      'items': entries,
      'conflicts': const [],
      'warnings': const [],
      'already_published': const [],
      'already_pending': const [],
    });
  }

  @override
  Future<String> crateApiCoreAccountSubmitWords({
    required String previewJson,
  }) async {
    submittedPreviews.add(previewJson);
    final preview = jsonDecode(previewJson) as Map<String, dynamic>;
    return jsonEncode({'status': 'Submitted', 'items': preview['items']});
  }

  @override
  Future<LuaActionDto?> crateApiCoreClaimPendingLuaAction() async {
    final action = pendingLuaAction;
    pendingLuaAction = null;
    return action;
  }

  @override
  Future<AccountUserDto?> crateApiCoreAccountSession() async =>
      const AccountUserDto(id: 7, name: 'tester');
}

void main() {
  late _BatchLuaCore core;
  late AppController controller;

  setUp(() {
    core = _BatchLuaCore();
    RustLib.initMock(api: core);
    controller = AppController(
      info: const BridgeInfo(
        platform: BridgePlatform.macOs,
        appVersion: 'test',
        userRoot: '/isolated/keytao',
      ),
    )
      ..local = installedLocal
      ..installedPackages = const [
        InstalledPackageDto(
          schemeKey: 'keytao',
          active: true,
          hasPackageZip: true,
        ),
        InstalledPackageDto(
          schemeKey: 'rime_ice',
          active: false,
          hasPackageZip: true,
        ),
      ];
  });

  tearDown(() async {
    controller.dispose();
    await core.events.close();
    RustLib.dispose();
  });

  test('handleLuaActionUrl and pollPendingLuaAction queue add_user_word', () async {
    expect(
      controller.handleLuaActionUrl(
        'keytao://ime/add-word?schema=keytao-yjl&word=%E8%AF%AD%E5%8F%A5%E6%B5%81&code=yjlu',
      ),
      isTrue,
    );
    expect(controller.hasPendingLuaAction, isTrue);
    final fromUrl = controller.takePendingLuaAction()!;
    expect(fromUrl.action, 'add_user_word');
    expect(fromUrl.schema, 'keytao-yjl');
    expect(fromUrl.word, '语句流');
    expect(fromUrl.code, 'yjlu');
    expect(controller.hasPendingLuaAction, isFalse);

    core.pendingLuaAction = const LuaActionDto(
      action: 'add_user_word',
      schema: 'keytao',
    );
    await controller.pollPendingLuaAction();
    expect(controller.hasPendingLuaAction, isTrue);
    expect(controller.takePendingLuaAction()?.schema, 'keytao');
  });

  testWidgets('libjd active scheme auto-deploys user word edits', (
    tester,
  ) async {
    controller
      ..inputEngine = 'libjd_engine'
      ..installedPackages = const [
        InstalledPackageDto(
          schemeKey: 'rime_ice',
          active: true,
          hasPackageZip: true,
          engine: 'libjd_engine',
        ),
      ]
      ..local = const LocalSchemaDto(
        installed: true,
        deployed: true,
        installedScheme: 'rime_ice',
        schemas: ['rime_ice'],
      );
    expect(controller.isUsingLibjd, isTrue);
    controller.markUserWordsChanged('rime_ice');
    await tester.pump(const Duration(milliseconds: 200));
    expect(core.calls.where((c) => c == 'deployActivePackage'), hasLength(1));
  });

  testWidgets(
    'quick add dialog supports Rime dict batch mode, immediate deploy, and KeyTao submission',
    (tester) async {
      controller.accountUser = const AccountUserDto(id: 7, name: 'tester');
      await tester.pumpWidget(
        KeyTaoTheme(
          platform: controller.info.platform,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showQuickAddUserWordDialog(
                  context,
                  controller,
                  schemaId: 'keytao-yjl',
                ),
                child: const Text('打开加词'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开加词'));
      await tester.pumpAndSettle();

      expect(find.text('快捷添加自造词'), findsOneWidget);
      expect(find.text('提交到加词平台'), findsOneWidget);
      expect(find.text('添加并部署'), findsOneWidget);

      await tester.tap(find.text('批量添加（Rime 格式）'));
      await tester.pumpAndSettle();

      const rimeText =
          '---\nname: sample\n...\n# comment\n语句流\tyjlu\t100\n键道输入\tjdsr\n';
      await tester.enterText(find.byType(EditableText).first, rimeText);
      await tester.pumpAndSettle();

      expect(find.text('已识别 2 条词条'), findsOneWidget);

      await tester.tap(find.text('提交到加词平台'));
      await tester.pumpAndSettle();

      expect(core.addedBatches, hasLength(1));
      expect(core.addedBatches.single.$1, 'keytao');
      expect(core.calls.where((c) => c == 'deployActivePackage'), hasLength(1));

      // Confirm submission sheet
      expect(find.text('确认提交'), findsOneWidget);
      await tester.tap(find.text('确认提交'));
      await tester.pumpAndSettle();

      expect(core.submittedPreviews, hasLength(1));
    },
  );

  testWidgets('non-KeyTao quick add dialog hides platform submission button', (
    tester,
  ) async {
    controller.local = const LocalSchemaDto(
      installed: true,
      deployed: true,
      installedScheme: 'rime_ice',
      schemas: ['rime_ice'],
    );
    await tester.pumpWidget(
      KeyTaoTheme(
        platform: controller.info.platform,
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showQuickAddUserWordDialog(
                context,
                controller,
                schemaId: 'rime_ice',
              ),
              child: const Text('打开加词'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开加词'));
    await tester.pumpAndSettle();

    expect(find.text('快捷添加自造词'), findsOneWidget);
    expect(find.text('提交到加词平台'), findsNothing);
    expect(find.text('添加并部署'), findsOneWidget);
  });
}
