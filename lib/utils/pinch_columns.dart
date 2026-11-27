// 把「双指捏合改列数」的手势样板收拢成一个类，供各网格页复用。
//
// 位置：页面把 Listener 的 onPointerDown / onPointerMove / onPointerUp 直
// 接转给这里；它依赖 app_state.dart 的手势锁（进入捏合后锁住外层滚动）和
// pinch.dart 的换算函数，自身不碰任何 Widget 状态。
//
// 取舍：只在「手指全部抬起」时解锁，而不是松一根就解锁——否则换手继续捏
// 的瞬间，PageView 会抢走滑动、正在进行的捏合直接断掉。
import 'package:flutter/gestures.dart';

import 'app_state.dart';
import 'pinch.dart';

/// 双指捏合改列数的通用手势助手。
///
/// 四个网格页面（时间线 / 相册页 / 相册内 / 系统相册弹层）原先各写一份
/// 「记录指针 → 第二指落下上锁 → 换算列数 → 全部抬起才解锁」的样板，
/// 这里收拢成一处，行为与原实现完全一致：
///
/// * 第二根手指落下的瞬间置位 [kPinchLock]，外层滚动切到
///   `NeverScrollableScrollPhysics`，正在进行的滚动 / 翻页 / 刷选立刻让路；
/// * 松一根手指不解锁（还剩手指在屏上时保持锁定），全部抬起才恢复；
/// * 列数以「第二指落下那一刻的列数」为基准，由 `pinchColumnCount` 换算。
class PinchColumnGesture {
  PinchColumnGesture({
    required this.current,
    required this.apply,
    required this.min,
    required this.max,
    this.maxOverride,
  });

  /// 读取当前列数（作为捏合基准）
  ///
  /// 用回调而不是直接传 int：捏合过程中列数一直在变，基准必须是「第二指
  /// 落下那一刻」的值，只能由页面在需要时现取。
  final int Function() current;

  /// 应用新列数（本类已先比对过 [current]，只在真的变化时才会调到这里）
  final void Function(int columns) apply;

  /// 允许的列数区间
  final int min;
  final int max;

  /// 可选的动态上限，非 null 时优先于 [max]。
  ///
  /// 编辑 / 移动模式期间页面返回 6，捏合换算就直接封在 6 列以内；
  /// 退出模式后返回 [max]，恢复原来的 2~16 列。必须动态取值：手势实例
  /// 是 late final，只构造一次，不能把进入模式那一刻的上限存死。
  final int Function()? maxOverride;

  // 指针与基准都放在 tracker 里，这里只记「是否已真正进入改列数状态」。
  final PinchTracker _tracker = PinchTracker();
  bool _engaged = false;
  int _startColumns = 0;

  /// 两指间距变化超过这个比例才真正进入「改列数」手势。
  ///
  /// 之前第二根手指一落下就上锁并改列数，长按时手掌/另一根手指误触也会把
  /// 列数捏掉（9→6）并抢走长按；现在要求真正张开/捏合 ≥2% 才生效。
  static const double _engageFraction = 0.02;

  /// 是否有两根及以上手指按在屏上
  bool get active => _tracker.active;

  /// 当前按在屏上的手指数。
  ///
  /// 页面判断长按要不要让路时用：只要本次手势出现过第二根手指，就要一直
  /// 压到所有手指抬起，而不能只看「此刻是否还有两根」。
  int get pointerCount => _tracker.pointerCount;

  void down(PointerDownEvent event) {
    _tracker.down(event);
    // 第一根手指落下时不做任何事：单指是滚动 / 点击，不该有捏合语义。
    if (!_tracker.active) return;
    // 基准列数在第二指落下时记，但此时**不上锁**：等间距真的变化了再进入手势，
    // 避免「长按 + 误触第二指」被当成捏合。
    _startColumns = current();
  }

  void move(PointerMoveEvent event) {
    final scale = _tracker.move(event);
    if (scale == null) return;
    if (!_engaged) {
      // 先过 2% 的进入阈值，过了才上锁。上锁放在这里而不是 down()，
      // 是为了让长按菜单、拖拽选中等单指手势有完整的存活机会。
      if ((scale - 1).abs() < _engageFraction) return;
      _engaged = true;
      holdPinchLock();
    }
    final next = pinchColumnCount(
      startColumns: _startColumns.toDouble(),
      scale: scale,
      min: min,
      // 编辑 / 移动模式下页面会把上限压到 6，捏合不会再把列数放大
      max: maxOverride?.call() ?? max,
    );
    // 先和当前值比对再 apply：一帧里可能来好几个 move 事件，换算结果却在
    // 同一列，重复 apply 会让页面无谓地重建网格。
    if (next != current()) apply(next);
  }

  void up(PointerEvent event) {
    _tracker.up(event.pointer);
    if (_tracker.pointerCount > 0) return; // 还有手指在屏幕上，保持锁定
    // 没真正进入过手势（只是两根手指点了下）就不用解锁，避免误放锁。
    if (!_engaged) return;
    _engaged = false;
    releasePinchLock();
  }
}
