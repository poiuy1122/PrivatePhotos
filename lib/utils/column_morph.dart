// 列数切换的动画骨架：把「当前显示的列数」当成连续小数，网格在相邻两套
// 整数列布局之间逐格插值，得到的就是移动模式里那种「每格滑到新位置」的
// 效果（位置与尺寸同时补间）。
//
// 位置：相册页 / 系统相册页 / 智能整理 / MediaGridView 共用；只负责计时与
// 几何插值，不依赖具体页面。时长与曲线刻意和移动模式的 AnimatedPositioned
// 让位动画保持一致（180ms / easeOutCubic）。
//
// 取舍：不再用「连续列宽 + MaxCrossAxisExtent 反推列数」那套补间——它跨过
// 整数列时会突然多/少一列，位置会跳一下。这里把列数拆成
// 「下取整 / 上取整两套布局 + 比例」，显示值连续变化时，跨过整数的瞬间两套
// 布局完全重合，所以全程没有跳变，也只多算一列布局。
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// 列数切换动画：维护一个连续的「显示列数」并驱动补间。
///
/// 页面把目标整数列数交给 [animateTo]；动画期间的 [columns] 是小数，
/// 由 [columnMorphPair] 拆成相邻两套整数列布局后再插值。
class ColumnMorphController extends ChangeNotifier {
  ColumnMorphController({
    required TickerProvider vsync,
    required int initialColumns,
    this.duration = const Duration(milliseconds: 180),
    this.curve = Curves.easeOutCubic,
  }) : _displayed = initialColumns.toDouble(),
       _target = initialColumns {
    _ticker = AnimationController(vsync: vsync, duration: duration);
    _ticker.addListener(_tick);
    _ticker.addStatusListener(_status);
  }

  /// 单段补间时长；与移动模式的换位动画一致，手指还按在屏上时也跟得上。
  final Duration duration;

  /// 缓动曲线；先快后慢，松手瞬间立刻响应、收尾平稳。
  final Curve curve;

  late final AnimationController _ticker;
  double _displayed;
  int _target;

  /// 本段动画的起点显示值。
  double _start = 0;

  /// 本段动画的缓动进度（0~1），供滚动锚点补偿使用。
  double _progress = 1;

  /// 到达目标列数时回调；页面用它清理按列数缓存的布局。
  VoidCallback? onCompleted;

  /// 当前用于排版的列数；动画中是小数，静止时等于目标整数。
  double get columns => _displayed;

  /// 目标整数列数。
  int get target => _target;

  /// 本段动画的缓动进度（0~1）。静止时为 1。
  double get progress => _progress;

  /// 是否正在播放补间。
  bool get isAnimating => _ticker.isAnimating;

  /// 从当前显示值补到 [columns]。
  ///
  /// 可以在 build 阶段调用：它只会唤醒监听者（AnimatedBuilder 都位于
  /// 当前构建元素的子树里），不会让祖先在构建中变脏。连续捏合时每次都从
  /// 当前小数值重新起一段，不会跳回上一列。
  void animateTo(int columns) {
    if (columns == _target && !_ticker.isAnimating) return;
    _target = columns;
    final settled = columns.toDouble();
    // 已经到位（比如同一帧里两次改成同一个值）就不必再起一段空动画。
    if (_displayed == settled) {
      _ticker.stop();
      _progress = 1;
      return;
    }
    _start = _displayed;
    _progress = 0;
    _ticker.forward(from: 0);
  }

  /// 直接跳到 [columns]，不播放动画；跨分组阈值（8 / 12 列）时用。
  void snapTo(int columns) {
    _target = columns;
    _ticker.stop();
    final settled = columns.toDouble();
    _progress = 1;
    if (_displayed == settled) return;
    _displayed = settled;
    notifyListeners();
  }

  void _tick() {
    // 用同一段缓动同时驱动显示列数和滚动锚点补偿，两者才不会错拍。
    _progress = curve.transform(_ticker.value);
    _displayed = _start + (_target - _start) * _progress;
    notifyListeners();
  }

  void _status(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    // 浮点收尾可能差一点点：不对齐的话页面会一直停在 5.999 列，
    // 退化到补间布局，只为了最后不到一像素的残差。
    final settled = _target.toDouble();
    final changed = _displayed != settled;
    _displayed = settled;
    _progress = 1;
    if (changed) notifyListeners();
    onCompleted?.call();
  }

  @override
  void dispose() {
    _ticker
      ..removeListener(_tick)
      ..removeStatusListener(_status)
      ..dispose();
    super.dispose();
  }
}

/// 把连续列数拆成「相邻两套整数列 + 插值比例」。
class ColumnMorphPair {
  const ColumnMorphPair({
    required this.lower,
    required this.upper,
    required this.fraction,
  });

  /// 下取整列数（已夹在页面区间内）。
  final int lower;

  /// 上取整列数（已夹在页面区间内）。
  final int upper;

  /// 从 [lower] 到 [upper] 的插值比例。
  final double fraction;

