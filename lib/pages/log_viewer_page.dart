// 异常日志查看器：把 ui-error.log 按启动会话展示成可搜索、可展开的列表。
//
// 入口：lib/pages/developer_page.dart「界面异常日志」卡片里的「打开日志查看器」。
//
// 取舍：
// - 按会话分组，而不是把所有行平铺：每次启动一条分隔线，先看到这次启动，
//   再看到其中的异常，排查时不会把上次运行的堆栈和这一次混在一起。
// - 最新会话在上、会话内最新异常在上：打开页面第一眼就是最近一次崩溃。
// - 超过 4 MB 只读末尾：查看器不能因为日志无限增长把内存吃满；
//   「复制完整日志」仍直接读整个文件，不会漏掉前面的历史。
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_common.dart';
import '../l10n/strings_secondary.dart';
import '../utils/formatters.dart';
import '../utils/ui_error_log.dart';
import '../widgets/snack.dart';

/// 单次载入上限：超过后只读末尾这么多字节。
const int _kMaxLoadedBytes = 4 * 1024 * 1024;

/// 列表筛选：全部（含没有异常的启动记录）或只看异常。
enum _LogFilter { all, errors }

/// 查看器右上角「更多」里的动作。
enum _LogAction { copyAll, copyPath, clear }

/// 异常日志查看器。
class LogViewerPage extends StatefulWidget {
  const LogViewerPage({super.key});

  @override
  State<LogViewerPage> createState() => _LogViewerPageState();
}

class _LogViewerPageState extends State<LogViewerPage> {
  final TextEditingController _queryController = TextEditingController();

  /// 已经展开的异常条目，用 [UiLogEntry.index] 标记；刷新后清空。
  final Set<int> _expanded = <int>{};

  bool _loading = true;

  /// 读取日志失败时的异常；文案在 build 里按当前语言生成。
  Object? _error;

  /// 日志路径尚未初始化（main.dart 还没设置 [uiErrorLogFile]）。
  bool _logNotInitialized = false;

