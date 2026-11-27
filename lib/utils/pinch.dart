// 双指捏合换列的纯逻辑：缩放比例 → 列数换算，以及原始指针级跟踪器。
//
// 位置：同目录 pinch_columns.dart 的 PinchColumnGesture 在 Listener 回调
// 里驱动它，换算结果决定网格列数（媒体页、相册页、时间线等网格页复用）。
// 不依赖任何 Widget，既能单独测试，也不会和滚动去抢手势竞技场。
//
// 取舍：不用 ScaleGestureRecognizer（原因见 PinchTracker 的类注释）；
// 换算用幂函数而不是线性，捏合幅度小时不会一捏就跳好几列。
import 'dart:math' as math;

import 'package:flutter/gestures.dart';

/// 双指缩放 → 列数的换算。
///
/// 手势判定刻意做得宽松一些：
/// * 不要求两个手指「严格对称」，`ScaleGestureRecognizer` 只要检测到两指
///   间距变化就会回调；
/// * 用 [sensitivity] 放大缩放幅度，捏合 4% 左右就能跨一列（4 列起步时）；
/// * 结果按 `round()` 取整并夹在 [min]–[max] 之间，来回捏合不会抖动。
///
/// 这里只做数学换算，不碰状态：调用方把「开始捏合时的列数」当
/// [startColumns]，把当前两指间距比当 [scale]，即可得到这一帧该显示的列数。
int pinchColumnCount({
  required double startColumns,
  required double scale,
  required int min,
  required int max,
  // 3.6 是试出来的手感系数：在 4 列基准下，两指收拢 4% 约等于多出一列；
  // 系数再小则要捏很久才动一列，再大则轻轻一抖就跳两列。
  double sensitivity = 3.6,
}) {
  // 先归一化上下界：调用方传反了（min > max）也不至于让 clamp 抛异常。
  final safeMin = math.min(min, max);
  final safeMax = math.max(min, max);
  // startColumns 是 double：捏合过程中可能是插值/动画中的中间值。
  // <= 0 说明这一刻还没算出来，退回下界，避免算出 0 列或负列。
  final base = startColumns <= 0 ? safeMin.toDouble() : startColumns;
  // 间距瞬间归零（手指重合、或事件流里 distance 被算成 0）时 scale 可能是
  // 0 甚至负数，1/scale 会爆成 Infinity，这里直接保持原列数。
  if (scale <= 0.01) return base.round().clamp(safeMin, safeMax);
  // 几乎没有死区：只有 ±0.5% 以内（纯手抖级别）才忽略，稍一捏合就会换列
  if ((scale - 1).abs() < 0.005) return base.round().clamp(safeMin, safeMax);
  // 取倒数：捏拢（scale < 1）要显示更多列，放大（scale > 1）要更少列。
  final factor = math.pow(1 / scale, sensitivity).toDouble();
  return (base * factor).round().clamp(safeMin, safeMax);
}

/// 原始指针级的双指捏合跟踪器。
///
/// 不用 `ScaleGestureRecognizer`：它在手势竞技场里可能输给已经开始滚动的
/// 单指手势，导致「捏合总被打断」。改成在 `Listener` 里自己记录每个指针，
/// 第二个手指一落下就由页面置位 `kPinchLock`（配合
/// `NeverScrollableScrollPhysics` 立刻取消正在进行的滚动），缩放比例由
/// 两指间距直接算出，优先级绝对最高。
class PinchTracker {
  // 按 pointer id 存位置：抬指顺序不确定，id 是唯一可靠的键；
  // 用 List 还得处理「抬起的是哪一根」。
  final Map<int, Offset> _pointers = <int, Offset>{};

  // 基准间距：第二指落下的那一刻锁定，之后不再更新。
  // 若每次 move 都更新，比例会永远是 1，捏合完全失效。
  double _startDistance = 0;

  /// 当前按住的指针数
  int get pointerCount => _pointers.length;

  /// 是否有两指同时在屏（页面据此决定要不要上捏合锁）
  bool get active => _pointers.length >= 2;

  /// 指针落下；第二个手指落下时重置基准距离
  ///
  /// 只有「刚好凑到 2 根」时才记基准：第三根手指落下时不重置，否则基准
  /// 会被第三根带着跳，列数在手背上抖一下。
  void down(PointerEvent event) {
    _pointers[event.pointer] = event.position;
    if (_pointers.length == 2) _startDistance = _distance();
  }

  /// 指针移动；返回当前相对基准的缩放比例（不足两指时返回 null）
  ///
  /// 只更新已经在册的指针：Listener 也会转发 hover / 其他设备的移动事件，
  /// 直接写入会让 `_pointers` 多出从没按下过的 id，进而把基准距离算歪。
  /// 返回 scale 而不是 void，调用方拿到就能立刻换算列数，省一次取 getter。
  double? move(PointerEvent event) {
    if (_pointers.containsKey(event.pointer)) {
      _pointers[event.pointer] = event.position;
    }
    return scale;
  }

  /// 当前缩放比例（两指间距 / 基准间距）
  ///
  /// 每次都是「当前间距 / 基准间距」的累计比值，而不是逐帧增量：
  /// 丢帧、或事件被合并时，累计值不会漂移，列数就不会慢慢跑偏。
  double? get scale {
    if (_pointers.length < 2 || _startDistance <= 0) return null;
    final distance = _distance();
    if (distance <= 0) return null;
    return distance / _startDistance;
  }

  /// 指针抬起/取消；不足两指时清掉基准距离
  ///
  /// 不清的话，下次两指落下若没走 [down] 的重置分支（比如第二指正好是
  /// 之前残留的 id），就会拿一个过期的基准算出离谱的比例。
  void up(int pointer) {
    _pointers.remove(pointer);
    if (_pointers.length < 2) _startDistance = 0;
  }

  // 只取前两根手指算间距：本地网格最多也就用到双指，第三指没有语义，
  // 混进来反而会让基准距离忽大忽小。
  double _distance() {
    final points = _pointers.values.toList(growable: false);
    if (points.length < 2) return 0;
    return (points[0] - points[1]).distance;
  }
}
