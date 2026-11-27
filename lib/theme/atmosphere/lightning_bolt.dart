// 闪电几何生成器（纯数据 + 绘制，不依赖任何 widget）。
//
// 位置：lib/theme/atmosphere/，由 storm_layer.dart 调用 ——
// 雨层负责「什么时候打雷」，这里只负责「这道雷长什么样、怎么画」。
// 为什么程序化生成而不是贴图 / 固定 SVG：屏幕比例千变万化，归一化点列
// 乘画布尺寸即可任意适配；而且每次落雷的枝杈都不重样，不会看出重复。
// 性能上只在落雷那一刻生成一次（几百个 Offset），之后每帧只调透明度，
// 不做任何几何运算。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 一条分叉闪电的几何数据（全部使用 0~1 的归一化屏幕坐标）。
///
/// 生成用「中点位移」：先把起点和终点连成一条折线，反复把每一段从中点
/// 推开一点随机位移，越往后的层级位移越小 —— 得到主通道自然分叉、
/// 边缘毛刺丰富的雷电枝杈。绘制时按屏幕尺寸放大，所以窗口缩放不会失真。
class LightningBolt {
  // 私有构造：只允许 generate 造出几何自洽的闪电
  // （start / end 一定等于 paths 首条折线的两端），外部不能随便拼装。
  LightningBolt._(this.paths, this.start, this.end);

  /// 每一条枝杈的点列（第一个元素是主通道，其余是分叉）
  final List<List<Offset>> paths;

  /// 主通道的起点（屏幕上方、画面外）与末端落点，归一化坐标。
  ///
  /// 雨层用它们的横/纵坐标判断「照亮哪片云」，所以这两个值必须和
  /// [paths] 的第一条折线保持一致。
  final Offset start;
  final Offset end;

  /// 生成一道从画面上方劈下的闪电。
  ///
  /// [startX] 固定落点横坐标（0~1）；不传则随机。
  /// [endY] 固定末端高度（0~1）；不传则随机在 0.52~0.74 之间。
  ///
  /// 复击（同一道雷闪两次）就靠这两个参数：第二道传入第一道的 startX /
  /// endY，两道雷的起点与末端大致重合、中间抖动不同，看起来像同一条通道
  /// 被重新点亮。所有坐标都会 clamp 在 0~1 附近，枝杈不会跑出画面。
  static LightningBolt generate(
    math.Random random, {
    double? startX,
    double? endY,
  }) {
    // 横向落点 0.14~0.86（偏左偏右都行），再夹到 0.03~0.97 防止贴边。
    final sx = (startX ?? 0.14 + random.nextDouble() * 0.72).clamp(0.03, 0.97);
    // 末端高度 0.52~0.74：太高不像落地雷，太低会打进底部操作栏。
    final ey = (endY ?? 0.52 + random.nextDouble() * 0.22).clamp(0.30, 0.86);
    // 起点放在屏幕上方 3% 之外（负值）：闪电从画面外劈进来，
    // 看不到平头的根部。
    final root = Offset(sx, -0.03);
    // 末端允许相对起点偏移 ±0.12：落地雷几乎不会是笔直一条。
    final tip = Offset(
      (sx + (random.nextDouble() - 0.5) * 0.24).clamp(0.04, 0.96),
      ey,
    );

    // 6 层细分后每段约 1/64 屏；0.032 的初始振幅让折线有「大拐弯」，
    // 后面逐层衰减再补上细碎毛刺。
    final main = _jagged(root, tip, random, levels: 6, amplitude: 0.032);
    final paths = <List<Offset>>[main];

    // 2~4 条分叉：少于 2 太单薄，多于 4 在手机小屏上会糊成一团。
    final branchCount = 2 + random.nextInt(3);
    for (var i = 0; i < branchCount; i++) {
      // 分叉点只取主通道 18%~76% 之间的段，避开根部与尖端。
      final anchorAt = (main.length * (0.18 + random.nextDouble() * 0.58))
          .round()
          // 首尾各留两个点：_jagged 至少要两个端点才能细分。
          .clamp(2, main.length - 2);
      final anchor = main[anchorAt];
      final side = random.nextBool() ? 1.0 : -1.0;
      // 0.34~1.06 弧度（约 20°~60°）向外张开，太直会像主通道的复制品。
      final angle = side * (0.34 + random.nextDouble() * 0.72);
      // 分叉长度 0.10~0.30 屏高。
      final length = 0.10 + random.nextDouble() * 0.20;
      final branchEnd = Offset(
        (anchor.dx + math.sin(angle) * length).clamp(0.01, 0.99),
        // 纵向乘 1.35：分叉比主通道更「往下坠」，符合雷电的下落感。
        (anchor.dy + math.cos(angle) * length * 1.35).clamp(0.02, 0.95),
      );
      // 分叉比主通道少两级细分、振幅减半：越细的枝杈越不该大幅扭动。
      final branch = _jagged(
        anchor,
        branchEnd,
        random,
        levels: 4,
        amplitude: 0.017,
      );
      paths.add(branch);

      // 部分分叉再长出一根更细的小刺，剪影更像真实闪电。
      // 58% 的概率：全都长会太碎，全都不长又太干净。
      if (random.nextDouble() < 0.58) {
        // 小刺从分叉的 30%~75% 处生出。
        final subAt = (branch.length * (0.3 + random.nextDouble() * 0.45))
            .round()
            .clamp(2, branch.length - 2);
        final subAnchor = branch[subAt];
        // 小刺很短：横向不超过 0.11、纵向不超过 0.13，只作剪影细节。
        final subEnd = Offset(
          // 方向和父分叉一致（同样乘 side），不会突然折回主通道。
          (subAnchor.dx + side * (0.02 + random.nextDouble() * 0.09)).clamp(
            0.01,
            0.99,
          ),
          (subAnchor.dy + 0.03 + random.nextDouble() * 0.10).clamp(0.02, 0.97),
        );
        paths.add(
          _jagged(subAnchor, subEnd, random, levels: 3, amplitude: 0.010),
        );
      }
    }

    return LightningBolt._(paths, root, tip);
  }

