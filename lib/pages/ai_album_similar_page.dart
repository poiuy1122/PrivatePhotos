// 相册相似：一级页列出有内容的相册（封面 + 相似图片预览），点进去用
// 智能整理的连续分组网格查看完整结果。
//
// 一级页：
// * 没有项目的相册不展示；每行左侧是相册封面，右侧是一条竖分割线 +
//   最多 4 张相似图片预览；预览按行渐进加载，滚动到哪行才查哪行。
// * 没有相似结果时右侧显示「暂无相似」，相册仍然保留，提示已经检索过。
//
// 二级页：
// * 复用智能整理的连续分组网格（AiOrganizeView）：组间分隔线、点图看
//   大图、长按 / 编辑进入刷选；批量选择后可直接加入当前相册。
// * 「未分类 / 全局」范围切换收进标题栏图标，相似规则与重新检索保留。
//
// 检索走混合方法：相册中心向量先在目标范围内预筛候选，再按相册内每一项的
// 最大相似度重排；候选再按相似度聚类成分组。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_ai.dart';
import '../l10n/strings_common.dart';
import '../models/media_item.dart';
import '../services/ai/ai_provider.dart';
import '../services/ai/embedding_gemma_service.dart';
import '../services/gallery_repository.dart';
import '../utils/viewer_transition.dart';
import '../widgets/ai/ai_organize_view.dart';
import '../widgets/ai/ai_selection.dart';
import '../widgets/empty_view.dart';
import '../widgets/glass_surface.dart';
import '../widgets/media_thumbnail.dart';
import '../widgets/page_backdrop.dart';
import '../widgets/selection_app_bar.dart';
import '../widgets/snack.dart';
import 'bundle_view_page.dart';
import 'viewer_page.dart';

/// 相册相似：一级页列出所有有内容的相册，点进去看相似分组。
class AiAlbumSimilarPage extends StatefulWidget {
  const AiAlbumSimilarPage({super.key});

  @override
  State<AiAlbumSimilarPage> createState() => _AiAlbumSimilarPageState();
}

class _AiAlbumSimilarPageState extends State<AiAlbumSimilarPage> {
  /// 每次从二级页返回后 +1：相册成员可能刚变过，各行据此重拉预览。
  int _previewRevision = 0;

