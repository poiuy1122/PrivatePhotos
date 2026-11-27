// AI 结果页共用的编辑态：显式开关 + 选中集合，以及批量动作菜单。
//
// 语义搜图（以文搜图 / 视频·音频）、找相似与智能整理共用这套选择模型，
// 语义与相册内页保持一致：
// * 显式编辑态：一项都没选也停留在选择界面，只有 X / 返回键 / 动作完成才退出；
// * 长按、右上角勾选按钮、滑动刷选都能进入编辑态；
// * 列数 > maxEditColumns 时长按与刷选不生效，点编辑图标会先把列数降到上限；
// * 动作顺序固定为「归入相册、收藏、打包、拆开（按条件显示）、导出、删除」。
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_strings.dart';
import '../../l10n/strings_ai.dart';
import '../../l10n/strings_common.dart';
import '../../models/media_item.dart';
import '../../services/gallery_repository.dart';
import '../bulk_actions.dart';
import '../delete_selection.dart';
import '../dialogs.dart';
import '../media_grid.dart';
import '../selection_app_bar.dart';
import '../snack.dart';

/// AI 结果页的选择状态。
///
/// 页面自己持有实例，并在每次改动后 `setState`；这里只负责状态与触觉反馈，
/// 不依赖界面，两个结果页的选中 / 刷选语义才不会各写一份。
class AiSelection {
  final Set<String> _ids = <String>{};

  /// 显式编辑态：即使选中集为空也保持选择界面。
  bool _mode = false;

  /// 当前选中的媒体 id；直接暴露给网格逐格 `contains`。
  Set<String> get ids => _ids;

  int get count => _ids.length;

  /// 选择界面是否开启：显式编辑态或选中集非空。
  bool get selecting => _mode || _ids.isNotEmpty;

  bool contains(String id) => _ids.contains(id);

  /// 当前列数是否允许长按 / 刷选进入编辑态（与其它网格页同一阈值）。
  bool canEdit(GalleryRepository repo) =>
      repo.columns <= GalleryRepository.maxEditColumns;

  /// 点标题栏编辑图标：进入显式编辑态，列数过高时先降到上限。
  void enter(GalleryRepository repo) {
    if (repo.columns > GalleryRepository.maxEditColumns) {
      repo.setColumns(GalleryRepository.maxEditColumns);
    }
    _mode = true;
  }

  /// 退出选择态：清空集合并把显式开关一起关掉。
  void clear() {
    if (_ids.isEmpty && !_mode) return;
    _ids.clear();
    _mode = false;
  }

  /// 点右上角勾选按钮：切换选中；第一次点选顺带进入编辑态。
  void toggle(MediaItem item) {
    HapticFeedback.selectionClick();
    _mode = true;
    if (!_ids.remove(item.id)) _ids.add(item.id);
  }

  /// 长按：进入编辑态并选中该项（和相册内页一致）。
  void longPress(GalleryRepository repo, MediaItem item) {
    if (!canEdit(repo)) return;
    HapticFeedback.mediumImpact();
    _mode = true;
    _ids.add(item.id);
  }

  /// 滑动批量选择：只加不减。
  void brushSelect(GalleryRepository repo, MediaItem item) {
    if (!canEdit(repo) || _ids.contains(item.id)) return;
    HapticFeedback.selectionClick();
    _mode = true;
    _ids.add(item.id);
  }

  /// 起点已选中时，滑动经过的项被取消选择（只减不加）。
  void brushDeselect(GalleryRepository repo, MediaItem item) {
    if (!canEdit(repo) || !_ids.contains(item.id)) return;
    HapticFeedback.selectionClick();
    _ids.remove(item.id);
  }

  /// 全选 / 全不选：参数是当前可见项。
  void selectAll(Iterable<String> visibleIds) {
    final all = visibleIds.toSet();
    if (all.isEmpty) return;
    if (_ids.length == all.length) {
      _ids.clear();
    } else {
      _ids
        ..clear()
        ..addAll(all);
    }
  }

  /// 日期表头右端的「全选」：只增删这一组。
  void toggleGroup(Iterable<MediaItem> items) {
    final group = <String>[for (final item in items) item.id];
    if (group.isEmpty) return;
    HapticFeedback.selectionClick();
    if (group.every(_ids.contains)) {
      _ids.removeAll(group);
    } else {
      _ids.addAll(group);
    }
  }

  /// 反选：可见项里已选的去掉、未选的加上。
  void invert(Iterable<String> visibleIds) {
    for (final id in visibleIds) {
      if (!_ids.add(id)) _ids.remove(id);
    }
  }

  /// 只保留仍可见的选中项：筛选范围变化后调用，避免批量动作作用到
  /// 屏幕上已经看不见的内容。
  void retainVisible(Iterable<String> visibleIds) {
    _ids.retainAll(visibleIds.toSet());
  }
}

