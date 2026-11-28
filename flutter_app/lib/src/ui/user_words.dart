import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../app/controller.dart';
import '../app/options.dart';
import '../rust/api/core.dart' as core;
import '../rust/api/types.dart';
import 'widgets.dart';

bool _hasConflict(UserWordComparisonDto comparison) =>
    comparison.status == 'code_taken' || comparison.status == 'word_has_code';

String _wordKey(String word, String code, [bool remove = false]) =>
    jsonEncode([word, code, remove]);

List<Map<String, dynamic>> _submissionObjects(Object? value) =>
    (value as List<dynamic>).cast<Map<String, dynamic>>();

({int valid, int invalid}) _previewRimeDictText(String text) {
  final lines = const LineSplitter().convert(text);
  var index = 0;
  var firstNonBlank = 0;
  while (firstNonBlank < lines.length &&
      lines[firstNonBlank].trim().isEmpty) {
    firstNonBlank++;
  }
  if (firstNonBlank < lines.length && lines[firstNonBlank].trim() == '---') {
    var cursor = firstNonBlank + 1;
    while (cursor < lines.length) {
      if (lines[cursor].trim() == '...') {
        index = cursor + 1;
        break;
      }
      cursor++;
    }
  }
  var valid = 0;
  var invalid = 0;
  for (; index < lines.length; index++) {
    final trimmed = lines[index].trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final raw = lines[index].replaceAll('\r', '');
    String word;
    String code;
    if (raw.contains('\t')) {
      final parts = raw.split('\t');
      if (parts.length < 2) {
        invalid++;
        continue;
      }
      word = parts[0].trim();
      code = parts[1].trim();
    } else {
      final parts = trimmed.split(RegExp(r'\s+'));
      if (parts.length < 2) {
        invalid++;
        continue;
      }
      word = parts[0];
      code = parts[1];
    }
    if (word.isEmpty ||
        code.isEmpty ||
        RegExp(r'[\t\r\n]').hasMatch(word) ||
        RegExp(r'\s').hasMatch(code)) {
      invalid++;
    } else {
      valid++;
    }
  }
  return (valid: valid, invalid: invalid);
}

