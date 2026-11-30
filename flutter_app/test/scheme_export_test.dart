import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keytao/src/app/controller.dart';
import 'package:keytao/src/rust/api/types.dart';
import 'package:keytao/src/rust/frb_generated.dart';

class _ExportCore implements RustLibApi {
  @override
  Future<void> crateApiCoreExportSchemePackageZip({
    required String packageKey,
    required String destination,
  }) async {
    expect(packageKey, 'easy_en');
    await File(destination).writeAsBytes([1, 2, 3]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final platform in [BridgePlatform.android, BridgePlatform.ios]) {
    test(
      'mobile export keeps the ZIP until $platform finishes or cancels',
      () async {
        final channel = MethodChannel('keytao/${platform.name}');
        final controller = AppController(
          info: BridgeInfo(
            platform: platform,
            appVersion: 'test',
            userRoot: '/isolated',
          ),
        );
        RustLib.initMock(api: _ExportCore());
        addTearDown(() {
          messenger.setMockMethodCallHandler(channel, null);
          controller.dispose();
          RustLib.dispose();
        });
        for (final saved in [true, false]) {
          late File archive;
          messenger.setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'saveSchemeZip');
            archive = File(call.arguments['path'] as String);
            expect(archive.path.endsWith('.zip'), isTrue);
            expect(await archive.readAsBytes(), [1, 2, 3]);
            return saved;
          });
          await controller.exportSchemeZip('easy_en');
          expect(controller.error, isNull);
          expect(controller.takePendingToast(), saved ? '方案已导出' : '已取消导出');
          expect(await archive.parent.exists(), isFalse);
        }
      },
    );
  }
}
