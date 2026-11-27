// 项目束的 Hero 飞行卡：封面 + 会落到竖向流里的副图。
//
// Hero 本身只负责一个矩形（封面从格子飞到页面顶部）。这层在封面下面
// 接着画副图，让它们被封面一起托起、再从封面下缘依次滑到各自的真实
// 位置：落位那一帧与 bundle_stage 的竖向流完全重合，Hero 移除后不会
// 出现「第二张图突然冒出来」的跳变。
//
// 只画落位后屏幕上还能露出来的副图（由 bundleFlightFollowerRects 筛选），
// 飞行时多解码几张屏外图片只会拖慢首帧，看不到任何区别。
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'viewer_image.dart';

/// 飞行卡里的一张副图：文件 + 落位后的高度（逻辑像素）。
class BundleFlightFollower {
  const BundleFlightFollower({required this.file, required this.height});

  /// 副图的本地文件；与查看器共用同一份 ImageCache。
  final File file;

  /// 竖向流里这张图的高度；飞行卡按封面当前宽度等比缩放它。
  final double height;
}

/// 项目束飞行卡。
///
/// 封面铺满 Hero 当前矩形（与旧飞行卡一致），副图按 bundle_stage 的竖向
/// 顺序排在下面。飞行前段副图完全藏在封面后，后段滑出并停在落位位置上。
class BundleFlightShuttle extends StatelessWidget {
  const BundleFlightShuttle({
    super.key,
    required this.cover,
    required this.followers,
    required this.screenWidth,
    required this.decodeWidth,
    required this.animation,
    this.coverErrorBuilder,
  });

  /// 封面文件。
  final File cover;

  /// 副图，顺序与 bundle_stage 的竖向流一致（封面之后的第一张在最前）。
  final List<BundleFlightFollower> followers;

  /// 落位后竖向流的宽度（屏幕逻辑宽度）。
  final double screenWidth;

  /// 大图解码宽度；与 bundle_stage 一致才能命中同一份 ImageCache。
  final int decodeWidth;

  /// Hero 的飞行动画：push 时 0→1，pop 时 1→0。
  final Animation<double> animation;

  /// 封面加载失败时的兜底（通常是项目束缩略图）。
  final ImageErrorWidgetBuilder? coverErrorBuilder;

  /// 副图开始滑出的进度。
  ///
  /// 前 12% 留给封面先起飞；副图在剩余区间里按 easeOutCubic 滑出，末段
  /// 变慢，落位前刚好停稳，不会和 Hero 的落位同时急刹。
  static const double _followStart = 0.12;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        // animation.value 在两个方向都等于「离格子有多远」：push 时矩形
        // 补间从格子到查看器、动画 0→1；pop 时补间反过来从查看器到格子、
        // 动画 1→0，两者同步，所以直接拿 value 当进度，返回即推入的镜像。
        final spread = Curves.easeOutCubic.transform(
          ((animation.value - _followStart) / (1 - _followStart)).clamp(
            0.0,
            1.0,
          ),
        );
        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final height = constraints.maxHeight;
            // Hero 的宽度从格子长到整屏；副图跟着这个比例缩放，
            // 落位时 scale == 1，矩形与竖向流逐像素一致。
            final scale = screenWidth > 0 ? width / screenWidth : 1.0;
            final localHeights = <double>[
              for (final follower in followers) follower.height * scale,
            ];
            // 竖向流里每张副图的最终顶部；与 bundle_stage 的累加方式相同。
            final finalTops = <double>[];
            var cursor = height;
            for (final localHeight in localHeights) {
              finalTops.add(cursor);
              cursor += localHeight;
            }
            final placed = <Widget>[];
            // 从后往前画：飞行中相邻副图会有短暂重叠，前一张盖住后一张，
            // 看起来像一叠卡片依次抽出，而不是互相穿透。
            for (var i = followers.length - 1; i >= 0; i--) {
              final localHeight = localHeights[i];
              // 起点：整张压进封面的矩形里（底边贴着封面下缘），这样即使
              // 副图比封面高，也不会从封面上缘探出来。滑出过程中高度再长到
              // 真实值；落位时正好完整显示。
              final startHeight = math.min(localHeight, height);
              final shownHeight =
                  startHeight + (localHeight - startHeight) * spread;
              final stackTop = height - startHeight;
              final top = stackTop + (finalTops[i] - stackTop) * spread;
              placed.add(
                Positioned(
                  key: ValueKey<String>('bundle-flight-follower-$i'),
                  left: 0,
                  top: top,
                  width: width,
                  height: shownHeight,
                  child: ViewerImage(
                    file: followers[i].file,
                    width: decodeWidth,
                    // 起始阶段高度被压缩，用 cover 裁切而不是拉伸变形；
                    // 落位时矩形比例与图片一致，与竖向流的显示完全相同。
                    fit: BoxFit.cover,
                  ),
                ),
              );
            }
            return Stack(
              // Hero 的矩形只包住封面；副图按设计要画到矩形外面。
              clipBehavior: Clip.none,
              children: [
                ...placed,
                Positioned.fill(
                  child: ViewerImage(
                    file: cover,
                    width: decodeWidth,
                    // 飞行中封面矩形比例还没到最终值，先按 cover 裁切，
                    // 与旧飞行卡的视觉一致。
                    fit: BoxFit.cover,
                    errorBuilder: coverErrorBuilder,
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
