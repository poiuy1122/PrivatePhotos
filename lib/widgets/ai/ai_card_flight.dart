// AI 功能卡收起 / 展开的两个动画零件：布局槽与 Overlay 飞行副本。
//
// 位置：相册页持有 AnimationController（0 = 卡片在位，1 = 收进标题栏图标），
// 把同一条进度同时交给这里和 AiFeatureCard；页面只负责开关状态与 Overlay
// 生命周期。
// 取舍：飞行副本不截屏，而是重新构建一份 AiFeatureCard。Overlay 与页面共用
// Provider / 主题，副本地能跟着索引状态更新；也避开了 RenderRepaintBoundary
// 快照在测试环境里需要真实光栅化的限制。
import 'package:material_ui/material_ui.dart';

/// 收起 / 展开的总时长。标题栏图标与下方网格都按这一条时间轴动。
const Duration kAiCardFlightDuration = Duration(milliseconds: 480);

/// 图标轻弹 + 微光的时长；比飞行短，像「叮」的一下接收。
const Duration kAiCardPulseDuration = Duration(milliseconds: 320);

/// 卡片在位时的布局槽。
///
/// [hidden] 0 = 卡片完整在位，1 = 已收进图标。槽高按进度实时收缩 / 展开，
/// 下方相册网格跟着连续补位；飞行期间真正的卡片用透明度藏起来，屏幕上
/// 只剩 Overlay 里那一个副本，避免出现「原位一张、空中一张」的重影。
class AiCardSlot extends StatelessWidget {
  const AiCardSlot({
    super.key,
    required this.hidden,
    required this.flightActive,
    required this.child,
  });

  /// 隐藏进度（0 = 在位，1 = 收进图标）
  final Animation<double> hidden;

  /// 飞行进行中：卡片本体不可见、不可点，但高度仍随 [hidden] 连续补间。
  final bool flightActive;

  /// 真正的 AI 功能卡
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: hidden,
      // child 只构建一次：每个动画帧只更新高度与透明度。
      child: child,
      builder: (context, child) {
        final visible =
            1 - Curves.easeInOutCubic.transform(hidden.value.clamp(0.0, 1.0));
        return IgnorePointer(
          ignoring: flightActive,
          child: ExcludeSemantics(
            excluding: flightActive,
            child: ClipRect(
              // 顶部对齐：收起时卡片上沿留在原处、下沿向上收，展开时反过来。
              // 下方网格因此只会随着整条内容平移，不会看到卡片在槽里漂移。
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: visible,
                child: Opacity(opacity: flightActive ? 0 : 1, child: child),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 飞向 / 飞离标题栏图标的卡片副本。
///
/// [hidden] 与 [AiCardSlot] 共用：0 时副本正好叠在卡片原位（大小一致），
/// 1 时缩成图标处的一个小点并淡出。收起是 0→1，展开是 1→0，所以同一条
/// 插值天然支持双向；中途反向也只是进度往回走。
class AiCardFlightLayer extends StatelessWidget {
  const AiCardFlightLayer({
    super.key,
    required this.hidden,
    required this.cardRect,
    required this.iconCenter,
    required this.child,
  });

  /// 收进图标时卡片缩到原尺寸的这个比例：到站时只剩一个点。
  static const double _endScale = 0.05;

  /// 隐藏进度（0 = 在卡片原位，1 = 已到图标处）
  final Animation<double> hidden;

  /// 卡片在位时的屏幕矩形；飞行副本的尺寸与起点都由它决定
  final Rect cardRect;

  /// 标题栏 AI 图标的屏幕中心
  final Offset iconCenter;

  /// 卡片副本（[AiFeatureCard] 的 replica 模式）
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      // 副本只是视觉层：不拦截点击，也不让读屏软件把同一张卡片念两遍。
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: hidden,
          // 副本内容只构建一次；逐帧变化的只有外层的位置 / 缩放 / 透明度。
          child: RepaintBoundary(child: child),
          builder: (context, child) {
            final t = hidden.value.clamp(0.0, 1.0);
            // 直线飞行：中心点从卡片中心移向图标中心，两端放缓。
            final center = Offset.lerp(
              cardRect.center,
              iconCenter,
              Curves.easeInOutCubic.transform(t),
            )!;
            // 缩放先快后慢：中段已经明显变小，接近图标时只剩一个点。
            final scale = 1 - (1 - _endScale) * Curves.easeOutQuad.transform(t);
            // 只在最后一段淡出：卡片真正到图标处才消失，而不是缩成一点后
            // 继续贴在那里、等 Overlay 被移除时突然不见。
            final fade = Interval(0.82, 1, curve: Curves.easeIn).transform(t);
            return Stack(
              children: [
                Positioned(
                  left: center.dx - cardRect.width / 2,
                  top: center.dy - cardRect.height / 2,
                  width: cardRect.width,
                  height: cardRect.height,
                  child: Opacity(
                    opacity: 1 - fade,
                    child: Transform.scale(
                      scale: scale,
                      // 围绕卡片中心缩放，缩放中心才和飞行路径重合
                      alignment: Alignment.center,
                      child: ClipRect(
                        // 副本按自然高度布局，内容若在中途变化也不会溢出报错；
                        // 多出来的部分裁掉，静止帧与真卡严丝合缝。
                        child: OverflowBox(
                          alignment: Alignment.topCenter,
                          minWidth: cardRect.width,
                          maxWidth: cardRect.width,
                          minHeight: 0,
                          maxHeight: double.infinity,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
