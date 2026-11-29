import 'dart:io';

import 'package:flutter/material.dart';

import 'src/app/app.dart';
import 'src/app/bootstrap.dart';
import 'src/app/controller.dart';
import 'src/rust/api/core.dart' as core;
import 'src/rust/frb_generated.dart';
import 'src/ui/startup.dart';
import 'src/ui/theme.dart';
import 'src/ui/user_words.dart';

export 'src/app/bootstrap.dart' show hostPlatform;

Future<void> main(List<String> args) async {
  if (args.length == 1 && args.single == '--quick-add-window') {
    return quickAddMain();
  }
  WidgetsFlutterBinding.ensureInitialized();
  if (await runDesktopCommand(args) case final status?) {
    await Future.wait([stdout.flush(), stderr.flush()]);
    exit(status);
  }
  runApp(AppStartup(platform: hostPlatform()));
  try {
    final session = await bootstrap(args: args);
    runApp(
      KeyTaoApp(
        controller: session.controller,
        initialOnboarding: session.onboarding,
      ),
    );
  } catch (error) {
    runApp(AppStartup(platform: hostPlatform(), error: errorText(error)));
  }
}

@pragma('vm:entry-point')
Future<void> quickAddMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  final platform = hostPlatform();
  void show(Widget body) => runApp(
    KeyTaoTheme(
      platform: platform,
      home: Scaffold(resizeToAvoidBottomInset: false, body: body),
    ),
  );
  show(const Center(child: CircularProgressIndicator()));
  try {
    final request = await quickAddChannel.invokeMapMethod<String, dynamic>(
      'takeRequest',
    );
    if (request == null) throw StateError('加词请求已失效，请在输入法中重新触发。');
    await RustLib.init();
    final controller = AppController(
      info: await core.initCore(config: await bridgeConfig(platform)),
      quickAddWindow: true,
    );
    await controller.prepareQuickAddWindow();
    final core.LuaActionDto? action;
    if (request['pending'] == true) {
      action = await core.claimQuickAddAction();
    } else if (request['url'] case final String url) {
      final uri = Uri.parse(url);
      if (uri.scheme != 'keytao' ||
          uri.authority != 'ime' ||
          uri.path != '/add-word' ||
          !controller.handleLuaActionUrl(url)) {
        throw StateError('无效的加词请求。');
      }
      action = controller.takePendingLuaAction();
    } else {
      action = core.LuaActionDto(
        action: 'add_user_word',
        packageKey: request['packageKey'] as String?,
        schema: request['schema'] as String?,
        word: request['word'] as String?,
        code: request['code'] as String?,
      );
    }
    if (action == null ||
        action.action != 'add_user_word' ||
        (action.packageKey == null && action.schema == null)) {
      throw StateError('加词请求已失效，请在输入法中重新触发。');
    }
    final package = await controller.resolveLuaActionPackage(action);
    if (package == null) throw StateError('无法确认加词方案，请在输入法中重新触发。');
    show(
      quickAddForm(
        controller,
        package: package,
        schema: action.schema,
        initialWord: action.word,
        initialCode: action.code,
        standalone: true,
      ),
    );
  } catch (error) {
    show(
      Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(errorText(error)),
              TextButton(
                onPressed: () =>
                    quickAddChannel.invokeMethod<void>('close', false),
                child: const Text('关闭'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
