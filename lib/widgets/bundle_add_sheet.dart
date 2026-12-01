// 项目束视图页的「添加图片」入口：系统相册导入 / 从图片页挑选。
//
// 系统导入交给 system_gallery_sheet，挑选弹层复用与相册内页一致的
// 时间线网格；两层都只负责选，真正的并入交给仓库 addToBundle。
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/media_item.dart';
import '../services/gallery_repository.dart';
import '../utils/media_order.dart';
import 'media_grid.dart';
import 'snack.dart';
import 'system_gallery_sheet.dart';

/// 打开「添加图片」弹层：先选来源，再进入对应的选择界面。
Future<void> showBundleAddSheet(
  BuildContext context, {
  required String bundleId,
}) async {
  final repo = context.read<GalleryRepository>();
  // 束可能在打开前刚被删掉：没有目标就不弹层
  final bundle = repo.itemById(bundleId);
  if (bundle == null || !bundle.isBundle) return;
  // 用 pop 的返回值区分来源，点空白关闭则为 null
  final picked = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final sheetStrings = AppStrings.of(sheetContext);
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                sheetStrings.bundleAddContent,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              trailing: Text(
                bundle.fileName,
                style: TextStyle(
                  fontSize: 11.5,
                  color: Theme.of(sheetContext).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(sheetStrings.albumAddFromSystem),
              onTap: () => Navigator.of(sheetContext).pop('system'),
            ),
            ListTile(
              leading: const Icon(Icons.add_photo_alternate_outlined),
              title: Text(sheetStrings.bundleAddFromPhotos),
              onTap: () => Navigator.of(sheetContext).pop('app'),
            ),
          ],
        ),
      );
    },
  );
  // 弹层期间页面可能已被返回键关掉，先确认还挂着
  if (!context.mounted || picked == null) return;
  if (picked == 'system') {
    await showSystemGallerySheet(context, targetBundleId: bundleId);
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    // 手势全部留给网格：左右划锁选择、上下滑滚动
    enableDrag: false,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) => FractionallySizedBox(
      // 0.82：顶部留一截背景，点一下即可关，也提示这是浮层
      heightFactor: 0.82,
      child: _PickFromTimelineSheet(bundleId: bundleId),
    ),
  );
}

/// 从应用里已有的图片中挑选加入项目束。
///
/// 候选只保留顶层图片：项目束不会嵌套，视频也不能进束，所以这两类直接
/// 不出现。确认后一次性并入，取消则什么都不写。
class _PickFromTimelineSheet extends StatefulWidget {
  const _PickFromTimelineSheet({required this.bundleId});

  /// 目标项目束 id
  final String bundleId;

  @override
  State<_PickFromTimelineSheet> createState() => _PickFromTimelineSheetState();
}

/// 挑选弹层的状态：只持选择集与排序方向，数据实时从仓库读。
class _PickFromTimelineSheetState extends State<_PickFromTimelineSheet> {
  /// 本次挑选的图片 id 集合
  final Set<String> _selection = <String>{};

  /// 排序方向：false = 倒序（最新在前），true = 正序。
  /// 挑选弹层暂不提供切换，固定按时间线默认的新到旧排列。
  final bool _ascending = false;

  /// 点按切换选中：先尝试移除，没移除掉才加入。
  void _toggle(String id) {
    setState(() {
      if (!_selection.remove(id)) _selection.add(id);
    });
  }

  /// 日期表头右端的「全选」：只增删这一组，不动其它日期已选的内容。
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

  /// 一次性把选中图片并入项目束，然后关闭弹层。
  ///
  /// 提示通道与 navigator 都在 await 前取好：仓库写完返回时本 State 可能
  /// 已经不在树上；提示挂在根 Overlay 上，弹层关掉后仍能显示。
  Future<void> _commit() async {
    final ids = _selection.toList(growable: false);
    if (ids.isEmpty) return;
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    final snack = GallerySnackChannel.of(context);
    final navigator = Navigator.of(context);
    final error = await repo.addToBundle(widget.bundleId, ids);
    if (error != null) {
      snack?.show(error);
      return;
    }
    snack?.show(s.bundleAddedSnack(ids.length));
    if (mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    // watch：并入后候选集会立刻变化，弹层要跟着刷新
    final repo = context.watch<GalleryRepository>();
    // 只挑顶层图片：repo.items 已过滤束内子项，这里再去掉视频和项目束。
    final candidates = repo.items
        .where((item) => item.kind == MediaKind.image)
        .toList();
    // 排序方向只影响展示，不改候选集本身
    final visible = mediaInBrowseOrder(candidates, ascending: _ascending);
    final scheme = Theme.of(context).colorScheme;

    return SafeArea(
      // 顶部已有 drag handle，不再重复留白
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            // 左右 18 与标题、网格内边距统一；下 6 让副标题贴近网格
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        s.bundleAddFromPhotos,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        candidates.isEmpty
                            ? s.bundlePickEmpty
                            : s.bundlePickSubtitle(candidates.length),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                // 全选 / 取消全选，作用范围是当前可见项
                TextButton(
                  onPressed: visible.isEmpty
                      ? null
                      : () => setState(() {
                          if (_selection.length == visible.length) {
                            _selection.clear();
                          } else {
                            _selection
                              ..clear()
                              ..addAll(visible.map((item) => item.id));
                          }
                        }),
                  child: Text(
                    _selection.length == visible.length && visible.isNotEmpty
                        ? s.albumDeselectAll
                        : s.albumSelectAll,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      s.bundlePickEmpty,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : MediaGridView(
                    items: visible,
                    // 挑选视图沿用时间线：按日期分组、最新在前
                    groupByDay: true,
                    ascending: _ascending,
                    // 用主时间线的列数，进出弹层观感一致
                    columns: repo.columns,
                    // 这个弹层天生就是选择模式，没有浏览态
                    selectionMode: true,
                    selectedIds: _selection,
                    onTap: (item) => _toggle(item.id),
                    onBrushSelect: (item) {
                      if (_selection.add(item.id)) setState(() {});
                    },
                    onBrushDeselect: (item) {
                      if (_selection.remove(item.id)) setState(() {});
                    },
                    onSelectGroup: _toggleGroupSelection,
                    // 12：下面还有一条固定底栏，不用让太多
                    bottomPadding: 12,
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    // 左边在「操作提示」和「已选计数」之间切换
                    _selection.isEmpty
                        ? s.albumPickBrushHint
                        : s.selectedCount(_selection.length),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                // 一项没选时置灰，避免空提交
                FilledButton.icon(
                  onPressed: _selection.isEmpty ? null : _commit,
                  icon: const Icon(Icons.library_add_check_rounded, size: 18),
                  label: Text(s.bundleAddToBundle),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
