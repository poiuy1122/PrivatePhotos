// 屏幕右缘的竖向快速滚动条，配合长列表的 ScrollController 使用。
//
// 被图片时间线 / 缩略图网格等长列表页引用，提供「拖到任意位置 + 显示日期
// 气泡」的快速定位。
//
// 关键取舍：完全自绘而不用 Scrollbar —— 需要白色胶囊滑块、按住放大、轨道
// 与气泡随拖动出现；拖动走 jumpTo 而非 animateTo，保证跟手、无延迟。
import 'dart:async';

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 竖向自定义滚动条：
/// * 平时：屏幕右缘一根 8px 的不透明纯白滑块，随滚动淡入，停止 1.2 秒后淡出；
/// * 按住：滑块放大成可拖动的圆角条，同时出现半透明细小长条轨道，可以直接
///   上下拖到任意位置，并在滑块左侧显示当前位置的日期/说明气泡。
class ScrollRail extends StatefulWidget {
  const ScrollRail({
    super.key,
    required this.controller,
    required this.labelAt,
    this.thickness = 8,
  });

  /// 要联动滚动位置的控制器
  final ScrollController controller;

  /// 当前位置的说明文字（如日期），拖动时显示在滑块左侧
  final String Function(double offset) labelAt;

  /// 未按住时的滑块宽度（默认 8px）
  final double thickness;

  @override
  State<ScrollRail> createState() => _ScrollRailState();
}

/// 快速滚动条状态：跟踪列表偏移、拖动进度与淡出计时。
class _ScrollRailState extends State<ScrollRail> {
  /// 当前滚动偏移（已 clamp 到 [0, max]）
  double _offset = 0;

  /// 列表最大可滚动距离；<= 0 表示没得滚，整个组件不画
  double _max = 0;

  /// 视口高度，用来按「内容 / 视口」比例算滑块长度
  double _viewport = 0;

  /// 滚动中或刚滚完的短暂可见态，停止 1.2 秒后回落到不可见
  bool _visible = false;

  /// 是否正按在滑块上拖动；拖动期间不淡出
  bool _dragging = false;

