// 月光主题的夜景层。
//
// 位置：lib/theme/atmosphere/，由 AtmosphereOverlay 在「月光主题」开启时
// 叠加到页面之上；与雪主题、雷雨彼此独立，可以同时开启。
// 这一层只负责夜空表现：
// - 月光：三层月晕（月盘贴图、月海与环形山已移除，只留下照亮夜空的晕）；
//   可在设置里单独关闭，关掉后星空与流星照常
// - 星空：96 颗固定星点，按不同整数周期闪烁，少数亮星带十字星芒；
//   闪烁频率可调（0 = 完全静止）
// - 流星：数量 0~8、频率 1~4 次/循环可调，带渐隐尾迹
// - 无缝循环：所有相位都按 progress 取整数周期，60 秒跑完回到起点
//
// 已删除（不再绘制）：满月月盘、月缘、薄云。
// 性能：单个 CustomPainter + RepaintBoundary；月晕 shader 按屏幕尺寸缓存，
// 不逐帧重建；重绘走动画通道，不触发 build。星点与流星都关闭时停掉
// Ticker，退回完全静态的一帧。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'meteor_field.dart';

/// 月光主题的夜景层：三层月晕、星空与可调流星。
class MoonlightLayer extends StatefulWidget {
  const MoonlightLayer({
    super.key,
    this.dark = true,
    this.glow = true,
    this.starCount = 96,
    this.starRate = 1.0,
    this.meteorCount = 2,
    this.meteorRate = 1,
    this.paused = false,
  });

  /// 深色主题用亮白月晕与纯白星点；浅色主题改用银蓝月晕与冷灰星点，
  /// 浅色底上才看得见。
  final bool dark;

  /// 是否绘制三层月晕（「月光」本体）；关掉后只留星空与流星。
  final bool glow;

  /// 星点数量 0~160；默认 96，和旧版固定星空一致。
  final int starCount;

  /// 星光闪烁频率倍率 0~3；0 表示星星完全静止。
  ///
  /// 每个星点原本有自己 2~8 次/60 秒的整数周期，乘以倍率后再取整，
  /// 保证 60 秒循环点仍然连续，不会整屏星星同时跳一下。
  final double starRate;

  /// 流星数量 0~8。
  final int meteorCount;

  /// 流星频率 1~4（每个 60 秒循环重复几次）。
  final int meteorRate;

  /// 开发者测试的全局暂停：停在当前相位，恢复后从原处继续。
  final bool paused;

  @override
  State<MoonlightLayer> createState() => _MoonlightLayerState();
}

