// 批量选择态的标题栏：退出、已选数量、全选 / 反选、以及各页自己的批量动作。
//
// 图片页、相册内、收藏、最近删除四处共用，动作通过 entries（SelectionAction）
// 注入，保证四处的图标顺序与菜单结构一致。
//
// 取舍：反选藏在「全选」图标的长按里，不再多占一个图标，避免窄屏上挤成
// 一团；长按时补一次 Feedback.forLongPress，让隐藏手势有触觉/声音反馈。
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';

///
/// 图片页、相册内、收藏、最近删除四处的选择态长这样：
///
/// ```
/// X   已选择 3 项                    ☑ 全选        ⋮
/// ```
///
/// * 左上角 `X`：退出选择；
/// * 中间 `已选择 N 项`；
/// * `全选` 图标：轻点全选 / 取消全选，长按反选；
/// * 右侧 `⋮`：各页自己的批量动作（至少包含「反选」）。
///
/// 之前四个页面各写一份、图标顺序与菜单结构都不一样，这里收拢成一个组件，
/// 保证交互和视觉完全一致。
class SelectionAppBar extends StatelessWidget implements PreferredSizeWidget {
  const SelectionAppBar({
    super.key,
    required this.count,
    required this.allSelected,
    required this.onClose,
    required this.onSelectAll,
    required this.onInvert,
    required this.onSelected,
    required this.entries,
  });

  /// 已选中多少项
  final int count;

  /// 是否已经全选（决定「全选」图标显示为取消全选）
  final bool allSelected;

  /// 左上角 X：退出选择态
  final VoidCallback onClose;

  /// 轻点「全选」图标：按 allSelected 全选或取消全选
  final VoidCallback onSelectAll;

  /// 长按「全选」图标时的反选
  final VoidCallback onInvert;

  /// 菜单选择回调，参数是 [SelectionAction.value]
  final ValueChanged<String> onSelected;

  /// 菜单项，按顺序展示
  final List<SelectionAction> entries;

  @override
  // 固定成标准工具栏高度，Scaffold 才能正确预留这块空间
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return AppBar(
      // 选择条也保持透明：与各页浏览态的标题栏一致
      leading: IconButton(
        icon: const Icon(Icons.close_rounded),

        onPressed: onClose,
      ),
      title: Text(s.selectedCount(count)),
      actions: [
        // 用 InkResponse 而不是 IconButton：同一个控件要挂轻点和长按两套手势
        InkResponse(
          onTap: onSelectAll,
          onLongPress: () {
            // 长按是隐藏手势，补一次系统反馈，用户才知道触发了
            Feedback.forLongPress(context);
            onInvert();
          },
          // 22 接近 44px 命中区的一半，水波纹不会溢出图标太多
          radius: 22,
          child: Padding(
            // 10px 内边距把 24px 图标撑到约 44px 的点击区
            padding: const EdgeInsets.all(10),
            child: Icon(
              allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
              // 读屏用户无法自己发现长按，语义里显式说明可以反选
              semanticLabel: allSelected
                  ? s.viewerDeselectAllHint
                  : s.viewerSelectAllHint,
            ),
          ),
        ),
        // 动作因页面而异；某页没有额外动作时，连「⋮」都不显示
        if (entries.isNotEmpty)
          PopupMenuButton<String>(
            tooltip: '',
            icon: Icon(Icons.more_horiz_rounded, semanticLabel: s.more),
            onSelected: onSelected,
            itemBuilder: (context) => <PopupMenuEntry<String>>[
              for (final entry in entries)
                PopupMenuItem<String>(
                  value: entry.value,
                  child: ListTile(
                    // 去掉默认左右 16px，菜单项和图标不会显得松散
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(entry.icon),
                    title: Text(
                      entry.label,
                      // 破坏性动作（删除、移到最近删除）用错误色提示后果
                      style: entry.destructive
                          ? TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            )
                          : null,
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// [SelectionAppBar] 菜单里的一项
class SelectionAction {
  const SelectionAction({
    required this.value,
    required this.icon,
    required this.label,
    this.destructive = false,
  });

  /// 菜单项标识，会通过 onSelected 回传给页面
  final String value;

  /// 菜单项左侧图标
  final IconData icon;

  /// 菜单项文案
  final String label;

  /// true 时文字用 error 色，提示这个动作不可逆
  final bool destructive;
}
