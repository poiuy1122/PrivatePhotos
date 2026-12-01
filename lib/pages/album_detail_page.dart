// 相册详情页：打开真实相册、收藏或未分类集合后的网格视图。
// 从相册列表点卡片进入，浏览/筛选/捏合改列数/长按多选，
// 支持批量收藏、移出相册、移动、打包/解包、删除、导出、拖拽排序。
// 三种集合共用同一套页面与交互，差异只通过 CollectionRef 的能力判断：
// 真实相册有重命名/删除/从照片添加，收藏/未分类没有；未分类只允许系统导入。
// 与 albums_page 共用双指捏合列数与 ScrollRail，详情页的列数是
// detailColumns（2~16），与相册卡片的 1~4 独立。
// 设计取舍：选择态用「显式开关 + 非空集合」双条件，取消最后一项
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/collection_ref.dart';
import '../models/media_item.dart';
import '../services/gallery_repository.dart';
import '../utils/masonry_layout.dart';
import '../utils/media_order.dart';
import '../utils/pinch_columns.dart';
import '../utils/viewer_transition.dart';
import '../widgets/background_editor.dart';
import '../widgets/background_thumbnail.dart';
import '../widgets/cover_picker.dart';
import '../widgets/selection_app_bar.dart';
import '../widgets/dialogs.dart';
import '../widgets/empty_view.dart';
import '../widgets/filter_bar.dart';
import '../widgets/bulk_actions.dart';
import '../widgets/media_grid.dart';
import '../widgets/page_backdrop.dart';
import '../widgets/page_chrome.dart';
import '../widgets/scroll_rail.dart';
import '../widgets/snack.dart';
import '../widgets/system_gallery_sheet.dart';
import 'bundle_view_page.dart';
import 'viewer_page.dart';

/// 集合内：查看、添加、移出、排序、删除相册里的照片和视频。
///
/// 真实相册、收藏、未分类共用这一页；页面通过 [CollectionRef] 决定数据源
/// 和可用操作，不再为收藏单独维护一份几乎相同的页面。
class AlbumDetailPage extends StatefulWidget {
  const AlbumDetailPage({super.key, required this.collection});

  /// 要展示的集合：真实相册、收藏或未分类。
  final CollectionRef collection;

  @override
  State<AlbumDetailPage> createState() => _AlbumDetailPageState();
}

/// 相册详情的全部可变状态：筛选、排序方向、平铺开关、选择集、滚动折叠进度。
///
/// 数据本身与列数放在 [GalleryRepository] 里；筛选、排序、平铺只保存
/// 「这一次浏览」的临时状态，退出页面即丢弃（平铺初值仍取自仓库）。
class _AlbumDetailPageState extends State<AlbumDetailPage> {
  /// 当前集合对应的真实相册；收藏 / 未分类或相册已不存在时为 null。
  Album? _albumOf(GalleryRepository repo) =>
      repo.albumOfCollection(widget.collection);

  /// 当前集合的标题；收藏 / 未分类使用固定名称。
  String _titleOf(GalleryRepository repo, AppStrings s) {
    final album = _albumOf(repo);
    if (album != null) return album.name;
    if (widget.collection.isFavorites) return s.favorites;
    if (widget.collection.isUnfiled) return s.uncategorized;
    // 相册在页面打开期间被删除：给一个中性标题，不冒充未分类。
    return s.albumFallbackTitle;
  }

  /// 当前集合的卡片 key：封面、背景、样式都按它读写。
  String get _cardKey => widget.collection.cardKey;

  /// 当前媒体类型筛选（all/image/video），筛选栏与视图菜单共用。
  /// 只存在本页，切走再回来会重置为 all —— 类型筛选是临时视角。
  String _kindFilter = 'all';

  /// 排序方向：false = 倒序（最新在前，默认），true = 正序（最早在前）。
  /// 与类型筛选一样只在本页生效。
  bool _ascending = false;

  /// 平铺的本地覆盖：null 表示跟随仓库；本页切过后只记在这里，不落盘。
  bool? _flatViewOverride;

  /// 当前生效的平铺状态：本页改过就用本页的，否则沿用仓库。
  bool _flatViewOf(GalleryRepository repo) =>
      _flatViewOverride ?? repo.flatView;

  /// 已选中的媒体 id 集合；是否算「选择态」由 _selecting 决定。
  final Set<String> _selection = <String>{};

  /// 是否处于排序模式：网格切成可拖拽、AppBar 换成排序工具栏。
  bool _reordering = false;

  /// 网格与筛选栏共用；滚动既驱动 ScrollRail，也驱动 _collapse。
  final ScrollController _scrollController = ScrollController();

  /// 标题栏折叠进度（0~1），由滚动偏移换算，供顶部渐隐用。
  double _collapse = 0;

  /// 滚动监听：把滚动偏移折算成标题栏的折叠进度。
  ///
  /// 阈值与死区在 [collapseProgress] / [collapseChanged] 里统一定义，
  /// 与时间线保持一致，两处的顶栏收放手感才相同。
  void _onScrollChanged() {
    final position = _scrollController.hasClients
        ? _scrollController.position
        : null;
    if (position == null) return;
    final next = collapseProgress(position.pixels);
    if (!collapseChanged(_collapse, next)) return;
    setState(() => _collapse = next);
  }

