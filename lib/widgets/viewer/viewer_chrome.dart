// 查看器外框：顶栏、详细信息面板，以及 Pill、错误占位。
//
// 唯一使用方是 lib/pages/viewer_page.dart：页面把 ViewerTopBar 叠在
// 全屏 PageView 之上，并负责 3 秒自动隐藏；这里只决定外观与菜单项。
//
// 设计取舍：所有组件都接收 lightChrome，而不是自己判断主题。
// 因为查看器整页背景会随「控制条是否可见」在纯黑/纯白间过渡，
// 组件必须跟页面用同一个开关，才不会出现白底上的半透明灰块。
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/media_item.dart';
import '../../utils/formatters.dart';

/// 查看器里的圆角提示标签：左边一个图标 + 一行小字，用来显示「2× 倍速
/// 播放中」「拖动到 00:12 / 01:30」这类临时状态。
class Pill extends StatelessWidget {
  const Pill({
    super.key,
    // 提示文案，调用方负责格式化（时间、倍速等）
    required this.text,
    required this.icon,
    this.lightChrome = false,
  });

  /// 显示的短文案
  final String text;

  /// 左侧图标，通常表意（快进、亮度…）
  final IconData icon;

  /// 浅色查看器里用白底黑字，深色仍是黑底白字
  final bool lightChrome;

  @override
  Widget build(BuildContext context) {
    return Container(
      // 14/7 的内边距让胶囊高度约 30dp：够放一行 12 号字，又不显得胖
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        // 0.62 半透明黑：压在任意视频画面上都能读出白字
        color: lightChrome
            ? Colors.white
            : Colors.black.withValues(alpha: 0.62),
        // 圆角等于高度的一半，得到两端完全半圆的胶囊形
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            // 16 与 12 号字视觉重量匹配，图标再大就会压过文字
            size: 16,
            color: lightChrome ? Colors.black87 : Colors.white,
          ),
          const SizedBox(width: 6),
          Text(
            text,
            style: TextStyle(
              color: lightChrome ? Colors.black87 : Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// 舞台加载失败的占位：一个图标加一行说明。
///
/// 刻意不用对话框：全屏浏览时弹窗会打断翻页；就地显示更轻，
/// 翻到下一张时它随页面一起滚走，不需要用户点「知道了」。
class StageError extends StatelessWidget {
  const StageError({
    super.key,
    required this.message,
    this.lightChrome = false,
  });

  /// 给用户看的失败原因（由各 Stage 根据解码/文件错误拼出）
  final String message;

  /// 浅色查看器下用灰字，保证在白色背景上仍有对比度
  final bool lightChrome;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.error_outline_rounded,
            // 错误提示要显眼但不能抢过画面：浅色用浅灰，深色用半透明白
            color: lightChrome ? Colors.black38 : Colors.white54,
            // 42 是「够大但不占满屏」的折中，手机上约拇指宽
            size: 42,
          ),
          const SizedBox(height: 12),
          Text(
            message,
            style: TextStyle(
              color: lightChrome ? Colors.black54 : Colors.white70,
            ),
          ),
        ],
      ),
    );
  }
}

/// 查看器顶栏：返回、标题/副标题、收藏、屏幕方向与更多菜单。
///
/// 由 [ViewerPage] 叠在 PageView 之上；`lightChrome` 决定白底黑字还是
/// 黑底白字，整块用 [AnimatedContainer] 过渡，和页面背景的 240ms 同步。
class ViewerTopBar extends StatelessWidget {
  const ViewerTopBar({
    super.key,
    // 当前页的条目：标题、收藏状态、类型都由它推导
    required this.item,
    // 形如「3 / 12」，由外层按当前页算好传入，顶栏不关心列表顺序
    required this.position,
    // 以下四个是常规操作；回收站里前三项会被换掉（见 onRestore）
    required this.onFavorite,
    required this.onExport,
    required this.onDelete,
    required this.onInfo,
    this.onRestore,
    this.onUnpack,
    this.onRemoveFromBundle,
    this.onEdit,
    this.landscape = false,
    this.onRotate,
    this.trashMode = false,
    this.lightChrome = false,
  });

