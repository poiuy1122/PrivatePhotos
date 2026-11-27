// 液体玻璃面板：普通面板是半透明配色 + 描线，底部导航保留完整液态玻璃。
//
// 位置：lib/widgets/，被设置页卡片、统计页卡片与底部导航复用；各页
// 标题栏在玻璃主题下保持全透明（与普通主题一致），不再使用玻璃底。
// 设计取舍：
//   1. 普通面板只有「半透明主题色 + 渐变描线」：不模糊、不折射，也不画
//      流光。完整液态玻璃只留给底部滑动栏，它通过
//      [GlassSurface.mirrorAbove] 显式索取上方倒影，其余面板不受影响；
//   2. 描边用自绘渐变圆角矩形，而不是四边 BorderSide：渐变才能做出左上亮、
//      右下暗的受光关系；
//   3. 流光是导航胶囊的专属效果，只在传入 animated 且主题开启玻璃时跑，
//      且由 GlassMotionScope 统一驱动，多次出现也只有一个 Ticker。
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../theme/glass/glass_motion.dart';
import '../theme/glass/glass_refract.dart';
import '../theme/glass/glass_tokens.dart';

/// 一块液体玻璃面板。
///
/// 玻璃主题下普通面板只画「半透明配色 + 描线」，极光能从面板后透出；
/// 只有底部导航通过 [mirrorAbove] 索取完整的液态玻璃（模糊、折射、流光、
/// 上方倒影）。非玻璃主题下自动退回普通「surfaceContainerHighest
/// 半透明底」面板，所以可以让组件无条件使用它，视觉开关只留在主题层。
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 22,
    this.padding,
    this.tint,
    this.blurSigma,
    this.borderWidth = 1,
    this.animated = false,
    this.fallbackColor,
    this.refract = true,
    this.mirrorAbove = false,
    this.mirrorStrength = 0.18,
    this.mirrorFade = 0.85,
    this.panelWidth,
    this.refractEdgeLogical,
    this.refractStrengthLogical,
  });

  /// 普通面板底色的不透明度：55% 的容器色叠在极光上。
  ///
  /// 极光能透出来，面板仍足以托住正文；再低浅色主题的文字会开始受
  /// 背后颜色影响。底部导航显式传入 [tint] 时原样使用，不乘这个系数。
  static const double panelTintOpacity = 0.55;

  /// 面板内容；内边距由 [padding] 统一控制，避免每个调用方各写一套
  final Widget child;

  /// 外圆角；内层裁切会自动减去描边宽度，圆角不会出现一圈毛边
  final double radius;

  /// 内容内边距；null 表示由内容自己决定
  final EdgeInsetsGeometry? padding;

  /// 自定义底色；null 用主题容器色并按 [panelTintOpacity] 压成半透明。
  /// 只有底部导航显式传入调好的 navTint，原样使用。
  final Color? tint;

  /// 完整液态玻璃的自定义模糊半径；null 用主题里的
  /// [GlassTokens.blurSigma]。普通面板不模糊，此值被忽略。
  final double? blurSigma;

  /// 描边宽度（逻辑像素）；1 足够勾出边缘，再厚就不像玻璃了
  final double borderWidth;

  /// 是否播放缓慢游动的高光带（只有完整液态玻璃 + [GlassMotionScope]
  /// 才生效；普通面板没有流光）
  final bool animated;

  /// 面板底色；null 时用当前主题的容器色。
  ///
  /// 非玻璃主题下沿用设置页那种「45% 容器色」的默认观感；玻璃主题下
  /// 作为半透明面板的色源（alpha 会被 [panelTintOpacity] 压低）。
  /// 只有底部导航会显式传入调好的玻璃染色。
  final Color? fallbackColor;

  /// 是否启用边缘折射（Impeller 下用 ImageFilter.shader；其它后端自动退回模糊）。
  /// 普通面板只在描线内做纯色填充，不会走到折射。
  final bool refract;

  /// 是否在面板里映出「面板上方的内容」（上下镜像），同时开启完整的
  /// 液态玻璃外观。
  ///
  /// 只给悬浮在照片上的底部导航用：它背后经常是空白，而上方正好是照片。
  /// 反射是着色器里额外采样一次背景纹理，不增加滤镜层数。其它面板
  /// （设置、统计卡片）不传这个值，因此只有配色与描线。
  final bool mirrorAbove;

  /// 反射强度 0~1：与面板底色叠加的比例，太大会压过图标和滑块。
  final double mirrorStrength;

  /// 反射在面板高度多少比例处完全淡出（0~1）。
  final double mirrorFade;

  /// 完整液态玻璃的面板逻辑宽度；用于把折射参数换算成与分辨率无关的
  /// 比例。null 时取窗口宽度；普通面板不折射，此值被忽略。
  final double? panelWidth;

  /// 自定义折射边缘带宽度（逻辑像素）；null 用主题里的 [GlassTokens.refractEdge]。
  /// 薄组件（如 54px 高的导航胶囊）建议传小一点，给中间留出平直区。
  final double? refractEdgeLogical;

  /// 自定义折射最大位移（逻辑像素）；null 用 [GlassTokens.refractStrength]。
  final double? refractStrengthLogical;

  @override
  Widget build(BuildContext context) {
    final tokens = GlassTokens.maybeOf(context);
    if (tokens == null) {
      // 非玻璃主题：退回普通卡片。默认 45% 容器色（设置页原样），
      // 想保持别处的不透明底色就传 fallbackColor，组件可以无脑复用。
      return Container(
        padding: padding,
        decoration: BoxDecoration(
          color:
              fallbackColor ??
              Theme.of(context).colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(radius),
        ),
        child: child,
      );
    }

    // 普通面板只保留「半透明配色 + 描线」：不模糊、不折射，也不画流光。
    // 完整液态玻璃只留给底部滑动栏——它显式请求上方倒影（mirrorAbove），
    // 其余面板都不传这个值。
    final scheme = Theme.of(context).colorScheme;
    // 普通面板换成半透明容器色：极光从面板后透出，但仍不做模糊
    //（模糊与折射只留给底部导航）。显式传入的 tint 是导航自己调好的
    // 半透明度，原样使用，不再统一乘系数。
    final baseTint = tint ?? fallbackColor ?? scheme.surfaceContainerHighest;
    final effectiveTint = tint != null
        ? baseTint
        : baseTint.withValues(alpha: baseTint.a * panelTintOpacity);
    final borderRadius = BorderRadius.circular(radius);
    final Widget rim = Positioned.fill(
      child: IgnorePointer(
        child: CustomPaint(
          painter: _RimPainter(
            colors: <Color>[tokens.rimLight, tokens.accent, tokens.rimShade],
            radius: radius,
            width: borderWidth,
          ),
        ),
      ),
    );
    if (!mirrorAbove) {
      return Stack(
        children: [
          ClipRRect(
            borderRadius: borderRadius,
            child: Stack(
              children: [
                Positioned.fill(child: ColoredBox(color: effectiveTint)),
                Padding(padding: padding ?? EdgeInsets.zero, child: child),
              ],
            ),
          ),
          rim,
        ],
      );
    }

    final sigma = blurSigma ?? tokens.blurSigma;
    final innerRadius = BorderRadius.circular(
      (radius - borderWidth).clamp(0.0, radius),
    );

    // 玻璃本体：裁切 → 背景模糊 → 染色 / 流光 / 内容。
    final glass = ClipRRect(
      borderRadius: innerRadius,
      child: GlassBackdropFilter(
        blurSigma: sigma,
        panelWidth: panelWidth ?? MediaQuery.sizeOf(context).width,
        refract: refract,
        mirror: mirrorAbove,
        mirrorStrength: mirrorStrength,
        mirrorFade: mirrorFade,
        edgeLogical: refractEdgeLogical ?? tokens.refractEdge,
        strengthLogical: refractStrengthLogical ?? tokens.refractStrength,
        chroma: tokens.refractChroma,
        zoom: tokens.refractZoom,
        // 折射的圆角要和裁切圆角一致：着色器里用圆角矩形 SDF 求法线，
        // 圆角处与真实裁切边缘才会重合。
        cornerRadius: (radius - borderWidth).clamp(0.0, radius),
        child: Stack(
          children: [
            // 染色层：单独一层而不是给 Stack 设色，内容才能完全不受透明度影响。
            Positioned.fill(child: ColoredBox(color: effectiveTint)),
            // 流光：一条斜向高光带，相位由全局时间轴驱动。
            if (animated)
              Positioned.fill(
                child: IgnorePointer(
                  child: _SheenLayer(color: tokens.sheen, radius: innerRadius),
                ),
              ),
            // 内容放在最后 = 画在最上层，不参与任何滤镜。
            Padding(padding: padding ?? EdgeInsets.zero, child: child),
          ],
        ),
      ),
    );

    return Stack(
      children: [
        glass,
        // 渐变描边：盖在最上层，才不会被 BackdropFilter 采样到。
        rim,
      ],
    );
  }
}

