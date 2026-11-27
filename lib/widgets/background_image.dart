// 背景图渲染：cover 铺满 + 归一化位置 + 1~3 倍放大。
//
// 位置：lib/widgets/，被页面底图（PageBackdrop）、背景缩略图与背景编辑页
// 共用。三处必须用同一套坐标，否则设置时看到的构图和返回页面后不一致。
//
// 放大实现：把图片铺到「视口 × 放大倍数」的虚拟画布上，再用 OverflowBox
// 按 alignment 对齐、用 ClipRect 裁回视口。这样放大的是真实像素裁切而不是
// 把已经裁好的画面再拉伸，放到 3 倍仍然清晰；放大倍数为 1 时与原来的
// BoxFit.cover 完全一致。
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../models/background_setting.dart';

/// 一张背景图：铺满给定区域，并按 [alignmentX] / [alignmentY] / [scale] 取景。
class BackgroundImage extends StatelessWidget {
  const BackgroundImage({
    super.key,
    required this.file,
    this.alignmentX = 0,
    this.alignmentY = 0,
    this.scale = 1,
    this.cacheWidth,
    this.filterQuality = FilterQuality.medium,
    this.gaplessPlayback = true,
    this.errorBuilder,
  });

  /// 要显示的图片文件（通常是 backgrounds/ 下的独立副本）。
  final File file;

  /// 横向取景位置 -1~1；与 [BackgroundSetting.alignmentX] 同义。
  final double alignmentX;

  /// 纵向取景位置 -1~1；与 [BackgroundSetting.alignmentY] 同义。
  final double alignmentY;

  /// 放大倍数 1~3；会 clamp 到 [BackgroundSetting] 允许的范围。
  final double scale;

  /// 1 倍时的解码宽度（物理像素）；内部会按放大倍数提高解码分辨率。
  ///
  /// 放大后可视区域变窄、细节变多，按放大倍数提高解码宽度才不会糊；
  /// 上限 3600 防止 3 倍壁纸把原图整幅留在内存里。倍数按 0.5 档向上取整，
  /// 捏合过程中解码宽度最多只跳 4 次，不会每个手指移动都重新解码。
  final int? cacheWidth;

  /// 缩放采样质量；背景是大面积缩放，low 在斜线上会有明显锯齿。
  final FilterQuality filterQuality;

  /// 换图 / 重建时保留上一帧，避免闪一下底色。
  final bool gaplessPlayback;

  /// 解码失败时的占位；默认返回空盒子，让主题底色透出来。
  final ImageErrorWidgetBuilder? errorBuilder;

  @override
  Widget build(BuildContext context) {
    final alignment = Alignment(alignmentX, alignmentY);
    final zoom = scale.clamp(
      BackgroundSetting.minScale,
      BackgroundSetting.maxScale,
    );

    Widget buildImage(int? width) => Image.file(
      file,
      fit: BoxFit.cover,
      alignment: alignment,
      cacheWidth: width,
      filterQuality: filterQuality,
      gaplessPlayback: gaplessPlayback,
      errorBuilder:
          errorBuilder ??
          (context, error, stackTrace) => const SizedBox.shrink(),
    );

    // 按 0.5 档向上取整再解码：捏合时缓存宽度最多从 1×跳到 1.5×、2×……
    // 而不是每个手势帧都生成新的 ResizeImage（那会反复解码同一张图）。
    final decodeZoom = zoom <= 1 ? 1.0 : (zoom * 2).ceilToDouble() / 2;
    final decodeWidth = cacheWidth == null
        ? null
        : (cacheWidth! * decodeZoom).round().clamp(64, 3600);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final hasSize =
            width.isFinite && height.isFinite && width > 0 && height > 0;
        // 1 倍时直接走原来的 cover：不建额外的裁剪 / 溢出层。
        if (!hasSize || zoom == 1) {
          return buildImage(decodeWidth);
        }
        final zoomedWidth = width * zoom;
        final zoomedHeight = height * zoom;
        return ClipRect(
          child: OverflowBox(
            // OverflowBox 把比视口大的画布按归一化位置对齐：
            // alignment 为 -1 时画布左上角贴视口左上角，1 时右下角对齐。
            alignment: alignment,
            minWidth: zoomedWidth,
            maxWidth: zoomedWidth,
            minHeight: zoomedHeight,
            maxHeight: zoomedHeight,
            // 画布内部继续用同一个 alignment 做 cover 取景；两层叠加后，
            // 视口看到的裁切位置正好等于「放大后的 cover + 归一化位置」。
            child: buildImage(decodeWidth),
          ),
        );
      },
    );
  }
}
