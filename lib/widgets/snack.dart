// 轻提示的统一入口：底部覆盖式浮层，不排队。
//
// 与 ScaffoldMessenger 的 SnackBar 不同：多条提示可以同时存在，新提示
// 压在最上层，旧提示留在后面向上错开一层、只露出一部分边缘，各自按
// 自己的计时器消失。连续操作时看到的是「又发生了一件事」，而不是等上
// 一条播完才轮到下一条。
//
// 取舍：提示是纯展示浮层（IgnorePointer），不拦截点击；需要用户操作的
// 仍然走底部弹层 / 对话框，不在这一层扩展按钮或输入。
import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// 同时最多叠几条：再多就请走最旧的，避免连点后出现一面「卡片墙」。
const int _kMaxVisible = 4;

/// 叠满后最旧一条上飘的距离（相对卡片高度）；与叠层错开比例同一量级。
const double _kOverflowRise = 0.18;

/// 单条提示默认停留多久（与 Material SnackBar 的默认时长一致）。
const Duration _kDefaultDuration = Duration(seconds: 4);

/// 出场 / 退场 / 重新排层的动画时长；退场结束后才真正移除。
const Duration _kTransition = Duration(milliseconds: 220);

/// 显示一条覆盖式底部轻提示。
///
/// 新提示不会挤掉旧提示：旧提示留在屏幕上（最多 [_kMaxVisible] 条），
/// 各自按自己的计时器消失；叠满后再来一条时，最旧的一条向上飘出，
/// 把最上面的层位让给新提示。[duration] 是这一条自己的停留时长。
void showGallerySnack(
  BuildContext context,
  String message, {
  Duration duration = _kDefaultDuration,
}) {
  GallerySnackChannel.of(context)?.show(message, duration: duration);
}

/// 预先取好的轻提示通道。
///
/// 普通场景直接用 [showGallerySnack]；只有在 `await` 之前就要确定「往哪
/// 弹」、而回调返回时页面可能已经销毁的场景（例如加入相册后立刻关闭
/// 本页），才需要先取一个通道。浮层挂在根 Overlay 上，页面关掉后仍能
/// 正常显示。
class GallerySnackChannel {
  GallerySnackChannel._(this._overlay);

  final OverlayState? _overlay;

  /// 取当前上下文所在根 Overlay 的通道；没有 Overlay 时返回 null
  /// （与旧代码 ScaffoldMessenger.maybeOf 的「取不到就安静跳过」一致）。
  static GallerySnackChannel? of(BuildContext context) {
    if (!context.mounted) return null;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    return overlay == null ? null : GallerySnackChannel._(overlay);
  }

  /// 显示一条提示；浮层已经随整棵树销毁时安静跳过。
  void show(String message, {Duration duration = _kDefaultDuration}) {
    final overlay = _overlay;
    if (overlay == null || !overlay.mounted) return;
    _SnackHost.instance.show(overlay, message, duration);
  }
}

/// 一条正在显示（或正在退场）的提示。
class _SnackItem {
  _SnackItem({required this.id, required this.message});

  final int id;
  final String message;

  /// 停留计时器。
  Timer? timer;

  /// 退场动画结束后移除这条提示的计时器。
  Timer? exitTimer;

  bool exiting = false;

  /// 叠满后被迫退场：向上飘出；到点退场仍向下滑出。
  bool exitUp = false;

  /// 当前叠层位置：0 = 最新（最下层），越大越旧、越靠上。
  /// 开始退场时冻结，退场动画从原位置出发。
  int depth = 0;
}

/// 全应用共用的浮层宿主。
///
/// 只维护一份 OverlayEntry：第一条提示出现时插入，最后一条退场后移除；
/// 中途的增删只重建浮层内容，不反复插拔 Overlay。
class _SnackHost extends ChangeNotifier {
  _SnackHost._();

  static final _SnackHost instance = _SnackHost._();

  final List<_SnackItem> _items = <_SnackItem>[];
  OverlayState? _overlay;
  OverlayEntry? _entry;
  int _nextId = 0;

