// 搜寻相似：先选一张照片 / 视频，再用它的向量检索最接近的媒体。
//
// 选图网格与结果网格都继承图片页的浏览布局；顶部胶囊栏在两种视图里都
// 保留：相册 / 类型把候选与命中限制在所选范围，排序 / 平铺只作用于选图
// 网格（结果始终按相似度排序）。
//
// 找完之后的结果视图支持编辑模式：点标题栏编辑图标或长按缩略图进入，
// 批量动作与智能整理一致。编辑态下改相册 / 类型筛选会把被筛掉的
// 选中项同步移除；点「重新选择」或切排序 / 平铺会先退出编辑再回到选图。
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_ai.dart';
import '../l10n/strings_common.dart';
import '../models/media_item.dart';
import '../services/ai/embedding_gemma_service.dart';
import '../services/gallery_repository.dart';
import '../widgets/ai/ai_browse_grid.dart';
import '../widgets/ai/ai_filter_bar.dart';
import '../widgets/ai/ai_results_view.dart';
import '../widgets/ai/ai_selection.dart';
import '../widgets/empty_view.dart';
import '../widgets/media_grid.dart';
import '../widgets/page_backdrop.dart';
import '../widgets/selection_app_bar.dart';

/// 以图搜图 / 搜寻相似页面。
class AiSimilarPage extends StatefulWidget {
  const AiSimilarPage({super.key});

  @override
  State<AiSimilarPage> createState() => _AiSimilarPageState();
}

class _AiSimilarPageState extends State<AiSimilarPage> {
  /// 相册 / 类型 / 排序 / 平铺；选图与结果视图共用。
  late final AiFilterController _filters;

  /// 结果视图的编辑态（批量选择）。
  final AiSelection _selection = AiSelection();

  /// 网格句柄：删除后恢复滚动锚点。
  final GlobalKey<MediaGridViewState> _gridKey =
      GlobalKey<MediaGridViewState>();

  MediaItem? _selected;

  /// 未过滤的命中集：胶囊变化时直接在它上面过滤，不必重跑模型。
  List<MediaItem> _rawResults = const <MediaItem>[];

  /// 检索结果 id → 余弦相似度；在缩略图左下角以 0.00~1.00 显示。
  Map<String, double> _scores = const <String, double>{};
  bool _busy = false;
  String? _error;

  /// 检索代次：重新选择 / 切排序时让在途结果作废。
  int _searchToken = 0;

  @override
  void initState() {
    super.initState();
    _filters = AiFilterController(context.read<GalleryRepository>())
      ..addListener(_onFiltersChanged);
  }

  @override
  void dispose() {
    _filters.removeListener(_onFiltersChanged);
    _filters.dispose();
    super.dispose();
  }

  /// 胶囊变化：排序 / 平铺只作用于选图网格，结果视图下先退回选图；
  /// 相册 / 类型直接过滤命中集，保留当前的相似度顺序。
  void _onFiltersChanged() {
    final change = _filters.lastChanged;
    final browseOnly =
        change == AiFilterField.order || change == AiFilterField.flatView;
    if (browseOnly && _selected != null) {
      _reset();
      return;
    }
    if (!mounted) return;
    setState(() {
      if (_selection.selecting) {
        // 相册 / 类型收窄了结果的可见范围：把被筛掉的选中项移除，
        // 避免批量动作作用到屏幕上已经看不见的内容。
        _selection.retainVisible(<String>{
          for (final item in _filters.filterScoped(_rawResults)) item.id,
        });
      }
    });
  }

  Future<void> _find(MediaItem item) async {
    final service = context.read<EmbeddingGemmaService>();
    final s = AppStrings.of(context);
    final token = ++_searchToken;
    setState(() {
      // 换查询图后旧结果整体作废，旧选择也不再有意义。
      _selection.clear();
      _selected = item;
      _rawResults = const <MediaItem>[];
      _scores = const <String, double>{};
      _busy = true;
      _error = null;
    });
    try {
      final hits = await service.findSimilarHits(item);
      if (!mounted || token != _searchToken) return;
      // service 只回 id + 分数；这里顺手解析成媒体项，两个列表保持同序。
      // 一次建表，避免逐条命中各扫一遍全库。
      final byId = service.repository.itemLookup();
      final items = <MediaItem>[];
      final scores = <String, double>{};
      for (final hit in hits) {
        final media = byId[hit.itemId];
        if (media == null) continue;
        items.add(media);
        scores[media.id] = hit.score;
      }
      setState(() {
        _rawResults = items;
        _scores = scores;
      });
    } catch (error) {
      if (!mounted || token != _searchToken) return;
      setState(() => _error = s.aiSearchFailed(error));
    } finally {
      if (mounted && token == _searchToken) setState(() => _busy = false);
    }
  }

  void _reset() {
    // 让在途检索作废：否则旧结果回来会把选图视图又盖成结果视图。
    _searchToken++;
    setState(() {
      _selection.clear();
      _selected = null;
      _rawResults = const <MediaItem>[];
      _scores = const <String, double>{};
      _error = null;
      _busy = false;
    });
  }

  /// 进入显式编辑态；一项都不预选，避免误操作。
  void _enterSelection(GalleryRepository repo) {
    setState(() => _selection.enter(repo));
  }

  void _exitSelection() {
    setState(() => _selection.clear());
  }

  void _toggleSelection(MediaItem item) {
    setState(() => _selection.toggle(item));
  }

