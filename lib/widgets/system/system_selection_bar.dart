// 系统相册多选时浮在底部的操作条：已选数量 + 清空 + 确认导入。
//
// 由 lib/pages/system_gallery_page.dart 在 _selected 非空时叠在列表上方，
// 位置随 embedded（是否嵌在别的页面里）调整，本组件只管排版。
//
// 设计取舍：用 Material + elevation 做成一张浮起的「卡片」而不是
// BottomAppBar，这样不需要 Scaffold 的 bottomNavigationBar 槽位，也不会
// 把下面的网格挤上去；圆角 22 与筛选芯片保持同一套圆角语言。
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../../l10n/strings_common.dart';
import '../../l10n/strings_system_gallery.dart';

/// 多选操作条：左侧已选数量与「清空」，右侧确认按钮。
///
/// 只负责显示与转发回调；勾选集合、导入逻辑都在 system_gallery_page 里。
class SystemSelectionBar extends StatelessWidget {
  const SystemSelectionBar({
    super.key,
    // 已选数量，直接拼进文案
    required this.count,
    required this.onClear,
    required this.onCommit,
    required this.isPicking,
  });

  /// 已选中的资产数量
  final int count;

  /// 清空当前选择
  final VoidCallback onClear;

  /// 确认：把选中的资产导入本应用
  final VoidCallback onCommit;

  /// 是否为「选一项/选封面」场景：true 时按钮变成「选好了」、
  /// 图标换成对勾；当前系统相册页固定传 false（导入场景）。
  final bool isPicking;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Material(
      // 8 的阴影足够让它从网格上「浮」起来，又不至于拖出一条长影子
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.25),
      // 22 与筛选芯片一致，整页的圆角语言保持统一
      borderRadius: BorderRadius.circular(22),
      color: scheme.surface,
      child: Padding(
        // 右侧只留 8：FilledButton 自带内边距，再多留会显得很空
        padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
        child: Row(
          children: [
            Text(
              s.systemSelectedCount(count),
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            // 「清空」用文字按钮而非图标：这是有代价的操作，
            // 文字比一个 × 更难误触，也更容易被看懂。
            TextButton(onPressed: onClear, child: Text(s.clear)),
            const Spacer(),
            FilledButton.icon(
              onPressed: onCommit,
              icon: Icon(
                isPicking ? Icons.check_rounded : Icons.download_rounded,
                size: 18,
              ),
              label: Text(isPicking ? s.systemPickDone : s.systemImportToApp),
            ),
          ],
        ),
      ),
    );
  }
}
