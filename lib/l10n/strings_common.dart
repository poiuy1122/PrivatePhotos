// 全应用共用的短文案：删除、取消、图片 / 视频等高频词，以及数量文案。
//
// 只放真正跨页面复用的词；某个页面独有的长句放在 strings_<area>.dart 里，
// 避免这里变成第二个大杂烩。扩展名统一用 isZh 在中文/英文之间选择。
//
// 命名约定：公共文案不加页面前缀，便于页面直接写 s.cancel；各页面自己的
// 文案必须带页面前缀（如 settingsTitle、timelineEmpty），防止不同扩展
// 定义同名 getter 后调用产生歧义。
import 'app_strings.dart';

/// 全局通用文案。
extension CommonStrings on AppStrings {
  // ---- 通用动作 ----
  String get cancel => isZh ? '取消' : 'Cancel';
  String get confirm => isZh ? '确定' : 'OK';
  String get delete => isZh ? '删除' : 'Delete';
  String get remove => isZh ? '移除' : 'Remove';
  String get done => isZh ? '完成' : 'Done';
  String get retry => isZh ? '重试' : 'Retry';
  String get refresh => isZh ? '刷新' : 'Refresh';
  String get clear => isZh ? '清空' : 'Clear';
  String get close => isZh ? '关闭' : 'Close';
  String get back => isZh ? '返回' : 'Back';
  String get more => isZh ? '更多' : 'More';
  String get edit => isZh ? '编辑' : 'Edit';
  String get rename => isZh ? '重命名' : 'Rename';
  String get save => isZh ? '保存' : 'Save';
  String get search => isZh ? '搜索' : 'Search';
  String get loading => isZh ? '正在读取…' : 'Loading…';
  String get processing => isZh ? '处理中' : 'Processing';

  // ---- 通用名词 ----
  String get all => isZh ? '全部' : 'All';
  String get photos => isZh ? '图片' : 'Photos';
  String get videos => isZh ? '视频' : 'Videos';
  String get albums => isZh ? '相册' : 'Albums';
  String get favorites => isZh ? '收藏' : 'Favorites';
  String get uncategorized => isZh ? '未分类' : 'Uncategorized';
  String get backgroundImage => isZh ? '背景图片' : 'Background image';
  String get recentlyDeleted => isZh ? '最近删除' : 'Recently deleted';
  String get about => isZh ? '关于' : 'About';
  String get developerTools => isZh ? '开发者测试' : 'Developer tools';
  String get settingsTitle => isZh ? '设置' : 'Settings';

  // ---- 通用状态 / 数量 ----
  /// 操作失败的统一句式；[error] 原样拼进去，便于用户把异常发给开发者。
  String operationFailed(Object error) =>
      isZh ? '操作失败：$error' : 'Operation failed: $error';

  /// 条目数量：中文量词固定「项」，英文按单复数切换。
  String itemCount(int count) {
    if (isZh) return '$count 项';
    return count == 1 ? '1 item' : '$count items';
  }

  /// 已选数量。
  String selectedCount(int count) {
    if (isZh) return '已选择 $count 项';
    return count == 1 ? '1 selected' : '$count selected';
  }

  // ---- 语言设置 ----
  String get languageTitle => isZh ? '语言' : 'Language';

  /// 跟随系统选项。
  String get languageSystem => isZh ? '跟随系统' : 'Follow system';

  /// 中文的展示名：英文界面下补中文自名，避免用户在语言列表里找不到自己熟悉的字。
  String get languageZh => isZh ? '中文' : 'Chinese (中文)';

  /// 英语的展示名；两种语言下都用 English 自名。
  String get languageEn => 'English';

  /// 设置页语言行里显示的「跟随系统 · 实际语言」。
  String languageFollowedBy(String name) =>
      isZh ? '跟随系统 · $name' : 'Follow system · $name';

  /// 切换成功提示。
  String languageChanged(String name) =>
      isZh ? '已切换为 $name' : 'Switched to $name';
}
