import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../app/controller.dart';
import '../rust/api/core.dart' as core;
import '../rust/api/types.dart';
import 'login.dart';
import 'theme.dart';
import 'user_words.dart';
import 'widgets.dart';

Future<void> openDictionaryEditor(
  BuildContext context,
  AppController controller, {
  String? packageKey,
  String? schema,
  String? code,
  String? word,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => DictionaryEditor(
      controller: controller,
      initialPackage: packageKey,
      initialSchema: schema,
      initialCode: code,
      initialWord: word,
    ),
  ),
);

class DictionaryEditor extends StatefulWidget {
  const DictionaryEditor({
    super.key,
    required this.controller,
    this.initialPackage,
    this.initialSchema,
    this.initialCode,
    this.initialWord,
  });
  final AppController controller;
  final String? initialPackage;
  final String? initialSchema;
  final String? initialCode;
  final String? initialWord;

  @override
  State<DictionaryEditor> createState() => _DictionaryEditorState();
}

class _DictionaryEditorState extends State<DictionaryEditor> {
  static const pageSize = 40;
  TextEditingValue _search = TextEditingValue.empty;
  Timer? _debounce;
  int _request = 0;
  int _offset = 0;
  String? _table;
  List<String> _tables = const [];
  bool _showSync = false;
  bool _modified = false;
  bool _homographs = false;
  late String _package;
  String? _schema;
  List<PackageSchemaDto> _schemas = [];
  core.DictionaryPageDto? _page;
  String? _error;
  bool _loading = true;
  bool _saving = false;
  bool _needsDeploy = false;
  String? _status;
  bool _enabled = false;
  List<Map<String, dynamic>> _drafts = [];
  AccountUserDto? _account;
  int _accountRevision = 0;

  AppController get c => widget.controller;
  bool get _keytao => c.canContributeDictionary(_package, _schema);

  @override
  void initState() {
    super.initState();
    _package = widget.initialPackage ?? c.activeIsolatedPackageKey ?? c.activeSchemeKey;
    _search = TextEditingValue(text: widget.initialCode ?? '');
    _account = c.accountUser;
    c.addListener(_accountChanged);
    _selectPackage(_package, initial: true);
  }

  void _accountChanged() {
    if (_account?.id == c.accountUser?.id) return;
    setState(() {
      _accountRevision++;
      _account = c.accountUser;
      _enabled = false;
      _drafts = [];
    });
    unawaited(_refreshDrafts());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    unawaited(core.releaseUserWordsStockCache());
    c.removeListener(_accountChanged);
    super.dispose();
  }

  Future<void> _selectPackage(String package, {bool initial = false}) async {
    _debounce?.cancel();
    final request = ++_request;
    setState(() {
      _package = package;
      _schemas = [];
      _table = null;
      _tables = const [];
      _schema = null;
      _page = null;
      _error = null;
      _loading = true;
      _offset = 0;
      _status = null;
      _needsDeploy = false;
      if (!initial) _search = TextEditingValue.empty;
    });
    try {
      final schemas = await c.packageSchemas(package);
      if (!mounted || request != _request) return;
      final requested = initial ? widget.initialSchema : null;
      final preferred =
          requested ??
          (package == c.activeSchemeKey ? c.currentSchemaId : null);
      final selected =
          schemas.where((s) => s.id == preferred).firstOrNull ??
          schemas.where((s) => s.selected).firstOrNull ??
          schemas.firstOrNull;
      if (selected == null) throw StateError('该方案没有可浏览的词典');
      if (requested != null && selected.id != requested) {
        throw StateError('输入方案已切换，请重新选择词库');
      }
      setState(() {
        _schemas = schemas;
        _schema = selected.id;
      });
      await _load(0);
      if (!mounted || package != _package || selected.id != _schema) return;
      if (initial && widget.initialCode?.isNotEmpty == true) {
        await _refreshDrafts();
        if (mounted && package == _package && selected.id == _schema) {
          await _edit(widget.initialCode!, focusWord: widget.initialWord);
        }
      } else {
        unawaited(_refreshDrafts());
      }
    } catch (failure) {
      if (mounted && request == _request) {
        setState(() {
          _error = errorText(failure);
          _loading = false;
        });
      }
    }
  }