Future<bool> _confirmSubmissionSheet(
  BuildContext context,
  Map<String, dynamic> preview,
) async {
  final items = _submissionObjects(preview['items']);
  final conflicts = _submissionObjects(preview['conflicts']);
  final warnings = _submissionObjects(preview['warnings']);
  return await showFSheet<bool>(
        context: context,
        side: FLayout.btt,
        mainAxisMaxRatio: 0.9,
        useSafeArea: true,
        builder: (sheetContext) => Padding(
          padding: EdgeInsets.symmetric(
            horizontal: MediaQuery.sizeOf(sheetContext).width >= 720 ? 32 : 16,
            vertical: 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Text(
                  '提交到加词平台',
                  style: sheetContext.theme.typography.display.lg,
                ),
                for (final item in items)
                  Text('${item['word']} · ${item['code']}'),
                if (conflicts.isNotEmpty) ...[
                  Text('冲突 ${conflicts.length}'),
                  for (final conflict in conflicts)
                    _SubmissionDetail(detail: conflict),
                ],
                if (warnings.isNotEmpty) ...[
                  Text('警告 ${warnings.length}'),
                  for (final warning in warnings)
                    _SubmissionDetail(detail: warning),
                ],
                Align(
                  alignment: Alignment.centerRight,
                  child: ActionRow(
                    children: [
                      ActionButton(
                        AppStrings.cancel,
                        onPress: () => Navigator.pop(sheetContext, false),
                      ),
                      ActionButton(
                        '确认提交',
                        primary: true,
                        onPress: conflicts.isEmpty
                            ? () => Navigator.pop(sheetContext, true)
                            : null,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ) ??
      false;
}

Future<void> showQuickAddUserWordDialog(
  BuildContext context,
  AppController controller, {
  String? schemaId,
  String? initialWord,
  String? initialCode,
}) async {
  final resolvedScheme = (schemaId != null && schemaId.isNotEmpty
          ? schemeKeyFromSchemas([schemaId])
          : null) ??
      controller.activeSchemeKey;
  _UserWordEditor editor([Animation<double>? animation]) => _UserWordEditor(
    controller: controller,
    schemeKey: resolvedScheme,
    schemaId: schemaId,
    initialWord: initialWord,
    initialCode: initialCode,
    quickAdd: true,
    animation: animation,
    lookup: (word, code) =>
        core.lookupUserWord(schemeKey: resolvedScheme, word: word, code: code),
    onChanged: () => controller.markUserWordsChanged(resolvedScheme),
  );
  if (MediaQuery.sizeOf(context).width >= 640) {
    await showFDialog<bool>(
      context: context,
      builder: (_, _, animation) => editor(animation),
    );
  } else {
    await showFSheet<bool>(
      context: context,
      side: FLayout.btt,
      mainAxisMaxRatio: 1,
      useSafeArea: true,
      resizeToAvoidBottomInset: false,
      builder: (_) => editor(),
    );
  }
}

Future<void> openUserWords(
  BuildContext context,
  AppController controller, {
  String? schemeKey,
  bool conflictsOnly = false,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => UserWordsPage(
      controller: controller,
      schemeKey: schemeKey ?? controller.activeSchemeKey,
      conflictsOnly: conflictsOnly,
    ),
  ),
);

class UserWordsNotice extends StatelessWidget {
  const UserWordsNotice({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final report = c.userWordsReport;
    final error = c.userWordsReportError;
    if (report == null && error == null) return const SizedBox.shrink();
    return HairlineGridCell(
      child: Section(
        title: c.userWordsReportScheme == null
            ? '自造词'
            : '${c.packageDisplayName(c.userWordsReportScheme!)} · 自造词',
        icon: FLucideIcons.bookOpen,
        trailing: FButton.icon(
          variant: FButtonVariant.ghost,
          onPress: c.dismissUserWordsReport,
          child: const Icon(FLucideIcons.x, size: 16, semanticLabel: '关闭'),
        ),
        children: [
          if (report != null) ...[
            Text(
              '已移除重复 ${report.removed.length} 条，冲突 ${report.conflicts.length} 条',
            ),
            ActionRow(
              children: [
                ActionButton(
                  report.conflicts.isEmpty ? '查看自造词' : '查看冲突',
                  onPress: c.busy
                      ? null
                      : () => openUserWords(
                          context,
                          c,
                          schemeKey: c.userWordsReportScheme,
                          conflictsOnly: report.conflicts.isNotEmpty,
                        ),
                ),
              ],
            ),
          ],
          if (error != null) ErrorMessage(error),
        ],
      ),
    );
  }
}

class UserWordsPage extends StatefulWidget {
  const UserWordsPage({
    super.key,
    required this.controller,
    required this.schemeKey,
    this.conflictsOnly = false,
  });
  final AppController controller;
  final String schemeKey;
  final bool conflictsOnly;

  @override
  State<UserWordsPage> createState() => _UserWordsPageState();
}

class _UserWordsPageState extends State<UserWordsPage> {
  final _search = TextEditingController();
  late String _scheme = widget.schemeKey;
  late bool _conflictsOnly = widget.conflictsOnly;
  List<UserWordComparisonDto> _entries = [];
  List<UserWordDto> _stockWords = [];
  Timer? _stockDebounce;
  int _stockRequest = 0;
  int _pendingStockRequests = 0;
  bool _usedStockCache = false;
  bool _searchingStock = false;
  bool _loading = true;
  bool _saving = false;
  bool _comparisonAvailable = false;
  bool _pendingLoading = false;
  bool _opening = false;
  bool _confirmingSync = false;
  UserDictionarySyncDto? _shownSyncConfirmation;
  Object? _accountId;
  Object? _pendingAccountId;
  final Set<String> _selected = {};
  final Set<String> _pending = {};
  final Set<String> _submitted = {};
  final Set<String> _published = {};
  UserWordDto? _pendingDelete;
  Future<bool>? _deleteCommit;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _deleteSnackBar;
  ScaffoldMessengerState? _deleteMessenger;
  String? _error;
  int _request = 0;
  int _loadedRevision = -1;

  @override
  void initState() {
    super.initState();
    _accountId = widget.controller.accountUser?.id;
    widget.controller.addListener(_controllerChanged);
    unawaited(_openScheme());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_controllerChanged);
    unawaited(_commitPendingDelete());
    _stockDebounce?.cancel();
    if (_usedStockCache && _pendingStockRequests == 0) {
      unawaited(core.releaseUserWordsStockCache());
    }
    _search.dispose();
    super.dispose();
  }

  void _controllerChanged() {
    final c = widget.controller;
    if (_accountId != c.accountUser?.id) {
      _accountId = c.accountUser?.id;
      _pendingAccountId = null;
      setState(() {
        _pending.clear();
        _submitted.clear();
        _selected.clear();
      });
      if (_accountId != null && c.isKeytaoScheme(_scheme)) {
        c.scheduleUserDictionarySync();
      }
    }
    if (!widget.controller.busy &&
        !_loading &&
        !_saving &&
        _pendingDelete == null &&
        _loadedRevision != widget.controller.userWordsRevision) {
      unawaited(_load());
    }
    if (c.isKeytaoScheme(_scheme) &&
        c.accountUser != null &&
        _pendingAccountId != c.accountUser?.id &&
        !c.busy &&
        !_loading &&
        !_saving &&
        !_opening &&
        !_pendingLoading) {
      unawaited(_refreshPending());
    }
    final confirmation = c.pendingDictionarySync;
    if (c.isKeytaoScheme(_scheme) &&
        confirmation != null &&
        !identical(confirmation, _shownSyncConfirmation) &&
        !c.busy &&
        !_loading &&
        !_saving &&
        !_opening &&
        !_pendingLoading &&
        !_confirmingSync) {
      _shownSyncConfirmation = confirmation;
      _confirmingSync = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_confirmPendingSync(confirmation));
      });
    }
  }

  Future<void> _openScheme() async {
    _opening = true;
    try {
      await _load();
      if (!mounted || !widget.controller.isKeytaoScheme(_scheme)) return;
      final c = widget.controller;
      if (c.accountUser == null) return;
      if (c.pendingDictionarySync != null) return;
      if (c.busy) {
        c.scheduleUserDictionarySync();
      } else {
        await _sync(automatic: true);
      }
    } finally {
      _opening = false;
      if (mounted) _controllerChanged();
    }
  }

  Future<void> _refreshPending() async {
    final c = widget.controller;
    final account = c.accountUser?.id;
    if (account == null || _pendingLoading || c.busy) return;
    setState(() => _pendingLoading = true);
    _pendingAccountId = account;
    try {
      final entries = _submissionObjects(
        jsonDecode(await core.accountPendingWords()),
      );
      if (!mounted || c.accountUser?.id != account) return;
      setState(() {
        _pending
          ..clear()
          ..addAll([
            for (final entry in entries)
              _wordKey(entry['word'] as String, entry['code'] as String),
          ]);
        _selected.removeAll(_pending);
      });
    } catch (failure) {
      await c.reloadAccountSession();
      if (mounted) setState(() => _error = errorText(failure));
    } finally {
      if (mounted) {
        setState(() => _pendingLoading = false);
        _controllerChanged();
      }
    }
  }

  bool _canSubmit(UserWordComparisonDto comparison) {
    final entry = comparison.entry;
    final key = _wordKey(entry.word, entry.code);
    return widget.controller.accountUser != null &&
        !entry.remove &&
        comparison.status != 'stock' &&
        widget.controller.isKeytaoScheme(_scheme) &&
        _comparisonAvailable &&
        comparison.status != 'identical' &&
        !_pending.contains(key) &&
        !_submitted.contains(key) &&
        !_published.contains(key);
  }

  Future<void> _load() async {
    if (widget.controller.busy) {
      setState(() => _loading = false);
      return;
    }
    final request = ++_request;
    final revision = widget.controller.userWordsRevision;
    setState(() {
      _loading = true;
      _error = null;
      _entries = [];
      _comparisonAvailable = false;
    });
    try {
      final words = await core.listUserWords(schemeKey: _scheme);
      var entries = [
        for (final word in words)
          UserWordComparisonDto(
            entry: word,
            status: word.remove ? 'removed' : 'none',
            words: const [],
            codes: const [],
          ),
      ];
      String? comparisonError;
      var comparisonAvailable = false;
      try {
        entries = await core.compareUserWords(schemeKey: _scheme);
        comparisonAvailable = true;
      } catch (failure) {
        comparisonError = errorText(failure);
      }
      if (mounted && request == _request) {
        setState(() {
          _entries = entries;
          _comparisonAvailable = comparisonAvailable;
          _selected.retainAll({
            for (final comparison in entries)
              if (_canSubmit(comparison))
                _wordKey(comparison.entry.word, comparison.entry.code),
          });
          _error = comparisonError;
        });
      }
    } catch (failure) {
      if (mounted && request == _request) {
        setState(() => _error = errorText(failure));
      }
    } finally {
      if (mounted && request == _request) {
        setState(() {
          _loadedRevision = revision;
          _loading = false;
        });
        _searchChanged();
        _controllerChanged();
      }
    }
  }

  Future<T> _trackStockRequest<T>(Future<T> request) async {
    _usedStockCache = true;
    _pendingStockRequests++;
    try {
      return await request;
    } finally {
      _pendingStockRequests--;
      if (_pendingStockRequests == 0 && !mounted) {
        unawaited(core.releaseUserWordsStockCache());
      }
    }
  }

  void _searchChanged() {
    _stockDebounce?.cancel();
    final request = ++_stockRequest;
    final scheme = _scheme;
    final query = _search.text.trim();
    setState(() {
      _stockWords = [];
      _searchingStock =
          widget.controller.isKeytaoScheme(scheme) && query.isNotEmpty;
    });
    if (!_searchingStock) return;
    _stockDebounce = Timer(const Duration(milliseconds: 180), () async {
      try {
        final words = await _trackStockRequest(
          core.searchStockWords(schemeKey: scheme, query: query),
        );
        if (!mounted || request != _stockRequest) return;
        setState(() => _stockWords = words);
      } catch (failure) {
        if (mounted && request == _stockRequest) {
          setState(() => _error = errorText(failure));
        }
      } finally {
        if (mounted && request == _stockRequest) {
          setState(() => _searchingStock = false);
        }
      }
    });
  }

  Future<void> _setRemoved(UserWordDto entry, bool remove) async {
    if (!await _commitPendingDelete() || !mounted) return;
    final scheme = _scheme;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await core.setUserWordRemoved(
        schemeKey: scheme,
        word: entry.word,
        code: entry.code,
        remove: remove,
      );
      widget.controller.markUserWordsChanged(scheme);
    } catch (failure) {
      if (mounted) setState(() => _error = errorText(failure));
      return;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (mounted) await _load();
  }

  Future<void> _edit([UserWordDto? entry]) async {
    if (!await _commitPendingDelete() || !mounted) return;
    final scheme = _scheme;
    _UserWordEditor editor([Animation<double>? animation]) => _UserWordEditor(
      controller: widget.controller,
      schemeKey: scheme,
      entry: entry,
      animation: animation,
      lookup: (word, code) => _trackStockRequest(
        core.lookupUserWord(schemeKey: scheme, word: word, code: code),
      ),
      onChanged: () => widget.controller.markUserWordsChanged(scheme),
    );
    final bool? changed;
    if (MediaQuery.sizeOf(context).width >= 640) {
      changed = await showFDialog<bool>(
        context: context,
        builder: (_, _, animation) => editor(animation),
      );
    } else {
      changed = await showFSheet<bool>(
        context: context,
        side: FLayout.btt,
        mainAxisMaxRatio: 1,
        useSafeArea: true,
        resizeToAvoidBottomInset: false,
        builder: (_) => editor(),
      );
    }
    if (!mounted) return;
    if (changed == true) _controllerChanged();
    if (changed == false) {
      await _load();
      if (mounted) setState(() => _error = '词条已变更，已刷新');
    }
  }

  Future<void> _delete(UserWordDto entry) async {
    if (!await _commitPendingDelete() || !mounted) return;
    final c = widget.controller;
    final scheme = _scheme;
    setState(() => _pendingDelete = entry);
    c.setUserWordDeletePending(scheme, true);
    final messenger = ScaffoldMessenger.of(context);
    messenger.removeCurrentSnackBar();
    late final ScaffoldFeatureController<SnackBar, SnackBarClosedReason>
    snackbar;
    snackbar = messenger.showSnackBar(
      SnackBar(
        content: Text('已删除 ${entry.word}'),
        persist: false,
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            if (_deleteCommit != null ||
                !identical(_deleteSnackBar, snackbar) ||
                !identical(_pendingDelete, entry)) {
              return;
            }
            setState(() => _pendingDelete = null);
            _deleteSnackBar = null;
            _deleteMessenger = null;
            c.setUserWordDeletePending(scheme, false);
          },
        ),
      ),
    );
    _deleteSnackBar = snackbar;
    _deleteMessenger = messenger;
    await snackbar.closed;
    if (!identical(_deleteSnackBar, snackbar)) return;
    _deleteSnackBar = null;
    _deleteMessenger = null;
    if (identical(_pendingDelete, entry)) await _commitPendingDelete();
  }

  Future<bool> _commitPendingDelete() {
    final entry = _pendingDelete;
    if (entry == null) return Future.value(true);
    return _deleteCommit ??= _persistDelete(entry, _scheme);
  }

  Future<bool> _persistDelete(UserWordDto entry, String scheme) async {
    final c = widget.controller;
    _deleteMessenger?.removeCurrentSnackBar();
    String? failureMessage;
    try {
      // Defer the write until undo expires, or flush before the next action.
      await core.deleteUserWord(
        schemeKey: scheme,
        id: entry.id,
        expectedWord: entry.word,
        expectedCode: entry.code,
      );
      c.markUserWordsChanged(scheme);
    } catch (failure) {
      final message = errorText(failure);
      failureMessage = message.contains('Stale user word')
          ? '词条已变更，已刷新'
          : message;
      c.error = failureMessage;
      c.addOperationLogs(['[ERROR] $failureMessage']);
    } finally {
      c.setUserWordDeletePending(scheme, false);
    }
    _pendingDelete = null;
    _deleteSnackBar = null;
    _deleteMessenger = null;
    if (mounted) {
      setState(() {});
      await _load();
      if (mounted && failureMessage != null) {
        setState(() => _error = failureMessage);
      }
    }
    _deleteCommit = null;
    return failureMessage == null;
  }

  Future<void> _deploy() async {
    if (!await _commitPendingDelete() || !mounted) return;
    setState(() => _saving = true);
    final result = await widget.controller.deployActivePackage(
      schemeKey: _scheme,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (!result) _error = widget.controller.error ?? AppStrings.deployFailed;
    });
  }

  Future<void> _sync({bool automatic = false}) async {
    if (!await _commitPendingDelete() || !mounted) return;
    final c = widget.controller;
    if (_saving || _pendingLoading || c.busy || c.accountUser == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final synced = await c.syncUserDictionary(automatic: automatic);
      _pendingAccountId = synced ? null : c.accountUser?.id;
      if (mounted && !synced) setState(() => _error = c.accountError);
    } catch (failure) {
      if (mounted) setState(() => _error = errorText(failure));
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        _controllerChanged();
      }
    }
  }

  Future<void> _confirmPendingSync(UserDictionarySyncDto pending) async {
    if (!await _commitPendingDelete() || !mounted) return;
    final c = widget.controller;
    final account = c.accountUser?.id;
    try {
      final confirmed = await showFSheet<bool>(
        context: context,
        side: FLayout.btt,
        mainAxisMaxRatio: 0.9,
        useSafeArea: true,
        builder: (sheetContext) => Padding(
          padding: EdgeInsets.symmetric(
            horizontal: MediaQuery.sizeOf(sheetContext).width >= 720 ? 32 : 16,
            vertical: 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Text('确认同步删除', style: sheetContext.theme.typography.display.lg),
                if (pending.localDeletions.isNotEmpty) ...[
                  Text('本地删除 ${pending.localDeletions.length} 条'),
                  for (final entry in pending.localDeletions)
                    Text(
                      '${entry.word} · ${entry.code}${entry.remove ? ' · 已移除' : ''}',
                    ),
                ],
                if (pending.serverDeletions.isNotEmpty) ...[
                  Text('云端删除 ${pending.serverDeletions.length} 条'),
                  for (final entry in pending.serverDeletions)
                    Text(
                      '${entry.word} · ${entry.code}${entry.remove ? ' · 已移除' : ''}',
                    ),
                ],
                Align(
                  alignment: Alignment.centerRight,
                  child: ActionRow(
                    children: [
                      ActionButton(
                        AppStrings.cancel,
                        onPress: () => Navigator.pop(sheetContext, false),
                      ),
                      ActionButton(
                        '确认删除并同步',
                        primary: true,
                        onPress:
                            pending.localDeletions.isEmpty &&
                                pending.serverDeletions.isEmpty
                            ? null
                            : () => Navigator.pop(sheetContext, true),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (!mounted ||
          account == null ||
          c.accountUser?.id != account ||
          !identical(c.pendingDictionarySync, pending)) {
        return;
      }
      if (confirmed != true) {
        c.dismissDictionarySyncConfirmation();
        return;
      }
      if (!await c.syncUserDictionary(confirmedDeletions: pending) && mounted) {
        setState(() => _error = c.accountError);
      }
    } finally {
      _confirmingSync = false;
      if (mounted) _controllerChanged();
    }
  }

  Future<bool> _confirmSubmission(Map<String, dynamic> preview) =>
      _confirmSubmissionSheet(context, preview);

  Future<void> _submitSelected() async {
    if (!await _commitPendingDelete() || !mounted) return;
    final c = widget.controller;
    if (_saving ||
        _pendingLoading ||
        c.busy ||
        c.accountUser == null ||
        _selected.isEmpty) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final entriesJson = jsonEncode([
        for (final comparison in _entries)
          if (_canSubmit(comparison) &&
              _selected.contains(
                _wordKey(comparison.entry.word, comparison.entry.code),
              ))
            {'word': comparison.entry.word, 'code': comparison.entry.code},
      ]);
      final previewJson = await core.accountPrepareSubmission(
        entriesJson: entriesJson,
      );
      var preview = jsonDecode(previewJson) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        for (final entry in _submissionObjects(preview['already_published'])) {
          _published.add(
            _wordKey(entry['word'] as String, entry['code'] as String),
          );
        }
        for (final entry in _submissionObjects(preview['already_pending'])) {
          _pending.add(
            _wordKey(entry['word'] as String, entry['code'] as String),
          );
        }
        _selected
          ..removeAll(_published)
          ..removeAll(_pending);
      });
      if (_submissionObjects(preview['items']).isEmpty) return;
      while (mounted && await _confirmSubmission(preview)) {
        final result = jsonDecode(
          await core.accountSubmitWords(previewJson: jsonEncode(preview)),
        ) as Map<String, dynamic>;
        if (!mounted) return;
        if (result['confirmation']
            case final Map<String, dynamic> confirmation) {
          preview = confirmation;
          continue;
        }
        if (result['status'] != 'Submitted') {
          throw StateError('${result['status']}');
        }
        setState(() {
          for (final entry in _submissionObjects(result['items'])) {
            final key = _wordKey(
              entry['word'] as String,
              entry['code'] as String,
            );
            _submitted.add(key);
            _pending.add(key);
            _selected.remove(key);
          }
        });
        break;
      }
    } catch (failure) {
      await c.reloadAccountSession();
      if (mounted) setState(() => _error = errorText(failure));
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        _controllerChanged();
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final horizontalPadding = MediaQuery.sizeOf(context).width >= 720
          ? 32.0
          : 16.0;
      final blocked =
          c.busyWithoutPendingUserWordDeletes ||
          _loading ||
          _saving ||
          _confirmingSync ||
          _pendingLoading ||
          _deleteCommit != null;
      final query = _search.text.toLowerCase();
      final removed = {
        for (final comparison in _entries)
          if (comparison.entry.remove)
            _wordKey(comparison.entry.word, comparison.entry.code),
      };
      final entries =
          [
            ..._entries,
            for (final word in _stockWords)
              if (!removed.contains(_wordKey(word.word, word.code)))
                UserWordComparisonDto(
                  entry: word,
                  status: 'stock',
                  words: const [],
                  codes: const [],
                ),
          ].where((comparison) {
            final entry = comparison.entry;
            return (_pendingDelete == null ||
                    _wordKey(entry.word, entry.code, entry.remove) !=
                        _wordKey(
                          _pendingDelete!.word,
                          _pendingDelete!.code,
                          _pendingDelete!.remove,
                        )) &&
                (!_conflictsOnly || _hasConflict(comparison)) &&
                (entry.word.toLowerCase().contains(query) ||
                    entry.code.toLowerCase().contains(query));
          }).toList();
      final schemeKeys = {
        _scheme,
        for (final package in c.installedPackages) package.schemeKey,
      };
      return Scaffold(
        backgroundColor: context.theme.colors.background,
        body: FScaffold(
          childPad: false,
          header: SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                16,
                horizontalPadding,
                12,
              ),
              child: Row(
                children: [
                  FButton.icon(
                    variant: FButtonVariant.ghost,
                    onPress: () => Navigator.pop(context),
                    child: const Icon(
                      FLucideIcons.arrowLeft,
                      semanticLabel: '返回',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '自造词',
                      style: context.theme.typography.display.xl2.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  ActionButton(
                    '添加',
                    icon: FLucideIcons.plus,
                    onPress: blocked ? null : _edit,
                  ),
                ],
              ),
            ),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPadding,
                      0,
                      horizontalPadding,
                      16,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            spacing: 6,
                            children: [
                              for (final key in schemeKeys)
                                FButton(
                                  variant: key == _scheme
                                      ? FButtonVariant.outline
                                      : FButtonVariant.ghost,
                                  onPress: blocked
                                      ? null
                                      : () async {
                                          if (!await _commitPendingDelete() ||
                                              !mounted) {
                                            return;
                                          }
                                          setState(() {
                                            _scheme = key;
                                            _selected.clear();
                                          });
                                          unawaited(_openScheme());
                                        },
                                  child: Text(c.packageDisplayName(key)),
                                ),
                            ],
                          ),
                        ),
                        FTextField(
                          hint: '搜索词语或编码',
                          control: FTextFieldControl.managed(
                            controller: _search,
                            onChange: (_) => _searchChanged(),
                          ),
                        ),
                        ActionRow(
                          children: [
                            ActionButton(
                              _conflictsOnly ? '查看全部' : '仅看冲突',
                              onPress: () => setState(
                                () => _conflictsOnly = !_conflictsOnly,
                              ),
                            ),
                            if (c.isKeytaoScheme(_scheme) &&
                                c.accountUser != null) ...[
                              ActionButton(
                                '同步',
                                icon: FLucideIcons.refreshCw,
                                onPress: blocked ? null : _sync,
                              ),
                              ActionButton(
                                _selected.isEmpty
                                    ? '提交到加词平台'
                                    : '提交到加词平台 (${_selected.length})',
                                onPress: blocked || _selected.isEmpty
                                    ? null
                                    : _submitSelected,
                              ),
                            ],
                            if (!c.isKeytaoScheme(_scheme) &&
                                c.userWordsAffectActiveScheme(_scheme) &&
                                c.userWordsPendingDeploy.contains(
                                  c.activeSchemeKey,
                                ))
                              ActionButton(
                                '部署生效',
                                onPress: blocked ? null : _deploy,
                              ),
                          ],
                        ),
                        if (_loading || _searchingStock) const FProgress(),
                        if (_error case final error?) ErrorMessage(error),
                        if (_error == null && c.isKeytaoScheme(_scheme))
                          if (c.accountError case final error?)
                            ErrorMessage(error),
                      ],
                    ),
                  ),
                  Expanded(
                    child: !_loading && entries.isEmpty
                        ? Center(
                            child: Text(
                              _search.text.isNotEmpty || _conflictsOnly
                                  ? '没有匹配的词语'
                                  : '暂无自造词',
                              style: TextStyle(
                                color: context.theme.colors.mutedForeground,
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: EdgeInsets.fromLTRB(
                              horizontalPadding,
                              0,
                              horizontalPadding,
                              28,
                            ),
                            itemCount: entries.length,
                            separatorBuilder: (_, _) => Divider(
                              height: 1,
                              color: context.theme.colors.border,
                            ),
                            itemBuilder: (context, index) {
                              final comparison = entries[index];
                              final entry = comparison.entry;
                              final key = _wordKey(
                                entry.word,
                                entry.code,
                                entry.remove,
                              );
                              final stock = comparison.status == 'stock';
                              final canSubmit = _canSubmit(comparison);
                              return Padding(
                                key: ValueKey('$key:${comparison.status}'),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                child: Row(
                                  children: [
                                    if (canSubmit) ...[
                                      FCheckbox(
                                        value: _selected.contains(key),
                                        enabled: !blocked,
                                        semanticsLabel: '选择 ${entry.word}',
                                        onChange: (value) => setState(() {
                                          if (value) {
                                            _selected.add(key);
                                          } else {
                                            _selected.remove(key);
                                          }
                                        }),
                                      ),
                                      const SizedBox(width: 12),
                                    ],
                                    Expanded(
                                      child: FTappable(
                                        onPress:
                                            blocked || entry.remove || stock
                                            ? null
                                            : () => _edit(entry),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 10,
                                          ),
                                          child: Row(
                                            children: [
                                              Expanded(child: Text(entry.word)),
                                              if (entry.remove) ...[
                                                FBadge(
                                                  variant:
                                                      FBadgeVariant.outline,
                                                  child: const Text('已移除'),
                                                ),
                                                const SizedBox(width: 12),
                                              ],
                                              if (c.isKeytaoScheme(_scheme) &&
                                                  (_pending.contains(key) ||
                                                      _submitted.contains(
                                                        key,
                                                      ) ||
                                                      canSubmit)) ...[
                                                FBadge(
                                                  variant:
                                                      FBadgeVariant.outline,
                                                  child: Text(
                                                    _submitted.contains(key)
                                                        ? '已提交审核'
                                                        : _pending.contains(key)
                                                        ? '审核中'
                                                        : '可提交',
                                                  ),
                                                ),
                                                const SizedBox(width: 12),
                                              ],
                                              if (_hasConflict(comparison)) ...[
                                                FBadge(
                                                  variant:
                                                      FBadgeVariant.outline,
                                                  child: const Text('冲突'),
                                                ),
                                                const SizedBox(width: 12),
                                              ],
                                              ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                      maxWidth: 200,
                                                    ),
                                                child: Text(
                                                  entry.code,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: context
                                                        .theme
                                                        .colors
                                                        .mutedForeground,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    if (entry.remove || stock)
                                      ActionButton(
                                        entry.remove ? '恢复' : '移除',
                                        onPress: blocked
                                            ? null
                                            : () => _setRemoved(entry, stock),
                                      )
                                    else
                                      FButton.icon(
                                        variant: FButtonVariant.ghost,
                                        onPress: blocked
                                            ? null
                                            : () => _delete(entry),
                                        child: Icon(
                                          FLucideIcons.trash2,
                                          size: 16,
                                          semanticLabel: '删除 ${entry.word}',
                                        ),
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
          ),
        ),
      );
    },
  );
}

class _SubmissionDetail extends StatelessWidget {
  const _SubmissionDetail({required this.detail});
  final Map<String, dynamic> detail;

  @override
  Widget build(BuildContext context) {
    final current = detail['currentPhrase'] as Map<String, dynamic>?;
    final word = detail['word'] as String? ?? current?['word'] as String?;
    final code = detail['code'] as String?;
    final messages = <String>{
      if (detail['message'] case final String message) message,
      if (detail['impact'] case final String impact) impact,
      if (detail['suggestions'] case final List<dynamic> suggestions)
        for (final suggestion in suggestions.cast<Map<String, dynamic>>())
          if (suggestion['reason'] case final String reason) reason,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        if (word != null || code != null) Text([?word, ?code].join(' · ')),
        for (final message in messages)
          Text(
            message,
            style: context.theme.typography.body.sm.copyWith(
              color: context.theme.colors.mutedForeground,
            ),
          ),
      ],
    );
  }
}

class _UserWordEditor extends StatefulWidget {
  const _UserWordEditor({
    required this.controller,
    required this.schemeKey,
    required this.lookup,
    required this.onChanged,
    this.entry,
    this.animation,
    this.quickAdd = false,
    this.schemaId,
    this.initialWord,
    this.initialCode,
  });
  final AppController controller;
  final String schemeKey;
  final Future<UserWordComparisonDto> Function(String word, String code) lookup;
  final VoidCallback onChanged;
  final UserWordDto? entry;
  final Animation<double>? animation;
  final bool quickAdd;
  final String? schemaId;
  final String? initialWord;
  final String? initialCode;

  @override
  State<_UserWordEditor> createState() => _UserWordEditorState();
}

class _UserWordEditorState extends State<_UserWordEditor> {
  late final _word = TextEditingController(
    text: widget.entry?.word ?? widget.initialWord,
  );
  late final _code = TextEditingController(
    text: widget.entry?.code ?? widget.initialCode,
  );
  final _batch = TextEditingController();
  bool _batchMode = false;
  Timer? _debounce;
  int _request = 0;
  bool _submitted = false;
  bool _saving = false;
  String? _error;
  String? _hint;

  bool get _isKeytao => widget.controller.isKeytaoScheme(widget.schemeKey);

  String? get _wordError => _word.text.trim().isEmpty
      ? '请输入词语'
      : RegExp(r'[\t\r\n]').hasMatch(_word.text)
      ? '词语不能包含制表符或换行'
      : null;
  String? get _codeError => _code.text.isEmpty
      ? '请输入编码'
      : RegExp(r'\s').hasMatch(_code.text)
      ? '编码不能包含空白字符'
      : null;
  String? get _batchError {
    if (_batch.text.trim().isEmpty) return '请输入 Rime dict 格式词条';
    final summary = _previewRimeDictText(_batch.text);
    if (summary.valid == 0) return '未识别到有效词条，请使用“词语<Tab>编码”格式';
    return null;
  }

  @override
  void initState() {
    super.initState();
    _word.addListener(_lookup);
    _code.addListener(_lookup);
    _batch.addListener(_batchChanged);
    _lookup();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _word.dispose();
    _code.dispose();
    _batch.dispose();
    super.dispose();
  }

  void _batchChanged() {
    if (mounted) setState(() => _error = null);
  }

  void _lookup() {
    _debounce?.cancel();
    if (_batchMode) return;
    final request = ++_request;
    setState(() {
      _hint = null;
      _error = null;
    });
    if ((_word.text.isEmpty && _code.text.isEmpty) ||
        RegExp(r'[\t\r\n]').hasMatch(_word.text) ||
        RegExp(r'\s').hasMatch(_code.text)) {
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 180), () async {
      try {
        final comparison = await widget.lookup(_word.text, _code.text);
        if (!mounted || request != _request) return;
        setState(() {
          _hint = switch (comparison.status) {
            'identical' => '已在方案中',
            'code_taken' => '该编码已有：${comparison.words.join('、')}',
            'word_has_code' => '官方编码：${comparison.codes.join('、')}',
            _ => null,
          };
        });
      } catch (failure) {
        if (mounted && request == _request) {
          setState(() => _error = errorText(failure));
        }
      }
    });
  }

  Future<int?> _submitToPlatform(List<UserWordDto> entries) async {
    if (entries.isEmpty || !mounted) return 0;
    final entriesJson = jsonEncode([
      for (final entry in entries) {'word': entry.word, 'code': entry.code},
    ]);
    final previewJson = await core.accountPrepareSubmission(
      entriesJson: entriesJson,
    );
    var preview = jsonDecode(previewJson) as Map<String, dynamic>;
    if (!mounted) return null;
    final items = _submissionObjects(preview['items']);
    if (items.isEmpty) return 0;
    while (mounted && await _confirmSubmissionSheet(context, preview)) {
      final result =
          jsonDecode(
                await core.accountSubmitWords(previewJson: jsonEncode(preview)),
              )
              as Map<String, dynamic>;
      if (!mounted) return null;
      if (result['confirmation']
          case final Map<String, dynamic> confirmation) {
        preview = confirmation;
        continue;
      }
      if (result['status'] != 'Submitted') {
        throw StateError('${result['status']}');
      }
      return _submissionObjects(result['items']).length;
    }
    return null;
  }

  Future<void> _submit({bool submitToPlatform = false}) async {
    if (_saving) return;
    setState(() {
      _submitted = true;
      _error = null;
    });
    if (_batchMode) {
      if (_batchError != null) return;
    } else {
      if (_wordError != null || _codeError != null) return;
    }
    if (submitToPlatform && widget.controller.accountUser == null) {
      setState(() => _error = '请先在账号页面登录 KeyTao 账号后再提交到加词平台');
      return;
    }
    setState(() => _saving = true);
    try {
      final addedEntries = <UserWordDto>[];
      String? summaryToast;
      if (_batchMode) {
        core.BatchAddUserWordsDto? batchResult;
        final saved = await widget.controller.run(() async {
          batchResult = await core.addUserWordsBatch(
            schemeKey: widget.schemeKey,
            text: _batch.text,
          );
          if (batchResult!.addedCount > BigInt.zero) {
            widget.onChanged();
          }
        });
        if (!saved || batchResult == null) {
          throw StateError(widget.controller.error ?? '批量添加失败');
        }
        final result = batchResult!;
        if (result.addedCount == BigInt.zero) {
          if (mounted) {
            if (result.duplicateCount > BigInt.zero) {
              setState(
                () => _error = '全部词条已存在（跳过 ${result.duplicateCount} 条）',
              );
            } else if (result.invalidLines.isNotEmpty) {
              setState(
                () => _error = '格式无效：${result.invalidLines.first}',
              );
            } else {
              setState(() => _error = '未识别到有效词条');
            }
          }
          return;
        }
        addedEntries.addAll(result.addedEntries);
        final parts = <String>['已添加 ${result.addedCount} 条自造词'];
        if (result.duplicateCount > BigInt.zero) {
          parts.add('跳过重复 ${result.duplicateCount} 条');
        }
        if (result.invalidLines.isNotEmpty) {
          parts.add('忽略无效 ${result.invalidLines.length} 行');
        }
        summaryToast = parts.join('，');
      } else {
        final entry = widget.entry;
        if (entry?.word == _word.text && entry?.code == _code.text) {
          if (mounted) Navigator.pop(context);
          return;
        }
        UserWordMutationDto? result;
        final saved = await widget.controller.run(() async {
          result = entry == null
              ? await core.addUserWord(
                  schemeKey: widget.schemeKey,
                  word: _word.text,
                  code: _code.text,
                )
              : await core.updateUserWord(
                  schemeKey: widget.schemeKey,
                  id: entry.id,
                  expectedWord: entry.word,
                  expectedCode: entry.code,
                  word: _word.text,
                  code: _code.text,
                  weight: entry.weight,
                );
          if (!result!.alreadyExists) widget.onChanged();
        });
        if (!saved) {
          throw StateError(widget.controller.error ?? '保存失败');
        }
        if (result!.alreadyExists) {
          if (mounted) setState(() => _error = '已存在');
          return;
        }
        addedEntries.add(
          UserWordDto(id: 0, word: _word.text, code: _code.text),
        );
        summaryToast = '已添加「${_word.text}」';
      }

      if (widget.quickAdd) {
        final deployed = await widget.controller.deployActivePackage(
          schemeKey: widget.schemeKey,
        );
        if (!deployed && mounted) {
          setState(
            () => _error = widget.controller.error ?? AppStrings.deployFailed,
          );
          return;
        }
        summaryToast = '$summaryToast并已部署生效';
      }

      if (submitToPlatform && _isKeytao && addedEntries.isNotEmpty) {
        try {
          final submittedCount = await _submitToPlatform(addedEntries);
          if (submittedCount != null && submittedCount > 0) {
            summaryToast = '$summaryToast，已提交 $submittedCount 条到加词平台';
          } else if (submittedCount == 0) {
            summaryToast = '$summaryToast（加词平台已有或审核中）';
          }
        } catch (failure) {
          await widget.controller.reloadAccountSession();
          if (mounted) {
            setState(() => _error = '本地已保存，提交加词平台失败：${errorText(failure)}');
          }
          return;
        }
      }

      if (widget.quickAdd || _batchMode || submitToPlatform) {
        widget.controller.showToast(summaryToast);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (failure) {
      if (!mounted) return;
      final message = errorText(failure);
      if (message.contains('Stale user word')) {
        Navigator.pop(context, false);
      } else {
        setState(() => _error = message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.entry == null;
    final title = widget.quickAdd
        ? '快捷添加自造词'
        : isNew
        ? '添加自造词'
        : '编辑自造词';
    final batchPreview = _batchMode ? _previewRimeDictText(_batch.text) : null;
    final fields = SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          if (widget.quickAdd)
            Text(
              '目标方案：${widget.controller.packageDisplayName(widget.schemeKey)}'
              '${widget.schemaId != null && widget.schemaId!.isNotEmpty ? '（${widget.schemaId}）' : ''}',
              style: context.theme.typography.body.sm.copyWith(
                color: context.theme.colors.mutedForeground,
              ),
            ),
          if (isNew)
            Row(
              spacing: 8,
              children: [
                FButton(
                  variant: !_batchMode
                      ? FButtonVariant.outline
                      : FButtonVariant.ghost,
                  onPress: _saving
                      ? null
                      : () => setState(() {
                          _batchMode = false;
                          _submitted = false;
                          _error = null;
                        }),
                  child: const Text('单个添加'),
                ),
                FButton(
                  variant: _batchMode
                      ? FButtonVariant.outline
                      : FButtonVariant.ghost,
                  onPress: _saving
                      ? null
                      : () => setState(() {
                          _batchMode = true;
                          _submitted = false;
                          _error = null;
                          _hint = null;
                        }),
                  child: const Text('批量添加（Rime 格式）'),
                ),
              ],
            ),
          if (!_batchMode) ...[
            FTextField(
              label: const Text('词语'),
              control: FTextFieldControl.managed(controller: _word),
              autofocus: true,
              enabled: !_saving,
              textInputAction: TextInputAction.done,
              onSubmit: (_) => _submit(),
              error: _submitted && _wordError != null ? Text(_wordError!) : null,
            ),
            FTextField(
              label: const Text('编码'),
              control: FTextFieldControl.managed(controller: _code),
              autocorrect: false,
              enableSuggestions: false,
              enabled: !_saving,
              textInputAction: TextInputAction.done,
              onSubmit: (_) => _submit(),
              error: _submitted && _codeError != null ? Text(_codeError!) : null,
            ),
            if (_hint case final hint?)
              Text(
                hint,
                style: context.theme.typography.body.sm.copyWith(
                  color: context.theme.colors.mutedForeground,
                ),
              ),
          ] else ...[
            FTextField.multiline(
              label: const Text('Rime 词库文本'),
              hint:
                  '每行一条，支持 Rime dict 格式（Tab 分隔）：\n词语\t编码\t权重(可选)\n自动跳过 --- ... 头部和 # 注释行',
              control: FTextFieldControl.managed(controller: _batch),
              autofocus: true,
              enabled: !_saving,
              minLines: 5,
              maxLines: 8,
              error: _submitted && _batchError != null
                  ? Text(_batchError!)
                  : null,
            ),
            if (batchPreview != null && _batch.text.trim().isNotEmpty)
              Text(
                '已识别 ${batchPreview.valid} 条词条'
                '${batchPreview.invalid > 0 ? '，${batchPreview.invalid} 行格式无效将被忽略' : ''}',
                style: context.theme.typography.body.sm.copyWith(
                  color: context.theme.colors.mutedForeground,
                ),
              ),
          ],
          if (_error case final error?) ErrorMessage(error),
        ],
      ),
    );
    final actions = [
      ActionButton(
        AppStrings.cancel,
        onPress: _saving ? null : () => Navigator.pop(context),
      ),
      if (isNew && _isKeytao)
        ActionButton(
          '提交到加词平台',
          icon: FLucideIcons.upload,
          onPress: _saving ? null : () => _submit(submitToPlatform: true),
        ),
      ActionButton(
        widget.quickAdd ? '添加并部署' : '保存',
        primary: true,
        onPress: _saving ? null : () => _submit(),
      ),
    ];
    if (widget.animation case final animation?) {
      return AppDialog(
        title: title,
        animation: animation,
        actions: actions,
        child: fields,
      );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Material(
        color: context.theme.colors.background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: MediaQuery.sizeOf(context).width >= 720 ? 32 : 16,
              vertical: 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 20,
              children: [
                Text(title, style: context.theme.typography.display.lg),
                fields,
                Align(
                  alignment: Alignment.centerRight,
                  child: ActionRow(children: actions),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
