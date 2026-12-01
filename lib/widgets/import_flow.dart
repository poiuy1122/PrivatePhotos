// 系统相册 → 应用内导入的完整流程：选项弹层 → 进度对话框 → 结果提示。
//
// 由系统相册页（pages/system_gallery_page.dart）等调用 startImportFlow；
// 真正的落盘与进度回调交给 GalleryRepository.importSystemAssets。
//
// 取舍：进度用 ValueNotifier + ValueListenableBuilder 驱动，避免每写入一项
// 就重建整个对话框；进度框禁止返回键关闭，防止导入中途被中断。
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_system_gallery.dart';
import '../models/media_item.dart';
import '../models/system_asset.dart';
import '../services/gallery_repository.dart';
import 'dialogs.dart';
import 'snack.dart';

/// 导入选项（目标相册 + 是否同时从系统相册删除）
class _ImportRequest {
  const _ImportRequest({
    this.albumIds = const <String>{},
    this.deleteFromSystem = false,
  });

  /// 目标相册 id 集合；空集表示不放进任何相册，只留在图片时间线（未分类）
  final Set<String> albumIds;

  /// 导入成功后是否请系统把原文件也从系统相册删掉
  final bool deleteFromSystem;
}

/// 弹出导入选项弹层；用户取消时返回 null。
Future<_ImportRequest?> _showImportOptionsSheet(
  BuildContext context, {

  /// 这次要导入多少项，用于标题与按钮文案
  required int count,

  /// 预选相册（从某个相册页发起导入时直接填好）
  String? presetAlbumId,
}) {
  return showModalBottomSheet<_ImportRequest>(
    context: context,
    // 内容高度随文案/开关变化，让弹层自己撑开而不是固定半屏
    isScrollControlled: true,
    builder: (_) =>
        _ImportOptionsSheet(count: count, initialAlbumId: presetAlbumId),
  );
}

/// 导入选项弹层本体：挑目标相册、决定是否顺手删掉系统原文件。
class _ImportOptionsSheet extends StatefulWidget {
  const _ImportOptionsSheet({required this.count, this.initialAlbumId});

  /// 待导入项数，只用于展示
  final int count;

  /// 预选相册 id
  final String? initialAlbumId;

  @override
  State<_ImportOptionsSheet> createState() => _ImportOptionsSheetState();
}

/// 弹层状态：暂存用户选的相册与「导入后删除」开关。
class _ImportOptionsSheetState extends State<_ImportOptionsSheet> {
  /// 当前勾选的目标相册；空集表示「不放入相册」（导入后归入未分类）
  Set<String> _albumIds = <String>{};

  /// 「导入后从系统相册删除」开关，默认关：删除不可逆，不替用户预选
  bool _deleteAfter = false;

  @override
  void initState() {
    super.initState();
    // 预选值只在首帧拷一次，之后完全由用户点击驱动，不回写 widget
    final preset = widget.initialAlbumId;
    if (preset != null) _albumIds = <String>{preset};
  }

