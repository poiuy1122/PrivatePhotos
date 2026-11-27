// 批量删除的统一流程：确认框 → 记录网格锚点 → 删除 → 恢复锚点 → 轻提示。
//
// 时间线 / 相册内 / 收藏页原来各写一份相同的 _delete()，现在都走这里，
// 保证删除前的说明文案、可恢复期限（30 天）与结果提示完全一致。
//
// 取舍：删除前后记录并恢复网格顶部锚点，避免删完后列表整体上跳；选择态
// 的清理交给调用方的 onCleared，本函数不关心各页各自的选择模型。
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/gallery_repository.dart';
import 'dialogs.dart';
import 'media_grid.dart';

/// 批量删除的统一流程。
///
/// 时间线 / 相册内 / 收藏页原先各写一份完全相同的 `_delete()`，这里收拢：
/// 1. 弹一个小的确认框（只问是否删除，不再问是否同时删系统原文件）；
/// 2. 记录网格锚点后删除（进「最近删除」，30 天可恢复）；
/// 3. 恢复滚动锚点，避免列表整体跳动；
/// 4. 轻提示结果。
///
/// 返回是否真的执行了删除；[onCleared] 由调用方负责清理选择态。
///
/// [ids] 要删的图片 id；为空时直接返回 false，不弹确认框。
/// [albumName] 相册内删除时传入，提示文案会点名相册。
/// [grid] 传入则记录并恢复滚动锚点，删完列表不会整体跳动。
/// [notify] 结果提示回调，由调用方决定用轻提示还是别的展示。
Future<bool> confirmAndDeleteSelection(
  BuildContext context, {
  required List<String> ids,
  String? albumName,
  MediaGridViewState? grid,
  required VoidCallback onCleared,
  required void Function(String message) notify,
}) async {
  // 没有选中项就别打扰用户，直接按「取消」处理
  if (ids.isEmpty) return false;
  // 文案在 await 之前取好：回来时页面可能已经销毁。
  final s = AppStrings.of(context);
  // 仓库只取一次，后面删除要用
  final repo = context.read<GalleryRepository>();
  // 相册内删除点名相册；时间线删除只提「最近删除」
  final message = albumName == null
      // 30 天是「最近删除」的保留期，写进文案让用户敢下手
      ? s.viewerDeleteMessage
      : s.viewerDeleteAlbumMessage(albumName);
  final confirmed = await showConfirmDialog(
    context,
    // 标题带上数量，用户能再确认一次选择规模
    title: s.viewerDeleteCount(ids.length),
    message: message,
    confirmText: s.delete,
    // 确认按钮用错误色：这一步不可逆，视觉上要提醒
    destructive: true,
  );
  // 用户取消，或 await 期间页面已经销毁
  if (!confirmed || !context.mounted) return false;

  // 先记下网格顶部的可见项，删完再滚回原处
  final anchor = grid?.topAnchor();
  // removed 是真正从系统相册移除的数量，可能小于 ids.length
  final removed = await repo.deleteItems(ids);
  // 删除是异步的，期间页面可能已经 pop
  if (!context.mounted) return false;

  // 先清选择态：后面的提示与锚点恢复都不该再依赖它
  onCleared();
  // 锚点可能已失效（原位置被删空），restoreAnchor 内部会兜底
  if (anchor != null) grid?.restoreAnchor(anchor.$1, anchor.$2);
  notify(
    // 有项目同步移出了系统相册：把实际移除数报出来
    removed > 0
        ? s.viewerDeletedWithSystem(ids.length, removed)
        // 系统相册侧没动：重点强调 30 天内还能找回
        : s.viewerDeletedRecoverable(ids.length),
  );
  // 走到这里说明删除已执行，只是系统相册侧移除数可能为 0
  return true;
}