  String? _path;
  bool _exists = false;
  bool _truncated = false;
  int _bytes = 0;
  DateTime? _modified;
  List<UiLogSession> _sessions = const [];
  _LogFilter _filter = _LogFilter.all;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  /// 重新读取日志文件；路径由 main.dart 初始化后放在全局变量里。
  Future<void> _load() async {
    final file = uiErrorLogFile;
    if (file == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _logNotInitialized = true;
        _error = null;
        _path = null;
        _exists = false;
        _bytes = 0;
        _modified = null;
        _truncated = false;
        _sessions = const [];
      });
      return;
    }

    setState(() {
      _loading = true;
      _logNotInitialized = false;
      _error = null;
      _path = file.path;
      _expanded.clear();
    });

    try {
      final exists = await file.exists();
      if (!exists) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _exists = false;
          _bytes = 0;
          _modified = null;
          _truncated = false;
          _sessions = const [];
        });
        return;
      }

      final bytes = await file.length();
      final modified = await file.lastModified();
      final truncated = bytes > _kMaxLoadedBytes;
      final text = truncated
          ? await _readTail(file, _kMaxLoadedBytes)
          : await file.readAsString();
      final sessions = groupUiLogSessions(parseUiErrorLog(text));
      if (!mounted) return;
      setState(() {
        _loading = false;
        _exists = true;
        _bytes = bytes;
        _modified = modified;
        _truncated = truncated;
        _sessions = sessions;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _logNotInitialized = false;
        _error = error;
        _sessions = const [];
      });
    }
  }

  /// 读文件末尾 [maxBytes] 字节。
  ///
  /// 起点的第一行很可能被切断，直接丢掉；宁可少一行，也不要在列表里出现
  /// 半截堆栈。UTF-8 用 allowMalformed 解码，避免从汉字中间切开时整段失败。
  Future<String> _readTail(File file, int maxBytes) async {
    final total = await file.length();
    final start = total > maxBytes ? total - maxBytes : 0;
    final raf = await file.open();
    try {
      await raf.setPosition(start);
      final bytes = await raf.read(total - start);
      var text = utf8.decode(bytes, allowMalformed: true);
      if (start > 0) {
        final newline = text.indexOf('\n');
        if (newline >= 0 && newline + 1 < text.length) {
          text = text.substring(newline + 1);
        }
      }
      return text;
    } finally {
      await raf.close();
    }
  }

  Future<void> _copy(String? text, String message) async {
    final s = AppStrings.of(context);
    if (text == null || text.isEmpty) {
      if (mounted) showGallerySnack(context, s.secondaryNoCopyContent);
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showGallerySnack(context, message);
  }

  /// 复制完整日志：重新读文件，而不是用当前可能被截断的载入结果。
  Future<void> _copyWholeLog() async {
    final s = AppStrings.of(context);
    final file = uiErrorLogFile;
    if (file == null) {
      if (mounted) showGallerySnack(context, s.secondaryLogFileNotInitialized);
      return;
    }
    try {
      if (!await file.exists()) {
        if (mounted) showGallerySnack(context, s.secondaryLogAlreadyEmpty);
        return;
      }
      final text = await file.readAsString();
      await _copy(text, s.secondaryLogFullCopied);
    } catch (error) {
      if (!mounted) return;
      showGallerySnack(context, s.secondaryLogReadFailed(error));
    }
  }

  Future<void> _confirmClear() async {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(s.secondaryLogClearDialogTitle),
        content: Text(s.secondaryLogClearDialogBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(s.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(s.clear),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final bytes = await clearUiErrorLog();
      if (!mounted) return;
      _queryController.clear();
      _filter = _LogFilter.all;
      await _load();
      if (!mounted) return;
      showGallerySnack(
        context,
        bytes == 0
            ? s.secondaryLogWasEmpty
            : s.secondaryLogCleared(formatBytes(bytes)),
      );
    } catch (error) {
      if (!mounted) return;
      showGallerySnack(context, s.secondaryLogClearFailed(error));
    }
  }

  void _onAction(_LogAction action) {
    final s = AppStrings.of(context);
    switch (action) {
      case _LogAction.copyAll:
        _copyWholeLog();
      case _LogAction.copyPath:
        _copy(_path, s.secondaryLogPathCopied);
      case _LogAction.clear:
        _confirmClear();
    }
  }

  void _toggleEntry(int index) {
    setState(() {
      if (!_expanded.add(index)) _expanded.remove(index);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.secondaryLogViewerTitle),
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
          PopupMenuButton<_LogAction>(
            tooltip: '',
            icon: Icon(Icons.adaptive.more, semanticLabel: s.more),
            onSelected: _onAction,
            itemBuilder: (context) => [
              PopupMenuItem(
                value: _LogAction.copyAll,
                child: Row(
                  children: [
                    const Icon(Icons.copy_all_rounded, size: 18),
                    const SizedBox(width: 10),
                    Text(s.secondaryLogCopyAll),
                  ],
                ),
              ),
              PopupMenuItem(
                value: _LogAction.copyPath,
                child: Row(
                  children: [
                    const Icon(Icons.link_rounded, size: 18),
                    const SizedBox(width: 10),
                    Text(s.secondaryLogCopyPath),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: _LogAction.clear,
                child: Row(
                  children: [
                    const Icon(Icons.delete_sweep_outlined, size: 18),
                    const SizedBox(width: 10),
                    Text(s.secondaryLogClear),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: _buildBody(scheme, s),
    );
  }

  Widget _buildBody(ColorScheme scheme, AppStrings s) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null || _logNotInitialized) {
      return _EmptyView(
        icon: Icons.error_outline_rounded,
        title: s.secondaryLogUnreadable,
        message: _error != null
            ? s.secondaryLogReadFailed(_error!)
            : s.secondaryLogFileNotInitialized,
        actionLabel: s.retry,
        onAction: _load,
      );
    }

    final query = _queryController.text.trim().toLowerCase();
    final data = _buildView(query);

    if (!_exists) {
      return _EmptyView(
        icon: Icons.description_outlined,
        title: s.secondaryLogNoneTitle,
        message: s.secondaryLogNoneMessage,
        actionLabel: s.refresh,
        onAction: _load,
        detail: _path,
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
          child: _FileCard(
            path: _path ?? '',
            status: _statusLine(data, s),
            onCopyPath: () => _copy(_path, s.secondaryLogPathCopied),
          ),
        ),
        if (_truncated)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
              decoration: BoxDecoration(
                color: scheme.tertiaryContainer.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: scheme.onTertiaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      s.secondaryLogTruncatedNote,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.5,
                        color: scheme.onTertiaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
          child: TextField(
            controller: _queryController,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            style: const TextStyle(fontSize: 12.5),
            decoration: InputDecoration(
              hintText: s.secondaryLogSearchHint,
              hintStyle: TextStyle(
                fontSize: 12,
                color: scheme.onSurfaceVariant,
              ),
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _queryController.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () {
                        _queryController.clear();
                        setState(() {});
                      },
                    ),
              isDense: true,
              filled: true,
              fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 2),
          child: Row(
            children: [
              _ChoicePill(
                label: s.all,
                selected: _filter == _LogFilter.all,
                onTap: () => setState(() => _filter = _LogFilter.all),
              ),
              const SizedBox(width: 8),
              _ChoicePill(
                label: s.secondaryLogFilterErrors,
                selected: _filter == _LogFilter.errors,
                onTap: () => setState(() => _filter = _LogFilter.errors),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _resultLine(data, query, s),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: _buildList(data, query, s)),
      ],
    );
  }

  /// 列表本身，或「日志为空 / 没有匹配」的空状态。
  Widget _buildList(_ViewData data, String query, AppStrings s) {
    if (_sessions.isEmpty) {
      return _EmptyView(
        icon: Icons.receipt_long_outlined,
        title: s.secondaryLogEmptyTitle,
        message: s.secondaryLogEmptyMessage,
        actionLabel: s.refresh,
        onAction: _load,
      );
    }
    if (data.rows.isEmpty) {
      return _EmptyView(
        icon: Icons.search_off_rounded,
        title: s.secondaryLogNoMatchTitle,
        message: query.isEmpty
            ? s.secondaryLogNoMatchFiltered
            : s.secondaryLogNoMatchSearch,
        actionLabel: s.secondaryLogClearFilter,
        onAction: () {
          _queryController.clear();
          setState(() => _filter = _LogFilter.all);
        },
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 28),
      itemCount: data.rows.length,
      itemBuilder: (context, index) {
        final row = data.rows[index];
        if (row is _SessionView) {
          return _SessionHeader(
            session: row.session,
            number: row.number,
            matched: row.errors.length,
          );
        }
        final entry = row as UiLogEntry;
        return _ErrorCard(
          entry: entry,
          query: query,
          expanded: _expanded.contains(entry.index),
          onToggle: () => _toggleEntry(entry.index),
          onCopy: () => _copy(entry.raw, s.secondaryLogEntryCopied),
        );
      },
    );
  }

  /// 组装当前筛选下要展示的行：会话标题 + 若干条异常。
  ///
  /// rows 里混放 [_SessionView] 与 [UiLogEntry]，交给 ListView.builder 按
  /// 类型分派；这样上千条记录也只构建屏幕内的那几个。
  _ViewData _buildView(String query) {
    // 会话编号只数真正的启动分隔线，日志开头的无分隔区不算一次启动。
    final numbers = <int?>[];
    var number = 0;
    for (final session in _sessions) {
      numbers.add(session.header == null ? null : ++number);
    }

    final rows = <Object>[];
    var visibleErrors = 0;
    var totalErrors = 0;
    var totalSessions = 0;

    bool matches(UiLogEntry entry) =>
        query.isEmpty || entry.searchText.toLowerCase().contains(query);

    for (var i = 0; i < _sessions.length; i++) {
      final session = _sessions[i];
      final header = session.header;
      if (header != null) totalSessions++;
      totalErrors += session.errors.length;
    }

    // 倒序：最新会话先显示；同一个会话内异常也倒序。
    for (var i = _sessions.length - 1; i >= 0; i--) {
      final session = _sessions[i];
      final header = session.header;
      final headerMatches = header != null && matches(header);
      final matched = session.errors
          .where(matches)
          .toList()
          .reversed
          .toList(growable: false);
      visibleErrors += matched.length;

      final include = _filter == _LogFilter.errors
          ? matched.isNotEmpty
          : query.isEmpty || headerMatches || matched.isNotEmpty;
      if (!include) continue;

      rows.add(
        _SessionView(session: session, number: numbers[i], errors: matched),
      );
      rows.addAll(matched);
    }

    return _ViewData(
      rows: rows,
      visibleErrors: visibleErrors,
      totalErrors: totalErrors,
      totalSessions: totalSessions,
    );
  }

  String _statusLine(_ViewData data, AppStrings s) {
    final parts = <String>[
      formatBytes(_bytes),
      s.secondaryLogErrorCount(data.totalErrors),
      s.secondaryLogSessionCount(data.totalSessions),
    ];
    if (_modified != null) {
      parts.add(s.secondaryLogUpdated(formatLogTimestamp(_modified!)));
    }
    return parts.join(' · ');
  }

  String _resultLine(_ViewData data, String query, AppStrings s) {
    if (query.isEmpty && _filter == _LogFilter.all) {
      return s.secondaryLogTotalErrors(data.totalErrors);
    }
    return s.secondaryLogVisibleErrors(data.visibleErrors, data.totalErrors);
  }
}

/// 当前列表要展示的内容与统计。
class _ViewData {
  const _ViewData({
    required this.rows,
    required this.visibleErrors,
    required this.totalErrors,
    required this.totalSessions,
  });

  /// 元素类型是 [_SessionView] 或 [UiLogEntry]。
  final List<Object> rows;
  final int visibleErrors;
  final int totalErrors;
  final int totalSessions;
}

/// 一个会话标题及其筛选后的异常数量。
class _SessionView {
  const _SessionView({
    required this.session,
    required this.number,
    required this.errors,
  });

  final UiLogSession session;

  /// 第几次启动；日志开头的无分隔区为 null。
  final int? number;

  /// 当前筛选下要展示的异常（已倒序）。
  final List<UiLogEntry> errors;
}

/// 文件路径与体积信息。
class _FileCard extends StatelessWidget {
  const _FileCard({
    required this.path,
    required this.status,
    required this.onCopyPath,
  });

  final String path;
  final String status;
  final VoidCallback onCopyPath;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.description_outlined, size: 17, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: SelectableText(
                  path.isEmpty ? s.secondaryLogNotInitialized : path,
                  maxLines: 2,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.45,
                    fontFamily: 'monospace',
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,

                icon: const Icon(Icons.copy_rounded, size: 16),
                onPressed: onCopyPath,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 25, right: 6),
            child: Text(
              status,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.5,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 会话标题：第几次启动、时间与本次的异常数。
class _SessionHeader extends StatelessWidget {
  const _SessionHeader({
    required this.session,
    required this.number,
    required this.matched,
  });

  final UiLogSession session;
  final int? number;
  final int matched;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    final header = session.header;
    final title = header == null
        ? s.secondaryLogSessionPreamble
        : number == null
        ? s.secondaryLogSessionLaunch
        : s.secondaryLogSessionNumbered(number!);
    final total = session.errors.length;
    final countText = total == 0
        ? s.secondaryLogSessionNoErrors
        : matched == total
        ? s.secondaryLogErrorCount(total)
        : s.secondaryLogSessionMatched(matched, total);

    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Row(
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.75),
              shape: BoxShape.circle,
            ),
            child: Icon(
              header == null
                  ? Icons.short_text_rounded
                  : Icons.restart_alt_rounded,
              size: 15,
              color: scheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (header?.timestamp != null)
                  Text(
                    formatLogTimestamp(header!.timestamp!),
                    style: TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              countText,
              style: TextStyle(fontSize: 9.5, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一条异常：折叠时两行预览，展开后完整正文可选中复制。
class _ErrorCard extends StatelessWidget {
  const _ErrorCard({
    required this.entry,
    required this.query,
    required this.expanded,
    required this.onToggle,
    required this.onCopy,
  });

  final UiLogEntry entry;
  final String query;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    final base = TextStyle(
      fontSize: 11,
      height: 1.55,
      fontFamily: 'monospace',
      color: scheme.onSurfaceVariant,
    );
    final highlight = TextStyle(
      fontSize: 11,
      height: 1.55,
      fontFamily: 'monospace',
      color: scheme.onSurface,
      fontWeight: FontWeight.w700,
      backgroundColor: scheme.primary.withValues(alpha: 0.18),
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 透明的 Material 让水波纹画在卡片底色之上；否则 InkWell 的反馈
          // 会落到更下层的 Scaffold 材质上，被这张卡片盖住。
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 11, 8, 11),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: scheme.errorContainer.withValues(alpha: 0.6),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Icon(
                            Icons.bug_report_outlined,
                            size: 17,
                            color: scheme.onErrorContainer,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.secondaryLogBuildError,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                entry.timestamp == null
                                    ? s.secondaryLogTimeUnknown
                                    : formatLogTimestamp(entry.timestamp!),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontFamily: 'monospace',
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          expanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 20,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                    if (!expanded) ...[
                      const SizedBox(height: 7),
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Text.rich(
                          TextSpan(
                            children: _highlightSpans(
                              entry.body,
                              query,
                              base,
                              highlight,
                            ),
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (expanded) ...[
            Divider(
              height: 1,
              color: scheme.outlineVariant.withValues(alpha: 0.45),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 11, 14, 4),
              child: SelectableText.rich(
                TextSpan(
                  children: _highlightSpans(entry.body, query, base, highlight),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
                child: TextButton.icon(
                  onPressed: onCopy,
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: Text(
                    s.secondaryLogCopyEntry,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 小型筛选胶囊。
class _ChoicePill extends StatelessWidget {
  const _ChoicePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.8)
          : scheme.surfaceContainerHighest.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// 空状态 / 错误状态。
class _EmptyView extends StatelessWidget {
  const _EmptyView({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
    this.detail,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 42,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.55,
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (detail != null) ...[
              const SizedBox(height: 10),
              SelectableText(
                detail!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10,
                  height: 1.45,
                  fontFamily: 'monospace',
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
                ),
              ),
            ],
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}

/// 把搜索命中段标成高亮；没有关键词时返回一个纯文本 span。
///
/// 关键词为空或命中太多（例如单字母搜索整段堆栈）时限制高亮数量，避免
/// 一次构建出成千上万个 span 把列表拖慢。
List<InlineSpan> _highlightSpans(
  String text,
  String query,
  TextStyle base,
  TextStyle highlight,
) {
  if (query.isEmpty) {
    return <InlineSpan>[TextSpan(text: text, style: base)];
  }

  final lowerText = text.toLowerCase();
  final spans = <InlineSpan>[];
  var start = 0;
  var count = 0;
  while (start < text.length) {
    final hit = lowerText.indexOf(query, start);
    if (hit < 0) break;
    if (hit > start) {
      spans.add(TextSpan(text: text.substring(start, hit), style: base));
    }
    spans.add(
      TextSpan(text: text.substring(hit, hit + query.length), style: highlight),
    );
    start = hit + query.length;
    count++;
    if (count >= 200) break;
  }
  if (start < text.length) {
    spans.add(TextSpan(text: text.substring(start), style: base));
  }
  return spans;
}
