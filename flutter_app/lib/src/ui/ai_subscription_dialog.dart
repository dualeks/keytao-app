import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';

import '../app/controller.dart';
import '../billing/billing_service.dart'
    show DirectBillingService, StoreBillingService;
import 'login.dart';
import 'widgets.dart';

Future<void>? _activeDialog;

Future<void> showAiSubscriptionDialog(
  BuildContext context,
  AppController controller, {
  AiSubscriptionEntryReason reason = AiSubscriptionEntryReason.general,
}) async {
  if (_activeDialog case final active?) return active;
  unawaited(controller.refreshAiEntitlement());
  final result = showFDialog<void>(
    context: context,
    builder: (context, _, animation) =>
        AiSubscriptionDialog(controller: controller, entryReason: reason),
  );
  _activeDialog = result;
  try {
    await result;
  } finally {
    _activeDialog = null;
  }
}

class AiCurrentPlanCard extends StatelessWidget {
  const AiCurrentPlanCard({
    super.key,
    required this.controller,
    this.showUsage = false,
  });

  final AppController controller;
  final bool showUsage;

  @override
  Widget build(BuildContext context) {
    final entitlement = controller.aiEntitlement;
    final colors = context.theme.colors;
    final plan = switch (entitlement) {
      final state? when state.unlimited => '无限会员',
      final state? when state.trial =>
        '试用中 · 剩 ${state.data['daysRemaining']} 天',
      final state? when state.active => switch ((state.data['tier'] ??
              state.data['planName'])
          .toString()
          .toLowerCase()) {
        'lite' => '轻享 Lite',
        'pro' => '专业 Pro',
        'max' => '旗舰 Max',
        _ => '${state.data['planName'] ?? 'AI 会员'}',
      },
      _ => '免费版',
    };
    final action = controller.accountUser == null || entitlement?.canClaimTrial == true
        ? '开启试用'
        : entitlement?.unlimited == true
        ? '查看'
        : entitlement?.active == true
        ? '升级'
        : showUsage
        ? '订阅'
        : '升级';
    void open() => showAiSubscriptionDialog(context, controller);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('当前计划'),
              OutlinedButton(
                onPressed: open,
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  backgroundColor: colors.primary.withValues(alpha: .08),
                ),
                child: Text(plan),
              ),
              ActionButton(action, primary: true, onPress: open),
            ],
          ),
          if (showUsage) AiUsageSummary(controller: controller),
        ],
      ),
    );
  }
}

