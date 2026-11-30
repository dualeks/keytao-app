import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:keytao/src/app/options.dart';
import 'package:keytao/src/rust/api/types.dart';
import 'package:keytao/src/ui/remix_icons.dart';
import 'package:keytao/src/ui/scheme_page.dart';
import 'package:keytao/src/ui/theme.dart';
import 'package:keytao/src/ui/widgets.dart';

import 'view_fixture.dart';

void main() {
  testWidgets(
    'scheme menu accepts touch across its 48px target after scrolling',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final platform = defaultTargetPlatform == TargetPlatform.iOS
          ? BridgePlatform.ios
          : BridgePlatform.android;
      final controller = ViewController(platform);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        KeyTaoTheme(
          platform: platform,
          home: FScaffold(
            child: SingleChildScrollView(
              child: SchemeLibrarySections(controller: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final add = find.byKey(const ValueKey('add-scheme-button'));
      expect(tester.widget<ActionButton>(add).iconOnly, true);
      final keytao = tester.getRect(
        find.byKey(const ValueKey('shelf-scheme-keytao')),
      );
      final easyEnglish = tester.getRect(
        find.byKey(const ValueKey('shelf-scheme-easy_en')),
      );
      expect(easyEnglish.left, keytao.left);
      expect(easyEnglish.top, greaterThan(keytao.bottom));
      for (final url in linkedSchemeRepositories.values) {
        final repository = find.byKey(ValueKey('shelf-repository-$url'));
        expect(tester.getRect(repository).left, greaterThan(keytao.left));
        expect(
          find.descendant(
            of: repository,
            matching: find.byIcon(RemixIcons.externalLinkLine),
          ),
          findsOneWidget,
        );
      }
      final txjx = find.byKey(const ValueKey('shelf-scheme-txjx'));
      final more = find.descendant(
        of: txjx,
        matching: find.byIcon(RemixIcons.moreLine),
      );
      await tester.drag(
        find.byKey(const ValueKey('scheme-shelf')),
        const Offset(-160, 0),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      final center = tester.getCenter(more);
      for (final (dy, ms) in [(0.0, 50), (0.0, 550), (-23.0, 50), (23.0, 50)]) {
        final finger = await tester.startGesture(center + Offset(0, dy));
        await tester.pump(Duration(milliseconds: ms));
        await finger.up();
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(FItem, '仓库地址'),
          findsOneWidget,
          reason: 'Touch for $ms ms at vertical offset $dy',
        );
        await tester.tapAt(const Offset(3, 3));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(FItem, '仓库地址'), findsNothing);
      }
      await tester.dragFrom(center, const Offset(-80, 0));
      await tester.pumpAndSettle();
      expect(tester.getCenter(more).dx, lessThan(center.dx));
      expect(find.widgetWithText(FItem, '仓库地址'), findsNothing);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
}
