// 界面异常诊断状态：全局变量 + 同步落盘 + 只读解析。
//
// 位置：从 main.dart 抽出，给设置页「开发者测试」入口打开的开发者页与
// 日志查看器（lib/pages/log_viewer_page.dart）读取。
// 为什么不放 Provider：写入方是 ErrorWidget.builder，出错时可能已经不在
// 正常的 widget 树里，拿不到 context；而且这是诊断信息，不需要触发重建。
import 'dart:io';

import '../l10n/app_strings.dart';
import '../l10n/strings_data.dart';

/// 最近一次界面构建异常的文本（异常摘要 + 堆栈），供开发者页查看/复制。
///
/// 为 null 表示本次运行还没捕获到构建异常；重启后清空，历史记录在
/// [uiErrorLogFile] 里。
String? lastUiErrorText;

/// 界面异常日志落盘位置；仓库初始化完成后才会赋值。
///
/// 为 null 时 [appendUiErrorLog] 直接返回：启动早期出错也不会崩在日志
/// 这一步。
File? uiErrorLogFile;

/// 把一段文本追加到界面错误日志。
///
/// 全部用同步 API：调用点可能是 build 失败、下一帧就会崩溃的场合，
/// 异步写有来不及落盘的风险。任何异常都吞掉——日志写不进去不能反过来
/// 影响主流程，也不能递归触发 ErrorWidget。
void appendUiErrorLog(String text) {
  final file = uiErrorLogFile;
  if (file == null) return;
  try {
    // 兜底目录的父目录可能不存在，先递归建目录。
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      '${DateTime.now()} $text\n\n',
      mode: FileMode.append,
      // flush 让内容立刻落盘，而不是留在缓冲区等下次 IO。
      flush: true,
    );
  } catch (_) {
    // 日志写盘失败不影响主流程
  }
}

/// 清空界面异常日志，返回清掉的字节数。
///
/// 只动文件，不清 [lastUiErrorText]：本次运行最近一次异常仍留在内存里，
/// 开发者页的「最近一次界面构建异常」不会因为清空历史而消失。
///
/// 与 [appendUiErrorLog] 不同，失败会让异常抛给调用方——这是用户主动点的
/// 「清空」，写不进去必须明确告诉他，而不是假装成功。
Future<int> clearUiErrorLog() async {
  final file = uiErrorLogFile;
  if (file == null) return 0;
  if (!await file.exists()) return 0;
  final bytes = await file.length();
  await file.writeAsString('', flush: true);
  return bytes;
}

/// 一条 ui-error.log 记录的类型。
enum UiLogKind {
  /// 每次启动追加的分隔线，用来把不同运行切开会话。
  session,

  /// ErrorWidget.builder 捕获的界面构建异常。
  error,
}

/// 从 ui-error.log 解析出的一条记录。
///
/// 文件格式是「时间戳 + 空格 + 正文 + 两个换行」，正文（异常 message +
/// 堆栈）内部也可能有空行，所以不能按空行切；这里按「行首时间戳」切块，
/// 堆栈里的空行原样保留。
class UiLogEntry {
  const UiLogEntry({
    required this.index,
    required this.kind,
    required this.timestamp,
    required this.body,
    required this.raw,
  });

  /// 在文件里的顺序（0 最早）；展开状态与列表定位都用它。
  final int index;
  final UiLogKind kind;

  /// 行首时间戳；文件被手工截断时可能为 null。
  final DateTime? timestamp;

  /// 去掉行首时间戳后的正文。
  final String body;

  /// 文件里的原始段落（含时间戳前缀），「复制此条」时原样带走。
  final String raw;

  bool get isSession => kind == UiLogKind.session;

  /// 单行摘要：正文第一条非空行。
  ///
  /// 异常 message 本身可能是多行，界面上用 [body] 的前两行做预览更完整；
  /// 这个 getter 留给需要一行标题的场合（测试、后续通知）。
  String get summary {
    for (final line in body.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return AppStrings.current.dataLogEmptyEntry;
  }

  /// 搜索用文本：时间、类型词与正文拼在一起，大小写由调用方统一处理。
  String get searchText {
    final stamp = timestamp == null ? '' : formatLogTimestamp(timestamp!);
    final type = isSession
        ? AppStrings.current.dataLogSession
        : AppStrings.current.dataLogError;
    return '$stamp\n$type\n$body';
  }
}

/// 把日志按启动分隔线组织成会话。
///
/// 每条 session 记录开启一个新会话；分隔线之前的内容（旧格式或被截断的
/// 文件开头）单独成为一个 [header] 为 null 的会话，不丢历史。
class UiLogSession {
  const UiLogSession({required this.header, required this.errors});