  void _onLongPress(MediaItem item) {
    final repo = context.read<GalleryRepository>();
    if (!_selection.canEdit(repo)) return;
    setState(() => _selection.longPress(repo, item));
  }

  void _onBrushSelect(MediaItem item) {
    final repo = context.read<GalleryRepository>();
    if (!_selection.canEdit(repo) || _selection.contains(item.id)) return;
    setState(() => _selection.brushSelect(repo, item));
  }

  void _onBrushDeselect(MediaItem item) {
    final repo = context.read<GalleryRepository>();
    if (!_selection.canEdit(repo) || !_selection.contains(item.id)) return;
    setState(() => _selection.brushDeselect(repo, item));
  }

  void _toggleGroupSelection(List<MediaItem> items) {
    if (items.isEmpty) return;
    setState(() => _selection.toggleGroup(items));
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<GalleryRepository>();
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    final selected = _selected;
    // 空态判断走计数，不建整份列表：repo.items 每次调用都会过滤一遍全库。
    final libraryEmpty = repo.itemCount == 0;
    // 命中按仓库里的最新对象解析：删除后自动消失，收藏等状态也立即跟随。
    // 先建一次 id 表：结果最多几十项，但每次 build 逐项扫全库仍是
    // O(结果 × 全库)，打开收藏 / 相册后会频繁通知重建。
    final byId = _rawResults.isEmpty
        ? const <String, MediaItem>{}
        : repo.itemLookup();
    final rawLive = <MediaItem>[for (final item in _rawResults) ?byId[item.id]];
    final results = _filters.filterScoped(rawLive);
    final filteredOut = results.isEmpty && rawLive.isNotEmpty;
    final gone = _rawResults.isNotEmpty && rawLive.isEmpty;
    final pickItems = _filters.browseItems;
    final selecting = _selection.selecting && selected != null;
    final resultIds = <String>[for (final item in results) item.id];
    return PopScope(
      // 编辑态先拦一次返回：只退出选择，不离开页面。
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        setState(() => _selection.clear());
      },
      child: PageBackdrop(
        setting: repo.backgroundSetting,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: selecting
              ? SelectionAppBar(
                  count: _selection.count,
                  allSelected:
                      results.isNotEmpty && _selection.count == results.length,
                  onClose: _exitSelection,
                  onSelectAll: () =>
                      setState(() => _selection.selectAll(resultIds)),
                  onInvert: () => setState(() => _selection.invert(resultIds)),
                  onSelected: (value) {
                    handleAiSelectionAction(
                      context,
                      value,
                      selection: _selection.ids,
                      grid: _gridKey.currentState,
                      suggestedAlbumPrefix: s.aiSimilarPhotos,
                      onCleared: _exitSelection,
                    );
                  },
                  entries: aiSelectionActions(repo, _selection.ids, s),
                )
              : AppBar(
                  backgroundColor: Colors.transparent,
                  title: Text(s.aiFindSimilarTitle),
                  actions: [
                    if (selected != null)
                      IconButton(
                        icon: Icon(
                          Icons.refresh_rounded,
                          semanticLabel: s.aiReselect,
                        ),
                        onPressed: _busy ? null : _reset,
                      ),
                    // 只对「找完之后」的结果开放：选图网格不在这里进编辑。
                    if (selected != null && !_busy && results.isNotEmpty)
                      IconButton(
                        icon: Icon(Icons.edit_outlined, semanticLabel: s.edit),
                        onPressed: () => _enterSelection(repo),
                      ),
                  ],
                ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 选图与结果两种视图都保留胶囊栏
              AiFilterBar(controller: _filters),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  selected == null
                      ? s.aiSimilarPickPrompt
                      : s.aiSimilarToFile(selected.fileName),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: LinearProgressIndicator(minHeight: 3),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    _error!,
                    style: TextStyle(fontSize: 12, color: scheme.error),
                  ),
                ),
              Expanded(
                child: selected == null
                    ? (pickItems.isEmpty
                          ? EmptyView(
                              icon: Icons.photo_library_outlined,
                              title: libraryEmpty
                                  ? s.aiLibraryEmptyTitle
                                  : s.aiNoMatchingContent,
                              message: libraryEmpty
                                  ? s.aiSimilarImportFirstMessage
                                  : s.aiTryOtherFilters,
                            )
                          : AiBrowseGrid(
                              items: pickItems,
                              groupByDay: !_filters.flatView,
                              ascending: _filters.ascending,
                              onTap: _busy ? (_) {} : _find,
                            ))
                    : _busy
                    ? Center(
                        child: Text(
                          s.aiSearching,
                          style: const TextStyle(fontSize: 12),
                        ),
                      )
                    : AiResultsView(
                        items: results,
                        scores: _scores,
                        gridKey: _gridKey,
                        selectionMode: selecting,
                        selectedIds: _selection.ids,
                        onSelectionToggle: _toggleSelection,
                        onLongPress: _onLongPress,
                        onBrushSelect: _onBrushSelect,
                        onBrushDeselect: _onBrushDeselect,
                        onSelectGroup: _toggleGroupSelection,
                        emptyTitle: gone
                            ? s.aiResultsGoneTitle
                            : filteredOut
                            ? s.aiNoMatchingContent
                            : s.aiNoSimilarContent,
                        emptyMessage: gone
                            ? s.aiResultsGoneSimilarMessage
                            : filteredOut
                            ? s.aiTryOtherFilters
                            : s.aiNoSimilarContentMessage,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
