// 系统相册的时间分组：分组键计算 + 日期表头。
//
// 由 lib/pages/system_gallery_page.dart 使用：groupSystemAssets 把已排序
// 的资产切成连续段，SystemDayHeader 作为每段前面的 SliverToBoxAdapter。
//
// 设计取舍：分组只做「相邻同键合并」，不重新排序——上层已按时间倒序，
// 再排一次会打乱同一时刻手工调整过的顺序，也白费一次 O(n log n)。
// 粒度随列数变（>=12 列按年、>=8 按月、否则按天）：列少则标题细。
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../../models/system_asset.dart';
import '../../utils/formatters.dart';
import '../day_header_select_all.dart';

/// 一个时间分组：分组键 + 该组内的资产。
///
/// assets 保持输入顺序（页面已按时间倒序排好），这里不再排序。
class SystemDayGroup {
  const SystemDayGroup({required this.date, required this.assets});

  /// 分组键：按天分组时是当天零点，按月是当月 1 号，
  /// 按年是当年 1 月 1 日（粒度见 [galleryGroupKey]）。
  final DateTime date;

  /// 组内资产，顺序与传入列表一致
  final List<SystemAsset> assets;
}

/// 按拍摄日期（有拍摄时间用拍摄时间，否则用加入时间）把资产分组，保持原有倒序
///
/// [columns] 只影响分组粒度（>=12 列按年、>=8 列按月、否则按天），应与
/// 页面当前的网格列数一致；默认 4 列即按天。
/// 只合并相邻的同键项：输入必须已排序，否则同一天会被拆成多组。
List<SystemDayGroup> groupSystemAssets(
  List<SystemAsset> assets, {
  int columns = 4,
}) {
  final groups = <SystemDayGroup>[];
  DateTime? currentDate;
  List<SystemAsset>? bucket;
  for (final asset in assets) {
    final day = galleryGroupKey(asset.capturedAt, columns);
    if (bucket == null || day != currentDate) {
      bucket = <SystemAsset>[];
      groups.add(SystemDayGroup(date: day, assets: bucket));
      currentDate = day;
    }
    bucket.add(asset);
  }
  return groups;
}

/// 日期表头，与时间线里的样式保持一致
class SystemDayHeader extends StatelessWidget {
  const SystemDayHeader({
    super.key,
    // 分组键，标题文案由 galleryGroupLabel 按 columns 生成
    required this.date,
    required this.count,
    this.columns = 4,
    this.allSelected = false,
    this.onSelectAll,
  });

  /// 分组键（见 [SystemDayGroup.date]）
  final DateTime date;

  /// 该组内的资产数，显示在标题右侧，用弱化颜色
  final int count;

  /// 当前网格列数；决定标题是「今天」还是「2024年5月」
  final int columns;

  /// 该组是否已全部勾选；仅在 [onSelectAll] 非空时有意义
  final bool allSelected;

  /// 点「全选」：切到页面去增删这一组的选中项；不传时不显示按钮
  final VoidCallback? onSelectAll;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final theme = Theme.of(context);
    // 带按钮时收紧上下 padding：28 高按钮居中后表头仍是 46 高，
    // 与 _labelAt 的估算和浏览态的视觉节奏保持一致。
    final selecting = onSelectAll != null;
    return Padding(
      // 下 8 比上 16 小：标题离自己这一组更近，分组关系更清楚
      padding: selecting
          ? const EdgeInsets.fromLTRB(18, 10, 12, 4)
          : const EdgeInsets.fromLTRB(18, 16, 18, 8),
      child: ConstrainedBox(
        // 至少 32：按钮与日期文字垂直居中；放大字号时允许行高自然增长
        constraints: BoxConstraints(minHeight: selecting ? 32 : 0),
        child: Row(
          children: [
            // 日期与数量占左侧剩余宽度；日期过长时省略，绝不与右侧按钮重叠
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      galleryGroupLabel(date, columns, strings: s),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '$count',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            // 日期表头最右端的整组全选
            if (selecting)
              DayHeaderSelectAll(
                allSelected: allSelected,
                onPressed: onSelectAll!,
              ),
          ],
        ),
      ),
    );
  }
}
