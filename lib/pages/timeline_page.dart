// 「图片」页：应用内已导入媒体的时间线，按拍摄日期分组展示。
//
// 关系：查看器、最近删除、存储与统计、设置都由本页 push 进入；系统相册
// 导入交给 widgets/system_gallery_sheet.dart，本页只管展示与批量操作。
//
// 取舍：筛选只在内存里对 repo 的全量列表再过滤，仓库不提供筛选查询；
// 列数偏好直接读写仓库；排序与平铺是「本次浏览」的临时视角，只存在本页。
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/media_item.dart';
import '../services/gallery_repository.dart';
import '../utils/app_state.dart';
import '../utils/masonry_layout.dart';
import '../utils/media_order.dart';
import '../utils/pinch_columns.dart';
import '../utils/viewer_transition.dart';
import '../widgets/delete_selection.dart';
import '../widgets/selection_app_bar.dart';
import '../widgets/dialogs.dart';
import '../widgets/empty_view.dart';
import '../widgets/filter_bar.dart';
import '../widgets/bulk_actions.dart';
import '../widgets/media_grid.dart';
import '../widgets/page_chrome.dart';
import '../widgets/scroll_rail.dart';
import '../widgets/snack.dart';
import '../widgets/system_gallery_sheet.dart';
import 'bundle_view_page.dart';
import 'settings_page.dart';
import 'stats_page.dart';
import 'trash_page.dart';
import 'viewer_page.dart';

/// 「图片」页：所有媒体按日期分组展示，支持多选与长按后滑动批量选择。
///
/// 选择集、滚动折叠量等临时状态放在 State 里；业务数据仍实时从仓库读，
/// 保证和相册页看到的是同一份内容。
class TimelinePage extends StatefulWidget {
  const TimelinePage({super.key});

  @override
  State<TimelinePage> createState() => _TimelinePageState();
}

/// 「图片」页的状态：持有选择集、筛选条件、排序方向、平铺开关、
/// 滚动折叠与拖拽排序开关。
///
/// 这些状态退出页面即丢弃，不写入仓库；仓库只保存列数等偏好，
/// 平铺取仓库初值后同样由本页临时覆盖。
class _TimelinePageState extends State<TimelinePage> {
  /// 当前选中的媒体 id 集；只在本次页面会话内有效，不落盘
  final Set<String> _selection = <String>{};

  /// 相册筛选：'all' / 'unfiled' / 相册 id
  /// 另有 'favorites'（收藏）也是合法值，由筛选栏的相册选项给出
  String _albumFilter = 'all';

  /// 类型筛选：'all' / 'image' / 'video'
  /// 取值与 MediaKind.matchesFilter 的字符串协议保持一致
  String _kindFilter = 'all';

  /// 排序方向：false = 倒序（最新在前，默认），true = 正序（最早在前）。
  /// 与类型筛选一样只在本页生效，退出页面即恢复默认。
  bool _ascending = false;

  /// 平铺的本地覆盖：null 表示跟随仓库；用户在本页切过后只记在这里，
  /// 不写回仓库，退出页面再进来会恢复仓库里的值。
  bool? _flatViewOverride;

  /// 当前生效的平铺状态：本页改过就用本页的，否则沿用仓库。
  bool _flatViewOf(GalleryRepository repo) =>
      _flatViewOverride ?? repo.flatView;

  /// 双指捏合改列数（第二指落下即锁定滚动/刷选）
  ///
  /// min/max 直接引用仓库常量，页面不再重复定义列数边界。
  late final PinchColumnGesture _pinch = PinchColumnGesture(
    current: () => context.read<GalleryRepository>().columns,
    apply: (columns) => context.read<GalleryRepository>().setColumns(columns),
    min: GalleryRepository.minColumns,
    max: GalleryRepository.maxColumns,
    // 选择 / 排序态期间捏合上限锁在 6：再往上放大列数会让勾选与刷选失效
    maxOverride: () => _selecting || _reordering
        ? GalleryRepository.maxEditColumns
        : GalleryRepository.maxColumns,
  );

  /// 滚动控制器由页面持有：删除只更新数据，列表不会因 State 重建而跳回顶部
  final ScrollController _scrollController = ScrollController();

  /// 网格的状态句柄：取滚动锚点、算删除动画起点都靠它
  final GlobalKey<MediaGridViewState> _gridKey =
      GlobalKey<MediaGridViewState>();

  /// 是否主动进入了选择模式（此时即使一项都没选，也保持选择界面）
  /// 与 _selection.isNotEmpty 合成 _selecting，见下方 getter
  bool _selectMode = false;