  void show(OverlayState overlay, String message, Duration duration) {
    _attach(overlay);
    // 上限只约束还在计时的提示：正在淡出的旧提示不占名额，也不会把
    // 下一条挤得提前退场。
    final active = _items.where((item) => !item.exiting);
    if (active.length >= _kMaxVisible) {
      // 叠满后再来一条：最旧的一条向上飘出，其余卡片同时上移一层。
      // 不能在这里直接删掉——瞬间移除会让露在最上面的边缘突然消失，
      // 整叠先塌一截再弹回来，看起来像一次跳变。
      _dismiss(active.first, exitUp: true);
    }
    final item = _SnackItem(id: _nextId++, message: message);
    item.timer = Timer(duration, () => _dismiss(item));
    _items.add(item);
    _relayoutDepths();
    notifyListeners();
  }

  void _attach(OverlayState overlay) {
    if (identical(_overlay, overlay) && (_entry?.mounted ?? false)) return;
    // 旧 Overlay 已销毁 / 换了 Navigator：先摘掉旧条目。此时不清理
    // _items，让还活着的提示在新浮层里继续显示。
    if (_entry?.mounted ?? false) {
      _entry!.remove();
    }
    // builder 需要拿到条目自身，才能在销毁时告诉宿主「销毁的是不是
    // 当前这一条」；晚绑定让闭包引用同一个 entry。
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _SnackLayer(host: this, entry: entry),
    );
    _entry = entry;
    _overlay = overlay;
    overlay.insert(entry);
  }

  void _dismiss(_SnackItem item, {bool exitUp = false}) {
    item.timer?.cancel();
    if (item.exiting || !_items.contains(item)) return;
    item.exiting = true;
    item.exitUp = exitUp;
    _relayoutDepths();
    notifyListeners();
    item.exitTimer = Timer(_kTransition, () {
      if (!_items.remove(item)) return;
      notifyListeners();
      if (_items.isEmpty) _removeEntry();
    });
  }

  /// 按「还在显示」的提示从新到旧重排叠层：最新一条 depth 0，越旧越
  /// 靠上。退场中的保持冻结的 depth，动画才能从原位出发；它们被移除
  /// 时也不会让其余卡片再动一次。
  void _relayoutDepths() {
    var depth = 0;
    for (var i = _items.length - 1; i >= 0; i--) {
      final item = _items[i];
      if (item.exiting) continue;
      item.depth = depth++;
    }
  }

  void _removeEntry() {
    _entry?.remove();
    _entry = null;
    _overlay = null;
  }

  /// 浮层随整棵 Overlay 一起被销毁（退出应用 / 测试结束）时清理计时器。
  ///
  /// 只认「当前条目」的销毁：主动替换条目时旧条目的 dispose 会晚一帧，
  /// 不能让它误清掉新条目上的提示。
  void layerDisposed(OverlayEntry entry) {
    if (!identical(entry, _entry)) return;
    for (final item in _items) {
      _cancelTimers(item);
    }
    _items.clear();
    _entry = null;
    _overlay = null;
  }

  static void _cancelTimers(_SnackItem item) {
    item.timer?.cancel();
    item.exitTimer?.cancel();
  }
}

/// 浮层内容：底部对齐的一叠提示，最新的排在最后（Stack 最后绘制在最上）。
class _SnackLayer extends StatefulWidget {
  const _SnackLayer({required this.host, required this.entry});

  final _SnackHost host;
  final OverlayEntry entry;

  @override
  State<_SnackLayer> createState() => _SnackLayerState();
}

