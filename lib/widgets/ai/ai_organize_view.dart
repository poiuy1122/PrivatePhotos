// 智能整理的连续分组网格：每组独占若干整行，组间一条细分隔线。
//
// 与其它 AI 结果网格的区别：
// * 不按日期分组，也不显示分组表头——组的含义来自聚类，靠「连续铺满的
//   整行 + 组间分隔线」表达；
// * 每个组是一个独立的 SliverGrid，末行不满时下一组会另起一行，分隔线
//   才是真正的组边界（不会出现一行里横跨两组）；
// * 同一媒体允许出现在不同组里（视频多帧可能命中多个组），所以格子 key
//   必须带上组下标，不能只用媒体 id；选择集合仍按媒体 id 记录，因此任一
//   出现被选中时，它在别的组里的出现也会同时高亮。
//
// 手势与 MediaGridView 完全一致：
// * 浏览态长按缩略图进入编辑态并选中该项，继续横滑即可区间刷选；
// * 编辑态按住横向拖动刷选、纵向拖动仍是滚动，靠近上下边缘自动滚动；
// * 编辑态点击右上角勾选热区切换选中，点其余区域仍打开查看器；
// * 双指捏合改列数，编辑态上限锁在 6 列。
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/media_item.dart';
import '../../services/ai/embedding_gemma_service.dart';
import '../../services/gallery_repository.dart';
import '../../utils/viewer_transition.dart';
import '../../utils/app_state.dart';
import '../../utils/column_morph.dart';
import '../../utils/formatters.dart';
import '../../utils/layout_probe.dart';
import '../../utils/pinch_columns.dart';
import '../media_thumbnail.dart';

/// 智能整理的分组网格。
class AiOrganizeView extends StatefulWidget {
  const AiOrganizeView({
    super.key,
    required this.groups,
    this.selectionMode = false,
    this.selectedIds = const <String>{},
    this.onTapItem,
    this.onSelectionToggle,
    this.onLongPress,
    this.onBrushSelect,
    this.onBrushDeselect,
    this.bottomPadding = 28,
  });

  /// 分组列表，顺序即页面上的分组顺序。
  final List<AiPhotoCluster> groups;

  /// 编辑态（批量选择）是否开启。
  final bool selectionMode;

  /// 编辑态下已选中的媒体 id；同一 id 的多处出现会一起高亮。
  final Set<String> selectedIds;

  /// 点某一项（勾选热区之外）：参数是所在分组、组内下标与该格的唯一
  /// Hero tag，页面据此打开查看器；编辑态下也同样生效。
  final void Function(AiPhotoCluster group, int index, String heroTag)?
  onTapItem;

  /// 编辑态点右上角勾选热区：切换该项选中。
  final ValueChanged<MediaItem>? onSelectionToggle;

  /// 长按某一项：进入编辑态并选中。
  final ValueChanged<MediaItem>? onLongPress;

  /// 长按后横向滑动经过的项：只加不减 / 只减不加。
  final ValueChanged<MediaItem>? onBrushSelect;
  final ValueChanged<MediaItem>? onBrushDeselect;

  /// 底部留白。
  final double bottomPadding;

  @override
  State<AiOrganizeView> createState() => _AiOrganizeViewState();
}

/// 扁平化后的一个格子位置：刷选按分组顺序跨组推进。
class _OrganizeOccurrence {
  const _OrganizeOccurrence({required this.item, required this.key});

  final MediaItem item;

  /// 每个「出现」一个 GlobalKey：同一媒体在不同组里的两格必须互不冲突。
  final GlobalKey key;
}

