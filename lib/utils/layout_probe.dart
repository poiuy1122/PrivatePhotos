// 布局探针：从 GlobalKey 取渲染盒的屏幕坐标 / 尺寸，拿不到就返回 null。
//
// 位置：网格与相册页在「长按拖选的命中判定」「飞入动画的起止点」这类地方
// 调用，只做防御式封装，不持有任何状态。
//
// 取舍：全部返回可空值而不是抛异常——调用点都在帧回调 / 手势回调里，那里
// 抛出去会变成全局报错，而「这一帧还没布局好」本来是可预期的正常情况。
import 'package:flutter/widgets.dart';

/// 安全地取某个 GlobalKey 对应渲染盒的屏幕坐标。
///
/// 页面切换、底部弹层弹出、以及删除后的 post-frame 回调里，祖先链（例如
/// 路由的 [FractionalTranslation]）可能还没完成布局，此时直接调用
/// `localToGlobal` 会抛 `Bad state: RenderBox was not laid out`。这里统一
/// 吞掉这类异常并返回 null，调用方按「这一帧取不到」处理即可。
Offset? safeGlobalOffset(GlobalKey key) {
  final object = key.currentContext?.findRenderObject();
  // 三重前置判断，任何一条不成立都说明这一帧没有可靠的几何信息：
  // * is! RenderBox：key 挂在了 sliver / 非盒模型节点上，取不到 size；
  // * !attached：页面已经 pop / dispose，渲染对象从树上摘掉了；
  // * !hasSize：还没 layout，此刻的 size 是 0x0，算出来的坐标全是错的。
  if (object is! RenderBox || !object.attached || !object.hasSize) return null;
  try {
    return object.localToGlobal(Offset.zero);
  } catch (_) {
    // localToGlobal 要沿祖先链逐层做变换，任一祖先未布局就会抛。这类异常
    // 在路由过渡动画期间是常态，静默返回 null 比让调用方自己包 try 干净。
    return null;
  }
}

/// 同上，取尺寸（拿不到就返回 null）。
///
/// 和 [safeGlobalOffset] 不同，这里不需要 try：`hasSize` 已经排除了未布局
/// 的情况，`size` 是本地字段，不会再抛。
Size? safeSize(GlobalKey key) {
  final object = key.currentContext?.findRenderObject();
  if (object is! RenderBox || !object.attached || !object.hasSize) return null;
  return object.size;
}

/// 同上，取自身坐标系里的矩形（拿不到就返回 null）。
///
/// 返回的矩形用「左上角屏幕坐标 + 自身尺寸」拼成，正好覆盖命中判定要用的
/// 那块屏幕区域；坐标和尺寸必须来自同一次取值，所以不能拆成两次调用。
Rect? safeGlobalRect(GlobalKey key) {
  final object = key.currentContext?.findRenderObject();
  if (object is! RenderBox || !object.attached || !object.hasSize) return null;
  try {
    final offset = object.localToGlobal(Offset.zero);
    // `&` 是 Offset 与 Size 拼 Rect 的语法糖：左上角 + 尺寸。
    return offset & object.size;
  } catch (_) {
    return null;
  }
}