class _SnackLayerState extends State<_SnackLayer> {
  @override
  void dispose() {
    widget.host.layerDisposed(widget.entry);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      // 纯展示：不拦截页面上的点击与滑动。
      child: IgnorePointer(
        child: ListenableBuilder(
          listenable: widget.host,
          builder: (context, _) {
            final items = widget.host._items;
            if (items.isEmpty) return const SizedBox.shrink();
            final media = MediaQuery.of(context);
            // 键盘弹起时浮到键盘上方；否则贴住系统手势区。
            final bottom = media.viewInsets.bottom > 0
                ? media.viewInsets.bottom + 8
                : media.viewPadding.bottom + 12;
            final theme = Theme.of(context);
            final snackTheme = theme.snackBarTheme;
            final background =
                snackTheme.backgroundColor ?? theme.colorScheme.inverseSurface;
            final foreground =
                snackTheme.contentTextStyle?.color ??
                theme.colorScheme.onInverseSurface;
            final textStyle =
                snackTheme.contentTextStyle ?? theme.textTheme.bodyMedium;
            final shape =
                snackTheme.shape ??
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));

            return Stack(
              clipBehavior: Clip.none,
              children: [
                for (var i = 0; i < items.length; i++)
                  Positioned(
                    // key 必须挂在 Stack 的直接子节点上：列表中间一条移除
                    // 后，后面的卡片会整体前移一位。若只给 _SnackCard 加
                    // key，Stack 按未加 key 的 Positioned 逐位配对，前移的
                    // 卡片仍会被当成「换了张卡」而重建 State，正在显示的
                    // 提示就会瞬间掉回入场前的透明+下移状态再重新浮上来。
                    key: ValueKey<int>(items[i].id),
                    left: 0,
                    right: 0,
                    bottom: bottom,
                    child: _SnackCard(
                      item: items[i],
                      depth: items[i].depth,
                      background: background,
                      foreground: foreground,
                      textStyle: textStyle,
                      shape: shape,
                      elevation: snackTheme.elevation ?? 6,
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

/// 单条提示卡片：出场从下方滑入，退场淡出下滑；被压住时向上错开、
/// 轻微放大，旧提示的边缘从新提示后面露出来。
class _SnackCard extends StatefulWidget {
  const _SnackCard({
    required this.item,
    required this.depth,
    required this.background,
    required this.foreground,
    required this.textStyle,
    required this.shape,
    required this.elevation,
  });

  final _SnackItem item;

  /// 0 = 最新（压在最上面），1、2… = 被压住的旧提示。
  final int depth;
  final Color background;
  final Color foreground;
  final TextStyle? textStyle;
  final ShapeBorder shape;
  final double elevation;

  @override
  State<_SnackCard> createState() => _SnackCardState();
}

class _SnackCardState extends State<_SnackCard> {
  late bool _shown;

  @override
  void initState() {
    super.initState();
    _shown = false;
    // 首帧先按「未显示」布局，下一帧再切到目标值，隐式动画才有起点。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final hidden = !_shown || widget.item.exiting;
    final floatingOut = widget.item.exiting && widget.item.exitUp;
    final depth = widget.depth.clamp(0, _kMaxVisible - 1);
    // 旧提示向上错开一层（按卡片高度比例），并轻微放大：即使新旧文案
    // 高度差很多，旧提示的左右边缘也会从新提示后面露出来。到点退场时
    // 向下让位；叠满被请走时从原位继续上飘，配合淡出，不塌掉叠层轮廓。
    final resting = -0.16 * depth;
    final dy = floatingOut
        ? resting - _kOverflowRise
        : (hidden ? 0.22 : resting);
    final scale = floatingOut
        ? 1.0 + 0.02 * depth
        : (hidden ? 0.98 : 1.0 + 0.02 * depth);

    return AnimatedSlide(
      offset: Offset(0, dy),
      duration: _kTransition,
      curve: Curves.easeOutCubic,
      child: AnimatedScale(
        scale: scale,
        duration: _kTransition,
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: hidden ? 0.0 : 1.0,
          duration: _kTransition,
          curve: Curves.easeOut,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Material(
                  color: widget.background,
                  elevation: widget.elevation,
                  shape: widget.shape,
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 13,
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        widget.item.message,
                        style: (widget.textStyle ?? const TextStyle()).copyWith(
                          color: widget.foreground,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
