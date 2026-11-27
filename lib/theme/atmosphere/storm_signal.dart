// 「召唤闪电」的全局信号。
//
// 位置：lib/theme/atmosphere/ 里页面与雨层之间唯一的耦合点。
// 链路：设置页按钮 → requestLightning() 自增 → 常驻的 StormLayer 监听到
// 变化 → 落一道雷。雨层挂在 MaterialApp.builder 里，设置页既拿不到它的
// State，也不需要知道它挂在哪，所以用全局 ValueNotifier 而不是回调逐层
// 下发——设置页只管发信号，不用知道谁在听。
// 计数器只表达「有人按了」：闪电形状、落点、亮度全由雨层自己随机。
import 'package:flutter/foundation.dart';

/// 设置页「召唤闪电」按下的信号。
///
/// `StormLayer` 在全局氛围层里常驻，监听这个自增计数器触发一次落雷；
/// 用全局 ValueNotifier 而不是把回调一层层往下传，也让设置页不需要知道
/// 雨层挂在哪。
///
/// 监听方会自己吞掉不需要的情况：雨层未开启时信号没人接、直接丢弃，
/// 所以调用方不用先判断开关状态。
final ValueNotifier<int> kLightningSignal = ValueNotifier<int>(0);

/// 让雷雨层立刻落一道雷（设置页「召唤闪电」按钮用）。
///
/// 只负责自增计数器：落点、形状、亮度全由雷雨层随机决定。雷雨没开时
/// 信号会被静默忽略，调用方不必判断当前状态。
void requestLightning() {
  // 自增而不是置位：连点两次应该是两道雷，而不是一次。
  kLightningSignal.value++;
}