class AiUsageSummary extends StatelessWidget {
  const AiUsageSummary({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final entitlement = controller.aiEntitlement;
    if (controller.accountUser == null) return const Text('登录领取 3 天免费试用');
    if (entitlement == null) {
      return Text(controller.aiEntitlementError ?? '正在读取 AI 用量…');
    }
    if (entitlement.unlimited) return const Text('AI 服务已激活 · 不限额度');
    if (entitlement.canClaimTrial) {
      return Text(
        '可领取 ${entitlement.data['trialDays']} 天免费试用，含 '
        '${entitlement.data['trialPredictTotal']} 次联想和 '
        '${entitlement.data['trialTransformTotal']} 次润色与翻译。',
      );
    }
    if (!entitlement.active) {
      return Text(entitlement.expired ? '订阅或试用已到期' : '当前账号尚未开通 AI 服务');
    }

    final usage = entitlement.usage;
    final limits = usage['limits'] as Map<String, dynamic>;
    final remaining = usage['remaining'] as Map<String, dynamic>;
    final bonus = usage['bonus'] as Map<String, dynamic>;
    final total = entitlement.trial ? '试用总量' : '本月';
    final expiry = DateTime.tryParse(
      entitlement.data['expiresAt'] as String? ?? '',
    );
    final reset = DateTime.tryParse(usage['resetAt'] as String? ?? '');
    final palette = context.theme.colors;
    final format = MaterialLocalizations.of(context);
    final quotas = [
      ('今日联想', 'dailyPredict', 'predict'),
      ('今日润色', 'dailyTransform', 'transform'),
      ('$total联想', 'monthlyPredict', 'predict'),
      ('$total润色', 'monthlyTransform', 'transform'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 7,
      children: [
        Text(
          entitlement.trial
              ? '试用中 · 剩余 ${entitlement.data['daysRemaining']} 天'
              : '${entitlement.data['planName'] ?? 'AI 会员'} · 已订阅',
          style: context.theme.typography.body.md.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (expiry != null)
          Text('${format.formatCompactDate(expiry.toLocal())} 到期'),
        for (final (label, key, kind) in quotas) ...[
          Text('$label剩余  ${remaining[key]} / ${limits[key]}'),
          LinearProgressIndicator(
            minHeight: 4,
            borderRadius: BorderRadius.circular(4),
            color: palette.primary,
            backgroundColor: palette.border,
            value: (limits[key] as num) > 0
                ? ((remaining[key] as num) / (limits[key] as num)).clamp(
                    0.0,
                    1.0,
                  )
                : 0,
          ),
          if (remaining[key] == 0 && bonus[kind] == 0)
            Text(
              key.startsWith('daily') && reset != null
                  ? '$label额度已用完，${format.formatCompactDate(reset.toLocal())} '
                        '${format.formatTimeOfDay(TimeOfDay.fromDateTime(reset.toLocal()))} 重置。'
                  : '$label额度已用完，可查看升级选项。',
              style: TextStyle(color: palette.error),
            ),
        ],
        if (bonus['predict'] != 0 || bonus['transform'] != 0)
          Text('额外额度 · 联想 ${bonus['predict']} 次 · 润色 ${bonus['transform']} 次'),
      ],
    );
  }
}

class AiSubscriptionDialog extends StatefulWidget {
  const AiSubscriptionDialog({
    super.key,
    required this.controller,
    this.entryReason = AiSubscriptionEntryReason.general,
  });
  final AppController controller;
  final AiSubscriptionEntryReason entryReason;

  @override
  State<AiSubscriptionDialog> createState() => _AiSubscriptionDialogState();
}

class _AiSubscriptionDialogState extends State<AiSubscriptionDialog> {
  final _code = TextEditingController();
  final _note = TextEditingController();
  bool _yearly = false;
  bool _busy = false;
  bool _redeemExpanded = false;
  String _tier = 'pro';
  String? _notice;
  Map<String, dynamic>? _order;
  Timer? _poll;
  String? _pollingOrder;
  Object? _account;
  String? _catalogKey;
  Map<String, String> _prices = {};

  AppController get c => widget.controller;
  StoreBillingService? get _store => switch (c.billingService) {
    final StoreBillingService service => service,
    _ => null,
  };
  DirectBillingService get _direct => c.billingService as DirectBillingService;

  @override
  void initState() {
    super.initState();
    _account = c.accountUser?.id;
    c.addListener(_accountChanged);
    _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    final store = _store;
    if (store == null) return;
    final ids =
        (c.aiEntitlement?.plans ?? [])
            .map((p) => p[store.productKey])
            .whereType<String>()
            .toSet()
            .toList()
          ..sort();
    final key = ids.join(',');
    if (_catalogKey == key) return;
    _catalogKey = key;
    _prices = {};
    try {
      final prices = await store.loadProducts(ids);
      if (mounted && _catalogKey == key) setState(() => _prices = prices);
    } catch (error) {
      if (mounted && _catalogKey == key) {
        setState(() => _notice = errorText(error));
      }
    }
  }

  Future<void> _storePurchase(String product) async {
    final result = await _store!.purchase(product);
    if (!mounted) return;
    setState(
      () => _notice = switch (result['status']) {
        'purchased' => '订阅已同步。',
        'pending' => '购买等待确认。',
        'cancelled' => '购买已取消。',
        _ => '应用商店购买失败，请重试。',
      },
    );
  }

  Future<void> _restore() async {
    final count = await _store!.restorePurchases();
    if (mounted) setState(() => _notice = count == 0 ? '没有可恢复的购买。' : '购买已恢复。');
  }

  void _accountChanged() {
    _loadCatalog();
    final current = c.accountUser?.id;
    if (_account == current) return;
    _account = current;
    _poll?.cancel();
    _code.clear();
    _note.clear();
    setState(() {
      _order = null;
      _notice = null;
    });
  }

  @override
  void dispose() {
    c.removeListener(_accountChanged);
    _poll?.cancel();
    _code.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _notice = errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _schedulePoll(String orderNo) {
    _poll?.cancel();
    _poll = Timer(const Duration(seconds: 8), () async {
      if (_order?['orderNo'] != orderNo) return;
      if (_pollingOrder == orderNo) return;
      _pollingOrder = orderNo;
      try {
        final order = await _direct.queryOrder(orderNo);
        if (!mounted || _order?['orderNo'] != orderNo) return;
        setState(() => _order = order);
        if (order['status'] == 'PAID') await c.refreshAiEntitlement();
        if (order['status'] == 'PENDING') _schedulePoll(orderNo);
      } catch (error) {
        if (!mounted || _order?['orderNo'] != orderNo) return;
        setState(() => _notice = errorText(error));
      } finally {
        if (_pollingOrder == orderNo) _pollingOrder = null;
      }
    });
  }

  Future<void> _checkout(String plan, String channel) async {
    final account = _account;
    final order = await _direct.purchase(plan, paymentMethod: channel);
    if (!mounted || account != _account) return;
    setState(() => _order = order);
    if (order['status'] == 'PENDING') {
      _schedulePoll(order['orderNo'] as String);
    } else if (order['status'] == 'PAID') {
      await c.refreshAiEntitlement();
    }
    if (channel == 'AFDIAN') await _openCheckout(order['checkoutUrl']);
  }

  Future<void> _openCheckout(dynamic value) async {
    final uri = value is String ? Uri.tryParse(value) : null;
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        !await c.open(uri.toString())) {
      throw StateError('无法打开支付页面，请返回后重试。');
    }
  }

  Widget _planCard(
    BuildContext context,
    String tier,
    Map<String, dynamic>? plan,
  ) {
    final colors = context.theme.colors;
    final selected = tier == _tier;
    final (name, perk) = switch (tier) {
      'lite' => ('轻享版 Lite', '适合偶尔联想与润色'),
      'max' => ('旗舰版 Max', '适合高频写作与翻译'),
      _ => ('专业版 Pro', '适合日常写作与翻译'),
    };
    final amount = plan?['priceFen'] as int?;
    final price = amount == null
        ? '—'
        : (amount / 100).toStringAsFixed(amount % 100 == 0 ? 0 : 2);
    final store = _store;
    final displayPrice = store == null
        ? '¥$price/${_yearly ? '年' : '月'}'
        : _prices[plan?[store.productKey]] ?? '商店价格暂不可用';
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.foreground,
          alignment: Alignment.centerLeft,
          side: BorderSide(
            color: selected || tier == 'pro' ? colors.primary : colors.border,
            width: selected ? 2 : 1,
          ),
          backgroundColor: selected
              ? colors.primary.withValues(alpha: .08)
              : null,
          padding: const EdgeInsets.all(14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        onPressed: _busy || _order?['status'] == 'PENDING'
            ? null
            : () => setState(() => _tier = tier),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
            if (tier == 'pro')
              Text('推荐', style: TextStyle(color: colors.primary)),
            Text(
              displayPrice,
              style: context.theme.typography.body.lg.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (plan != null) ...[
              Text(
                '联想 ${plan['dailyPredictLimit']} 次/日 · ${plan['monthlyPredictLimit']} 次/月',
              ),
              Text(
                '润色 ${plan['dailyTransformLimit']} 次/日 · ${plan['monthlyTransformLimit']} 次/月',
              ),
            ],
            Text(perk),
          ],
        ),
      ),
    );
  }

  static const _tiers = ['lite', 'pro', 'max'];
  static const _comparison = [
    ('lite', 600, 4900, 300, 6000, 20, 300),
    ('pro', 1200, 9900, 1200, 25000, 80, 1200),
    ('max', 2500, 19900, 3500, 80000, 250, 4000),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final entitlement = c.aiEntitlement;
      final reason = switch (widget.entryReason) {
        AiSubscriptionEntryReason.general ||
        AiSubscriptionEntryReason.subscriptionRequired =>
          entitlement?.exhaustionReason ?? widget.entryReason,
        final reason => reason,
      };
      final trialEnded =
          reason == AiSubscriptionEntryReason.trialExpired ||
          reason == AiSubscriptionEntryReason.trialExhausted;
      final (title, subtitle) = switch (reason) {
        AiSubscriptionEntryReason.trialExhausted ||
        AiSubscriptionEntryReason.trialExpired => (
          reason == AiSubscriptionEntryReason.trialExpired
              ? '你的 3 天免费体验已结束'
              : '你的体验用量已用完',
          '感谢体验 KeyTao AI！订阅任意计划即可立即继续使用云端联想、上下文纠错与 AI 润色翻译，全平台账号通用。',
        ),
        AiSubscriptionEntryReason.dailyQuotaExceeded => (
          '今日 AI 用量已用完',
          '当前额度将于明日 00:00 自动恢复；升级更高档位可立即获得更高每日与每月配额，继续畅快使用。',
        ),
        AiSubscriptionEntryReason.monthlyQuotaExceeded => (
          '本月 AI 用量已用完',
          '升级更高档位或使用兑换码即可立即恢复使用。',
        ),
        _ when entitlement?.active == true && !entitlement!.trial => (
          'KeyTao AI 订阅与用量',
          '查看当前计划、剩余额度与升级选项。',
        ),
        _ => ('欢迎订阅 KeyTao AI', '云端联想、上下文纠错、润色与翻译，全平台账号通用。'),
      };
      final cycle = _yearly ? 'yearly' : 'monthly';
      final plans = {
        for (final plan in entitlement?.plans ?? const <Map<String, dynamic>>[])
          if (plan['billingCycle'] == cycle) plan['tier'] as String: plan,
      };
      final colors = context.theme.colors;
      final pending = _order?['status'] == 'PENDING';
      final store = _store;
      final product = store == null
          ? null
          : plans[_tier]?[store.productKey] as String?;
      return Dialog(
        backgroundColor: colors.background,
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    gradient: LinearGradient(
                      colors: [
                        colors.primary.withValues(alpha: .13),
                        colors.background,
                      ],
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(child: Text('KeyTao AI')),
                          IconButton(
                            tooltip: '关闭',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      Text(title, style: context.theme.typography.display.xl2),
                      const SizedBox(height: 8),
                      Text(subtitle),
                      if (trialEnded)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Chip(
                            backgroundColor: Colors.amber.withValues(
                              alpha: .18,
                            ),
                            label: Text(
                              '体验已结束 · 订阅后立即恢复',
                              style: TextStyle(color: colors.foreground),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.card,
                    border: Border.all(color: colors.border),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: AiUsageSummary(controller: c),
                  ),
                ),
                if (c.accountUser == null)
                  ActionButton(
                    '登录领取 3 天免费试用',
                    primary: true,
                    onPress: c.bridgeReady
                        ? () => showAccountDialog(context, c)
                        : null,
                  )
                else if (entitlement?.canClaimTrial == true)
                  ActionButton(
                    '免费开启 ${entitlement!.data['trialDays']} 天试用（'
                    '${entitlement.data['trialPredictTotal']} 次联想 + '
                    '${entitlement.data['trialTransformTotal']} 次润色）',
                    primary: true,
                    onPress: _busy ? null : () => _run(c.claimAiTrial),
                  )
                else if (c.aiEntitlementError != null)
                  ActionButton('刷新用量', onPress: c.refreshAiEntitlement),
                Align(
                  alignment: Alignment.centerLeft,
                  child: SegmentedButton<bool>(
                    segments: [
                      const ButtonSegment(value: false, label: Text('月付')),
                      ButtonSegment(
                        value: true,
                        label: Text(store == null ? '年付省 32%' : '年付'),
                      ),
                    ],
                    selected: {_yearly},
                    onSelectionChanged: _busy || pending
                        ? null
                        : (values) => setState(() => _yearly = values.single),
                  ),
                ),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 660;
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final (tier, monthly, yearly, dp, mp, dt, mt)
                            in _comparison)
                          if (entitlement == null || plans.containsKey(tier))
                            SizedBox(
                              width: wide
                                  ? (constraints.maxWidth - 20) / _tiers.length
                                  : constraints.maxWidth,
                              child: _planCard(
                                context,
                                tier,
                                plans[tier] ??
                                    {
                                      'priceFen': _yearly ? yearly : monthly,
                                      'dailyPredictLimit': dp,
                                      'monthlyPredictLimit': mp,
                                      'dailyTransformLimit': dt,
                                      'monthlyTransformLimit': mt,
                                    },
                              ),
                            ),
                      ],
                    );
                  },
                ),
                if (store != null) ...[
                  ActionButton(
                    c.billingChannel == BillingChannel.appStore
                        ? '通过 App Store 订阅'
                        : '通过 Google Play 订阅',
                    onPress:
                        _busy ||
                            product == null ||
                            !_prices.containsKey(product) ||
                            c.accountUser == null
                        ? null
                        : () => _run(() => _storePurchase(product)),
                  ),
                  ActionButton(
                    '恢复购买',
                    onPress: _busy || c.accountUser == null
                        ? null
                        : () => _run(_restore),
                  ),
                  const Text('订阅由应用商店管理，开启后按所选周期自动续订。'),
                ] else if (entitlement != null)
                  ..._directPayment(
                    entitlement.channels,
                    plans[_tier]?['slug'] as String?,
                  ),
                if (_notice case final notice?)
                  Text(notice, style: TextStyle(color: colors.foreground)),
              ],
            ),
          ),
        ),
      );
    },
  );

  List<Widget> _directPayment(Map<String, dynamic> channels, String? plan) {
    final order = _order;
    if (order != null) {
      final status = order['status'];
      final orderNo = order['orderNo'] as String;
      return [
        Text(switch (status) {
          'PENDING' => '等待付款 · $orderNo',
          'PAID' => '付款成功 · $orderNo',
          _ => '订单已结束 · $orderNo',
        }),
        if (status == 'PENDING') ...[
          Text('应付 ¥${(order['amountFen'] as int) / 100}'),
          for (final (field, label) in [
            ('qrCodeUrl', '支付二维码'),
            ('wechatQrUrl', '微信收款码'),
            ('alipayQrUrl', '支付宝收款码'),
          ])
            if (order[field] case final String imageUrl
                when Uri.tryParse(imageUrl)?.scheme == 'https')
              Column(
                children: [
                  Text(label),
                  Image.network(
                    imageUrl,
                    width: 150,
                    height: 150,
                    errorBuilder: (_, _, _) => const Text('无法加载二维码，请尝试其他支付方式。'),
                  ),
                ],
              ),
          if (order['checkoutUrl'] is String)
            ActionButton(
              '打开支付页面',
              onPress: () => _run(() => _openCheckout(order['checkoutUrl'])),
            ),
          if (order['memo'] case final String memo) ...[
            Text(order['instructions'] as String? ?? ''),
            ActionButton(
              '复制订单附言 $memo',
              onPress: () => Clipboard.setData(ClipboardData(text: memo)),
            ),
            TextField(
              controller: _note,
              maxLength: 200,
              decoration: const InputDecoration(labelText: '付款备注'),
            ),
            ActionButton(
              '提交付款备注',
              onPress: _busy
                  ? null
                  : () => _run(() async {
                      final note = _note.text.trim();
                      if (note.isEmpty) throw StateError('请输入付款备注。');
                      await c.submitAiPayerNote(orderNo, note);
                      if (mounted && _order?['orderNo'] == orderNo) {
                        setState(() => _notice = '付款备注已提交，等待核对。');
                      }
                    }),
            ),
          ],
          ActionButton('继续查询订单', onPress: () => _schedulePoll(orderNo)),
        ],
        ActionButton(
          '返回支付方式',
          onPress: _busy
              ? null
              : () {
                  _poll?.cancel();
                  _note.clear();
                  setState(() => _order = null);
                },
        ),
      ];
    }
    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (enabled, id, label) in [
            (channels['lantuWechat'], 'LANTU_WECHAT', '微信支付'),
            (channels['lantuAlipay'], 'LANTU_ALIPAY', '支付宝'),
            (channels['afdian'], 'AFDIAN', '爱发电'),
            ((channels['manualQr'] as Map?)?['enabled'], 'MANUAL_QR', '人工收款码'),
          ])
            if (enabled == true)
              ActionButton(
                label,
                onPress: _busy || plan == null
                    ? null
                    : () => _run(() => _checkout(plan, id)),
              ),
        ],
      ),
      if (channels['redeemCode'] == true) ...[
        ActionButton(
          '兑换码激活',
          onPress: () => setState(() => _redeemExpanded = !_redeemExpanded),
        ),
        if (_redeemExpanded) ...[
          TextField(
            controller: _code,
            decoration: const InputDecoration(labelText: '兑换码'),
          ),
          ActionButton(
            '确认兑换',
            onPress: _busy
                ? null
                : () => _run(() async {
                    final code = _code.text.trim();
                    if (code.isEmpty) throw StateError('请输入兑换码。');
                    final account = _account;
                    await _direct.redeem(code);
                    if (!mounted || account != _account) return;
                    _code.clear();
                    setState(() => _notice = '兑换成功。');
                  }),
          ),
        ],
      ],
    ];
  }
}