  /// 浅色主题且控制条可见：白色底、黑色图标文字（深色主题保持原样）
  final bool lightChrome;

  /// 当前条目
  final MediaItem item;

  /// 当前位置文案（“第几张 / 共几张”）
  final String position;

  final VoidCallback onFavorite;
  final VoidCallback onExport;
  final VoidCallback onDelete;
  final VoidCallback onInfo;

  /// 「最近删除」里的查看器：菜单换成「恢复 / 详细信息」，不再提供收藏、导出、删除
  final VoidCallback? onRestore;

  /// 项目束：把「解开项目束」放进更多菜单（标红）
  final VoidCallback? onUnpack;

  /// 项目束：把当前正在看的那张图片移出项目束（回到「图片」页）
  final VoidCallback? onRemoveFromBundle;

  /// 编辑当前内容：图片 / 视频进入编辑页；项目束编辑当前正在看的那张图。
  /// 回收站里为 null（回收站内容不允许编辑）。
  final VoidCallback? onEdit;

  /// 屏幕方向按钮：横屏已锁定时的状态与切换回调
  final bool landscape;
  final VoidCallback? onRotate;
  final bool trashMode;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    // 只保留纯色底（浅色白 / 深色黑），不再叠深色渐变：
    // 渐变条和白色条同时存在时会互相打架
    return AnimatedContainer(
      // 240ms 与 ViewerPage 里整页背景的动画一致：两者一起变色，
      // 不会出现「顶栏先白、背景后白」的割裂感
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOut,
      // 顶部叠加状态栏高度：深色背景下内容不会钻到刘海/状态栏里
      padding: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top,
        left: 4,
        right: 4,
      ),
      // 半透明：详情栏后方（画面外的空白背景）的主题效果能透出来，
      // 压住照片时也只做轻微遮罩，不完全遮死画面。
      color: (lightChrome ? Colors.white : Colors.black).withValues(
        alpha: 0.72,
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: Icon(
              Icons.arrow_back_rounded,
              color: lightChrome ? Colors.black87 : Colors.white,
            ),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: lightChrome ? Colors.black87 : Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                  ),
                ),
                Text(
                  // 副标题按条目类型拼：项目束报张数，视频/图片只报类型，
                  // 末尾统一给文件大小，方便判断原图还是压缩图
                  '$position · ${item.isBundle
                      ? s.viewerBundleLabel(item.bundleCount)
                      : item.isVideo
                      ? s.viewerVideoType
                      : s.viewerPhotoType} · ${formatBytes(item.sizeBytes)}',
                  style: TextStyle(
                    color: lightChrome
                        ? Colors.black54
                        : Colors.white.withValues(alpha: 0.7),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          if (!trashMode)
            IconButton(
              onPressed: onFavorite,

              icon: Icon(
                item.favorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                // 收藏用偏粉的红（0xFFFF6B81）：比 Material 默认红柔和，
                // 在深色/浅色两种顶栏上都不刺眼
                color: item.favorite
                    ? const Color(0xFFFF6B81)
                    : (lightChrome ? Colors.black87 : Colors.white),
              ),
            ),
          if (onEdit != null)
            IconButton(
              onPressed: onEdit,
              icon: Icon(
                Icons.edit_outlined,
                semanticLabel: s.edit,
                color: lightChrome ? Colors.black87 : Colors.white,
              ),
            ),
          if (onRotate != null)
            IconButton(
              onPressed: onRotate,

              icon: Icon(
                landscape
                    ? Icons.screen_lock_landscape_rounded
                    : Icons.screen_rotation_alt_rounded,
                color: lightChrome ? Colors.black87 : Colors.white,
              ),
            ),
          // 更多菜单按模式分两套：回收站只有「恢复 / 详细信息」，
          // 常规模式则把「删除」放在最后——破坏性操作离手指最远
          PopupMenuButton<String>(
            tooltip: '',
            icon: Icon(
              Icons.more_vert_rounded,
              semanticLabel: s.more,
              color: lightChrome ? Colors.black87 : Colors.white,
            ),
            onSelected: (value) {
              switch (value) {
                case 'export':
                  onExport();
                case 'delete':
                  onDelete();
                case 'restore':
                  onRestore?.call();
                case 'info':
                  onInfo();
                case 'unpack':
                  onUnpack?.call();
                case 'removeFromBundle':
                  onRemoveFromBundle?.call();
              }
            },
            itemBuilder: (context) => trashMode
                ? <PopupMenuEntry<String>>[
                    PopupMenuItem(
                      value: 'restore',
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.restore_rounded),
                        title: Text(s.viewerRestoreThis),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'info',
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.info_outline_rounded),
                        title: Text(s.viewerDetails),
                      ),
                    ),
                  ]
                : <PopupMenuEntry<String>>[
                    PopupMenuItem(
                      value: 'export',
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.upload_rounded),
                        title: Text(s.viewerExportToGallery),
                      ),
                    ),
                    if (onUnpack != null)
                      PopupMenuItem(
                        value: 'unpack',
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(
                            Icons.dashboard_customize_outlined,
                          ),
                          title: Text(s.viewerUnpackMenu),
                        ),
                      ),
                    if (onRemoveFromBundle != null)
                      PopupMenuItem(
                        value: 'removeFromBundle',
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(
                            Icons.remove_circle_outline_rounded,
                          ),
                          title: Text(s.viewerRemoveFromBundleMenu),
                        ),
                      ),
                    PopupMenuItem(
                      value: 'info',
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.info_outline_rounded),
                        title: Text(s.viewerDetails),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.delete_outline_rounded),
                        title: Text(s.delete),
                      ),
                    ),
                  ],
          ),
        ],
      ),
    );
  }
}

