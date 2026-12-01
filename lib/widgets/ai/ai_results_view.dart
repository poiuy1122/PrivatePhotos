// AI 功能结果网格的共用外壳：空态 + 图片页式浏览网格 + 查看器跳转。
import 'package:material_ui/material_ui.dart';

import '../../models/media_item.dart';
import '../../pages/bundle_view_page.dart';
import '../../pages/viewer_page.dart';
import '../../utils/formatters.dart';
import '../../utils/viewer_transition.dart';
import '../empty_view.dart';
import '../media_grid.dart';
import 'ai_browse_grid.dart';

/// 展示一组检索结果；点缩略图进入查看器，左右滑沿用同一组结果。
///
/// 网格本身走 [AiBrowseGrid]，与图片页共享列数、瀑布流、滚动条与捏合手势。
class AiResultsView extends StatelessWidget {
  const AiResultsView({
    super.key,
    required this.items,
    required this.emptyTitle,
    required this.emptyMessage,
    this.scores,
    this.groupByDay = false,
    this.ascending = false,
    this.selectionMode = false,
    this.selectedIds = const <String>{},
    this.onSelectionToggle,
    this.onLongPress,
    this.onBrushSelect,
    this.onBrushDeselect,
    this.onSelectGroup,
    this.gridKey,
  });

  final List<MediaItem> items;
  final String emptyTitle;
  final String emptyMessage;

  /// 可选的「媒体 id → 相似度」映射：提供后每个缩略图左下角显示两位小数
  /// （0.00 ~ 1.00）。以文搜图等不展示分数的入口可不传。
  final Map<String, double>? scores;

  /// 是否按日期分组；检索结果默认不分组，相册找相似的组内页可开。
  final bool groupByDay;

  /// 日期分组方向，仅 [groupByDay] 为 true 时有意义。
  final bool ascending;

  /// 编辑态（批量选择）是否开启；组内页的编辑模式直接复用这套逻辑。
  final bool selectionMode;

  /// 编辑态下已选中的媒体 id。
  final Set<String> selectedIds;

  /// 编辑态点右上角勾选按钮：切换该项选中状态。
  final ValueChanged<MediaItem>? onSelectionToggle;

  /// 长按进入编辑态并选中该项。
  final ValueChanged<MediaItem>? onLongPress;

  /// 长按后横向滑动经过的项：只加不减 / 只减不加。
  final ValueChanged<MediaItem>? onBrushSelect;
  final ValueChanged<MediaItem>? onBrushDeselect;

  /// 日期表头右端的「全选」，只作用于传入的这一组。
  final ValueChanged<List<MediaItem>>? onSelectGroup;

  /// 可选的网格句柄：页面删除后恢复滚动锚点时传入。
  final GlobalKey<MediaGridViewState>? gridKey;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return EmptyView(
        icon: Icons.auto_awesome_outlined,
        title: emptyTitle,
        message: emptyMessage,
      );
    }
    final scores = this.scores;
    return AiBrowseGrid(
      items: items,
      groupByDay: groupByDay,
      ascending: ascending,
      selectionMode: selectionMode,
      selectedIds: selectedIds,
      onSelectionToggle: onSelectionToggle,
      onLongPress: onLongPress,
      onBrushSelect: onBrushSelect,
      onBrushDeselect: onBrushDeselect,
      onSelectGroup: onSelectGroup,
      gridKey: gridKey,
      bottomLeftLabel: scores == null
          ? null
          : (item) {
              final score = scores[item.id];
              // 余弦相似度理论区间 [-1, 1]；展示时夹到 0~1，
              // 负数在相册场景里没有意义，统一显示为 0.00。
              return score == null ? null : formatSimilarity(score);
            },
      onTapWithHero: (item, heroScope) {
        // 项目束进入自己的图片网格页，其余结果照旧进查看器
        if (openBundleViewIfNeeded(context, item)) return;
        final index = items.indexOf(item);
        Navigator.of(context).push(
          mediaViewerRoute<void>(
            (_) => MediaViewerPage(
              ids: <String>[for (final each in items) each.id],
              initialIndex: index < 0 ? 0 : index,
              // 查看器左下角也显示同一条分数，翻页时跟着当前项切换。
              scores: scores,
              heroScope: heroScope,
            ),
          ),
        );
      },
    );
  }
}
