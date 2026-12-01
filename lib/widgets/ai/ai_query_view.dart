// 文本检索页的共用主体：标题栏 + 胶囊栏 + 浏览网格 + 底部搜索栏 + 结果网格。
//
// 进入页面先按图片页的方式浏览全部媒体（相册 / 类型 / 排序 / 平铺都可调），
// 输入关键词后才切到按相似度排序的结果视图。相册与类型胶囊同时限定检索
// 范围；排序与平铺只作用于未搜索的浏览视图，结果始终按相似度排序。
//
// 检索结果（找完之后）支持编辑模式：点标题栏编辑图标或长按缩略图进入，
// 批量动作与智能整理一致；编辑中隐藏底部搜索栏，返回键先退出编辑。
// 未搜索的浏览视图属于全库时间线，不在这里进入编辑。
//
// 页面标题、外壳与检索逻辑都由这里统一提供，以文搜图页只负责传标题和
// 提示文案。
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../utils/viewer_transition.dart';

import '../../l10n/app_strings.dart';
import '../../l10n/strings_ai.dart';
import '../../l10n/strings_common.dart';
import '../../models/media_item.dart';
import '../../pages/bundle_view_page.dart';
import '../../pages/viewer_page.dart';
import '../../services/ai/embedding_gemma_service.dart';
import '../../services/gallery_repository.dart';
import '../empty_view.dart';
import '../media_grid.dart';
import '../selection_app_bar.dart';
import 'ai_browse_grid.dart';
import 'ai_filter_bar.dart';
import 'ai_results_view.dart';
import 'ai_selection.dart';

/// 一个文本查询主体（自带标题栏与背景透明的 Scaffold）。
class AiQueryView extends StatefulWidget {
  const AiQueryView({
    super.key,
    required this.title,
    required this.service,
    required this.hintText,
    required this.emptyTitle,
    required this.emptyMessage,
  });

  /// 页面标题：以文搜图。
  final String title;

  final EmbeddingGemmaService service;
  final String hintText;

  /// 检索结果为空时的文案。
  final String emptyTitle;
  final String emptyMessage;

  @override
  State<AiQueryView> createState() => _AiQueryViewState();
}

class _AiQueryViewState extends State<AiQueryView> {
  final TextEditingController _controller = TextEditingController();

  /// 相册 / 类型 / 排序 / 平铺；与胶囊栏、检索范围共用这一份状态。
  late final AiFilterController _filters;

  /// 结果视图的编辑态（批量选择）。
  final AiSelection _selection = AiSelection();

  /// 网格句柄：删除后恢复滚动锚点。
  final GlobalKey<MediaGridViewState> _gridKey =
      GlobalKey<MediaGridViewState>();

  List<MediaItem> _results = const <MediaItem>[];

  /// 结果媒体 id → 余弦相似度；在缩略图左下角以 0.00~1.00 显示。
  Map<String, double> _scores = const <String, double>{};
  bool _busy = false;

  /// 是否已经有一轮检索结果（用来在浏览视图与结果视图之间切换）。
  bool _searched = false;
  String? _error;