  Future<void> _load(int offset) async {
    final schema = _schema;
    if (schema == null) return;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
      _page = null;
      _offset = offset;
    });
    try {
      final page = await core.browseDictionary(
        package: _package,
        schema: schema,
        query: _search.text.trim(),
        exactCode: false,
        offset: offset,
        limit: pageSize,
        table: _table,
        modifiedOnly: _modified,
        homographsOnly: _homographs,
      );
      if (mounted && request == _request) {
        setState(() {
          _page = page;
          _tables = page.tables;
        });
      }
    } catch (failure) {
      if (mounted && request == _request) {
        setState(() => _error = errorText(failure));
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _refreshDrafts() async {
    final account = _account;
    if (account == null || !_keytao) return;
    try {
      final enabled = await core.contributionEnabled();
      final drafts = (jsonDecode(
        await core.dictionaryContributionDrafts(),
      ) as List).cast<Map<String, dynamic>>();
      if (mounted && _account?.id == account.id) {
        setState(() {
          _enabled = enabled;
          _drafts = drafts;
        });
      }
    } catch (failure) {
      if (mounted && _account?.id == account.id) {
        setState(() => _error = errorText(failure));
      }
    }
  }

  Future<void> _setEnabled(bool value) async {
    final account = _account;
    if (account == null) return;
    setState(() => _saving = true);
    try {
      await core.setContributionEnabled(
        expectedAccountId: account.id,
        enabled: value,
      );
      await _refreshDrafts();
    } catch (failure) {
      if (mounted) setState(() => _error = errorText(failure));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deploy() async {
    final selected = _schemas.where((s) => s.id == _schema).firstOrNull;
    if (selected?.selected == false &&
        !(c.isUsingLibjd && c.currentSchemaId == _schema)) {
      setState(() {
        _needsDeploy = false;
        _status = '词库已保存，在方案选单启用此子方案后部署即可生效';
      });
      return;
    }
    final alreadySaving = _saving;
    setState(() {
      _saving = true;
      _status = '正在部署 $_schema…';
    });
    final ok = await c.deployActivePackage(
      schemeKey: _package,
      dictionaryPackage: _package,
      dictionarySchema: _schema,
    );
    if (!mounted) return;
    setState(() {
      _saving = alreadySaving;
      _needsDeploy = !ok;
      _status = ok ? c.progress : '词库已保存，部署未完成：${c.error ?? '请重试'}';
    });
  }

  Future<void> _edit(String code, {String? focusWord}) async {
    final package = _package;
    final schema = _schema;
    if (_saving || schema == null || code.isEmpty) return;
    final account = _account;
    final accountRevision = _accountRevision;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final words = <String>[];
      while (true) {
        final page = await core.browseDictionary(
          package: package,
          schema: schema,
          query: code,
          exactCode: true,
          offset: words.length,
          limit: 500,
          modifiedOnly: false,
          homographsOnly: false,
        );
        words.addAll(page.rows.map((r) => r.word));
        if (words.length >= page.total) break;
        if (page.rows.isEmpty) throw StateError('词典已变化，请重新打开此编码');
      }
      if (!mounted) return;
      final edit = await Navigator.push<_ChainEdit>(
        context,
        MaterialPageRoute(
          builder: (_) => _ChainEditor(
            code: code,
            words: words,
            focusWord: focusWord,
            offerDraft: account != null && _keytao && _enabled,
          ),
        ),
      );
      if (!mounted || edit == null) return;
      if (package == 'keytao' && c.isKeytaoScheme(schema) &&
          (accountRevision != _accountRevision || account?.id != c.accountUser?.id)) {
        throw StateError('账号已切换，请重新打开此编码再编辑');
      }
      await core.editDictionary(
        package: package,
        schema: schema,
        expectedAccountId: account?.id,
        code: code,
        expected: words,
        ordered: edit.words,
        recodeWord: edit.recodeWord,
        newCode: edit.newCode,
        restore: edit.restore,
      );
      if (!mounted) return;
      setState(() => _needsDeploy = true);
      await _deploy();
      if (!mounted) return;
      if (_keytao) c.scheduleUserDictionarySync();
      await _load(0);
      if (!mounted ||
          !edit.draft ||
          !c.canContributeDictionary(package, schema) ||
          account == null ||
          _account?.id != account.id) {
        return;
      }
      final added = edit.words.where((w) => !words.contains(w)).toList();
      if (added.isNotEmpty) {
        await draftAddedWords(c, account, package, schema, [
          for (final word in added) UserWordDto(id: 0, word: word, code: code),
        ]);
      } else if (words.length == edit.words.length &&
          !edit.restore &&
          edit.recodeWord == null) {
        final outcome = jsonDecode(
          await core.draftDictionaryContribution(
            expectedAccountId: account.id,
            schema: schema,
            entriesJson: jsonEncode({'package': package, 'entries': []}),
            orderJson: jsonEncode({'code': code, 'words': edit.words}),
          ),
        ) as Map<String, dynamic>;
        if (mounted && _account?.id == account.id) {
          c.showToast(outcome['message'] as String);
        }
      }
      if (mounted) await _refreshDrafts();
    } catch (failure) {
      if (mounted) setState(() => _error = errorText(failure));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _review(Map<String, dynamic> draft) async {
    setState(() => _saving = true);
    try {
      if (await reviewDictionaryDraft(context, draft) && mounted) {
        c.showToast('已提交审核');
      }
      if (mounted) await _refreshDrafts();
    } catch (failure) {
      if (mounted) setState(() => _error = errorText(failure));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _selector({
    required Map<String, String> choices,
    required String label,
    required String? value,
    required ValueChanged<String> onChange,
    bool showLabel = true,
  }) => Semantics(
    label: showLabel ? null : label,
    child: FSelect<String>.rich(
      label: showLabel ? Text(label) : null,
      hint: label,
      enabled: !_saving && choices.isNotEmpty,
      control: FSelectControl.lifted(
        value: value,
        onChange: (id) {
          if (id != null) onChange(id);
        },
      ),
      format: (id) => choices[id] ?? id,
      children: [
        for (final entry in choices.entries)
          FSelectItem(title: Text(entry.value), value: entry.key),
      ],
    ),
  );

  Widget _scope(bool wide) {
    final packages = {
      _package,
      for (final p in c.isolatedPackages) p.packageKey,
      for (final p in c.installedPackages) p.schemeKey,
    };
    final selectors = Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: 12,
      children: [
        Expanded(
          child: _selector(
            choices: {for (final p in packages) p: c.packageDisplayName(p)},
            label: '方案包',
            value: _package,
            onChange: _selectPackage,
          ),
        ),
        Expanded(
          child: _selector(
            choices: {
              for (final s in _schemas) s.id: s.name.isEmpty ? s.id : s.name,
            },
            label: '输入方案',
            value: _schema,
            onChange: (id) {
              _debounce?.cancel();
              setState(() {
                _schema = id;
                _table = null;
                _tables = const [];
                _status = null;
              });
              _load(0);
              _refreshDrafts();
            },
          ),
        ),
      ],
    );
    final account = !_keytao
        ? null
        : _account == null
        ? ActionButton(
            '登录或注册',
            icon: FLucideIcons.logIn,
            tooltip: '同步个人词库、创建公共草稿',
            onPress: _saving ? null : () => showAccountDialog(context, c),
          )
        : Semantics(
            expanded: _showSync,
            child: ActionButton(
              _drafts.isEmpty ? '同步与草稿' : '同步与草稿 (${_drafts.length})',
              icon: _showSync ? FLucideIcons.chevronUp : FLucideIcons.cloud,
              onPress: () => setState(() => _showSync = !_showSync),
            ),
          );
    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 510),
                child: selectors,
              ),
            ),
          ),
          if (account != null) ...[const SizedBox(width: 16), account],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [selectors, ?account],
    );
  }

  Widget _syncSettings() => ListenableBuilder(
    listenable: c,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        FSwitch(
          label: const Text('自动创建公共词库草稿'),
          description: const Text('符合规则的新词和同码调序会传到加词平台，确认后提交审核。'),
          value: _enabled,
          enabled: !_saving,
          onChange: _setEnabled,
        ),
        ActionRow(
          children: [
            ActionButton(
              c.syncingDictionary ? '正在同步个人词库…' : '同步个人词库',
              icon: FLucideIcons.refreshCw,
              onPress: _saving || c.busy || c.syncingDictionary
                  ? null
                  : () async {
                      await c.syncUserDictionary();
                      if (mounted) await _load(0);
                    },
            ),
            if (c.pendingDictionarySync != null)
              ActionButton(
                '查看待确认的删除',
                onPress: () => openUserWords(context, c, schemeKey: 'keytao'),
              ),
          ],
        ),
        if (c.accountError case final error?)
          ErrorMessage(error)
        else if (c.accountMessage case final message?)
          Text(
            message,
            style: context.theme.typography.body.sm.copyWith(
              color: AppPalette.of(context).muted,
            ),
          ),
        for (final draft in _drafts)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('审核草稿 · ${(draft['items'] as List).length} 条'),
            subtitle: Text(
              (draft['items'] as List)
                  .map((item) => item['word'])
                  .take(6)
                  .join('、'),
            ),
            trailing: const Icon(FLucideIcons.chevronRight, size: 16),
            onTap: _saving ? null : () => _review(draft),
          ),
      ],
    ),
  );

  Widget _filter(String label, bool value, ValueChanged<bool> change) =>
      FilterChip(
        label: Text(label),
        selected: value,
        onSelected: _saving || _schema == null
            ? null
            : (v) {
                setState(() => change(v));
                _load(0);
              },
      );

  Widget _tools(bool wide) {
    final search = FTextField(
      hint: '搜索词语或编码',
      enabled: !_saving && _schema != null,
      prefixBuilder: (_, _, _) => Padding(
        padding: const EdgeInsets.only(left: 12),
        child: Icon(
          FLucideIcons.search,
          size: 16,
          color: AppPalette.of(context).muted,
        ),
      ),
      control: FTextFieldControl.lifted(
        value: _search,
        onChange: (value) {
          final changed = _search.text != value.text;
          setState(() => _search = value);
          if (!changed) return;
          _debounce?.cancel();
          ++_request;
          setState(() {
            _page = null;
            _loading = true;
          });
          _debounce = Timer(const Duration(milliseconds: 250), () => _load(0));
        },
      ),
      onSubmit: (_) {
        _debounce?.cancel();
        _load(0);
      },
    );
    final tables = _selector(
      label: '来源词表',
      showLabel: false,
      choices: {'': '全部词表', for (final t in _tables) t: t},
      value: _tables.contains(_table) ? _table : '',
      onChange: (t) {
        setState(() => _table = t.isEmpty ? null : t);
        _load(0);
      },
    );
    final filters = [
      _filter('仅重码', _homographs, (v) => _homographs = v),
      _filter('仅已修改', _modified, (v) => _modified = v),
    ];
    if (wide) {
      return Row(
        spacing: 8,
        children: [
          Expanded(flex: 3, child: search),
          Expanded(flex: 2, child: tables),
          ...filters,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        search,
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(width: 145, child: tables),
            ...filters,
          ],
        ),
      ],
    );
  }

  Widget _results(bool wide) {
    final palette = AppPalette.of(context);
    final page = _page;
    final side = wide ? 20.0 : 12.0;
    return Material(
      color: palette.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: palette.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(side, 12, side, 12),
            child: Column(
              spacing: 10,
              children: [
                Row(
                  spacing: 10,
                  children: [
                    Text(
                      '词条',
                      style: context.theme.typography.body.lg.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (page != null)
                      Text(
                        '共 ${page.total} 条',
                        style: context.theme.typography.body.sm.copyWith(
                          color: palette.muted,
                        ),
                      ),
                    const Spacer(),
                    if (_search.text.trim().isNotEmpty)
                      TextButton(
                        onPressed: _saving || _schema == null
                            ? null
                            : () => _edit(_search.text.trim()),
                        child: const Text('编辑此编码'),
                      ),
                  ],
                ),
                _tools(wide),
              ],
            ),
          ),
          if (_loading || _saving) const LinearProgressIndicator(minHeight: 2),
          LayoutBuilder(
            builder: (context, area) {
              final detailed = area.maxWidth >= 560;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _DictionaryLine(detailed: detailed),
                  if (page != null)
                    for (final row in page.rows)
                      _DictionaryLine(
                        detailed: detailed,
                        row: row,
                        onPress: _saving
                            ? null
                            : () => _edit(row.code, focusWord: row.word),
                      ),
                ],
              );
            },
          ),
          if (page != null && page.rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: Text('没有匹配的词条', style: TextStyle(color: palette.muted)),
              ),
            ),
          if (page != null && page.total > 0)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: side, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${_offset + 1}–${_offset + page.rows.length} / ${page.total}',
                      style: context.theme.typography.body.sm.copyWith(
                        color: palette.muted,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '上一页',
                    color: palette.ink,
                    disabledColor: palette.unselected,
                    icon: const Icon(FLucideIcons.chevronLeft, size: 18),
                    onPressed: _saving || _offset == 0
                        ? null
                        : () => _load(_offset - pageSize),
                  ),
                  IconButton(
                    tooltip: '下一页',
                    color: palette.ink,
                    disabledColor: palette.unselected,
                    icon: const Icon(FLucideIcons.chevronRight, size: 18),
                    onPressed: _saving || _offset + pageSize >= page.total
                        ? null
                        : () => _load(_offset + pageSize),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 720;
    final inset = wide ? 28.0 : 14.0;
    final deploy = _needsDeploy ? '重试部署' : '重新部署词库';
    Future<void> redeploy() async {
      await _deploy();
      if (mounted) await _load(0);
    }

    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        backgroundColor: palette.ground,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1080),
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      inset,
                      wide ? 16 : 8,
                      inset,
                      8,
                    ),
                    child: Row(
                      spacing: 8,
                      children: [
                        IconButton(
                          tooltip: '返回',
                          color: palette.ink,
                          icon: const Icon(FLucideIcons.arrowLeft),
                          onPressed: _saving
                              ? null
                              : () => Navigator.maybePop(context),
                        ),
                        Expanded(
                          child: Text(
                            'Rime 词库',
                            style: context.theme.typography.display.xl2
                                .copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (!c.isMobile)
                          IconButton(
                            tooltip: '打开方案词典目录',
                            color: palette.ink,
                            icon: const Icon(FLucideIcons.folderOpen, size: 19),
                            onPressed: () => c.openSchemeDirectory(_package),
                          ),
                        if (width < 420)
                          IconButton(
                            tooltip: deploy,
                            color: palette.ink,
                            icon: const Icon(FLucideIcons.refreshCw, size: 19),
                            onPressed: _saving || _schema == null
                                ? null
                                : redeploy,
                          )
                        else
                          ActionButton(
                            deploy,
                            compact: !wide,
                            primary: _needsDeploy,
                            icon: FLucideIcons.refreshCw,
                            onPress: _saving || _schema == null
                                ? null
                                : redeploy,
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(inset, 8, inset, 24),
                      children: [
                        _scope(wide),
                        if (_keytao && _account != null && _showSync)
                          Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: _syncSettings(),
                          ),
                        SizedBox(height: wide ? 20 : 12),
                        if (_status case final status?)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              status,
                              style: context.theme.typography.body.sm,
                            ),
                          ),
                        if (_error case final error?) ErrorMessage(error),
                        _results(wide),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DictionaryLine extends StatelessWidget {
  const _DictionaryLine({required this.detailed, this.row, this.onPress});

  final bool detailed;
  final core.DictionaryRowDto? row;
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final type = context.theme.typography.body;
    final entry = row;
    final heading = entry == null;
    final muted = type.sm.copyWith(color: palette.muted);
    final codeStyle = muted.copyWith(
      fontFamily: 'monospace',
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final cells = Row(
      spacing: detailed ? 16 : 8,
      children: [
        Expanded(
          flex: 4,
          child: Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                entry?.word ?? '词语',
                style: heading
                    ? muted
                    : type.md.copyWith(fontWeight: FontWeight.w600),
              ),
              if (entry?.overridden == true) const AppBadge('已修改'),
            ],
          ),
        ),
        Expanded(
          flex: detailed ? 2 : 3,
          child: Text(
            entry?.code ?? '编码',
            style: heading ? muted : codeStyle.copyWith(color: palette.ink),
          ),
        ),
        if (detailed) ...[
          Expanded(flex: 3, child: Text(entry?.table ?? '来源词表', style: muted)),
          SizedBox(
            width: 62,
            child: Text(
              entry == null
                  ? '权重'
                  : entry.weight.isEmpty
                  ? '—'
                  : entry.weight,
              textAlign: TextAlign.end,
              style: heading ? muted : codeStyle,
            ),
          ),
        ],
        SizedBox(
          width: 14,
          child: heading
              ? null
              : Icon(FLucideIcons.chevronRight, size: 14, color: palette.muted),
        ),
      ],
    );
    final line = Container(
      padding: EdgeInsets.symmetric(
        horizontal: detailed ? 20 : 12,
        vertical: heading ? 8 : 10,
      ),
      constraints: BoxConstraints(minHeight: heading ? 32 : 44),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: heading ? palette.controlSurface : null,
        border: Border(bottom: BorderSide(color: palette.hairline)),
      ),
      child: detailed || entry == null
          ? cells
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                cells,
                Text(
                  [
                    entry.table,
                    if (entry.weight.isNotEmpty) '权重 ${entry.weight}',
                  ].join(' · '),
                  style: type.xs.copyWith(color: palette.muted),
                ),
              ],
            ),
    );
    return heading ? line : InkWell(onTap: onPress, child: line);
  }
}