/// 斜向流光层：内部只监听共享相位，不重建父级面板。
class _SheenLayer extends StatelessWidget {
  const _SheenLayer({required this.color, required this.radius});

  final Color color;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) {
    final phase = GlassMotion.maybeOf(context);
    if (phase == null) return const SizedBox.shrink();
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: phase,
        builder: (context, child) => CustomPaint(
          painter: _SheenPainter(
            progress: phase.value,
            color: color,
            radius: radius,
          ),
        ),
      ),
    );
  }
}

/// 渐变描边：圆角矩形的描边用线性渐变着色，左上受光、右下背光。
///
/// 两层叠出「厚度」：
///   1. 基础描边：左上亮 → 中部主色 → 右下暗；
///   2. 左上高光弧：一条带模糊的白光扫过圆角，像光线打在玻璃棱上。
class _RimPainter extends CustomPainter {
  const _RimPainter({
    required this.colors,
    required this.radius,
    required this.width,
  });

  final List<Color> colors;
  final double radius;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || width <= 0) return;
    final rect = (Offset.zero & size).deflate(width / 2);
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular((radius - width / 2).clamp(0.0, radius)),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..shader = ui.Gradient.linear(
        rect.topLeft,
        rect.bottomRight,
        colors,
        const <double>[0, 0.45, 1],
      );
    canvas.drawRRect(rrect, paint);

    // 左上高光弧：从左侧扫到右上，只覆盖圆角与上边的一部分。
    // 角度按屏幕坐标（y 向下）计：0.9π ≈ 左下方，1.7π ≈ 右上方。
    final glint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width * 1.6
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.1)
      ..shader = ui.Gradient.sweep(
        rect.center,
        <Color>[Colors.transparent, colors.first, Colors.transparent],
        const <double>[0, 0.5, 1],
        ui.TileMode.clamp,
        math.pi * 0.9,
        math.pi * 1.7,
      );
    canvas.drawRRect(rrect, glint);
  }

  @override
  bool shouldRepaint(covariant _RimPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.width != width ||
      oldDelegate.colors != colors;
}