  /// 两套布局其实是同一列（静止或刚好落在整数上）。
  bool get isSingle => lower == upper;
}

/// 按页面的列数上下限拆分显示值；越界值先夹住再取整。
ColumnMorphPair columnMorphPair(double columns, {int min = 1, int max = 32}) {
  final safeMin = math.min(min, max);
  final safeMax = math.max(min, max);
  final clamped = columns.clamp(safeMin.toDouble(), safeMax.toDouble());
  final lower = clamped.floor().clamp(safeMin, safeMax);
  final upper = clamped.ceil().clamp(safeMin, safeMax);
  return ColumnMorphPair(
    lower: lower,
    upper: upper,
    // clamped 一定落在 [lower, upper] 内；clamp 只兜浮点边界。
    fraction: (clamped - lower).clamp(0.0, 1.0).toDouble(),
  );
}

/// 在两套相邻整数列布局之间插值。
///
/// [build] 负责按整数列数与可用宽度生成一套布局（正方形网格用
/// [regularGridLayout]，瀑布流可传自己的 SliverGridLayout）。
SliverGridLayout morphGridLayout({
  required double crossAxisExtent,
  required ColumnMorphPair pair,
  required SliverGridLayout Function(int columns, double crossAxisExtent) build,
}) {
  final from = build(pair.lower, crossAxisExtent);
  if (pair.isSingle) return from;
  final to = build(pair.upper, crossAxisExtent);
  return MorphGridLayout(from: from, to: to, t: pair.fraction);
}

/// 等宽（正方形或带固定文字高度）网格在指定列数下的几何。
///
/// 与 `SliverGridDelegateWithFixedCrossAxisCount` 的结果一致，但可以直接
/// 拿到 layout 对象参与插值，不必经过 delegate 的整数列数。
SliverGridRegularTileLayout regularGridLayout({
  required double crossAxisExtent,
  required int columns,
  required double spacing,
  double extraMainAxisExtent = 0,
}) {
  final count = columns.clamp(1, 32);
  final usable = crossAxisExtent - spacing * (count - 1);
  final cell = usable > 0 ? usable / count : 0.0;
  final height = cell + math.max(0, extraMainAxisExtent);
  return SliverGridRegularTileLayout(
    crossAxisCount: count,
    // 下一行起点 = 本行高度 + 行间距
    mainAxisStride: height + spacing,
    crossAxisStride: cell + spacing,
    childMainAxisExtent: height,
    childCrossAxisExtent: cell,
    // 与现有网格一致：从左到右排列。
    reverseCrossAxis: false,
  );
}

/// 逐格插值两套网格几何：位置、尺寸与滚动总长都走同一条 [t]。
class MorphGridLayout extends SliverGridLayout {
  const MorphGridLayout({
    required this.from,
    required this.to,
    required this.t,
  });

  final SliverGridLayout from;
  final SliverGridLayout to;
  final double t;

  double _mix(double a, double b) => a + (b - a) * t;

  @override
  SliverGridGeometry getGeometryForChildIndex(int index) {
    final a = from.getGeometryForChildIndex(index);
    final b = to.getGeometryForChildIndex(index);
    return SliverGridGeometry(
      scrollOffset: _mix(a.scrollOffset, b.scrollOffset),
      crossAxisOffset: _mix(a.crossAxisOffset, b.crossAxisOffset),
      mainAxisExtent: _mix(a.mainAxisExtent, b.mainAxisExtent),
      crossAxisExtent: _mix(a.crossAxisExtent, b.crossAxisExtent),
    );
  }

  @override
  double computeMaxScrollOffset(int childCount) => _mix(
    from.computeMaxScrollOffset(childCount),
    to.computeMaxScrollOffset(childCount),
  );

  // 两套布局的可见区间取并集：任一布局可能露出的子项都要构建，
  // 否则插值过程中会出现「本该滑进来的格子是空的」。
  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) => math.min(
    from.getMinChildIndexForScrollOffset(scrollOffset),
    to.getMinChildIndexForScrollOffset(scrollOffset),
  );

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) => math.max(
    from.getMaxChildIndexForScrollOffset(scrollOffset),
    to.getMaxChildIndexForScrollOffset(scrollOffset),
  );
}

/// 每帧按可用宽度构造插值布局的 grid delegate。
///
/// [signature] 描述这一帧几何的输入（相邻列数、比例、以及会改变布局的
/// 其它字段）。父组件因为滚动、选择态等无关原因重建时，signature 不变就
/// 不重排网格；补间每帧比例都在变，自然每帧重排一次。
class ColumnMorphGridDelegate extends SliverGridDelegate {
  const ColumnMorphGridDelegate({
    required this.layoutFor,
    required this.signature,
  });

  final SliverGridLayout Function(double crossAxisExtent) layoutFor;

  /// 布局输入的等值标记；用 Dart record 即可获得结构相等。
  final Object? signature;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) =>
      layoutFor(constraints.crossAxisExtent);

  @override
  bool shouldRelayout(covariant ColumnMorphGridDelegate oldDelegate) =>
      signature != oldDelegate.signature;
}
