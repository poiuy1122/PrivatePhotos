// 全屏雪景层里的「六角冰晶」那一半（圆粒雪见 snow_layer.dart）。
//
// 位置：lib/theme/atmosphere/，由 AtmosphereOverlay 在雪主题开启时与
// SnowLayer 同时叠加到页面之上；两层共用雪量，速度分别调节。
// 这一层的粒子样式与初代圆粒雪不同：
// - 三层纵深：远/中/近三层六角冰晶，全部是雪花状粒子
// - 全局风场：两条不同频率的 sin 叠出缓慢阵风，雪片整体斜落，
//   每片再叠加自己的左右轻摆
// - 无缝循环：所有位移、摆动、闪烁都按相位取整数周期；相位由控制器
//   的增量乘以速度倍率累加，速度变化时不会跳帧、也不会重置整屏位置
//
// 已删除（不再绘制）：极光天幕、冰尘、前景光斑、所有圆球状雪粒，
// 以及六角冰晶背后的圆形柔光与中心亮核（v67 按反馈去掉圆形高光）。
// 性能：仍然是一个 CustomPainter + RepaintBoundary；重绘走
// super(repaint: phase) 的监听通道，不经过 setState → build；
// 粒子数按雪量缩放并设上限，避免低端机上一帧画几百片雪。
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// 雪主题的六角冰晶层：三层六角冰晶 + 缓慢风场。
class Snow2Layer extends StatefulWidget {
  const Snow2Layer({
    super.key,
    this.density = 1.0,
    this.dark = true,
    this.speed = 1.0,
    this.paused = false,
  });

  /// 雪量 0.2~3.0
  ///
  /// 只影响粒子总数，单片大小不变：调大是「更密」而不是把每片雪放大。
  /// 范围由仓库层夹定，这里再做一次防御性 clamp。
  final double density;

  /// 深色主题用亮白冰晶；浅色主题改用冷青灰，白底上才不会消失。
  final bool dark;

  /// 下落速度倍率 0.2~4.0；与 [SnowLayer] 分开调节。
  final double speed;

  /// 开发者测试的全局暂停：停在当前相位，恢复后从原处继续。
  final bool paused;

  @override
  State<Snow2Layer> createState() => _Snow2LayerState();
}

class _Snow2LayerState extends State<Snow2Layer>
    with SingleTickerProviderStateMixin {
  /// 90 秒一个循环。所有动画量都按 progress 取整数周期，
  /// 因此 repeat 从 1 跳回 0 时没有可见的整屏位移。
  static const Duration _cycle = Duration(seconds: 90);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _cycle,
  );

  // 先给一个空场景，避免首帧 build 前读到 null；真正的粒子在 initState 前
  // 由字段初始化器生成，和初代雪层的做法一致。
  late _Snow2Scene _scene = _buildScene();

  /// 连续相位（单位：圈），不随控制器回绕。
  ///
  /// 控制器只负责每帧给一个「滴答」；相位按速度倍率累加，因此把速度从
  /// 1.0 拖到 2.0 时雪会立刻变快，不会重置位置，也不会破坏 90 秒的
  /// 无缝周期（相位本身按 1 取模，所有周期量都是整数圈）。
  final ValueNotifier<double> _phase = ValueNotifier<double>(0);

  /// 上一次控制器值，用来算每帧增量并处理 1 → 0 的回绕。
  double _lastValue = 0;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_advancePhase);
    _syncTicker();
  }

  /// 按暂停开关启动 / 停止控制器；暂停只 stop，保留相位与粒子位置。
  void _syncTicker() {
    if (widget.paused) {
      if (_controller.isAnimating) _controller.stop();
    } else if (!_controller.isAnimating) {
      // 恢复前对齐上一帧值，避免暂停时长被算成一个巨大增量。
      _lastValue = _controller.value;
      _controller.repeat();
    }
  }

  void _advancePhase() {
    final value = _controller.value;
    var delta = value - _lastValue;
    // 控制器循环点：1 → 0 时差值是负的，补一圈。
    if (delta < 0) delta += 1;
    _lastValue = value;
    // 取模保持相位在 0~1；所有动画量都按整数圈定义，回绕处仍然连续。
    _phase.value = (_phase.value + delta * widget.speed.clamp(0.2, 4.0)) % 1.0;
  }

  @override
  void didUpdateWidget(covariant Snow2Layer oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 只有雪量变化才重建粒子；深浅色与速度都是绘制参数，不需要换场景。
    if (oldWidget.density != widget.density) {
      _scene = _buildScene();
    }
    if (oldWidget.paused != widget.paused) _syncTicker();
  }

  @override
  void dispose() {
    // 漏掉 dispose 会让 Ticker 在页面退出后继续跑，既耗电也会在调试模式
    // 报「Ticker 未释放」。
    _controller.removeListener(_advancePhase);
    _phase.dispose();
    _controller.dispose();
    super.dispose();
  }

  _Snow2Scene _buildScene() {
    // 固定种子：拖动雪量滑杆时，前 N 片雪的初始位置与速度不变，
    // 画面不会因为重新随机整体跳一下。
    final random = math.Random(20261108);
    final density = widget.density.clamp(0.2, 3.0);
    return _Snow2Scene(
      far: _buildFlakes(
        random,
        layer: 0,
        count: (64 * density).round().clamp(16, 130),
        minRadius: 1.0,
        maxRadius: 2.0,
        // 远层 1x 速度下 90 秒只落 1~2 屏：越远越慢。
        minTraversals: 1,
        maxTraversals: 2,
        swayBase: 0.008,
      ),
      mid: _buildFlakes(
        random,
        layer: 1,
        count: (46 * density).round().clamp(12, 92),
        minRadius: 1.3,
        maxRadius: 2.8,
        minTraversals: 2,
        maxTraversals: 3,
        swayBase: 0.014,
      ),
      near: _buildFlakes(
        random,
        layer: 2,
        count: (18 * density).round().clamp(6, 36),
        minRadius: 2.2,
        maxRadius: 4.0,
        // 近层 1x 速度下 90 秒落 4~6 屏，约 15~22 秒穿过一屏。
        minTraversals: 4,
        maxTraversals: 6,
        swayBase: 0.026,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      // 雪景再好看也不能吃手势：翻页、缩放、长按都要透到下面的页面。
      child: RepaintBoundary(
        // 独立合成层：雪花每帧重绘不牵连下面的相册列表。
        child: CustomPaint(
          painter: _Snow2Painter(
            scene: _scene,
            dark: widget.dark,
            phase: _phase,
          ),
          // 外层是 Positioned.fill，这里撑满整屏，坐标全按实际像素算。
          size: Size.infinite,
        ),
      ),
    );
  }
}

