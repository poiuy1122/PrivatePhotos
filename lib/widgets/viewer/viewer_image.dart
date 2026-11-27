// 查看器里的本地图片：先铺网格已经解码好的小图，再淡入按屏幕解码的大图。
//
// 为什么需要两层：查看器要按屏幕宽度重新解码（大图最高 3200px），第一次
// 打开某张图时解码要几十到几百毫秒，期间画面是全黑的，看起来像「点开很慢」。
// 网格缩略图只解码 480px，通常已经在 Flutter 的 ImageCache 里，把它垫在
// 下面可以第一帧就有画面；大图解码完成后淡入覆盖，视觉上接近秒开。
// 位置：lib/widgets/viewer/，由 photo_stage 与 bundle_stage 共用。
import 'dart:io';

import 'package:material_ui/material_ui.dart';

/// 带即时预览的本地图片。
///
/// 两层图片都放在 [Stack] 里撑满约束：小图用 `BoxFit` 先画出糊一点的
/// 整体构图，大图在首帧到达前 opacity 为 0，到达后 180ms 淡入，不会闪白。
class ViewerImage extends StatelessWidget {
  const ViewerImage({
    super.key,
    required this.file,
    required this.width,
    this.fit = BoxFit.contain,
    this.errorBuilder,
  });

  /// 要显示的本地文件
  final File file;

  /// 大图的解码宽度（物理像素）。小图固定 [previewWidth]。
  final int width;

  /// 填充方式：普通查看器用 contain，项目束竖向流用 fill（高度已按比例算好）
  final BoxFit fit;

  /// 大图解码失败时的占位；小图失败会静默跳过，避免两个错误提示叠在一起
  final ImageErrorWidgetBuilder? errorBuilder;

  /// 与 media_thumbnail 的网格解码宽度一致，才能命中同一份 ImageCache。
  ///
  /// 这是「首帧就有画面」的关键：只要这张图在网格里出现过，480px 版本
  /// 就已经解码好，查看器不必再等一次完整解码。
  static const int previewWidth = 480;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // 预览层：命中缓存时同步出图；未命中时也只是 480px 的小解码，
        // 比大图快一个数量级。失败不提示，让下面的主图报错。
        Image.file(
          file,
          cacheWidth: previewWidth,
          fit: fit,
          gaplessPlayback: true,
          filterQuality: FilterQuality.low,
          errorBuilder: (context, error, stack) => const SizedBox.shrink(),
        ),
        // 主图：首帧到达后用 180ms 淡入。wasSynchronouslyLoaded 说明缓存
        // 已经命中，直接显示，避免二次打开时反而闪一下。
        Image.file(
          file,
          cacheWidth: width,
          fit: fit,
          gaplessPlayback: true,
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            if (wasSynchronouslyLoaded) return child;
            return AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              child: child,
            );
          },
          errorBuilder: errorBuilder,
        ),
      ],
    );
  }
}
