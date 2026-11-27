// 展示用的格式化工具：字节 / 时长 / 日期文案、文件名清洗、时间分组键。
//
// 位置：纯函数、无状态。网格用它算分组标题，查看器显示大小与时长，统计
// 页 / 设置页显示占用空间，导出流程用它洗文件名。
//
// 取舍：只返回 String / DateTime 而不返回 Widget，这样标题、轻提示、
// 导出文件名都能复用同一套文案；分组粒度只由列数决定，与屏幕宽度解耦。
/// 各种展示用的格式化工具
library;

import '../l10n/app_strings.dart';

/// 1536 → "1.5 KB"
///
/// 按 1024 进制（这里的 KB 实际是 KiB）：和 Android 系统「文件大小」的
/// 口径一致，跟用户在别处看到的数字对得上比单位严格更重要。
/// 只有一位小数，且 >= 100 时干脆取整：`1.5 KB` 有信息量，`512.0 KB` 没有。
String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = <String>['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = value >= 100 || unit == 0
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
  return '$text ${units[unit]}';
}

/// 83456 → "01:23"
///
/// 超过一小时才加 `HH:` 前缀：视频列表里的时长位通常只放得下分秒，多
/// 一位小时会把标题挤走。用四舍五入到秒而不是截断，跟播放器的显示习惯
/// 一致（避免 59.6 秒已经播完却还显示 00:59）。
String formatDuration(int milliseconds) {
  if (milliseconds <= 0) return '00:00';
  final totalSeconds = (milliseconds / 1000).round();
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    return '${hours.toString().padLeft(2, '0')}:$mm:$ss';
  }
  return '$mm:$ss';
}

/// 余弦相似度 → "0.87"：夹到 0~1 后固定两位小数。
///
/// 检索分数理论区间是 -1~1，相册场景里负值没有意义，统一显示 0.00。
/// 缩略图左下角与查看器左下角共用这份格式，避免两处小数位不一致。
String formatSimilarity(double score) =>
    score.clamp(0.0, 1.0).toStringAsFixed(2);

