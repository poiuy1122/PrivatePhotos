// 全屏飘雪层（雪主题里「圆粒雪」的那一半）。
//
// 位置：lib/theme/atmosphere/，由 AtmosphereOverlay 叠在页面内容之上；
// lib/theme/app_theme.dart 只负责静态的冰色板，不画雪。
// 关键取舍：所有雪花由同一个 CustomPaint 画完，不为每片雪建 widget ——
// 上百个 widget 的构建、布局与语义节点开销远大于一次逐点绘制；外层再套
// RepaintBoundary，让雪花重绘不牵连下面的相册列表。
//
// 雪主题现在固定同时播放两种粒子：本层的圆粒雪 + snow2_layer.dart 的
// 六角冰晶。两层共用雪量，圆粒与冰晶的下落速度分别调节。
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// 全屏飘雪层：一个 CustomPaint 画完所有雪花，不建 widget。
///
/// - 三层视差（远/中/近），近层有高光，越近越快越大
/// - 每片雪带一个自摆：只在原地左右轻晃，不产生整体风向
/// - [speed] 统一缩放所有雪粒的下落速度；六角冰晶在 [Snow2Layer] 里
///
/// 组件本身在动画期间不会 rebuild：重绘靠 painter 的 repaint 回调驱动，
/// 所以这里改雪量之外的热切换都不会引发整棵子树重建。
class SnowLayer extends StatefulWidget {
  const SnowLayer({
    super.key,
    this.density = 1.0,
    this.dark = true,
    this.speed = 1.0,
    this.paused = false,
  });

  /// 雪量 0.2~3.0
  ///
  /// 只影响粒子总数（110 * density），单片的半径与速度不跟着变，
  /// 所以调大是「更密」而不是「更大」。上限 3.0 与六角冰晶层共用，
  /// 两层一起堆出更密的暴雪。
  final double density;

  /// 深色底（夜晚暴雪）用更亮的雪
  final bool dark;

  /// 下落速度倍率 0.2~2.0。
  ///
  /// 只缩放垂直速度与雪粒的相位推进，不改变每片雪的半径与横向自摆
  /// 幅度；六角冰晶层（[Snow2Layer]）有自己的速度倍率。
  final double speed;

  /// 开发者测试的全局暂停：停在当前相位，恢复后从原处继续。
  final bool paused;

  @override
  State<SnowLayer> createState() => _SnowLayerState();
}

class _SnowLayerState extends State<SnowLayer>
    with SingleTickerProviderStateMixin {
  /// 基准控制器：40 秒跑完一圈，只负责给一个稳定的「滴答」。
  ///
  /// 真正的绘制时间是一个连续累加的虚拟秒数 [_clock]：每帧用控制器的
  /// 增量 × 40 × 速度倍率追加。这样拖动速度滑杆时雪只改变后续速度，
  /// 不会因为重新换算进度而整屏跳位。
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 40),
  );

  /// 虚拟秒数（只增不减）；painter 用它算下落、自摆与相位。
  final ValueNotifier<double> _clock = ValueNotifier<double>(0);

  /// 上一次控制器值，用来算每帧增量并处理 1 → 0 的回绕。
  double _lastValue = 0;

  // 先给一个不可变空表，避免首帧 build 前被读到 null；
  // 真正的粒子在 initState 里生成。
  List<_Flake> _flakes = const <_Flake>[];

  @override
  void initState() {
    super.initState();
    _flakes = _buildFlakes();
    _controller.addListener(_advanceClock);
    _syncTicker();
  }

  /// 按暂停开关启动 / 停止控制器。
  ///
  /// 暂停时只 stop、不销毁：控制器保留当前值，恢复时 repeat 从当前相位
  /// 继续，雪不会跳回起点。恢复前同步 [_lastValue]，避免把暂停期间的时间
  /// 当成一帧的巨大增量。
  void _syncTicker() {
    if (widget.paused) {
      if (_controller.isAnimating) _controller.stop();
    } else if (!_controller.isAnimating) {
      _lastValue = _controller.value;
      _controller.repeat();
    }
  }

  void _advanceClock() {
    final value = _controller.value;
    var delta = value - _lastValue;
    // 控制器循环点：1 → 0 时差值是负的，补一圈。
    if (delta < 0) delta += 1;
    _lastValue = value;
    _clock.value += delta * 40 * widget.speed.clamp(0.2, 2.0); // 40s = 控制器一圈
  }

  @override
  void didUpdateWidget(covariant SnowLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 只有雪量变化才重建粒子列表：深浅色是绘制参数，速度由
    // [_clock] 的增量控制，都不需要换粒子。
    if (oldWidget.density != widget.density) {
      _flakes = _buildFlakes();
    }
    if (oldWidget.paused != widget.paused) _syncTicker();
  }

  @override
  void dispose() {
    // Ticker 必须在这里释放：漏掉的话页面退出后控制器仍在跑，
    // 既掉帧又耗电，调试模式下还会报「Ticker 未 dispose」。
    _controller.removeListener(_advanceClock);
    _clock.dispose();
    _controller.dispose();
    super.dispose();
  }

  List<_Flake> _buildFlakes() {
    // 固定种子：调整雪量时，前 N 片雪的位置和速度完全不变，
    // 画面不会因为「重新随机」整体跳一下。
    final random = math.Random(20261101);
    // 基准 110 片已经够密；clamp 兜住设置里可能传进来的极端值。
    // 雪量上限 3.0 时理论上是 330 片，留一点余量到 360。
    final count = (110 * widget.density).round().clamp(20, 360);
    return <_Flake>[
      for (var i = 0; i < count; i++)
        _Flake(
          // 用取模而不是随机：三层粒子数严格 1:1:1，
          // 不会出现「只有远层、没有近层」的空洞。
          layer: i % 3,
          // 位置以 0~1 归一化保存，绘制时才乘画布尺寸，
          // 于是窗口缩放无需重建粒子。
          x: random.nextDouble(),
          y: random.nextDouble(),
          // 半径 0.6~2.1 逻辑像素；远层再乘 0.55、近层乘 1.15。
          // 大圆粒比最初版本小一档，近层不容易盖住缩略图。
          radius: 0.6 + random.nextDouble() * 1.5,
          // 速度系数 0.45~1.2，还要再乘层深才是真正的下落速度。
          speed: 0.45 + random.nextDouble() * 0.75,
          // 相位：给每片雪一个不同的摆动起点，避免整屏雪同步晃动。
          phase: random.nextDouble() * math.pi * 2,
          // 单片自摆幅 0.4~1.3，决定雪片左右飘忽的幅度。
          sway: 0.4 + random.nextDouble() * 0.9,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      // 画在页面之上，但绝不吃手势：翻页、缩放、长按都要透下去。
      child: RepaintBoundary(
        // 独立合成层：雪花每帧重绘不会连带下面的相册列表一起重画。
        child: CustomPaint(
          painter: _SnowPainter(
            flakes: _flakes,
            dark: widget.dark,
            clock: _clock,
          ),
          // 撑满父级给的约束（外层都是 Positioned.fill）。
          size: Size.infinite,
        ),
      ),
    );
  }
}

