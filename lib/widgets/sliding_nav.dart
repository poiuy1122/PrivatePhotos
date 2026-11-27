// 底部导航：只有「图片 / 相册」两个图标入口。普通主题用实心小滑块，
// 玻璃主题下整条变成会折射、会映出上方照片的液态玻璃胶囊。
//
// 由 app.dart 的根 Scaffold 使用，index / onSelected 与上层页面切换联动。
//
// 宽屏（横屏 / 平板 / 分屏 / 桌面窗口，宽 > 高）时整条导航停靠左下角，
// 窄屏回到底部居中；位置变化用 360ms 轻微回弹补间。
//
// 交互：短按页签仍然是立刻切页；按住「滑块当前所在的图标」约 300ms
// 后进入毛虫拖拽——滑块缩小、头端追手、尾端弹性滞后，松手按滑块
// 中心最近的图标自动落页。按另一个图标不会触发拖拽，仍按普通点击处理。
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../theme/glass/glass_tokens.dart';
import 'glass_surface.dart';

///
/// 普通主题：选中项由一个深色小滑块滑动指示，图标颜色做渐变过渡。
/// 玻璃主题：胶囊是真实的背景模糊玻璃，滑块是微渐变 + 细白边的透明
/// 小玻璃；上方照片的倒影会透过整条导航（包括滑块）显出来。
/// 批量选择入口已上移到各页 AppBar，这里不再放按钮。
class SlidingNavBar extends StatefulWidget {
  const SlidingNavBar({
    super.key,
    required this.index,
    required this.onSelected,
  });

  /// 当前选中的页签下标：0 = 图片，1 = 相册
  final int index;

  /// 点击回调，参数是新的页签下标
  final ValueChanged<int> onSelected;

  /// 两个页签的图标对：未选中用 outline，选中用实心
  static const List<({IconData icon, IconData active})> items = [
    (icon: Icons.image_outlined, active: Icons.image_rounded),
    (icon: Icons.photo_album_outlined, active: Icons.photo_album_rounded),
  ];

  // 54 高、圆角取一半：做成胶囊，拇指容易按到
  static const double _barHeight = 54;
  // 滑块比等分格窄一些，滑动时两侧留余量，看得出在移动
  static const double _sliderWidth = 58;
  // 38 高：比整条矮 16px，上下各留 8px 不贴边
  static const double _sliderHeight = 38;
  // 上限 220：平板/横屏时导航条不会被拉成一整条横杠
  static const double _barMaxWidth = 220;
  // 滑块 320ms 跟手，图标颜色单独放慢到 480ms：胶囊先到位，
  // 两枚图标的颜色再慢慢落定，白 / 灰交叉渐变更容易看清。
  static const Duration _sliderMotionDuration = Duration(milliseconds: 320);
  static const Duration _iconMotionDuration = Duration(milliseconds: 480);
  static const Curve _motionCurve = Curves.easeOutCubic;
  // 宽屏停靠动画：360ms，落点越过约 3% 再弹回。比 easeOutBack 的
  // 10% 回弹克制得多，只是一点落定反馈，不会甩出屏幕外。
  static const Duration _dockMotionDuration = Duration(milliseconds: 360);
  static const Curve _dockMotionCurve = Cubic(0.34, 1.30, 0.5, 1.0);

  // 按住多久进入毛虫拖拽。用 300ms 而不是系统长按的 500ms：
  // 两步操作（按、拖）更紧凑，也仍然能和普通点击区分开。
  static const Duration _holdToDragDelay = Duration(milliseconds: 300);
  // 进入拖拽后 170ms 缩小到位；松手 260ms 恢复，比缩小略慢一点，
  // 回弹感更明显。
  static const Duration _dragShrinkDuration = Duration(milliseconds: 170);
  static const Duration _dragRestoreDuration = Duration(milliseconds: 260);
  // 缩小后的身体基准尺寸。头尾拉开的部分会在此之上临时变长、变扁。
  static const double _draggingWidth = 44;
  static const double _draggingHeight = 30;

  @override
  State<SlidingNavBar> createState() => _SlidingNavBarState();
}