/// 面板内的斜向高光带：一条柔和的白色扫光，26 秒扫完一圈。
class _SheenPainter extends CustomPainter {
  const _SheenPainter({
    required this.progress,
    required this.color,
    required this.radius,
  });

  final double progress;
  final Color color;
  final BorderRadius radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    // 带宽取面板宽度的 38%：宽了像一层雾，窄了像一道划痕。
    final bandWidth = size.width * 0.38;
    final travel = size.width + bandWidth * 2;
    final x = -bandWidth + travel * progress;

    canvas.save();
    canvas.clipRRect(radius.toRRect(rect));
    // 旋转约 28°：光带斜着扫才有「液面」感，水平扫像加载动画。
    final center = rect.center;
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-0.5);
    canvas.translate(-center.dx, -center.dy);

    final band = Rect.fromLTWH(x, -size.height, bandWidth, size.height * 3);
    final paint = Paint()
      ..shader = ui.Gradient.linear(
        band.centerLeft,
        band.centerRight,
        <Color>[
          color.withValues(alpha: 0),
          color.withValues(alpha: color.a * 0.70),
          color.withValues(alpha: 0),
        ],
        const <double>[0, 0.5, 1],
      );
    canvas.drawRect(band, paint);

    // 细而亮的芯：比宽光带晚 4.5% 相位，两道扫过时像液体里的一束细高光，
    // 单靠一条宽光带会显得太平。
    final coreWidth = size.width * 0.085;
    final coreTravel = size.width + coreWidth * 2;
    final coreX = -coreWidth + coreTravel * ((progress + 0.045) % 1.0);
    final core = Rect.fromLTWH(coreX, -size.height, coreWidth, size.height * 3);
    final corePaint = Paint()
      ..shader = ui.Gradient.linear(
        core.centerLeft,
        core.centerRight,
        <Color>[
          color.withValues(alpha: 0),
          color.withValues(alpha: color.a * 0.95),
          color.withValues(alpha: 0),
        ],
        const <double>[0, 0.5, 1],
      );
    canvas.drawRect(core, corePaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SheenPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.radius != radius;
}
