import 'dart:async';

import 'package:flutter/services.dart';

import '../app/controller.dart' show AppController;

enum BillingChannel {
  direct,
  appStore,
  googlePlay;

  static BillingChannel resolve(
    String value, {
    required bool isIos,
    required bool isAndroid,
  }) => switch (value) {
    'app_store' when isIos => appStore,
    'google_play' when isAndroid => googlePlay,
    _ => direct,
  };
}

abstract class BillingService {
  BillingService(this.controller);
  final AppController controller;
  bool get isStoreChannel;
  Future<Map<String, String>> loadProducts(List<String> ids);
  Future<Map<String, dynamic>> purchase(
    String product, {
    String? paymentMethod,
  });
  Future<int> restorePurchases();
  void listenForUpdates() {}
  void dispose() {}
}

class DirectBillingService extends BillingService {
  DirectBillingService(super.controller);
  @override
  bool get isStoreChannel => false;
  @override
  Future<Map<String, String>> loadProducts(List<String> ids) async => {};
  @override
  Future<Map<String, dynamic>> purchase(
    String product, {
    String? paymentMethod,
  }) => controller.createAiCheckout(product, paymentMethod!);
  Future<Map<String, dynamic>> queryOrder(String order) =>
      controller.queryAiOrder(order);
  Future<void> redeem(String code) => controller.redeemAiCode(code);
  @override
  Future<int> restorePurchases() async => 0;
}

abstract class StoreBillingService extends BillingService {
  StoreBillingService(
    super.controller,
    this.channel,
    this.accountKey,
    this.accountArgument,
    this.productKey,
  );
  final MethodChannel channel;
  final String accountKey, accountArgument, productKey;
  final _verifying = <String, Future<void>>{};
  bool _listening = false;

  @override
  bool get isStoreChannel => true;

  @override
  void listenForUpdates() {
    if (_listening) return;
    _listening = true;
    channel.setMethodCallHandler((call) async {
      if (call.method != 'transactionUpdated' || controller.accountUser == null) {
        return;
      }
      try {
        await _complete(Map<String, dynamic>.from(call.arguments as Map));
      } catch (_) {
        // Unfinished transactions can be retried through Restore Purchases.
      }
    });
    unawaited(_startUpdates());
  }

  Future<void> _startUpdates() async {
    try {
      await channel.invokeMethod<void>('startUpdates');
    } catch (_) {
      _listening = false;
    }
  }

  @override
  void dispose() {
    if (_listening) channel.setMethodCallHandler(null);
  }

  @override
  Future<Map<String, String>> loadProducts(List<String> ids) async {
    if (ids.isEmpty) return {};
    final products =
        await channel.invokeListMethod<Map>('loadProducts', {
          'productIds': ids,
        }) ??
        [];
    return {
      for (final p in products) p['productId'] as String: p['price'] as String,
    };
  }

  @override
  Future<Map<String, dynamic>> purchase(
    String product, {
    String? paymentMethod,
  }) async {
    final account = controller.accountUser?.id;
    final token =
        (controller.aiEntitlement?.data['storeAccountTokens']
            as Map?)?[accountKey];
    if (account == null || token is! String || token.isEmpty) {
      throw StateError('当前账号无法使用应用商店支付。');
    }
    final purchase = await channel.invokeMapMethod<String, dynamic>(
      'purchase',
      {'productId': product, accountArgument: token},
    );
    if (purchase == null) throw StateError('应用商店未返回购买结果。');
    if (purchase['status'] == 'purchased') {
      if (account != controller.accountUser?.id) {
        throw StateError('账号已切换，请恢复购买。');
      }
      await _complete(purchase);
    }
    return purchase;
  }

  @override
  Future<int> restorePurchases() async {
    final account = controller.accountUser?.id;
    if (account == null) throw StateError('请先登录。');
    final purchases =
        await channel.invokeListMethod<Map>('restorePurchases') ?? [];
    for (final purchase in purchases) {
      if (account != controller.accountUser?.id) throw StateError('账号已切换，请重试。');
      await _complete(Map<String, dynamic>.from(purchase));
    }
    return purchases.length;
  }

  Future<void> _complete(Map<String, dynamic> purchase) async {
    final plans = controller.aiEntitlement?.plans ?? [];
    final plan = plans
        .where((p) => p[productKey] == purchase['productId'])
        .firstOrNull;
    final key =
        (purchase['transactionId'] ?? purchase['purchaseToken']) as String;
    final existing = _verifying[key];
    if (existing != null) return existing;
    final operation = verifyAndFinalize(
      purchase,
      plan?['slug'] as String? ?? '',
    );
    _verifying[key] = operation;
    try {
      await operation;
      await controller.refreshAiEntitlement();
    } finally {
      _verifying.remove(key);
    }
  }

  Future<void> verifyAndFinalize(Map<String, dynamic> purchase, String plan);
}

class AppleStoreKitBillingService extends StoreBillingService {
  AppleStoreKitBillingService(AppController controller)
    : super(
        controller,
        const MethodChannel('keytao/billing/apple'),
        'apple',
        'appAccountToken',
        'appleProductId',
      );

  @override
  Future<void> verifyAndFinalize(
    Map<String, dynamic> purchase,
    String plan,
  ) async {
    await controller.verifyApplePurchase(
      purchase['signedTransaction'] as String,
      plan,
    );
    await channel.invokeMethod<void>('finishTransaction', {
      'transactionId': purchase['transactionId'],
    });
  }
}

class GooglePlayBillingService extends StoreBillingService {
  GooglePlayBillingService(AppController controller)
    : super(
        controller,
        const MethodChannel('keytao/billing/google'),
        'google',
        'obfuscatedAccountId',
        'googleProductId',
      );

  @override
  Future<void> verifyAndFinalize(
    Map<String, dynamic> purchase,
    String plan,
  ) async {
    await controller.verifyGooglePurchase(
      purchase['purchaseToken'] as String,
      purchase['productId'] as String,
      plan,
    );
    await channel.invokeMethod<void>('acknowledgePurchase', {
      'purchaseToken': purchase['purchaseToken'],
    });
  }
}
