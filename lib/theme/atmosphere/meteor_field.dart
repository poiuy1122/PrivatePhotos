// 可复用的流星场景：月光主题夜景层的流星参数与绘制。
//
// 位置：lib/theme/atmosphere/，由 moonlight_layer.dart 的 painter 调用。
// 拖尾分段、渐隐曲线与循环相位都收在这里，夜景层不必重复实现。
//
// 数量与频率的关系：数量决定「一批几颗」，频率是「每个 60 秒循环里这批
// 流星重复几次」。频率取整数（1~4），progress 从 1 跳回 0 时相位整体偏移
// 整数圈，循环点依然连续，不会出现流星中途消失的接缝。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 一批静态的流星参数：位置归一化到 0~1，绘制时才乘画布尺寸。
///
/// 只持有数据与一段绘制逻辑，不持有 Ticker；外层 painter 通过
/// `super(repaint: animation)` 每帧调用 [paint] 即可。
class MeteorField {
  MeteorField({required int count, required int rate, int seed = 7})
    : count = count.clamp(0, 8),
      rate = rate.clamp(1, 4),
      _meteors = _build(count.clamp(0, 8), seed);

  /// 流星数量 0~8；0 表示不画流星（外层可以据此停掉 Ticker）。
  final int count;

  /// 每个 60 秒循环里重复出现的次数 1~4。
  ///
  /// 整数才能保证循环点连续：progress 从 1 回到 0 时相位偏移整数圈。
  final int rate;

  final List<_Meteor> _meteors;

  /// 固定种子：设置里只改数量时，前面几颗流星的位置、角度和出发时刻
  /// 保持不变，画面不会整体跳一下。
  static List<_Meteor> _build(int count, int seed) {
    if (count <= 0) return const <_Meteor>[];
    final random = math.Random(seed);
    return <_Meteor>[
      for (var i = 0; i < count; i++)
        _Meteor(
          // 出发点在循环里的相位；随机而不是均分，避免几颗流星排队出现。
          start: random.nextDouble(),
          // 起点偏左上、方向向右下：和真实夜空里掠过的流星一致。
          x: -0.05 + random.nextDouble() * 0.65,
          y: 0.02 + random.nextDouble() * 0.30,
          angle: 0.28 + random.nextDouble() * 0.34,
          // 横穿屏宽的比例与尾迹长度：短促、够亮，但不会横穿整屏抢内容。
          travel: 0.55 + random.nextDouble() * 0.35,
          trail: 0.07 + random.nextDouble() * 0.06,
          // 可见窗口占一个循环的比例（约 3~5.4 秒 / 60 秒）。
          duration: 0.05 + random.nextDouble() * 0.04,
        ),
    ];
  }

  /// 按当前循环相位画一帧流星；没有流星时是空操作。
  ///
  /// [progress] 是 0~1 的循环进度；[dark] 决定用纯白还是灰蓝。
  void paint(Canvas canvas, Size size, double progress, {required bool dark}) {
    if (_meteors.isEmpty) return;
    final color = dark ? Colors.white : const Color(0xFF5E78A5);
    // 两个 Paint 复用到底，只改颜色与线宽：每帧新建会喂 GC。
    final trailPaint = Paint()..strokeCap = StrokeCap.round;
    final headPaint = Paint()..style = PaintingStyle.fill;
    for (final meteor in _meteors) {
      // 0~1 的局部进度；rate 是整数，循环点天然连续。
      final t = _wrap01(progress * rate - meteor.start);
      if (t >= meteor.duration) continue;
      final local = t / meteor.duration;
      // 两端的亮度都为 0：流星淡入、掠过、淡出，不会突然出现或消失。
      final fade = math.sin(math.pi * local);
      final origin = Offset(meteor.x * size.width, meteor.y * size.height);
      final direction = Offset(math.cos(meteor.angle), math.sin(meteor.angle));
      final head = origin + direction * (size.width * meteor.travel * local);
      final tail = head - direction * (size.width * meteor.trail);

      // 10 段尾迹：越靠近头越亮、越粗，形成自然的渐隐。
      const segments = 10;
      for (var i = 0; i < segments; i++) {
        final a = i / segments;
        final b = (i + 1) / segments;
        final p1 = Offset.lerp(tail, head, a)!;
        final p2 = Offset.lerp(tail, head, b)!;
        trailPaint
          ..color = color.withValues(alpha: fade * 0.55 * a * a)
          ..strokeWidth = 0.4 + 1.1 * a;
        canvas.drawLine(p1, p2, trailPaint);
      }
      headPaint.color = color.withValues(alpha: fade * 0.85);
      canvas.drawCircle(head, 1.2, headPaint);
    }
  }

  /// 把任意值折回 0~1；负数也能正确折回。
  static double _wrap01(double value) => value - value.floorToDouble();
}

/// 一颗流星的静态参数。
class _Meteor {
  const _Meteor({
    required this.start,
    required this.x,
    required this.y,
    required this.angle,
    required this.travel,
    required this.trail,
    required this.duration,
  });

  /// 出发相位（0~1 的循环进度）
  final double start;

  /// 起点（屏宽 / 屏高比例）
  final double x;
  final double y;

  /// 飞行方向（弧度，约 16°~35° 向右下）
  final double angle;

  /// 可见窗口内横穿屏宽的比例
  final double travel;

  /// 尾迹长度（屏宽比例）
  final double trail;

  /// 可见窗口占循环的比例
  final double duration;
}
