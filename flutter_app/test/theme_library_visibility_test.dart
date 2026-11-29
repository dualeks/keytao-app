import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keytao/src/app/controller.dart';
import 'package:keytao/src/rust/api/types.dart';

void main() {
  test(
    'hiding and restoring presets preserves theme files across restarts',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'keytao-theme-visibility-',
      );
      addTearDown(() => root.delete(recursive: true));
      final info = BridgeInfo(
        platform: BridgePlatform.macOs,
        appVersion: 'test',
        userRoot: root.path,
      );
      final original = File.fromUri(root.uri.resolve('theme.yaml'));
      await original.writeAsString('themeId: keytao.aurora\n');
      final controller = AppController(info: info);
      addTearDown(controller.dispose);
      await controller.setThemePresetHidden('keytao.aurora', hidden: true);
      await controller.setThemePresetHidden('keytao.minimal', hidden: true);
      final reopened = AppController(info: info);
      addTearDown(reopened.dispose);
      expect(reopened.hiddenThemePresets(), {
        'keytao.aurora',
        'keytao.minimal',
      });
      await reopened.setThemePresetHidden('keytao.aurora', hidden: false);
      expect(controller.hiddenThemePresets(), {'keytao.minimal'});
      await expectLater(
        reopened.setThemePresetHidden('../theme.yaml', hidden: false),
        throwsArgumentError,
      );
      expect(await original.readAsString(), 'themeId: keytao.aurora\n');
    },
  );
}
