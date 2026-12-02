import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keytao/src/ui/theme_reveal.dart';

late Brightness brightness;
late StateSetter rebuild;
late BuildContext inside;

const black = Color(0xFF000000);
const white = Color(0xFFFFFFFF);

final overlay = find.descendant(
  of: find.byType(ThemeReveal),
  matching: find.byType(CustomPaint),
);

Future<void> pumpHost(WidgetTester tester, {bool disable = false}) =>
    tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: disable),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return ThemeReveal(
                brightness: brightness,
                child: Builder(
                  builder: (context) {
                    inside = context;
                    return ColoredBox(
                      color: brightness == Brightness.dark ? black : white,
                    );
                  },
                ),
              );
            },
          ),
        ),
      ),
    );

void main() {
  setUp(() => brightness = Brightness.light);

  testWidgets('an armed flip paints a reveal until the animation ends', (
    tester,
  ) async {
    await pumpHost(tester);
    await tester.tapAt(const Offset(10, 10));
    final done = ThemeReveal.run(
      inside,
      () async => rebuild(() => brightness = Brightness.dark),
    );

    await tester.pump();
    expect(overlay, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 225));
    expect(overlay, findsOneWidget);
    await tester.pumpAndSettle();
    expect(overlay, findsNothing);
    await tester.pump(const Duration(seconds: 1));
    await done;
  });

  testWidgets('reduced motion applies the new brightness instantly', (
    tester,
  ) async {
    await pumpHost(tester, disable: true);
    await ThemeReveal.run(
      inside,
      () async => rebuild(() => brightness = Brightness.dark),
    );
    await tester.pump();

    expect(overlay, findsNothing);
    expect(tester.widget<ColoredBox>(find.byType(ColoredBox)).color, black);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('an unarmed brightness flip stays instant', (tester) async {
    await pumpHost(tester);
    rebuild(() => brightness = Brightness.dark);
    await tester.pump();
    expect(overlay, findsNothing);
  });

  testWidgets('a delayed flip consumes the arm during the grace period', (
    tester,
  ) async {
    await pumpHost(tester);
    await ThemeReveal.run(inside, () async {});
    await tester.pump();
    expect(overlay, findsNothing);

    rebuild(() => brightness = Brightness.dark);
    await tester.pump();
    expect(overlay, findsOneWidget);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the arm expires when brightness does not change', (
    tester,
  ) async {
    await pumpHost(tester);
    await ThemeReveal.run(inside, () async {});
    await tester.pump(const Duration(seconds: 1));
    expect(overlay, findsNothing);

    rebuild(() => brightness = Brightness.dark);
    await tester.pump();
    expect(overlay, findsNothing);
  });
}