/// 查看器「详细信息」底部弹层。
///
/// 由 [ViewerPage] 用 `showModalBottomSheet` 打开，只负责排版，
/// 不做任何读写：path、时间等都在调用方准备好后传进来。
class ViewerInfoSheet extends StatelessWidget {
  const ViewerInfoSheet({super.key, required this.item, required this.path});

  /// 要展示的条目
  final MediaItem item;

  /// 实际存储路径；项目束传入的是「这是项目束」之类的说明文字
  final String path;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    // 用记录类型 (标签, 值) 而不是 Map：要保序、允许同名标签，
    // 且 `if` 能直接写在字面量里按条件插入行
    final rows = <(String, String)>[
      (s.viewerInfoFileName, item.fileName),
      (s.viewerInfoType, item.isVideo ? s.viewerVideoType : s.viewerPhotoType),
      (s.viewerInfoSize, formatBytes(item.sizeBytes)),
      // 尺寸未知（如刚导入还没探测）时宁可不显示，也不写 0 × 0
      if (item.width > 0 && item.height > 0)
        (s.viewerInfoResolution, '${item.width} × ${item.height}'),
      if (item.isVideo) (s.viewerInfoDuration, formatDuration(item.durationMs)),
      (s.viewerInfoTakenAt, formatDateTime(item.createdAt, strings: s)),
      (s.viewerInfoAddedAt, formatDateTime(item.addedAt, strings: s)),
      if (item.originId != null) (s.viewerInfoOriginId, '${item.originId}'),
      (s.viewerInfoPath, path),
    ];
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.viewerDetails,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      // 标签列固定 88：让值那一列左对齐，多行之间不参差
                      width: 88,
                      child: Text(
                        row.$1,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        row.$2,
                        style: const TextStyle(fontSize: 13, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