  /// 本次启动的分隔线；日志开头没有分隔线时为 null。
  final UiLogEntry? header;

  /// 会话内按时间顺序排列的异常记录。
  final List<UiLogEntry> errors;
}

/// 解析整个 ui-error.log 文本；空文本返回空列表。
List<UiLogEntry> parseUiErrorLog(String text) {
  final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final entries = <UiLogEntry>[];

  DateTime? currentTime;
  var currentKind = UiLogKind.error;
  var firstLine = '';
  var hasCurrent = false;
  final rest = <String>[];
  final raw = <String>[];

  void flush() {
    if (!hasCurrent) return;
    // 记录末尾的空行是写入时加的段落分隔，不属于正文。
    while (rest.isNotEmpty && rest.last.trim().isEmpty) {
      rest.removeLast();
    }
    final body = <String>[
      if (firstLine.isNotEmpty) firstLine,
      ...rest,
    ].join('\n').trimRight();
    entries.add(
      UiLogEntry(
        index: entries.length,
        kind: currentKind,
        timestamp: currentTime,
        body: body,
        raw: raw.join('\n').trimRight(),
      ),
    );
    rest.clear();
    raw.clear();
    firstLine = '';
    currentTime = null;
    hasCurrent = false;
  }

  for (final line in normalized.split('\n')) {
    final match = _entryStartPattern.firstMatch(line);
    if (match != null) {
      flush();
      currentTime = _timestampOf(match);
      final content = line.substring(match.end);
      firstLine = content;
      // 启动分隔线由 main.dart 写成 `--- 应用启动 ... ---`，是会话边界。
      currentKind = content.trimLeft().startsWith('--- 应用启动')
          ? UiLogKind.session
          : UiLogKind.error;
      raw.add(line);
      hasCurrent = true;
      continue;
    }
    if (!hasCurrent) {
      // 日志开头不是时间戳（例如只截取了末尾一段）：从这一行开始记为一条
      // 无时间的异常，保证查看器不会静默丢掉这段内容。
      currentTime = null;
      currentKind = UiLogKind.error;
      firstLine = line;
      raw.add(line);
      hasCurrent = true;
      continue;
    }
    raw.add(line);
    rest.add(line);
  }
  flush();
  return entries;
}

/// 把解析结果切成启动会话（按时间顺序）。
List<UiLogSession> groupUiLogSessions(List<UiLogEntry> entries) {
  final sessions = <UiLogSession>[];
  UiLogEntry? header;
  var errors = <UiLogEntry>[];

  void flush() {
    if (header == null && errors.isEmpty) return;
    sessions.add(UiLogSession(header: header, errors: errors));
    header = null;
    errors = <UiLogEntry>[];
  }

  for (final entry in entries) {
    if (entry.isSession) {
      flush();
      header = entry;
    } else {
      errors.add(entry);
    }
  }
  flush();
  return sessions;
}

/// 日志时间戳的展示格式：`2026-11-22 17:19:03`。
///
/// 补零到固定宽度，复制到别处或按时间排序时都能直接比较。
String formatLogTimestamp(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

/// 行首的 `yyyy-MM-dd HH:mm:ss[.ffffff] `。
///
/// Dart 的 DateTime.toString() 只在微秒非零时带小数部分，所以小数位可选；
/// 兼容 1~6 位，避免手工粘贴的时间戳解析不出来。
final RegExp _entryStartPattern = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,6}))? ',
);

DateTime _timestampOf(RegExpMatch match) {
  final fraction = match.group(7);
  final micros = fraction == null
      ? 0
      : int.parse(fraction.padRight(6, '0').substring(0, 6));
  return DateTime(
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
    int.parse(match.group(4)!),
    int.parse(match.group(5)!),
    int.parse(match.group(6)!),
    micros ~/ 1000,
    micros % 1000,
  );
}