/// 按层批量生成雪片。
///
/// 同一层内用同一个随机源连续生成，种子固定，所以调整浓度时前面几片的
/// 参数保持不变；`traversals` 用整数表示「90 秒落几屏」，这是无缝循环的
/// 关键——progress 从 1 回到 0 时，整数屏位移正好归零。
List<_Snow2Flake> _buildFlakes(
  math.Random random, {
  required int layer,
  required int count,
  required double minRadius,
  required double maxRadius,
  required int minTraversals,
  required int maxTraversals,
  required double swayBase,
}) {
  return <_Snow2Flake>[
    for (var i = 0; i < count; i++)
      _Snow2Flake(
        layer: layer,
        x: random.nextDouble(),
        y: random.nextDouble(),
        radius: minRadius + random.nextDouble() * (maxRadius - minRadius),
        traversals:
            minTraversals + random.nextInt(maxTraversals - minTraversals + 1),
        // 层越近，摆幅越大；0.5~1.5 的随机系数让每片雪不同步。
        sway: swayBase * (0.5 + random.nextDouble()),
        // 整数周期：3 层分别错开，避免所有雪片同时摆到最左/最右。
        swayCycles: 2 + random.nextInt(5) + layer * 3,
        phase: random.nextDouble() * math.pi * 2,
        spin: random.nextDouble() * math.pi * 2,
      ),
  ];
}

/// 一片雪的静态参数（位置归一化到 0~1，绘制时才乘画布尺寸）。
class _Snow2Flake {
  const _Snow2Flake({
    required this.layer,
    required this.x,
    required this.y,
    required this.radius,
    required this.traversals,
    required this.sway,
    required this.swayCycles,
    required this.phase,
    required this.spin,
  });

  /// 0 远 / 1 中 / 2 近
  final int layer;

  final double x;
  final double y;

  /// 基础半径（逻辑像素，绘制时再乘层深系数）
  final double radius;

  /// 90 秒循环里下落多少屏，必须是整数才能无缝回到起点
  final int traversals;

  /// 单片左右摆幅（占屏宽比例）
  final double sway;

  /// 摆动周期数/90 秒（整数）
  final int swayCycles;

  /// 摆动相位，让每片雪的起步不同
  final double phase;

  /// 冰晶的初始旋转角
  final double spin;
}

/// 一帧要画的全部粒子。
class _Snow2Scene {
  const _Snow2Scene({required this.far, required this.mid, required this.near});

  final List<_Snow2Flake> far;
  final List<_Snow2Flake> mid;
  final List<_Snow2Flake> near;
}

/// 只负责「按当前时钟画一帧」，不持有 State。
///
/// 通过 super(repaint: phase) 直接走重绘通道，绕开 setState → build
/// → layout；shouldRepaint 只比较构造参数，动画帧不会走它。
class _Snow2Painter extends CustomPainter {
  _Snow2Painter({required this.scene, required this.dark, required this.phase})
    : super(repaint: phase);

  final _Snow2Scene scene;
  final bool dark;

  /// 连续相位（0~1 圈）；速度倍率已经在 State 里累加进去。
  final ValueListenable<double> phase;

  static const double _tau = math.pi * 2;

  @override
  void paint(Canvas canvas, Size size) {
    final progress = phase.value;
    // 绘制顺序就是图层顺序：远 → 中 → 近。
    _paintFlakes(canvas, size, progress, scene.far);
    _paintFlakes(canvas, size, progress, scene.mid);
    _paintFlakes(canvas, size, progress, scene.near);
  }

