// 媒体网格：时间线 / 相册内 / 收藏 / 最近删除共用的一套 Sliver 网格。
// 位置在 widgets 层，是这些页面的主体内容区；只画缩略图与角标，图片解码
// 交给 media_thumbnail，数据与选中集合由上层传入，这里只保存手势等状态。
// 设计取舍：①浏览态统一用 SliverGrid（正方形 / 瀑布流只换网格委托）按
// 固定列数排布；列数切换时在相邻两套整数列布局之间逐格插值（与移动模式的
// 让位动画同一套 180ms easeOutCubic），并把视口顶部的项钉住；跨 8 / 12 列
// 的分组粒度变化则整页淡入，避免分组整套换掉时表头与格子打架；
// ②所有手势在 Listener 层自己算（按下命中项、轴锁、区间刷选、边缘自动滚动），
// 因为长按进编辑态、刷选、双指缩放与滚动要共存，交给手势识别器互相争抢更
// 难控；③移动模式另走一套自绘拖拽层而不是 Draggable/Overlay，让其余格子的
// 让位动画与落点都能精确控制。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/media_item.dart';
import '../services/gallery_repository.dart';
import '../utils/app_state.dart';
import '../utils/column_morph.dart';
import '../utils/layout_probe.dart';
import '../utils/formatters.dart';
import '../utils/masonry_layout.dart';
import '../utils/viewer_transition.dart';
import 'day_header_select_all.dart';
import 'media_thumbnail.dart';

/// 时间线 / 相册内 / 收藏 / 最近删除共用的网格。
///
/// 手势模型（对齐主流相册）：
/// * 浏览态：手指按住缩略图立刻缩到 0.9，滑出格子或抬手即复原；长按进入编辑态
///   并顺势选中该项，继续横向滑动即可批量选择。
/// * 编辑态：不需要再长按，按住即可批量选择；横向拖动锁住页面滚动，手指经过的
///   只勾选起点到终点之间（按列表顺序）的部分；纵向拖动仍然是普通滚动，
///   不会误选；靠近上下边缘自动平滑滚动。单击只把右上角勾选按钮及周围热区
///   当作切换选中，格子其余部分仍交给 [onTap] 打开查看；滑动刷选范围不变。
///   双指手势期间（含第二根手指落下后）长按不会进入编辑态。
/// * 移动态（[reorderMode]）：长按不再进入编辑态；拖到目标位置时其余项实时让位。
///
/// 瀑布流（[masonry]）只改变格子的高度与排布，选中区间仍按列表下标计算，
/// 所以刷选、锚点恢复、双指改列数都与正方形模式共用同一套逻辑。
///
/// 性能注意：格子由 SliverGrid 懒构建，只有视口附近的才会真正解码图片；
/// 网格委托按可用宽度缓存整组布局，滚动时不会每帧重算。本组件不订阅
/// 仓库，只消费传进来的 [items]，因此上层换列表才会重建。
class MediaGridView extends StatefulWidget {
  const MediaGridView({
    super.key,
    required this.items,
    required this.columns,
    this.masonry = false,
    this.groupByDay = true,
    this.ascending = false,
    this.selectionMode = false,
    this.selectedIds = const <String>{},
    this.onTap,
    this.onTapWithHero,
    this.onSelectionToggle,
    this.onLongPress,
    this.onBrushSelect,
    this.onBrushDeselect,
    this.onSelectGroup,
    this.bottomPadding = 120,
    this.padding = EdgeInsets.zero,
    this.reorderMode = false,
    this.moveInsert = true,
    this.reorderAcrossDays = false,
    this.onReorderList,
    this.hideBadges = false,
    this.cornerLabel,
    this.bottomLeftLabel,
    this.controller,
    this.header,
  }) : assert(
         onTap != null || onTapWithHero != null,
         'MediaGridView 至少需要 onTap 或 onTapWithHero 之一',
       );

  /// 可选的滚动控制器；不传时组件自建一个并自行管理生命周期。
  final ScrollController? controller;

  /// 展示的数据，顺序即显示顺序（上层已按浏览方向排好，这里不再排序）。
  final List<MediaItem> items;

  /// 目标列数：决定分组粒度（>=8 按月、>=12 按年）、格子大小与角标缩放。
  final int columns;

  /// 是否为瀑布流布局：格子高度按媒体原始宽高比变化。
  ///
  /// 页面按当前列数自动推导（小于 4 列时开启，见
  /// `masonryEnabledForColumns`），不再由独立的开关控制。
  /// 只在浏览 / 选择态生效；[reorderMode] 的拖动排序仍然使用等宽等高的
  /// 正方形网格——移动模式的自绘槽位与命中测试依赖统一的格子尺寸。
  final bool masonry;

  /// 是否按日期插入分组表头；关闭时整份 [items] 当成一组且不画表头。
  final bool groupByDay;

  /// 日期分组的排列方向：false = 最新在上（默认倒序），true = 最早在上。
  ///
  /// 只影响分组键的顺序；组内顺序仍按 [items] 传入的先后显示。
  final bool ascending;

  /// 编辑态（批量选择）是否开启
  final bool selectionMode;

  /// 当前选中的 id 集合；用 Set 而不是 List，是因为每个格子每帧都要
  /// `contains` 一次，元素多时线性查找会明显拖慢滚动。
  final Set<String> selectedIds;

  /// 单击某一项（勾选按钮热区之外）：普通点击回调。
  ///
  /// 没有传 [onSelectionToggle] 时编辑态下整格点击也走这里（例如「添加到
  /// 相册」这类只做多选、没有查看器的弹层）。
  /// 与 [onTapWithHero] 二选一；后者用于需要共享元素动画的查看器入口。
  final ValueChanged<MediaItem>? onTap;

  /// 单击某一项：回调里带上本网格实例的 Hero 作用域。
  ///
  /// 会打开查看器的网格用这个回调，把 [heroScope] 原样传给
  /// `MediaViewerPage(heroScope: ...)`，两边 tag 才能精准配对；
  /// 只做多选、不开查看器的弹层继续用 [onTap]。
  final void Function(MediaItem item, String heroScope)? onTapWithHero;

  /// 编辑态下单击右上角勾选按钮（及其周围热区）：切换该项的选中状态。
  ///
  /// 传入后，编辑态的点击会被拆成两段：按钮热区内切换勾选，其余区域仍走
  /// [onTap] 打开查看器；长按滑动刷选的范围不受影响，仍是整格。
  final ValueChanged<MediaItem>? onSelectionToggle;

  /// 长按某一项；为空时不安装长按手势（浏览态下就不该能进编辑态）。
  final ValueChanged<MediaItem>? onLongPress;

  /// 手指经过某一行时，该行内的每一项都会回调一次
  final ValueChanged<MediaItem>? onBrushSelect;
  final ValueChanged<MediaItem>? onBrushDeselect;

  /// 编辑态下日期表头最右端「全选」的回调：参数是该组的全部可见项。
  ///
  /// 为空时不显示按组全选按钮；页面应只对传入的这一组加选 / 取消，不要
  /// 整表替换，否则逐组勾选会把其它日期已选的内容清掉。
  final ValueChanged<List<MediaItem>>? onSelectGroup;

  /// 底部留白：给悬浮操作栏让位，避免最后一行被按钮压住。
  final double bottomPadding;

  /// 左右内边距；上下留白由表头间距与 [bottomPadding] 负责。
  final EdgeInsets padding;

  /// 移动（排序）模式
  final bool reorderMode;

  /// 放置方式：true = 插到目标位置、其余顺延；false = 与目标交换
  final bool moveInsert;

  /// 拖动排序是否忽略日期分组。
  ///
  /// 默认 false：时间线 / 相册只在同一天内换位，跨天顺序由拍摄时间决定。
  /// 项目束视图没有日期语义，传 true 后整束图片可以自由换位，移动层也
  /// 不再画日期表头。
  final bool reorderAcrossDays;

  /// 同日重排回调：收到该天重排后的完整 id 顺序
  final void Function(List<String> orderedIds)? onReorderList;

  /// 列数很多时隐藏时长/收藏角标
  final bool hideBadges;

  /// 缩略图右上角的角标文案（例如「最近删除」里的「还剩 12 天」）。
  /// 返回 null 或空串时不显示；进入选择态后让位给勾选圆圈。
  final String Function(MediaItem item)? cornerLabel;

  /// 缩略图左下角的纯文字标签（例如检索结果的相似度「0.87」）。
  ///
  /// 与 [cornerLabel] 不同，这里不画胶囊底色：只有黑色常规小字 + 白色
  /// 阴影，尽量不遮挡画面；返回 null 或空串时不显示。
  final String? Function(MediaItem item)? bottomLeftLabel;

  /// 随内容一起滚动的顶部头部（例如筛选栏），作为第一个 sliver 插入
  final Widget? header;

  @override
  State<MediaGridView> createState() => MediaGridViewState();
}

