// 「系统相册」页：只读浏览系统 MediaStore，多选后导入到本应用。
//
// 关系：时间线页/相册页展示的只是「应用内已导入」的内容，导入入口由
// widgets/system_gallery_sheet.dart 打开本页（embedded 模式）。本页只负责
// 「挑」，复制、去重、进度与结果交给 widgets/import_flow.dart →
// GalleryRepository.importSystemAssets。
// 取舍：系统媒体一律按 content:// URI 交给原生取缩略图，页面不缓存媒体本体；
// 列表一次查询而非分页，为的是让刷选/全选始终作用在一个完整集合上。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_common.dart';
import '../l10n/strings_system_gallery.dart';
import '../models/media_item.dart';
import '../models/system_asset.dart';
import '../services/gallery_repository.dart';
import '../services/native_gallery.dart';
import '../utils/app_state.dart';
import '../utils/column_morph.dart';
import '../utils/formatters.dart';
import '../utils/layout_probe.dart';
import '../utils/pinch_columns.dart';
import '../widgets/empty_view.dart';
import '../widgets/media_thumbnail.dart';
import '../widgets/scroll_rail.dart';
import '../widgets/import_flow.dart';
import '../widgets/snack.dart';
import '../widgets/system/system_asset_tile.dart';
import '../widgets/system/system_day_header.dart';
import '../widgets/system/system_filter_bar.dart';
import '../widgets/system/system_notice.dart';
import '../widgets/system/system_selection_bar.dart';

/// 「系统相册」页：浏览系统相册（MediaStore），多选后导入到本应用。
///
/// 以 [embedded] 方式打开时，作为底部弹出层嵌在模态里使用。
class SystemGalleryPage extends StatefulWidget {
  const SystemGalleryPage({
    super.key,
    this.presetAlbumId,
    this.targetBundleId,
    this.embedded = false,
    this.onRequestClose,
  });

  /// 导入的目标相册：由打开本页的入口指定，为空时用导入弹层的默认选择
  final String? presetAlbumId;

  /// 导入的目标项目束：不为空时跳过「选相册」选项，直接把图片并进该束
  final String? targetBundleId;

  /// 以底部弹出层的方式展示：不再渲染 Scaffold / AppBar
  final bool embedded;

  /// 关闭按钮回调（embedded 模式下由弹出层提供）
  final VoidCallback? onRequestClose;

  @override
  State<SystemGalleryPage> createState() => _SystemGalleryPageState();
}

