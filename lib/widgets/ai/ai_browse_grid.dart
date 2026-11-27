// AI 页面共用的结果网格：直接沿用图片页的浏览布局。
//
// 列数读取图片页在仓库里的偏好，双指捏合改列数时两个页面一起变；
// 2~3 列自动切瀑布流，右侧有 ScrollRail 快速滚动。
//
// 与图片页的唯一区别是分组：检索结果按相似度排序，强行按日期插表头会把
// 排序打散，所以这里固定 groupByDay: false。滚动条气泡在有分数时显示
// 「相似度 0.87」，没有分数（以文搜图等入口）时退回拍摄日，拖动时不至于
// 出现一个空气泡。
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_strings.dart';
import '../../l10n/strings_ai.dart';
import '../../models/media_item.dart';
import '../../services/gallery_repository.dart';
import '../../utils/formatters.dart';
import '../../utils/masonry_layout.dart';
import '../../utils/pinch_columns.dart';
import '../media_grid.dart';
import '../scroll_rail.dart';

/// AI 检索结果 / 选图网格：继承图片页的列数、瀑布流、滚动条与捏合手势。
class AiBrowseGrid extends StatefulWidget {
  const AiBrowseGrid({
    super.key,
    required this.items,
    this.onTap,
    this.onTapWithHero,
    this.bottomLeftLabel,
    this.bottomPadding = 24,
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
  }) : assert(
         onTap != null || onTapWithHero != null,
         'AiBrowseGrid 至少需要 onTap 或 onTapWithHero 之一',
       );

  /// 网格内容，顺序即显示顺序（检索结果已按相似度排好）。
  final List<MediaItem> items;

  /// 点按某一项：结果页打开查看器，找相似页则把它选作查询图。
  final ValueChanged<MediaItem>? onTap;

  /// 同 [onTap]，但把网格实例的 Hero 作用域一并回调；要打开查看器的
  /// 结果页用它，找相似页这种只选图的场景继续用 [onTap]。
  final void Function(MediaItem item, String heroScope)? onTapWithHero;

  /// 缩略图左下角的纯文字标签（相似度）；null 表示不显示。
  final String? Function(MediaItem item)? bottomLeftLabel;

  /// 底部留白。
  final double bottomPadding;

  /// 是否按日期插入分组表头：浏览视图（时间线 / 选图）为 true，
  /// 按相似度排序的结果视图必须为 false。
  final bool groupByDay;

  /// 日期分组的排列方向；只影响分组顺序，列表本身由调用方排好。
  final bool ascending;

  /// 编辑态（批量选择）是否开启；语义与 [MediaGridView] 完全相同。
  final bool selectionMode;

  /// 编辑态下已选中的媒体 id。
  final Set<String> selectedIds;

  /// 编辑态点右上角勾选按钮；为空时整格点击走 [onTap]。
  final ValueChanged<MediaItem>? onSelectionToggle;

  /// 长按进入编辑态；为空时不安装长按手势。
  final ValueChanged<MediaItem>? onLongPress;

  /// 长按后横向滑动经过的项：只加不减 / 只减不加。
  final ValueChanged<MediaItem>? onBrushSelect;
  final ValueChanged<MediaItem>? onBrushDeselect;

  /// 日期表头右端的「全选」，只作用于传入的这一组。
  final ValueChanged<List<MediaItem>>? onSelectGroup;

  /// 可选的网格句柄：页面要恢复删除后的滚动锚点时传入。
  final GlobalKey<MediaGridViewState>? gridKey;

  @override
  State<AiBrowseGrid> createState() => _AiBrowseGridState();
}

class _AiBrowseGridState extends State<AiBrowseGrid> {
  /// 网格滚动控制器：滚动条与网格共用同一份，滚动条才能联动。
  final ScrollController _scrollController = ScrollController();

  /// 网格状态句柄：滚动条气泡要靠它取视口最上方的项。
  final GlobalKey<MediaGridViewState> _ownGridKey =
      GlobalKey<MediaGridViewState>();

  /// 页面（如找相似结果）需要在删除后恢复滚动锚点时，用外部句柄；
  /// 否则本组件自建一个，滚动条气泡照常工作。
  GlobalKey<MediaGridViewState> get _gridKey => widget.gridKey ?? _ownGridKey;

  /// 双指捏合改列数，与图片页共用同一个仓库偏好（2~16 列）。
  late final PinchColumnGesture _pinch = PinchColumnGesture(
    current: () => context.read<GalleryRepository>().columns,
    apply: (columns) => context.read<GalleryRepository>().setColumns(columns),
    min: GalleryRepository.minColumns,
    max: GalleryRepository.maxColumns,
    // 编辑态：捏合上限锁在 6，模式中不能再放大到 6 列以上
    maxOverride: () => widget.selectionMode
        ? GalleryRepository.maxEditColumns
        : GalleryRepository.maxColumns,
  );

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// 拖动滚动条时的气泡文案。
  ///
  /// 结果按相似度排序（没有日期分组），有分数就显示分数，否则显示该项的
  /// 拍摄日，与图片页滚动条的信息量保持一致。
  String _railLabel(GalleryRepository repo, AppStrings s) {
    final anchor = _gridKey.currentState?.topAnchor();
    if (anchor == null) return '';
    final item = repo.itemById(anchor.$1);
    if (item == null) return '';
    final score = widget.bottomLeftLabel?.call(item);
    if (score != null && score.isNotEmpty) return s.aiSimilarityScore(score);
    return formatDayHeader(item.createdAt, strings: s);
  }

  @override
  Widget build(BuildContext context) {
    // watch：图片页捏合或设置里改列数后，结果页的列数与瀑布流立即跟随。
    final repo = context.watch<GalleryRepository>();
    final s = AppStrings.of(context);
    final columns = repo.columns;
    return Listener(
      // translucent：手指落在格子缝隙间也能被捏合手势收到。
      behavior: HitTestBehavior.translucent,
      onPointerDown: _pinch.down,
      onPointerMove: _pinch.move,
      onPointerUp: _pinch.up,
      onPointerCancel: _pinch.up,
      child: Stack(
        children: [
          MediaGridView(
            key: _gridKey,
            controller: _scrollController,
            items: widget.items,
            columns: columns,
            // 2~3 列自动瀑布流，与图片页同一套推导
            masonry: masonryEnabledForColumns(columns),
            // 结果视图不分组；浏览视图跟胶囊的「时间 / 平铺」走
            groupByDay: widget.groupByDay,
            ascending: widget.ascending,
            // 8 列以上格子太窄，角标会糊成一片
            hideBadges: columns > 8,
            bottomPadding: widget.bottomPadding,
            bottomLeftLabel: widget.bottomLeftLabel,
            // 编辑态整组透传：勾选、长按进入、滑动刷选与日期组全选
            selectionMode: widget.selectionMode,
            selectedIds: widget.selectedIds,
            onSelectionToggle: widget.onSelectionToggle,
            onLongPress: widget.onLongPress,
            onBrushSelect: widget.onBrushSelect,
            onBrushDeselect: widget.onBrushDeselect,
            onSelectGroup: widget.onSelectGroup,
            onTap: widget.onTap,
            onTapWithHero: widget.onTapWithHero,
          ),
          // 滚动条浮在网格右侧；编辑态让位给选择操作，与相册内页一致
          if (!widget.selectionMode)
            Positioned(
              top: 0,
              right: 0,
              bottom: 0,
              child: ScrollRail(
                controller: _scrollController,
                labelAt: (_) => _railLabel(repo, s),
              ),
            ),
        ],
      ),
    );
  }
}