class _MoonlightLayerState extends State<MoonlightLayer>
    with SingleTickerProviderStateMixin {
  /// 60 秒一个循环。星点闪烁、流星时刻都按这个周期取整数相位，
  /// repeat 从 1 跳回 0 时没有可见的整体跳变。
  static const Duration _cycle = Duration(seconds: 60);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _cycle,
  );

  // 星点只在数量变化时重建；深浅色变化交给 painter 换色。
  late _MoonlightScene _scene = _buildScene();

  // 流星的参数只在数量 / 频率变化时重建。
  late MeteorField _meteors = _buildMeteors();

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant MoonlightLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.meteorCount != widget.meteorCount ||
        oldWidget.meteorRate != widget.meteorRate) {
      _meteors = _buildMeteors();
    }
    if (oldWidget.starCount != widget.starCount) {
      _scene = _buildScene();
    }
    // 没有星星、星星不闪、也没有流星时不必每帧重绘，停掉 Ticker 省电。
    _syncTicker();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  MeteorField _buildMeteors() => MeteorField(
    count: widget.meteorCount,
    rate: widget.meteorRate,
    // 与星图不同的种子：流星的出现节奏和星位互不相关。
    seed: 20261110,
  );

  void _syncTicker() {
    final shouldRun =
        !widget.paused &&
        ((widget.starCount > 0 && widget.starRate > 0) ||
            widget.meteorCount > 0);
    if (shouldRun) {
      if (!_controller.isAnimating) _controller.repeat();
    } else if (_controller.isAnimating) {
      _controller.stop();
    }
  }

  _MoonlightScene _buildScene() {
    // 固定种子：每次进页面星图一致，退出再回来不会换一片星空。
    final random = math.Random(20261109);
    final count = widget.starCount.clamp(0, 160);
    return _MoonlightScene(
      stars: <_Star>[
        for (var i = 0; i < count; i++)
          _Star(
            x: random.nextDouble(),
            // 只落在上半屏 72%：下半屏留给相册内容。
            y: random.nextDouble() * 0.72,
            // 0.35~1.65 逻辑像素：远看是细碎星点，近看有大小层次。
            radius: 0.35 + random.nextDouble() * 1.3,
            alpha: 0.25 + random.nextDouble() * 0.55,
            // 2~8 个整数周期/60 秒，约 7.5~30 秒闪一次。
            cycles: 2 + random.nextInt(7),
            phase: random.nextDouble() * math.pi * 2,
            // 每 13 颗挑一颗画十字星芒，星图才不会全是均匀圆点。
            flare: i % 13 == 0,
            flareLength: 3.5 + random.nextDouble() * 4.5,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      // 夜空是氛围层，绝不能吃掉页面手势。
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _MoonlightPainter(
            scene: _scene,
            meteors: _meteors,
            dark: widget.dark,
            glow: widget.glow,
            starRate: widget.starRate,
            animation: _controller,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

/// 一颗固定星点的参数。
class _Star {
  const _Star({
    required this.x,
    required this.y,
    required this.radius,
    required this.alpha,
    required this.cycles,
    required this.phase,
    required this.flare,
    required this.flareLength,
  });

  final double x;
  final double y;
  final double radius;

  /// 基础亮度，绘制时再乘闪烁包络
  final double alpha;

  /// 闪烁周期数/60 秒（整数，乘以频率倍率后取整）
  final int cycles;

  final double phase;

  /// 是否画十字星芒
  final bool flare;

  /// 星芒长度相对半径的倍数
  final double flareLength;
}

/// 一帧要画的数据。
class _MoonlightScene {
  const _MoonlightScene({required this.stars});

  final List<_Star> stars;
}

/// 只负责按当前相位画一帧，不持有 State。
class _MoonlightPainter extends CustomPainter {
  _MoonlightPainter({
    required this.scene,
    required this.meteors,
    required this.dark,
    required this.glow,
    required this.starRate,
    required this.animation,
  }) : super(repaint: animation);

  final _MoonlightScene scene;
  final MeteorField meteors;
  final bool dark;
  final bool glow;
  final double starRate;
  final Animation<double> animation;

  static const double _tau = math.pi * 2;

  // 月光位置与半径（占屏比例 / 短边比例）写死，作为主题的固定构图。
  static const double _moonX = 0.76;
  static const double _moonY = 0.15;
  static const double _moonRadiusRatio = 0.085;

  // 月晕 shader 缓存：尺寸不变就不重建。
  Size? _cacheSize;
  List<Shader> _haloShaders = const <Shader>[];

  @override
  void paint(Canvas canvas, Size size) {
    final progress = animation.value;
    // 图层顺序：星空 → 月光晕 → 流星。
    _paintStars(canvas, size, progress);
    if (glow) {
      _ensureHaloShaders(size);
      _paintMoonGlow(canvas, size);
    }
    meteors.paint(canvas, size, progress, dark: dark);
  }

  double _moonRadius(Size size) =>
      math.min(size.width, size.height) * _moonRadiusRatio;

  Offset _moonCenter(Size size) =>
      Offset(size.width * _moonX, size.height * _moonY);

  // ---------- 星空 ----------
  void _paintStars(Canvas canvas, Size size, double progress) {
    final fill = Paint()
      ..style = PaintingStyle.fill
      // 深色用 plus 让星点真的发亮；浅色用普通叠加，避免提高白底明度。
      ..blendMode = dark ? BlendMode.plus : BlendMode.srcOver;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..blendMode = fill.blendMode;
    final color = dark ? Colors.white : const Color(0xFF4C6288);
    // 频率 0 = 静止：把包络固定在 1，直接显示基础亮度。
    final animated = starRate > 0;
    for (final star in scene.stars) {
      // 倍率乘以整数周期后取整，60 秒循环点仍然连续。
      final cycles = math.max(1, (star.cycles * starRate).round());
      // 0~1 的闪烁包络；每个星点的整数周期不同，星空不会齐闪。
      final twinkle = animated
          ? 0.5 + 0.5 * math.sin(progress * _tau * cycles + star.phase)
          : 1.0;
      final baseAlpha = dark ? star.alpha : star.alpha * 0.55;
      // 0.35~1.0 的亮度摆幅：比旧版更明显，才能一眼看出「星星在闪」。
      final alpha = (baseAlpha * (0.35 + 0.65 * twinkle)).clamp(0.02, 0.95);
      final center = Offset(star.x * size.width, star.y * size.height);
      fill.color = color.withValues(alpha: alpha);
      canvas.drawCircle(center, star.radius, fill);

      if (star.flare) {
        final arm = star.radius * star.flareLength * (0.6 + 0.5 * twinkle);
        line
          ..color = color.withValues(alpha: alpha * 0.55)
          ..strokeWidth = 0.6;
        canvas.drawLine(center - Offset(arm, 0), center + Offset(arm, 0), line);
        canvas.drawLine(center - Offset(0, arm), center + Offset(0, arm), line);
      }
    }
  }

  // ---------- 月光：三层光晕，没有月盘 ----------
  void _paintMoonGlow(Canvas canvas, Size size) {
    final center = _moonCenter(size);
    final radius = _moonRadius(size);
    // 三层月晕：8 倍、4 倍、2 倍半径，越外层越淡。月盘已经移除，
    // 中心只剩加法混合叠出的柔光，这就是「只保留月光」的画面。
    final haloPaint = Paint()
      ..blendMode = dark ? BlendMode.plus : BlendMode.srcOver;
    for (var i = 0; i < 3; i++) {
      haloPaint.shader = _haloShaders[i];
      canvas.drawCircle(center, radius * (8.0 - i * 2.0), haloPaint);
    }
  }

  // ---------- shader 缓存 ----------
  void _ensureHaloShaders(Size size) {
    if (_cacheSize == size) return;
    _cacheSize = size;
    final radius = _moonRadius(size);
    final center = _moonCenter(size);

    final haloColor = dark ? const Color(0xFFD9E8FF) : const Color(0xFF6D86B8);
    _haloShaders = <Shader>[
      for (var i = 0; i < 3; i++)
        RadialGradient(
          colors: <Color>[
            haloColor.withValues(
              alpha: dark ? 0.16 - i * 0.04 : 0.07 - i * 0.018,
            ),
            Colors.transparent,
          ],
          stops: const <double>[0, 1],
        ).createShader(
          Rect.fromCircle(center: center, radius: radius * (8.0 - i * 2.0)),
        ),
    ];
  }

  @override
  bool shouldRepaint(covariant _MoonlightPainter oldDelegate) {
    // 动画帧走 repaint 通道；这里只比较构造参数。
    return oldDelegate.scene != scene ||
        oldDelegate.meteors != meteors ||
        oldDelegate.dark != dark ||
        oldDelegate.glow != glow ||
        oldDelegate.starRate != starRate;
  }
}