/// 网格的交互状态机：指针 → 轴锁 → 刷选/滚动，外加视口锚点与移动排序。
///
/// 字段按职责分四组，注意它们大多**不参与 build**（改值不需要重建），
/// 只有移动模式那组会频繁 setState：
/// * 指针与刷选：每次按下重置、抬手清空；
/// * 滚动辅助：边缘自动滚动的定时器与步长；
/// * 布局：GlobalKey 与宽度，用于全局坐标换算；
/// * 移动模式：拖拽项、手指位置与本地顺序副本。
class MediaGridViewState extends State<MediaGridView>
    with TickerProviderStateMixin {
  /// 本网格实例的共享元素作用域。
  ///
  /// 只和「由本网格打开的查看器」配对；如果只用媒体 id 做 tag，打开搜索页
  /// 时首页网格里同样的照片也会误触发飞行动画。
  late final String _heroScope = 'grid-${_heroScopeSeed++}';

  /// 作用域自增序号；只在本进程内保持唯一即可。
  static int _heroScopeSeed = 0;

  /// 未传 [MediaGridView.controller] 时使用的内部控制器；
  /// 只有这种情况才会在 dispose 里释放它。
  final ScrollController _controller = ScrollController();

  /// 套住整个滚动区：刷选与边缘自动滚动时靠它取视口的屏幕坐标和高度
  /// （见 [_updateAutoScroll]），因此必须挂在真实布局的 Stack 上。
  final GlobalKey _stackKey = GlobalKey();

  /// 每个格子一个 GlobalKey：把「项 id」换算成屏幕矩形，刷选/锚点恢复都要用。
  // 只有真正布局过的格子才会在表里；回收后 Key 仍保留，以便复用同一元素。
  final Map<String, GlobalKey> _cellKeys = <String, GlobalKey>{};

  /// 当前同时按下的手指数：>=2 即视为双指操作，刷选立刻让路给缩放。
  int _activePointers = 0;

  /// 最近一次布局拿到的可用宽度；移动模式用它反推格子边长。
  double _gridWidth = 0;

  // ---------------- 列数切换动画 ----------------

  /// 列数变化的显示值（动画中带小数）与补间计时。
  late final ColumnMorphController _columnMorph;

  /// 跨 8 / 12 列导致分组粒度整套变化时，整页淡入（0 → 1）。
  late final AnimationController _groupFade;
  late final CurvedAnimation _groupFadeOpacity;

  /// 补间期间按「分组 + 列数 + 宽度」缓存的瀑布流布局；静止时不用它。
  final Map<String, MasonryTileLayout> _morphMasonryCache =
      <String, MasonryTileLayout>{};

  /// 本次列数动画序列钉住的顶部项；连续捏合期间一直沿用它。
  String? _morphAnchorId;
  int _morphOriginColumns = 0;
  bool _morphOriginMasonry = false;

  /// 序列开始时的滚动偏移；每段的补偿都相对它计算。
  double _morphBaseOffset = 0;

  /// 当前已经写进滚动偏移的补偿量（相对 [_morphBaseOffset]）。
  double _morphCorrection = 0;

  /// 本段动画起点的补偿量；连续改列时从这里接着补，不会跳回原点。
  double _morphSegmentBase = 0;

  /// 从 origin 布局到当前目标布局，顶部锚点需要的总补偿量。
  double _morphTotalDelta = 0;

  /// 上一次写入的滚动偏移；用户自己滚动过就放弃钉住，不和真实滚动抢方向。
  double _morphLastOffset = 0;

  /// 本次序列是否仍在钉住锚点（没有锚点 / 用户接管滚动时为 false）。
  bool _morphScrollActive = false;

  /// 本次手势期间出现过第二根手指：抬手时要补一次解锁，否则会一直锁着。
  bool _hadPinch = false;

  /// 仍可能演变成刷选（已按下、还没定轴）。
  bool _dragCandidate = false;

  /// 轴锁结果：'h' = 刷选，'v' / 'x' = 这一手势交还给滚动，null = 还没定。
  String? _dragAxis;

  /// 按下点与最新点（全局坐标），用来算位移、判定轴向与边缘自动滚动。
  Offset _dragStart = Offset.zero;
  Offset _dragCurrent = Offset.zero;

  /// 本次刷选是「反向取消」：按下时起点已选中，则整段改为取消选中。
  bool _deselecting = false;

  /// 按下瞬间命中的那一项 / 当时的选中集合。
  ///
  /// 长按会先把这一项选中，如果之后再用「整行是否已有选中」来判断取消，
  /// 就会变成「刚选上又被整行取消」。所以取消判定只看按下那一刻。
  MediaItem? _pressItemAtDown;

  /// 按下瞬间的选中集合快照：区间收缩时靠它把每一项还原成原来的状态。
  Set<String> _selectedAtDown = <String>{};

  /// 刷选锚点的屏幕坐标；锚点格子被回收、下标失效时用它重新定位。
  Offset? _sweepAnchorPoint;

  /// 按下那一刻命中的下标（滚动后该格子可能被回收，不能靠坐标反查）
  int? _sweepAnchorIndex;

  /// 按下那一刻是否已经在选择模式里（编辑态直接拖动即可刷选，无需长按）
  // 用来区分「本来就在编辑态」与「这次长按才进来的」：后者的起手允许任意方向。
  bool _selectModeAtDown = false;

  /// 本轮刷选已经回调过的 id：避免同一项被重复 select/deselect 导致来回闪。
  final Set<String> _sweepApplied = <String>{};

  /// 上一次刷选命中的格子下标：手指在同一格里移动时不必重复计算
  int? _lastSweepIndex;

  /// 刷选中置 true：滚动区据此换成 NeverScrollable，横向拖动不会顺手滚列表。
  final ValueNotifier<bool> _selectLock = ValueNotifier<bool>(false);

  /// 边缘自动滚动的定时器；null 表示当前没有在自动滚动。
  Timer? _autoScroll;

  /// 自动滚动每帧的位移（带符号，负值向上），按手指离边缘的距离插值。
  double _scrollStep = 0;

  @override
  void initState() {
    super.initState();
    _columnMorph = ColumnMorphController(
      vsync: this,
      initialColumns: widget.columns,
    );
    // 滚动偏移的补偿挂在控制器上：每段动画的补间进度同时驱动布局与滚动。
    _columnMorph.addListener(_onMorphTick);
    _columnMorph.onCompleted = _morphMasonryCache.clear;
    // 跨分组粒度时整页淡入；初值 1，只有真正换分组才从 0 播放。
    // 540ms 是列数补间（180ms）的 3 倍：分组与表头整套替换，需要更慢的
    // 淡入把变化交代清楚，也避免切换瞬间闪一下。
    _groupFade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 540),
      value: 1,
    );
    _groupFadeOpacity = CurvedAnimation(
      parent: _groupFade,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    // 定时器与 Notifier 必须显式释放；借来的 controller 由外层负责。
    _autoScroll?.cancel();
    _selectLock.dispose();
    _columnMorph
      ..removeListener(_onMorphTick)
      ..dispose();
    _groupFadeOpacity.dispose();
    _groupFade.dispose();
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  /// 统一入口：外部给了控制器就用外部的，保证页面能共享同一个滚动位置。
  ScrollController get _effectiveController => widget.controller ?? _controller;

  /// 取某个格子的 GlobalKey，没有就现建一个（幂等）。
  GlobalKey _cellKey(String id) =>
      _cellKeys.putIfAbsent(id, () => GlobalKey(debugLabel: 'cell-$id'));

  @override
  void didUpdateWidget(covariant MediaGridView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 清掉已经不存在的 id，否则删除/切换视图后这个 Map 会无限增长；
    // 仍然存活的 Key 保留，这样列表刷新不会打断滚动位置与正在进行的刷选。
    final ids = <String>{for (final item in widget.items) item.id};
    _cellKeys.removeWhere((id, _) => !ids.contains(id));
    _syncColumnAnimation(oldWidget);
  }

  /// 列数的分组粒度：跨阈值时表头与分组会整套变化，不能逐格补间。
  int _groupingBucket(int columns) {
    if (columns >= 12) return 2;
    if (columns >= 8) return 1;
    return 0;
  }

  /// 列数变化 → 启动/续接逐格补间；跨分组粒度则吸到目标值后整页淡入。
  ///
  /// 连续捏合时每一列都会走到这里：序列的锚点与 origin 布局保持不变，
  /// 只把目标换成新列数，再从当前补间进度接着走，不会跳回上一列。
  void _syncColumnAnimation(MediaGridView oldWidget) {
    if (oldWidget.columns == widget.columns) return;

    // 排序态用自绘拖拽层，列数变化由 AnimatedPositioned 自己补间；
    // 这里只把显示值吸到目标，省掉一套用不上的网格动画。
    if (widget.reorderMode) {
      _columnMorph.snapTo(widget.columns);
      _resetMorphScroll();
      return;
    }

    final groupingStructureChanged = oldWidget.groupByDay != widget.groupByDay;
    final bucketChanged =
        widget.groupByDay &&
        oldWidget.groupByDay &&
        _groupingBucket(oldWidget.columns) != _groupingBucket(widget.columns);
    if (bucketChanged || groupingStructureChanged) {
      // 分组与表头数量整套变化：逐格补间会让格子与表头互相错位，
      // 按约定改成整页淡入——先把显示值吸到目标，再从 0 亮起来。
      _columnMorph.snapTo(widget.columns);
      _resetMorphScroll();
      _morphMasonryCache.clear();
      _groupFade.forward(from: 0);
      return;
    }

    // 列表本身变了（删除 / 导入）时，id 与组内下标都可能对不上；
    // 这时只做布局补间，不钉锚点，删除后的定位交给页面自己的逻辑。
    final orderChanged = !_sameOrder(oldWidget.items, widget.items);

    if (!_columnMorph.isAnimating || _morphAnchorId == null) {
      // 新的一段序列：把当前视口顶部项钉住，记下 origin 布局与滚动基准。
      _resetMorphScroll();
      _morphOriginColumns = oldWidget.columns;
      _morphOriginMasonry = oldWidget.masonry;
      if (_effectiveController.hasClients) {
        _morphBaseOffset = _effectiveController.offset;
        _morphLastOffset = _morphBaseOffset;
      }
      if (!orderChanged) {
        final anchorId = visibleTopAnchor()?.$1;
        if (anchorId != null) {
          final delta = _anchorDelta(
            fromColumns: _morphOriginColumns,
            fromMasonry: _morphOriginMasonry,
            toColumns: widget.columns,
            toMasonry: widget.masonry,
            anchorId: anchorId,
          );
          if (delta != null) {
            _morphAnchorId = anchorId;
            _morphTotalDelta = delta;
            _morphScrollActive = true;
          }
        }
      }
    } else if (_morphScrollActive) {
      // 连续捏合：沿用同一锚点和 origin 布局，只把目标换成新列数。
      final position = _effectiveController.hasClients
          ? _effectiveController.position
          : null;
      if (orderChanged ||
          position == null ||
          (position.pixels - _morphLastOffset).abs() > 1.0) {
        // 用户已经自己滚动过（或列表内容变了）：放弃钉住，只保留布局补间。
        _morphScrollActive = false;
      } else {
        // 从当前补偿量接着走，避免新一段从 0 开始把画面拽回去。
        _morphSegmentBase = _morphCorrection;
        final delta = _anchorDelta(
          fromColumns: _morphOriginColumns,
          fromMasonry: _morphOriginMasonry,
          toColumns: widget.columns,
          toMasonry: widget.masonry,
          anchorId: _morphAnchorId!,
        );
        if (delta == null) {
          _morphScrollActive = false;
        } else {
          _morphTotalDelta = delta;
        }
      }
    }

    _columnMorph.animateTo(widget.columns);
  }

  /// 计算把 [anchorId] 从 [fromColumns] 布局钉到 [toColumns] 布局所需的滚动补偿。
  ///
  /// 返回 null 表示无法安全换算（分组结构不同、宽度未测量、条目已变）。
  /// 日期表头高度在两组布局里完全相同，会在差值中抵消，不必也不该在这里
  /// 把它的高度写死；对 8 / 12 列的分组阈值调用方已经提前拦掉。
  double? _anchorDelta({
    required int fromColumns,
    required bool fromMasonry,
    required int toColumns,
    required bool toMasonry,
    required String anchorId,
  }) {
    if (!_effectiveController.hasClients || _gridWidth <= 0) return null;
    final anchorIndex = widget.items.indexWhere((item) => item.id == anchorId);
    if (anchorIndex < 0) return null;

    final width = (_gridWidth - widget.padding.horizontal).clamp(
      0.0,
      double.infinity,
    );
    if (width <= 0) return null;

    final fromGroups = _groupsFor(
      widget.items,
      fromColumns,
      widget.groupByDay,
      widget.ascending,
    );
    final toGroups = _groupsFor(
      widget.items,
      toColumns,
      widget.groupByDay,
      widget.ascending,
    );
    if (!_sameGrouping(fromGroups, toGroups)) return null;

    // 锚点所在的组下标与组内下标（两组结构一致，下标可以直接沿用）。
    var remaining = anchorIndex;
    var groupIndex = -1;
    var localIndex = -1;
    for (var g = 0; g < fromGroups.length; g++) {
      final length = fromGroups[g].items.length;
      if (remaining < length) {
        groupIndex = g;
        localIndex = remaining;
        break;
      }
      remaining -= length;
    }
    if (groupIndex < 0) return null;

    var oldBefore = 0.0;
    var newBefore = 0.0;
    for (var g = 0; g < groupIndex; g++) {
      oldBefore += _layoutForGroup(
        fromGroups[g],
        fromColumns,
        fromMasonry,
        width,
      ).totalExtent;
      newBefore += _layoutForGroup(
        toGroups[g],
        toColumns,
        toMasonry,
        width,
      ).totalExtent;
    }
    final oldLayout = _layoutForGroup(
      fromGroups[groupIndex],
      fromColumns,
      fromMasonry,
      width,
    );
    final newLayout = _layoutForGroup(
      toGroups[groupIndex],
      toColumns,
      toMasonry,
      width,
    );
    if (localIndex >= oldLayout.length || localIndex >= newLayout.length) {
      return null;
    }
    return (newBefore + newLayout.mainAxisOffsets[localIndex]) -
        (oldBefore + oldLayout.mainAxisOffsets[localIndex]);
  }

  /// 每段补间 tick：把锚点的滚动补偿按同一条缓动曲线写进滚动偏移。
  ///
  /// 用 `jumpTo` 而不是 `correctBy`：这里发生在帧间的动画回调里，需要让
  /// 视口立刻按新偏移布局；锁手指期间列表本就不可滚动，不会和用户抢。
  void _onMorphTick() {
    // 不能用 isAnimating 当门槛：最后一帧到达目标时 controller 已经算
    // 「不在动画中」，但那一帧仍要写入最终补偿，否则会停在上一帧的偏移。
    if (!mounted || !_morphScrollActive) return;
    if (!_effectiveController.hasClients) return;
    // build 阶段（例如 didUpdateWidget 里刚启动动画）不碰滚动，
    // 避免在构建中同步通知滚动监听者。
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.transientCallbacks) {
      return;
    }
    final position = _effectiveController.position;
    // 用户已经自己滚过：放弃钉住，接下来只让布局补间走完。
    if ((position.pixels - _morphLastOffset).abs() > 1.0) {
      _morphScrollActive = false;
      return;
    }
    final progress = _columnMorph.progress;
    final desired =
        _morphSegmentBase + progress * (_morphTotalDelta - _morphSegmentBase);
    final target = (_morphBaseOffset + desired).clamp(
      0.0,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() > 0.01) {
      _effectiveController.jumpTo(target);
    }
    // 记「实际写进去的补偿」而不是期望值：越界被 maxScrollExtent 夹住时，
    // 下一段续接才能从真实位置继续，不会凭空多补一截。
    _morphCorrection = _effectiveController.offset - _morphBaseOffset;
    _morphLastOffset = _effectiveController.offset;
    // 到位后结束这一个序列；之后的滚动全部交给用户，不再回拽。
    if (progress >= 1) _morphScrollActive = false;
  }

  /// 清空一个列数动画序列的全部锚点状态。
  void _resetMorphScroll() {
    _morphAnchorId = null;
    _morphOriginColumns = 0;
    _morphOriginMasonry = false;
    _morphBaseOffset = 0;
    _morphCorrection = 0;
    _morphSegmentBase = 0;
    _morphTotalDelta = 0;
    _morphLastOffset = 0;
    _morphScrollActive = false;
  }

  /// 分组结构与条目数量都一致：只有这种时候表头高度才能互相抵消。
  bool _sameGrouping(List<_DayGroup> a, List<_DayGroup> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].date != b[i].date || a[i].items.length != b[i].items.length) {
        return false;
      }
    }
    return true;
  }

  /// 某个分组在指定列数 / 布局下的纯布局结果。
  ///
  /// 正方形模式等价于「所有格子宽高比为 1」的瀑布流，所以两者共用
  /// 同一个计算函数：锚点换算与屏幕上的真实布局才能严格一致。
  MasonryTileLayout _layoutForGroup(
    _DayGroup group,
    int columns,
    bool masonry,
    double contentWidth,
  ) {
    final aspects = masonry
        ? <double>[
            for (final item in group.items)
              masonryAspectRatio(
                width: item.width,
                height: item.height,
                forceSquare: item.isVideo,
              ),
          ]
        : List<double>.filled(group.items.length, 1);
    return computeMasonryTileLayout(
      aspectRatios: aspects,
      columns: columns,
      crossAxisExtent: contentWidth,
      spacing: _spacing,
    );
  }

  // 1dp 缝隙：留一道极细的分隔，既不显得图被切开，又看得出是独立项。
  double get _spacing => 1.0;

  /// 视口里最靠上的那一项（id + 屏幕 y）
  ///
  /// 供「切换列数后恢复滚动位置」使用：重排前记下最靠上的项，重排后再把
  /// 它对齐回原来的屏幕高度，视觉上就像没有跳。会遍历全部有 Key 的格子，
  /// 但只有真正布局过的才拿得到坐标（其余返回 null 被跳过）。
  (String, double)? topAnchor() {
    MediaItem? best;
    var bestDy = double.infinity;
    for (final item in widget.items) {
      final offset = safeGlobalOffset(_cellKey(item.id));
      if (offset == null) continue;
      final dy = offset.dy;
      if (dy < bestDy) {
        bestDy = dy;
        best = item;
      }
    }
    return best == null ? null : (best.id, bestDy);
  }

  /// 视口里视觉上最靠上的那一项（含被上边缘裁掉一半的格子）。
  ///
  /// 与 [topAnchor] 的区别：只考虑与视口相交或位于视口下方的格子，忽略
  /// 缓存区里已经完全滚出屏幕的格子。改列数时用它当基准，才能把用户
  /// 正在看的内容钉住：[topAnchor] 可能选中缓存区里早已看不见的项，
  /// 而那一项在新布局里离可见内容的距离不一定相同。
  (String, double)? visibleTopAnchor() {
    final viewportTop = safeGlobalOffset(_stackKey)?.dy;
    if (viewportTop == null) return null;
    MediaItem? best;
    var bestTop = double.infinity;
    for (final item in widget.items) {
      final rect = safeGlobalRect(_cellKey(item.id));
      if (rect == null) continue;
      // 底边都在视口上方 = 完全看不见，不参与锚点竞争。
      if (rect.bottom <= viewportTop) continue;
      if (rect.top < bestTop) {
        bestTop = rect.top;
        best = item;
      }
    }
    return best == null ? null : (best.id, bestTop);
  }

  /// 把 [itemId] 这一项重新对齐到 [globalDy] 这个屏幕高度。
  ///
  /// 用 post-frame 而不是立即测量：调用时新布局（列数变化）还没跑完，
  /// 此刻的坐标是旧的。偏差小于 0.5px 就跳过，避免无意义的 jumpTo 打断
  /// 正在进行的惯性滚动。
  void restoreAnchor(String itemId, double globalDy) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 回调是异步的：这一帧之间页面可能已经销毁，或者滚动区被移出。
      if (!mounted || !_effectiveController.hasClients) return;
      final offset = safeGlobalOffset(_cellKey(itemId));
      if (offset == null) return;
      final dy = offset.dy;
      final position = _effectiveController.position;
      // 目标偏移 = 当前偏移 + 这一项移动的距离；clamp 防止越界抛异常。
      final target = (_effectiveController.offset + (dy - globalDy)).clamp(
        0.0,
        position.maxScrollExtent,
      );
      if ((target - _effectiveController.offset).abs() > 0.5) {
        _effectiveController.jumpTo(target);
      }
    });
  }

  // ---------------- 指针 ----------------

  /// 单指按下：记下锚点与当时的选中快照；第二根手指落下则直接让路。
  ///
  /// 这里用原始指针事件而不是手势识别器，是为了在「滚动」与「刷选」之间
  /// 自己决定谁赢（见 [_onPointerMove] 里的轴锁）。
  void _onPointerDown(PointerDownEvent event) {
    _activePointers++;
    if (_activePointers > 1) {
      // 第二根手指 = 用户要做捏合缩放：放弃刷选，并锁住全 App 的单指手势。
      _hadPinch = true;
      _stopDrag();
      holdPinchLock();
      return;
    }
    _hadPinch = false;
    // 移动模式不参与刷选，长按交给格子自己的手势处理。
    if (widget.reorderMode) return;
    // 没有刷选回调就没什么可做的，省掉一整套无用的状态维护。
    if (widget.onBrushSelect == null && widget.onBrushDeselect == null) return;
    _dragCandidate = true;
    _dragAxis = null;
    // 每次手势开始都重置上一轮的残留状态，避免被上一次中断的手势污染。
    _dragStart = event.position;
    _dragCurrent = event.position;
    _sweepApplied.clear();
    _sweepAnchorPoint = event.position;
    _deselecting = false;
    _lastSweepIndex = null;
    _selectModeAtDown = widget.selectionMode;
    // 命中项与集合快照必须在按下的这一刻取：长按会先把这一项选中，
    // 事后再看 selectedIds 就已经变了，取消/选中方向会判反。
    _pressItemAtDown = _itemAt(event.position);
    _sweepAnchorIndex = _pressItemAtDown == null
        ? null
        : widget.items.indexWhere((item) => item.id == _pressItemAtDown!.id);
    _selectedAtDown = Set<String>.of(widget.selectedIds);
  }

  /// 移动中：先定轴（横向占优 = 刷选，否则交还给滚动），再按区间刷选，
  /// 手指靠近上下边缘时还会带动自动滚动。
  void _onPointerMove(PointerMoveEvent event) {
    // 双指期间/缩放锁生效时完全不处理，避免和捏合手势抢指针。
    if (_hadPinch || kPinchLock.value) return;
    if (!_dragCandidate) return;
    _dragCurrent = event.position;
    final delta = event.position - _dragStart;
    final ax = delta.dx.abs();
    final ay = delta.dy.abs();
    if (_dragAxis == null) {
      // 8dp 死区：手指轻微抖动不算手势，否则一次点击也会被判成刷选。
      if (ax < 8 && ay < 8) return;
      // 长按刚把页面带进编辑态的那一次手势：长按已经成立，
      // 手指无论往哪个方向动都算刷选（不用先左右划一下）；
      // 其余情况仍要求横向明显占优，避免手一抖的斜线把整页刷上。
      final armedByLongPress =
          !_selectModeAtDown &&
          widget.selectionMode &&
          _pressItemAtDown != null;
      // 横向要明显占优（留 20% 余量）才算刷选：否则手一抖的斜线会被判成刷选，
      // 接着往下拖就会把「起点格 → 末尾格」之间整页都刷上。
      if (armedByLongPress || ax >= ay * 1.2) {
        // 只有已经在选择态里才把滑动当成刷选，否则交还给页面滑动
        if (!widget.selectionMode) {
          _dragAxis = 'x';
          _dragCandidate = false;
          return;
        }
        // 已经在编辑态，或这次手势是长按进来的（长按已成立）：
        // 以按下的那一项为锚点继续刷选，手指滑到格子外面也照样算
        if (!_selectModeAtDown &&
            widget.selectionMode &&
            _sweepAnchorIndex == null &&
            _pressItemAtDown != null) {
          _sweepAnchorIndex = widget.items.indexWhere(
            (item) => item.id == _pressItemAtDown!.id,
          );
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
    // 双指手势的收尾会渲染一两帧多余的指针事件，延迟解锁避免被当成翻页。
    if (pinned) releasePinchLock();
  }

  /// 取消事件等价于抬手：系统抢走手势时同样要清状态，否则会一直卡在锁定态。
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

  /// 格子长按的统一入口：双指手势期间不进入编辑态。
  ///
  /// 第二根手指落下后，格子内 GestureDetector 的长按计时器并不会自动取消，
  /// 500ms 到点仍会回调——双指捏合时页面就会莫名切进编辑态。这里在真正
  /// 上报前再检查一次指针状态：只要本次手势出现过第二根手指，或捏合锁
  /// 已经生效，就吞掉这次长按。
  void _handleCellLongPress(MediaItem item) {
    if (_activePointers > 1 || _hadPinch || kPinchLock.value) return;
    widget.onLongPress?.call(item);
  }

  /// 屏幕坐标命中的那一项（取第一个包含该点的格子）。
  MediaItem? _itemAt(Offset globalPosition) {
    final point = globalPosition;
    // 用格子矩形做命中测试而不是按行列算下标：布局由 SliverGrid 决定，
    // 自己按间距推算容易在取整和滚动偏移上出偏差。
    for (final item in widget.items) {
      final rect = safeGlobalRect(_cellKey(item.id));
      if (rect != null && rect.contains(point)) return item;
    }
    return null;
  }

  /// 起止区间刷选：从按下那一格到手指当前那一格之间的内容全部选中。
  ///
  /// 用「列表下标区间」而不是行列坐标：自动滚动时上方的格子会滚出视口，
  /// 以前按行计算会因为找不到那几行而把区间重算，导致已经勾选的内容被取消。
  ///
  /// 每次移动事件都会调一次，只处理「已布局」的格子；自动滚动时区间因此会
  /// 随可视范围推进，而不是一开始就把整页算完。
  void _applySweep(Offset globalPoint) {
    // 每帧重算可见矩形的映射：未布局的格子拿不到矩形被跳过。可见格子通常
    // 只有一两屏，这点遍历远比维护一份随时会失效的缓存划算。
    final rects = <int, Rect>{};
    final items = <String, MediaItem>{};
    for (var i = 0; i < widget.items.length; i++) {
      final item = widget.items[i];
      final rect = safeGlobalRect(_cellKey(item.id));
      if (rect == null) continue;
      rects[i] = rect;
      items[item.id] = item;
    }
    if (rects.isEmpty) return;

    // 把屏幕坐标换算成格子下标：先看是否命中，否则投影到最近的格子。
    int locate(Offset point) {
      for (final entry in rects.entries) {
        if (entry.value.contains(point)) return entry.key;
      }
      if (rects.isEmpty) return -1;
      // 落在空白处（行间缝隙、网格边缘、行尾空白）：
      // 把点投影到「最近的一行 + 该行最近的一列」，
      // 手指在行间空隙或行尾空白时都只会落在下一行/本行，而不是吸附到最远端。
      final tops = <double>[];
      final rows = <double, List<int>>{};
      rects.forEach((index, rect) {
        double? key;
        // 3px 容差把同一行的 top 归并成一个键：布局取整会让同行的 top
        // 出现亚像素差异，不归并的话「同一行」会被切成好几组。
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
      // 行内挑水平距离最近的一列：落在行尾空白时会吸到最后一列，
      // 而不是直接跳到下一行开头。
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
    // 手指仍在同一格里：区间没变，不必重复算回调（这是滑动时最常见的路径）。
    if (current == _lastSweepIndex) return;
    _lastSweepIndex = current;
    final start = anchor < current ? anchor : current;
    final limit = anchor < current ? current : anchor;

    final next = <String>{};
    for (var i = start; i <= limit && i < widget.items.length; i++) {
      next.add(widget.items[i].id);
    }

    // 区间缩小时把移出区间的项恢复成按下前的状态
    for (final id in _sweepApplied.difference(next)) {
      final item = items[id];
      if (item == null) continue;
      if (_selectedAtDown.contains(id)) {
        widget.onBrushSelect?.call(item);
      } else {
        widget.onBrushDeselect?.call(item);
      }
    }
    for (final id in next) {
      if (_sweepApplied.contains(id)) continue;
      final item = items[id];
      if (item == null) continue;
      // 只有「新进入区间」的项才回调，方向由按下时的状态决定：
      // 起点本来选中就走取消，否则走选中。
      if (_deselecting) {
        widget.onBrushDeselect?.call(item);
      } else {
        widget.onBrushSelect?.call(item);
      }
    }
    _sweepApplied
      ..clear()
      ..addAll(next);
  }

  /// 手指靠近上下边缘时启动自动滚动，越贴边越快。
  void _updateAutoScroll() {
    final offset = safeGlobalOffset(_stackKey);
    final size = safeSize(_stackKey);
    if (offset == null || size == null) return;
    final height = size.height;
    final dy = _dragCurrent.dy - offset.dy;
    // 90dp 触发区：盖住视口上/下边缘的一条带状区域，手指一进去就开始滚，
    // 而在中间正常刷选时不会误触。
    const edge = 90.0;
    if (dy < edge) {
      // t 从 0（贴在边缘线上）到 1（拖到顶部之外），速度随之线性加快。
      final t = (1 - (dy / edge)).clamp(0.0, 1.0);
      _startAutoScroll(-(4 + 14 * t));
    } else if (dy > height - edge) {
      final t = (1 - ((height - dy) / edge)).clamp(0.0, 1.0);
      _startAutoScroll(4 + 14 * t);
    } else {
      _stopAutoScroll();
    }
  }

  /// 启动/更新自动滚动速度。
  ///
  /// 副作用：已在滚动时只改 [_scrollStep]，不重建定时器——否则每帧都新建
  /// 一个 Timer，速度也会抖。4~18 px/帧（约 240~1080 px/秒）是刻意选的
  /// 区间：慢档够细腻，快档再快就选不准起止项了。
  void _startAutoScroll(double step) {
    _scrollStep = step;
    if (_autoScroll != null) return;
    // 16ms ≈ 60fps：与屏幕刷新对齐，滚动看起来才连续。
    _autoScroll = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!_effectiveController.hasClients) return;
      final position = _effectiveController.position;
      final next = (_effectiveController.offset + _scrollStep).clamp(
        0.0,
        position.maxScrollExtent,
      );
      // 已经到顶/到底：不再 jumpTo，省掉每帧的空转。
      if ((next - _effectiveController.offset).abs() < 0.5) return;
      _effectiveController.jumpTo(next);
      // 手指没动，但格子已经滚到手指下面了：必须重算一次刷选区间。
      _applySweep(_dragCurrent);
    });
  }

  /// 停掉自动滚动，并把步长归零；否则定时器若还有一帧残响，会按旧速度再滚。
  void _stopAutoScroll() {
    _autoScroll?.cancel();
    _autoScroll = null;
    _scrollStep = 0;
  }

  // ---------------- 构建 ----------------

  /// 入口：先量可用宽度，移动模式走另一套自绘布局，其余包一层指针监听。
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // build 是宽度的唯一可靠来源；移动模式靠它反推格子边长。
        _gridWidth = constraints.maxWidth;
        if (widget.reorderMode) return _buildMoveGrid(context);
        return Listener(
          // translucent：格子缝隙与四周留白也算命中。否则从缝隙起手滑动会
          // 直接丢事件，刷选要「恰好按在图上」才能开始。
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerCancel,
          // Stack 撑满滚动区，作为自动滚动推算上下边缘的坐标基准。
          child: Stack(key: _stackKey, children: [_buildGrid(context)]),
        );
      },
    );
  }

  /// 普通浏览/选择态的滚动区：可选头部 + 每组一个日期表头与 SliverGrid。
  Widget _buildGrid(BuildContext context) {
    // 不分组时造一个「假组」复用同一套构建代码，避免两条排版分支。
    final groups = widget.groupByDay
        ? _group(widget.items)
        : <_DayGroup>[_DayGroup(items: widget.items)];
    // 按组全选只在编辑态且页面接入了回调时出现；浏览态表头不占按钮位。
    final selectGroup = widget.selectionMode ? widget.onSelectGroup : null;
    final slivers = <Widget>[
      if (widget.header != null) SliverToBoxAdapter(child: widget.header),
      for (final group in groups) ...[
        if (widget.groupByDay)
          SliverToBoxAdapter(
            child: _DateHeader(
              date: group.date,
              count: group.items.length,
              columns: widget.columns,
              // 全选态按组内可见项判断：筛选后只看得到的这些
              allSelected:
                  selectGroup != null &&
                  group.items.every(
                    (item) => widget.selectedIds.contains(item.id),
                  ),
              onSelectAll: selectGroup == null
                  ? null
                  : () => selectGroup(group.items),
            ),
          ),
        _animatedGrid(context, group),
      ],
      SliverToBoxAdapter(child: SizedBox(height: widget.bottomPadding)),
    ];
    return ValueListenableBuilder<bool>(
      valueListenable: kPinchLock,
      builder: (context, pinch, _) {
        // 两层监听只包住 CustomScrollView，且 slivers 在外部只算一次：
        // 锁状态变化时重建的是一棵很浅的子树，格子不会被重新构建。
        return ValueListenableBuilder<bool>(
          valueListenable: _selectLock,
          builder: (context, selecting, _) {
            // 跨 8 / 12 列时分组整套换掉，逐格补间会让表头与格子错位；
            // 按约定整页淡入：先显示新分组，再从背景里亮起来。
            return FadeTransition(
              opacity: _groupFadeOpacity,
              child: CustomScrollView(
                controller: _effectiveController,
                // 刷选/缩放期间禁止滚动：手指横向移动时内容不能跟着走。
                // 其余时候仍保留 Bouncing + AlwaysScrollable，列表再短也能下拉。
                physics: (pinch || selecting)
                    ? const NeverScrollableScrollPhysics()
                    : const BouncingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics(),
                      ),
                slivers: slivers,
              ),
            );
          },
        );
      },
    );
  }

  /// 一组格子的 sliver 外壳。
  ///
  /// 只把 [SliverGrid] 包进 [AnimatedBuilder]：补间每帧只重建可见组附近的
  /// 这一小段，分组结构、表头与其它的 sliver 不跟着重建。
  Widget _animatedGrid(BuildContext context, _DayGroup group) {
    // 只加左右内边距，上下留给表头与 bottomPadding：SliverPadding 加纵向
    // 内边距会在每个分组之间再插一段空白，分组间距就翻倍了。
    return SliverPadding(
      padding: EdgeInsets.only(
        left: widget.padding.left,
        right: widget.padding.right,
      ),
      sliver: AnimatedBuilder(
        animation: _columnMorph,
        builder: (context, _) => _buildGroupGrid(context, group),
      ),
    );
  }

  /// 按当前「显示列数」构造一组的网格。
  ///
  /// 显示值落在整数上时走原来的固定列数委托（静止时零额外开销）；
  /// 补间中小数部分不为零，就在上下两套整数列布局之间逐格插值。
  Widget _buildGroupGrid(BuildContext context, _DayGroup group) {
    // clamp(1, 32)：最小 1 列避免除零；上限 32 防止外部传值过大把
    // 格子压到不可见的宽度（正常范围由仓库的 min/maxColumns 限制）。
    final display = _columnMorph.columns.clamp(1.0, 32.0);
    final pair = columnMorphPair(display, min: 1, max: 32);
    final items = group.items;
    final childDelegate = SliverChildBuilderDelegate(
      (context, index) =>
          _buildCell(context, item: items[index], columns: display),
      childCount: items.length,
    );

    if (pair.isSingle) {
      final columns = pair.lower;
      if (_masonryAt(columns)) {
        final aspects = <double>[
          for (final item in items)
            masonryAspectRatio(
              width: item.width,
              height: item.height,
              forceSquare: item.isVideo,
            ),
        ];
        return SliverGrid(
          gridDelegate: _MasonryGridDelegate(
            crossAxisCount: columns,
            spacing: _spacing,
            aspectRatios: aspects,
          ),
          delegate: childDelegate,
        );
      }
      return SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: _spacing,
          crossAxisSpacing: _spacing,
          // 正方形格子：childAspectRatio 默认 1，缩略图本来就按 box
          // 裁切，竖长的视频也统一成方块。
        ),
        delegate: childDelegate,
      );
    }

    return SliverGrid(
      gridDelegate: ColumnMorphGridDelegate(
        // 条目列表换了也要重排：瀑布流的中间帧位置依赖每项的宽高比。
        signature: (
          pair.lower,
          pair.upper,
          pair.fraction,
          widget.columns,
          widget.masonry,
          identityHashCode(group.items),
        ),
        layoutFor: (width) => morphGridLayout(
          crossAxisExtent: width,
          pair: pair,
          build: (columns, extent) =>
              _displayGridLayout(group, columns, extent),
        ),
      ),
      delegate: childDelegate,
    );
  }

  /// 中间帧某一整数列数的布局；正方形走 O(1) 公式，瀑布流走缓存的预计算。
  SliverGridLayout _displayGridLayout(
    _DayGroup group,
    int columns,
    double crossAxisExtent,
  ) {
    if (_masonryAt(columns)) {
      return _MasonrySliverLayout(
        _cachedMasonryLayout(group, columns, crossAxisExtent),
      );
    }
    return regularGridLayout(
      crossAxisExtent: crossAxisExtent,
      columns: columns,
      spacing: _spacing,
    );
  }

  /// 补间期间用到的瀑布流布局：同一组同一列数只算一次。
  ///
  /// 键里带分组日期、条目数与首尾 id：分组内容变了就自然换一份，
  /// 不会把旧布局套在新内容上。补间结束（或换分组）时整表清空。
  MasonryTileLayout _cachedMasonryLayout(
    _DayGroup group,
    int columns,
    double crossAxisExtent,
  ) {
    final items = group.items;
    final key =
        '${group.date.microsecondsSinceEpoch}|${items.length}|'
        '${items.isEmpty ? '' : items.first.id}|'
        '${items.isEmpty ? '' : items.last.id}|'
        '$columns|${crossAxisExtent.toStringAsFixed(1)}';
    return _morphMasonryCache.putIfAbsent(
      key,
      () => _layoutForGroup(group, columns, true, crossAxisExtent),
    );
  }

  /// 补间到某一整数列数时是否按瀑布流排。
  ///
  /// 目标列数直接用页面传入的 [MediaGridView.masonry]（页面按自身规则推导，
  /// 例如小于 4 列自动瀑布流）；中间帧不是目标值时按同一条规则推导。
  bool _masonryAt(int columns) => columns == widget.columns
      ? widget.masonry
      : masonryEnabledForColumns(columns);

  /// 单个格子：把外部数据加工成 [_MediaCell] 需要的参数。
  ///
  /// key 用按 id 缓存的 GlobalKey，有两个用途：刷选锚点/恢复滚动位置时要按
  /// id 反查 RenderBox；列表顺序变化时 State 跟着条目走而不是跟着下标走。
  /// cornerLabel 返回空串也当没有——外部常用 '' 表示无。
  Widget _buildCell(
    BuildContext context, {
    required MediaItem item,
    required double columns,
  }) {
    final corner = widget.cornerLabel?.call(item);
    final bottomLeft = widget.bottomLeftLabel?.call(item);
    return _MediaCell(
      key: _cellKey(item.id),
      cornerLabel: (corner == null || corner.isEmpty) ? null : corner,
      bottomLeftLabel: (bottomLeft == null || bottomLeft.isEmpty)
          ? null
          : bottomLeft,
      item: item,
      // 列数越多格子越小，角标/勾选圈按比例缩，否则 12 列时角标会盖住整张图。
      // 用连续显示值：补间过程中角标也随格子一起平滑缩放。
      scale: (3 / columns).clamp(0.55, 1.0),
      selectionMode: widget.selectionMode,
      selected: widget.selectedIds.contains(item.id),
      showBadge: !widget.hideBadges,
      heroTag: widget.onTapWithHero == null
          ? null
          : viewerHeroTag(_heroScope, item.id),
      onTap: () {
        // 双指缩放还没结束时的「残留点击」：忽略，否则一次捏合会误开大图。
        if (kPinchLock.value) return;
        final withHero = widget.onTapWithHero;
        if (withHero != null) {
          withHero(item, _heroScope);
        } else {
          widget.onTap!(item);
        }
      },
      // 只在编辑态把按钮热区分出来；其余情况整格点击都交给 onTap。
      onSelectionToggle: widget.selectionMode
          ? widget.onSelectionToggle == null
                ? null
                : () {
                    if (kPinchLock.value) return;
                    widget.onSelectionToggle!(item);
                  }
          : null,
      onLongPress: widget.onLongPress == null
          ? null
          : () => _handleCellLongPress(item),
    );
  }

  // ---------------- 移动模式（自绘拖拽层，不用 Draggable/Overlay） ----------------
  // 自绘而不是 Overlay：格子仍在原来的 Stack 里，松手时只需换一组坐标，
  // 没有 Overlay 插入/移除的闪断，也不受滚动视口裁剪。

  /// 移动模式的本地副本：拖拽期间在这里改顺序，松手后才通过
  /// [MediaGridView.onReorderList] 通知外部。原因见 [_endMove]。
  List<MediaItem> _moveItems = const <MediaItem>[];

  /// 移动层自己的基准坐标（普通模式的 [_stackKey] 在这套布局里不适用）。
  final GlobalKey _moveStackKey = GlobalKey();

  /// 正被拖动的条目 id 与手指的本地坐标；非空即代表「拖动中」。
  String? _movingId;
  Offset? _movingPointer;

  /// 当前格子边长，由 [_buildMoveGrid] 在布局阶段写入，命中测试要用。
  double _movingCell = 0;

  /// 自由排序时全表共用的组键：所有条目落在同一组，拖动不再受日期限制。
  static final DateTime _moveSingleDay = DateTime.fromMillisecondsSinceEpoch(0);

  /// 分组的「天」键：与浏览态共用同一套粒度（列数多时按年/月聚合）。
  ///
  /// 移动模式最少按 4 列布局（见 [_buildMoveGrid]），这里用同一下限，
  /// 避免 2 / 3 列时表头粒度与格子列数对不上。
  /// [MediaGridView.reorderAcrossDays] 打开时统一返回同一个键。
  DateTime _dayOf(MediaItem item) => widget.reorderAcrossDays
      ? _moveSingleDay
      : galleryGroupKey(item.createdAt, widget.columns.clamp(4, 32));

  /// 判断外部传入的顺序是否已变：变了才重置本地副本，避免每条通知都重建列表。
  bool _sameOrder(List<MediaItem> a, List<MediaItem> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }

  /// 按「日期分组 + 固定列数」算出每个格子的左上角位置，供布局与命中测试共用。
  /// 每天占 44px 表头 + 若干行格子，这样分组之间不会互相重叠。
  ///
  /// 纯计算、不缓存：顺序一变就要重算，缓存反而要在 [_moveTo] 里处处失效；
  /// 条目数量级是几百，这点取模乘加的代价可以忽略。
  List<_MoveSlot> _moveSlots(double columns, double cell) {
    // cols 要参与 % 和 ~/，必须是 int；clamp 上下限与浏览态保持一致，
    // 这样两种模式下每行格数相同，切换时不会突然多/少一列。
    final cols = columns.toInt().clamp(1, 32);
    final days = <DateTime, List<MediaItem>>{};
    for (final item in _moveItems) {
      (days[_dayOf(item)] ??= <MediaItem>[]).add(item);
    }
    // 与浏览态一致：默认倒序（最新在上），正序时最早在上。
    final order = days.keys.toList()
      ..sort((a, b) => widget.ascending ? a.compareTo(b) : b.compareTo(a));
    final slots = <_MoveSlot>[];
    // 自由排序没有日期表头：格子直接从顶部排，组间也不留 44px。
    // 默认模式起始 y = 44，为第一组的日期表头留位（表头画在 top - 40 处）。
    final heading = !widget.reorderAcrossDays;
    double y = heading ? 44 : 0;
    for (final day in order) {
      final group = days[day]!;
      for (var i = 0; i < group.length; i++) {
        slots.add(
          _MoveSlot(
            item: group[i],
            left: widget.padding.left + (i % cols) * (cell + _spacing),
            top: y + (i ~/ cols) * (cell + _spacing),
          ),
        );
      }
      // (n + cols - 1) ~/ cols：向上取整算行数，末行不满也算一行。
      final rows = (group.length + cols - 1) ~/ cols;
      y += rows * (cell + _spacing) + (heading ? 44 : 0);
    }
    return slots;
  }

  /// 每天分组标题需要的偏移（在 _moveSlots 里已按 44px 预留）。
  ///
  /// 只返回内容底部而不是总高：调用方用它撑 SizedBox，末尾 44px 表头位
  /// 加到总高里会让底部多出一块空白。
  double _moveTotalHeight(double columns, double cell) {
    final slots = _moveSlots(columns, cell);
    double maxBottom = 0;
    for (final slot in slots) {
      final bottom = slot.top + cell;
      if (bottom > maxBottom) maxBottom = bottom;
    }
    return maxBottom;
  }

  /// 长按开始拖动：把手指的全局坐标转成移动层本地坐标。
  ///
  /// 只在起点记一次坐标基准；拖动中若重新取基准，手指与格子会随滚动错位。
  void _startMove(String itemId, Offset globalPosition) {
    final offset = safeGlobalOffset(_moveStackKey);
    if (offset == null) return;
    final local = globalPosition - offset;
    setState(() {
      _movingId = itemId;
      _movingPointer = local;
    });
  }

  /// 拖动中：更新幽灵格位置，并尝试把它放到手指命中的格子上。
  ///
  /// 每次移动事件都会重建整个移动层（Stack 里是全量 Positioned，没有懒
  /// 加载），所以重排在 [_moveTo] 里判重，位置没变时不做无用功。
  void _updateMove(Offset globalPosition) {
    if (_movingId == null) return;
    final stack = _moveStackKey.currentContext?.findRenderObject();
    final origin = safeGlobalOffset(_moveStackKey);
    // RenderBox 在布局完成前拿不到，origin 也可能因为重建而短暂取空。
    if (stack is! RenderBox || origin == null) return;
    final local = globalPosition - origin;
    final columns = widget.columns.clamp(4, 32);
    final cell = _movingCell;
    // 首帧还没算出边长：此时做命中测试会拿 0 宽矩形，必定落空。
    if (cell <= 0) return;
    final target = _moveIdAt(local, columns, cell);
    setState(() {
      _movingPointer = local;
      if (target != null) _moveTo(target);
    });
  }

  /// 命中测试：按 [_moveSlots] 算出的矩形逐格判断，返回手指下方的条目 id。
  String? _moveIdAt(Offset local, int columns, double cell) {
    for (final slot in _moveSlots(columns.toDouble(), cell)) {
      final rect = Rect.fromLTWH(slot.left, slot.top, cell, cell);
      if (rect.contains(local)) return slot.item.id;
    }
    return null;
  }

  /// 交换模式下的目标格（松手时才互换）；插入模式下始终为 null。
  String? _hoverId;

  /// 让被拖条目与目标格换位。
  ///
  /// 跨日期分组（[_dayOf] 不同）直接放弃：只允许在同一天内调整顺序，
  /// 避免条目跑到不属于它的日期段里。
  void _moveTo(String targetId) {
    final from = _moveItems.indexWhere((e) => e.id == _movingId);
    final to = _moveItems.indexWhere((e) => e.id == targetId);
    if (from < 0 || to < 0 || from == to) return;
    if (_dayOf(_moveItems[from]) != _dayOf(_moveItems[to])) return;
    if (!widget.moveInsert) {
      // 交换模式：拖动过程不重排，只记住目标，松手时才互换（旧的位置跳变手感）
      if (_hoverId != targetId) {
        setState(() => _hoverId = targetId);
      }
      return;
    }
    // 插入模式：边拖边排，把被拖项从原位移除后插到目标下标处。
    final next = List<MediaItem>.of(_moveItems);
    final moved = next.removeAt(from);
    next.insert(to, moved);
    // 不调 setState：调用方 _updateMove 已经在一个 setState 里重建了。
    _moveItems = next;
  }

  /// 松手：交换模式下在此刻完成互换，然后清空拖动状态并向上报告新顺序。
  ///
  /// 副作用：无论是否真的移动过，只要结束拖动就会回调
  /// [MediaGridView.onReorderList]——调用方应自行比对顺序，避免无谓写盘。
  void _endMove() {
    if (_movingId == null) return;
    if (!widget.moveInsert && _hoverId != null) {
      final from = _moveItems.indexWhere((e) => e.id == _movingId);
      final to = _moveItems.indexWhere((e) => e.id == _hoverId);
      if (from >= 0 && to >= 0 && from != to) {
        final next = List<MediaItem>.of(_moveItems);
        final tmp = next[to];
        next[to] = next[from];
        next[from] = tmp;
        _moveItems = next;
      }
    }
    _hoverId = null;
    final ids = <String>[for (final item in _moveItems) item.id];
    setState(() {
      _movingId = null;
      _movingPointer = null;
    });
    widget.onReorderList?.call(ids);
  }

  /// 移动模式的整页布局：一个可滚动的 Stack，全部格子按坐标绝对定位。
  ///
  /// 与浏览态用 SliverGrid 不同，这里必须自己算坐标——拖动时格子要在
  /// 相邻格之间做位置动画，Sliver 的顺序重排做不到「原地平滑移动」。
  /// 代价是没有懒加载：所有条目一次性建完。
  Widget _buildMoveGrid(BuildContext context) {
    // 外部顺序变了（新导入、删除）就重置本地副本；拖动中不重置，
    // 否则会把手上的这一次拖拽直接打断。
    if (_movingId == null && !_sameOrder(_moveItems, widget.items)) {
      _moveItems = List<MediaItem>.of(widget.items);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        _gridWidth = constraints.maxWidth;
        final side = _gridWidth - widget.padding.left - widget.padding.right;
        // 移动模式最少 4 列：2 / 3 列时格子太大，且页面会把排序入口
        // 统一成 4 列。这里再兜一层，防止排序中双指捏合到 2 / 3 列。
        final columns = widget.columns.clamp(4, 32);
        // 扣掉列间距再均分：与浏览态的 SliverGrid 算法不同，
        // 这里手算边长，才能精确控制每个格子的 left/top。
        final cell = side > 0
            ? (side - _spacing * (columns - 1)) / columns
            : 0.0;
        // 宽度还没量出来（首帧或被 0 约束）：整页先不渲，
        // 否则格子边长会被算成 0 或负数，坐标全乱。
        if (cell <= 0) return const SizedBox.shrink();
        _movingCell = cell;
        final slots = _moveSlots(columns.toDouble(), cell);
        final total = _moveTotalHeight(columns.toDouble(), cell);

        // 表头单独收集后放在格子前面：Stack 按顺序绘制，表头在下层，
        // 拖动中的幽灵格才能压住它（clipBehavior: none 保证不被裁）。
        // 自由排序（项目束视图）没有日期语义，整块不画表头。
        final headers = <Widget>[];
        if (!widget.reorderAcrossDays) {
          DateTime? seenDay;
          for (final slot in slots) {
            final day = _dayOf(slot.item);
            // slots 已按日期分段连续排列，只需和「上一个」比较就能识别新的一天。
            if (seenDay == day) continue;
            seenDay = day;
            // 每次出现新的一天时全量数一遍当天条数：循环总量仍是 O(n²)，但
            // 只在分组边界处触发，条目数量级下可以接受。
            final count = _moveItems.where((e) => _dayOf(e) == day).length;
            headers.add(
              Positioned(
                // 表头必须拿到有界宽度：它内部的 Row 用了 Expanded，
                // 只给 left 会让宽度变成无限，布局直接抛异常（整页白屏）。
                // 左右给出与浏览态一致的内容区，内部 14 内边距由表头自己处理。
                left: widget.padding.left,
                right: widget.padding.right,
                top: slot.top - 40,
                child: _DateHeader(date: day, count: count, columns: columns),
              ),
            );
          }
        }

        final cellList = <Widget>[];
        for (final slot in slots) {
          final dragging = slot.item.id == _movingId;
          final isTarget = _hoverId != null && slot.item.id == _hoverId;
          // 被拖的格子与交换模式的目标格都加描边高亮，提示「会落到这里」。
          final emphasize = dragging || isTarget;
          // 拖动中的格子跟着手指走（-cell/2 让它以手指为圆心）；
          // 其余格子用各自算好的槽位坐标。
          final left = dragging && _movingPointer != null
              ? _movingPointer!.dx - cell / 2
              : slot.left;
          final top = dragging && _movingPointer != null
              ? _movingPointer!.dy - cell / 2
              : slot.top;
          cellList.add(
            AnimatedPositioned(
              // key 按条目 id 而不是下标：重排时 Flutter 才知道是「同一格
              // 换了位置」，从而播放位置动画，而不是重建一个新的 widget。
              key: ValueKey<String>('move_${slot.item.id}'),
              // 跟手的那一格不能有补间（否则会拖出橡皮筋感）；
              // 其余格子 180ms 足够看清换位，又不至于让拖动显得迟滞。
              duration: dragging
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              left: left,
              top: top,
              width: cell,
              height: cell,
              child: GestureDetector(
                // opaque：格子是透明容器，不设 opaque 的话落在缩略图
                // 留白处的长按收不到事件。
                behavior: HitTestBehavior.opaque,
                onLongPressStart: (details) =>
                    _startMove(slot.item.id, details.globalPosition),
                onLongPressMoveUpdate: (details) =>
                    _updateMove(details.globalPosition),
                onLongPressEnd: (_) => _endMove(),
                // 手势被系统打断（来电、返回手势）也要收尾，否则会卡在拖动态。
                onLongPressCancel: _endMove,
                child: AnimatedScale(
                  // 按下感：被拖动的格子与目标格缩到 0.9。
                  scale: emphasize ? 0.9 : 1,
                  // 130ms + easeOut：比换位的 180ms 略快，视觉上先「捏起」
                  // 再滑走，层次更清楚。
                  duration: const Duration(milliseconds: 130),
                  curve: Curves.easeOut,
                  child: Opacity(
                    // 0.85 而不是更透：还要能看清拖的是哪张图；
                    // 同时与底下的原位格子区分开。
                    opacity: dragging ? 0.85 : 1,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // radius: 0：移动模式里格子是硬边方块，圆角会让
                        // 拖到缝隙时露出底下的背景。
                        MediaThumbnail(
                          item: slot.item,
                          radius: 0,
                          showBadge: !widget.hideBadges,
                        ),
                        if (emphasize)
                          DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.all(
                                // 强调蓝：拖动项与目标项共用同一个颜色，
                                // 一眼能看出「这两格要互换」。
                                color: const Color(0xFF2F6BFF),
                                // 2dp：描边要在彩色缩略图上依然清楚。
                                width: 2,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        return SingleChildScrollView(
          controller: _effectiveController,
          // 拖动中禁止滚动：手指在边缘时内容不能自己跑，
          // 否则幽灵格和原位会对不上号。
          physics: _movingId != null
              ? const NeverScrollableScrollPhysics()
              : const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
          child: SizedBox(
            // 内容高 + 外部要求的底部留白：留白让最后一行能滚出
            // 底部工具栏的遮挡范围。
            height: total + widget.bottomPadding,
            child: Stack(
              key: _moveStackKey,
              // none：表头画在 top - 40，第一组的表头会超出 Stack 上边界，
              // 裁掉就看不见了。
              clipBehavior: Clip.none,
              children: [...headers, ...cellList],
            ),
          ),
        );
      },
    );
  }

  /// 按日期把条目切成若干组，组内保持传入顺序。
  ///
  /// 只在 build 与锚点修正里调用：每组对应一个表头 + 一个 SliverGrid，
  /// 分组本身不做缓存，items 一变就重新分一次（O(n) + 排序）。
  List<_DayGroup> _group(List<MediaItem> items) =>
      _groupsFor(items, widget.columns, widget.groupByDay, widget.ascending);

  /// 以指定列数 / 分组开关计算分组；锚点修正需要同时拿到旧、新两份。
  List<_DayGroup> _groupsFor(
    List<MediaItem> items,
    int columns,
    bool groupByDay,
    bool ascending,
  ) {
    if (!groupByDay) return <_DayGroup>[_DayGroup(items: items)];
    final groups = <DateTime, List<MediaItem>>{};
    for (final item in items) {
      // 分组粒度随列数走：>=12 按年、>=8 按月、其余按天（与 galleryGroupKey 一致），
      // 保证大列数下同年/同月的项目真正合并到一个标题下。
      final key = galleryGroupKey(item.createdAt, columns);
      (groups[key] ??= <MediaItem>[]).add(item);
    }
    // 默认倒序：新内容在最上面，符合相册的时间线直觉；正序则反过来。
    final keys = groups.keys.toList()
      ..sort((a, b) => ascending ? a.compareTo(b) : b.compareTo(a));
    return [for (final key in keys) _DayGroup(date: key, items: groups[key]!)];
  }
}

/// 移动模式里一个格子的位置快照（绝对坐标，单位 dp）。
///
/// 同时供布局（Positioned）与命中测试（Rect.contains）使用，
/// 两边用同一份数据，才不会出现「看到的位置」和「拖到的位置」不一致。
class _MoveSlot {
  const _MoveSlot({required this.item, required this.left, required this.top});

  final MediaItem item;
  final double left;
  final double top;
}

/// 浏览态的一个日期分组：表头文案 + 该组的条目。
class _DayGroup {
  /// date 缺省时取首条的时间；空列表退回 1970，避免在生产表头时访问
  /// first 抛 RangeError（空组本身不应出现，这里只是防御）。
  _DayGroup({required this.items, DateTime? date})
    : date = date ?? (items.isEmpty ? DateTime(1970) : items.first.createdAt);

  final DateTime date;
  final List<MediaItem> items;
}

/// 瀑布流的 SliverGrid 委托：把预计算的格子位置交给 Flutter 的 SliverGrid。
///
/// 用 SliverGrid 而不是第三方 SliverMasonryGrid：后者在列数变化时会重建
/// 从 0 到当前可见项的所有子项来算滚动修正，列表一长就卡；而且它的滚动
/// 长度靠逐项布局得出，先滚到中段再改列数很容易跳。这里的格子位置是纯
/// 函数算出来的，滚动范围、可见区间都能直接给出，也就能在改列数前精确
/// 修正滚动偏移。
class _MasonryGridDelegate extends SliverGridDelegate {
  _MasonryGridDelegate({
    required this.crossAxisCount,
    required this.spacing,
    required this.aspectRatios,
  });

  final int crossAxisCount;
  final double spacing;

  /// 每个条目的宽高比（已按 2/3~3/2 夹住，视频为 1）。
  final List<double> aspectRatios;

  // 布局结果按「可用宽度」缓存：滚动时 SliverGrid 每次 layout 都会向
  // 委托要 layout，不缓存就会每帧重算整组条目的位置。
  MasonryTileLayout? _tiles;
  double? _tilesWidth;
  int _tilesColumns = 0;
  List<double>? _tilesAspects;

  MasonryTileLayout _tilesFor(double crossAxisExtent) {
    final cached = _tiles;
    if (cached != null &&
        _tilesWidth == crossAxisExtent &&
        _tilesColumns == crossAxisCount &&
        identical(_tilesAspects, aspectRatios)) {
      return cached;
    }
    final tiles = computeMasonryTileLayout(
      aspectRatios: aspectRatios,
      columns: crossAxisCount,
      crossAxisExtent: crossAxisExtent,
      spacing: spacing,
    );
    _tiles = tiles;
    _tilesWidth = crossAxisExtent;
    _tilesColumns = crossAxisCount;
    _tilesAspects = aspectRatios;
    return tiles;
  }

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    return _MasonrySliverLayout(_tilesFor(constraints.crossAxisExtent));
  }

  @override
  bool shouldRelayout(covariant _MasonryGridDelegate oldDelegate) {
    return crossAxisCount != oldDelegate.crossAxisCount ||
        spacing != oldDelegate.spacing ||
        !listEquals(aspectRatios, oldDelegate.aspectRatios);
  }
}

/// 把 [MasonryTileLayout] 翻译成 SliverGrid 认识的几何信息。
class _MasonrySliverLayout extends SliverGridLayout {
  const _MasonrySliverLayout(this.tiles);

  final MasonryTileLayout tiles;

  @override
  SliverGridGeometry getGeometryForChildIndex(int index) {
    // 越界兜一个零高度几何：空分组或滚动越界时 SliverGrid 仍会先取一次
    // 几何信息，直接抛 RangeError 会把整页打崩。
    if (index < 0 || index >= tiles.length) {
      return SliverGridGeometry(
        scrollOffset: tiles.totalExtent,
        crossAxisOffset: 0,
        mainAxisExtent: 0,
        crossAxisExtent: tiles.tileExtent,
      );
    }
    return SliverGridGeometry(
      scrollOffset: tiles.mainAxisOffsets[index],
      crossAxisOffset: tiles.crossAxisOffsets[index],
      mainAxisExtent: tiles.mainAxisExtents[index],
      crossAxisExtent: tiles.tileExtent,
    );
  }

  @override
  double computeMaxScrollOffset(int childCount) => tiles.totalExtent;

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) {
    if (tiles.length == 0) return 0;
    // 横跨视口上沿的格子可能起始于 scrollOffset - maxExtent 以内；
    // 比这更早的格子必然已经完全滚出视口。先二分收窄，再顺序找第一个
    // 真正与视口相交的格子。
    final earliestPossible = scrollOffset - tiles.maxExtent;
    var low = 0;
    var high = tiles.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (tiles.mainAxisOffsets[mid] <= earliestPossible) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    for (var i = low; i < tiles.length; i++) {
      if (tiles.mainAxisOffsets[i] + tiles.mainAxisExtents[i] > scrollOffset) {
        return i;
      }
    }
    return tiles.length - 1;
  }

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) {
    if (tiles.length == 0) return 0;
    // 最后一个起点不晚于缓存区末端的格子；它之后开始的格子不可能落进来。
    var low = 0;
    var high = tiles.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (tiles.mainAxisOffsets[mid] <= scrollOffset) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return (low - 1).clamp(0, tiles.length - 1);
  }
}

/// 分组表头：日期文案 + 条目数。
///
/// 两种模式共用：浏览态把它放进 SliverToBoxAdapter，移动模式用 Positioned
/// 摆到预留的 44px 区域里，所以内部只负责内容与内边距，不带定位。
class _DateHeader extends StatelessWidget {
  const _DateHeader({
    required this.date,
    required this.count,
    // 默认 4 只是兜底；调用方都会显式传当前列数，让文案粒度（年/月/日）
    // 与网格密度保持一致。
    this.columns = 4,
    this.allSelected = false,
    this.onSelectAll,
  });

  final DateTime date;
  final int count;
  final int columns;

  /// 该组是否已全部选中；仅在 [onSelectAll] 非空时有意义
  final bool allSelected;

  /// 编辑态下点「全选」：切到该页去增删这一组的选中项；浏览态传 null
  final VoidCallback? onSelectAll;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    // 带按钮时把上 18 / 下 8 收到 12 / 2：28 高按钮居中后整块仍是 46 高，
    // 进入编辑态时表头不撑高，按住的那一格也不会被推走。
    final selecting = onSelectAll != null;
    return Padding(
      // 左右 14 与移动模式里表头的 Positioned.left 对齐。
      padding: selecting
          ? const EdgeInsets.fromLTRB(14, 12, 14, 2)
          : const EdgeInsets.fromLTRB(14, 18, 14, 8),
      child: ConstrainedBox(
        // 至少 32：按钮与日期文字垂直居中，且表头总高与浏览态一致；
        // 用最小高度而不是固定高度，系统放大字号时文字不会被压扁
        constraints: BoxConstraints(minHeight: selecting ? 32 : 0),
        child: Row(
          children: [
            // 日期与数量占左侧剩余宽度；日期过长时省略，绝不与右侧按钮重叠
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      galleryGroupLabel(date, columns, strings: s),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        // 14 号字 + w500：比正文略重，但不至于抢过缩略图。
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '$count',
                    // 12 号 + onSurfaceVariant：数量是辅助信息，
                    // 用弱化色避免和日期争焦点。
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            // 编辑态才出现的整组全选，固定贴在表头最右端
            if (selecting)
              DayHeaderSelectAll(
                allSelected: allSelected,
                onPressed: onSelectAll!,
              ),
          ],
        ),
      ),
    );
  }
}

/// 网格里的单个格子：缩略图 + 按下/选中缩放 + 角标与勾选圈。
///
/// 做成 StatefulWidget 只为了 [_pressed] 这个瞬时状态——按压缩放需要
/// 跟手，放进上层会让整页网格随一次按下重建。
class _MediaCell extends StatefulWidget {
  const _MediaCell({
    super.key,
    required this.item,
    required this.scale,
    required this.selectionMode,
    required this.selected,
    required this.showBadge,
    required this.onTap,
    this.onSelectionToggle,
    this.onLongPress,
    this.cornerLabel,
    this.bottomLeftLabel,
    this.heroTag,
  });

  final MediaItem item;

  /// 角标/文字的统一缩放系数（由列数推出，见 `_buildCell`）。
  final double scale;
  final bool selectionMode;
  final bool selected;
  final bool showBadge;
  final VoidCallback onTap;

  /// 共享元素 tag；非空时把缩略图包进 Hero，供查看器转场飞行。
  ///
  /// 由 [MediaGridView.onTapWithHero] 决定；tag 里带网格实例作用域，
  /// 不同页面里同样的媒体不会误配对。
  final String? heroTag;

  /// 编辑态下点在右上角勾选按钮热区时的回调；为空时整格点击都走 [onTap]。
  final VoidCallback? onSelectionToggle;

  final VoidCallback? onLongPress;

  /// 右上角角标（选择态下让位给勾选圆圈）
  final String? cornerLabel;

  /// 左下角纯文字标签（黑色常规字重、白色阴影，见
  /// [MediaGridView.bottomLeftLabel]）
  final String? bottomLeftLabel;

  @override
  State<_MediaCell> createState() => _MediaCellState();
}

/// 只管理三档缩放：按下 0.9、选中常驻 0.92、其余 1。
///
/// 用 Listener 而不是 GestureDetector 判按下：Listener 不参与手势竞技场，
/// 外层刷选/缩放的识别不会被这里的按下逻辑干扰。
class _MediaCellState extends State<_MediaCell> {
  bool _pressed = false;

  /// 勾选按钮的可点热区边长：按钮本身只有 21dp，直接按图形点很难命中，
  /// 这里放宽到 44dp（常见的最小可触控尺寸），并把热区锚在右上角。
  /// 只影响单击；横向滑动刷选仍从整个格子起手，范围不变。
  static const double _toggleHitExtent = 44;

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

  /// 缩略图本体；开启共享元素时包一层 Hero。
  ///
  /// 角标 / 勾选圈 / 日期文字都留在 Stack 里，不参与飞行——它们是格子的
  /// UI，不是用户点中的那张内容。
  Widget _buildHeroThumbnail() {
    Widget thumbnail() => MediaThumbnail(
      item: widget.item,
      // 0 圆角：格子之间只隔 1dp，圆角会露出背景色形成网格感。
      radius: 0,
      showBadge: widget.showBadge,
      scale: widget.scale,
    );
    final tag = widget.heroTag;
    if (tag == null) return thumbnail();
    return Hero(
      tag: tag,
      // 返回时从内容实际显示区域缩回这一格：推入时由查看器那端的
      // createRectTween 负责，弹出时由这里负责，两个方向共用同一套矩形。
      createRectTween: _heroRectTween,
      // 飞行期间原位保留一张缩略图：网格不会出现被挖空的格子。
      placeholderBuilder: (context, size, child) => thumbnail(),
      child: thumbnail(),
    );
  }

  /// 生成 Hero 矩形补间：返回时从查看器的实际显示区域缩回这一格。
  ///
  /// 项目束的竖向流顶部会让出状态栏高度（见 BundleStage 的 ListView
  /// padding），返回方向的起点也要同步下移，和推入时保持同一条路径。
  RectTween _heroRectTween(Rect? begin, Rect? end) {
    final bundle = widget.item.isBundle;
    return viewerHeroRectTween(
      begin,
      end,
      viewerBox: Offset.zero & MediaQuery.sizeOf(context),
      aspect: _heroAspectRatio(),
      topAligned: bundle,
      topInset: bundle ? MediaQuery.paddingOf(context).top : 0,
    );
  }

  /// 飞行时内容的宽高比（宽 / 高）；旧数据没有尺寸时返回 null。
  ///
  /// 项目束自身没有文件尺寸，用第一张封面的尺寸：返回时缩回封面图的
  /// 实际比例，而不是整屏。只有真正发生 Hero 飞行时才会读仓库。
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

  /// 标脏前先判一下：指针事件很密，重复 setState 会白白重建这一格。
  void _press() {
    if (_pressed) return;
    setState(() => _pressed = true);
  }

  /// 抬起、取消、或手指滑出格子时都走这里，保证不会「按下了却回不去」。
  void _release() {
    if (!_pressed) return;
    setState(() => _pressed = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Listener(
      onPointerDown: (_) => _press(),
      onPointerMove: (event) {
        // 手指拖出格子就立刻复位：此时按下的语义已经变成「刷选」，
        // 再保持缩小会让用户以为这一格被选中了。
        final box = context.findRenderObject() as RenderBox?;
        if (box == null || !box.attached) return;
        final local = box.globalToLocal(event.position);
        if (!(Offset.zero & box.size).contains(local)) _release();
      },
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: GestureDetector(
        // opaque：缩略图/占位本身不吸收命中，不设 opaque 时点在图上也可能
        // 收不到点击，整块格子只有真正画了内容的像素才响应。
        behavior: HitTestBehavior.opaque,
        // 用 onTapUp 而不是 onTap：需要点击坐标来判断是否落在勾选按钮热区。
        // 编辑态（onSelectionToggle 非空）只把右上角交给勾选，整格其余部分
        // 仍然打开查看器。
        onTapUp: (details) {
          final toggle = widget.onSelectionToggle;
          if (widget.selectionMode &&
              toggle != null &&
              _hitsSelectionToggle(details.localPosition)) {
            toggle();
            return;
          }
          widget.onTap();
        },
        onLongPress: widget.onLongPress,
        child: AnimatedScale(
          // 选中态缩到 0.92 而不是 1：给「已选」一个静态的视觉反馈，
          // 比只靠勾选圈更容易一眼扫出来。
          scale: _pressed ? 0.9 : (widget.selected ? 0.92 : 1),
          // 140ms 介于跟手（0ms）和换位动画（180ms）之间。
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _buildHeroThumbnail(),
              if (!widget.selectionMode && widget.cornerLabel != null)
                Positioned(
                  // 5*scale 是角标到格子边缘的固定视觉留白，随格子大小缩放。
                  right: 5 * widget.scale,
                  top: 5 * widget.scale,
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: 6 * widget.scale,
                      vertical: 3 * widget.scale,
                    ),
                    decoration: BoxDecoration(
                      // 55% 黑底：压在任意亮度的缩略图上都能读清白字。
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(6 * widget.scale),
                    ),
                    child: Text(
                      widget.cornerLabel!,
                      style: TextStyle(
                        // 10.5 是角标基准字号；乘 scale 后最小时约 5.8，
                        // 仍可辨认，再小就没有阅读价值了。
                        fontSize: 10.5 * widget.scale,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                        // height 1.0：去掉字体自带行距，让胶囊高度贴合文字。
                        height: 1.0,
                      ),
                    ),
                  ),
                ),
              if (widget.bottomLeftLabel != null)
                Positioned(
                  // 与右上角角标同一套「5*scale」贴边距离；左下角空着，
                  // 不与会占据右下角的视频时长 / 项目束张数角标打架。
                  left: 5 * widget.scale,
                  bottom: 5 * widget.scale,
                  child: Text(
                    widget.bottomLeftLabel!,
                    style: TextStyle(
                      // 比右上角角标（10.5）大一档：分数是 AI 结果的主要
                      // 信息，密集网格里也要先读得清。不画胶囊，黑色常规
                      // 字重，靠一圈白色阴影从任意亮度的缩略图上「浮」出来。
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
                  // 勾选圈不随 scale 缩：高列数下格子本身就很小，再乘 0.55
                  // 圆圈会小到看不出是否勾选。
                  right: 5,
                  top: 5,
                  child: AnimatedContainer(
                    // 120ms：选/不选切换要快，慢于格子本身 140ms 的缩放
                    // 会让两段动画看起来不同步。
                    duration: const Duration(milliseconds: 120),
                    width: 21,
                    height: 21,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      // 未选中填 18% 黑：半透明深色圆让白描边看起来是个空心
                      // 圈；选中则填主题主色，与全局选择态用色一致。
                      color: widget.selected
                          ? scheme.primary
                          : Colors.black.withValues(alpha: 0.18),
                      border: Border.all(
                        // 90% 白描边，把圆圈从缩略图里「抠」出来。
                        color: Colors.white.withValues(alpha: 0.9),
                        // 1.4dp：比 1dp 更稳，高 DPI 下也不会细到看不见。
                        width: 1.4,
                      ),
                    ),
                    child: widget.selected
                        ? const Icon(
                            Icons.check_rounded,
                            // 14 号图标塞进 21dp 圈里，四周各留 3.5dp。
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