  /// 中点位移：反复在每一段的中点加一个垂直方向的随机位移。
  ///
  /// [levels] 次细分把点数变成 2^levels + 1；[amplitude] 是第一层的位移
  /// 幅度，之后每层乘 0.60。大一层负责粗折角、小一层负责毛刺，正好是
  /// 雷电那种多尺度的枝杈纹理。
  static List<Offset> _jagged(
    Offset from,
    Offset to,
    math.Random random, {
    required int levels,
    required double amplitude,
  }) {
    // 从一条两点直线开始，后面每一层把它「掰弯」。
    var points = <Offset>[from, to];
    var offset = amplitude;
    for (var level = 0; level < levels; level++) {
      final next = <Offset>[];
      for (var i = 0; i < points.length - 1; i++) {
        final a = points[i];
        final b = points[i + 1];
        next.add(a);
        final dx = b.dx - a.dx;
        final dy = b.dy - a.dy;
        final length = math.sqrt(dx * dx + dy * dy);
        // 退化段（两点几乎重合）不再细分，否则法线方向没有意义。
        if (length > 0.0001) {
          // 单位法线：把中点沿垂直方向推开，而不是随机上下左右，
          // 这样折线才会保持「整体走向不乱、局部锯齿」。
          final nx = -dy / length;
          final ny = dx / length;
          // -offset ~ +offset 均匀分布，正负对称不会让闪电整体偏向一侧。
          final push = (random.nextDouble() * 2 - 1) * offset;
          next.add(
            Offset(a.dx + dx * 0.5 + nx * push, a.dy + dy * 0.5 + ny * push),
          );
        } else {
          next.add(a);
        }
      }
      next.add(points.last);
      points = next;
      // 每层位移衰减到 0.60：细分越密，抖动越小，
      // 否则整条线会退化成随机噪声而不是闪电。
      offset *= 0.60;
    }
    return points;
  }

  /// 把这条闪电画到画布上。
  ///
  /// 深色主题用 plus 混合叠加紫白色辉光；浅色主题改用正常的 srcOver，
  /// 否则纯加色在白色界面上会「消失」。
  void paint(Canvas canvas, Size size, double opacity, {required bool dark}) {
    // 几乎透明或还没布局就什么都不画：省掉一次 Path 构建。
    if (opacity <= 0.01 || size.isEmpty) return;
    // 所有枝杈合成同一条 Path：后面的 3~4 层描边共用这条几何，
    // 相当于同一份数据按不同粗细和模糊各画一遍。
    final path = Path();
    for (final points in paths) {
      if (points.length < 2) continue;
      path.moveTo(points.first.dx * size.width, points.first.dy * size.height);
      for (var i = 1; i < points.length; i++) {
        path.lineTo(points[i].dx * size.width, points[i].dy * size.height);
      }
    }

    // 芯宽随屏宽走（1080 宽时约 1.7px），再夹到 0.9~2.2：
    // 小屏别消失、大屏别变成一条粗棒。
    final coreWidth = (size.width * 0.0016).clamp(0.9, 2.2);

    if (dark) {
      // 最外层：大模糊的紫蓝光晕，只负责「照亮空气」，alpha 压到 0.14。
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = coreWidth * 8
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, coreWidth * 5.5)
          ..blendMode = BlendMode.plus
          ..color = const Color(0xFF6C7BFF).withValues(alpha: 0.14 * opacity),
      );
      // 中层：收窄的淡紫辉光，把散开的光晕收拢成一道可见的光柱。
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = coreWidth * 2.8
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, coreWidth * 2.0)
          ..blendMode = BlendMode.plus
          ..color = const Color(0xFFC7D4FF).withValues(alpha: 0.45 * opacity),
      );
      // 内芯：几乎不透明白线，闪电的「实体」。不模糊，边缘才够锐。
      // 三层都用 plus：深色底上只有加色才亮得起来，等于把光叠进夜景。
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = coreWidth * 0.9
          ..blendMode = BlendMode.plus
          ..color = Colors.white.withValues(alpha: 0.95 * opacity),
      );
    } else {
      // 浅色分支：加色混合在亮底上等于没画，所以全部改普通混合，
      // 靠「紫色柔光 + 宝蓝电弧 + 白芯」三层色相拉出对比。
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = coreWidth * 8
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, coreWidth * 6)
          ..color = const Color(0xFF7E8DFF).withValues(alpha: 0.18 * opacity),
      );
      // 中层：色相更蓝、宽度收到 3.2 倍，把柔光聚成一道电弧。
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = coreWidth * 3.2
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, coreWidth * 2.2)
          ..color = const Color(0xFF6E80FF).withValues(alpha: 0.45 * opacity),
      );
      // 宝蓝电弧 + 细白芯：浅色底上也能看出一道发光的闪电，而不是一条黑缝
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = coreWidth * 2.0
          ..color = const Color(0xFF3D4FE6).withValues(alpha: 0.85 * opacity),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = coreWidth * 0.9
          ..color = const Color(0xFFF2F5FF).withValues(alpha: 0.90 * opacity),
      );
    }
  }
}