/// 只有滑块当前所在页签的长按识别器才进入手势竞技场。
///
/// 另一个页签不能开始拖拽，但仍然完全保留 InkWell 的短按切页；
/// 若在仅激活页签时才动态包一层 RawGestureDetector，换页会改变
/// 图标子树层级，TweenAnimationBuilder 的渐变状态会被重置。
class _ActiveTabLongPressRecognizer extends LongPressGestureRecognizer {
  _ActiveTabLongPressRecognizer({required this.isActiveTab})
    : super(duration: SlidingNavBar._holdToDragDelay);

  final ValueGetter<bool> isActiveTab;

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    return isActiveTab() && super.isPointerAllowed(event);
  }
}

class _SlidingNavBarState extends State<SlidingNavBar>
    with TickerProviderStateMixin {
  // 量取整条可滑动区域的坐标。长按回调给的是全局坐标，换成条内坐标
  // 才能直接驱动滑块；窗口停靠位置变化时也不用另算偏移。
  final GlobalKey _sliderAreaKey = GlobalKey();

  // 0 = 正常尺寸，1 = 缩小后的拖拽尺寸。
  late final AnimationController _shrinkController;
  // 拖拽和落位共用一条 Ticker：头端快、尾端慢的弹簧在每次帧回调里
  // 积分，松手后的回弹也走同一套物理，不会在动画交接处跳一下。
  late final Ticker _motionTicker;

  double _barWidth = SlidingNavBar._barMaxWidth;
  double _pointerX = 0;
  // 头端 / 尾端的中心，不是边缘。两者都用弹簧追手指，刚度不同，
  // 中间画出的胶囊就是会伸长、压扁的毛虫身体。
  double _headX = 0;
  double _tailX = 0;
  double _headVelocity = 0;
  double _tailVelocity = 0;

  bool _dragging = false;
  bool _settling = false;
  int _settleTarget = 0;
  double _settleElapsed = 0;
  Duration _lastTick = Duration.zero;

  // 头端硬一点、尾端软一点：手指移动时头先到，尾像被拖着的身体
  // 慢慢追上；松手时尾端还会轻微过冲再回正。
  static const double _headStiffness = 1200;
  static const double _headDamping = 58;
  static const double _tailStiffness = 420;
  static const double _tailDamping = 30;
  // 固定小步长积分，掉帧时也不会把弹簧积到发散。
  static const double _springStep = 1 / 240;

  @override
  void initState() {
    super.initState();
    _settleTarget = widget.index;
    _shrinkController = AnimationController(
      vsync: this,
      duration: SlidingNavBar._dragShrinkDuration,
      reverseDuration: SlidingNavBar._dragRestoreDuration,
    );
    _motionTicker = createTicker(_onMotionTick);
  }

  @override
  void didUpdateWidget(covariant SlidingNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    // 落位过程中页面被别处（例如另一个手指短按）改掉：让弹簧改追
    // 新页面，而不是继续回到旧目标。
    if (_settling && _settleTarget != widget.index) {
      _settleTarget = widget.index;
      _settleElapsed = 0;
    } else if (_dragging) {
      // 拖拽中页面被外部切换（极少见）：结束这次拖拽，平滑跟到新页。
      _dragging = false;
      _settling = true;
      _settleTarget = widget.index;
      _settleElapsed = 0;
      _shrinkController.reverse();
      _startMotionTicker();
    }
  }

  @override
  void dispose() {
    _motionTicker
      ..stop()
      ..dispose();
    _shrinkController.dispose();
    super.dispose();
  }

  int get _tabCount => SlidingNavBar.items.length;

  double _tabCenter(int index) {
    return (index + 0.5) * _barWidth / _tabCount;
  }

  /// 当前形状的基准宽度：按下缩小时从 58 收到 44，松手再展开。
  double get _baseWidth {
    final t = _shrinkController.value;
    return SlidingNavBar._sliderWidth +
        (SlidingNavBar._draggingWidth - SlidingNavBar._sliderWidth) * t;
  }

  /// 弹簧目标必须给身体的基准宽度留位置，否则缩小后的滑块会顶出胶囊。
  double _clampedTargetX(double x) {
    final half = _baseWidth / 2;
    final maxX = math.max(half, _barWidth - half);
    return x.clamp(half, maxX).toDouble();
  }

  double _barX(Offset globalPosition) {
    final box = _sliderAreaKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return _tabCenter(widget.index);
    return box.globalToLocal(globalPosition).dx;
  }

  void _startDrag(int tabIndex, LongPressStartDetails details) {
    if (!mounted || _dragging || _settling) return;
    if (tabIndex != widget.index) return;

    final center = _tabCenter(widget.index);
    _headX = center;
    _tailX = center;
    _headVelocity = 0;
    _tailVelocity = 0;
    _pointerX = _barX(details.globalPosition);
    _settleElapsed = 0;

    setState(() => _dragging = true);
    _shrinkController.forward();
    _startMotionTicker();
    // 比普通点击重一档：告诉手指「现在抓着滑块」，可以横向拖了。
    HapticFeedback.mediumImpact();
  }

  void _updateDrag(int tabIndex, LongPressMoveUpdateDetails details) {
    if (!_dragging || tabIndex != widget.index) return;
    // 只记位置，不等 setState：Ticker 每帧会读取最新目标并重建。
    _pointerX = _barX(details.globalPosition);
  }

  void _endDrag(int tabIndex, LongPressEndDetails details) {
    if (!_dragging || tabIndex != widget.index) return;
    // 用抬手位置作最后一帧的目标，避免最后几像素被丢掉。
    _pointerX = _barX(details.globalPosition);
    _finishDrag(selectPage: true);
  }

  /// 系统手势打断等取消场景：原地回到当前页，不触发切页。
  void _cancelDrag() {
    if (_dragging) _finishDrag(selectPage: false);
  }

  void _finishDrag({required bool selectPage}) {
    if (!_dragging) return;

    // 落页看「身体中心」，也就是用户眼前这条毛虫的中心；头尾都算，
    // 不只看躲在前面的头端。超过整条胶囊中线就会落到另一页。
    final bodyCenter = (_headX + _tailX) / 2;
    final target = selectPage ? _nearestTab(bodyCenter) : widget.index;

    setState(() {
      _dragging = false;
      _settling = true;
      _settleTarget = target;
      _settleElapsed = 0;
    });
    _shrinkController.reverse();
    _startMotionTicker();

    if (selectPage && target != widget.index) {
      HapticFeedback.selectionClick();
      widget.onSelected(target);
    }
  }

  int _nearestTab(double x) {
    var best = 0;
    var bestDistance = double.infinity;
    for (var i = 0; i < _tabCount; i++) {
      final distance = (x - _tabCenter(i)).abs();
      if (distance < bestDistance) {
        bestDistance = distance;
        best = i;
      }
    }
    return best;
  }

  void _startMotionTicker() {
    if (_motionTicker.isActive) return;
    _lastTick = Duration.zero;
    _motionTicker.start();
  }

  void _onMotionTick(Duration elapsed) {
    if (!mounted) return;
    if (!_dragging && !_settling) {
      _motionTicker.stop();
      return;
    }

    var dt =
        (elapsed - _lastTick).inMicroseconds / Duration.microsecondsPerSecond;
    _lastTick = elapsed;
    // 首帧 elapsed 常为 0；给它一个正常步长，暂停回来也不会一次走太远。
    if (dt <= 0) dt = 1 / 60;
    dt = dt.clamp(0.001, 0.033).toDouble();

    final target = _dragging ? _pointerX : _tabCenter(_settleTarget);
    _stepSprings(target, dt);

    if (_settling) {
      _settleElapsed += dt;
      if (_shrinkController.isDismissed) {
        final goal = _clampedTargetX(_tabCenter(_settleTarget));
        final almostThere =
            (_headX - goal).abs() < 0.35 &&
            (_tailX - goal).abs() < 0.35 &&
            _headVelocity.abs() < 6 &&
            _tailVelocity.abs() < 6;
        // 弹簧偶尔会剩一点极小的余振；800ms 后直接落定，保证 Ticker
        // 一定会停，不会让整个页面一直重绘。
        if (almostThere || _settleElapsed > 0.8) {
          setState(() {
            _headX = goal;
            _tailX = goal;
            _headVelocity = 0;
            _tailVelocity = 0;
            _settling = false;
          });
          _motionTicker.stop();
          return;
        }
      }
    }

    setState(() {});
  }

  void _stepSprings(double targetX, double dt) {
    final target = _clampedTargetX(targetX);
    final half = _baseWidth / 2;
    final minX = half;
    final maxX = math.max(half, _barWidth - half);
    var remaining = dt;

    while (remaining > 0) {
      final step = math.min(remaining, _springStep);

      _headVelocity +=
          (_headStiffness * (target - _headX) - _headDamping * _headVelocity) *
          step;
      _headX += _headVelocity * step;
      _tailVelocity +=
          (_tailStiffness * (target - _tailX) - _tailDamping * _tailVelocity) *
          step;
      _tailX += _tailVelocity * step;

      if (_headX < minX) {
        _headX = minX;
        if (_headVelocity < 0) _headVelocity = 0;
      } else if (_headX > maxX) {
        _headX = maxX;
        if (_headVelocity > 0) _headVelocity = 0;
      }
      if (_tailX < minX) {
        _tailX = minX;
        if (_tailVelocity < 0) _tailVelocity = 0;
      } else if (_tailX > maxX) {
        _tailX = maxX;
        if (_tailVelocity > 0) _tailVelocity = 0;
      }

      remaining -= step;
    }
  }

  /// 把两根弹簧的当前位置画成一个胶囊：头尾中心拉开的距离直接加在
  /// 基准宽度上，横向拉得越长，纵向就压得越扁。玻璃渐变、描边和
  /// 阴影仍由原来的 DecoratedBox 负责，形变不改变材质。
  Rect _activeSliderRect() {
    final t = _shrinkController.value;
    final baseWidth =
        SlidingNavBar._sliderWidth +
        (SlidingNavBar._draggingWidth - SlidingNavBar._sliderWidth) * t;
    final baseHeight =
        SlidingNavBar._sliderHeight +
        (SlidingNavBar._draggingHeight - SlidingNavBar._sliderHeight) * t;
    final stretch = (_headX - _tailX).abs();
    final width = math.min(_barWidth, baseWidth + stretch);
    final height = math.max(22.0, baseHeight - math.min(stretch * 0.10, 4.5));
    final center = (_headX + _tailX) / 2;
    final left = (center - width / 2)
        .clamp(0.0, math.max(0.0, _barWidth - width))
        .toDouble();
    return Rect.fromLTWH(
      left,
      (SlidingNavBar._barHeight - height) / 2,
      width,
      height,
    );
  }

  Widget _buildTab({
    required int tabIndex,
    required Color activeIconColor,
    required Color inactiveIconColor,
    required AppStrings strings,
  }) {
    final selected = tabIndex == widget.index;
    final tab = Semantics(
      button: true,
      selected: selected,
      // 名称按顺序写死，与 items 一一对应
      label: tabIndex == 0 ? strings.photos : strings.albums,
      child: InkWell(
        // 水波纹限制在胶囊内，不溢出圆角
        borderRadius: BorderRadius.circular(SlidingNavBar._barHeight / 2),
        onTap: () {
          // 轻点一次轻微触感，切换页签更有实感
          HapticFeedback.selectionClick();
          widget.onSelected(tabIndex);
        },
        child: Center(
          child: TweenAnimationBuilder<Color?>(
            tween: ColorTween(
              end: selected ? activeIconColor : inactiveIconColor,
            ),
            // 比滑块多走 160ms：胶囊先到位，两枚图标的颜色一进一出，
            // 再慢慢停在新页签的颜色上。
            duration: SlidingNavBar._iconMotionDuration,
            curve: SlidingNavBar._motionCurve,
            builder: (context, value, child) => Icon(
              // 23px：底部导航常见的图标尺寸
              selected
                  ? SlidingNavBar.items[tabIndex].active
                  : SlidingNavBar.items[tabIndex].icon,
              size: 23,
              // 首帧 value 可能为 null，回退到中性色
              color: value ?? inactiveIconColor,
            ),
          ),
        ),
      ),
    );

    // 每个页签都保持同样的子树结构，只在当前页签上启用长按识别器。
    // 这样子切换页签时 Icon 的 TweenAnimationBuilder 不会被重建，
    // 图标颜色仍能连续渐变。
    return Expanded(
      child: RawGestureDetector(
        gestures: <Type, GestureRecognizerFactory>{
          _ActiveTabLongPressRecognizer:
              GestureRecognizerFactoryWithHandlers<
                _ActiveTabLongPressRecognizer
              >(
                () => _ActiveTabLongPressRecognizer(
                  isActiveTab: () => widget.index == tabIndex,
                ),
                (recognizer) {
                  recognizer.onLongPressStart = (details) {
                    _startDrag(tabIndex, details);
                  };
                  recognizer.onLongPressMoveUpdate = (details) {
                    _updateDrag(tabIndex, details);
                  };
                  recognizer.onLongPressEnd = (details) {
                    _endDrag(tabIndex, details);
                  };
                },
              ),
        },
        child: tab,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 宽屏判定跟窗口尺寸走：手机横屏、平板、分屏和桌面窗口都算；
    // 窗口变窄变高后自动滑回底部居中。
    final windowSize = MediaQuery.sizeOf(context);
    final dockLeft = windowSize.width > windowSize.height;
    // 玻璃主题下整条导航变成一块真正的玻璃：底色交给 GlassSurface 的
    // 背景模糊 + 染色，滑块改成半透明白；图标配色与默认主题完全一致，
    // 切换页签时同样从白色 / 近黑色渐变到未选中色。
    final tokens = GlassTokens.maybeOf(context);
    final glass = tokens != null;
    // 深色用近黑面板、浅色用白：都接近但不同于页面底色，靠描边阴影分层
    final surface = isDark ? const Color(0xFF1B1F27) : Colors.white;
    // 选中图标与滑块互为反色：深色下白底黑图，浅色下黑底白图。
    // 玻璃主题沿用同一套图标配色，只把滑块换成半透明玻璃；
    // 颜色过渡仍走下面的 TweenAnimationBuilder（480ms / easeOutCubic）。
    final sliderColor = isDark ? Colors.white : const Color(0xFF111318);
    final activeIconColor = isDark ? const Color(0xFF111318) : Colors.white;
    // 页签数量：布局与滑块位置都按它等分
    final count = SlidingNavBar.items.length;

    // 胶囊内部：滑块 + 两个页签。玻璃与普通主题共用同一套布局，
    // 只有外层容器（模糊底 / 实心胶囊）不同。
    final inner = LayoutBuilder(
      builder: (context, constraints) {
        // 每个页签等分整条宽度
        final barWidth = constraints.maxWidth;
        _barWidth = barWidth;
        final tabWidth = barWidth / count;
        // 平时滑块在所属等分格内水平居中。
        final idleLeft =
            widget.index * tabWidth +
            (tabWidth - SlidingNavBar._sliderWidth) / 2;
        final active = _dragging || _settling;
        final activeRect = active ? _activeSliderRect() : Rect.zero;
        final left = active ? activeRect.left : idleLeft;
        final top = active
            ? activeRect.top
            : (SlidingNavBar._barHeight - SlidingNavBar._sliderHeight) / 2;
        final width = active ? activeRect.width : SlidingNavBar._sliderWidth;
        final height = active ? activeRect.height : SlidingNavBar._sliderHeight;

        return Listener(
          // LongPressGestureRecognizer 被系统取消后不会再回调 end；这里
          // 兜住 PointerCancel，避免滑块永远停在缩小的拖拽态。
          onPointerCancel: (_) => _cancelDrag(),
          child: Stack(
            key: _sliderAreaKey,
            children: [
              AnimatedPositioned(
                // 拖拽 / 落位阶段由弹簧逐帧给值，Duration.zero 保证不
                // 额外加一层 ImplicitlyAnimatedWidget 的补间；普通切页
                // 仍走 320ms / easeOutCubic，与 HomeShell 的 PageView 同步。
                duration: active
                    ? Duration.zero
                    : SlidingNavBar._sliderMotionDuration,
                curve: SlidingNavBar._motionCurve,
                left: left,
                // 滑块在胶囊内垂直居中
                top: top,
                width: width,
                height: height,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    // 玻璃主题下用上亮下暗的微渐变 + 一圈细白边：滑块本身也像
                    // 一小片玻璃，而不是一块盖在模糊底上的实心贴纸。
                    // 染色刻意压得很透：下方的导航胶囊会把上方照片的倒影投进
                    // 来，滑块要能让这层倒影透出去，才像同一块玻璃上的凸起。
                    color: glass ? null : sliderColor,
                    gradient: glass
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: isDark
                                ? [
                                    Colors.white.withValues(alpha: 0.22),
                                    Colors.white.withValues(alpha: 0.07),
                                  ]
                                : [
                                    Colors.white.withValues(alpha: 0.58),
                                    Colors.white.withValues(alpha: 0.26),
                                  ],
                          )
                        : null,
                    border: glass
                        ? Border.all(
                            color: Colors.white.withValues(
                              alpha: isDark ? 0.20 : 0.70,
                            ),
                            width: 0.8,
                          )
                        : null,
                    // 取当前高度一半：缩小的滑块仍是胶囊；拉伸压扁时
                    // 圆角跟着变，头尾不会露出直角。
                    borderRadius: BorderRadius.circular(height / 2),
                    // 自身阴影：与胶囊底分开，看得出是浮起的一层
                    boxShadow: [
                      BoxShadow(
                        // 玻璃下阴影更轻：模糊底本身已经提供了层次
                        color: Colors.black.withValues(
                          alpha: glass ? (isDark ? 0.26 : 0.10) : 0.22,
                        ),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < count; i++)
                    _buildTab(
                      tabIndex: i,
                      activeIconColor: activeIconColor,
                      inactiveIconColor: scheme.onSurfaceVariant,
                      strings: s,
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );

    // 外层胶囊：玻璃主题用 GlassSurface（模糊 + 折射 + 上方倒影 + 渐变
    // 描边 + 流光），其它主题保持原来的实心胶囊。
    final Widget capsule;
    if (glass) {
      capsule = GlassSurface(
        radius: SlidingNavBar._barHeight / 2,
        tint: tokens.navTint,
        blurSigma: tokens.barBlurSigma,
        animated: true,
        // 阴影、静态受光与中央棱镜透镜已按需求去掉，只保留玻璃本身的
        // 模糊、边缘折射、上方倒影、流光与描边。
        // 胶囊最大宽度 220；窄屏上实际可能略窄，按上限算折射强度够用了。
        panelWidth: SlidingNavBar._barMaxWidth,
        // 54px 高的胶囊用 24px 折射带：上下各留出一条平直区，
        // 边缘才会像被磨圆的玻璃，而不是整块背景一起晃动。
        refractEdgeLogical: tokens.refractEdge * 0.4,
        refractStrengthLogical: tokens.refractStrength * 0.8,
        // 上方反射：底栏悬在列表上，把胶囊上方的照片镜像映进来。
        // 0.60 / 0.52：要透过 32% 的染色和 3.5px 模糊还能看见，同时
        // 不压过图标；淡出到胶囊高度的 82%，滑块所在的中上部仍在。
        mirrorAbove: true,
        mirrorStrength: isDark ? 0.52 : 0.60,
        mirrorFade: 0.82,
        // Material 放在玻璃染色层之上：InkWell 的水波纹才不会被模糊底盖住。
        child: Material(
          type: MaterialType.transparency,
          child: SizedBox(height: SlidingNavBar._barHeight, child: inner),
        ),
      );
    } else {
      capsule = Container(
        height: SlidingNavBar._barHeight,
        decoration: BoxDecoration(
          // 97% 不透明：内容从底下滚过时几乎不透，只留一点悬浮感
          color: surface.withValues(alpha: 0.97),
          // 取高度一半，就是胶囊形
          borderRadius: BorderRadius.circular(SlidingNavBar._barHeight / 2),
          border: Border.all(
            // 30% 描边：浅色模式下与页面底色分开
            color: scheme.outlineVariant.withValues(alpha: 0.30),
          ),
          // 深色阴影重(42%)、浅色轻(9%)；blur 24 + 下移 10 形成悬空感
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.09),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: inner,
      );
    }

    return Padding(
      // 左右 24 不贴边；底部 14 避开手势条
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 14),
      // 窄屏居中；宽屏贴左下。AnimatedAlign 让位置变化是一段补间，
      // 旋转屏幕 / 拖动桌面窗口时不会瞬移。
      child: AnimatedAlign(
        alignment: dockLeft ? Alignment.centerLeft : Alignment.center,
        duration: SlidingNavBar._dockMotionDuration,
        curve: SlidingNavBar._dockMotionCurve,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: SlidingNavBar._barMaxWidth,
          ),
          child: capsule,
        ),
      ),
    );
  }
}