/// 星期文案：DateTime.weekday 是 1(周一)–7(周日)，正好对应下标 0–6。
const List<String> _weekdaysZh = <String>['一', '二', '三', '四', '五', '六', '日'];
const List<String> _weekdaysEn = <String>[
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// 月份英文短名；用缩写而不是全称，分组标题在窄屏上不会折行。
const List<String> _monthsEn = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// 2024-01-02 → "2024年1月2日" / "Jan 2, 2024"
///
/// 月、日不补零：中文习惯就是「1月2日」，补成 `01月02日` 反而像机器输出。
/// [strings] 默认中文，让只关心格式的纯逻辑调用与既有测试保持原行为。
String formatDay(DateTime date, {AppStrings strings = const AppStrings.zh()}) {
  if (strings.isZh) return '${date.year}年${date.month}月${date.day}日';
  return '${_monthsEn[date.month - 1]} ${date.day}, ${date.year}';
}

/// 分组标题：今天 / 昨天 / 星期二 · 1月2日 / 英文 Today / Yesterday / ...
///
/// 三天内用「今天 / 昨天」，一周内「星期 · 日期」，更早则「日期 星期」：
/// 越靠近现在越该突出相对时间，越远越该突出年月日。
///
/// [now] 只为测试和「跨零点」后的刷新注入，默认取当前时间。两个日期都先
/// 归零到当天 0 点再相减，否则「昨天 23:59」与「今天 00:01」会算成 0 天。
String formatDayHeader(
  DateTime date, {
  DateTime? now,
  AppStrings strings = const AppStrings.zh(),
}) {
  final today = now ?? DateTime.now();
  final day = DateTime(date.year, date.month, date.day);
  final todayDay = DateTime(today.year, today.month, today.day);
  final diff = todayDay.difference(day).inDays;
  if (diff == 0) return strings.isZh ? '今天' : 'Today';
  if (diff == 1) return strings.isZh ? '昨天' : 'Yesterday';
  final weekday = strings.isZh
      ? '星期${_weekdaysZh[day.weekday - 1]}'
      : _weekdaysEn[day.weekday - 1];
  if (diff > 1 && diff < 7) {
    return '$weekday · ${formatDay(day, strings: strings)}';
  }
  return '${formatDay(day, strings: strings)} $weekday';
}

/// 2024-01-02 10:15 → "2024年1月2日 10:15" / "Jan 2, 2024 10:15"
///
/// 时分补零到两位：详情页里的时间要能对齐，`9:5` 看起来像排版坏了。
String formatDateTime(
  DateTime date, {
  AppStrings strings = const AppStrings.zh(),
}) {
  final hh = date.hour.toString().padLeft(2, '0');
  final mm = date.minute.toString().padLeft(2, '0');
  return '${formatDay(date, strings: strings)} $hh:$mm';
}

/// 只保留文件名里安全的字符，避免各种路径问题。
///
/// 导出到系统相册时文件名会被 MediaStore 直接采用，一旦含 `/` 或 `:` 就
/// 可能被拆成目录、或者写库直接失败，所以在这里统一洗一遍；洗完为空就给
/// 个兜底名 `media`，绝不让调用方拿到空串。
String sanitizeFileName(String name) {
  final cleaned = name
      // Windows / Android 的保留字符，外加控制字符 \u0000-\u001f。
      .replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]'), '_')
      // 去掉开头的连续点：`.nomedia`、`..` 这类在文件系统里有特殊含义。
      .replaceAll(RegExp(r'^\.+'), '')
      .trim();
  if (cleaned.isEmpty) return 'media';
  // 80 字符是折中：中文标题放得下，又不会顶到常见文件系统的上限。
  if (cleaned.length <= 80) return cleaned;
  final dot = cleaned.lastIndexOf('.');
  // 截断时必须保住扩展名（含点 <= 8 字符），否则导出后没人知道格式。
  // 72 + 8 = 80，正好卡在上限内。
  if (dot > 0 && cleaned.length - dot <= 8) {
    return '${cleaned.substring(0, 72)}${cleaned.substring(dot)}';
  }
  return cleaned.substring(0, 80);
}

/// 时间栏分组键：列数 >= 12 按年、>= 8 按月、其余按天。
///
/// 为什么跟列数走：列数越多，一格越小、一屏塞的条目越多，同一天的条目能
/// 撑出几十行，按天分组的标题反而成了噪音；到 12 列时一屏已能覆盖一年，
/// 按年分组才合适。
///
/// 返回值是「该组第一刻」（当年 1 月 1 日 / 当月 1 日 / 当天 0 点），所以
/// 可以直接当 Map 的 key，也能用于排序和比较。
DateTime galleryGroupKey(DateTime time, int columns) {
  if (columns >= 12) return DateTime(time.year);
  if (columns >= 8) return DateTime(time.year, time.month);
  return DateTime(time.year, time.month, time.day);
}

/// 与 [galleryGroupKey] 配套的标题文案。
///
/// 这里的 12 / 8 必须和 [galleryGroupKey] 保持一致，否则会出现「标题写着
/// 2024年1月、内容却跨到 2 月」的错位。[now] 原样透传给 [formatDayHeader]，
/// 保证「今天 / 昨天」用的时间基准和列表滚动时的分组判断是同一次。
String galleryGroupLabel(
  DateTime time,
  int columns, {
  DateTime? now,
  AppStrings strings = const AppStrings.zh(),
}) {
  if (columns >= 12) {
    return strings.isZh ? '${time.year}年' : '${time.year}';
  }
  if (columns >= 8) {
    return strings.isZh
        ? '${time.year}年${time.month}月'
        : '${_monthsEn[time.month - 1]} ${time.year}';
  }
  return formatDayHeader(time, now: now, strings: strings);
}
