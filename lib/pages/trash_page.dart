// 最近删除页：数据来自 GalleryRepository.trashItems（TrashEntry 列表），
// 每条都带删除时间，用来算「还剩几天」以及是否过期。
// 保留 30 天由 TrashEntry.retention 定义；过期条目在仓库启动、删除、
// 恢复时自动清理，本页只负责恢复、彻底删除与清空，不自己判断过期。
// 与收藏页共享选择态与刷选约定，但列数上限更低（maxTrashColumns = 6），
// 因为回收站更强调「看清是哪一项 + 还剩几天」。
// 点条目进入查看器时传 ViewerSource.trash，同一个壳换成恢复/详情菜单。
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_common.dart';
import '../l10n/strings_secondary.dart';
import '../models/media_item.dart';
import '../services/gallery_repository.dart';
import '../utils/formatters.dart';
import '../utils/pinch_columns.dart';
import '../utils/viewer_transition.dart';
import 'viewer_page.dart';
import '../widgets/selection_app_bar.dart';
import '../widgets/dialogs.dart';
import '../widgets/empty_view.dart';
import '../widgets/media_grid.dart';
import '../widgets/page_backdrop.dart';
import '../widgets/snack.dart';

/// 最近删除：删除的内容保留 30 天，可恢复或彻底删除。
///
/// 页面只读仓库给出的回收站快照；恢复与清除都交给仓库完成，
/// 成功后由 notifyListeners 触发重建，本页不手动刷新列表。
class TrashPage extends StatefulWidget {
  const TrashPage({super.key});

  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  /// 已选中的条目 id。用 Set 是为了 O(1) 判断选中，且天然去重。
  final Set<String> _selection = <String>{};

  /// 交给 MediaGridView 使用；本页不监听滚动，故没有额外 listener。
  final ScrollController _scrollController = ScrollController();

  /// 回收站有独立的列数偏好（trashColumns），不与时间线共用。
  late final PinchColumnGesture _pinch = PinchColumnGesture(
    current: () => context.read<GalleryRepository>().trashColumns,
    apply: (columns) =>
        context.read<GalleryRepository>().setTrashColumns(columns),
    min: GalleryRepository.minColumns,
    max: GalleryRepository.maxTrashColumns,
  );

  /// 显式编辑态：即使一项都没选也保持选择界面（否则取消最后一项就会被弹回浏览态）
  bool _selectMode = false;

  /// 选择态：显式编辑或已有选中项。取消最后一项时靠 _selectMode
  /// 决定是回到浏览态还是继续留在选择界面。
  bool get _selecting => _selectMode || _selection.isNotEmpty;

  @override
  void dispose() {
    // 控制器由本页创建，必须在这里释放，否则泄漏。
    _scrollController.dispose();
    super.dispose();
  }

  /// 点按切换单项：只改选中集合，不主动把 _selectMode 置 true。
  void _toggle(String id) {
    setState(() {
      if (!_selection.add(id)) _selection.remove(id);
    });
  }

