// 智能整理：把高度相似的项目平铺成连续的分组列表。
//
// 页面结构：
// * 标题栏下面是三颗等宽筛选——图片和项目束 / 视频的音频 / 视频的画面，
//   互斥切换；每次只用一种向量来源做贪心聚类；
// * 每组至少 2 项（单个项目不展示），组内按当前列数铺成网格，组与组之间
//   一条细分隔线，整页连续滚动；
// * 点缩略图打开查看器，查看范围就是被点的那一组；长按或点编辑图标进入
//   批量选择，动作与其它 AI 结果页一致；
// * 聚类阈值在「整理规则」弹层里调节并持久化；标题栏地球图标可在
//   「未分类 / 全库」之间切换整理范围。
//
// 视频的画面与音频互斥展示：视频一项可能有多帧，同组内按媒体 id 去重，
// 不同组之间允许同一项重复出现（多帧命中不同组时）。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_ai.dart';
import '../l10n/strings_common.dart';
import '../models/media_item.dart';
import '../services/ai/embedding_gemma_service.dart';
import '../services/ai/embedding_index.dart';
import '../services/gallery_repository.dart';
import '../utils/viewer_transition.dart';
import '../widgets/ai/ai_organize_view.dart';
import '../widgets/ai/ai_selection.dart';
import '../widgets/empty_view.dart';
import '../widgets/page_backdrop.dart';
import '../widgets/selection_app_bar.dart';
import 'bundle_view_page.dart';
import 'viewer_page.dart';

/// 三个平分筛选：每个标签对应一种向量来源。
enum _OrganizeTab {
  media(AiVectorKind.image),
  audio(AiVectorKind.audio),
  frames(AiVectorKind.videoFrame);

  const _OrganizeTab(this.kind);

  /// 这一类筛选使用的索引向量。
  final AiVectorKind kind;

  /// 胶囊文案，也是空态里的内容称呼（图片或项目束 / 视频音频 / 视频画面
  /// 由 [noun] 单独给出，避免「视频的画面」在句子里读起来别扭）。
  String label(AppStrings s) => switch (this) {
    _OrganizeTab.media => s.aiOrganizeTabMedia,
    _OrganizeTab.audio => s.aiOrganizeTabAudio,
    _OrganizeTab.frames => s.aiOrganizeTabFrames,
  };

  String noun(AppStrings s) => switch (this) {
    _OrganizeTab.media => s.aiOrganizeNounMedia,
    _OrganizeTab.audio => s.aiOrganizeNounAudio,
    _OrganizeTab.frames => s.aiOrganizeNounFrames,
  };
}

/// 智能整理页。
class AiOrganizePage extends StatefulWidget {
  const AiOrganizePage({super.key});

  @override
  State<AiOrganizePage> createState() => _AiOrganizePageState();
}

class _AiOrganizePageState extends State<AiOrganizePage> {
  List<AiPhotoCluster> _clusters = const <AiPhotoCluster>[];
  bool _loading = true;
  String? _error;

  /// 参与聚类的项数（按当前范围算）；空态与标题副文案都用它。
  int _scopeCount = 0;

  /// 是否按全库聚类（标题栏「全局分类」）。
  bool _globalScope = false;

  /// 当前筛选（三个互斥向量来源之一）。
  _OrganizeTab _tab = _OrganizeTab.media;

  /// 编辑态（批量选择）。
  final AiSelection _selection = AiSelection();

  /// 当前模型是否缺少音频塔：音频筛选为空时给更明确的提示。
  bool _audioUnsupported = false;

