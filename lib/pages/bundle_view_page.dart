// 项目束视图页：把项目束内部的图片铺成与图片页「连续平铺」一样的网格。
//
// 入口：时间线 / 相册内页 / 搜索结果 / AI 结果里点项目束；页内再点任意
// 一张进入全屏查看器。页面没有相册 / 类型胶囊栏，但保留列数捏合、选择态、
// 拖动排序与「添加图片」（系统相册 / 图片页）。
//
// 关键取舍：
// * 顺序默认就是束内阅读顺序（bundleItemIds），标题栏菜单可切成反向；
//   拖动排序写回同一份顺序，反向视图下按反变换存回，顺序语义不变。
// * 网格固定 groupByDay: false：项目束没有日期分组，视觉上就是连续平铺；
//   拖动排序传 reorderAcrossDays: true，跨日期也能自由换位。
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/media_item.dart';
import '../services/gallery_repository.dart';
import '../utils/masonry_layout.dart';
import '../utils/pinch_columns.dart';
import '../utils/viewer_transition.dart';
import '../widgets/bundle_add_sheet.dart';
import '../widgets/delete_selection.dart';
import '../widgets/empty_view.dart';
import '../widgets/media_grid.dart';
import '../widgets/page_backdrop.dart';
import '../widgets/page_chrome.dart';
import '../widgets/scroll_rail.dart';
import '../widgets/selection_app_bar.dart';
import '../widgets/snack.dart';
import 'viewer_page.dart';

/// 打开项目束视图页的统一路由。
Route<void> bundleViewRoute(String bundleId) => MaterialPageRoute<void>(
  builder: (_) => BundleViewPage(bundleId: bundleId),
);

/// 点按媒体条目的共用分流：项目束进入项目束视图页，其余交给查看器。
///
/// 返回 true 表示已处理，调用方直接 return；false 时继续原来的查看器流程。
/// 放在入口处共用，避免每个网格回调各写一份 `if (item.isBundle)`。
bool openBundleViewIfNeeded(BuildContext context, MediaItem item) {
  if (!item.isBundle) return false;
  Navigator.of(context).push(bundleViewRoute(item.id));
  return true;
}

/// 项目束内部的图片网格页。
class BundleViewPage extends StatefulWidget {
  const BundleViewPage({super.key, required this.bundleId});

  /// 要展示的项目束 id；页面实时从仓库解析，束被删除后显示空态。
  final String bundleId;

  @override
  State<BundleViewPage> createState() => _BundleViewPageState();
}

/// 项目束视图页的全部临时状态：选择集、排序方向、拖动模式与滚动折叠。
///
/// 这些状态退出页面即丢弃；列数沿用仓库的 detailColumns（与相册内页
/// 共用 2~16 的详情页列数），不额外保存。
class _BundleViewPageState extends State<BundleViewPage> {
  /// 当前选中的子图 id 集
  final Set<String> _selection = <String>{};

  /// 显式选择态：一项都没选时也保持选择界面
  bool _selectMode = false;

  /// 是否处于拖动排序模式
  bool _reordering = false;

  /// 排序方向：false = 束内顺序，true = 反向
  bool _ascending = false;

  /// 标题栏折叠进度（0~1）
  double _collapse = 0;

  /// 网格滚动控制器：页面持有，拖动排序与滚动条共用
  final ScrollController _scrollController = ScrollController();

  /// 取滚动锚点的网格句柄
  final GlobalKey<MediaGridViewState> _gridKey =
      GlobalKey<MediaGridViewState>();

  /// 双指捏合改列数（与相册内页同一套列数区间）
  late final PinchColumnGesture _pinch = PinchColumnGesture(
    current: () => context.read<GalleryRepository>().detailColumns,
    apply: (columns) =>
        context.read<GalleryRepository>().setDetailColumns(columns),
    min: GalleryRepository.minColumns,
    max: GalleryRepository.maxColumns,
    // 选择 / 排序态期间捏合上限锁在 6：大列数下勾选与拖动都会失效
    maxOverride: () => _selecting || _reordering
        ? GalleryRepository.maxEditColumns
        : GalleryRepository.maxColumns,
  );

