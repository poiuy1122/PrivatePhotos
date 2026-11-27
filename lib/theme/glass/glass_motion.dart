// 液体玻璃的共享时间轴：整个应用只跑一个 Ticker，所有玻璃高光读同一个相位。
//
// 位置：lib/theme/glass/，由 lib/app.dart 在玻璃主题开启时包住 Navigator。
// 为什么不全放在各个 GlassSurface 里：每个面板一个 AnimationController 会
// 同时跑十几个 Ticker，滚动时和图片解码抢主线程；共享一个相位则所有玻璃
// 的流光同步，视觉上更像同一块「液体」。
//
// 只有玻璃主题才创建控制器；关闭时 phase 为 null，玻璃组件退回静态高光。
import 'package:material_ui/material_ui.dart';

/// 当前玻璃高光的相位（0~1 循环）。
///
/// 用 [Animation] 而不是裸 double：玻璃组件可以用 AnimatedBuilder 只重建
/// 高光绘制层，不重建面板内容。
class GlassMotion extends InheritedWidget {
  const GlassMotion({super.key, required this.phase, required super.child});

  /// 循环相位；null 表示没有玻璃主题或动画被关闭
  final Animation<double>? phase;

  /// 取当前相位；非玻璃主题返回 null。
  static Animation<double>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassMotion>()?.phase;

  @override
  bool updateShouldNotify(GlassMotion oldWidget) => phase != oldWidget.phase;
}

/// 液体玻璃的共享时间轴。
///
/// [enabled] 为 false 时不创建 AnimationController，也不建 InheritedWidget
/// 之外的任何东西；玻璃主题关掉后不会留一个空转的 Ticker。
class GlassMotionScope extends StatefulWidget {
  const GlassMotionScope({
    super.key,
    required this.child,
    this.enabled = true,
    this.paused = false,
  });

  final Widget child;

  /// 是否运行循环动画（只有玻璃主题开启时为 true）
  final bool enabled;

  /// 开发者测试的全局暂停；true 时控制器停在当前相位，不销毁，
  /// 恢复后从原处继续。
  final bool paused;

  @override
  State<GlassMotionScope> createState() => _GlassMotionScopeState();
}

class _GlassMotionScopeState extends State<GlassMotionScope>
    with SingleTickerProviderStateMixin {
  /// 26 秒一圈：比呼吸略快、比流动慢，静置时几乎察觉不到在动，
  /// 盯着看又能看到高光在玻璃里游。
  static const Duration _period = Duration(seconds: 26);

  AnimationController? _controller;

  @override
  void initState() {
    super.initState();
    _syncController();
  }

  @override
  void didUpdateWidget(covariant GlassMotionScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled ||
        oldWidget.paused != widget.paused) {
      _syncController();
    }
  }

  @override
  void dispose() {
    // 先停再释放：release 模式下 repeat 的 Future 仍挂在控制器上，
    // 直接 dispose 会在调试模式报「used after dispose」。
    _controller?.dispose();
    super.dispose();
  }

  /// 按开关创建 / 销毁控制器。
  ///
  /// 用 repeat() 而不是 Tween：相位本身没有端点，循环即可；repaint 由
  /// 下游的 AnimatedBuilder 逐帧转发。
  void _syncController() {
    // 主题关闭时彻底释放；主题开着但被测试暂停时只停控制器，
    // 保留当前相位，恢复时不会从 0 重新开始。
    if (!widget.enabled) {
      _controller?.dispose();
      _controller = null;
      return;
    }
    final controller = _controller ??= AnimationController(
      vsync: this,
      duration: _period,
    );
    if (widget.paused) {
      if (controller.isAnimating) controller.stop();
    } else if (!controller.isAnimating) {
      // repeat 会从控制器当前值继续，不会跳回起点。
      controller.repeat();
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassMotion(phase: _controller, child: widget.child);
  }
}
