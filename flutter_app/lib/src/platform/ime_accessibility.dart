import 'package:flutter/services.dart';

enum ImeAccessibilityState { notInstalled, denied, needsRestart, effective }

class ImeAccessibility {
  static const _channel = MethodChannel('ink.rea.keytao/window');

  static ImeAccessibilityState parse(Map<String, bool> status) {
    final installed = status['installed'];
    final trusted = status['trusted'];
    final effective = status['effective'];
    final needsRestart = status['needsRestart'];
    return switch ((installed, trusted, effective, needsRestart)) {
      (false, false, false, false) => ImeAccessibilityState.notInstalled,
      (true, false, false, false) => ImeAccessibilityState.denied,
      (true, true, false, true) => ImeAccessibilityState.needsRestart,
      (true, true, true, false) => ImeAccessibilityState.effective,
      _ => throw const FormatException('Invalid IME accessibility status'),
    };
  }

  static Future<ImeAccessibilityState> check() =>
      _read('checkImeAccessibilityStatus');

  static Future<ImeAccessibilityState> restart() =>
      _read('restartImeForAccessibility');

  static Future<void> request() async {
    await _channel.invokeMethod<bool>('requestImeAccessibilityPermission');
  }

  static Future<ImeAccessibilityState> _read(String method) async =>
      parse(await _channel.invokeMapMethod<String, bool>(method) ?? {});
}