  /// 检索代次：筛选变化会立刻发起新检索，旧请求回来时直接丢弃。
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
    _controller.dispose();
    super.dispose();
  }

  /// 胶囊变化：相册 / 类型改变检索范围，排序 / 平铺只影响浏览视图。
  void _onFiltersChanged() {
    final change = _filters.lastChanged;
    final browseOnly =
        change == AiFilterField.order || change == AiFilterField.flatView;
    if (browseOnly) {
      // 结果始终按相似度排序：有结果（或正在检索）时切到排序/平铺，
      // 就收起结果回到浏览视图，让这次改动看得见。
      if (_searched || _busy) {
        _clearSearch();
      } else {
        setState(() {});
      }
      return;
    }
    // 相册 / 类型会收窄检索范围：结果已经在显示或正在检索时按新范围重搜。
    if ((_searched || _busy) && _controller.text.trim().isNotEmpty) {
      _search();
      return;
    }
    setState(() {});
  }

  Future<void> _search([String? forced]) async {
    final text = (forced ?? _controller.text).trim();
    if (text.isEmpty) {
      _clearSearch();
      return;
    }
    final s = AppStrings.of(context);
    _controller.text = text;
    _controller.selection = TextSelection.collapsed(offset: text.length);
    FocusManager.instance.primaryFocus?.unfocus();
    // 代次先自增再发请求：重搜时上一次的回调回来会发现代次过期。
    final token = ++_searchToken;
    setState(() {
      // 新结果会整体替换旧结果，旧选择不再有意义。
      _selection.clear();
      _busy = true;
      _error = null;
    });
    try {
      final hits = await widget.service.searchByTextHits(
        text,
        scopeItemIds: _filters.searchScopeItemIds,
      );
      if (!mounted || token != _searchToken) return;
      // 命中只带 id 与分数，这里解析成媒体项；两个列表保持同序，
      // 分数继续留在映射里给缩略图左下角使用。
      final repo = context.read<GalleryRepository>();
      final byId = repo.itemLookup();
      final items = <MediaItem>[];
      final scores = <String, double>{};
      for (final hit in hits) {
        final item = byId[hit.itemId];
        if (item == null) continue;
        items.add(item);
        scores[item.id] = hit.score;
      }
      setState(() {
        // 范围已经在索引层过滤；这里再按同一份范围兜一层，
        // 也保证没有 scope（全库）时行为不变。
        _results = _filters.filterScoped(items);
        final visible = <String>{for (final item in _results) item.id};
        _scores = <String, double>{
          for (final entry in scores.entries)
            if (visible.contains(entry.key)) entry.key: entry.value,
        };
        _searched = true;
        _busy = false;
      });
    } catch (error) {
      if (!mounted || token != _searchToken) return;
      setState(() {
        _error = s.aiSearchFailed(error);
        _busy = false;
        _searched = false;
        _results = const <MediaItem>[];
        _scores = const <String, double>{};
      });
    }
  }

  /// 清空关键词与结果，回到浏览视图（排序 / 平铺切换时也走这里）。
  void _clearSearch() {
    // 让所有在途检索作废，避免旧结果随后把浏览视图又盖成结果视图。
    _searchToken++;
    _controller.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _selection.clear();
      _results = const <MediaItem>[];
      _scores = const <String, double>{};
      _searched = false;
      _busy = false;
      _error = null;
    });
  }

  void _openViewer(List<MediaItem> items, MediaItem item, String heroScope) {
    // 项目束进入自己的图片网格页，页内点按再打开查看器
    if (openBundleViewIfNeeded(context, item)) return;
    final index = items.indexOf(item);
    Navigator.of(context).push(
      mediaViewerRoute<void>(
        (_) => MediaViewerPage(
          ids: <String>[for (final each in items) each.id],
          initialIndex: index < 0 ? 0 : index,
          // 有分数时（检索结果）查看器左下角也显示同一条相似度；
          // 浏览视图没有分数，传空映射即可。
          scores: _scores,
          heroScope: heroScope,
        ),
      ),
    );
  }

  /// 未搜索时的浏览视图：直接复用图片页的网格与筛选。
  Widget _buildBrowse(GalleryRepository repo, AppStrings s) {
    final items = _filters.browseItems;
    if (items.isEmpty) {
      // 计数即可，不必为两个空态文案过滤一遍全库。
      final libraryEmpty = repo.itemCount == 0;
      return EmptyView(
        icon: Icons.photo_library_outlined,
        title: libraryEmpty ? s.aiLibraryEmptyTitle : s.aiNoMatchingContent,
        message: libraryEmpty
            ? s.aiTextSearchBrowseEmptyMessage
            : s.aiTryOtherFilters,
      );
    }
    return AiBrowseGrid(
      items: items,
      // 浏览视图跟随胶囊的「时间 / 平铺」与排序方向
      groupByDay: !_filters.flatView,
      ascending: _filters.ascending,
      onTapWithHero: (item, heroScope) => _openViewer(items, item, heroScope),
    );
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
    // 结果按仓库里的最新对象解析：收藏 / 归入相册 / 删除后立即反映到
    // 网格，不会因为 _results 持有旧对象而显示过期角标或已删除的项。
    // 先建一次 id 表：每次 build 逐项扫全库是 O(结果 × 全库)。
    final byId = _results.isEmpty
        ? const <String, MediaItem>{}
        : repo.itemLookup();
    final results = <MediaItem>[for (final item in _results) ?byId[item.id]];
    final gone = _results.isNotEmpty && results.isEmpty;
    final selecting = _selection.selecting && _searched;
    final resultIds = <String>[for (final item in results) item.id];
    return PopScope(
      // 编辑态先拦一次返回：只退出选择，不离开页面。
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        setState(() => _selection.clear());
      },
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
                    suggestedAlbumPrefix: s.aiSearchResultsAlbum,
                    onCleared: _exitSelection,
                  );
                },
                entries: aiSelectionActions(repo, _selection.ids, s),
              )
            : AppBar(
                backgroundColor: Colors.transparent,
                title: Text(widget.title),
                actions: [
                  // 只对「找完之后」的结果开放：浏览视图属于全库时间线。
                  if (_searched && !_busy && results.isNotEmpty)
                    IconButton(
                      icon: Icon(Icons.edit_outlined, semanticLabel: s.edit),
                      onPressed: () => _enterSelection(repo),
                    ),
                ],
              ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 顶部胶囊栏在所有视图里都保留：搜索前用于选范围，搜索后用于换范围
            AiFilterBar(controller: _filters),
            if (_busy)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 2, 16, 4),
                child: LinearProgressIndicator(minHeight: 3),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                child: Text(
                  _error!,
                  style: TextStyle(fontSize: 12, color: scheme.error),
                ),
              ),
            Expanded(
              // 结果模式固定不分组；浏览模式才跟日期分组与排序方向
              child: _searched
                  ? AiResultsView(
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
                          : widget.emptyTitle,
                      emptyMessage: gone
                          ? s.aiResultsGoneTextSearchMessage
                          : widget.emptyMessage,
                    )
                  : _buildBrowse(repo, s),
            ),
            // 编辑态收起搜索栏：把底部空间让给网格，也避免编辑中发起新搜索。
            if (!selecting) _buildSearchBar(context),
          ],
        ),
      ),
    );
  }

  /// 底部常驻搜索栏：输入 + 发送，清空后自动回到浏览视图。
  Widget _buildSearchBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        // 半透明底色把输入区与缩略图分开，同时保留背景图的氛围
        color: scheme.surface.withValues(alpha: 0.82),
        border: Border(
          top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.35)),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  hintText: widget.hintText,
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: ListenableBuilder(
                    listenable: _controller,
                    builder: (context, _) => _controller.text.isEmpty
                        ? const SizedBox.shrink()
                        : IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: _clearSearch,
                          ),
                  ),
                  filled: true,
                  fillColor: scheme.surfaceContainerHighest.withValues(
                    alpha: 0.55,
                  ),
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: _busy ? null : () => _search(),
              icon: const Icon(Icons.arrow_upward_rounded, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}