  /// 两条不同频率的 sin 叠成缓慢阵风，返回 -1~1。
  ///
  /// 频率都取整数周期/90 秒，循环点连续。
  double _windAt(double progress) {
    return math.sin(progress * _tau * 3 + 0.7) * 0.65 +
        math.sin(progress * _tau * 7 + 2.1) * 0.35;
  }

  /// 把任意值折回 0~1；负数也能正确折回。
  static double _wrap01(double value) => value - value.floorToDouble();

  // ---------- 雪片：全部是六角冰晶 ----------
  void _paintFlakes(
    Canvas canvas,
    Size size,
    double progress,
    List<_Snow2Flake> flakes,
  ) {
    final wind = _windAt(progress);
    // 一支描线笔复用到底，只改颜色/线宽：每帧新建上百个对象会喂 GC。
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final flake in flakes) {
      final depth = flake.layer / 2;
      // 远层 0.55 倍、近层 1.3 倍：透视的基本线索。
      final scale = 0.55 + depth * 0.75;
      final radius = flake.radius * scale;
      // 风场按层深放大：近处雪片被吹得更远，才有「一阵风穿过」的感觉。
      final xNorm = _wrap01(
        flake.x +
            wind * (0.018 + depth * 0.040) +
            math.sin(progress * _tau * flake.swayCycles + flake.phase) *
                flake.sway,
      );
      // 整数屏位移 + modulo：循环点无缝。
      final yNorm = _wrap01(flake.y + progress * flake.traversals);
      final center = Offset(
        xNorm * size.width,
        -40 + yNorm * (size.height + 80),
      );
      _paintCrystal(canvas, center, radius, flake, progress, stroke);
    }
  }

  /// 六角冰晶：6 条主枝 + 近层大冰晶的短分叉。
  ///
  /// 只画描线，不再有任何圆形填充：既没有雪花背后的柔光圆，也没有
  /// 中心的亮核高光。浅色与深色模式的几何完全一致（同样的臂长、分支
  /// 与线宽），只在描线颜色上区分：深色用纯白，浅色用冷灰青保证白底可见。
  void _paintCrystal(
    Canvas canvas,
    Offset center,
    double radius,
    _Snow2Flake flake,
    double progress,
    Paint stroke,
  ) {
    final depth = flake.layer / 2;
    final twinkle =
        0.5 +
        0.5 * math.sin(progress * _tau * (flake.swayCycles + 2) + flake.phase);
    // 90 秒转 2 圈：慢到几乎察觉不到，但近看冰晶是活的。
    final rotation = flake.spin + progress * _tau * 2;

    final alpha = (_flakeAlpha(flake.layer) + twinkle * 0.10).clamp(0.06, 0.9);
    if (!dark) {
      // 浅色：先用同一套臂形画一圈对称的冷色轮廓，再叠白色本体。
      // 不做位移阴影——轮廓和本体同心，雪花形状与深色模式完全一致。
      stroke
        ..color = const Color(0xFF6E969E).withValues(
          alpha: (0.35 + depth * 0.22 + twinkle * 0.08).clamp(0.06, 0.9),
        )
        ..strokeWidth = math.max(1.0, radius * 0.13 + 0.6);
      _drawCrystalArms(canvas, center, radius, rotation, stroke);
    }

    // 白色主枝：两种模式同一几何、同一线宽。
    stroke
      ..color = (dark ? Colors.white : const Color(0xFFF7FFFE)).withValues(
        alpha: dark
            ? alpha
            : (0.60 + depth * 0.25 + twinkle * 0.10).clamp(0.06, 0.95),
      )
      ..strokeWidth = math.max(0.6, radius * 0.13);
    _drawCrystalArms(canvas, center, radius, rotation, stroke);
  }

  void _drawCrystalArms(
    Canvas canvas,
    Offset center,
    double radius,
    double rotation,
    Paint paint,
  ) {
    for (var i = 0; i < 6; i++) {
      final angle = rotation + i * math.pi / 3;
      final direction = Offset(math.cos(angle), math.sin(angle));
      canvas.drawLine(center, center + direction * radius, paint);
      // 半径够大时在 62% 处生两根短枝，远看才像雪花而不是星号。
      if (radius > 3) {
        final base = center + direction * (radius * 0.62);
        for (final sign in const <double>[-1, 1]) {
          final branchAngle = angle + sign * 0.6;
          final branchTip =
              base +
              Offset(math.cos(branchAngle), math.sin(branchAngle)) *
                  (radius * 0.32);
          canvas.drawLine(base, branchTip, paint);
        }
      }
    }
  }

  double _flakeAlpha(int layer) {
    return switch (layer) {
      0 => 0.18,
      1 => 0.32,
      _ => 0.58,
    };
  }

  @override
  bool shouldRepaint(covariant _Snow2Painter oldDelegate) {
    // 动画帧不走这里（走 repaint 通道），只比较构造参数。
    // scene 只有浓度变化时才会换成新对象。
    return oldDelegate.scene != scene ||
        oldDelegate.dark != dark ||
        oldDelegate.phase != phase;
  }
}