  /// 打开相册多选器；用户取消时保持原值不变。
  Future<void> _pickAlbum() async {
    // 文案在 await 之前取好：弹层返回后本 State 可能已销毁
    final s = AppStrings.of(context);
    final pick = await showAlbumMultiPickerSheet(
      context,
      title: s.systemImportToAlbum,
      initialSelectedIds: _albumIds,
    );
    // 弹层关闭后本 State 可能已销毁，先判 mounted 再 setState
    if (!mounted || pick.cancelled) return;
    setState(() => _albumIds = pick.albumIds);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    // watch 而不是 read：相册被改名或删除时，这里显示的相册名要跟着变
    final repo = context.watch<GalleryRepository>();
    final scheme = Theme.of(context).colorScheme;
    // 只显示仍然存在的相册；已删除的悬空 id 不参与文案
    final selectedAlbums = _albumIds
        .map(repo.albumById)
        .whereType<Album>()
        .toList(growable: false);
    final albumLabel = selectedAlbums.isEmpty
        ? s.systemNoAlbumSelected
        : s.systemAlbumNameList(<String>[
            for (final album in selectedAlbums) album.name,
          ]);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.systemImportCount(widget.count),
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            // 明确说明是「复制」不是「移动」：用户才敢在后面勾选删除原件
            Text(
              s.systemImportDescription,
              style: TextStyle(color: scheme.onSurfaceVariant, height: 1.5),
            ),
            const SizedBox(height: 16),
            Material(
              // 0.4 的底色很淡，只作为「这里可以点」的暗示，不抢标题
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: _pickAlbum,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.folder_copy_outlined,
                        size: 22,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.systemTargetAlbum,
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              albumLabel,
                              // 多选后名字可能很长：最多两行，超出省略
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              // adaptive：iOS 上跟随系统开关样式，Android 用 Material 样式
              value: _deleteAfter,
              // 真正的删除由系统弹确认框执行，这里只记录用户意图
              onChanged: (value) => setState(() => _deleteAfter = value),
              title: Text(
                s.systemDeleteFromSystemTitle,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                s.systemDeleteFromSystemSubtitle,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              // 去掉默认的 16 内边距，与上面卡片的左边界对齐
              contentPadding: EdgeInsets.zero,
            ),
            const SizedBox(height: 12),
            SizedBox(
              // 通栏主按钮：整行可点，减少点空
              width: double.infinity,
              child: FilledButton.icon(
                icon: const Icon(Icons.download_rounded, size: 20),
                label: Text(s.systemImportCount(widget.count)),
                // 只把选项 pop 回调用方，真正的落盘在 _runImport 里做
                onPressed: () => Navigator.of(context).pop(
                  _ImportRequest(
                    albumIds: _albumIds,
                    deleteFromSystem: _deleteAfter,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 带进度地导入并返回结果；没有待导入项时直接返回 null。
///
/// 导入期间进度框不可关闭，进度值只写进 ValueNotifier，不重建对话框。
Future<ImportOutcome?> _runImport(
  BuildContext context,
  List<SystemAsset> assets,
  _ImportRequest request, {
  String? bundleId,
}) async {
  final repo = context.read<GalleryRepository>();
  if (assets.isEmpty) return null;
  // 用 rootNavigator：导入常从底部弹层里发起，进度框要盖在所有层之上
  final navigator = Navigator.of(context, rootNavigator: true);
  // 只建一次进度对象，仓库通过 onProgress 往里写值
  final progress = ValueNotifier<ImportProgress>(
    ImportProgress(done: 0, total: assets.length),
  );
  showDialog<void>(
    context: context,
    // 不允许点遮罩关掉：框突然消失会让人以为导入失败了
    barrierDismissible: false,
    builder: (_) =>
        _ImportProgressDialog(progress: progress, total: assets.length),
  );
  final outcome = await repo.importSystemAssets(
    assets,
    albumIds: request.albumIds,
    deleteFromSystem: request.deleteFromSystem,
    bundleId: bundleId,
    onProgress: (value) => progress.value = value,
  );
  // canPop 兜底：极端情况下页面已销毁，别把别的路由弹掉
  if (navigator.canPop()) navigator.pop();
  // 先关框再销毁 notifier，避免已释放的对象还被 builder 读到
  progress.dispose();
  return outcome;
}

/// 完整导入流程：选项 → 进度 → 结果提示
///
/// [targetBundleId] 不为空表示「导入并加入这个项目束」：目标已经由入口
/// 确定，跳过选相册的选项弹层，直接显示进度；导入完成后由仓库把图片并入
/// 项目束。视频仍会作为普通资源导入到时间线。
Future<ImportOutcome?> startImportFlow(
  BuildContext context,
  List<SystemAsset> assets, {
  String? presetAlbumId,
  String? targetBundleId,
}) async {
  if (assets.isEmpty) return null;
  // 文案在 await 之前取好：流程结束后页面可能已关闭
  final s = AppStrings.of(context);
  final request = targetBundleId != null
      ? const _ImportRequest()
      : await _showImportOptionsSheet(
          context,
          count: assets.length,
          presetAlbumId: presetAlbumId,
        );
  // 用户取消（或下滑关掉弹层）：整条流程结束，不额外提示
  if (request == null || !context.mounted) return null;
  final outcome = await _runImport(
    context,
    assets,
    request,
    bundleId: targetBundleId,
  );
  if (outcome == null || !context.mounted) return outcome;

  // 勾了删除却一项都没删掉：多半是用户在系统确认框里取消了。以前这
  // 是第二条 SnackBar，会排队等摘要播完；覆盖式提示不排队，两段文案
  // 在这里合并成一条，摘要和说明都不会丢。
  final note =
      request.deleteFromSystem &&
          outcome.removedFromSystem == 0 &&
          outcome.imported > 0
      ? s.systemDeleteNotRemovedNote
      : '';
  // 3 秒够读完摘要，又不会长时间挡住底部导航
  showGallerySnack(
    context,
    '${outcome.summary}$note',
    duration: const Duration(seconds: 3),
  );
  return outcome;
}

/// 导入进度对话框：进度条 + 「已完成 / 总数」+ 当前文件名。
class _ImportProgressDialog extends StatelessWidget {
  const _ImportProgressDialog({required this.progress, required this.total});

  /// 由 _runImport 写入的进度；这里只订阅，不持有
  final ValueNotifier<ImportProgress> progress;

  /// 本次导入的总项数（进度条读的是 value.total，这里保留一份原始值）
  final int total;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      // 挡住返回键与返回手势：免得用户以为导入被取消了，实际还在跑
      canPop: false,
      child: AlertDialog(
        title: Text(s.systemImportingTitle),
        content: ValueListenableBuilder<ImportProgress>(
          valueListenable: progress,
          builder: (context, value, _) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    // total 为 0 时传 null 变成不确定进度条，也避免除以零
                    value: value.total == 0 ? null : value.ratio,
                    // 8px 比默认 4px 更醒目，配 8 的圆角正好是胶囊
                    minHeight: 8,
                    // 12% 的底色：在对话框白底上能看出槽位又不刺眼
                    backgroundColor: scheme.primary.withValues(alpha: 0.12),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  '${value.done} / ${value.total}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  // 第一个文件名还没拿到时显示「准备中」，避免这行忽有忽无
                  value.currentName.isEmpty
                      ? s.systemPreparing
                      : s.systemProcessingFile(value.currentName),
                  // 文件名可能很长：单行省略，不让对话框被撑宽
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