  /// 拖动调整顺序模式（只在同一天内换位）
  /// 进入后 AppBar 与网格都切到排序形态，长按不再触发选择
  bool _reordering = false;

  /// 向上滚动后依次收起：类型栏 → 标题文字；向下滚动复原
  /// 0=完全展开，1=收起，只用来驱动标题透明度
  double _collapse = 0;

  /// 只挂滚动监听；列数等偏好每次 build 从仓库现读，无需预热。
  @override
  void initState() {
    super.initState();
    // 折叠量交给监听器算，避免每滚一像素就重建整个页面
    _scrollController.addListener(_onScrollChanged);
  }

  /// 把滚动位置折算成 0~1 的折叠量：前 90px 内线性收起标题。
  ///
  /// 用 0.02 的阈值做滞后判断：手指微抖时不要每个像素都 setState。
  void _onScrollChanged() {
    if (!_scrollController.hasClients) return;
    final next = collapseProgress(_scrollController.offset);
    if (!collapseChanged(_collapse, next)) return;
    setState(() => _collapse = next);
  }

  /// 是否处于选择界面：要么用户主动进入，要么已有勾选项（刷选会产生）
  bool get _selecting => _selectMode || _selection.isNotEmpty;

  /// 退出页面时清掉全局滑动锁：否则别的页面会以为还在选择中。
  ///
  /// 这里直接赋值而不用带延迟的释放流程：页面都在销毁了，必须立刻解开。
  @override
  void dispose() {
    kSwipeLock.value = false;
    _scrollController.dispose();
    super.dispose();
  }

  /// AppBar 上的批量选择按钮
  ///
  /// 已在选择态就整段退出；否则只进入「选择模式」而不预选任何项。
  void toggleSelection() {
    if (_selecting) {
      _clearSelection();
    } else {
      // 不预选：让用户自己点第一项，避免一键把当前页全选
      setState(() => _selectMode = true);
    }
  }

  /// 退出选择界面：清空选择并把 _selectMode 复位。
  void _clearSelection() {
    // 已经不在选择态就不 setState，防止多余重建
    if (!_selecting) return;
    setState(() {
      _selection.clear();
      _selectMode = false;
    });
  }

  /// 统一提示入口：本页所有轻提示都从这里出，样式一致。
  void _notify(String message) => showGallerySnack(context, message);

  /// 打开系统相册选择页（底部弹层），导入流程在弹层内部完成。
  Future<void> _importFromSystem() async {
    // 弹层自己负责选择与导入，本页只等它关闭，不持有中间状态
    await showSystemGallerySheet(context);
  }

  /// 打开大图查看器，把列表的 id 顺序一起传过去。
  ///
  /// index 可能为 -1（列表刚刷新过、item 已不在其中），此时退到第一张，
  /// 而不是让查看器拿负数索引。
  void _openViewer(List<MediaItem> items, MediaItem item, String heroScope) {
    // 用 equals 找下标：查看器左右滑要沿用列表顺序
    final index = items.indexOf(item);
    Navigator.of(context).push(
      mediaViewerRoute<void>(
        (context) => MediaViewerPage(
          ids: items.map((e) => e.id).toList(growable: false),
          // 兜底：-1 会让查看器首帧取不到页面
          initialIndex: index < 0 ? 0 : index,
          // 与网格共享同一作用域，Hero 才会从点击的格子起飞
          heroScope: heroScope,
        ),
      ),
    );
  }

  /// 点按：打开大图查看器。
  ///
  /// 选择态下也保留这个行为——勾选只认右上角按钮热区（由网格分发到
  /// [_toggleSelection]），点图片其余部分仍然进入查看。
  void _onTapWithHero(MediaItem item, String heroScope) {
    // 项目束先进入自己的图片网格页，由页内点按再打开查看器
    if (openBundleViewIfNeeded(context, item)) return;
    // 与网格同一口径现算一遍：筛选 + 当前浏览方向后的顺序才是用户看到的
    // 顺序；传全量 repo.items 会让左右滑跳回未筛选的原索引。
    final repo = context.read<GalleryRepository>();
    final visible = mediaInBrowseOrder(
      _applyFilters(repo),
      ascending: _ascending,
    );
    _openViewer(visible, item, heroScope);
  }

  /// 选择态点按右上角勾选按钮（及其周围热区）：切换这一项的选中状态。
  void _toggleSelection(MediaItem item) {
    HapticFeedback.selectionClick();
    setState(() {
      // remove 返回 false 说明本来没选，补上即可，省一次 contains
      if (!_selection.remove(item.id)) _selection.add(item.id);
    });
  }

