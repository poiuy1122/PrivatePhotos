// App 级的手势互斥锁：谁上锁，谁的单指手势就先让路。
//
// 位置：写入方在各页的指针回调里（网格批量选择、查看器底部拖动、捏合换
// 列），读取方在壳层与网格里监听——比如 home_shell.dart 把 kSwipeLock 与
// kPinchLock 合并后决定 PageView 的 physics。
//
// 取舍：用全局 ValueNotifier 而不是 Provider/InheritedWidget，因为写入发生
// 在原始指针回调中，需要「赋个值立刻生效」；而且这些状态跨页面层级，没有
// 共同的祖先可以往下传。
import 'dart:async';

import 'package:flutter/foundation.dart';

/// 批量选择时锁住外层 PageView 的左右滑动，避免「滑动选择」被页面切换抢走。
///
/// 只表示「锁没锁」、不区分来源；退出选择模式的一方负责复位，否则整个 App
/// 的横向翻页会一直是死的。
final ValueNotifier<bool> kSwipeLock = ValueNotifier<bool>(false);

/// 视频页在底部时长区按下时锁住 PageView 的左右翻页，避免拖动进度顺带切到
/// 下一项。
///
/// 和 [kSwipeLock] 分开而不是共用一个：两者可能同时成立，共用一个的话
/// 任一方解锁就会把另一方的锁一起放掉。
final ValueNotifier<bool> kViewerBottomLock = ValueNotifier<bool>(false);

/// 看图页是否正在自己绘制氛围层。
///
/// 写入方是 lib/pages/viewer_page.dart 的 initState / dispose，读取方是
/// lib/app.dart 的 builder：为 true 时全局氛围层让位，看图页改为把同一套
/// 雪 / 月光 / 雷雨画在照片、视频之下——粒子只出现在没有内容的背景里，
/// 不会盖住画面；顶部详情栏是半透明的，效果仍能从栏后透出。
///
/// 用全局 ValueNotifier 而不是路由回调：氛围层包在 Navigator 外面，拿不到
/// 当前路由；而且切换要及时，不适合等一帧后再走 InheritedWidget。
final ValueNotifier<bool> kViewerAtmosphereSuppressed = ValueNotifier<bool>(
  false,
);

/// 开发者测试用：暂停全部氛围动画。
///
/// 写入方是开发者页的「暂停动画」开关，读取方是氛围层与玻璃层：
/// 雪、月光、雷雨与玻璃流光都会停在当前相位，恢复后从原处继续。
/// 只影响动画本身，不冻结视频播放、页面转场与信息栏自动隐藏。
///
/// 会话级状态而不是写进 index.json：这是测试开关，重启应用后自动恢复动画，
/// 避免误开后让整个应用看起来「卡住了」。
final ValueNotifier<bool> kAtmospherePaused = ValueNotifier<bool>(false);

/// 双指操作（捏合缩放）期间为 true：网格刷选、亮度/音量、进度拖动、
/// 左右翻页、上下滚动等单指手势全部让路，保证「检测到双指就只做捏合」。
///
/// 它比其他两把锁多一层「延迟释放」，见 [releasePinchLock]。
final ValueNotifier<bool> kPinchLock = ValueNotifier<bool>(false);

// 全局只留一个定时器：hold / release 可能交错触发（换手继续捏），
// 只保留最后一次释放就够了，多了会互相取消不掉。
Timer? _pinchReleaseTimer;

/// 第二根手指落下时调用：立刻上锁，并取消尚未触发的释放。
///
/// 取消 pending 的 release 是关键：否则上一次捏合排的 250ms 定时器会在
/// 这次捏合中途把锁放掉，滚动就会插进来。
void holdPinchLock() {
  _pinchReleaseTimer?.cancel();
  _pinchReleaseTimer = null;
  // 显式判一下，不依赖 ValueNotifier 内部的相等性短路，语义更直白。
  if (!kPinchLock.value) kPinchLock.value = true;
}

/// 所有手指抬起后调用：延迟释放，避免收尾那一两帧仍被当成翻页/滚动。
///
/// 250ms 是经验值：抬指后系统还会补发少量 up / cancel 事件，惯性滚动也在
/// 这一瞬间起步；立刻解锁的话，残余位移会被识别成翻页。取值再大则手感
/// 发黏——松手后要等半秒才能滑动。
void releasePinchLock({Duration delay = const Duration(milliseconds: 250)}) {
  _pinchReleaseTimer?.cancel();
  _pinchReleaseTimer = Timer(delay, () {
    _pinchReleaseTimer = null;
    kPinchLock.value = false;
  });
}
