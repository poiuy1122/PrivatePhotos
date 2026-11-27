// 图片 / 视频编辑页共用的零件：保存方式、比例预设、顶栏与确认框。
//
// 编辑页统一用黑色背景（和查看器一致），但保存方式、放弃确认仍走应用
// 主题的底部弹层 / 对话框，避免两套配色打架。
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../widgets/dialogs.dart';

/// 编辑结果的保存方式。
enum MediaEditSaveMode {
  /// 替换原文件（项目束内部图则替换束里这一张）
  overwrite,

  /// 另存为新条目，原文件保留
  copy,
}

/// 编辑页 pop 回查看器时携带的提示文案。
@immutable
class MediaEditorResult {
  const MediaEditorResult(this.message);

  /// 查看器拿到后用轻提示展示，例如「已另存为新图片」
  final String message;
}

/// 一个比例预设。
///
/// [source] 为 true 表示「跟随当前整图比例」（原图）：旋转 90° 后整图
/// 比例会变，选中的仍然是这个语义，而不是把旧比例钉死。
@immutable
class EditorAspectPreset {
  const EditorAspectPreset(
    this.label, {
    this.labelEn,
    this.ratio,
    this.source = false,
  });

  /// 中文显示名，也是没有英文名时的回退。
  final String label;

  /// 英文显示名；数字比例与中文相同，可省略。
  final String? labelEn;
  final double? ratio;
  final bool source;

  /// 换算成实际宽高比；[imageAspect] 是当前整图的像素宽高比。
  double? resolve(double imageAspect) => source ? imageAspect : ratio;
}

/// 预设顺序与标签；「自由」始终第一项。
const List<EditorAspectPreset> kEditorAspectPresets = <EditorAspectPreset>[
  EditorAspectPreset('自由', labelEn: 'Free'),
  EditorAspectPreset('1:1', ratio: 1),
  EditorAspectPreset('4:3', ratio: 4 / 3),
  EditorAspectPreset('3:2', ratio: 3 / 2),
  EditorAspectPreset('16:9', ratio: 16 / 9),
  EditorAspectPreset('9:16', ratio: 9 / 16),
  EditorAspectPreset('原图', labelEn: 'Original', source: true),
];

/// 横向滚动的比例胶囊条。
class AspectPresetBar extends StatelessWidget {
  const AspectPresetBar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
  });

  /// 当前选中的预设下标
  final int selectedIndex;

  /// 点选回调；选中项变化后才需要重建
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: kEditorAspectPresets.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final selected = index == selectedIndex;
          final preset = kEditorAspectPresets[index];
          return GestureDetector(
            onTap: () => onSelected(index),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                color: selected
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(17),
              ),
              child: Text(
                s.isZh ? preset.label : (preset.labelEn ?? preset.label),
                style: TextStyle(
                  color: selected ? Colors.black : Colors.white70,
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 编辑页顶栏：关闭、标题、完成。
///
/// 完成按钮在 [busy] 或 [onDone] 为 null 时禁用；顶部安全区由页面自己
/// 处理（页面外层已经套了 SafeArea）。
class EditorTopBar extends StatelessWidget {
  const EditorTopBar({
    super.key,
    required this.title,
    required this.onClose,
    required this.onDone,
    this.busy = false,
  });

  final String title;
  final VoidCallback onClose;
  final VoidCallback? onDone;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: IconButton(
              onPressed: busy ? null : onClose,
              icon: Icon(
                Icons.close_rounded,
                color: Colors.white,
                semanticLabel: s.cancel,
              ),
            ),
          ),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          SizedBox(
            width: 72,
            child: busy
                ? const Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white70,
                      ),
                    ),
                  )
                : TextButton(
                    onPressed: onDone,
                    child: Text(
                      s.done,
                      style: TextStyle(
                        color: onDone == null ? Colors.white38 : Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// 底部弹出「覆盖 / 另存」选择。
///
/// 返回 null 表示用户取消。覆盖的二次确认由调用方负责：选择只是表达
/// 意图，真正替换文件前还要再问一次「无法撤销」。
Future<MediaEditSaveMode?> showEditorSaveSheet(
  BuildContext context, {
  required bool isVideo,
  required bool insideBundle,
}) {
  final scheme = Theme.of(context).colorScheme;
  final s = AppStrings.of(context);
  return showModalBottomSheet<MediaEditSaveMode>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                s.editorSaveSheetTitle,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ListTile(
              leading: Icon(Icons.restore_page_outlined, color: scheme.error),
              title: Text(
                insideBundle
                    ? s.editorOverwriteBundleTitle
                    : (isVideo
                          ? s.editorOverwriteVideoTitle
                          : s.editorOverwriteImageTitle),
              ),
              subtitle: Text(
                insideBundle
                    ? s.editorOverwriteBundleSubtitle
                    : s.editorOverwriteSubtitle,
              ),
              onTap: () =>
                  Navigator.of(sheetContext).pop(MediaEditSaveMode.overwrite),
            ),
            ListTile(
              leading: const Icon(Icons.copy_all_outlined),
              title: Text(
                isVideo
                    ? s.editorSaveAsNewVideoTitle
                    : s.editorSaveAsNewImageTitle,
              ),
              subtitle: Text(
                isVideo
                    ? s.editorSaveAsNewVideoSubtitle
                    : insideBundle
                    ? s.editorSaveAsNewImageBundleSubtitle
                    : s.editorSaveAsNewImageSubtitle,
              ),
              onTap: () =>
                  Navigator.of(sheetContext).pop(MediaEditSaveMode.copy),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 覆盖前的二次确认。
Future<bool> confirmEditorOverwrite(
  BuildContext context, {
  required bool isVideo,
  required bool insideBundle,
}) {
  final s = AppStrings.of(context);
  return showConfirmDialog(
    context,
    title: s.editorOverwriteConfirmTitle,
    message: insideBundle
        ? s.editorOverwriteConfirmBundleMessage
        : (isVideo
              ? s.editorOverwriteConfirmVideoMessage
              : s.editorOverwriteConfirmImageMessage),
    cancelText: s.cancel,
    confirmText: s.editorOverwriteAction,
    destructive: true,
  );
}

/// 有未保存修改时退出前的确认。
Future<bool> confirmEditorDiscard(BuildContext context) {
  final s = AppStrings.of(context);
  return showConfirmDialog(
    context,
    title: s.editorDiscardTitle,
    message: s.editorDiscardMessage,
    cancelText: s.cancel,
    confirmText: s.editorDiscardAction,
    destructive: true,
  );
}