  /// 长按进入选择态并选中该项（和图片页一致：不再用 _toggle 反复翻转）
  void _onLongPress(MediaItem item) {
    // 双指捏合期间不进入编辑态：第二根手指可能落在网格外，
    // 网格内部数不到它，这里按页面级指针再做一次兜底。
    if (_pinch.active) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _selectMode = true;
      _selection.add(item.id);
    });
  }

  /// 滑动批量选择：只加不减，避免来回滑动时反复切换
  void _onBrushSelect(MediaItem item) {
    if (_selection.contains(item.id)) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selectMode = true;
      _selection.add(item.id);
    });
  }

  /// 起点已选中时，滑动经过的项被取消选择（只减不加）
  void _onBrushDeselect(MediaItem item) {
    if (!_selection.contains(item.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _selection.remove(item.id));
  }

  /// 退出选择态：已经是浏览态时提前返回，省掉一次无意义的 setState。
  void _clearSelection() {
    if (_selection.isEmpty && !_selectMode) return;
    setState(() {
      _selection.clear();
      _selectMode = false;
    });
  }

  /// 全选 / 取消全选：已全选就清空，否则整体替换成当前全部 id。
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

  /// 日期表头最右端的「全选」：只增删这一组，不动其它日期已选的内容。
  void _toggleGroupSelection(List<MediaItem> items) {
    if (items.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      final ids = <String>[for (final item in items) item.id];
      if (ids.every(_selection.contains)) {
        _selection.removeAll(ids);
      } else {
        _selection.addAll(ids);
      }
    });
  }

  /// 反选：逐项翻转。Set.add 返回 false 说明原本已选，正好借此移除。
  void _invert(List<String> ids) {
    setState(() {
      for (final id in ids) {
        if (!_selection.add(id)) _selection.remove(id);
      }
    });
  }

  /// 批量恢复：仓库会把文件放回删除前的相册，返回成功条数。
  Future<void> _restore() async {
    final ids = _selection.toList(growable: false);
    if (ids.isEmpty) return;
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    final count = await repo.restoreTrash(ids);
    if (!mounted) return;
    _clearSelection();
    showGallerySnack(context, s.secondaryTrashRestored(count));
  }

  /// 彻底删除选中项：删掉就找不回来，所以先过一道破坏性确认。
  Future<void> _purge() async {
    final ids = _selection.toList(growable: false);
    if (ids.isEmpty) return;
    final s = AppStrings.of(context);
    final ok = await showConfirmDialog(
      context,
      title: s.secondaryTrashPurgeLabel,
      message: s.secondaryTrashPurgeMessage(ids.length),
      confirmText: s.secondaryTrashPurgeLabel,
      destructive: true,
    );
    if (!ok || !mounted) return;
    final repo = context.read<GalleryRepository>();
    final count = await repo.purgeTrash(ids);
    if (!mounted) return;
    _clearSelection();
    showGallerySnack(context, s.secondaryTrashPurged(count));
  }

  /// 清空回收站：一次删掉全部条目，同样要确认，返回实际清掉的条数。
  Future<void> _emptyTrash() async {
    final s = AppStrings.of(context);
    final ok = await showConfirmDialog(
      context,
      title: s.secondaryTrashEmptyDialogTitle,
      message: s.secondaryTrashEmptyDialogMessage,
      confirmText: s.clear,
      destructive: true,
    );
    if (!ok || !mounted) return;
    final repo = context.read<GalleryRepository>();
    final count = await repo.emptyTrash();
    if (!mounted) return;
    _clearSelection();
    showGallerySnack(context, s.secondaryTrashEmptied(count));
  }

  /// 点条目进入全屏查看器（回收站模式：菜单里是「恢复 / 详细信息」）
  void _openViewer(TrashEntry entry, List<MediaItem> items, String heroScope) {
    // 找不到就退回第 0 项：查看器内部按 id 解析，不会因此崩。
    final index = items.indexWhere((item) => item.id == entry.item.id);
    Navigator.of(context).push(
      mediaViewerRoute<void>(
        (_) => MediaViewerPage(
          ids: <String>[for (final item in items) item.id],
          initialIndex: index < 0 ? 0 : index,
          source: ViewerSource.trash,
          heroScope: heroScope,
        ),
      ),
    );
  }

  /// 选择态与浏览态是两套 AppBar，其余布局共用。
  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final repo = context.watch<GalleryRepository>();
    // 仓库已按删除时间倒序排好（刚删的在最前），这里直接照单渲染。
    final entries = repo.trashItems;
    // MediaGridView 只认 MediaItem，先把 TrashEntry 摊平成纯媒体列表。
    final items = <MediaItem>[for (final entry in entries) entry.item];
    final ids = <String>[for (final item in items) item.id];
    final scheme = Theme.of(context).colorScheme;
    // 空列表不能算「全选」，否则标题栏会出现「已选 0 项」的错觉。
    final allSelected = ids.isNotEmpty && _selection.length == ids.length;

    // 选择态先吃掉返回手势：第一次返回只退出选择，不离开页面。
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _clearSelection();
      },
      child: PageBackdrop(
        // 全局背景图对最近删除页同样生效；透明底让壁纸从网格与栏后透出
        setting: repo.backgroundSetting,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: _selecting
              // 选择态交给统一组件；SelectionAction 的顺序就是
              // 底部操作条的排列顺序。
              ? SelectionAppBar(
                  count: _selection.length,
                  allSelected: allSelected,
                  onClose: _clearSelection,
                  onSelectAll: () => _selectAll(ids),
                  onInvert: () => _invert(ids),
                  onSelected: (value) {
                    switch (value) {
                      case 'restore':
                        _restore();
                      case 'purge':
                        _purge();
                    }
                  },
                  entries: <SelectionAction>[
                    SelectionAction(
                      value: 'restore',
                      icon: Icons.restore_rounded,
                      label: s.secondaryTrashRestoreLabel,
                    ),
                    SelectionAction(
                      value: 'purge',
                      icon: Icons.delete_forever_rounded,
                      label: s.secondaryTrashPurgeLabel,
                      destructive: true,
                    ),
                  ],
                )
              : AppBar(
                  // 标题栏保持全透明，滚动内容从栏下穿过
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(s.recentlyDeleted),
                      Text(
                        entries.isEmpty
                            ? s.secondaryTrashEmptySubtitle
                            : s.secondaryTrashSubtitle(
                                entries.length,
                                formatBytes(repo.trashBytes),
                              ),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    // 批量选择只从长按缩略图进入，这里不再放入口
                    if (entries.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.delete_sweep_rounded),
                        onPressed: _emptyTrash,
                      ),
                  ],
                ),
          body: Listener(
            // 只用来接指针事件做「捏合改列数」，不拦截点击。
            behavior: HitTestBehavior.translucent,
            onPointerDown: _pinch.down,
            onPointerMove: _pinch.move,
            onPointerUp: _pinch.up,
            onPointerCancel: _pinch.up,
            child: Column(
              children: [
                Container(
                  margin: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    // 0.07 的主色底只做区域区分，不能压过缩略图。
                    color: scheme.primary.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 16,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          // 30 天与 TrashEntry.retention 一致；改期限要同时改
                          // 模型、这里以及设置页的说明文案。
                          s.secondaryTrashRetentionNote,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: items.isEmpty
                      ? EmptyView(
                          icon: Icons.delete_outline_rounded,
                          title: s.secondaryTrashEmptyViewTitle,
                          message: s.secondaryTrashEmptyViewMessage,
                        )
                      : MediaGridView(
                          controller: _scrollController,
                          items: items,
                          columns: repo.trashColumns,
                          // 回收站只做恢复/彻底删除，保持正方形网格方便点选，
                          // 不跟随全局瀑布流开关
                          selectionMode: _selecting,
                          selectedIds: _selection,
                          // 回收站列数由仓库限制在 maxTrashColumns（6）以内，
                          // 所以这个阈值实际不会触发；留着与其它网格同参。
                          hideBadges: repo.trashColumns > 8,
                          // 右上角标显示剩余天数，是这个页面最重要的信息。
                          cornerLabel: (item) {
                            final entry = entries.firstWhere(
                              (e) => e.item.id == item.id,
                              // 兜底：列表刚变化时也拿一项，不抛 StateError。
                              orElse: () => entries.first,
                            );
                            return s.secondaryTrashDaysLeft(entry.daysLeft);
                          },
                          // 底部 40：最后一行能滚出系统手势区，不被遮住。
                          bottomPadding: 40,
                          // 点按整格打开查看器；选择态下勾选只认右上角按钮热区。
                          onTapWithHero: (item, heroScope) => _openViewer(
                            entries.firstWhere(
                              (e) => e.item.id == item.id,
                              orElse: () => entries.first,
                            ),
                            items,
                            heroScope,
                          ),
                          onSelectionToggle: (item) => _toggle(item.id),
                          onLongPress: _onLongPress,
                          onBrushSelect: _onBrushSelect,
                          onBrushDeselect: _onBrushDeselect,
                          // 编辑态每组日期表头右端的「全选」
                          onSelectGroup: _toggleGroupSelection,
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
