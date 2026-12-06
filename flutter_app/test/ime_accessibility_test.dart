import 'package:flutter_test/flutter_test.dart';
import 'package:keytao/src/platform/ime_accessibility.dart';

void main() {
  Map<String, bool> status({
    bool installed = true,
    bool trusted = false,
    bool effective = false,
    bool needsRestart = false,
  }) => {
    'installed': installed,
    'trusted': trusted,
    'effective': effective,
    'needsRestart': needsRestart,
  };

  test('maps each native IME permission state', () {
    expect(
      ImeAccessibility.parse(status(installed: false)),
      ImeAccessibilityState.notInstalled,
    );
    expect(ImeAccessibility.parse(status()), ImeAccessibilityState.denied);
    expect(
      ImeAccessibility.parse(status(trusted: true, needsRestart: true)),
      ImeAccessibilityState.needsRestart,
    );
    expect(
      ImeAccessibility.parse(status(trusted: true, effective: true)),
      ImeAccessibilityState.effective,
    );
  });

  test(
    'rejects incomplete or inconsistent status instead of showing a grant',
    () {
      expect(() => ImeAccessibility.parse({}), throwsFormatException);
      expect(
        () => ImeAccessibility.parse(status(effective: true)),
        throwsFormatException,
      );
    },
  );
}