  /// 类型筛选栏随内容一起滚走，这样缩略图能顶到透明标题栏下面。
  ///
  /// showFilter 为 false（排序态、空态入口）时返回 null，直接不产出头部；
  /// 返回 null 而不是空 SizedBox，可以少一层布局。
  Widget? _gridHeader(
    BuildContext context,
    GalleryRepository repo,
    bool showFilter,
    bool showKindBar,
  ) {
    if (!showFilter) return null;
    return Column(
      children: [
        // 先垫出标题栏高度，筛选条才不会被 AppBar 压住
        SizedBox(height: appBarInset(context)),
        MediaFilterBar(
          kindKey: _kindFilter,
          onKindSelected: (key) => setState(() => _kindFilter = key),
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
          showKind: showKindBar,
          ascending: _ascending,
          onOrderSelected: (value) => setState(() => _ascending = value),
          flatView: _flatViewOf(repo),
          onFlatSelected: (value) => setState(() => _flatViewOverride = value),
        ),
      ],
    );
  }

  /// 指向网格 State：删除后用它恢复滚动锚点，也用来取滚动条的日期文案。
  final GlobalKey<MediaGridViewState> _gridKey =
      GlobalKey<MediaGridViewState>();

  /// 双指捏合改列数。late final 保证第一次用到时才读 context。
  /// 详情页用全局 2~16 的列数区间，和相册列表 1~4 的粗网格不是一套。
  late final PinchColumnGesture _pinch = PinchColumnGesture(
    current: () => context.read<GalleryRepository>().detailColumns,
    apply: (columns) =>
        context.read<GalleryRepository>().setDetailColumns(columns),
    min: GalleryRepository.minColumns,
    max: GalleryRepository.maxColumns,
    // 选择 / 排序态期间捏合上限锁在 6：大列数下勾选与拖动都会失效
    maxOverride: () => _selecting || _reordering
        ? GalleryRepository.maxEditColumns
        : GalleryRepository.maxColumns,
  );

  /// 常驻在标题栏的「视图 / 筛选」面板。
  ///
  /// 面板本身在 [openViewFilterMenu] 里；平铺与类型筛选都只改本页状态，
  /// 与筛选栏胶囊共用，退出页面即重置。
  Future<void> _openViewFilterMenu(GalleryRepository repo) {
    return openViewFilterMenu(
      context,
      repo,
      kind: _kindFilter,
      onKind: (kind) => setState(() => _kindFilter = kind),
      // 集合内页没有相册胶囊行，菜单里不出现这个开关。
      includeAlbumBar: false,
      // 胶囊与菜单共用本页的临时视图状态，不写仓库。
      flatView: _flatViewOf(repo),
      onFlatView: (value) => setState(() => _flatViewOverride = value),
      ascending: _ascending,
      onAscending: (value) => setState(() => _ascending = value),
    );
  }

  /// 显式编辑态：一项都没选时也保持选择界面（取消最后一项不会被弹回浏览态）
  bool _selectMode = false;

  /// 选择态 = 显式开关打开，或选择集非空（两者有一个成立就算）。
  bool get _selecting => _selectMode || _selection.isNotEmpty;

  @override
  void initState() {
    super.initState();
    // 滚动监听在这里挂上，dispose 里必须成对摘掉
    _scrollController.addListener(_onScrollChanged);
  }

  @override
  void dispose() {
    // 先摘监听再 dispose：顺序反了会在销毁过程中收到滚动回调
    _scrollController.removeListener(_onScrollChanged);
    _scrollController.dispose();
    super.dispose();
  }

  // ---------------- 选择 ----------------

  /// 列数超过上限时禁用长按/滑动进入选择
  /// （用户要求：大列数只浏览，要选择先降到 6 列）。
  /// 这个阈值与「批量选择」入口、捏合上限共用同一个常量。
  bool get _selectionDisabled =>
      context.read<GalleryRepository>().detailColumns >
      GalleryRepository.maxEditColumns;

  /// 点按切换选中；第一次点按顺带把页面切进选择态。
  void _toggle(String id) {
    if (_selectionDisabled) return;
    setState(() {
      _selectMode = true;
      if (!_selection.add(id)) _selection.remove(id);
    });
  }

  /// 长按进入选择态并选中该项（和图片页一致：不再用 _toggle 反复翻转）
  void _onLongPress(MediaItem item) {
    if (_selectionDisabled) return;
    // 双指捏合期间不进入编辑态：第二根手指可能落在网格外（筛选栏、
    // 标题区），网格内部数不到它，这里按页面级指针再做一次兜底。
    if (_pinch.active) return;
    // mediumImpact 比 selectionClick 重，长按是一次明确的动作
    HapticFeedback.mediumImpact();
    setState(() {
      _selectMode = true;
      _selection.add(item.id);
    });
  }

  /// 滑动批量选择：只加不减，避免来回滑动时反复切换
  void _onBrushSelect(MediaItem item) {
    if (_selectionDisabled) return;
    if (_selection.contains(item.id)) return;
    // selectionClick 很轻，滑动连续经过时也不吵
    HapticFeedback.selectionClick();
    setState(() {
      _selectMode = true;
      _selection.add(item.id);
    });
  }