  /// 列数超过上限时禁用长按进入选择/刷选（用户要求：大列数只浏览，
  /// 要选择先降到 6 列）。这个阈值与编辑菜单、「进编辑前降到 6 列」
  /// 以及捏合上限共用同一个常量。
  bool get _selectionDisabled =>
      context.read<GalleryRepository>().columns >
      GalleryRepository.maxEditColumns;

  /// 长按：进入选择模式并勾上当前项（大列数下直接忽略）。
  void _onLongPress(MediaItem item) {
    if (_selectionDisabled) return;
    // 双指捏合期间不进入编辑态：第二根手指可能落在网格外（筛选栏、
    // 标题区），网格内部数不到它，这里按页面级指针再做一次兜底。
    if (_pinch.active) return;
    // 中强度震动：与点选的 selectionClick 区分开
    HapticFeedback.mediumImpact();
    setState(() {
      _selectMode = true;
      _selection.add(item.id);
    });
  }

  /// 长按后滑动批量选择：只加不减，避免来回滑动时反复切换
  void _onBrushSelect(MediaItem item) {
    if (_selectionDisabled) return;
    // 已在选中集里就跳过：滑动经过已选项不该重复震动/重建
    if (_selection.contains(item.id)) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selectMode = true;
      _selection.add(item.id);
    });
  }

  /// 长按起点已选中时，滑动经过的项会被取消选择
  void _onBrushDeselect(MediaItem item) {
    if (_selectionDisabled) return;
    // 起点未选中时整笔都是「选中」，这里只需处理本来就选中的项
    if (!_selection.contains(item.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _selection.remove(item.id));
  }

  /// 反选：选中未选的、取消已选的
  void _invertSelection() {
    final repo = context.read<GalleryRepository>();
    // 反选只作用于当前可见（筛选后）的内容，避免选中看不见的项
    final all = _applyFilters(repo);
    final next = <String>{
      for (final item in all)
        if (!_selection.contains(item.id)) item.id,
    };
    setState(() {
      _selectMode = true;
      // 反选后可能一项不剩，但仍留在选择界面，方便继续调整
      _selection
        ..clear()
        ..addAll(next);
    });
  }

  /// 收藏/取消收藏选中项，提示语按操作后的真实状态给。
  ///
  /// toggleFavorite 是「全选则取消、否则全选」的语义，这里不重复推导，
  /// 操作完回读首项的状态来决定文案。
  Future<void> _toggleFavorite() async {
    if (_selection.isEmpty) return;
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    await repo.toggleFavorite(_selection);
    // 批量操作可能连项目束内部图片一起改，以回读结果为准
    final favorite = repo.itemById(_selection.first)?.favorite ?? false;
    _notify(favorite ? s.libraryFavorited : s.libraryUnfavorited);
  }

  /// 添加到相册：多选目标相册，按弹层里选的写入方式结算。
  ///
  /// 交集（默认）= 勾选集替换归属，不勾任何相册就移出全部相册、进入
  /// 「未分类」；并集 = 只把勾选的相册追加进去，原有归属全部保留。
  /// 预勾选始终是所有选中项共同所在的相册；并集独有的相册只显示蓝色
  /// 对钩提示。取消弹层则什么都不改。
  Future<void> _addToAlbum() async {
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    final pick = await showAlbumMultiPickerSheet(
      context,
      title: s.libraryAddToAlbum,
      initialSelectedIds: repo.commonAlbumIds(_selection),
      // 并集集合只用于蓝色提示和并集方式下的候选，不会自动勾选
      unionSelectedIds: repo.unionAlbumIds(_selection),
    );
    // 弹层 await 回来先查 mounted，防止页面已销毁还在用 context
    if (!mounted || pick.cancelled) return;
    if (pick.addOnly) {
      await repo.addToAlbums(_selection, pick.albumIds);
    } else {
      await repo.setItemAlbums(_selection, pick.albumIds);
    }
    if (!mounted) return;
    // 操作结束就退出选择态，和删除/导出的收尾保持一致
    _clearSelection();
    _notify(
      pick.addOnly
          ? s.libraryAddedToAlbums(pick.albumIds.length)
          : pick.albumIds.isEmpty
          ? s.libraryRemovedFromAllAlbums
          : s.libraryAlbumMembershipUpdated(pick.albumIds.length),
    );
  }

  /// 导出选中项到系统相册；返回值是成功导出的数量。
  ///
  /// 失败不弹错误页：导出属于「顺手做」的动作，一句轻提示足够。
  Future<void> _export() async {
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    // 用数量而不是布尔：全部失败与部分成功要能区分
    final count = await repo.exportToGallery(_selection);
    _clearSelection();
    _notify(
      count > 0 ? s.libraryExportedToGallery(count) : s.libraryExportFailed,
    );
  }

  /// 删除选中项：确认、动画、撤销都交给共用流程。
  ///
  /// 把 _gridKey 一起传过去，是因为删除动画要靠网格算起始位置。
  Future<void> _delete() async {
    // 先固化 id 列表：删除过程中 _selection 会被清空
    final ids = _selection.toList(growable: false);
    if (ids.isEmpty) return;
    await confirmAndDeleteSelection(
      context,
      ids: ids,
      grid: _gridKey.currentState,
      onCleared: _clearSelection,
      notify: _notify,
    );
  }

  /// 按当前筛选条件得出可见列表：先相册，再类型（两者是「与」关系）。
  ///
  /// 返回的可能是仓库列表本身，也可能是新过滤出的列表，调用方只读勿改。
  List<MediaItem> _applyFilters(GalleryRepository repo) {
    var list = repo.items;
    // 三个特殊值优先处理，其余一律当成相册 id
    if (_albumFilter == 'unfiled') {
      list = repo.unfiledItems;
    } else if (_albumFilter == 'favorites') {
      list = repo.favoriteItems;
    } else if (_albumFilter != 'all') {
      list = repo.itemsOfAlbum(_albumFilter);
    }
    // 类型过滤放在最后：相册子集通常更小，少扫几项
    if (_kindFilter != 'all') {
      list = list
          .where((item) => item.kind.matchesFilter(_kindFilter))
          .toList();
    }
    return list;
  }

  /// 相册维度：全部 / 收藏 / 各相册 / 未分类（收藏固定排在第二位）
  /// 数量直接拼进 label，因为筛选栏没有单独显示计数的地方。
  List<FilterOption> _albumOptions(GalleryRepository repo, AppStrings s) {
    return <FilterOption>[
      FilterOption('all', s.libraryAllFilter(repo.itemCount)),
      FilterOption('favorites', s.libraryFavoritesFilter(repo.favoriteCount)),
      for (final album in repo.albums)
        FilterOption(album.id, '${album.name} ${album.count}'),
      FilterOption('unfiled', s.libraryUnfiledFilter(repo.unfiledCount)),
    ];
  }

  /// 全选/取消全选传入的列表（调用方传的是筛选后的 visible）。
  void _selectAll(List<MediaItem> items) {
    setState(() {
      if (_selection.length == items.length) {
        _selection.clear();
      } else {
        // 整体替换而不是叠加：可见列表变了，旧 id 可能已不可见
        _selection
          ..clear()
          ..addAll(items.map((e) => e.id));
      }
    });
  }

  /// 日期表头最右端的「全选」：只增删这一组，不动其它日期已选的内容。
  ///
  /// 与标题栏整表全选不同：用户逐日勾选时不应把前一天的选择清掉。
  void _toggleGroupSelection(List<MediaItem> items) {
    if (items.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      final ids = <String>[for (final item in items) item.id];
      if (ids.every(_selection.contains)) {
        _selection.removeAll(ids);
      } else {
        _selection.addAll(ids);
      }
    });
  }

  /// 统一的二级页面入口（回收站、统计、设置都用它）。
  void _openPage(Widget page) {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (context) => page));
  }

  /// 拖动滚动条时显示的日期：取视口最上方那一项的拍摄时间。
  String _scrollLabel(double offset) => topItemDayLabel(context, _gridKey);

  /// 随内容一起滚动的筛选栏；只有移动态换成固定提示条。
  /// 选择态必须保留，否则进入编辑时整块内容会往上跳，
  /// 长按的那一格跑出手指范围，后续滑动就选不中了。
  Widget? _gridHeader(BuildContext context, GalleryRepository repo) {
    // 排序时不要筛选栏：提示条已占这块，且筛选会打乱拖动目标
    if (_reordering) return null;
    final s = AppStrings.of(context);
    return Column(
      children: [
        // 头部随内容滚动，第一项要从 AppBar 下方开始
        SizedBox(height: appBarInset(context)),
        MediaFilterBar(
          albumOptions: _albumOptions(repo, s),
          albumKey: _albumFilter,
          // 只改本地筛选，不触发仓库写入
          onAlbumSelected: (key) => setState(() => _albumFilter = key),
          kindKey: _kindFilter,
          onKindSelected: (key) => setState(() => _kindFilter = key),
          // 两行胶囊都可以在标题栏「视图」面板里收起。
          showKind: repo.showKindBar,
          showAlbums: repo.showAlbumBar,
          // 后两颗状态胶囊与页面状态共用，点击只改本页的临时视角
          ascending: _ascending,
          onOrderSelected: (value) => setState(() => _ascending = value),
          flatView: _flatViewOf(repo),
          onFlatSelected: (value) => setState(() => _flatViewOverride = value),
        ),
      ],
    );
  }

  /// 常驻在标题栏的「视图 / 筛选」面板
  ///
  /// flatView 与胶囊共用本页的临时状态（不落盘），kind 也只改本页状态。
  Future<void> _openViewFilterMenu(GalleryRepository repo) {
    return openViewFilterMenu(
      context,
      repo,
      kind: _kindFilter,
      onKind: (kind) => setState(() => _kindFilter = kind),
      flatView: _flatViewOf(repo),
      onFlatView: (value) => setState(() => _flatViewOverride = value),
      // 排序方向同样只改本页，与筛选栏胶囊共用。
      ascending: _ascending,
      onAscending: (value) => setState(() => _ascending = value),
    );
  }

  /// 页面骨架：按「调整顺序 → 选择 → 普通」三选一渲染 AppBar。
  ///
  /// 选择态同步到全局 kSwipeLock，让外层页面切换停止横滑，否则批量选择
  /// 的滑动手势会被底部的 TabView 抢走。
  @override
  Widget build(BuildContext context) {
    // watch 而不是 read：增删改与列数变化都要立刻反映到列表
    final repo = context.watch<GalleryRepository>();
    final s = AppStrings.of(context);
    final selecting = _selecting;
    // 选择态下锁住外层横滑，滑动只用来批量选择
    // 放到帧后写：build 期间改 ValueNotifier 会触发「构建中通知」异常。
    // 只在锁值确实要变时才登记回调：仓库的其他通知会反复触发 build，
    // 没必要每次都往帧后队列里塞一个空任务。
    if (kSwipeLock.value != selecting) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (kSwipeLock.value != selecting) kSwipeLock.value = selecting;
      });
    }
    final items = repo.items;
    // 每次 build 重算：千级数据量下，缓存反而要处理失效；
    // 先过滤再换方向，正序时按天重排、同日保持手动位次。
    final visible = mediaInBrowseOrder(
      _applyFilters(repo),
      ascending: _ascending,
    );
    final scheme = Theme.of(context).colorScheme;

    return PopScope(
      // 编辑态下先退出编辑，而不是直接离开页面
      canPop: !(_reordering || _selectMode),
      onPopInvokedWithResult: (didPop, result) {
        // didPop=true 表示系统已经关掉页面，不用再改状态
        if (didPop) return;
        setState(() {
          _reordering = false;
          _selectMode = false;
          // 注意清的是 _selectMode 而非 _selecting：刷选产生的选择一并清掉
          _selection.clear();
        });
      },
      child: Scaffold(
        // 底色交给 HomeShell 的 PageBackdrop（主题色或用户设置的背景图），
        // 本页保持透明才能让壁纸从网格间隙与透明组件里透出来
        backgroundColor: Colors.transparent,
        // 内容铺到状态栏下面：滚动时图片可以一直顶到屏幕最上沿
        extendBodyBehindAppBar: true,
        // 三种标题栏互斥：排序 → 选择 → 普通，各自只暴露相关动作
        appBar: _reordering
            // 排序态：不放返回箭头，避免误触时丢掉刚调好的顺序
            ? AppBar(
                leading: IconButton(
                  icon: const Icon(Icons.close_rounded),

                  onPressed: () => setState(() => _reordering = false),
                ),
                title: Text(s.libraryReorderTitle),
                actions: [
                  // 提示语说的是「点击后会切到哪个模式」，与当前状态相反
                  IconButton(
                    icon: Icon(
                      repo.moveInsert
                          ? Icons.playlist_add_rounded
                          : Icons.swap_horiz_rounded,
                    ),
                    onPressed: () => repo.setMoveInsert(!repo.moveInsert),
                  ),
                  // 「完成」与左上角关闭同一出口：只退出排序，不撤销已拖动的顺序
                  TextButton(
                    onPressed: () => setState(() => _reordering = false),
                    child: Text(s.done),
                  ),
                ],
              )
            : _selecting
            // 选择态：动作条按当前选择动态生成，没有可拆的束就不出现该入口
            ? SelectionAppBar(
                // 标题显示已选数量
                count: _selection.length,
                // 用可见列表判断全选：筛选后「全选」只该覆盖看得见的项
                allSelected:
                    _selection.isNotEmpty &&
                    _selection.length == visible.length,
                onClose: _clearSelection,
                // 传 visible 而不是 items，和上面的全选判断保持同一集合
                onSelectAll: () => _selectAll(visible),
                onInvert: _invertSelection,
                onSelected: (value) {
                  // 每个动作自己决定收尾：清空选择还是保持，留给具体实现
                  switch (value) {
                    case 'favorite':
                      _toggleFavorite();
                    case 'album':
                      _addToAlbum();
                    case 'bundle':
                      packSelectionIntoBundle(
                        context,
                        _selection.toList(growable: false),
                        onDone: _clearSelection,
                      );
                    case 'unbundle':
                      // 菜单项已用同样的判断过滤过，这里再判一次防竞态
                      final bundleIds = bundleIdsToUnpack(repo, _selection);
                      if (bundleIds != null) {
                        // 等拆包结果回来再退出选择态，否则列表会先刷新一次
                        unpackBundles(context, bundleIds).then((_) {
                          if (context.mounted) _clearSelection();
                        });
                      }
                    case 'export':
                      _export();
                    case 'delete':
                      _delete();
                  }
                },
                // 动作顺序固定：常用操作在前，destructive 让删除显示为危险色
                entries: <SelectionAction>[
                  SelectionAction(
                    value: 'favorite',
                    icon: Icons.favorite_border_rounded,
                    label: s.libraryToggleFavoriteAction,
                  ),
                  SelectionAction(
                    value: 'album',
                    icon: Icons.photo_album_outlined,
                    label: s.libraryAddToAlbum,
                  ),
                  SelectionAction(
                    value: 'bundle',
                    icon: Icons.auto_stories_rounded,
                    label: s.libraryPackBundle,
                  ),
                  if (bundleIdsToUnpack(repo, _selection) != null)
                    SelectionAction(
                      value: 'unbundle',
                      icon: Icons.dashboard_customize_outlined,
                      label: s.libraryUnpackBundle,
                    ),
                  SelectionAction(
                    value: 'export',
                    icon: Icons.upload_rounded,
                    label: s.libraryExportToGallery,
                  ),
                  SelectionAction(
                    value: 'delete',
                    icon: Icons.delete_outline_rounded,
                    label: s.delete,
                    destructive: true,
                  ),
                ],
              )
            // 普通态：透明标题栏压在内容上，滚动时才补一层投影
            : AppBar(
                // 所有主题都保持全透明：照片从状态栏下穿过，标题与图标
                // 沿用原主题的文字 / 图标样式；不再额外盖模糊底或加光晕。
                backgroundColor: Colors.transparent,
                // 静止时不加硬边，靠 scrolledUnderElevation 表达层叠
                elevation: 0,
                // 10：列表滚到标题栏下方时浮现的投影强度
                scrolledUnderElevation: 10,
                // 收起时标题整体淡出，把高度让给列表
                title: AnimatedOpacity(
                  // 160ms 与滚动节奏接近：太快会闪，太慢会跟不上手指
                  duration: const Duration(milliseconds: 160),
                  // _collapse 由滚动驱动；clamp 防惯性回弹时越界
                  opacity: (1 - _collapse).clamp(0.0, 1.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(s.photos),
                      // 未筛选时报总数与构成；一旦筛选只报可见数，
                      // 避免「总数」和列表长度两个数字打架
                      Text(
                        items.isEmpty
                            ? s.libraryNoContent
                            : _albumFilter == 'all' && _kindFilter == 'all'
                            ? s.libraryTimelineSummary(
                                items.length,
                                repo.imageCount,
                                repo.videoCount,
                              )
                            : s.libraryFilteredCount(visible.length),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  // 一枚图标同时表达类型筛选与扁平/分组视图，
                  // 优先级：类型（视频/图片）> 视图（网格/日程）
                  IconButton(
                    icon: Icon(
                      _kindFilter == 'video'
                          ? Icons.videocam_rounded
                          : _kindFilter == 'image'
                          ? Icons.image_rounded
                          : _flatViewOf(repo)
                          ? Icons.grid_on_rounded
                          : Icons.event_note_rounded,
                    ),
                    onPressed: () => _openViewFilterMenu(repo),
                  ),
                  // 编辑菜单：两个入口对应两种互斥模式
                  PopupMenuButton<String>(
                    tooltip: '',
                    icon: Icon(Icons.edit_outlined, semanticLabel: s.edit),
                    onSelected: (value) {
                      // 进编辑态前先统一列数，两个模式共用这段
                      // 大列数下进入编辑/移动前先把列数降到 6（用户要求）
                      if (repo.columns > GalleryRepository.maxEditColumns) {
                        repo.setColumns(GalleryRepository.maxEditColumns);
                      }
                      // move=拖动排序，select=批量选择，不会同时开启
                      if (value == 'move') {
                        // 移动模式最少 4 列：2 / 3 列进排序会变成大格子，
                        // 同时原来的表头布局会撑出无限宽度导致白屏。
                        if (repo.columns < 4) repo.setColumns(4);
                        setState(() => _reordering = true);
                      } else {
                        toggleSelection();
                      }
                    },
                    itemBuilder: (context) => [
                      // 只有一项时排序没有意义，不给入口
                      if (items.length > 1)
                        PopupMenuItem(
                          value: 'move',
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.swap_vert_rounded),
                            title: Text(s.libraryReorderAction),
                          ),
                        ),
                      PopupMenuItem(
                        value: 'select',
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.checklist_rounded),
                          title: Text(s.libraryBatchSelect),
                        ),
                      ),
                    ],
                  ),
                  // 系统相册导入：页面内嵌弹层，不跳转新路由
                  IconButton(
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    onPressed: _importFromSystem,
                  ),
                  // 三个工具页统一走 _openPage，返回后仍停在时间轴
                  PopupMenuButton<String>(
                    tooltip: '',
                    icon: Icon(Icons.more_vert_rounded, semanticLabel: s.more),
                    onSelected: (value) {
                      switch (value) {
                        case 'trash':
                          _openPage(const TrashPage());
                        case 'stats':
                          _openPage(const StatsPage());
                        case 'settings':
                          _openPage(const SettingsPage());
                      }
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'trash',
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.delete_sweep_outlined),
                          title: Text(s.recentlyDeleted),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'stats',
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.pie_chart_outline_rounded),
                          title: Text(s.libraryStorageStats),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'settings',
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.settings_outlined),
                          title: Text(s.settingsTitle),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
        // 缩放只靠外层 Listener 收集指针：网格本身要留给点击与长按
        body: Listener(
          // translucent：空白处也能收到指针，两指落在格子缝隙间才算缩放
          behavior: HitTestBehavior.translucent,
          // down/move/up/cancel 成对转给 PinchColumnGesture，
          // 由它内部判断两指是否真的在缩放
          onPointerDown: _pinch.down,
          onPointerMove: _pinch.move,
          onPointerUp: _pinch.up,
          onPointerCancel: _pinch.up,
          // Stack 让滚动条浮在网格上，不占列表宽度
          child: Stack(
            children: [
              Column(
                children: [
                  if (_reordering)
                    // 排序提示条钉在标题栏下方，随列表一起滚动
                    Padding(
                      // 和筛选栏一样从 AppBar 下方起排
                      padding: EdgeInsets.only(top: appBarInset(context)),
                      child: const _ReorderHint(),
                    ),
                  Expanded(
                    // 空结果也保留整页骨架：筛选栏 + 空态，
                    // 否则选到空相册后用户无法切回去
                    child: visible.isEmpty
                        ? Column(
                            children: [
                              // 空态分支不套 header，这里手动补顶部留白
                              SizedBox(height: appBarInset(context)),
                              // 空结果也要保留筛选栏，否则选到空相册后无法切回来
                              MediaFilterBar(
                                albumOptions: _albumOptions(repo, s),
                                albumKey: _albumFilter,
                                onAlbumSelected: (key) =>
                                    setState(() => _albumFilter = key),
                                kindKey: _kindFilter,
                                onKindSelected: (key) =>
                                    setState(() => _kindFilter = key),
                                showKind: repo.showKindBar,
                                showAlbums: repo.showAlbumBar,
                                ascending: _ascending,
                                onOrderSelected: (value) =>
                                    setState(() => _ascending = value),
                                flatView: _flatViewOf(repo),
                                onFlatSelected: (value) =>
                                    setState(() => _flatViewOverride = value),
                              ),
                              // 空态占满剩余高度，提示才不会被挤在半空
                              Expanded(
                                // 两套文案：库为空引导导入，筛选空引导换条件
                                child: EmptyView(
                                  icon: Icons.photo_library_outlined,
                                  // 标题先说明是哪种「空」
                                  title: items.isEmpty
                                      ? s.libraryAlbumEmpty
                                      : s.libraryNoFilteredContent,
                                  // 空库给「导入 + 设置」，筛选空只给「清除筛选」
                                  actions: items.isEmpty
                                      ? [
                                          // 与标题栏导入同一入口
                                          FilledButton.icon(
                                            onPressed: _importFromSystem,
                                            icon: const Icon(
                                              Icons
                                                  .add_photo_alternate_outlined,
                                            ),
                                            label: Text(
                                              s.libraryImportFromSystem,
                                            ),
                                          ),
                                          TextButton(
                                            onPressed: () =>
                                                _openPage(const SettingsPage()),
                                            child: Text(s.libraryViewSettings),
                                          ),
                                        ]
                                      : [
                                          TextButton(
                                            // 两个维度一起重置，只清一个可能仍是空
                                            onPressed: () => setState(() {
                                              _albumFilter = 'all';
                                              _kindFilter = 'all';
                                            }),
                                            child: Text(s.libraryClearFilters),
                                          ),
                                        ],
                                ),
                              ),
                            ],
                          )
                        // 网格与滚动条同一层，滚动条贴右边、不参与布局
                        : Stack(
                            children: [
                              MediaGridView(
                                // 保留 State：_scrollLabel 与锚点恢复都靠它
                                key: _gridKey,
                                controller: _scrollController,
                                // 只喂筛选后的列表，网格不再重复过滤
                                items: visible,
                                // 分组视图才有日期表头；扁平视图按原始顺序
                                groupByDay: !_flatViewOf(repo),
                                // 正序时日期组从早到晚排列
                                ascending: _ascending,
                                // 跟随仓库列数，双指缩放改完立即生效
                                columns: repo.columns,
                                // 列数小于 4 自动切瀑布流；排序态内部会自动
                                // 回退正方形网格，这里不用再按 _reordering 区分
                                masonry: masonryEnabledForColumns(repo.columns),
                                // 用 _selecting：长按或刷选任一成立都算选择态
                                selectionMode: selecting,
                                // 传集合本身，网格只读，勾选由页面改
                                selectedIds: _selection,
                                // 排序态下拖动由网格接管
                                reorderMode: _reordering,
                                // 插入/交换跟随仓库偏好，与标题栏按钮同源
                                moveInsert: repo.moveInsert,
                                // 8 列以上格子太窄，角标会糊成一片
                                hideBadges: repo.columns > 8,
                                // 边缘留白交给 header 与 bottomPadding
                                // 点按整格：打开查看器；选择态下勾选只认
                                // 右上角按钮热区（onSelectionToggle）。
                                // 用带作用域的回调，缩略格才能接到查看器里。
                                onTapWithHero: _onTapWithHero,
                                onSelectionToggle: _toggleSelection,
                                // 排序态长按不进入选择，把长按让给拖动
                                onLongPress: _reordering ? null : _onLongPress,
                                // 框选进入：按下时决定是「选」还是「取消选」
                                onBrushSelect: _onBrushSelect,
                                onBrushDeselect: _onBrushDeselect,
                                // 编辑态每组日期表头右端的「全选」
                                onSelectGroup: _toggleGroupSelection,
                                // 一次拖动结束交一份完整 id 顺序给仓库持久化
                                onReorderList: repo.applyManualOrder,
                                // 筛选栏随内容滚动；排序态传 null
                                header: _gridHeader(context, repo),
                              ),
                              // 缩放与排序时隐藏滚动条，避免和手指抢手势
                              if (!selecting && !_reordering)
                                Positioned(
                                  top: 0,
                                  right: 0,
                                  bottom: 0,
                                  child: ScrollRail(
                                    controller: _scrollController,
                                    labelAt: _scrollLabel,
                                  ),
                                ),
                            ],
                          ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 排序态的提示条：说明拖动的生效范围，以及怎么退出排序。
///
/// 只在 _reordering 为 true 时插到标题栏下方，随列表一起滚动。
class _ReorderHint extends StatelessWidget {
  const _ReorderHint();

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      // 左右 14 与列表留白一致；底部不留，紧贴列表
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      // 上下压扁，保持单行高度
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        // 8% 主色：能看出是提示条，又不盖过缩略图
        color: scheme.primary.withValues(alpha: 0.08),
        // 14 与筛选栏圆角一致
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          // 17：略小于文字行高，避免把提示条撑高
          Icon(Icons.drag_indicator_rounded, size: 17, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              s.libraryReorderHint,
              // 11.5 与 AppBar 副标题同级
              style: TextStyle(fontSize: 11.5, color: scheme.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}

/// 收起标题栏的浅灰底色（比纯黑更像磨砂玻璃，白色图标在上面更清楚）