  /// 聚类代次：快速切筛选 / 范围时让旧结果作废。
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _loadToken++;
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final token = ++_loadToken;
    setState(() {
      _loading = true;
      _error = null;
      // 重新整理后旧的选中集合没有意义（删除后 id 可能已不存在）。
      _selection.clear();
    });
    try {
      final repo = context.read<GalleryRepository>();
      final service = context.read<EmbeddingGemmaService>();
      // 默认范围：只整理「未分类」，避免同一批内容被反复建议。切到
      // 全局分类后改用全库（含已归入相册的内容），由用户主动选择。
      final source = _globalScope ? repo.items : repo.unfiledItems;
      final scope = <String>{for (final item in source) item.id};
      final clusters = await service.buildClusters(
        itemIds: scope,
        threshold: repo.smartOrganizeThreshold,
        // 「两个或以上」：单个项目不展示。
        minSize: 2,
        kind: _tab.kind,
      );
      if (!mounted || token != _loadToken) return;
      setState(() {
        _clusters = clusters;
        _scopeCount = scope.length;
        _audioUnsupported =
            _tab == _OrganizeTab.audio &&
            service.activeModel?.supportsAudio == false;
      });
    } catch (error) {
      if (!mounted || token != _loadToken) return;
      setState(() => _error = AppStrings.current.aiOrganizeFailed(error));
    } finally {
      if (mounted && token == _loadToken) {
        setState(() => _loading = false);
      }
    }
  }

  /// 切换整理范围：未分类 ↔ 全局（全库，含已归入相册的内容）。
  Future<void> _toggleGlobalScope() async {
    if (_loading) return;
    setState(() => _globalScope = !_globalScope);
    await _load();
  }

  /// 切换三筛之一：只重新聚类，不清空「未分类 / 全局」范围。
  void _selectTab(_OrganizeTab tab) {
    if (_tab == tab) return;
    setState(() => _tab = tab);
    unawaited(_load());
  }

  /// 整理规则弹层；阈值变了才重新聚类。
  Future<void> _openRules() async {
    final repo = context.read<GalleryRepository>();
    final before = repo.smartOrganizeThreshold;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _OrganizeRulesSheet(),
    );
    if (!mounted || _loading) return;
    if ((repo.smartOrganizeThreshold - before).abs() < 0.001) return;
    unawaited(_load());
  }

  /// 浏览态点缩略图：查看器的翻页范围就是这一组。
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

  /// 进入显式编辑态；列数过高时先降到可编辑上限。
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

  /// 刷选只加不减；跨组重复的媒体按 id 判断，已选中就不再重复回调。
  void _onBrushSelect(MediaItem item) {
    final repo = context.read<GalleryRepository>();
    if (!_selection.canEdit(repo) || _selection.contains(item.id)) return;
    setState(() => _selection.brushSelect(repo, item));
  }

  /// 起点已选中时，滑动经过的项被取消选择；重复项同样按 id 判断。
  void _onBrushDeselect(MediaItem item) {
    final repo = context.read<GalleryRepository>();
    if (!_selection.canEdit(repo) || !_selection.contains(item.id)) return;
    setState(() => _selection.brushDeselect(repo, item));
  }

  /// 执行选择态菜单里的一项批量动作。
  void _handleSelectionAction(String value) {
    handleAiSelectionAction(
      context,
      value,
      selection: _selection.ids,
      // 分组页没有单一网格句柄：删除后直接重新聚类，滚动位置重新开始。
      grid: null,
      suggestedAlbumPrefix: AppStrings.of(context).aiSimilarPhotos,
      onCleared: () {
        if (mounted) setState(() => _selection.clear());
      },
      onMutated: () {
        if (mounted) unawaited(_load());
      },
    );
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

  String _scopeLabel(AppStrings s) =>
      _globalScope ? s.aiScopeWholeLibrary : s.uncategorized;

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
    final threshold = repo.smartOrganizeThreshold.toStringAsFixed(2);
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
                  onSelected: _handleSelectionAction,
                  entries: aiSelectionActions(repo, _selection.ids, s),
                )
              : AppBar(
                  backgroundColor: Colors.transparent,
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(s.aiSmartOrganizeTitle),
                      Text(
                        _loading
                            ? s.aiOrganizing
                            : s.aiOrganizeSummary(
                                _scopeLabel(s),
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
                    IconButton(
                      // 切换全库范围；激活时用主色高亮，再点一次切回「未分类」
                      onPressed: _loading ? null : _toggleGlobalScope,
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
              // 三颗等宽筛选固定在标题栏下面，不随内容滚动。
              _OrganizeTabBar(
                selected: _tab,
                enabled: !selecting,
                onChanged: _selectTab,
              ),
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
                    ? _buildEmpty(s)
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
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty(AppStrings s) {
    if (_audioUnsupported) {
      return EmptyView(
        icon: Icons.headphones_outlined,
        title: s.aiModelNoAudioTitle,
        message: s.aiModelNoAudioMessage,
      );
    }
    if (_scopeCount == 0) {
      return EmptyView(
        icon: Icons.auto_awesome_outlined,
        title: _globalScope
            ? s.aiGlobalScopeEmptyTitle
            : s.aiUncategorizedEmptyTitle,
        message: _globalScope
            ? s.aiGlobalScopeEmptyMessage
            : s.aiUncategorizedEmptyMessage,
      );
    }
    return EmptyView(
      icon: Icons.auto_awesome_outlined,
      title: s.aiNoSimilarEnough(_globalScope, _tab.noun(s)),
      message: s.aiNoSimilarEnoughMessage,
    );
  }
}

/// 标题栏下面的三颗等宽筛选胶囊。
///
/// 用自绘胶囊而不是 SegmentedButton：三颗要严格平分整行，长标签在窄屏
/// 上还要能整体等比缩小，和图片页筛选栏的视觉也保持一致。
class _OrganizeTabBar extends StatelessWidget {
  const _OrganizeTabBar({
    required this.selected,
    required this.onChanged,
    this.enabled = true,
  });

  final _OrganizeTab selected;
  final ValueChanged<_OrganizeTab> onChanged;

  /// 编辑态下筛选不响应点击，避免选择到一半换了整理口径。
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
      child: Row(
        spacing: 6,
        children: [
          for (final tab in _OrganizeTab.values)
            Expanded(
              child: GestureDetector(
                onTap: enabled ? () => onChanged(tab) : null,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 160),
                  opacity: enabled ? 1 : 0.55,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: tab == selected
                          ? scheme.primary.withValues(alpha: 0.16)
                          : scheme.surfaceContainerHighest.withValues(
                              alpha: 0.55,
                            ),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: tab == selected
                            ? scheme.primary.withValues(alpha: 0.55)
                            : Colors.transparent,
                      ),
                    ),
                    child: Center(
                      heightFactor: 1,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          tab.label(s),
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.1,
                            fontWeight: tab == selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: tab == selected
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 整理规则：目前只有一个聚类阈值；改动即时写入仓库，下次进入沿用。
class _OrganizeRulesSheet extends StatefulWidget {
  const _OrganizeRulesSheet();

  @override
  State<_OrganizeRulesSheet> createState() => _OrganizeRulesSheetState();
}

class _OrganizeRulesSheetState extends State<_OrganizeRulesSheet> {
  late double _threshold;

  @override
  void initState() {
    super.initState();
    _threshold = context.read<GalleryRepository>().smartOrganizeThreshold;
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
                    s.aiOrganizeRulesTitle,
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
              s.aiOrganizeRulesIntro,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Text(
                    s.aiClusterThreshold,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  _threshold.toStringAsFixed(2),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: scheme.primary,
                  ),
                ),
              ],
            ),
            Slider(
              value: _threshold,
              min: GalleryRepository.minSmartOrganizeThreshold,
              max: GalleryRepository.maxSmartOrganizeThreshold,
              // 0.60~0.95，步进 0.01。
              divisions: 35,
              label: _threshold.toStringAsFixed(2),
              onChanged: (value) => setState(() => _threshold = value),
              onChangeEnd: repo.setSmartOrganizeThreshold,
            ),
            Text(
              s.aiClusterThresholdHint,
              style: TextStyle(
                fontSize: 11,
                height: 1.35,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