  bool get _selecting => _selectMode || _selection.isNotEmpty;

  /// 滚动监听：把偏移折算成标题栏折叠进度。
  void _onScrollChanged() {
    if (!_scrollController.hasClients) return;
    final next = collapseProgress(_scrollController.position.pixels);
    if (!collapseChanged(_collapse, next)) return;
    setState(() => _collapse = next);
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScrollChanged);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScrollChanged);
    _scrollController.dispose();
    super.dispose();
  }

  /// 大列数只浏览，要选择 / 排序先降到 6 列（与相册内页一致）。
  bool get _selectionDisabled =>
      context.read<GalleryRepository>().detailColumns >
      GalleryRepository.maxEditColumns;

  // ---------------- 选择 ----------------

  /// 选择态下点勾选按钮：切换这一项
  void _toggle(String id) {
    if (_selectionDisabled) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selectMode = true;
      if (!_selection.add(id)) _selection.remove(id);
    });
  }

  /// 长按：进入选择态并选中当前项
  void _onLongPress(MediaItem item) {
    if (_selectionDisabled) return;
    // 双指捏合期间不进入编辑态
    if (_pinch.active) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _selectMode = true;
      _selection.add(item.id);
    });
  }

  /// 滑动批量选择：只加不减
  void _onBrushSelect(MediaItem item) {
    if (_selectionDisabled) return;
    if (_selection.contains(item.id)) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selectMode = true;
      _selection.add(item.id);
    });
  }

  /// 起点已选中时，滑过的项被取消选择
  void _onBrushDeselect(MediaItem item) {
    if (_selectionDisabled) return;
    if (!_selection.contains(item.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _selection.remove(item.id));
  }

  /// 退出选择态
  void _clearSelection() {
    if (_selection.isEmpty && !_selectMode) return;
    setState(() {
      _selection.clear();
      _selectMode = false;
    });
  }

  /// 全选 / 全不选：范围是当前显示的图片（反向视图下也一样）
  void _selectAll(List<String> ids) {
    if (ids.isEmpty) return;
    setState(() {
      if (_selection.length == ids.length) {
        _selection.clear();
      } else {
        _selection
          ..clear()
          ..addAll(ids);
      }
    });
  }

  /// 反选
  void _invert(List<String> ids) {
    setState(() {
      for (final id in ids) {
        if (!_selection.add(id)) _selection.remove(id);
      }
    });
  }

  /// 选中项是否全部已收藏（决定菜单显示「收藏」还是「取消收藏」）
  bool get allFavorited {
    if (_selection.isEmpty) return false;
    final repo = context.read<GalleryRepository>();
    final byId = repo.itemLookup();
    return _selection.every((id) => byId[id]?.favorite ?? false);
  }

  // ---------------- 操作 ----------------

  /// 批量收藏 / 取消收藏
  void _toggleFavoriteSelection() {
    if (_selection.isEmpty) return;
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    final count = _selection.length;
    repo.toggleFavorite(_selection.toList(growable: false));
    _clearSelection();
    showGallerySnack(context, s.albumFavoriteUpdatedSnack(count));
  }

  /// 把选中图片移出项目束；移空后项目束消失并返回上一页。
  Future<void> _removeSelected() async {
    final ids = _selection.toList(growable: false);
    if (ids.isEmpty) return;
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    // 提示与 navigator 在 await 前取好：回来时本页可能已经不在树上
    final snack = GallerySnackChannel.of(context);
    final navigator = Navigator.of(context);
    final removed = await repo.removeFromBundleMany(widget.bundleId, ids);
    if (!mounted) return;
    _clearSelection();
    final bundle = repo.itemById(widget.bundleId);
    if (bundle == null || !bundle.isBundle) {
      snack?.show(s.bundleRemovedAllSnack);
      navigator.maybePop();
      return;
    }
    snack?.show(s.bundleRemovedSnack(removed));
  }

  /// 导出选中图片到系统相册
  Future<void> _export() async {
    final ids = _selection.toList(growable: false);
    if (ids.isEmpty) return;
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    final count = await repo.exportToGallery(ids);
    if (!mounted) return;
    showGallerySnack(context, s.albumExportedSnack(count));
  }

  /// 删除选中图片：移入最近删除；内部图片删空后项目束一起消失。
  Future<void> _delete() async {
    final ids = _selection.toList(growable: false);
    if (ids.isEmpty) return;
    final repo = context.read<GalleryRepository>();
    final navigator = Navigator.of(context);
    final done = await confirmAndDeleteSelection(
      context,
      ids: ids,
      grid: _gridKey.currentState,
      onCleared: _clearSelection,
      notify: (message) => showGallerySnack(context, message),
    );
    if (!done || !mounted) return;
    final bundle = repo.itemById(widget.bundleId);
    if (bundle == null || !bundle.isBundle) navigator.maybePop();
  }

  /// 打开「添加图片」弹层
  Future<void> _openAddSheet() =>
      showBundleAddSheet(context, bundleId: widget.bundleId);

  /// 点缩略图：整个项目束作为一个大图页打开，从点中的那张开始看。
  ///
  /// 交给查看器的是束 id 而不是子图列表：这样 BundleStage 才能提供
  /// 「竖向连续长图流 / 横向单张视图」两种模式与底部缩略图条。
  void _openViewer(MediaItem item, String heroScope) {
    Navigator.of(context).push(
      mediaViewerRoute<void>(
        (_) => MediaViewerPage(
          ids: <String>[widget.bundleId],
          initialIndex: 0,
          heroScope: heroScope,
          initialBundleChildId: item.id,
        ),
      ),
    );
  }

  /// 拖动结束：把显示顺序写回项目束；反向视图下先反变换。
  void _reorderBundle(List<String> displayedIds) {
    final repo = context.read<GalleryRepository>();
    final order = _ascending
        ? displayedIds.reversed.toList(growable: false)
        : displayedIds;
    repo.setBundleOrder(widget.bundleId, order);
  }

  /// 进入排序模式前把列数夹到可编辑范围（与相册内页一致）。
  void _enterReorderMode(GalleryRepository repo) {
    if (repo.detailColumns > GalleryRepository.maxEditColumns) {
      repo.setDetailColumns(GalleryRepository.maxEditColumns);
    }
    // 移动模式最少 4 列：2 / 3 列的大格子不适合排序
    if (repo.detailColumns < 4) repo.setDetailColumns(4);
    setState(() => _reordering = true);
  }

  /// 进入批量选择：大列数先降到 6 列，避免勾选热区太小。
  void _enterSelectMode(GalleryRepository repo) {
    if (repo.detailColumns > GalleryRepository.maxEditColumns) {
      repo.setDetailColumns(GalleryRepository.maxEditColumns);
    }
    setState(() => _selectMode = true);
  }

  /// 滚动条气泡：视口最上方那一项的拍摄日
  String _scrollLabel(double offset) => topItemDayLabel(context, _gridKey);

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final repo = context.watch<GalleryRepository>();
    final bundle = repo.itemById(widget.bundleId);
    // 束被删除 / 拆开：仍给出可返回的空壳，不自动 pop 已打开的页面
    if (bundle == null || !bundle.isBundle) {
      return Scaffold(
        appBar: AppBar(title: Text(s.bundlePageTitle)),
        body: EmptyView(
          icon: Icons.auto_stories_outlined,
          title: s.dataBundleBundleMissing,
        ),
      );
    }
    final children = repo.bundleChildren(bundle);
    // 显示顺序：默认束内顺序，反向时整份倒过来
    final displayed = _ascending
        ? children.reversed.toList(growable: false)
        : children;
    // 当前可见 id，供全选 / 反选 / 滑选与空态判断共用
    final ids = <String>[for (final item in displayed) item.id];
    final selecting = _selecting;
    final scheme = Theme.of(context).colorScheme;
    // 菜单图标与文案共用同一次判断，避免 build 里连建两次 id 表
    final favorited = allFavorited;

    return PopScope(
      // 排序态或选择态都先拦返回：一次返回只退出当前模式，不退页面
      canPop: !(_reordering || selecting),
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        setState(() {
          _reordering = false;
          _selectMode = false;
          _selection.clear();
        });
      },
      child: PageBackdrop(
        setting: repo.backgroundSetting,
        child: Scaffold(
          // 底色交给 PageBackdrop，本页透明才能让壁纸透出来
          backgroundColor: Colors.transparent,
          // 浏览 / 选择态铺到状态栏下；排序态让出标题栏，提示条不压内容
          extendBodyBehindAppBar: !_reordering,
          appBar: _reordering
              ? AppBar(
                  // 关闭只是退出排序模式；顺序在每次拖动结束时就已落库
                  leading: IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(() => _reordering = false),
                  ),
                  title: Text(s.libraryReorderTitle),
                  actions: [
                    // 插入 / 交换两种落位语义，切换会持久化到仓库
                    IconButton(
                      icon: Icon(
                        repo.moveInsert
                            ? Icons.playlist_add_rounded
                            : Icons.swap_horiz_rounded,
                      ),
                      onPressed: () => repo.setMoveInsert(!repo.moveInsert),
                    ),
                    // 「完成」与左上关闭等价
                    TextButton(
                      onPressed: () => setState(() => _reordering = false),
                      child: Text(s.done),
                    ),
                  ],
                )
              : selecting
              ? SelectionAppBar(
                  count: _selection.length,
                  allSelected:
                      ids.isNotEmpty && _selection.length == ids.length,
                  onClose: _clearSelection,
                  onSelectAll: () => _selectAll(ids),
                  onInvert: () => _invert(ids),
                  onSelected: (value) {
                    switch (value) {
                      case 'favorite':
                        _toggleFavoriteSelection();
                      case 'remove':
                        _removeSelected();
                      case 'export':
                        _export();
                      case 'delete':
                        _delete();
                    }
                  },
                  entries: <SelectionAction>[
                    SelectionAction(
                      value: 'favorite',
                      icon: favorited
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      label: favorited
                          ? s.albumActionUnfavorite
                          : s.albumActionFavorite,
                    ),
                    SelectionAction(
                      value: 'remove',
                      icon: Icons.playlist_remove_rounded,
                      label: s.bundleActionRemove,
                    ),
                    SelectionAction(
                      value: 'export',
                      icon: Icons.upload_rounded,
                      label: s.albumActionExport,
                    ),
                    SelectionAction(
                      value: 'delete',
                      icon: Icons.delete_outline_rounded,
                      label: s.delete,
                      destructive: true,
                    ),
                  ],
                )
              // 浏览态：透明标题栏浮在网格上，文字透明度跟着 _collapse 走
              : AppBar(
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  scrolledUnderElevation: 10,
                  title: AnimatedOpacity(
                    opacity: (1 - _collapse).clamp(0.0, 1.0),
                    duration: const Duration(milliseconds: 160),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(s.bundlePageTitle),
                        Text(
                          s.bundlePageSummary(children.length),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    // 正序 / 倒序：菜单比单按钮切换更能说明当前是哪种顺序
                    PopupMenuButton<bool>(
                      tooltip: '',
                      enabled: children.length > 1,
                      icon: Icon(
                        Icons.swap_vert_rounded,
                        semanticLabel: s.bundleOrderTooltip,
                      ),
                      initialValue: _ascending,
                      onSelected: (value) => setState(() => _ascending = value),
                      itemBuilder: (context) => <PopupMenuEntry<bool>>[
                        CheckedPopupMenuItem<bool>(
                          value: false,
                          checked: !_ascending,
                          child: Text(s.bundleOrderBundle),
                        ),
                        CheckedPopupMenuItem<bool>(
                          value: true,
                          checked: _ascending,
                          child: Text(s.bundleOrderReversed),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.add_photo_alternate_outlined,
                        semanticLabel: s.bundleAddContent,
                      ),
                      onPressed: _openAddSheet,
                    ),
                    if (children.isNotEmpty)
                      PopupMenuButton<String>(
                        tooltip: '',
                        icon: Icon(Icons.edit_outlined, semanticLabel: s.edit),
                        onSelected: (value) {
                          if (value == 'move') {
                            _enterReorderMode(repo);
                          } else {
                            _enterSelectMode(repo);
                          }
                        },
                        itemBuilder: (context) => <PopupMenuEntry<String>>[
                          // 只有一项时排序没有意义，直接不给入口
                          if (children.length > 1)
                            PopupMenuItem<String>(
                              value: 'move',
                              child: ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.swap_vert_rounded),
                                title: Text(s.libraryReorderAction),
                              ),
                            ),
                          PopupMenuItem<String>(
                            value: 'select',
                            child: ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.checklist_rounded),
                              title: Text(s.libraryBatchSelect),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
          body: Listener(
            // translucent：空白处也要收到指针，捏合起手才不会漏
            behavior: HitTestBehavior.translucent,
            onPointerDown: _pinch.down,
            onPointerMove: _pinch.move,
            onPointerUp: _pinch.up,
            onPointerCancel: _pinch.up,
            child: Column(
              children: [
                if (_reordering) const _BundleReorderHint(),
                Expanded(
                  child: children.isEmpty
                      ? Column(
                          children: [
                            // 排序态没有透明标题栏，不必替状态栏留白
                            SizedBox(
                              height: _reordering ? 0 : appBarInset(context),
                            ),
                            Expanded(
                              child: EmptyView(
                                icon: Icons.auto_stories_rounded,
                                title: s.viewerBundleEmpty,
                                message: s.bundleEmptyMessage,
                                actions: [
                                  FilledButton.icon(
                                    onPressed: _openAddSheet,
                                    icon: const Icon(
                                      Icons.add_photo_alternate_outlined,
                                    ),
                                    label: Text(s.bundleAddContent),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        )
                      : Stack(
                          children: [
                            MediaGridView(
                              key: _gridKey,
                              controller: _scrollController,
                              items: displayed,
                              // 项目束视图 = 连续平铺：不按日期分组
                              groupByDay: false,
                              ascending: false,
                              columns: repo.detailColumns,
                              // 列数小于 4 自动切瀑布流，与图片页同一规则
                              masonry: masonryEnabledForColumns(
                                repo.detailColumns,
                              ),
                              selectionMode: selecting,
                              selectedIds: _selection,
                              reorderMode: _reordering,
                              moveInsert: repo.moveInsert,
                              // 束内顺序与日期无关：拖动可以跨天自由换位
                              reorderAcrossDays: true,
                              hideBadges: repo.detailColumns > 8,
                              // 点整格进查看器；选择态下勾选只认右上角热区
                              onTapWithHero: (item, heroScope) =>
                                  _openViewer(item, heroScope),
                              onSelectionToggle: (item) => _toggle(item.id),
                              // 排序态长按让给拖动，不再进入选择
                              onLongPress: _reordering ? null : _onLongPress,
                              onBrushSelect: _onBrushSelect,
                              onBrushDeselect: _onBrushDeselect,
                              // 一次拖动结束交一份完整 id 顺序给仓库
                              onReorderList: _reorderBundle,
                              // 浏览态顶部让出透明标题栏的高度
                              header: _reordering
                                  ? null
                                  : SizedBox(height: appBarInset(context)),
                              bottomPadding: 40,
                            ),
                            // 缩放与排序时隐藏滚动条，避免和手指抢手势
                            if (!selecting && !_reordering)
                              Positioned(
                                top: 0,
                                right: 0,
                                bottom: 0,
                                child: ScrollRail(
                                  controller: _scrollController,
                                  labelAt: _scrollLabel,
                                ),
                              ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 排序态顶部的提示条：项目束内整束可自由换位，不受日期限制。
class _BundleReorderHint extends StatelessWidget {
  const _BundleReorderHint();

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      // 左右 14 与网格内边距对齐；上 10 下 6 让提示贴近列表又不挤
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        // 8% 主色：看得出是提示，又不抢缩略图的注意力
        color: scheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.drag_indicator_rounded, size: 17, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              s.bundleReorderHint,
              style: TextStyle(fontSize: 11.5, color: scheme.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}
