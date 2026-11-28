import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../rust/api/core.dart' as core;
import '../rust/api/types.dart';
import 'login.dart';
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
  final _search = TextEditingController();
  Timer? _debounce;
  int _request = 0;
  int _offset = 0;
  String? _table;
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
    _search.text = widget.initialCode ?? '';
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
    _search.dispose();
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
      _schema = null;
      _page = null;
      _error = null;
      _loading = true;
      _offset = 0;
      _status = null;
      _needsDeploy = false;
      if (!initial) _search.clear();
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
      if (mounted && request == _request) setState(() => _page = page);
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

  @override
  Widget build(BuildContext context) {
    final packages = {
      _package,
      for (final p in c.isolatedPackages) p.packageKey,
      for (final p in c.installedPackages) p.schemeKey,
    };
    final page = _page;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Rime 词库')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Wrap(
                spacing: 16,
                children: [
                  DropdownButton<String>(
                    value: _package,
                    items: [
                      for (final p in packages)
                        DropdownMenuItem(
                          value: p,
                          child: Text(c.packageDisplayName(p)),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (p) {
                            if (p != null) _selectPackage(p);
                          },
                  ),
                  if (_schemas.isNotEmpty)
                    DropdownButton<String>(
                      value: _schema,
                      items: [
                        for (final s in _schemas)
                          DropdownMenuItem(
                            value: s.id,
                            child: Text(s.name.isEmpty ? s.id : s.name),
                          ),
                      ],
                      onChanged: _saving
                          ? null
                          : (s) {
                              setState(() {
                                _schema = s;
                                _table = null;
                                _status = null;
                              });
                              _load(0);
                              _refreshDrafts();
                            },
                    ),
                ],
              ),
              if (_keytao && _account == null)
                ListTile(
                  title: const Text('登录或注册后可同步个人词库、创建公共草稿'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showAccountDialog(context, c),
                ),
              if (_keytao && _account != null) ...[
                SwitchSetting(
                  '自动创建公共词库草稿',
                  value: _enabled,
                  onChanged: _saving ? null : _setEnabled,
                  hint: '符合规则的新词和同码调序会传到加词平台，确认后提交审核。',
                ),
                for (final draft in _drafts)
                  ListTile(
                    title: Text('审核草稿 · ${(draft['items'] as List).length} 条'),
                    subtitle: Text(
                      (draft['items'] as List)
                          .map((item) => item['word'])
                          .take(6)
                          .join('、'),
                    ),
                    onTap: _saving ? null : () => _review(draft),
                  ),
              ],
              TextField(
                controller: _search,
                enabled: !_saving && _schema != null,
                decoration: const InputDecoration(
                  labelText: '搜索词语或编码',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (_) {
                  _debounce?.cancel();
                  ++_request;
                  setState(() {
                    _page = null;
                    _loading = true;
                  });
                  _debounce = Timer(
                    const Duration(milliseconds: 250),
                    () => _load(0),
                  );
                },
                onSubmitted: (_) {
                  _debounce?.cancel();
                  _load(0);
                },
              ),
              Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (page != null)
                    DropdownButton<String>(
                      value: page.tables.contains(_table) ? _table : '',
                      items: [
                        const DropdownMenuItem(value: '', child: Text('全部词表')),
                        for (final name in page.tables)
                          DropdownMenuItem(value: name, child: Text(name)),
                      ],
                      onChanged: _saving
                          ? null
                          : (v) {
                              setState(
                                () => _table = v?.isEmpty == true ? null : v,
                              );
                              _load(0);
                            },
                    ),
                  FilterChip(
                    label: const Text('仅重码'),
                    selected: _homographs,
                    onSelected: _saving
                        ? null
                        : (v) {
                            setState(() => _homographs = v);
                            _load(0);
                          },
                  ),
                  FilterChip(
                    label: const Text('仅已修改'),
                    selected: _modified,
                    onSelected: _saving
                        ? null
                        : (v) {
                            setState(() => _modified = v);
                            _load(0);
                          },
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed:
                        _saving ||
                            _schema == null ||
                            _search.text.trim().isEmpty
                        ? null
                        : () => _edit(_search.text.trim()),
                    child: const Text('编辑此编码'),
                  ),
                  if (!c.isMobile)
                    TextButton(
                      onPressed: () => c.openSchemeDirectory(_package),
                      child: const Text('打开方案词典目录'),
                    ),
                  TextButton(
                    onPressed: _saving || _schema == null
                        ? null
                        : () async {
                            await _deploy();
                            if (mounted) await _load(0);
                          },
                    child: Text(_needsDeploy ? '重试部署' : '重新部署词库'),
                  ),
                ],
              ),
              if (_status != null) Text(_status!),
              if (_keytao && _account != null)
                ListenableBuilder(
                  listenable: c,
                  builder: (_, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextButton(
                        onPressed: _saving || c.busy || c.syncingDictionary
                            ? null
                            : () async {
                                await c.syncUserDictionary();
                                if (mounted) await _load(0);
                              },
                        child: Text(
                          c.syncingDictionary ? '正在同步个人词库…' : '同步个人词库',
                        ),
                      ),
                      if (c.accountError case final error?)
                        ErrorMessage(error)
                      else if (c.accountMessage case final message?)
                        Text(message),
                      if (c.pendingDictionarySync != null)
                        TextButton(
                          onPressed: () =>
                              openUserWords(context, c, schemeKey: 'keytao'),
                          child: const Text('查看待确认的删除'),
                        ),
                    ],
                  ),
                ),
              if (_error != null) ErrorMessage(_error!),
              if (_loading || _saving) const LinearProgressIndicator(),
              if (page != null) ...[
                for (final row in page.rows)
                  ListTile(
                    title: Text(row.word),
                    subtitle: Text(
                      [
                        row.code,
                        row.table,
                        if (row.weight.isNotEmpty) '权重 ${row.weight}',
                        if (row.overridden) '已修改',
                      ].join(' · '),
                    ),
                    onTap: _saving
                        ? null
                        : () => _edit(row.code, focusWord: row.word),
                  ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      tooltip: '上一页',
                      icon: const Icon(Icons.chevron_left),
                      onPressed: _saving || _offset == 0
                          ? null
                          : () => _load(_offset - pageSize),
                    ),
                    Text(
                      page.total == 0
                          ? '没有匹配的词条'
                          : '${_offset + 1}–${_offset + page.rows.length} / ${page.total}',
                    ),
                    IconButton(
                      tooltip: '下一页',
                      icon: const Icon(Icons.chevron_right),
                      onPressed: _saving || _offset + pageSize >= page.total
                          ? null
                          : () => _load(_offset + pageSize),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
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