/// 编辑态「⋮」菜单的动作；顺序与其它 AI 结果页完全一致。
List<SelectionAction> aiSelectionActions(
  GalleryRepository repo,
  Set<String> selection,
  AppStrings strings,
) {
  return <SelectionAction>[
    SelectionAction(
      value: 'album',
      icon: Icons.album_outlined,
      label: strings.aiFileToAlbum,
    ),
    SelectionAction(
      value: 'favorite',
      icon: Icons.favorite_border_rounded,
      label: strings.aiToggleFavorite,
    ),
    SelectionAction(
      value: 'bundle',
      icon: Icons.auto_stories_rounded,
      label: strings.aiPackIntoBundle,
    ),
    // 选中项全是可拆的项目束时才显示
    if (bundleIdsToUnpack(repo, selection) != null)
      SelectionAction(
        value: 'unbundle',
        icon: Icons.dashboard_customize_outlined,
        label: strings.aiUnpackBundle,
      ),
    SelectionAction(
      value: 'export',
      icon: Icons.upload_rounded,
      label: strings.aiExportToGallery,
    ),
    SelectionAction(
      value: 'delete',
      icon: Icons.delete_outline_rounded,
      label: strings.delete,
      destructive: true,
    ),
  ];
}

/// 执行 AI 编辑态的一项批量动作。
///
/// [selection] 是当前选中集；[grid] 用于删除后恢复滚动锚点；
/// [onMutated] 在仓库数据变化后调用（页面据此刷新）；[onCleared] 在动作
/// 完成后清理选择态。用户在弹层 / 确认框里取消时不清空选择，方便继续调整。
/// [suggestedAlbumPrefix] 是「归入相册」里新建相册的默认名前缀。
Future<void> handleAiSelectionAction(
  BuildContext context,
  String value, {
  required Set<String> selection,
  required MediaGridViewState? grid,
  required VoidCallback onCleared,
  VoidCallback? onMutated,
  required String suggestedAlbumPrefix,
}) async {
  final ids = selection.toList(growable: false);
  if (ids.isEmpty) return;
  final repo = context.read<GalleryRepository>();
  final s = AppStrings.of(context);
  switch (value) {
    case 'album':
      await _fileToAlbums(
        context,
        repo,
        ids,
        strings: s,
        suggestedAlbumPrefix: suggestedAlbumPrefix,
        onMutated: onMutated,
        onCleared: onCleared,
      );
    case 'favorite':
      await _toggleFavorite(
        context,
        repo,
        ids,
        strings: s,
        onCleared: onCleared,
      );
      if (context.mounted) onMutated?.call();
    case 'bundle':
      await packSelectionIntoBundle(
        context,
        ids,
        onDone: () {
          if (!context.mounted) return;
          onMutated?.call();
          onCleared();
        },
      );
    case 'unbundle':
      final bundleIds = bundleIdsToUnpack(repo, selection);
      if (bundleIds == null) return;
      await unpackBundles(context, bundleIds);
      if (!context.mounted) return;
      onMutated?.call();
      onCleared();
    case 'export':
      await _export(context, repo, ids, strings: s, onCleared: onCleared);
      if (context.mounted) onMutated?.call();
    case 'delete':
      final deleted = await confirmAndDeleteSelection(
        context,
        ids: ids,
        grid: grid,
        onCleared: onCleared,
        notify: (message) {
          if (context.mounted) showGallerySnack(context, message);
        },
      );
      if (deleted) onMutated?.call();
  }
}

/// 把选中项归入相册：先选相册（可多选、可现场新建），再按弹层里选的
/// 写入方式结算。交集（默认）用勾选集替换归属，一个都不勾就移出全部
/// 相册；并集只追加勾选的相册，原有归属全部保留。
Future<void> _fileToAlbums(
  BuildContext context,
  GalleryRepository repo,
  List<String> ids, {
  required AppStrings strings,
  required String suggestedAlbumPrefix,
  required VoidCallback onCleared,
  VoidCallback? onMutated,
}) async {
  final now = DateTime.now();
  final pick = await showAlbumMultiPickerSheet(
    context,
    title: strings.aiFileToAlbum,
    initialSelectedIds: repo.commonAlbumIds(ids),
    // 并集集合只用于蓝色提示和并集方式下的候选，不会自动勾选
    unionSelectedIds: repo.unionAlbumIds(ids),
    // 和旧版自动命名保持同一套建议名，用户直接确认即可
    suggestedNewAlbumName: strings.aiAlbumDefaultName(
      suggestedAlbumPrefix,
      now,
    ),
  );
  if (!context.mounted || pick.cancelled) return;
  if (pick.addOnly) {
    await repo.addToAlbums(ids, pick.albumIds);
  } else {
    await repo.setItemAlbums(ids, pick.albumIds);
  }
  if (!context.mounted) return;
  onMutated?.call();
  onCleared();
  showGallerySnack(
    context,
    pick.addOnly
        ? strings.aiFiledAppendMessage(ids.length, pick.albumIds.length)
        : pick.albumIds.isEmpty
        ? strings.aiRemovedFromAllAlbums
        : strings.aiFiledMessage(ids.length, pick.albumIds.length),
  );
}

/// 收藏 / 取消收藏选中项。
Future<void> _toggleFavorite(
  BuildContext context,
  GalleryRepository repo,
  List<String> ids, {
  required AppStrings strings,
  required VoidCallback onCleared,
}) async {
  final count = ids.length;
  await repo.toggleFavorite(ids);
  if (!context.mounted) return;
  onCleared();
  showGallerySnack(context, strings.aiFavoriteUpdated(count));
}

/// 导出选中项到系统相册。
Future<void> _export(
  BuildContext context,
  GalleryRepository repo,
  List<String> ids, {
  required AppStrings strings,
  required VoidCallback onCleared,
}) async {
  final count = await repo.exportToGallery(ids);
  if (!context.mounted) return;
  onCleared();
  showGallerySnack(
    context,
    count > 0 ? strings.aiExportedToGallery(count) : strings.aiExportFailed,
  );
}