class _AiOrganizeViewState extends State<AiOrganizeView>
    with SingleTickerProviderStateMixin {
  /// 1dp 缝隙：与其它网格一致。
  static const double _spacing = 1;

  /// 本视图实例的 Hero 作用域。
  ///
  /// 同一媒体可以出现在多个组，tag 本身已经带出现序号；再加一层视图
  /// 作用域，避免整理页 / 相册相似页堆叠时不同路由的同名格子误配对。
  late final String _heroScope = 'ai-organize-${_heroScopeSeed++}';
  static int _heroScopeSeed = 0;

  /// 列数切换动画：显示值可以带小数，各组在相邻两套整数列布局间插值。
  /// 目标列数跟着仓库走（与图片页共用同一份偏好）。
  late final ColumnMorphController _columnMorph;

  @override
  void initState() {
    super.initState();
    _columnMorph = ColumnMorphController(
      vsync: this,
      initialColumns: context.read<GalleryRepository>().columns,
    );
  }

  /// 刷选与边缘自动滚动共用的滚动控制器。
  final ScrollController _controller = ScrollController();

  /// 整个滚动区的屏幕矩形基准（边缘自动滚动 / 命中判定用）。
  final GlobalKey _viewportKey = GlobalKey();

  /// 双指捏合改列数；编辑态上限锁在 6，与图片页 / 其它 AI 页一致。
  late final PinchColumnGesture _pinch = PinchColumnGesture(
    current: () => context.read<GalleryRepository>().columns,
    apply: (columns) => context.read<GalleryRepository>().setColumns(columns),
    min: GalleryRepository.minColumns,
    max: GalleryRepository.maxColumns,
    maxOverride: () => widget.selectionMode
        ? GalleryRepository.maxEditColumns
        : GalleryRepository.maxColumns,
  );

  /// 本次 build 的扁平格子序列：刷选范围按它计算，跨组连续。
  List<_OrganizeOccurrence> _occurrences = const <_OrganizeOccurrence>[];

  /// 每个「组下标 + 组内下标 + 媒体 id」对应的 GlobalKey。
  ///
  /// 用位置 + id 作键：分组重排时旧 key 被清掉，不会无限增长；同一媒体
  /// 在不同组里的两格是不同的 key，不会被 Flutter 判成重复。
  final Map<String, GlobalKey> _cellKeys = <String, GlobalKey>{};

  // ---------------- 刷选状态 ----------------

  /// 当前同时按下的手指数：>=2 即视为双指操作，刷选立刻让路给缩放。
  int _activePointers = 0;

  /// 本次手势期间出现过第二根手指：抬手时要补一次解锁。
  bool _hadPinch = false;

  /// 仍可能演变成刷选（已按下、还没定轴）。
  bool _dragCandidate = false;

  /// 轴锁结果：'h' = 刷选，'v' / 'x' = 这一手势交还给滚动，null = 还没定。
  String? _dragAxis;

  /// 按下点与最新点（全局坐标）。
  Offset _dragStart = Offset.zero;
  Offset _dragCurrent = Offset.zero;

  /// 本次刷选是「反向取消」：按下时起点已选中，则整段改为取消选中。
  bool _deselecting = false;

  /// 按下瞬间命中的项与它所在的扁平下标。
  ///
  /// 长按会先把这一项选中，事后再看 selectedIds 已经变了，所以取消 /
  /// 选中方向必须用按下那一刻的快照来判断。
  MediaItem? _pressItemAtDown;
  int? _pressOccurrenceIndex;

  /// 按下瞬间的选中集合快照：区间收缩时靠它把每一项还原成原来的状态。
  Set<String> _selectedAtDown = <String>{};

  /// 刷选锚点的屏幕坐标；格子被回收、下标失效时用它重新定位。
  Offset? _sweepAnchorPoint;

  /// 按下那一刻命中的扁平下标（滚动后格子可能被回收，不能靠坐标反查）。
  int? _sweepAnchorIndex;

  /// 按下那一刻是否已经在编辑态里（编辑态直接拖动即可刷选）。
  bool _selectModeAtDown = false;

  /// 本轮刷选已经回调过的媒体 id：避免同一项被重复 select/deselect。
  ///
  /// 按 id 而不是按格子下标记录：同一媒体跨组出现时，只要任何一个出现
  /// 仍在区间里，就不应该被还原；这样「一个被选中 = 全部被选中」。
  final Set<String> _sweepApplied = <String>{};

  /// 上一次刷选命中的扁平下标：同一格里移动时不必重复计算。
  int? _lastSweepIndex;

  /// 刷选中置 true：滚动区据此换成 NeverScrollable，横向拖动不会顺手滚列表。
  final ValueNotifier<bool> _selectLock = ValueNotifier<bool>(false);

  /// 边缘自动滚动的定时器；null 表示当前没有在自动滚动。
  Timer? _autoScroll;

  /// 自动滚动每帧的位移（带符号，负值向上）。
  double _scrollStep = 0;

  @override
  void dispose() {
    _autoScroll?.cancel();
    _selectLock.dispose();
    _controller.dispose();
    _columnMorph.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // watch：捏合或设置里改列数后，分组网格立即按新列数重排。
    final repo = context.watch<GalleryRepository>();
    final columns = repo.columns;
    // 目标列数一有变化就起一段补间；普通重建不会重播。
    _columnMorph.animateTo(columns);

    // 先扁平化：格子 key、刷选顺序、命中判定共用同一份列表。
    _occurrences = _flatten();
    final slivers = <Widget>[];
    var occurrenceStart = 0;
    for (var g = 0; g < widget.groups.length; g++) {
      final group = widget.groups[g];
      slivers.add(_buildGroup(context, group, occurrenceStart));
      occurrenceStart += group.items.length;
      // 最后一组后面不画分隔线；底部留白负责收尾。
      if (g < widget.groups.length - 1) {
        slivers.add(const _GroupDivider());
      }
    }
    slivers.add(
      SliverToBoxAdapter(child: SizedBox(height: widget.bottomPadding)),
    );

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _pinch.down,
      onPointerMove: _pinch.move,
      onPointerUp: _pinch.up,
      onPointerCancel: _pinch.up,
      child: Listener(
        // 刷选监听在内层：捏合锁优先于刷选。
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointerDown,
        onPointerMove: _onPointerMove,
        onPointerUp: _onPointerUp,
        onPointerCancel: _onPointerCancel,
        child: ValueListenableBuilder<bool>(
          valueListenable: kPinchLock,
          builder: (context, pinchLocked, _) {
            return ValueListenableBuilder<bool>(
              valueListenable: _selectLock,
              builder: (context, selecting, _) {
                return Stack(
                  key: _viewportKey,
                  children: [
                    CustomScrollView(
                      controller: _controller,
                      // 刷选 / 缩放期间禁止滚动：手指横向移动时内容不能跟着走。
                      physics: (pinchLocked || selecting)
                          ? const NeverScrollableScrollPhysics()
                          : const BouncingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                      slivers: slivers,
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  /// 按「组顺序 + 组内顺序」扁平化本次要展示的格子。
  ///
  /// 同时清理已经不存在的位置对应的 GlobalKey，避免分组反复变化后
  /// 这个 Map 无限增长。
  List<_OrganizeOccurrence> _flatten() {
    final result = <_OrganizeOccurrence>[];
    final activeKeys = <String>{};
    for (var g = 0; g < widget.groups.length; g++) {
      final group = widget.groups[g];
      for (var i = 0; i < group.items.length; i++) {
        final item = group.items[i];
        final keyId = '$g:$i:${item.id}';
        activeKeys.add(keyId);
        final key = _cellKeys.putIfAbsent(
          keyId,
          () => GlobalKey(debugLabel: 'organize-$keyId'),
        );
        result.add(_OrganizeOccurrence(item: item, key: key));
      }
    }
    _cellKeys.removeWhere((key, _) => !activeKeys.contains(key));
    return result;
  }

  /// 一个分组 = 一个独立的 SliverGrid。
  ///
  /// 逐组拆成 SliverGrid 而不是把全部条目拼成一张大网格：大网格里末行
  /// 不满时下一组会紧接着填在同一行，组与组之间就没有清晰边界了。
  /// 外层包 [AnimatedBuilder]：列数补间每帧只重建这一组，组间的分隔线与
  /// 其它组不跟着重建；各组高度变化会自然带动下面的分隔线一起移动。
  Widget _buildGroup(
    BuildContext context,
    AiPhotoCluster group,
    int occurrenceStart,
  ) {
    return AnimatedBuilder(
      animation: _columnMorph,
      builder: (context, _) => _buildGroupGrid(context, group, occurrenceStart),
    );
  }

  /// 按当前连续显示列数构造一组的网格；小数部分不为零时逐格插值。
  Widget _buildGroupGrid(
    BuildContext context,
    AiPhotoCluster group,
    int occurrenceStart,
  ) {
    final display = _columnMorph.columns.clamp(1.0, 32.0);
    final pair = columnMorphPair(display, min: 1, max: 32);
    // 相框 / 角标随连续显示值缩放，补间中不会先跳一下再滑。
    final scale = (3 / display).clamp(0.55, 1.0);
    return SliverGrid(
      gridDelegate: pair.isSingle
          ? SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: pair.lower,
              mainAxisSpacing: _spacing,
              crossAxisSpacing: _spacing,
            )
          : ColumnMorphGridDelegate(
              // 整列格子在组内等宽等高，几何只由相邻列数与比例决定。
              signature: (pair.lower, pair.upper, pair.fraction),
              layoutFor: (width) => morphGridLayout(
                crossAxisExtent: width,
                pair: pair,
                build: (columns, extent) => regularGridLayout(
                  crossAxisExtent: extent,
                  columns: columns,
                  spacing: _spacing,
                ),
              ),
            ),
      delegate: SliverChildBuilderDelegate((context, index) {
        final occurrence = _occurrences[occurrenceStart + index];
        final item = occurrence.item;
        final score = group.scores[item.id];
        // 同一媒体可能出现在多个组：用「视图作用域 + 扁平出现序号 + 媒体
        // id」做唯一 Hero tag，并把被点的那一格原样交给查看器，返回时才能
        // 缩回原位。
        final heroTag = '$_heroScope-${occurrenceStart + index}-${item.id}';
        return _OrganizeCell(
          key: occurrence.key,
          item: item,
          heroTag: heroTag,
          scoreLabel: score == null ? null : formatSimilarity(score),
          scale: scale,
          showBadge: display <= 8,
          selectionMode: widget.selectionMode,
          selected: widget.selectedIds.contains(item.id),
          onTap: () {
            // 捏合收尾的残留点击：忽略，避免一次捏合误开大图。
            if (kPinchLock.value) return;
            widget.onTapItem?.call(group, index, heroTag);
          },
          onSelectionToggle:
              widget.selectionMode && widget.onSelectionToggle != null
              ? () {
                  if (kPinchLock.value) return;
                  widget.onSelectionToggle!(item);
                }
              : null,
          onLongPress: widget.onLongPress == null
              ? null
              : () {
                  if (kPinchLock.value) return;
                  widget.onLongPress!(item);
                },
        );
      }, childCount: group.items.length),
    );
  }

  // ---------------- 刷选手势（与 MediaGridView 同一套语义） ----------------

  /// 单指按下：记下锚点与当时的选中快照；第二根手指落下则直接让路。
  void _onPointerDown(PointerDownEvent event) {
    _activePointers++;
    if (_activePointers > 1) {
      // 第二根手指 = 用户要做捏合缩放：放弃刷选，并锁住单指手势。
      _hadPinch = true;
      _stopDrag();
      holdPinchLock();
      return;
    }
    _hadPinch = false;
    // 没有刷选回调就没什么可做的，省掉一整套无用的状态维护。
    if (widget.onBrushSelect == null && widget.onBrushDeselect == null) return;
    _dragCandidate = true;
    _dragAxis = null;
    _dragStart = event.position;
    _dragCurrent = event.position;
    _sweepApplied.clear();
    _sweepAnchorPoint = event.position;
    _deselecting = false;
    _lastSweepIndex = null;
    _selectModeAtDown = widget.selectionMode;
    // 命中项与集合快照必须在按下的这一刻取。
    final occurrenceIndex = _occurrenceAt(event.position);
    _pressOccurrenceIndex = occurrenceIndex;
    _pressItemAtDown = occurrenceIndex == null
        ? null
        : _occurrences[occurrenceIndex].item;
    _sweepAnchorIndex = occurrenceIndex;
    _selectedAtDown = Set<String>.of(widget.selectedIds);
  }

  /// 移动中：先定轴（横向占优 = 刷选，否则交还给滚动），再按区间刷选，
  /// 手指靠近上下边缘时还会带动自动滚动。
  void _onPointerMove(PointerMoveEvent event) {
    // 双指期间 / 缩放锁生效时完全不处理，避免和捏合手势抢指针。
    if (_hadPinch || kPinchLock.value) return;
    if (!_dragCandidate) return;
    _dragCurrent = event.position;
    final delta = event.position - _dragStart;
    final ax = delta.dx.abs();
    final ay = delta.dy.abs();
    if (_dragAxis == null) {
      // 8dp 死区：手指轻微抖动不算手势。
      if (ax < 8 && ay < 8) return;
      // 长按刚把页面带进编辑态的那一次手势：长按已经成立，手指无论往
      // 哪个方向动都算刷选；其余情况要求横向明显占优。
      final armedByLongPress =
          !_selectModeAtDown &&
          widget.selectionMode &&
          _pressItemAtDown != null;
      if (armedByLongPress || ax >= ay * 1.2) {
        // 只有已经在选择态里才把滑动当成刷选，否则交还给页面滑动。
        if (!widget.selectionMode) {
          _dragAxis = 'x';
          _dragCandidate = false;
          return;
        }
        // 长按进来的这一次：锚点就是长按的那一格。
        if (!_selectModeAtDown &&
            widget.selectionMode &&
            _sweepAnchorIndex == null &&
            _pressItemAtDown != null) {
          _sweepAnchorIndex = _pressOccurrenceIndex;
        }
        _dragAxis = 'h';
        _selectLock.value = true;
        final pressed = _pressItemAtDown;
        _deselecting = pressed != null && _selectedAtDown.contains(pressed.id);
        _applySweep(event.position);
      } else {
        _dragAxis = 'v';
        _dragCandidate = false;
        return;
      }
    }
    if (_dragAxis != 'h') return;
    _applySweep(event.position);
    _updateAutoScroll();
  }

  /// 抬手：手指数归零后清理刷选状态；双指手势结束时延迟解锁。
  void _onPointerUp(PointerUpEvent event) {
    if (_activePointers > 0) _activePointers--;
    // 还有手指没抬起就继续等，多指时不能提前结束刷选。
    if (_activePointers > 0) return;
    final pinned = _hadPinch;
    _stopDrag();
    // 双指手势收尾会渲染一两帧多余的指针事件，延迟解锁避免被当成翻页。
    if (pinned) releasePinchLock();
  }

  /// 取消事件等价于抬手。
  void _onPointerCancel(PointerCancelEvent event) => _onPointerUp(
    PointerUpEvent(pointer: event.pointer, position: event.position),
  );

  /// 收尾：清空这次手势的全部临时状态（含自动滚动定时器与滚动锁）。
  void _stopDrag() {
    _dragCandidate = false;
    _dragAxis = null;
    _sweepApplied.clear();
    _sweepAnchorPoint = null;
    _sweepAnchorIndex = null;
    _stopAutoScroll();
    // 只在真的锁着时才写，避免无谓地通知滚动区重建。
    if (_selectLock.value) _selectLock.value = false;
  }

  /// 屏幕坐标命中的扁平下标（取第一个包含该点的格子）。
  int? _occurrenceAt(Offset globalPosition) {
    for (var i = 0; i < _occurrences.length; i++) {
      final rect = safeGlobalRect(_occurrences[i].key);
      if (rect != null && rect.contains(globalPosition)) return i;
    }
    return null;
  }

  /// 起止区间刷选：从按下那一格到手指当前那一格之间的内容全部选中。
  ///
  /// 用「扁平下标区间」而不是行列坐标：跨组时顺序自然延续，自动滚动时
  /// 上方的格子滚出视口也能靠锚点下标继续推进。同一媒体跨组出现时，
  /// 选择按 id 记录，任何一个出现被覆盖都会让全部出现一起选中。
  void _applySweep(Offset globalPoint) {
    // 每帧重算可见矩形的映射：未布局的格子拿不到矩形被跳过。
    final rects = <int, Rect>{};
    final items = <String, MediaItem>{};
    for (var i = 0; i < _occurrences.length; i++) {
      final occurrence = _occurrences[i];
      final rect = safeGlobalRect(occurrence.key);
      if (rect == null) continue;
      rects[i] = rect;
      items[occurrence.item.id] = occurrence.item;
    }
    if (rects.isEmpty) return;

    // 把屏幕坐标换算成扁平下标：先看是否命中，否则投影到最近的格子。
    int locate(Offset point) {
      for (final entry in rects.entries) {
        if (entry.value.contains(point)) return entry.key;
      }
      if (rects.isEmpty) return -1;
      // 落在空白处（行间缝隙、网格边缘、行尾空白）：投影到最近的一行
      // 与最近的一列，与 MediaGridView 的命中规则保持一致。
      final tops = <double>[];
      final rows = <double, List<int>>{};
      rects.forEach((index, rect) {
        double? key;
        // 3px 容差把同一行的 top 归并成一个键。
        for (final t in tops) {
          if ((t - rect.top).abs() <= 3) {
            key = t;
            break;
          }
        }
        key ??= rect.top;
        if (key == rect.top && !tops.contains(key)) tops.add(key);
        rows.putIfAbsent(key, () => <int>[]).add(index);
      });
      tops.sort();
      double rowTop;
      if (point.dy <= tops.first) {
        rowTop = tops.first;
      } else if (point.dy >= tops.last) {
        rowTop = tops.last;
      } else {
        rowTop = tops.first;
        for (var i = 0; i < tops.length - 1; i++) {
          if (point.dy >= tops[i] && point.dy <= tops[i + 1]) {
            rowTop = (point.dy - tops[i] <= tops[i + 1] - point.dy)
                ? tops[i]
                : tops[i + 1];
            break;
          }
        }
      }
      final row = rows[rowTop] ?? rows[tops.last]!;
      row.sort((a, b) => rects[a]!.left.compareTo(rects[b]!.left));
      var best = row.first;
      var bestDx = double.infinity;
      for (final index in row) {
        final r = rects[index]!;
        final dx = (point.dx - point.dx.clamp(r.left, r.right)).abs();
        if (dx < bestDx) {
          bestDx = dx;
          best = index;
        }
      }
      return best;
    }

    // 锚点优先用按下时记下的下标；它对应的格子被回收时才退回用坐标反查。
    final anchor = _sweepAnchorIndex ?? locate(_sweepAnchorPoint ?? _dragStart);
    final current = locate(globalPoint);
    if (anchor < 0 || current < 0) return;
    // 手指仍在同一格里：区间没变，不必重复算回调。
    if (current == _lastSweepIndex) return;
    _lastSweepIndex = current;
    final start = anchor < current ? anchor : current;
    final limit = anchor < current ? current : anchor;

    // 本次区间覆盖的媒体 id（跨组重复的项只算一个）。
    final nextIds = <String>{};
    for (var i = start; i <= limit && i < _occurrences.length; i++) {
      nextIds.add(_occurrences[i].item.id);
    }

    // 区间缩小时把移出区间的项恢复成按下前的状态。
    for (final id in _sweepApplied.difference(nextIds)) {
      final item = items[id];
      if (item == null) continue;
      if (_selectedAtDown.contains(id)) {
        widget.onBrushSelect?.call(item);
      } else {
        widget.onBrushDeselect?.call(item);
      }
    }
    for (final id in nextIds) {
      if (_sweepApplied.contains(id)) continue;
      final item = items[id];
      if (item == null) continue;
      // 只有「新进入区间」的项才回调，方向由按下时的状态决定。
      if (_deselecting) {
        widget.onBrushDeselect?.call(item);
      } else {
        widget.onBrushSelect?.call(item);
      }
    }
    _sweepApplied
      ..clear()
      ..addAll(nextIds);
  }

  /// 手指靠近上下边缘时启动自动滚动，越贴边越快。
  void _updateAutoScroll() {
    final offset = safeGlobalOffset(_viewportKey);
    final size = safeSize(_viewportKey);
    if (offset == null || size == null) return;
    final height = size.height;
    final dy = _dragCurrent.dy - offset.dy;
    // 90dp 触发区：盖住视口上/下边缘的一条带状区域。
    const edge = 90.0;
    if (dy < edge) {
      final t = (1 - (dy / edge)).clamp(0.0, 1.0);
      _startAutoScroll(-(4 + 14 * t));
    } else if (dy > height - edge) {
      final t = (1 - ((height - dy) / edge)).clamp(0.0, 1.0);
      _startAutoScroll(4 + 14 * t);
    } else {
      _stopAutoScroll();
    }
  }

  /// 启动 / 更新自动滚动速度。
  void _startAutoScroll(double step) {
    _scrollStep = step;
    if (_autoScroll != null) return;
    // 16ms ≈ 60fps：与屏幕刷新对齐，滚动看起来才连续。
    _autoScroll = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!_controller.hasClients) return;
      final position = _controller.position;
      final next = (_controller.offset + _scrollStep).clamp(
        0.0,
        position.maxScrollExtent,
      );
      // 已经到顶 / 到底：不再 jumpTo，省掉每帧的空转。
      if ((next - _controller.offset).abs() < 0.5) return;
      _controller.jumpTo(next);
      // 手指没动，但格子已经滚到手指下面了：必须重算一次刷选区间。
      _applySweep(_dragCurrent);
    });
  }

  /// 停掉自动滚动，并把步长归零，避免一帧残响按旧速度再滚。
  void _stopAutoScroll() {
    _autoScroll?.cancel();
    _autoScroll = null;
    _scrollStep = 0;
  }
}

/// 组与组之间的小分割线：细线 + 两侧留白，不抢缩略图的视觉重心。
class _GroupDivider extends StatelessWidget {
  const _GroupDivider();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        child: Container(
          height: 1,
          decoration: BoxDecoration(
            color: scheme.outlineVariant.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(1),
          ),
        ),
      ),
    );
  }
}

/// 单个缩略图格子：按下缩放 + 左下角相似度 + 选择态勾选圈。
///
/// 手势与 `MediaGridView` 的 `_MediaCell` 一致：编辑态只有右上角勾选
/// 热区切换选中，格子其余部分仍然打开查看器。
class _OrganizeCell extends StatefulWidget {
  const _OrganizeCell({
    super.key,
    required this.item,
    required this.scoreLabel,
    required this.scale,
    required this.showBadge,
    required this.selectionMode,
    required this.selected,
    required this.onTap,
    this.heroTag,
    this.onSelectionToggle,
    this.onLongPress,
  });

  final MediaItem item;
  final String? scoreLabel;

  /// 共享元素 tag；由出现序号 + 媒体 id 组成，跨组重复的媒体也不冲突。
  final String? heroTag;

  /// 角标 / 文字的统一缩放系数（由列数推出）。
  final double scale;
  final bool showBadge;
  final bool selectionMode;
  final bool selected;

  /// 打开查看器；编辑态点在勾选热区之外时也走这里。
  final VoidCallback onTap;

  /// 编辑态点右上角勾选热区；为空时整格点击都打开查看器。
  final VoidCallback? onSelectionToggle;

  final VoidCallback? onLongPress;

  @override
  State<_OrganizeCell> createState() => _OrganizeCellState();
}

class _OrganizeCellState extends State<_OrganizeCell> {
  bool _pressed = false;

  /// 勾选按钮的可点热区边长：与 MediaGridView 一致，44dp 是常见最小触控尺寸。
  static const double _toggleHitExtent = 44;

  /// 缩略图本体；有 heroTag 时包一层 Hero，角标/分数文字留在原地。
  Widget _buildHeroThumbnail() {
    Widget thumbnail() => MediaThumbnail(
      item: widget.item,
      radius: 0,
      showBadge: widget.showBadge,
      scale: widget.scale,
    );
    final tag = widget.heroTag;
    if (tag == null) return thumbnail();
    return Hero(
      tag: tag,
      // 与其它网格一致：返回时从查看器里的实际显示区域缩回这一格。
      // 项目束按封面比例、并让出状态栏高度落位，和 BundleStage 对齐。
      createRectTween: (begin, end) {
        final bundle = widget.item.isBundle;
        return viewerHeroRectTween(
          begin,
          end,
          viewerBox: Offset.zero & MediaQuery.sizeOf(context),
          aspect: _heroAspectRatio(),
          topAligned: bundle,
          topInset: bundle ? MediaQuery.paddingOf(context).top : 0,
        );
      },
      placeholderBuilder: (context, size, child) => thumbnail(),
      child: thumbnail(),
    );
  }

  /// 飞行时内容的宽高比（宽 / 高）；项目束用封面尺寸，旧数据返回 null。
  double? _heroAspectRatio() {
    final item = widget.item;
    if (item.width > 0 && item.height > 0) return item.width / item.height;
    if (item.isBundle) {
      final cover = context.read<GalleryRepository>().bundleCover(item);
      if (cover != null && cover.width > 0 && cover.height > 0) {
        return cover.width / cover.height;
      }
    }
    return null;
  }

  void _press() {
    if (_pressed) return;
    setState(() => _pressed = true);
  }

  void _release() {
    if (!_pressed) return;
    setState(() => _pressed = false);
  }

  /// 点击位置是否落在右上角勾选按钮热区内。
  bool _hitsSelectionToggle(Offset localPosition) {
    final size = context.size;
    if (size == null) return false;
    final extent = math.min(size.width, _toggleHitExtent);
    return Rect.fromLTWH(
      size.width - extent,
      0,
      extent,
      extent,
    ).contains(localPosition);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Listener(
      onPointerDown: (_) => _press(),
      onPointerMove: (event) {
        // 手指拖出格子就立刻复位：此时语义已经变成刷选。
        final box = context.findRenderObject() as RenderBox?;
        if (box == null || !box.attached) return;
        final local = box.globalToLocal(event.position);
        if (!(Offset.zero & box.size).contains(local)) _release();
      },
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: GestureDetector(
        // opaque：缩略图留白也要响应点击与长按。
        behavior: HitTestBehavior.opaque,
        // 用 onTapUp 而不是 onTap：需要点击坐标来判断是否落在勾选热区。
        onTapUp: (details) {
          _release();
          final toggle = widget.onSelectionToggle;
          if (widget.selectionMode &&
              toggle != null &&
              _hitsSelectionToggle(details.localPosition)) {
            toggle();
            return;
          }
          widget.onTap();
        },
        onTapCancel: _release,
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                _release();
                widget.onLongPress!();
              },
        child: AnimatedScale(
          scale: _pressed ? 0.9 : (widget.selected ? 0.92 : 1),
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _buildHeroThumbnail(),
              if (widget.scoreLabel != null)
                Positioned(
                  left: 5 * widget.scale,
                  bottom: 5 * widget.scale,
                  child: Text(
                    widget.scoreLabel!,
                    style: TextStyle(
                      // 与 AI 结果网格同档：比普通角标大一档，仍是黑色
                      // 常规字重 + 白色阴影，随列数等比缩放。
                      fontSize: 12 * widget.scale,
                      fontWeight: FontWeight.w400,
                      color: Colors.black,
                      height: 1.0,
                      shadows: <Shadow>[
                        Shadow(
                          color: Colors.white.withValues(alpha: 0.85),
                          blurRadius: 3 * widget.scale,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              if (widget.selectionMode)
                Positioned(
                  right: 5,
                  top: 5,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: 21,
                    height: 21,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: widget.selected
                          ? scheme.primary
                          : Colors.black.withValues(alpha: 0.18),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.9),
                        width: 1.4,
                      ),
                    ),
                    child: widget.selected
                        ? const Icon(
                            Icons.check_rounded,
                            size: 14,
                            color: Colors.white,
                          )
                        : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