class _ChainEdit {
  const _ChainEdit(
    this.words, {
    this.recodeWord,
    this.newCode,
    this.restore = false,
    this.draft = false,
  });
  final List<String> words;
  final String? recodeWord, newCode;
  final bool restore, draft;
}

class _ChainEditor extends StatefulWidget {
  const _ChainEditor({
    required this.code,
    required this.words,
    required this.offerDraft,
    this.focusWord,
  });
  final String code;
  final List<String> words;
  final String? focusWord;
  final bool offerDraft;
  @override
  State<_ChainEditor> createState() => _ChainEditorState();
}

class _ChainEditorState extends State<_ChainEditor> {
  late final _words = [...widget.words];
  late bool _draft = widget.offerDraft;
  String? _recodeWord, _newCode;
  void _move(int from, int to) =>
      setState(() => _words.insert(to, _words.removeAt(from)));

  Future<void> _input({String? recodeWord}) async {
    var text = '';
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(recodeWord == null ? '添加词条' : '修改「$recodeWord」的编码'),
        content: TextField(
          autofocus: true,
          decoration: InputDecoration(
            labelText: recodeWord == null ? '词语' : '新编码',
          ),
          onChanged: (value) => text = value,
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, text.trim()),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (!mounted || value == null || value.isEmpty) return;
    setState(() {
      if (recodeWord == null) {
        if (!_words.contains(value)) _words.add(value);
      } else if (value != widget.code) {
        _recodeWord = recodeWord;
        _newCode = value;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final changed =
        _recodeWord != null || jsonEncode(_words) != jsonEncode(widget.words);
    return Scaffold(
      appBar: AppBar(
        title: Text('同码词条 · ${widget.code}'),
        actions: [
          TextButton(
            onPressed: changed
                ? () => Navigator.pop(
                    context,
                    _ChainEdit(
                      _words,
                      recodeWord: _recodeWord,
                      newCode: _newCode,
                      draft: _draft && _recodeWord == null,
                    ),
                  )
                : null,
            child: const Text('保存并部署'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (widget.offerDraft)
              SwitchSetting(
                '纳入公共词库草稿',
                value: _draft,
                onChanged: (v) => setState(() => _draft = v),
              ),
            Wrap(
              spacing: 12,
              children: [
                TextButton(onPressed: _input, child: const Text('添加词条')),
                TextButton(
                  onPressed: () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text('还原 ${widget.code} 的词典顺序？'),
                        content: const Text('将移除这个编码的本地新增、隐藏和排序覆盖。'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('取消'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('还原'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed == true && context.mounted) {
                      Navigator.pop(
                        context,
                        _ChainEdit(widget.words, restore: true),
                      );
                    }
                  },
                  child: const Text('还原此编码'),
                ),
              ],
            ),
            Expanded(
              child: ReorderableListView.builder(
                itemCount: _words.length,
                buildDefaultDragHandles: false,
                onReorderItem: _move,
                itemBuilder: (_, i) {
                  final w = _words[i];
                  return ListTile(
                    key: ValueKey(w),
                    selected: w == widget.focusWord,
                    leading: ReorderableDragStartListener(
                      index: i,
                      child: const Icon(
                        Icons.drag_handle,
                        semanticLabel: '拖动排序',
                      ),
                    ),
                    title: Text(w),
                    subtitle: _recodeWord == w ? Text('新编码 $_newCode') : null,
                    trailing: PopupMenuButton<String>(
                      tooltip: '编辑 $w',
                      onSelected: (action) {
                        if (action == 'top') _move(i, 0);
                        if (action == 'recode') _input(recodeWord: w);
                        if (action == 'remove') {
                          setState(() {
                            _words.removeAt(i);
                            if (_recodeWord == w) {
                              _recodeWord = null;
                              _newCode = null;
                            }
                          });
                        }
                      },
                      itemBuilder: (_) => [
                        if (i != 0)
                          const PopupMenuItem(value: 'top', child: Text('置顶')),
                        if (widget.words.contains(w))
                          const PopupMenuItem(
                            value: 'recode',
                            child: Text('修改编码'),
                          ),
                        const PopupMenuItem(
                          value: 'remove',
                          child: Text('隐藏此词'),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