  /// 气泡文案节流：拖动时每帧都去算「顶部是哪个分组」成本太高，
  /// 150ms 刷新一次，肉眼看不出来
  String _label = '';
  DateTime _labelAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 按 _labelAt 节流后再查文案：拖动时每帧都算「顶部是哪个分组」太贵。
  String _labelFor(double offset) {
    final now = DateTime.now();
    if (now.difference(_labelAt) < const Duration(milliseconds: 150)) {
      return _label;
    }
    _labelAt = now;
    _label = widget.labelAt(offset);
    return _label;
  }

  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    // 直接监听传进来的 controller：驱动列表滚动的就是它
    widget.controller.addListener(_onScroll);
    // 首帧才有 layout，拿不到 maxScrollExtent，所以等一帧再同步
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _sync();
        // 同步完必须重建一次，才能按可滚距离决定显不显示
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    // 先取消计时器再摘监听，避免回调落在已销毁的 State 上
    _hideTimer?.cancel();
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    if (!mounted) return;
    _sync();
    setState(() => _visible = true);
    // 每滚一下都重置计时：停止 1.2 秒后才淡出，滚动过程中不闪
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 1200), () {
      // 到点时若正按着滑块，就先不淡出，等松手后重新计时
      if (mounted && !_dragging) setState(() => _visible = false);
    });
  }

  /// 从 controller 读一次位置信息；还没挂上滚动视图时直接跳过。
  void _sync() {
    if (!widget.controller.hasClients) return;
    final position = widget.controller.position;
    _offset = position.pixels.clamp(0.0, position.maxScrollExtent);
    _max = position.maxScrollExtent;
    _viewport = position.viewportDimension;
  }

  /// 当前进度 0~1；没有可滚距离时按 0 处理，避免除零。
  double _fraction() => _max <= 0 ? 0 : (_offset / _max).clamp(0.0, 1.0);

  /// 拖动结束后启动淡出计时；与滚动时用的是同一个 1.2 秒。
  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted && !_dragging) setState(() => _visible = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    // 内容没超出视口：没有可滚距离，整条轨道都不画
    if (_max <= 0) return const SizedBox.shrink();
    // 内容只是稍微超出视口（例如底部留白带来的几十像素滚动空间）时不显示，
    // 否则会在屏幕中间留下一根很短的白色小条，看着像残影。
    // 120px 是绝对下限，6% 是相对下限，任一不满足都隐藏。
    if (_max < 120 || _max < _viewport * 0.06) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 滑块栏限制在屏幕中央偏下：上方避开状态栏 + AppBar，下方留出安全区，
        // 不要顶到标题栏或屏幕最底。
        final media = MediaQuery.of(context);
        // 上方让开标题栏，再多留 8px，别贴着图标下沿。
        // 这里不能再加 kToolbarHeight：body 的 MediaQuery 顶部 padding 已经
        // 表示「标题栏压住的高度」——extendBodyBehindAppBar 时它是完整的
        // 状态栏 + AppBar，普通页面则是 0（body 本来就从标题栏下方开始）。
        final topGap = media.padding.top + 8;
        // 下方让开手势条 / 刘海底，留 12px 呼吸
        final bottomGap = media.padding.bottom + 12;
        // 分屏、小窗时可能算出负数：先夹到 0，下面再判空
        final trackHeight = (constraints.maxHeight - topGap - bottomGap).clamp(
          0.0,
          double.infinity,
        );
        // 没有可用高度（横屏 + 很矮的窗口）就整块不画
        if (trackHeight <= 0) return const SizedBox.shrink();
        // 内容很少时「视口占比」接近 1，滑块会顶满整条轨道；
        // 上限取屏幕高度的 10%，避免小列表里出现一块巨长的白条。
        final screenHeight = MediaQuery.sizeOf(context).height;
        final maxThumb = math.min(trackHeight, screenHeight * 0.1);
        // 长度按「视口 / 内容总高」算比例；下界取 min(28, maxThumb)，
        // 既保证 28px 的最小可拖尺寸，又避免极矮窗口下界大过上界
        final thumbHeight = (_viewport / (_max + _viewport) * trackHeight)
            .clamp(math.min(28.0, maxThumb), maxThumb)
            .toDouble();
        // 进度映射到「滑块能走的剩余行程」，而不是整条轨道
        final top = _fraction() * (trackHeight - thumbHeight);
        // 只在拖动时算文案：静态滚动不出气泡，没必要再查分组
        final label = _dragging ? _labelFor(_offset) : '';
        return Padding(
          padding: EdgeInsets.only(top: topGap, bottom: bottomGap),
          child: SizedBox(
            // 26px 的命中区比 8px 的可见滑块宽，手指更容易按住；
            // 只在该滑动条可见 / 拖动中时参与命中测试。
            width: 26,
            height: trackHeight,
            child: IgnorePointer(
              // 隐藏时不收任何手势：右缘的触碰会正常落到下面的列表，
              // 滑动条只由列表滚动重新唤出，避免「摸到透明条就跳走」。
              ignoring: !_visible && !_dragging,
              child: GestureDetector(
                // opaque：可见区域（含透明留白）都收手势，否则只有
                // 滑块本身能按到
                behavior: HitTestBehavior.opaque,
                onVerticalDragStart: (_) {
                  // 一按住就进入拖动态，不必等手指真的移动
                  setState(() {
                    _dragging = true;
                    _visible = true;
                  });
                },
                onVerticalDragUpdate: (details) {
                  // span 是滑块能移动的距离，按比例把手指位移换成滚动像素；
                  // clamp 到 1 防除零（滑块与轨道等高的极端情况）
                  final span = (trackHeight - thumbHeight).clamp(
                    1.0,
                    double.infinity,
                  );
                  // 位移占比 × 可滚距离 = 要跳到的位置
                  final next = (_offset + details.delta.dy / span * _max).clamp(
                    0.0,
                    _max,
                  );
                  // jumpTo 而不是 animateTo：拖动要跟手，动画追不上手指
                  widget.controller.jumpTo(next);
                },
                onVerticalDragEnd: (_) {
                  // 松手：结束拖动态，随后开始计时淡出
                  setState(() => _dragging = false);
                  _scheduleHide();
                },
                onVerticalDragCancel: () {
                  // 手势被系统打断（来电、切后台）时同样要收尾
                  setState(() => _dragging = false);
                  _scheduleHide();
                },
                child: Stack(
                  // 气泡挂在轨道左侧之外，不裁剪才能完整显示
                  clipBehavior: Clip.none,
                  children: [
                    // 半透明细小长条轨道（按住时出现）
                    Positioned.fill(
                      // 轨道只负责显示，手势统一交给外层容器
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          // 160ms 与滑块放大同步，看起来是一次动作
                          opacity: _dragging ? 1 : 0,
                          duration: const Duration(milliseconds: 160),
                          child: Center(
                            child: Container(
                              // 18px 比放大后的滑块（16px）宽一圈，形成槽位
                              width: 18,
                              height: double.infinity,
                              decoration: BoxDecoration(
                                // 22% 白：深色照片上可见，又不至于成实心杠
                                color: Colors.white.withValues(alpha: 0.22),
                                // 圆角取宽度一半，保持胶囊形
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    // 日期气泡（拖动时显示，挂在滑块左侧）
                    AnimatedPositioned(
                      // 160ms 跟随滑块移动，气泡不会甩在滑块后面
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                      // 距右缘 24：贴在滑块左侧，留一点缝隙
                      right: 24,
                      // -15 约等于气泡高度的一半，让气泡与滑块中心对齐；
                      // 再上下夹一次，滑块贴顶/贴底时气泡不会被裁掉
                      top: (top + thumbHeight / 2 - 15).clamp(
                        2.0,
                        (trackHeight - 34).clamp(2.0, double.infinity),
                      ),
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: _dragging ? 1 : 0,
                          duration: const Duration(milliseconds: 160),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              // 反色底 + onInverseSurface 字：浅色照片上也清楚
                              color: scheme.inverseSurface,
                              // 9px 圆角接近气泡高度一半，看着像圆角标签
                              borderRadius: BorderRadius.circular(9),
                              boxShadow: <BoxShadow>[
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.18),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 11,
                                color: scheme.onInverseSurface,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    // 滑块本体
                    AnimatedPositioned(
                      // 160ms 补位：松手后跳到新位置时有过渡，不硬切
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                      left: 0,
                      right: 0,
                      top: top,
                      height: thumbHeight,
                      // 只做视觉，不参与命中测试（拖动由外层统一处理）
                      child: IgnorePointer(
                        child: Center(
                          child: AnimatedOpacity(
                            opacity: _visible || _dragging ? 1 : 0,
                            // 淡出 200ms 比淡入慢，消失时不显得突然
                            duration: const Duration(milliseconds: 200),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              // 按住时放大到 16px，给出「现在可以拖」的反馈
                              width: _dragging ? 16 : widget.thickness,
                              height: double.infinity,
                              decoration: BoxDecoration(
                                // 纯白滑块在深色照片上对比最强
                                color: Colors.white,
                                // 圆角始终约为宽度的一半，保持胶囊形
                                borderRadius: BorderRadius.circular(
                                  _dragging ? 7 : 4,
                                ),
                                // 极浅阴影：浅色照片上也能看出滑块边缘
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.22),
                                    blurRadius: 3,
                                    // 0.5px 下移：一点悬浮感，不形成明显投影
                                    offset: const Offset(0, 0.5),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
