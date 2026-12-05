import 'package:flutter_test/flutter_test.dart';
import 'package:keytao/src/app/app.dart';
import 'package:keytao/src/rust/api/types.dart';

import 'view_fixture.dart';

void main() {
  testWidgets(
    'toast auto-dismisses even when accessibleNavigation is enabled',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      final controller = ViewController(BridgePlatform.android);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        KeyTaoApp(
          controller: controller,
          initialOnboarding: const OnboardingDto(completed: true),
        ),
      );
      await tester.pumpAndSettle();

      controller.showToast('已是最新版本');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('已是最新版本'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('已是最新版本'), findsNothing);
    },
  );

  testWidgets('tapping toast dismisses it instead of pausing auto-dismiss', (
    tester,
  ) async {
    final controller = ViewController(BridgePlatform.android);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      KeyTaoApp(
        controller: controller,
        initialOnboarding: const OnboardingDto(completed: true),
      ),
    );
    await tester.pumpAndSettle();

    controller.showToast('已是最新版本');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('已是最新版本'), findsOneWidget);

    await tester.tap(find.text('已是最新版本'));
    await tester.pumpAndSettle();
    expect(find.text('已是最新版本'), findsNothing);
  });
}
