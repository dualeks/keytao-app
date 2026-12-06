import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keytao/src/app/controller.dart';
import 'package:keytao/src/rust/api/types.dart';
import 'package:keytao/src/ui/ai_subscription_dialog.dart';
import 'package:keytao/src/ui/settings.dart';
import 'package:keytao/src/ui/shell.dart';
import 'package:keytao/src/ui/theme.dart';

import 'view_fixture.dart';

class _Controller extends ViewController {
  _Controller({this.channel = BillingChannel.direct, String status = 'NONE'})
    : super(BridgePlatform.macOs, appVersion: 'test', userRoot: '') {
    uiSettings = null;
    accountUser = const AccountUserDto(id: 1);
    setStatus(status);
  }

  final BillingChannel channel;
  int claims = 0;
  int orderQueries = 0;
  (String, String)? checkout;
  String? redeemedCode;
  final billingEvents = <String>[];
  bool failVerification = false;
  bool activateOnRefresh = true;

  @override
  Future<void> reloadAccountSession({bool checkSchemeProfile = true}) async {}

  @override
  Future<void> refreshAccountProfile() async {}

  @override
  Future<void> verifyApplePurchase(String jws, String plan) async {
    billingEvents.add('apple:$jws:$plan');
    if (failVerification) throw StateError('verification failed');
  }

  @override
  Future<void> verifyGooglePurchase(
    String token,
    String product,
    String plan,
  ) async {
    billingEvents.add('google:$token:$plan');
    if (failVerification) throw StateError('verification failed');
  }

  void setStatus(String status) {
    final quotas = {
      'dailyPredict': 300,
      'dailyTransform': 20,
      'monthlyPredict': 6000,
      'monthlyTransform': 300,
    };
    aiEntitlement = AiEntitlementState(
      jsonEncode({
        'status': status,
        'canClaimTrial': status == 'NONE',
        'trialDays': 3,
        'trialPredictTotal': 300,
        'trialTransformTotal': 20,
        'daysRemaining': 2,
        'planName': 'Pro',
        'storeAccountTokens': {
          'apple': 'apple-account',
          'google': 'play-account',
        },
        'plans': [
          for (final (tier, monthly, yearly) in [
            ('lite', 600, 4900),
            ('pro', 1200, 9900),
            ('max', 2500, 19900),
          ])
            for (final (cycle, price) in [
              ('monthly', monthly),
              ('yearly', yearly),
            ])
              {
                'tier': tier,
                'priceFen': price,
                'billingCycle': cycle,
                'slug': '${tier}_$cycle',
                'appleProductId': 'apple.${tier}_$cycle',
                'googleProductId': 'google.${tier}_$cycle',
                'dailyPredictLimit': 300,
                'monthlyPredictLimit': 6000,
                'dailyTransformLimit': 20,
                'monthlyTransformLimit': 300,
              },
        ],
        'channels': {
          'lantuWechat': true,
          'lantuAlipay': true,
          'afdian': true,
          'manualQr': {'enabled': true},
          'redeemCode': true,
        },
        'usage': {
          'remaining': {...quotas, 'dailyPredict': 0, 'monthlyTransform': 0},
          'limits': quotas,
          'bonus': {'predict': 0, 'transform': 0},
        },
      }),
    );
  }

  @override
  BillingChannel get billingChannel => channel;

  @override
  Future<void> claimAiTrial() async {
    claims++;
    setStatus('TRIAL');
    notifyListeners();
  }

  @override
  Future<void> redeemAiCode(String code) async {
    redeemedCode = code;
    setStatus('ACTIVE');
    notifyListeners();
  }

  @override
  Future<Map<String, dynamic>> createAiCheckout(
    String plan,
    String channel,
  ) async {
    checkout = (plan, channel);
    return {'orderNo': 'KT01', 'status': 'PENDING', 'amountFen': 1200};
  }

  @override
  Future<Map<String, dynamic>> queryAiOrder(String orderNo) async {
    orderQueries++;
    return {'orderNo': orderNo, 'status': 'PAID'};
  }

  @override
  Future<void> refreshAiEntitlement() async {
    if (activateOnRefresh) setStatus('ACTIVE');
    notifyListeners();
  }
}