  /// 起点已选中时，滑动经过的项被取消选择（只减不加）
  void _onBrushDeselect(MediaItem item) {
    if (_selectionDisabled) return;
    if (!_selection.contains(item.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _selection.remove(item.id));
  }

  /// 选中项是否全部已收藏（决定菜单显示「收藏」还是「取消收藏」）
  bool get allFavorited {
    // 空选择返回 false：菜单此时不该出现，兜底成「收藏」而不是「取消收藏」
    if (_selection.isEmpty) return false;
    final repo = context.read<GalleryRepository>();
    // 全选时选中项可能上千；先建一次 id 表，避免每项线性扫一遍全库。
    final byId = repo.itemLookup();
    return _selection.every((id) => byId[id]?.favorite ?? false);
  }

  /// 批量收藏/取消收藏：仓库按每项当前状态取反，混合选择也能得到
  /// 合理的整体结果（不是整批设成同一状态）。
  ///
  /// 副作用：仓库 notify 后网格与相册封面会重建；随后清空选择并提示，
  /// 提示里的 count 是操作前的项数。
  void _toggleFavoriteSelection() {
    if (_selection.isEmpty) return;
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    final count = _selection.length;
    repo.toggleFavorite(_selection.toList(growable: false));
    _clearSelection();
    showGallerySnack(context, s.albumFavoriteUpdatedSnack(count));
  }

  /// 退出选择态：清空集合并把显式开关一起关掉。
  ///
  /// 开头的 return 只是省一次空 setState，不影响语义。
  void _clearSelection() {
    if (_selection.isEmpty && !_selectMode) return;
    setState(() {
      _selection.clear();
      _selectMode = false;
    });
  }

  /// 全选 / 全不选：已经全选时再点就清空，否则补满。
  ///
  /// ids 是当前筛选后的可见项，所以「全选」只作用于筛过的结果。
  void _selectAll(List<String> ids) {
    if (ids.isEmpty) return;
    setState(() {
      if (_selection.length == ids.length) {
        _selection.clear();
      } else {
        _selection
          ..clear()
          ..addAll(ids);
      }
    });
  }

  /// 日期表头最右端的「全选」：只增删这一组，不动其它日期已选的内容。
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

  /// 反选：可见项里已选的去掉、未选的加上；范围同样只限筛过的 ids。
  void _invert(List<String> ids) {
    setState(() {
      for (final id in ids) {
        if (!_selection.add(id)) _selection.remove(id);
      }
    });
  }

  // ---------------- 操作 ----------------

  /// 「添加内容」底部弹层：从系统相册导入，或从应用里已有照片挑。
  ///
  /// 未分类只给系统导入——没有相册实体可「添加」；收藏没有目标集合，
  /// 入口本身就不显示。弹层用 pop 返回字符串而不是回调，避免 sheet
  /// 关闭后再碰已销毁的 context。
  Future<void> _showAddSheet() async {
    final repo = context.read<GalleryRepository>();
    // 收藏没有「加入当前集合」的入口；未分类只能从系统相册导入。
    if (widget.collection.isFavorites) return;
    final album = _albumOf(repo);
    if (widget.collection.isAlbum && album == null) return;
    // 用 pop 的返回值区分分支：'system' / 'app'，点空白关闭则为 null
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final s = AppStrings.of(sheetContext);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  s.albumAddContent,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                trailing: Text(
                  album == null
                      ? s.uncategorized
                      : s.albumNamedTitle(album.name),
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Theme.of(sheetContext).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: Text(s.albumAddFromSystem),
                //subtitle: const Text('从手机相册挑照片或视频导入'),
                onTap: () => Navigator.of(sheetContext).pop('system'),
              ),
              // 未分类没有相册实体，「从照片中添加」无从谈起
              if (album != null)
                ListTile(
                  leading: const Icon(Icons.add_photo_alternate_outlined),
                  title: Text(s.albumAddFromPhotos),
                  //subtitle: const Text('把应用里已有的内容放进这个相册'),
                  onTap: () => Navigator.of(sheetContext).pop('app'),
                ),
            ],
          ),
        );
      },
    );
    // 弹层期间页面可能已被返回键关掉，先确认还挂着
    if (!mounted || picked == null) return;
    if (picked == 'system') {
      await _importFromSystem();
    } else {
      await _addFromPhotos();
    }
  }

  /// 打开系统相册选择器；真实相册会把当前相册预选为导入目标，
  /// 未分类则只做纯导入（导入后落在时间线，不归属任何相册）。
  Future<void> _importFromSystem() async {
    if (widget.collection.isFavorites) return;
    final repo = context.read<GalleryRepository>();
    final album = _albumOf(repo);
    if (album == null) {
      await showSystemGallerySheet(context);
      return;
    }
    await showSystemGallerySheet(context, presetAlbumId: album.id);
  }

  /// 从应用内已有照片挑：整页 sheet，挑完由 _PickFromAppSheet 自己写库，
  /// 本方法不接收返回值，所以落库失败与否都由子组件负责提示。
  Future<void> _addFromPhotos() async {
    final albumId = widget.collection.albumId;
    if (albumId == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      // 不跟手下滑：手势全部留给网格，
      // 才能像其它页一样「左右划锁定、上下滑滚动」
      enableDrag: false,
      // 让 sheet 自己避让刘海和底部手势条，网格才能铺到边缘
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => FractionallySizedBox(
        // 0.82：顶部留一截背景，点一下即可关，也提示这是浮层
        heightFactor: 0.82,
        child: _PickFromAppSheet(albumId: albumId),
      ),
    );
  }

  /// 把选中项移动到别的相册：可多选目标相册，也可以现场新建。
  ///
  /// 当前相册从候选里排掉（移到自己没有意义）。交集（默认）用勾选集
  /// 替换归属，源相册会被摘掉；并集只追加勾选的相册，源相册保留。
  /// 预勾选始终是所有选中项共同所在的其它相册，并集独有的相册只显示
  /// 蓝色对钩提示。一个都不勾且处于交集方式时移出全部相册，进入「未分类」。
  Future<void> _moveToOtherAlbum() async {
    final ids = _selection.toList(growable: false);
    if (ids.isEmpty) return;
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    final sourceId = widget.collection.albumId;
    // 预勾选排除当前相册：这个入口的语义是「移出去」，不能把源相册带回来
    final initial = repo.commonAlbumIds(ids);
    final union = repo.unionAlbumIds(ids);
    if (sourceId != null) {
      initial.remove(sourceId);
      union.remove(sourceId);
    }
    final pick = await showAlbumMultiPickerSheet(
      context,
      title: s.albumMoveToOtherAlbum,
      initialSelectedIds: initial,
      unionSelectedIds: union,
      excludeAlbumId: sourceId,
    );
    if (!mounted || pick.cancelled) return;
    if (pick.addOnly) {
      await repo.addToAlbums(ids, pick.albumIds);
    } else {
      await repo.setItemAlbums(ids, pick.albumIds);
    }
    if (!mounted) return;
    _clearSelection();
    showGallerySnack(
      context,
      pick.addOnly
          ? s.albumMoveAddedSnack(ids.length, pick.albumIds.length)
          : pick.albumIds.isEmpty
          ? s.albumMoveUnfiledSnack
          : s.albumMovedSnack(ids.length, pick.albumIds.length),
    );
  }

  /// 从当前相册移出：只断开关联，文件仍留在「照片」时间线里。
  /// 未分类没有可移出的归属，直接返回。
  Future<void> _removeFromThisAlbum() async {
    final ids = _selection.toList(growable: false);
    final albumId = widget.collection.albumId;
    if (ids.isEmpty || albumId == null) return;
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    await repo.removeFromAlbum(albumId, ids);
    if (!mounted) return;
    _clearSelection();
    showGallerySnack(context, s.albumRemovedSnack(ids.length));
  }

  /// 导出选中项到系统相册「PrivatePhotos」，用返回的成功条数做提示。
  Future<void> _export() async {
    final ids = _selection.toList(growable: false);
    if (ids.isEmpty) return;
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    final count = await repo.exportToGallery(ids);
    if (!mounted) return;
    showGallerySnack(context, s.albumExportedSnack(count));
  }

  /// 删除选中项：先确认，再移入「最近删除」（保留 30 天）。
  ///
  /// 删除会让网格短一截，所以动手前记下视口最上面那项的锚点，
  /// 删完按同一个 id 把滚动位置找回来，避免列表突然往上跳。
  Future<void> _delete() async {
    final ids = _selection.toList(growable: false);
    if (ids.isEmpty) return;
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    final album = _albumOf(repo);
    final confirmed = await showConfirmDialog(
      context,
      title: s.albumDeleteItemsTitle(ids.length),
      // 未分类只说进回收站；真实相册还要说清「相册和时间线都会移除」
      message: album == null
          ? s.albumDeleteItemsMessage
          : s.albumDeleteItemsInAlbumMessage(album.name),
      confirmText: s.delete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    // 锚点必须在删除前取：删完原视口顶部那项可能已经不在了
    final anchor = _gridKey.currentState?.topAnchor();
    await repo.deleteItems(ids);
    if (!mounted) return;
    _clearSelection();
    if (anchor != null) {
      // restoreAnchor 内部走 post-frame，等新列表布局完再跳
      _gridKey.currentState?.restoreAnchor(anchor.$1, anchor.$2);
    }
    showGallerySnack(context, s.albumDeletedItemsSnack(ids.length));
  }

  /// 改封面：真实相册只用相册内的项，未分类只用未归类的项；
  /// 返回 null 表示恢复「用第一张」的默认。
  Future<void> _changeCover() async {
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    final cardKey = _cardKey;
    final title = _titleOf(repo, s);
    // 候选只能是这个集合里的项，封面不能指到集合外面去
    final items = repo.itemsOfCollection(widget.collection);
    if (items.isEmpty) {
      showGallerySnack(context, s.albumEmptyCollectionAddHint);
      return;
    }
    final pick = await showCoverPickerSheet(
      context,
      albumTitle: title,
      items: items,
      currentItemId: repo.cardCoverItemIdFor(cardKey),
    );
    if (!mounted || pick.cancelled) return;
    await repo.setCardCover(cardKey, pick.itemId);
    //if (!mounted) return;
    //showGallerySnack(context, pick.itemId == null ? '已恢复默认封面' : '封面已更新');
  }

  /// 内页背景图：真实相册与「未分类」各自独立保存，与全局背景互不影响。
  ///
  /// 入口在「更多」菜单里；编辑页返回后由本方法写回仓库，页面随即换底。
  Future<void> _editBackground() async {
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    final album = _albumOf(repo);
    final cardKey = _cardKey;
    final title = album == null
        ? (widget.collection.isFavorites ? s.favorites : s.uncategorized)
        : s.albumQuotedName(album.name);
    final result = await showBackgroundEditor(
      context,
      title: s.albumBackgroundEditorTitle(title),
      initial: repo.cardBackgroundSetting(cardKey),
    );
    if (!mounted || result.cancelled) return;
    await repo.setCardBackgroundSetting(
      cardKey,
      result.cleared ? null : result.setting,
    );
    if (!mounted) return;
    showGallerySnack(
      context,
      result.cleared
          ? s.albumBackgroundCleared(title)
          : s.albumBackgroundUpdated(title),
    );
  }

  /// 重命名：仓库内部会 trim，空名或同名会直接忽略，所以这里不再重复校验，
  /// 提示语也就按「用户输入的名字」原样回显。
  Future<void> _renameAlbum() async {
    final album = _albumOf(context.read<GalleryRepository>());
    if (album == null) return;
    final s = AppStrings.of(context);
    final name = await showTextInputDialog(
      context,
      title: s.albumRenameTitle,
      initialValue: album.name,
    );
    if (name == null || !mounted) return;
    await context.read<GalleryRepository>().renameAlbum(album.id, name);
    if (!mounted) return;
    showGallerySnack(context, s.albumRenamed(name));
  }

  /// 删除相册本身（不动里面的文件），删完直接退回相册列表。
  ///
  /// 用 maybePop 而不是 pop：这页若是被直接打开、底下没有可弹的页面，
  /// maybePop 会安静地什么都不做，而 pop 会抛「nothing to pop」。
  Future<void> _deleteAlbum() async {
    final album = _albumOf(context.read<GalleryRepository>());
    if (album == null) return;
    final s = AppStrings.of(context);
    final ok = await showConfirmDialog(
      context,
      title: s.albumDeleteTitle,
      message: s.albumDeleteOnlyMessage(album.name),
      confirmText: s.albumDeleteTitle,
      destructive: true,
    );
    if (!ok || !mounted) return;
    await context.read<GalleryRepository>().deleteAlbum(album.id);
    if (!mounted) return;
    Navigator.of(context).maybePop();
  }

  /// ScrollRail 的气泡文案：取视口最靠上那项的拍摄日。
  ///
  /// 锚点与日期格式化的细节都在 [topItemDayLabel] 里，与其它页共用；
  /// 拿不到锚点或项已消失时返回空串，滚动条自己会隐藏气泡。
  String _scrollLabel(double offset) => topItemDayLabel(context, _gridKey);

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    // watch：集合内容、列数、仓库里的平铺初值任一变化都要重建网格
    final repo = context.watch<GalleryRepository>();
    final collection = widget.collection;
    final album = _albumOf(repo);
    final title = _titleOf(repo, s);
    // 收藏 / 未分类的集合内顺序由仓库套在查询结果上；真实相册沿用
    // Album.itemIds 的顺序。页面只消费统一入口。
    final allItems = repo.itemsOfCollection(collection);
    // 类型筛选在本地做：仓库返回的已排好序，where 不会打乱顺序；
    // matchesFilter 把项目束也算作图片（见 MediaKind.matchesFilter）。
    // 最后再按本页排序方向换一份，正序时按天重排、同日保持手动位次。
    final items = mediaInBrowseOrder(
      _kindFilter == 'all'
          ? allItems
          : allItems
                .where((item) => item.kind.matchesFilter(_kindFilter))
                .toList(),
      ascending: _ascending,
    );
    // 当前可见项的 id，供全选/反选/滑选与空态判断共用
    final ids = <String>[for (final item in items) item.id];
    final scheme = Theme.of(context).colorScheme;
    // 内页背景按 cardKey 读取：真实相册、收藏、未分类各存一份，
    // 未设置时不继承全局背景。
    final background = repo.cardBackgroundSetting(_cardKey);
    // 菜单的图标与文案共用同一次判断：getter 会为选中项建一次 id 表，
    // 在 build 里连调两次等于白建第二张。
    final favorited = allFavorited;

    return PopScope(
      // 排序态或选择态都先拦返回：一次返回只退出当前模式，不退页面
      canPop: !(_reordering || _selecting),
      onPopInvokedWithResult: (didPop, result) {
        // 已经 pop 成功：页面马上销毁，再改状态没有意义
        if (didPop) return;
        setState(() {
          _reordering = false;
          _selectMode = false;
          _selection.clear();
        });
      },
      child: PageBackdrop(
        setting: background,
        child: Scaffold(
          // 底色交给 PageBackdrop，本页透明才能让相册自己的背景图透出来
          backgroundColor: Colors.transparent,
          // 普通态让内容铺到状态栏下方，滚动时缩略图从透明标题栏下透出来
          extendBodyBehindAppBar: !_reordering,
          appBar: _reordering
              ? AppBar(
                  // 关闭只是退出排序模式；顺序在每次拖动结束时就已落库
                  leading: IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(() => _reordering = false),
                  ),
                  title: Text(s.albumDetailReorderTitle),
                  actions: [
                    // 插入 / 交换两种落位语义，切换会持久化到仓库
                    IconButton(
                      icon: Icon(
                        repo.moveInsert
                            ? Icons.playlist_add_rounded
                            : Icons.swap_horiz_rounded,
                      ),
                      onPressed: () => repo.setMoveInsert(!repo.moveInsert),
                    ),
                    // 「完成」与左上关闭等价，放右边是 iOS 风格的收尾位
                    TextButton(
                      onPressed: () => setState(() => _reordering = false),
                      child: Text(s.done),
                    ),
                  ],
                )
              : _selecting
              ? SelectionAppBar(
                  // 计数用选择集本身：切筛选不会自动清空已选项
                  count: _selection.length,
                  // 全选态只看可见项；ids 为空时必须为 false
                  allSelected:
                      ids.isNotEmpty && _selection.length == ids.length,
                  onClose: _clearSelection,
                  onSelectAll: () => _selectAll(ids),
                  onInvert: () => _invert(ids),
                  // 各分支都是「先执行、再自己决定要不要清空选择」
                  onSelected: (value) {
                    switch (value) {
                      case 'move':
                        _moveToOtherAlbum();
                      case 'remove':
                        _removeFromThisAlbum();
                      case 'favorite':
                        _toggleFavoriteSelection();
                      case 'bundle':
                        // 打包完成后由 onDone 回调清空选择（仓库已 notify）
                        packSelectionIntoBundle(
                          context,
                          _selection.toList(growable: false),
                          onDone: _clearSelection,
                        );
                      case 'unbundle':
                        // 只有选中项里确实有可拆的项目束时才走得到
                        final bundleIds = bundleIdsToUnpack(repo, _selection);
                        if (bundleIds != null) {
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
                  entries: <SelectionAction>[
                    SelectionAction(
                      value: 'move',
                      icon: Icons.drive_file_move_outline,
                      label: s.albumMoveToOtherAlbum,
                    ),
                    // 未分类没有相册归属，不提供「移出相册」
                    if (album != null)
                      SelectionAction(
                        value: 'remove',
                        icon: Icons.playlist_remove_rounded,
                        label: s.albumActionRemoveFromAlbum,
                      ),
                    SelectionAction(
                      value: 'favorite',
                      icon: favorited
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      label: favorited
                          ? s.albumActionUnfavorite
                          : s.albumActionFavorite,
                    ),
                    SelectionAction(
                      value: 'bundle',
                      icon: Icons.auto_stories_rounded,
                      label: s.albumActionBundle,
                    ),
                    // 选中项里至少有一个可拆的项目束，才显示这一项
                    if (bundleIdsToUnpack(repo, _selection) != null)
                      SelectionAction(
                        value: 'unbundle',
                        icon: Icons.dashboard_customize_outlined,
                        label: s.albumActionUnbundle,
                      ),
                    SelectionAction(
                      value: 'export',
                      icon: Icons.upload_rounded,
                      label: s.albumActionExport,
                    ),
                    SelectionAction(
                      value: 'delete',
                      icon: Icons.delete_outline_rounded,
                      label: s.delete,
                      destructive: true,
                    ),
                  ],
                )
              // 浏览态：透明标题栏浮在网格上，文字透明度跟着 _collapse 走
              : AppBar(
                  // 标题栏全透明，缩略图能从状态栏下面穿过去
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  // 内容滚到标题栏下时系统会加一层着色，给个较大的值做分隔
                  scrolledUnderElevation: 10,
                  title: AnimatedOpacity(
                    // 折叠越深标题越淡，让缩略图接替视觉重心
                    opacity: (1 - _collapse).clamp(0.0, 1.0),
                    // 160ms 与滚动死区（0.02）配合，快速滚动时不会闪
                    duration: const Duration(milliseconds: 160),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(title),
                        Text(
                          // 摘要用全量而非筛选后：这行描述的是相册本身
                          allItems.isEmpty
                              ? s.albumEmptyContent
                              : s.itemCount(allItems.length),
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
                    // 图标随当前筛选 / 布局变化，一眼看出正处在哪种视图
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
                    // 收藏没有可添加的目标；未分类保留系统导入入口。
                    if (!collection.isFavorites)
                      IconButton(
                        icon: const Icon(Icons.add_photo_alternate_outlined),
                        onPressed: _showAddSheet,
                      ),
                    PopupMenuButton<String>(
                      tooltip: '',
                      icon: Icon(Icons.edit_outlined, semanticLabel: s.edit),
                      onSelected: (value) {
                        // 大列数下进入编辑/移动前先把列数降到 6（用户要求）
                        if (repo.detailColumns >
                            GalleryRepository.maxEditColumns) {
                          repo.setDetailColumns(
                            GalleryRepository.maxEditColumns,
                          );
                        }
                        if (value == 'move') {
                          // 移动模式最少 4 列：2 / 3 列的大格子不适合排序，
                          // 也会让移动层的日期表头变成无限宽度。
                          if (repo.detailColumns < 4) {
                            repo.setDetailColumns(4);
                          }
                          setState(() => _reordering = true);
                        } else {
                          // 只进入编辑态，不预选任何一项：
                          // 自动选中第一项容易被误当成已勾选而误删。
                          if (items.isEmpty) return;
                          setState(() => _selectMode = true);
                        }
                      },
                      itemBuilder: (context) => [
                        // 只有一项时排序没有意义，直接不给入口
                        if (allItems.length > 1)
                          PopupMenuItem(
                            value: 'move',
                            child: ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.swap_vert_rounded),
                              title: Text(s.albumSortAction),
                            ),
                          ),
                        PopupMenuItem(
                          value: 'select',
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.checklist_rounded),
                            title: Text(s.albumBulkSelect),
                          ),
                        ),
                      ],
                    ),
                    // 封面 / 背景对未分类也开放；重命名 / 删除只对真实相册
                    PopupMenuButton<String>(
                      tooltip: '',
                      icon: Icon(
                        Icons.more_vert_rounded,
                        semanticLabel: s.more,
                      ),
                      onSelected: (value) {
                        switch (value) {
                          case 'cover':
                            _changeCover();
                          case 'background':
                            _editBackground();
                          case 'rename':
                            _renameAlbum();
                          case 'delete':
                            _deleteAlbum();
                        }
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'cover',
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.image_outlined),
                            title: Text(s.albumChangeCover),
                          ),
                        ),
                        PopupMenuItem(
                          value: 'background',
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.wallpaper_rounded),
                            title: Text(s.backgroundImage),
                            // 已选背景的缩略图；与设置页、卡片菜单一致
                            trailing: background == null
                                ? null
                                : BackgroundThumbnail(
                                    setting: background,
                                    size: 36,
                                  ),
                          ),
                        ),
                        if (album != null) ...[
                          PopupMenuItem(
                            value: 'rename',
                            child: ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(
                                Icons.drive_file_rename_outline,
                              ),
                              title: Text(s.albumRenameTitle),
                            ),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.delete_outline_rounded),
                              title: Text(s.albumDeleteTitle),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
          // 原始指针层：网格内部的滚动/选择手势之外再挂一层捏合，
          // 用 Listener 而不是 GestureDetector，才能自己分辨第二指
          body: Listener(
            // translucent：空白处也要收到指针，否则捏合起手会漏
            behavior: HitTestBehavior.translucent,
            onPointerDown: _pinch.down,
            onPointerMove: _pinch.move,
            onPointerUp: _pinch.up,
            onPointerCancel: _pinch.up,
            child: Column(
              children: [
                // 排序时顶部多一条操作提示（见 _MoveHint）
                if (_reordering) const _MoveHint(),
                Expanded(
                  child: items.isEmpty
                      ? Column(
                          children: [
                            // 排序态没有透明标题栏，不必替状态栏留白
                            SizedBox(
                              height: _reordering ? 0 : appBarInset(context),
                            ),
                            // 空结果也保留类型筛选，否则选到空类型后无法切回来
                            if (!_reordering)
                              MediaFilterBar(
                                kindKey: _kindFilter,
                                onKindSelected: (key) =>
                                    setState(() => _kindFilter = key),
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  4,
                                  14,
                                  4,
                                ),
                                showKind: repo.showKindBar,
                                ascending: _ascending,
                                onOrderSelected: (value) =>
                                    setState(() => _ascending = value),
                                flatView: _flatViewOf(repo),
                                onFlatSelected: (value) =>
                                    setState(() => _flatViewOverride = value),
                              ),
                            Expanded(
                              child: EmptyView(
                                icon: collection.isFavorites
                                    ? Icons.favorite_border_rounded
                                    : Icons.photo_library_outlined,
                                // 区分「集合本来就空」和「筛出来为空」两套文案
                                title: allItems.isEmpty
                                    ? (collection.isFavorites
                                          ? s.albumEmptyFavorites
                                          : collection.isUnfiled
                                          ? s.albumEmptyAllSorted
                                          : s.albumEmptyNamed(title))
                                    : s.albumEmptyFiltered,
                                actions: allItems.isEmpty && album != null
                                    ? [
                                        FilledButton.icon(
                                          onPressed: _showAddSheet,
                                          icon: const Icon(
                                            Icons.add_photo_alternate_outlined,
                                          ),
                                          label: Text(s.albumAddContent),
                                        ),
                                      ]
                                    : const <Widget>[],
                              ),
                            ),
                          ],
                        )
                      : Stack(
                          children: [
                            MediaGridView(
                              key: _gridKey,
                              controller: _scrollController,
                              items: items,
                              // 平铺开关关掉日期分组，整块连续排
                              groupByDay: !_flatViewOf(repo),
                              // 正序时日期组从早到晚排列
                              ascending: _ascending,
                              columns: repo.detailColumns,
                              // 列数小于 4 自动切瀑布流，与图片页同一规则。
                              masonry: masonryEnabledForColumns(
                                repo.detailColumns,
                              ),
                              selectionMode: _selecting,
                              selectedIds: _selection,
                              reorderMode: _reordering,
                              moveInsert: repo.moveInsert,
                              // 列数 > 8 时缩略图太小，角标会糊成一团，干脆不画
                              hideBadges: repo.detailColumns > 8,
                              // 底部 40：最后一行不贴屏幕底边，留点余量
                              bottomPadding: 40,
                              // 排序态和空态不挂筛选头（空态在上一分支自己排）
                              header: _gridHeader(
                                context,
                                repo,
                                !_reordering && allItems.isNotEmpty,
                                repo.showKindBar,
                              ),
                              // 点按整格进查看器，把整屏 id 一起传过去，
                              // 左右滑才连续；选择态下勾选只认右上角按钮热区
                              onTapWithHero: (item, heroScope) {
                                // 项目束进入自己的图片网格页，其余照旧进查看器
                                if (openBundleViewIfNeeded(context, item)) {
                                  return;
                                }
                                Navigator.of(context).push(
                                  mediaViewerRoute<void>(
                                    (_) => MediaViewerPage(
                                      ids: <String>[
                                        for (final each in items) each.id,
                                      ],
                                      initialIndex: items.indexOf(item),
                                      heroScope: heroScope,
                                    ),
                                  ),
                                );
                              },
                              onSelectionToggle: (item) => _toggle(item.id),
                              // 排序态禁用长按进入选择，避免和拖拽抢手势
                              onLongPress: _reordering ? null : _onLongPress,
                              onBrushSelect: _onBrushSelect,
                              onBrushDeselect: _onBrushDeselect,
                              // 编辑态每组日期表头右端的「全选」
                              onSelectGroup: _toggleGroupSelection,
                              // 真实相册写 Album.itemIds；收藏 / 未分类写
                              // 各自的集合内顺序，不再影响时间线。
                              onReorderList: (ordered) =>
                                  repo.reorderCollection(collection, ordered),
                            ),
                            // 滚动条浮在网格右侧，自己淡出，不占布局宽度
                            if (!_selecting && !_reordering)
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
          ),
        ),
      ),
    );
  }
}

/// 排序态顶部的操作提示条：说明拖拽只在「同一天」的范围内生效，
/// 跨天的先后关系由拍摄时间决定，手动排序插不进去。
class _MoveHint extends StatelessWidget {
  const _MoveHint();

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      // 左右 14 与网格内边距对齐；上 10 下 6 让提示贴近列表又不挤
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      // 竖 9：给 11.5 号字留出上下余量，条子不至于太瘦
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        // 8% 主色：看得出是提示，又不抢缩略图的注意力
        color: scheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          // 17 与 11.5 号文字的视觉高度匹配
          Icon(Icons.drag_indicator_rounded, size: 17, color: scheme.primary),
          // 图标与文字之间 8 的呼吸
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              s.albumMoveHint,
              style: TextStyle(fontSize: 11.5, color: scheme.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}

/// 从应用里已有的内容中挑选加入相册。
/// 「从照片中添加」：与系统相册导入一致的**时间线视图**
/// （日期分组 + 类型筛选 + 批量选择）。
///
/// 这一层只管选、不改数据：确认后由 _commit 一次性写库并关闭弹层，
/// 中途取消直接 pop，仓库里不会留下半成品。
class _PickFromAppSheet extends StatefulWidget {
  const _PickFromAppSheet({required this.albumId});

  final String albumId;

  @override
  State<_PickFromAppSheet> createState() => _PickFromAppSheetState();
}

class _PickFromAppSheetState extends State<_PickFromAppSheet> {
  /// 本次挑选的 id 集合，确认后整批交给 addToAlbum。
  final Set<String> _selection = <String>{};

  /// 类型筛选；null 表示「全部」，对应筛选条的 'all'。
  MediaKind? _kind;

  /// 排序方向：false = 倒序（最新在前，默认），true = 正序。
  /// 只影响本次挑选，关闭弹层即丢弃。
  bool _ascending = false;

  /// 连续平铺：false = 按日期分组（默认），true = 不分组。
  /// 同样只影响本次挑选。
  bool _flatView = false;

  /// 点按切换选中：先尝试移除，没移除掉才加入。
  void _toggle(String id) {
    setState(() {
      if (!_selection.remove(id)) _selection.add(id);
    });
  }

  /// 日期表头最右端的「全选」：只增删这一组，不动其它日期已选的内容。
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

  /// 一次性把选中项加进相册，然后关闭弹层。
  ///
  /// 先取出提示通道 / navigator 再 await：仓库写完返回时本 State 可能
  /// 已经不在树上，回头再取 context 会报错；提示挂在根 Overlay 上，
  /// 本页关掉之后仍能弹出。
  Future<void> _commit() async {
    final ids = _selection.toList(growable: false);
    if (ids.isEmpty) return;
    final repo = context.read<GalleryRepository>();
    // 文案、提示通道与 navigator 都在 await 前取好：
    // 仓库写完返回时本 State 可能已经不在树上
    final s = AppStrings.of(context);
    final snack = GallerySnackChannel.of(context);
    final navigator = Navigator.of(context);
    await repo.addToAlbum(widget.albumId, ids);
    snack?.show(s.albumAddedToAlbumSnack(ids.length));
    if (mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    // watch：加入相册后候选集会立刻变少，弹层要跟着刷新
    final repo = context.watch<GalleryRepository>();
    // 已在相册里的项不再出现在候选里，避免重复添加。
    // 先取 id 集合再过滤：否则每个候选项都要线性扫一遍相册 id。
    final inAlbum = repo.albumItemIds(widget.albumId);
    final candidates = repo.items
        .where((item) => !inAlbum.contains(item.id))
        .toList();
    // 类型筛选只在候选里再筛一层，不改候选集本身
    final visible = _kind == null
        ? candidates
        : candidates.where((item) => item.kind == _kind).toList();
    // 排序方向只影响展示，不改候选集本身
    final ordered = mediaInBrowseOrder(visible, ascending: _ascending);
    final scheme = Theme.of(context).colorScheme;

    return SafeArea(
      // 顶部已有 drag handle，不再重复留白
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            // 左右 18 与标题、筛选条统一；下 6 让副标题贴近筛选条
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        s.albumAddFromPhotos,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        // 用候选数而不是可见数：这行说的是整体可选量
                        candidates.isEmpty
                            ? s.albumPickFromAppSubtitleEmpty
                            : s.albumPickFromAppSubtitle(candidates.length),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                // 全选 / 取消全选，作用范围是筛选后的 visible
                TextButton(
                  onPressed: visible.isEmpty
                      ? null
                      : () => setState(() {
                          if (_selection.length == visible.length) {
                            _selection.clear();
                          } else {
                            _selection
                              ..clear()
                              ..addAll(visible.map((item) => item.id));
                          }
                        }),
                  child: Text(
                    _selection.length == visible.length && visible.isNotEmpty
                        ? s.albumDeselectAll
                        : s.albumSelectAll,
                  ),
                ),
              ],
            ),
          ),
          // 一个候选都没有时，类型筛选没有意义
          if (candidates.isNotEmpty)
            MediaFilterBar(
              kindKey: _kind?.value ?? 'all',
              onKindSelected: (value) => setState(
                () =>
                    _kind = value == 'all' ? null : MediaKind.fromValue(value),
              ),
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
              ascending: _ascending,
              onOrderSelected: (value) => setState(() => _ascending = value),
              flatView: _flatView,
              onFlatSelected: (value) => setState(() => _flatView = value),
            ),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      candidates.isEmpty
                          ? s.albumPickFromAppEmpty
                          : s.albumEmptyFiltered,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : MediaGridView(
                    items: ordered,
                    // 时间 / 平铺胶囊只改本弹层的展示方式
                    groupByDay: !_flatView,
                    ascending: _ascending,
                    // 用主时间线的列数，进出弹层观感一致
                    columns: repo.columns,
                    // 弹层只用于多选，保持正方形网格，方便点选与滑选
                    // 这个弹层天生就是选择模式，没有浏览态
                    selectionMode: true,
                    selectedIds: _selection,
                    onTap: (item) => _toggle(item.id),
                    // 滑选只在集合真的变了时才 setState，避免白刷
                    onBrushSelect: (item) {
                      if (_selection.add(item.id)) setState(() {});
                    },
                    onBrushDeselect: (item) {
                      if (_selection.remove(item.id)) setState(() {});
                    },
                    // 每个日期表头右端的「全选」，和整页选择态一致
                    onSelectGroup: _toggleGroupSelection,
                    // 12：下面还有一条固定底栏，不用让太多
                    bottomPadding: 12,
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    // 左边在「操作提示」和「已选计数」之间切换
                    _selection.isEmpty
                        ? s.albumPickBrushHint
                        : s.selectedCount(_selection.length),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                // 一项没选时置灰，避免空提交
                FilledButton.icon(
                  onPressed: _selection.isEmpty ? null : _commit,
                  icon: const Icon(Icons.library_add_check_rounded, size: 18),
                  label: Text(s.albumAddToAlbum),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 收起标题栏的浅灰底色（比纯黑更像磨砂玻璃，白色图标在上面更清楚）
