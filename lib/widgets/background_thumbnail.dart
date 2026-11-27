// 背景缩略图：在各类「背景图片」入口旁边显示当前已选的背景。
//
// 读取的是仓库为这份背景单独保存的副本（见 GalleryRepository 的
// backgrounds/ 目录），不是原图条目；所以删掉原图、切换深浅色模式，
// 缩略图与背景都不会变回白/黑底色。
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/background_setting.dart';
import '../services/gallery_repository.dart';
import 'background_image.dart';

/// 小尺寸、圆角、贴边的背景预览。
///
/// [setting] 为空时画一个壁纸占位图标，调用方通常只在已设置背景时才
/// 显示本组件；保留空态是为了背景编辑器或未来入口直接复用。
class BackgroundThumbnail extends StatelessWidget {
  const BackgroundThumbnail({super.key, required this.setting, this.size = 38});

  /// 当前背景配置；为空时只画占位图标。
  final BackgroundSetting? setting;

  /// 缩略图边长（逻辑像素）。
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final repo = context.read<GalleryRepository>();
    final file = repo.backgroundFile(setting);
    final radius = BorderRadius.circular(size * 0.28);
    final ratio = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
    // 缩略图很小，按实际显示尺寸解码即可；64~160 足够覆盖常见高分屏。
    final cacheWidth = (size * ratio).round().clamp(64, 160).toInt();
    final settingValue = setting;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        // 还没有背景（或图片解码失败）时用主题的浅色块兜底，
        // 深色模式下同样跟随色板，不会突兀地出现白块。
        color: scheme.surfaceContainerHighest,
        borderRadius: radius,
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.55),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: file == null
          ? Icon(
              Icons.wallpaper_rounded,
              size: size * 0.5,
              color: scheme.onSurfaceVariant,
            )
          : BackgroundImage(
              file: file,
              // 与页面底图 / 背景编辑页同一套取景：缩略图也能看出位置与缩放
              alignmentX: settingValue?.alignmentX ?? 0,
              alignmentY: settingValue?.alignmentY ?? 0,
              scale: settingValue?.scale ?? 1,
              cacheWidth: cacheWidth,
              errorBuilder: (context, error, stack) => Icon(
                Icons.broken_image_outlined,
                size: size * 0.5,
                color: scheme.onSurfaceVariant,
              ),
            ),
    );
  }
}