Future<void> _pump(
  WidgetTester tester,
  _Controller controller, {
  AiSubscriptionEntryReason reason = AiSubscriptionEntryReason.general,
  Widget? body,
}) async {
  tester.view.physicalSize = const Size(960, 1120);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    KeyTaoTheme(
      platform: BridgePlatform.macOs,
      home: Scaffold(
        body:
            body ??
            AiSubscriptionDialog(controller: controller, entryReason: reason),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final (reason, status, title) in [
    (AiSubscriptionEntryReason.trialExhausted, 'NONE', '你的体验用量已用完'),
    (AiSubscriptionEntryReason.dailyQuotaExceeded, 'NONE', '今日 AI 用量已用完'),
    (AiSubscriptionEntryReason.monthlyQuotaExceeded, 'NONE', '本月 AI 用量已用完'),
    (AiSubscriptionEntryReason.general, 'TRIAL', '你的体验用量已用完'),
    (AiSubscriptionEntryReason.general, 'EXPIRED', '你的 3 天免费体验已结束'),
    (AiSubscriptionEntryReason.general, 'ACTIVE', '本月 AI 用量已用完'),
  ]) {
    testWidgets('shows $title for ${reason.name} / $status', (tester) async {
      await _pump(tester, _Controller(status: status), reason: reason);
      expect(find.text(title), findsOneWidget);
    });
  }

  for (final action in ['专业 Pro', '升级']) {
    testWidgets('我的 opens subscription from $action', (tester) async {
      final controller = _Controller(status: 'ACTIVE');
      await _pump(tester, controller, body: AppShell(controller: controller));
      await tester.tap(find.bySemanticsLabel('我的'));
      await tester.pumpAndSettle();
      expect(find.text('当前计划'), findsOneWidget);
      expect(find.text('专业 Pro'), findsOneWidget);
      expect(find.byType(AiSubscriptionDialog), findsNothing);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      expect(find.byType(AiSubscriptionDialog), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('input settings offers a free plan and trial entry', (
    tester,
  ) async {
    final controller = _Controller()..activateOnRefresh = false;
    await _pump(
      tester,
      controller,
      body: SingleChildScrollView(child: SettingsCard(controller: controller)),
    );
    expect(find.text('当前计划'), findsOneWidget);
    expect(find.text('免费版'), findsOneWidget);
    expect(find.byType(AiSubscriptionDialog), findsNothing);
    await tester.tap(find.text('开启试用'));
    await tester.pumpAndSettle();
    expect(find.text('欢迎订阅 KeyTao AI'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
  });

  testWidgets('compares all three tiers and updates yearly prices', (
    tester,
  ) async {
    await _pump(tester, _Controller());
    for (final tier in ['轻享版 Lite', '专业版 Pro', '旗舰版 Max']) {
      expect(find.text(tier), findsOneWidget);
    }
    for (final price in ['¥6/月', '¥12/月', '¥25/月']) {
      expect(find.text(price), findsOneWidget);
    }
    await tester.tap(find.text('年付省 32%'));
    await tester.pumpAndSettle();
    for (final price in ['¥49/年', '¥99/年', '¥199/年']) {
      expect(find.text(price), findsOneWidget);
    }
  });

  testWidgets('claims a trial and switches to the live usage view', (
    tester,
  ) async {
    final controller = _Controller();
    await _pump(tester, controller);
    final claim = find.text('免费开启 3 天试用（300 次联想 + 20 次润色）');
    expect(claim, findsOneWidget);
    await tester.tap(claim);
    await tester.pumpAndSettle();
    expect(controller.claims, 1);
    expect(find.text('试用中 · 剩余 2 天'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNWidgets(4));
  });

  testWidgets(
    'shows today and month usage when subscribed, including exhausted quotas',
    (tester) async {
      await _pump(tester, _Controller(status: 'ACTIVE'));
      expect(find.text('Pro · 已订阅'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNWidgets(4));
      expect(find.textContaining('今日联想额度已用完'), findsOneWidget);
      expect(find.textContaining('本月润色额度已用完'), findsOneWidget);
    },
  );

  test('billing channel requires the corresponding platform', () {
    expect(
      BillingChannel.resolve('direct', isIos: true, isAndroid: false),
      BillingChannel.direct,
    );
    expect(
      BillingChannel.resolve('app_store', isIos: true, isAndroid: false),
      BillingChannel.appStore,
    );
    expect(
      BillingChannel.resolve('app_store', isIos: false, isAndroid: true),
      BillingChannel.direct,
    );
    expect(
      BillingChannel.resolve('google_play', isIos: false, isAndroid: true),
      BillingChannel.googlePlay,
    );
    expect(
      BillingChannel.resolve('google_play', isIos: true, isAndroid: false),
      BillingChannel.direct,
    );
  });

  for (final (channel, provider, accountArgument, accountToken, finish, label)
      in [
        (
          BillingChannel.appStore,
          'apple',
          'appAccountToken',
          'apple-account',
          'finishTransaction',
          '通过 App Store 订阅',
        ),
        (
          BillingChannel.googlePlay,
          'google',
          'obfuscatedAccountId',
          'play-account',
          'acknowledgePurchase',
          '通过 Google Play 订阅',
        ),
      ]) {
    testWidgets('renders $channel controls without third-party payments', (
      tester,
    ) async {
      final controller = _Controller(channel: channel);
      final messenger = tester.binding.defaultBinaryMessenger;
      final native = MethodChannel('keytao/billing/$provider');
      final product = '$provider.pro_monthly';
      final transaction = {
        'status': 'purchased',
        'productId': product,
        if (provider == 'apple') ...{
          'transactionId': '1',
          'signedTransaction': 'receipt',
        } else
          'purchaseToken': 'receipt',
      };
      messenger.setMockMethodCallHandler(native, (call) async {
        switch (call.method) {
          case 'loadProducts':
            expect(call.arguments['productIds'], contains(product));
            return [
              {'productId': product, 'price': 'US\$4.99'},
            ];
          case 'purchase':
            expect(call.arguments[accountArgument], accountToken);
            expect(call.arguments['productId'], product);
            return transaction;
          case 'restorePurchases':
            return [transaction];
          default:
            expect(call.method, finish);
            controller.billingEvents.add(finish);
            return null;
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(native, null));
      await _pump(tester, controller);
      expect(find.text(label), findsOneWidget);
      expect(find.text('恢复购买'), findsOneWidget);
      for (final method in ['微信支付', '支付宝', '爱发电', '人工收款码', '兑换码激活']) {
        expect(find.text(method), findsNothing);
      }
      expect(find.text('US\$4.99'), findsOneWidget);
      final buy = find.text(label);
      final restore = find.text('恢复购买');
      controller.failVerification = true;
      await tester.ensureVisible(buy);
      await tester.tap(buy);
      await tester.pumpAndSettle();
      final verified = '$provider:receipt:pro_monthly';
      expect(controller.billingEvents, [verified]);
      controller.failVerification = false;
      await tester.tap(buy);
      await tester.pumpAndSettle();
      expect(controller.billingEvents, [verified, verified, finish]);
      await tester.ensureVisible(restore);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(controller.billingEvents, [
        verified,
        verified,
        finish,
        verified,
        finish,
      ]);
    });
  }

  testWidgets('direct channel shows payment methods and redeems a code', (
    tester,
  ) async {
    final controller = _Controller();
    await _pump(tester, controller);
    for (final method in ['微信支付', '支付宝', '爱发电', '人工收款码']) {
      expect(find.text(method), findsOneWidget);
    }
    await tester.tap(find.text('兑换码激活'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), ' KEYTAO-TRIAL ');
    await tester.ensureVisible(find.text('确认兑换'));
    await tester.tap(find.text('确认兑换'));
    await tester.pumpAndSettle();
    expect(controller.redeemedCode, 'KEYTAO-TRIAL');
    expect(find.text('兑换成功。'), findsOneWidget);
    expect(find.text('Pro · 已订阅'), findsOneWidget);
  });

  test('IME deep link queues exactly one subscription dialog', () {
    final controller = _Controller();
    addTearDown(controller.dispose);
    for (final (query, reason) in [
      ('', AiSubscriptionEntryReason.general),
      ('?reason=TRIAL_EXHAUSTED', AiSubscriptionEntryReason.trialExhausted),
      ('?reason=TRIAL_EXPIRED', AiSubscriptionEntryReason.trialExpired),
      (
        '?reason=DAILY_QUOTA_EXCEEDED',
        AiSubscriptionEntryReason.dailyQuotaExceeded,
      ),
      (
        '?reason=MONTHLY_QUOTA_EXCEEDED',
        AiSubscriptionEntryReason.monthlyQuotaExceeded,
      ),
      (
        '?reason=SUBSCRIPTION_REQUIRED',
        AiSubscriptionEntryReason.subscriptionRequired,
      ),
    ]) {
      expect(
        controller.handleLuaActionUrl('keytao://ime/ai-subscribe$query'),
        isTrue,
      );
      expect(controller.takeAiSubscriptionRequest(), reason);
      expect(controller.takeAiSubscriptionRequest(), isNull);
    }
  });

  testWidgets(
    'polls the selected direct order and refreshes usage after payment',
    (tester) async {
      final controller = _Controller();
      await _pump(tester, controller);
      await tester.tap(find.text('微信支付'));
      await tester.pumpAndSettle();
      expect(controller.checkout, ('pro_monthly', 'LANTU_WECHAT'));
      expect(find.text('等待付款 · KT01'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
      expect(controller.orderQueries, 1);
      expect(find.text('付款成功 · KT01'), findsOneWidget);
      expect(find.text('Pro · 已订阅'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
      expect(controller.orderQueries, 1);
    },
  );
}
