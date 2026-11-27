// 液体玻璃主题的页面底色：一层固定构图的极光，给半透明玻璃提供可折射的
// 色源。
//
// 位置：lib/theme/glass/，由 lib/app.dart 在玻璃主题开启时垫在 Navigator
// 下面。玻璃面板本身只做模糊与描边，如果背后是纯白/纯黑，「玻璃感」会
// 退化成一块灰板；极光的冷暖交界才是面板边缘着色与高光的来源。
//
// 纯静态：不建计时器、不推进相位、不持续重绘；系统「移除动画」下表现一致。
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'glass_tokens.dart';

/// 极光背景：上下渐变 + 三团彩色光晕 + 顶部白光，位置固定。
///
/// 非玻璃主题下返回空盒子，调用方可以无条件放进 Stack。
class LiquidBackdrop extends StatelessWidget {
  const LiquidBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = GlassTokens.maybeOf(context);
    if (tokens == null) return const SizedBox.shrink();
    return RepaintBoundary(
      child: CustomPaint(
        // 背景不处理手势：它只负责被看。
        painter: _AuroraPainter(tokens),
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// 极光绘制：构图偏上重下轻，位置、半径与亮度都是固定的。
///
/// 构图刻意偏上重下轻：标题栏与底部导航是玻璃最常出现的位置，光晕要
/// 落在它们后面；屏幕中部留给照片本身，避免整页发花。
class _AuroraPainter extends CustomPainter {
  _AuroraPainter(this.tokens);

  final GlassTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // 1. 底色：垂直渐变，决定整页的明暗基调。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          rect.topCenter,
          rect.bottomCenter,
          <Color>[tokens.backgroundTop, tokens.backgroundBottom],
        ),
    );

    // 2. 三团极光 + 顶部白光：固定构图，不随时间漂移。
    _blob(
      canvas,
      size,
      center: Offset(size.width * 0.17, size.height * 0.185),
      radius: size.width * 0.70,
      color: tokens.auroraA,
      alpha: tokens.auroraOpacity,
    );
    _blob(
      canvas,
      size,
      center: Offset(size.width * 0.83, size.height * 0.33),
      radius: size.width * 0.61,
      color: tokens.auroraB,
      alpha: tokens.auroraOpacity * 0.70,
    );
    _blob(
      canvas,
      size,
      center: Offset(size.width * 0.40, size.height * 0.88),
      radius: size.width * 0.83,
      color: tokens.auroraC,
      alpha: tokens.auroraOpacity * 0.68,
    );
    // 顶部白光：浅色下让标题栏的玻璃更透亮，深色下只留一点冷光。
    _blob(
      canvas,
      size,
      center: Offset(size.width * 0.75, -size.height * 0.078),
      radius: size.width * 0.52,
      color: tokens.auroraGlow,
      alpha: tokens.auroraOpacity * (tokens.dark ? 0.22 : 0.55),
    );
  }

  /// 一团径向渐隐的光晕。
  ///
  /// 用 drawCircle + 径向 shader 而不是模糊：模糊整屏要离屏渲染，
  /// 这里只是一次渐变填充，绘制成本低一个量级。
  void _blob(
    Canvas canvas,
    Size size, {
    required Offset center,
    required double radius,
    required Color color,
    required double alpha,
  }) {
    if (radius <= 0) return;
    final paint = Paint()
      ..shader = ui.Gradient.radial(
        center,
        radius,
        <Color>[
          color.withValues(alpha: alpha.clamp(0.0, 1.0)),
          color.withValues(alpha: 0),
        ],
        const <double>[0.0, 1.0],
      );
    canvas.drawCircle(center, radius, paint);
  }

  @override
  bool shouldRepaint(covariant _AuroraPainter oldDelegate) =>
      oldDelegate.tokens != tokens;
}
