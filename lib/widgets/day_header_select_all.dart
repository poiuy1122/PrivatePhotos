// 日期表头最右端的「全选」按钮：编辑态下按日期分组批量勾选。
//
// 由 media_grid.dart 与 system/system_day_header.dart 共用，保证时间线、
// 收藏、相册内、最近删除、系统相册五处的文案、字号与点击区一致。
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';

/// 日期表头右侧的「全选 / 取消全选」。
///
/// 只在编辑态由调用方传入 [onPressed] 时出现。高度压到 28：调用方同时会
/// 收紧表头上下 padding，让表头在进入 / 退出编辑时总高度不变，长按进入
/// 编辑态时整页内容不会往下跳。
class DayHeaderSelectAll extends StatelessWidget {
  const DayHeaderSelectAll({
    super.key,
    required this.allSelected,
    required this.onPressed,
  });

  /// 该组是否已全部勾选：决定显示「全选」还是「取消全选」
  final bool allSelected;

  /// 轻点切换整组选中；调用方负责按组内可见项加选或取消
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        // 28 高 + shrinkWrap：不按 Material 默认的 48dp 触控高度撑高表头
        minimumSize: const Size(48, 28),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        foregroundColor: Theme.of(context).colorScheme.primary,
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
      child: Text(allSelected ? s.libraryDeselectAll : s.librarySelectAll),
    );
  }
}