/// 一片雪的静态参数（位置归一化到 0~1，绘制时才乘画布尺寸）。
class _Flake {
  const _Flake({
    required this.layer,
    required this.x,
    required this.y,
    required this.radius,
    required this.speed,
    required this.phase,
    required this.sway,
  });

  /// 层深：0 最远、2 最近；决定速度、大小和透明度
  final int layer;

  final double x;
  final double y;

  /// 基础半径（逻辑像素，尚未乘层深）
  final double radius;

  /// 速度系数，乘层深后才是真正的下落速度
  final double speed;

  /// 摆动相位（弧度），让每片雪的晃动不同步
  final double phase;

  /// 单片自摆幅：横向漂移的幅度系数
  final double sway;
}

/// 只负责「按当前时钟画一帧雪」，不持有任何 State。
///
/// 通过 super(repaint: clock) 让 Flutter 在每个 tick 直接调 paint，
/// 绕开 setState → build → layout 这条贵得多的路径。
class _SnowPainter extends CustomPainter {
  _SnowPainter({required this.flakes, required this.dark, required this.clock})
    : super(repaint: clock);

  final List<_Flake> flakes;
  final bool dark;

  /// 连续虚拟秒数；速度倍率已经在 State 里累加进去。
  final ValueListenable<double> clock;

  @override
  void paint(Canvas canvas, Size size) {
    final seconds = clock.value;
    // 一个 Paint 复用到底，只改颜色/线宽：每帧新建上百个对象会喂 GC。
    final paint = Paint()..style = PaintingStyle.fill;
    // 近层高光用的第二支笔同样复用。
    final shine = Paint()..style = PaintingStyle.fill;
    for (final flake in flakes) {
      // 层深：0 最远、2 最近
      final depth = flake.layer / 2;
      // 近层放大到 1.15 倍、远层缩到 0.55 倍 —— 透视最基本的一条线索。
      final scale = 0.55 + depth * 0.60;
      // 每秒 60~280 逻辑像素：再快就像雨，再慢就不像雪。
      final fallSpeed = 60 + 220 * flake.speed * scale;
      // 高度上加 120 是上下各留 60 的缓冲区，雪片进出画面才不突兀。
      final travel = (seconds * fallSpeed) % (size.height + 120);
      final baseY = flake.y * (size.height + 120);
      final y = (baseY + travel) % (size.height + 120) - 60;

      // 0.55：自摆角频率，配合虚拟秒得到「几秒一晃」的横向摆动。
      final swayPhase = seconds * 0.55 + flake.phase;
      // 叠一个 1.7 倍频的自摆：雪片不是同步平移，而各有各的飘法。
      final drift = flake.sway * 24 * math.sin(swayPhase * 1.7);
      final x = (flake.x * size.width + drift) % size.width;

      final radius = flake.radius * scale;
      // 最初的圆粒样式：带层深透明度的柔圆，近层多一颗左上高光。
      // 越远越淡（远处雪片被空气“洗”过）；浅色底整体再压一档，
      // 否则冷白底上会糊成一片。
      final alpha = (dark ? 0.72 : 0.58) - depth * 0.18;
      paint.color = (dark ? Colors.white : const Color(0xFFBBD4EE)).withValues(
        alpha: alpha.clamp(0.06, 0.9),
      );

      if (flake.layer == 2) {
        // 近层：主圆 + 左上方一颗小高光，像雪粒的反光。
        canvas.drawCircle(Offset(x, y), radius, paint);
        shine.color = (dark ? Colors.white : const Color(0xFFE3EFFC))
            .withValues(alpha: 0.85);
        canvas.drawCircle(
          // 高光偏移 -0.4r、半径 0.45r：模拟光从左上方来，
          // 比纯色圆点多一层体积感。
          Offset(x - radius * 0.4, y - radius * 0.4),
          radius * 0.45,
          shine,
        );
      } else {
        canvas.drawCircle(Offset(x, y), radius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SnowPainter oldDelegate) {
    // 动画帧不走这里（走 repaint 通道），所以只需比较构造参数。
    // flakes 是 List，默认按同一性比较：只有雪量变化换了新列表才为 true。
    return oldDelegate.flakes != flakes ||
        oldDelegate.dark != dark ||
        oldDelegate.clock != clock;
  }
}
