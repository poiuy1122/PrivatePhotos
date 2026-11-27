// 批量操作里与「项目束」（bundle）相关的函数集合：打包、拆开、可用性判断。
//
// 被图片页 / 相册内页的选择态菜单调用；本文件不持有状态，仓库从 Provider
// 取，结果用覆盖式轻提示（snack.dart）回报。
//
// 取舍：判断逻辑（bundleIdsToUnpack）拆成同步纯函数，让调用方能在 build 里
// 直接决定「拆开」入口显不显示。
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/gallery_repository.dart';
import 'snack.dart';

/// 批量操作里和「项目束」有关的两件事：打包 / 拆开。
///
/// 打包接受图片，也接受已经存在的项目束（会把它的图片摊平并进新束）；
/// 视频会被拒绝并给出提示（用户要求「使用功能时会提示」）。
/// [itemIds] 为选中的项；[onDone] 只在打包成功后调用，供调用方刷新或退出选择。
Future<void> packSelectionIntoBundle(
  BuildContext context,
  List<String> itemIds, {
  required VoidCallback onDone,
}) async {
  final s = AppStrings.of(context);
  final repo = context.read<GalleryRepository>();
  // 取不到根 Overlay 时安静跳过提示（与旧代码 maybeOf 的取舍一致）
  final snack = GallerySnackChannel.of(context);
  if (itemIds.isEmpty) {
    // 空选择只提示，不惊动仓库
    snack?.show(s.viewerCannotPackEmpty);
    return;
  }
  // 用 Set 把项目束摊平成图片 id 并去重，提示里报「真实图片张数」。
  // 全选时 itemIds 可能上千，先建一次 id 表；同一个 id 也不再连查两次。
  final byId = repo.itemLookup();
  final total = <String>{};
  for (final id in itemIds) {
    final item = byId[id];
    if (item != null && item.isBundle) {
      total.addAll(item.bundleItemIds);
    } else {
      total.add(id);
    }
  }
  // createBundle 约定：null 表示成功，否则返回给用户看的错误文案
  final error = await repo.createBundle(itemIds);
  if (error != null) {
    snack?.show(error);
    return;
  }
  // 先让调用方收尾（刷新列表、退出选择态），再弹成功提示
  onDone();
  snack?.show(s.viewerPackedSnack(total.length));
}

/// 选中的全是项目束时返回它们的 id（用于显示「拆开」入口）。
///
/// 只要混进图片/视频就返回 null —— 拆开只对纯项目束的选择成立。
List<String>? bundleIdsToUnpack(GalleryRepository repo, Set<String> selection) {
  // 空选择不显示「拆开」入口
  if (selection.isEmpty) return null;
  // 这个判断在 build 里会被调两次，选中项可能上千；逐项 itemById 是
  // O(选中项 × 全库项)，一次建表后整体只扫一遍全库。
  final byId = repo.itemLookup();
  final ids = <String>[];
  for (final id in selection) {
    final item = byId[id];
    // 混进任何一张普通图片/视频就整体返回 null，不做部分拆开
    if (item == null || !item.isBundle) return null;
    ids.add(id);
  }
  return ids;
}

/// 依次拆开多个项目束，最后用一条提示汇报总数
Future<void> unpackBundles(BuildContext context, List<String> bundleIds) async {
  // 没有可拆的直接返回，不弹空提示
  if (bundleIds.isEmpty) return;
  // 文案在 await 之前取好：循环期间页面可能已经销毁。
  final s = AppStrings.of(context);
  final repo = context.read<GalleryRepository>();
  final snack = GallerySnackChannel.of(context);
  var images = 0;
  for (final id in bundleIds) {
    final bundle = repo.itemById(id);
    // 处理期间可能已被别的入口拆掉，跳过即可
    if (bundle == null || !bundle.isBundle) continue;
    // 拆开前累加数量，最后合成一条提示
    images += bundle.bundleCount;
    await repo.unbundle(id);
  }
  // 单个和多个分开写，数量与「个」字才对得上
  snack?.show(s.viewerUnpackedBundles(bundleIds.length, images));
}