/// 「系统相册」页的状态：权限 → 查询 → 按日分组 → 选择/刷选 → 导入。
///
/// 「勾选了什么」与「哪些已经导入过」分开维护：_selected 是本次要提交的
/// 集合（已导入项默认就勾上，因此取消勾选等于「要处理应用内副本」），
/// _importedKeys 只是判定用快照，每次 _load 时从仓库重建。
///
/// 副作用集中在两处：_load 会在一个 setState 里改写十余个字段（刻意不拆，
/// 否则列表先闪一帧空数据）；刷选只在差集非空时才 setState。
class _SystemGalleryPageState extends State<SystemGalleryPage>
    with TickerProviderStateMixin {
  /// 原生通道封装是无状态的，整页复用一个 const 实例
  static const NativeGallery _native = NativeGallery();

  /// 单次查询的条数上限：本页不分页，超过上限的更早内容不会进列表
  static const int _pageSize = 3000;

  GalleryPermission _permission = GalleryPermission.denied;

  /// 只有「列表为空」时才显示转圈：有旧数据时刷新走 RefreshIndicator
  bool _loading = true;

  /// 读取失败文案；仅在自身列表为空时整页展示，不顶掉已有内容
  String? _error;

  /// 应用了相册/类型/未导入筛选之后要展示的资产，顺序沿用原生返回
  List<SystemAsset> _assets = const <SystemAsset>[];

  /// 系统里的相册目录（含封面），只给顶部筛选芯片用
  List<SystemBucket> _buckets = const <SystemBucket>[];

  /// 勾选中的资产（key 为 selectionKey）；切换筛选时会被裁到可见集合
  final Map<String, SystemAsset> _selected = <String, SystemAsset>{};

  /// 类型筛选；null 表示图片和视频都要（原生按 'all' 查询）
  MediaKind? _filter;

  /// 只显示还没导入到应用里的内容
  // 默认只看没导入过的内容（用户要求「未导入」默认就是打开状态）
  bool _onlyNew = true;

  /// 当前相册与类型筛选下的全部数量（不受「未导入」影响），用于顶部数量文案。
  int _totalCount = 0;

  /// 已导入资产本体，导入时用来平铺展示被取消勾选的项目
  final Map<String, SystemAsset> _importedAssets = <String, SystemAsset>{};

  /// 本次会话里被取消勾选的「已导入」项目
  final Set<String> _deselectedImported = <String>{};

  /// 已导入到应用里的系统媒体（key 与 SystemAsset.selectionKey 一致）
  Set<String> _importedKeys = <String>{};

  /// 当前选中的系统相册目录；null 表示「全部」
  int? _bucketId;

  /// 网格列数（双指可调，最小 4、最大 6）；真值始终与仓库里的
  /// systemColumns 同步。实际排版用的是 [_columnMorph] 的连续显示值。
  double _columns = 4;

  /// 列数切换动画：显示值可以带小数，网格在相邻两套整数列布局之间插值。
  late final ColumnMorphController _columnMorph;

  /// 滑动批量选择：一次按下的全部中间状态，_brushReset 时整体归零
  Offset? _brushStart;

  /// 起点那一格是否已选中：决定这一笔是「整段选中」还是「整段取消」
  bool _brushDeselect = false;

  /// 手势主轴：只有 'h' 才进入刷选，'v' 让位给列表的竖向滚动
  String? _dragAxis;

  /// 起点格的位置与它在 _assets 里的下标；锚点一次定死，滚动中不漂移
  Offset? _sweepAnchorPoint;
  int? _sweepAnchorIndex;

  /// 上一帧已经刷过的 key，用差集算出新增/撤销，避免整块重建
  final Set<String> _sweepApplied = <String>{};

  /// 刷选期间锁住列表滚动（与 kPinchLock 一起决定 physics）
  final ValueNotifier<bool> _selectLock = ValueNotifier<bool>(false);

  /// 列表控制器；自动滚动与 ScrollRail 共用同一份
  final ScrollController _scrollController = ScrollController();

  /// 列表在屏幕上的矩形，手指靠近上下边缘时按它估算滚动速度
  final GlobalKey _scrollAreaKey = GlobalKey();

  /// 边缘自动滚动的定时器；_sweepStep 是每帧位移（像素，带方向）
  Timer? _sweepScroll;
  double _sweepStep = 0;

  /// 最近一次指针位置：定时器 tick 里用它重新计算刷选区间
  Offset _lastSweepPoint = Offset.zero;

  /// 双指捏合改列数（4–6 列，第二指落下即锁定滚动）
  ///
  /// 上限沿用仓库的 maxSystemColumns：系统相册页不开放 8 列，避免进入
  /// 「按月」分组粒度（该粒度下不再有整页淡入，表头与格子会直接替换）。
  late final PinchColumnGesture _pinch = PinchColumnGesture(
    current: () => _columns.round(),
    apply: (columns) {
      if (columns == _columns.round()) return;
      // 4–6 列始终处于「按天」分组，布局只有列数差异，可以逐格补间。
      _columnMorph.animateTo(columns);
      setState(() {
        _columns = columns.toDouble();
        // 按新列数重切现有可见资产，不重新查询原生相册。
        _groups = groupSystemAssets(_assets, columns: _columns.round());
      });
      // 系统相册的列数独立保存，不再跟图片页联动
      context.read<GalleryRepository>().setSystemColumns(columns);
    },
    min: GalleryRepository.minSystemColumns,
    max: GalleryRepository.maxSystemColumns,
  );

  /// 每格一个 GlobalKey：滑动批量选择按指针落点命中，日期分组后依然准确
  final Map<String, GlobalKey> _cellKeys = <String, GlobalKey>{};

  /// 按拍摄日期分组后的资产（系统相册页与时间线保持一致的日期分类）
  List<SystemDayGroup> _groups = const <SystemDayGroup>[];

  /// 首帧只同步列数并起一次读取；权限与查询都是异步的，结果回来自行 setState
  @override
  void initState() {
    super.initState();
    // 直接用仓库里的值（仓库 setter 已经做过 4–6 的收敛），避免二次 clamp 把用户设置吃掉
    _columns = context.read<GalleryRepository>().systemColumns.toDouble();
    // 动画从仓库列数起步；之后由捏合手势把目标交给控制器。
    _columnMorph = ColumnMorphController(
      vsync: this,
      initialColumns: _columns.round(),
    );
    _initialize();
  }

  /// 释放监听与控制器；定时器必须显式停，否则 pop 之后还在推滚动位置
  @override
  void dispose() {
    _selectLock.dispose();
    _stopSweepAutoScroll();
    _scrollController.dispose();
    _columnMorph.dispose();
    super.dispose();
  }

  /// 滚动条拖动时的日期标签：按「日期表头 + 若干行」的估算高度走遍分组。
  ///
  /// 只估算不实测：拖动时逐个格子量尺寸太贵，表头高度加行数乘格高已经
  /// 足够判断当前落在哪一天。
  String _labelAt(double offset, AppStrings strings) {
    // 分组还没建好（首帧）或页面已销毁时返回空串，气泡不显示
    if (_groups.isEmpty || !mounted) return '';
    // 与网格对齐：宽度扣掉左右各 12 的 SliverPadding
    final width = MediaQuery.sizeOf(context).width - 24;
    // 收敛到手势的取值区间，避免动画中的小数算出非法的格宽
    final columns = _columns.round().clamp(4, 8);
    // 与 SliverGrid 的 mainAxisSpacing / crossAxisSpacing 保持一致
    const spacing = 1.0;
    final cell = width > 0
        ? (width - spacing * (columns - 1)) / columns
        : 100.0;
    // 表头 16+8 的上下 padding 加上一行标题，取整到 46
    const headerHeight = 46.0;
    var cursor = 0.0;
    for (final group in _groups) {
      // 向上取整：最后不足一行也按一整行算高度
      final rows = (group.assets.length + columns - 1) ~/ columns;
      final height = headerHeight + rows * (cell + spacing);
      if (offset < cursor + height) {
        return formatDayHeader(group.date, strings: strings);
      }
      cursor += height;
    }
    // 偏移超出估算总高（到底回弹时会出现），退回最后一天
    return formatDayHeader(_groups.last.date, strings: strings);
  }

  /// 记录这一笔的起点与起点格；此时还不进入刷选，要等移动超过死区。
  void _brushDown(PointerDownEvent event) {
    // 双指捏合进行中：这些指针属于缩放手势，不参与选择
    if (kPinchLock.value) return;
    _brushStart = event.position;
    _sweepAnchorPoint = event.position;
    // 落点可能压在格子间的 1px 缝上，此时留空，首次 move 再就近取锚点
    final pressed = _assetAt(event.position);
    _sweepAnchorIndex = pressed == null
        ? null
        : _assets.indexWhere(
            (asset) => asset.selectionKey == pressed.selectionKey,
          );
    _sweepApplied.clear();
    _dragAxis = null;
    _brushDeselect = false;
  }

  /// 移动超过死区才判定主轴：横向=刷选，纵向=交给列表滚动。
  void _brushMove(PointerMoveEvent event) {
    if (kPinchLock.value) return;
    final start = _brushStart;
    if (start == null) return;
    final delta = event.position - start;
    if (_dragAxis == null) {
      // 8px 死区：按下时的手指抖动不该被当成拖动
      if (delta.dx.abs() < 8 && delta.dy.abs() < 8) return;
      if (delta.dx.abs() >= delta.dy.abs()) {
        _dragAxis = 'h';
        _selectLock.value = true;
        // 起点格已选中 → 整笔改为取消；未选中 → 整笔都是选中
        final first = _assetAt(start);
        _brushDeselect =
            first != null && _selected.containsKey(first.selectionKey);
      } else {
        _dragAxis = 'v';
        return;
      }
    }
    // 竖向手势让给列表：后续 move 全部丢弃，直到本次抬手
    if (_dragAxis != 'h') return;
    _lastSweepPoint = event.position;
    _applySweep(event.position);
    _updateSweepAutoScroll();
  }

  /// 抬手或手势取消：清空这一笔的全部中间状态并解锁滚动。
  void _brushReset() {
    _brushStart = null;
    _brushDeselect = false;
    _sweepApplied.clear();
    _sweepAnchorPoint = null;
    _sweepAnchorIndex = null;
    _dragAxis = null;
    if (_selectLock.value) _selectLock.value = false;
    _stopSweepAutoScroll();
  }

  /// 手指贴近视口上下边缘时自动滚动，并持续把经过的行纳入区间。
  ///
  /// 越靠边缘滚得越快（4 → 18 像素/帧），离开感应带就停；拿不到列表矩形
  /// （尚未布局）时也停，避免定时器空转。
  void _updateSweepAutoScroll() {
    final rect = safeGlobalRect(_scrollAreaKey);
    if (rect == null || rect.height <= 0) {
      _stopSweepAutoScroll();
      return;
    }
    // 上下一共两条 90px 宽的感应带
    const edge = 90.0;
    final dy = _lastSweepPoint.dy - rect.top;
    if (dy < edge) {
      // t: 0 在感应带内边界，1 在屏幕最边缘，用来插值速度
      final t = (1 - (dy / edge)).clamp(0.0, 1.0);
      _startSweepAutoScroll(-(4 + 14 * t));
    } else if (dy > rect.height - edge) {
      final t = (1 - ((rect.height - dy) / edge)).clamp(0.0, 1.0);
      _startSweepAutoScroll(4 + 14 * t);
    } else {
      _stopSweepAutoScroll();
    }
  }

  /// 起一个约一帧（16ms）的定时器推进滚动；已在跑时只更新步长。
  void _startSweepAutoScroll(double step) {
    _sweepStep = step;
    // 复用同一个 Timer：手指在感应带里移动只改速度，不重建定时器
    if (_sweepScroll != null) return;
    _sweepScroll = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!_scrollController.hasClients) return;
      final position = _scrollController.position;
      final next = (_scrollController.offset + _sweepStep).clamp(
        0.0,
        position.maxScrollExtent,
      );
      // 已经到顶或到底：不足 1px 就不再 jumpTo，省掉一次无谓的重建
      if ((next - _scrollController.offset).abs() < 0.5) return;
      // 用 jumpTo 而非 animateTo：动画曲线会和手指的刷选抢同一份偏移量
      _scrollController.jumpTo(next);
      _applySweep(_lastSweepPoint);
    });
  }

  /// 停掉自动滚动；幂等，抬手/离边/销毁时都会调用。
  void _stopSweepAutoScroll() {
    _sweepScroll?.cancel();
    _sweepScroll = null;
    _sweepStep = 0;
  }

  /// 每格一个 GlobalKey，并按 key 缓存：重建后仍能按指针位置命中同一格。
  GlobalKey _cellKey(String key) => _cellKeys.putIfAbsent(key, GlobalKey.new);

  /// 指针下方的资产（全局坐标，按每格 RenderBox 命中）
  ///
  /// 线性扫描所有已挂载的格子：只在按下与刷选时调用，条目上限由 _pageSize
  /// 兜住，所以不额外建空间索引。
  SystemAsset? _assetAt(Offset global) {
    for (final asset in _assets) {
      final context = _cellKeys[asset.selectionKey]?.currentContext;
      if (context == null) continue;
      final box = context.findRenderObject() as RenderBox?;
      // 还没布局或已卸载的格子跳过，与 safeGlobalRect 的防御保持一致
      if (box == null || !box.attached || !box.hasSize) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.contains(global)) return asset;
    }
    return null;
  }

  /// 起止区间刷选：按下那一格到当前这一格之间的内容全部选中（或整段取消）。
  ///
  /// 用「列表下标区间」判断：自动滚动时上方的格子滚出视口，按行计算会把区间重算，
  /// 已经勾选的上方内容就会被取消。
  ///
  /// 只对差集动手：区间每次从头重算，但只有进出区间的项会真正改状态，
  /// 长时间按住拖动也不至于每帧重建整页。
  void _applySweep(Offset currentPoint) {
    // 只收已挂载的格子；滚出视口的项没有 RenderBox，但区间仍按列表下标算
    final rects = <int, Rect>{};
    for (var i = 0; i < _assets.length; i++) {
      final context = _cellKeys[_assets[i].selectionKey]?.currentContext;
      if (context == null) continue;
      final box = context.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || !box.hasSize) continue;
      rects[i] = box.localToGlobal(Offset.zero) & box.size;
    }
    if (rects.isEmpty) return;

    // 命中格子；压在 1px 缝上或落在视口外时，取视觉上最近的一格
    int locate(Offset point) {
      for (final entry in rects.entries) {
        if (entry.value.contains(point)) return entry.key;
      }
      var best = -1;
      var bestScore = double.infinity;
      rects.forEach((index, rect) {
        final center = rect.center;
        final dy = (point.dy - center.dy).abs();
        final dx = (point.dx - center.dx).abs();
        // 纵向权重 4 倍：行距只有 1px，横向偏几十像素时仍应算在本行
        final score = dy * 4 + dx;
        if (score < bestScore) {
          bestScore = score;
          best = index;
        }
      });
      return best;
    }

    // 锚点优先用按下时记下的下标，没有就按起点坐标就近定位
    final anchor =
        _sweepAnchorIndex ?? locate(_sweepAnchorPoint ?? currentPoint);
    final current = locate(currentPoint);
    if (anchor < 0 || current < 0) return;
    final from = anchor < current ? anchor : current;
    final limit = anchor < current ? current : anchor;

    final next = <String>{};
    for (var i = from; i <= limit && i < _assets.length; i++) {
      next.add(_assets[i].selectionKey);
    }

    // 与上一帧的区间做差：removed 回滚成原状态，added 应用新状态
    final removed = _sweepApplied.difference(next);
    final added = next.difference(_sweepApplied);
    if (removed.isEmpty && added.isEmpty) return;
    setState(() {
      for (final key in removed) {
        // 先查当前列表，查不到再退回导入快照（防御拖动中途列表被刷新）
        final asset = _assetByKey(key) ?? _importedAssets[key];
        if (asset == null) continue;
        if (_brushDeselect) {
          _selectAsset(asset);
        } else {
          _deselectAsset(asset);
        }
      }
      for (final key in added) {
        final asset = _assetByKey(key);
        if (asset == null) continue;
        if (_brushDeselect) {
          _deselectAsset(asset);
        } else {
          _selectAsset(asset);
        }
      }
      _sweepApplied
        ..clear()
        ..addAll(next);
    });
  }

  /// 按 selectionKey 在可见列表里找本体；找不到返回 null。
  SystemAsset? _assetByKey(String key) {
    for (final asset in _assets) {
      if (asset.selectionKey == key) return asset;
    }
    return null;
  }

  /// 首次进入：先问平台支持与权限，能读才去查媒体。
  ///
  /// 不支持（非 Android）时直接把加载态收掉，让 build 落到「仅支持
  /// Android」的占位页，而不是一直转圈。
  Future<void> _initialize() async {
    if (!NativeGallery.isSupported) {
      setState(() => _loading = false);
      return;
    }
    final permission = await _native.permissionStatus();
    // await 之后页面可能已被 pop，继续 setState 会抛异常
    if (!mounted) return;
    setState(() => _permission = permission);
    if (permission.canRead) {
      await _load();
    } else {
      setState(() => _loading = false);
    }
  }

  /// 走系统授权弹窗；拿到授权（含「部分照片」）就立刻读一次列表。
  Future<void> _requestPermission() async {
    final s = AppStrings.of(context);
    HapticFeedback.selectionClick();
    final permission = await _native.requestPermission();
    if (!mounted) return;
    setState(() => _permission = permission);
    if (permission.canRead) {
      await _load();
    } else {
      // 被拒后只提示去系统设置，不在这里循环请求
      _notify(s.systemPermissionDenied);
    }
  }

  /// 读取相册目录与媒体，并同步「已导入」快照与选择状态。
  ///
  /// 一次做四件事：
  /// 1. 校验并回落相册 id（选中的目录可能因媒体被删而整组消失）；
  /// 2. 查询媒体，再按「未导入」开关在本地过滤出 _assets；
  /// 3. 重建 _importedKeys / _importedAssets 快照；
  /// 4. 丢掉已不可见的选中项与 GlobalKey 缓存，并把已导入项默认勾上。
  ///
  /// 所有字段在一个 setState 里落地：分多次写会让列表先闪一帧空数据。
  /// 失败时保留旧列表，仅在没有内容可显示时才整页报错。
  Future<void> _load() async {
    // 没权限就不查了，避免原生返回空数组把已有列表清空
    if (!_permission.canRead) return;
    // 文案在 await 之前取好：异步查询结束后页面可能已经切走
    final s = AppStrings.of(context);
    setState(() {
      // 有旧数据时不显示全屏转圈，刷新状态交给下拉指示器
      _loading = _assets.isEmpty;
      _error = null;
    });
    try {
      final buckets = await _native.queryBuckets();
      // 选中的相册可能因为媒体被删除而整组消失，此时回落到「全部」。
      var bucketId = _bucketId;
      if (bucketId != null &&
          !buckets.any((bucket) => bucket.bucketId == bucketId)) {
        bucketId = null;
      }
      // limit 只是上限，不分页；排序（拍摄时间倒序）由原生侧给
      final assets = await _native.queryMedia(
        type: _filter?.value ?? 'all',
        bucketId: bucketId,
        limit: _pageSize,
      );
      // 查询期间页面可能已经关闭
      if (!mounted) return;
      final imported = _collectImportedKeys();
      // 「未导入」只能是本地过滤：原生并不知道应用里导过什么
      final visible = _onlyNew
          ? assets
                .where((asset) => !imported.contains(asset.selectionKey))
                .toList()
          : assets;
      setState(() {
        _bucketId = bucketId;
        _importedKeys = imported;
        _importedAssets
          ..clear()
          ..addEntries(<MapEntry<String, SystemAsset>>[
            for (final asset in assets)
              if (imported.contains(asset.selectionKey))
                MapEntry<String, SystemAsset>(asset.selectionKey, asset),
          ]);
        _assets = visible;
        // 顶部文案要「不受未导入过滤」的总数，所以记的是过滤前的长度
        _totalCount = assets.length;
        // 切相册/类型后，之前选中但已不可见的项要一并摘掉，
        // 否则底部计数与「全选」判断会算上隐藏项。
        final visibleKeys = <String>{
          for (final asset in visible) asset.selectionKey,
        };
        _selected.removeWhere((key, _) => !visibleKeys.contains(key));
        // 关键缓存同样裁剪，否则反复切筛选会一直堆着失效的 GlobalKey
        _cellKeys.removeWhere((key, _) => !visibleKeys.contains(key));
        // 系统相册页最多 6 列，始终按天聚合（分组键见 galleryGroupKey）
        _groups = groupSystemAssets(visible, columns: _columns.round());
        // 一直保持编辑模式：已导入到应用里的内容默认就已经勾选
        for (final asset in visible) {
          if (imported.contains(asset.selectionKey)) {
            _selectAsset(asset);
          }
        }
        _buckets = buckets;
        _loading = false;
      });
    } catch (error) {
      debugPrint('读取系统相册失败: $error');
      if (!mounted) return;
      setState(() {
        // 保留旧列表：刷新失败不该把已经看到的内容变成空白页
        _loading = false;
        _error = s.systemLoadFailed;
      });
    }
  }

  /// 换类型筛选：先记下条件，再整表重查（过滤发生在原生 SQL 里）。
  Future<void> _setFilter(MediaKind? filter) async {
    setState(() => _filter = filter);
    await _load();
  }

  /// 换相册目录：同上，重查后 _load 会顺带裁掉不可见的选择。
  Future<void> _setBucket(int? bucketId) async {
    setState(() => _bucketId = bucketId);
    await _load();
  }

  /// 收集应用里已经导入过的系统媒体 key
  ///
  /// 拼法必须与 SystemAsset.selectionKey（kind_id）完全一致，否则「已导入」
  /// 判定会全部落空，已导入的内容会被当成新内容再导入一次。
  Set<String> _collectImportedKeys() {
    final repo = context.read<GalleryRepository>();
    return <String>{
      for (final item in repo.items)
        // originId 为空说明不是从系统相册来的（例如应用内生成的副本）
        if (item.originId != null) '${item.kind.value}_${item.originId}',
    };
  }

  /// 选中：顺带把它从「被取消勾选的已导入项」里摘掉
  void _selectAsset(SystemAsset asset) {
    _selected[asset.selectionKey] = asset;
    _deselectedImported.remove(asset.selectionKey);
  }

  /// 取消选中：已导入过的要记下来，导入时统一询问
  void _deselectAsset(SystemAsset asset) {
    // 本来就没选中：直接返回，别把未选中的项误记成「被取消勾选」
    if (_selected.remove(asset.selectionKey) == null) return;
    if (_importedKeys.contains(asset.selectionKey)) {
      _deselectedImported.add(asset.selectionKey);
    }
  }

  /// 点按一格：在选中/取消之间切换。
  void _toggle(SystemAsset asset) {
    // 双指捏合期间的点按不参与选择，避免收尾时误选
    if (kPinchLock.value) return;
    HapticFeedback.selectionClick();
    setState(() {
      if (_selected.containsKey(asset.selectionKey)) {
        _deselectAsset(asset);
      } else {
        _selectAsset(asset);
      }
    });
  }

  /// 点「导入」时统一确认：被取消勾选的「已导入」项目要怎么处理。
  ///
  /// 三种出口：取消（整个导入中止，返回 false）、保留并导入（应用内副本
  /// 不动）、移除后导入（副本进「最近删除」，系统相册里的原文件不动）。
  ///
  /// 返回 true 只表示「可以继续导入」；待问集合会顺带清空。
  Future<bool> _askAboutDeselected() async {
    // 文案在弹层与删除操作之前取好：跨 await 后 context 可能已失效
    final s = AppStrings.of(context);
    final keys = _deselectedImported.toList(growable: false);
    final removed = <SystemAsset>[
      for (final key in keys)
        if (_importedAssets[key] != null) _importedAssets[key]!,
    ];
    // 快照里找不到（列表刷新过）就没什么可问的，直接放行
    if (removed.isEmpty) return true;
    final repo = context.read<GalleryRepository>();
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 2, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.systemDeselectedTitle(removed.length),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                s.systemDeselectedBody,
                style: TextStyle(
                  fontSize: 11.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                // 高度约两行半缩略图：再多就滚动，别把弹层顶满
                constraints: const BoxConstraints(maxHeight: 208),
                child: GridView.count(
                  // 固定 4 列：只用来认出是哪几项，不追求大图
                  crossAxisCount: 4,
                  mainAxisSpacing: 5,
                  crossAxisSpacing: 5,
                  physics: const BouncingScrollPhysics(),
                  children: [
                    for (final asset in removed)
                      SystemThumbnail(
                        asset: asset,
                        radius: 0,
                        showBadge: false,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(sheetContext).pop('cancel'),
                      child: Text(s.cancel),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(sheetContext).pop('keep'),
                      child: Text(s.systemKeepAndImport),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonal(
                  onPressed: () => Navigator.of(sheetContext).pop('delete'),
                  child: Text(s.systemRemoveCopiesAndImport),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted) return false;
    // 下滑关闭（null）等同取消：不导入，避免用户以为已经导进去了
    if (choice == null || choice == 'cancel') return false;
    if (choice == 'delete') {
      final ids = <String>[];
      for (final asset in removed) {
        for (final item in repo.items) {
          // 类型要一起比：图片与视频在 MediaStore 里是各自编号的
          if (item.originId == asset.id &&
              item.kind.value == asset.kind.value) {
            ids.add(item.id);
          }
        }
      }
      if (ids.isNotEmpty) {
        // 先取提示通道：await 之后 context 可能已经失效
        final snack = GallerySnackChannel.of(context);
        await repo.deleteItems(ids);
        if (!mounted) return false;
        snack?.show(s.systemCopiesTrashed(ids.length));
      }
    }
    if (!mounted) return false;
    // 已处理完，清空待问集合，避免下次导入重复弹窗
    setState(_deselectedImported.clear);
    return true;
  }

  /// 日期表头最右端的「全选」：只增删这一组，不动其它日期已选的内容。
  ///
  /// 复用 _selectAsset / _deselectAsset：整组取消已导入项时，同样会记入
  /// _deselectedImported，导入前的确认流程与逐项取消一致。
  void _toggleGroup(List<SystemAsset> assets) {
    if (assets.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      final allSelected = assets.every(
        (asset) => _selected.containsKey(asset.selectionKey),
      );
      for (final asset in assets) {
        if (allSelected) {
          _deselectAsset(asset);
        } else {
          _selectAsset(asset);
        }
      }
    });
  }

  /// 全选/取消全选：_assets 已是当前筛选后的可见集合，直接按它判断。
  void _selectAllVisible() {
    setState(() {
      // 已经全选 → 取消；否则补齐，不会动到已隐藏的选择
      if (_selected.length == _assets.length) {
        for (final asset in _assets) {
          _deselectAsset(asset);
        }
      } else {
        for (final asset in _assets) {
          _selectAsset(asset);
        }
      }
    });
  }

  /// 反选当前列表里的内容
  ///
  /// 先整批取消、再按旧集合补选：等价于逐项取反，但复用了 _selectAsset /
  /// _deselectAsset 的副作用（已导入项的「被取消勾选」记录）。
  void _invertVisible() {
    HapticFeedback.selectionClick();
    setState(() {
      // 先快照：下面的循环正在改写 _selected
      final previous = Set<String>.of(_selected.keys);
      for (final asset in _assets) {
        _deselectAsset(asset);
      }
      for (final asset in _assets) {
        if (!previous.contains(asset.selectionKey)) _selectAsset(asset);
      }
    });
  }

  /// 统一提示入口：全页只从这里弹轻提示，样式集中在一处。
  void _notify(String message) => showGallerySnack(context, message);

  /// 提交导入：先处理被取消勾选的已导入项，再走导入流程。
  ///
  /// embedded 模式下导入成功直接请求父级关闭弹层（刷新由父级做）；
  /// 独立页面则清空选择并重读，让这些项变成「已导入」状态。
  Future<void> _commitSelection() async {
    final assets = _selected.values.toList(growable: false);
    // 按钮只在有选择时出现，这里只是兜底
    if (assets.isEmpty) return;
    if (_deselectedImported.isNotEmpty) {
      // 先问清楚：返回 false 表示用户取消，整个导入都要中止
      final proceed = await _askAboutDeselected();
      if (!proceed || !mounted) return;
    }
    // 导入弹层自带选项页与进度页；返回 null 表示用户中途取消
    final outcome = await startImportFlow(
      context,
      assets,
      presetAlbumId: widget.presetAlbumId,
      targetBundleId: widget.targetBundleId,
    );
    if (!mounted) return;
    // 只有确实导入了才刷新/关闭；全部失败时留在原地，方便重试
    if (outcome != null && outcome.imported > 0) {
      if (widget.embedded) {
        // 弹层模式：交给父级关闭并刷新，自己不做 setState
        widget.onRequestClose?.call();
        return;
      }
      setState(_selected.clear);
      await _load();
    }
  }

  /// 页面骨架：embedded 走「弹出层头部 + 列表」，否则套 Scaffold/AppBar。
  ///
  /// targetName 只在指定了目标相册 / 项目束时才查仓库，用于副标题提示导入去处。
  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    // watch 而不是 read：相册改名 / 项目束张数变化后副标题要跟着变
    final repo = context.watch<GalleryRepository>();
    final albumName = widget.presetAlbumId == null
        ? null
        : repo.albumById(widget.presetAlbumId!)?.name;
    // 项目束入口：副标题里的「将导入到」显示束名（张数会随导入实时变）
    final targetName =
        widget.targetBundleId == null
        ? albumName
        : repo.itemById(widget.targetBundleId!)?.fileName;

    // 列表只构建一次，两种壳共用，避免切换形态时丢掉滚动状态
    final body = _buildStack(context, targetName, s);
    if (widget.embedded) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildSheetHeader(context, targetName, s),
          Expanded(child: body),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        // 标题栏保持全透明，滚动内容从栏下穿过
        // 标题下挂一行状态副标题：比塞进 actions 更能容纳长文案
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(s.systemTitle),
            Text(
              _subtitle(targetName, s),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: _appBarActions(s),
      ),
      body: body,
    );
  }

  /// 弹出层里的头部：拖动条 + 标题 + 操作。
  ///
  /// 关闭按钮优先用父级给的 onRequestClose（要顺带播放收起动画），
  /// 没有才退回 Navigator.maybePop，所以这一页也能当作普通路由打开。
  Widget _buildSheetHeader(
    BuildContext context,
    String? albumName,
    AppStrings s,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        const SizedBox(height: 8),
        Container(
          // 42×4 的拖动条：尺寸对齐 Material 底部弹层的观感
          width: 42,
          height: 4,
          decoration: BoxDecoration(
            color: scheme.onSurfaceVariant.withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Padding(
          // 左 18 对齐正文，右 8 贴住图标按钮的默认内边距
          padding: const EdgeInsets.fromLTRB(18, 10, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      s.systemImportSheetTitle,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      _subtitle(albumName, s),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              // 与整页模式共用同一套操作，只是并进了头部这一行
              ..._appBarActions(s),
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
                onPressed:
                    widget.onRequestClose ??
                    () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 顶栏操作：全选/反选（有内容时）与刷新（有权限时）。
  ///
  /// 两枚按钮都受权限把关：没授权时点了也读不到数据，索性不占位置。
  /// 全选与反选共用一个图标，轻点全选、长按反选，省掉一个图标位。
  List<Widget> _appBarActions(AppStrings s) {
    return [
      if (_permission.canRead && _assets.isNotEmpty)
        // 轻点：全选 / 取消全选；长按：反选
        InkResponse(
          onTap: _selectAllVisible,
          onLongPress: _invertVisible,
          // 22 的涟漪半径，接近 IconButton 的默认视觉尺寸
          radius: 22,
          child: Padding(
            // 手动补 10 的内边距，把 InkResponse 的点击区域撑到可点
            padding: const EdgeInsets.all(10),
            child: Icon(
              _selected.length == _assets.length && _assets.isNotEmpty
                  ? Icons.deselect_rounded
                  : Icons.select_all_rounded,
              semanticLabel: _selected.length == _assets.length
                  ? s.systemDeselectAllSemantics
                  : s.systemSelectAllSemantics,
            ),
          ),
        ),
      if (_permission.canRead)
        IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _load),
    ];
  }

  /// 列表 + 悬浮的「已选 N 项」操作条。
  ///
  /// 用 Stack 而不是把操作条塞进列表尾部：选择变化时列表不该被重建，
  /// 操作条也要始终浮在可视区内，不必滚到底才能看到。
  Widget _buildStack(BuildContext context, String? albumName, AppStrings s) {
    return Stack(
      children: [
        _buildBody(albumName, s),
        if (_selected.isNotEmpty)
          Positioned(
            left: 16,
            right: 16,
            // 弹层里贴着安全区；整页模式抬到 104，避开底部导航栏
            bottom: widget.embedded
                ? 16 + MediaQuery.paddingOf(context).bottom
                : 104,
            child: SystemSelectionBar(
              count: _selected.length,
              onClear: () => setState(_selected.clear),
              onCommit: _commitSelection,
              // 忙碌态由导入弹层自己表达，这里不用转圈
              isPicking: false,
            ),
          ),
      ],
    );
  }

  /// 副标题：按「不支持 → 未授权 → 读取中 → 数量」逐级降级。
  ///
  /// 只有开了筛选才把数字拆开逐个报（全部/类型/未导入），否则一句总数
  /// 就够 —— 标题下的小字不宜比标题还长。
  String _subtitle(String? albumName, AppStrings s) {
    if (!NativeGallery.isSupported) return s.systemUnsupportedSubtitle;
    if (!_permission.canRead) return s.systemPermissionSubtitle;
    // 只在首屏为空时提示：刷新已有列表时不要闪这行字
    if (_loading && _assets.isEmpty) return s.loading;
    final scope = _bucketId == null ? s.all : s.systemCurrentAlbum;
    final target = albumName == null ? '' : s.systemImportTarget(albumName);
    // 有筛选才需要拆开报数，否则可见数就是总数
    final filtered = _onlyNew || _filter != null;
    if (!filtered) {
      return '${s.systemScopeCount(scope, _assets.length)}$target';
    }
    final kind = _filter == null
        ? ''
        : _filter == MediaKind.image
        ? s.photos
        : s.videos;
    // 基数用 _totalCount：它不受筛选影响，是这一范围的原始数量
    final parts = <String>[s.systemScopeCount(scope, _totalCount)];
    if (kind.isNotEmpty) {
      parts.add(s.systemKindCount(kind, _assets.length));
    }
    if (_onlyNew) parts.add(s.systemUnimportedItems(_assets.length));
    return '${parts.join(' · ')}$target';
  }

  /// 列表主体：先过「平台 → 授权 → 首屏加载 → 首屏出错」几道门。
  ///
  /// 这些 early return 的判据都额外要求 _assets 为空：刷新失败时已有
  /// 列表不会被加载态或错误页顶掉。
  Widget _buildBody(String? albumName, AppStrings s) {
    if (!NativeGallery.isSupported) {
      return EmptyView(
        icon: Icons.phone_iphone_rounded,
        title: s.systemUnsupportedTitle,
        message: s.systemUnsupportedMessage,
      );
    }
    if (!_permission.canRead) {
      return SystemPermissionGate(
        partial: _permission == GalleryPermission.partial,
        onRequest: _requestPermission,
      );
    }
    // 只有首屏才铺满转圈；刷新走 RefreshIndicator，列表保持在位
    if (_loading && _assets.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    // 已有内容时出错只弹提示（在 _load 里做），不把列表替换成错误页
    if (_error != null && _assets.isEmpty) {
      return EmptyView(
        icon: Icons.cloud_off_rounded,
        title: s.systemReadFailedTitle,
        message: _error,
        actions: [
          FilledButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(s.retry),
          ),
        ],
      );
    }

    // 用约束宽度反推格宽，弹层与整页两种宽度都能自适应
    return LayoutBuilder(
      builder: (context, constraints) {
        // 刷选与双指缩放共用同一组指针事件，互斥由两者内部状态把关
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            _brushDown(event);
            _pinch.down(event);
          },
          onPointerMove: (event) {
            _brushMove(event);
            _pinch.move(event);
          },
          onPointerUp: (event) {
            _brushReset();
            _pinch.up(event);
          },
          onPointerCancel: (event) {
            _brushReset();
            _pinch.up(event);
          },
          child: Stack(
            children: [
              AnimatedBuilder(
                animation: _columnMorph,
                builder: (context, _) {
                  // 连续显示值：动画中带小数，跨整数列时上下两套布局正好重合。
                  final columns = _columnMorph.columns.clamp(
                    GalleryRepository.minSystemColumns.toDouble(),
                    GalleryRepository.maxSystemColumns.toDouble(),
                  );
                  final pair = columnMorphPair(
                    columns,
                    min: GalleryRepository.minSystemColumns,
                    max: GalleryRepository.maxSystemColumns,
                  );
                  // 1px 缝：细到接近网格线，又足以分辨相邻两项
                  const spacing = 1.0;
                  return Column(
                    children: [
                      // 部分授权时常驻一条入口，方便随时补授权
                      if (_permission == GalleryPermission.partial)
                        PartialAccessBanner(onRequest: _requestPermission),
                      _buildFilters(),
                      Expanded(
                        child: RefreshIndicator(
                          onRefresh: _load,
                          // 缩放或刷选进行中时锁滚动：手势落在列表上会打架
                          child: ListenableBuilder(
                            listenable: Listenable.merge(<Listenable>[
                              kPinchLock,
                              _selectLock,
                            ]),
                            builder: (context, _) {
                              final locked =
                                  kPinchLock.value || _selectLock.value;
                              return CustomScrollView(
                                // key 供 safeGlobalRect 定位视口，刷选判定要用
                                key: _scrollAreaKey,
                                controller: _scrollController,
                                // 锁住时连回弹一起停，避免选框跟着列表滑
                                physics: locked
                                    ? const NeverScrollableScrollPhysics()
                                    : const AlwaysScrollableScrollPhysics(),
                                slivers: [
                                  if (_assets.isEmpty)
                                    // 空态铺满剩余高度，RefreshIndicator 才有可下拉的区域
                                    SliverFillRemaining(
                                      hasScrollBody: false,
                                      child: EmptyView(
                                        compact: true,
                                        icon: Icons.photo_outlined,
                                        title: s.systemEmptyTitle,
                                        message: _filter == null
                                            ? s.systemEmptyNoMedia
                                            : s.systemEmptyFiltered,
                                      ),
                                    )
                                  else
                                    // 每组一个表头 + 一个网格，顺序沿用 groupSystemAssets
                                    for (final group in _groups) ...[
                                      SliverToBoxAdapter(
                                        child: SystemDayHeader(
                                          date: group.date,
                                          count: group.assets.length,
                                          // 与 groupSystemAssets 的分组粒度一致：
                                          // 本页最多 6 列，始终按天聚合
                                          columns: _columns.round(),
                                          allSelected: group.assets.every(
                                            (asset) => _selected.containsKey(
                                              asset.selectionKey,
                                            ),
                                          ),
                                          onSelectAll: () =>
                                              _toggleGroup(group.assets),
                                        ),
                                      ),
                                      SliverPadding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        sliver: SliverGrid(
                                          gridDelegate: ColumnMorphGridDelegate(
                                            // 系统相册格子等宽等高，几何只
                                            // 由相邻列数与比例决定。
                                            signature: (
                                              pair.lower,
                                              pair.upper,
                                              pair.fraction,
                                            ),
                                            layoutFor: (width) =>
                                                morphGridLayout(
                                                  crossAxisExtent: width,
                                                  pair: pair,
                                                  build: (columns, extent) =>
                                                      regularGridLayout(
                                                        crossAxisExtent: extent,
                                                        columns: columns,
                                                        spacing: spacing,
                                                      ),
                                                ),
                                          ),
                                          delegate: SliverChildBuilderDelegate((
                                            context,
                                            index,
                                          ) {
                                            final asset = group.assets[index];
                                            // 稳定 key：刷选靠它拿每个格子的全局位置
                                            return KeyedSubtree(
                                              key: _cellKey(asset.selectionKey),
                                              child: SystemAssetTile(
                                                asset: asset,
                                                selected: _selected.containsKey(
                                                  asset.selectionKey,
                                                ),
                                                onTap: () => _toggle(asset),
                                                // 格子越小角标越缩，夹在 0.55~1.0 保可读；
                                                // 用连续显示值让缩放也跟着补间
                                                scale: (3 / columns).clamp(
                                                  0.55,
                                                  1.0,
                                                ),
                                              ),
                                            );
                                          }, childCount: group.assets.length),
                                        ),
                                      ),
                                    ],
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      // 底部留白给操作条与底部栏让位，整页更高
                                      padding: EdgeInsets.only(
                                        top: 18,
                                        bottom: widget.embedded ? 120 : 210,
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
              // 滚动轨浮在右侧：不占列表的布局宽度
              Positioned(
                top: 0,
                right: 0,
                bottom: 0,
                child: ScrollRail(
                  controller: _scrollController,
                  // labelAt 的结果由组件内部按 150ms 节流，这里不必再限
                  labelAt: (offset) => _labelAt(offset, s),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 筛选条：相册、类型、仅未导入三组条件。
  ///
  /// unimported 每次按当前可见集合现算而不缓存：导入状态在 _load 里
  /// 重读，缓存下来就会显示过期数字。
  Widget _buildFilters() {
    // 没有已导入记录时全部算未导入，省掉一次遍历
    final unimported = _importedKeys.isEmpty
        ? _assets.length
        : _assets
              .where((asset) => !_importedKeys.contains(asset.selectionKey))
              .length;
    return SystemFilterBar(
      buckets: _buckets,
      bucketId: _bucketId,
      filter: _filter,
      onBucketSelected: _setBucket,
      onKindSelected: _setFilter,
      onlyNew: _onlyNew,
      // 已在「仅未导入」视图里就传 0，chip 便不再显示数字
      unimportedCount: _onlyNew ? 0 : unimported,
      // 先切标志再重读：选中态要立刻响应，数据随后到
      onOnlyNewChanged: (value) async {
        setState(() => _onlyNew = value);
        await _load();
      },
    );
  }
}