  Future<void> _openAlbum(Album album) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _AlbumSimilarResultsPage(album: album),
      ),
    );
    if (!mounted) return;
    setState(() => _previewRevision++);
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<GalleryRepository>();
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    final service = maybeReadAi(context);
    final allAlbums = repo.albums;
    // 只保留真正有项目的相册：空相册没有可用的查询向量，点进去也只会
    // 看到空态，直接从一级页去掉。
    final albums = <Album>[
      for (final album in allAlbums)
        if (repo.itemsOfAlbum(album.id).isNotEmpty) album,
    ];
    return PageBackdrop(
      setting: repo.backgroundSetting,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: Text(s.aiAlbumSimilarTitle),
        ),
        body: albums.isEmpty
            ? EmptyView(
                icon: Icons.photo_album_outlined,
                title: allAlbums.isEmpty
                    ? s.aiNoAlbumsYet
                    : s.aiAlbumHasNoContent,
                message: allAlbums.isEmpty
                    ? s.aiAlbumSimilarNoAlbumsMessage
                    : s.aiAlbumSimilarEmptyAlbumMessage,
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
                    child: Text(
                      s.aiAlbumSimilarIntro,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                      itemCount: albums.length,
                      // 同一相册在增删改后保持 State：预览不会每次都重新查。
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final album = albums[index];
                        return _AlbumSimilarRow(
                          key: ValueKey<String>(album.id),
                          album: album,
                          repo: repo,
                          service: service,
                          revision: _previewRevision,
                          onOpen: () => _openAlbum(album),
                        );
                      },
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// 一级页的一行：标题 + 相册封面 │ 最多 4 张相似图片预览。
///
/// 预览在 initState 里单独检索：列表懒构建，滚动到哪一行才查哪一行，
/// 不阻塞其它相册；从二级页返回时由 [revision] 驱动重拉。
class _AlbumSimilarRow extends StatefulWidget {
  const _AlbumSimilarRow({
    super.key,
    required this.album,
    required this.repo,
    required this.service,
    required this.revision,
    required this.onOpen,
  });

  final Album album;
  final GalleryRepository repo;
  final EmbeddingGemmaService? service;

  /// 外部刷新标记；变化时重拉预览。
  final int revision;

  /// 点整行进入二级页。
  final VoidCallback onOpen;

  @override
  State<_AlbumSimilarRow> createState() => _AlbumSimilarRowState();
}

class _AlbumSimilarRowState extends State<_AlbumSimilarRow> {
  /// 相似图片预览；null 表示正在加载，空列表表示没有找到。
  List<MediaItem>? _previews;

  /// 预览请求代次：刷新时旧请求回来直接丢弃。
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _loadPreviews();
  }

  @override
  void didUpdateWidget(covariant _AlbumSimilarRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 二级页回来（revision 变化）或相册数量变化时重拉预览。
    if (oldWidget.revision != widget.revision ||
        oldWidget.album.count != widget.album.count) {
      _loadPreviews();
    }
  }

  Future<void> _loadPreviews() async {
    final token = ++_loadToken;
    final service = widget.service;
    final albumItems = widget.repo.itemsOfAlbum(widget.album.id);
    if (service == null || !service.isReady || albumItems.isEmpty) {
      if (mounted) setState(() => _previews = const <MediaItem>[]);
      return;
    }
    final queryIds = <String>{for (final item in albumItems) item.id};
    // 一级页预览与二级页默认范围保持一致：只从「未分类」里找。
    final scope = <String>{
      for (final item in widget.repo.unfiledItems) item.id,
    };
    try {
      final hits = await service.findSimilarToItemsHits(
        queryIds,
        scopeItemIds: scope,
        excludeItemIds: queryIds,
        queryLimit: widget.repo.albumSimilarQueryLimit,
      );
      if (!mounted || token != _loadToken) return;
      final previews = <MediaItem>[];
      final seen = <String>{};
      final byId = widget.repo.itemLookup();
      for (final hit in hits) {
        if (previews.length >= 4) break;
        if (!seen.add(hit.itemId)) continue;
        final item = byId[hit.itemId];
        if (item != null) previews.add(item);
      }
      setState(() => _previews = previews);
    } catch (_) {
      // 单行预览失败不影响一级页：右侧显示「暂无相似」即可。
      if (mounted && token == _loadToken) {
        setState(() => _previews = const <MediaItem>[]);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    final cover = widget.repo.albumCardPhotos(widget.album, limit: 1);
    final count = widget.repo.itemsOfAlbum(widget.album.id).length;
    return GlassSurface(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: widget.onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    s.aiAlbumNameWithCount(widget.album.name, count),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, constraints) {
                // 整行固定 5 格：封面 1 格 + 相似预览 4 格。按可用宽度
                // 等比缩小，360 宽屏也能保持「一行」不换行。
                const gap = 6.0;
                const dividerWidth = 21.0;
                const maxCell = 62.0;
                final cell = math.min(
                  maxCell,
                  (constraints.maxWidth - dividerWidth - gap * 3) / 5,
                );
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: cell,
                      height: cell,
                      child: cover.isEmpty
                          ? _AlbumCoverPlaceholder(scheme: scheme)
                          : MediaThumbnail(
                              item: cover.first,
                              radius: 10,
                              showBadge: false,
                            ),
                    ),
                    // 封面与相似图片之间的竖分割线。
                    SizedBox(
                      height: cell,
                      child: const VerticalDivider(
                        width: dividerWidth,
                        thickness: 1,
                        indent: 4,
                        endIndent: 4,
                      ),
                    ),
                    Expanded(
                      child: _buildPreviews(context, s, scheme, cell, gap),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  /// 竖线右侧：加载中显示占位格，有结果逐张画，找不到给一句提示。
  Widget _buildPreviews(
    BuildContext context,
    AppStrings s,
    ColorScheme scheme,
    double cell,
    double gap,
  ) {
    final previews = _previews;
    if (previews == null) {
      return Row(
        children: [
          for (var i = 0; i < 4; i++) ...[
            if (i > 0) SizedBox(width: gap),
            Container(
              width: cell,
              height: cell,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ],
        ],
      );
    }
    if (previews.isEmpty) {
      return SizedBox(
        height: cell,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            s.aiNoSimilarYet,
            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
          ),
        ),
      );
    }
    return Row(
      children: [
        for (var i = 0; i < previews.length; i++) ...[
          if (i > 0) SizedBox(width: gap),
          SizedBox(
            width: cell,
            height: cell,
            child: MediaThumbnail(
              item: previews[i],
              radius: 10,
              showBadge: false,
            ),
          ),
        ],
      ],
    );
  }
}

/// 无封面时的占位块；有项目的相册理论上不会走到这里。
class _AlbumCoverPlaceholder extends StatelessWidget {
  const _AlbumCoverPlaceholder({required this.scheme});

  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(Icons.photo_album_outlined, color: scheme.primary),
    );
  }
}

/// 某个相册的相似检索结果：智能整理的连续分组网格。
class _AlbumSimilarResultsPage extends StatefulWidget {
  const _AlbumSimilarResultsPage({required this.album});

  final Album album;

  @override
  State<_AlbumSimilarResultsPage> createState() =>
      _AlbumSimilarResultsPageState();
}

class _AlbumSimilarResultsPageState extends State<_AlbumSimilarResultsPage> {
  /// false = 只从「未分类」里找，true = 全库（排除当前相册）。
  bool _globalScope = false;

  bool _loading = true;
  String? _error;
  List<AiPhotoCluster> _clusters = const <AiPhotoCluster>[];

  /// 批量选择：与智能整理使用同一套模型与手势语义。
  final AiSelection _selection = AiSelection();

  /// 检索代次：快速切换范围时让旧结果作废。
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _token++;
    super.dispose();
  }

  Future<void> _load() async {
    final repo = context.read<GalleryRepository>();
    final service = context.read<EmbeddingGemmaService>();
    // initState 里就会发起首次检索，此时拿不到作用域；用当前文案兜底。
    final s = AppStrings.current;
    final token = ++_token;
    setState(() {
      _loading = true;
      _error = null;
      // 重新检索后旧的选中集合没有意义。
      _selection.clear();
    });

    final queryIds = <String>{
      for (final item in repo.itemsOfAlbum(widget.album.id)) item.id,
    };
    if (queryIds.isEmpty) {
      if (!mounted || token != _token) return;
      setState(() {
        _clusters = const <AiPhotoCluster>[];
        _loading = false;
      });
      return;
    }
    if (!service.isReady) {
      if (!mounted || token != _token) return;
      setState(() {
        _error = s.aiModelNotReadyHint;
        _loading = false;
      });
      return;
    }

    try {
      // 未分类：只查这一组；全局：不限定范围，但排除当前相册自身成员。
      final scope = _globalScope
          ? null
          : <String>{for (final item in repo.unfiledItems) item.id};
      final hits = await service.findSimilarToItemsHits(
        queryIds,
        scopeItemIds: scope,
        excludeItemIds: queryIds,
        queryLimit: repo.albumSimilarQueryLimit,
      );
      final candidateIds = <String>{for (final hit in hits) hit.itemId};
      final clusters = candidateIds.isEmpty
          ? const <AiPhotoCluster>[]
          : await service.buildClusters(
              itemIds: candidateIds,
              threshold: repo.albumSimilarThreshold,
              minSize: repo.albumSimilarGroupSize,
            );
      if (!mounted || token != _token) return;
      setState(() {
        _clusters = clusters;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || token != _token) return;
      setState(() {
        _error = s.aiAlbumSimilarSearchFailed(error);
        _loading = false;
      });
    }
  }

  void _setGlobalScope(bool global) {
    if (global == _globalScope || _loading) return;
    setState(() => _globalScope = global);
    _load();
  }

  /// 相似规则弹层；关闭后按新规则重跑。
  Future<void> _openRules() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _AlbumSimilarRulesSheet(),
    );
    if (mounted) _load();
  }

  /// 用仓库里的最新对象解析分组：删除后自动消失，少于 2 项的分组不再展示。
  List<AiPhotoCluster> _liveClusters(GalleryRepository repo) {
    // 还没聚类时不要白建全库索引。
    if (_clusters.isEmpty) return const <AiPhotoCluster>[];
    // 分组可能覆盖几千项，且 build 每次通知都会重走一遍；逐项
    // itemById 是 O(分组项 × 全库项)，先建一次表降到 O(全库 + 分组项)。
    final byId = repo.itemLookup();
    final result = <AiPhotoCluster>[];
    for (final cluster in _clusters) {
      final items = <MediaItem>[];
      final scores = <String, double>{};
      final seen = <String>{};
      for (final item in cluster.items) {
        if (!seen.add(item.id)) continue;
        final live = byId[item.id];
        if (live == null) continue;
        items.add(live);
        final score = cluster.scores[item.id];
        if (score != null) scores[live.id] = score;
      }
      if (items.length < 2) continue;
      result.add(AiPhotoCluster(items, scores: scores));
    }
    return result;
  }

  /// 浏览态点缩略图：查看器的翻页范围就是这一组（与智能整理一致）。
  void _openGroupItem(AiPhotoCluster group, int index, String heroTag) {
    // 项目束进入自己的图片网格页，页内点按再打开查看器
    if (openBundleViewIfNeeded(context, group.items[index])) return;
    Navigator.of(context).push(
      mediaViewerRoute<void>(
        (_) => MediaViewerPage(
          ids: <String>[for (final item in group.items) item.id],
          initialIndex: index,
          scores: group.scores.isEmpty ? null : group.scores,
          // 同一媒体可能出现在多个组：把被点格子的唯一 tag 交给查看器，
          // 返回时才能缩回原格。
          heroTag: heroTag,
          heroItemId: group.items[index].id,
        ),
      ),
    );
  }

  void _enterSelection(GalleryRepository repo) {
    setState(() => _selection.enter(repo));
  }

  void _clearSelection() {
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

  /// 把选中项追加到当前相册（只增不减），随后重跑检索：
  /// 新加入的项成为查询向量的一部分，下一轮会被排除出候选。
  Future<void> _addSelected() async {
    final ids = _selection.ids.toList(growable: false);
    if (ids.isEmpty) return;
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    final added = await repo.addToAlbum(widget.album.id, ids);
    if (!mounted) return;
    _selection.clear();
    showGallerySnack(
      context,
      added > 0
          ? s.aiAddedToAlbum(added, widget.album.name)
          : s.aiAlreadyInAlbum(widget.album.name),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<GalleryRepository>();
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    final clusters = _liveClusters(repo);
    final visibleIds = <String>{
      for (final cluster in clusters)
        for (final item in cluster.items) item.id,
    };
    final selecting = _selection.selecting;
    final threshold = repo.albumSimilarThreshold.toStringAsFixed(2);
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
                      visibleIds.isNotEmpty &&
                      _selection.count == visibleIds.length,
                  onClose: _clearSelection,
                  onSelectAll: () =>
                      setState(() => _selection.selectAll(visibleIds)),
                  onInvert: () => setState(() => _selection.invert(visibleIds)),
                  onSelected: (_) {},
                  // 唯一动作在底部操作条里，不再放「⋮」菜单
                  entries: const <SelectionAction>[],
                )
              : AppBar(
                  backgroundColor: Colors.transparent,
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(s.aiAlbumSimilarTitle),
                      Text(
                        _loading
                            ? s.aiAlbumSearching(widget.album.name)
                            : s.aiAlbumResultSummary(
                                widget.album.name,
                                _globalScope
                                    ? s.aiScopeGlobal
                                    : s.uncategorized,
                                clusters.length,
                                threshold,
                              ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    // 未分类 / 全局切换：与智能整理同一枚地球图标。
                    IconButton(
                      onPressed: _loading
                          ? null
                          : () => _setGlobalScope(!_globalScope),
                      isSelected: _globalScope,
                      icon: Icon(
                        Icons.public_rounded,
                        semanticLabel: _globalScope
                            ? s.aiSwitchBackToUncategorized
                            : s.aiGlobalScope,
                        color: _globalScope ? scheme.primary : null,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.tune_rounded),
                      onPressed: _loading ? null : _openRules,
                    ),
                    IconButton(
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: _loading ? null : _load,
                    ),
                    IconButton(
                      icon: Icon(Icons.edit_outlined, semanticLabel: s.edit),
                      onPressed: _loading || clusters.isEmpty
                          ? null
                          : () => _enterSelection(repo),
                    ),
                  ],
                ),
          body: Column(
            children: [
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12, color: scheme.error),
                          ),
                        ),
                      )
                    : clusters.isEmpty
                    ? EmptyView(
                        icon: Icons.auto_awesome_outlined,
                        title: repo.itemsOfAlbum(widget.album.id).isEmpty
                            ? s.aiAlbumHasNoContent
                            : s.aiNoSimilarGroups,
                        message: repo.itemsOfAlbum(widget.album.id).isEmpty
                            ? s.aiAlbumEmptySearchMessage
                            : s.aiAlbumSimilarEmptyHint,
                      )
                    : AiOrganizeView(
                        groups: clusters,
                        selectionMode: selecting,
                        selectedIds: _selection.ids,
                        onTapItem: _openGroupItem,
                        onSelectionToggle: _toggleSelection,
                        onLongPress: _onLongPress,
                        onBrushSelect: _onBrushSelect,
                        onBrushDeselect: _onBrushDeselect,
                      ),
              ),
              if (selecting)
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            s.aiWillAddToAlbum(widget.album.name),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        FilledButton.icon(
                          onPressed: _selection.count == 0
                              ? null
                              : _addSelected,
                          icon: const Icon(
                            Icons.playlist_add_rounded,
                            size: 18,
                          ),
                          label: Text(s.aiAddToAlbum),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 相似规则：阈值、每组最少张数、查询上限；改动即时写入仓库。
class _AlbumSimilarRulesSheet extends StatefulWidget {
  const _AlbumSimilarRulesSheet();

  @override
  State<_AlbumSimilarRulesSheet> createState() =>
      _AlbumSimilarRulesSheetState();
}

class _AlbumSimilarRulesSheetState extends State<_AlbumSimilarRulesSheet> {
  late double _threshold;
  late int _groupSize;
  late int _queryLimit;

  @override
  void initState() {
    super.initState();
    final repo = context.read<GalleryRepository>();
    _threshold = repo.albumSimilarThreshold;
    _groupSize = repo.albumSimilarGroupSize;
    _queryLimit = repo.albumSimilarQueryLimit;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    s.aiSimilarRulesTitle,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(s.done),
                ),
              ],
            ),
            Text(
              s.aiSimilarRulesIntro,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            _RuleSlider(
              label: s.aiSimilarityThreshold,
              valueText: _threshold.toStringAsFixed(2),
              hint: s.aiSimilarityThresholdHint,
              value: _threshold,
              min: GalleryRepository.minAlbumSimilarThreshold,
              max: GalleryRepository.maxAlbumSimilarThreshold,
              divisions: 35,
              onChanged: (value) => setState(() => _threshold = value),
              onChangeEnd: (value) => repo.setAlbumSimilarThreshold(value),
            ),
            _RuleSlider(
              label: s.aiMinGroupSize,
              valueText: s.aiGroupSizeValue(_groupSize),
              hint: s.aiMinGroupSizeHint,
              value: _groupSize.toDouble(),
              min: GalleryRepository.minAlbumSimilarGroupSize.toDouble(),
              max: GalleryRepository.maxAlbumSimilarGroupSize.toDouble(),
              divisions:
                  GalleryRepository.maxAlbumSimilarGroupSize -
                  GalleryRepository.minAlbumSimilarGroupSize,
              onChanged: (value) => setState(() => _groupSize = value.round()),
              onChangeEnd: (value) =>
                  repo.setAlbumSimilarGroupSize(value.round()),
            ),
            _RuleSlider(
              label: s.aiQueryLimitLabel,
              valueText: s.itemCount(_queryLimit),
              hint: s.aiQueryLimitHint,
              value: _queryLimit.toDouble(),
              min: GalleryRepository.minAlbumSimilarQueryLimit.toDouble(),
              max: GalleryRepository.maxAlbumSimilarQueryLimit.toDouble(),
              divisions:
                  (GalleryRepository.maxAlbumSimilarQueryLimit -
                      GalleryRepository.minAlbumSimilarQueryLimit) ~/
                  4,
              onChanged: (value) => setState(() => _queryLimit = value.round()),
              onChangeEnd: (value) =>
                  repo.setAlbumSimilarQueryLimit(value.round()),
            ),
          ],
        ),
      ),
    );
  }
}

class _RuleSlider extends StatelessWidget {
  const _RuleSlider({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    required this.onChangeEnd,
    this.hint,
  });

  final String label;
  final String valueText;
  final String? hint;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              valueText,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: scheme.primary,
              ),
            ),
          ],
        ),
        Slider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          label: valueText,
          onChanged: onChanged,
          onChangeEnd: onChangeEnd,
        ),
        if (hint != null)
          Text(
            hint!,
            style: TextStyle(
              fontSize: 11,
              height: 1.35,
              color: scheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}
