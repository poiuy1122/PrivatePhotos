// 「搜索」页：相册页顶部搜索入口打开的独立检索页。
//
// 关系：由 albums_page.dart 通过 [gallerySearchRoute] push；复用图片页的
// 两行胶囊栏、媒体网格、批量选择与查看器。输入即搜：文件名匹配在本地
// 即时完成；搜索框里的 AI 图标默认关闭，开启后按 300ms 防抖调用
// EmbeddingGemma 语义检索，命中结果与文件名匹配合并展示。
//
// 转场：整页从顶部向下揭开，相册页的搜索入口与顶部输入框用 Hero 做
// 共享元素（上移 + 缩小）；退出时完全镜像。转场期间搜索框的 autofocus
// 会推迟到动画结束，避免键盘提前顶起打断动画。
//
// 玻璃主题的页面底色是透明的，揭开时下层相册页会从搜索页背后透出来。
// 因此转场期间在页面下垫一层同款极光幕布：极光是固定构图，与 Navigator
// 下面那一层逐像素一致，幕布拉开与落位之间无缝；动画结束即撤掉。
//
// 取舍：
// 1. 结果按图片页的浏览顺序（日期 / 手动位次）展示，而不是按相似度排序。
//    这样「倒序 / 正序」与「时间 / 平铺」胶囊的语义和图片页完全一致；
//    语义相似度只作为缩略图左下角的提示，不改变列表顺序。
// 2. 两行胶囊完整复用 MediaFilterBar：相册行限定检索范围，类型 / 排序 /
//    平铺行作用于结果，和图片页的行为一致。
// 3. AI 开关是页面级临时状态，每次进入都从关闭开始，不写入仓库；相册页
//    顶部的搜索入口始终排在 AI 功能卡之前。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/media_item.dart';
import '../services/ai/ai_provider.dart';
import '../services/ai/embedding_gemma_service.dart';
import '../services/ai/embedding_index.dart';
import '../services/gallery_repository.dart';
import '../theme/glass/glass_tokens.dart';
import '../theme/glass/liquid_backdrop.dart';
import '../utils/formatters.dart';
import '../utils/masonry_layout.dart';
import '../utils/media_order.dart';
import '../utils/pinch_columns.dart';
import '../utils/viewer_transition.dart';
import '../widgets/bulk_actions.dart';
import '../widgets/delete_selection.dart';
import '../widgets/dialogs.dart';
import '../widgets/empty_view.dart';
import '../widgets/filter_bar.dart';
import '../widgets/gallery_search_box.dart';
import '../widgets/media_grid.dart';
import '../widgets/page_backdrop.dart';
import '../widgets/page_chrome.dart';
import '../widgets/scroll_rail.dart';
import '../widgets/selection_app_bar.dart';
import '../widgets/snack.dart';
import 'bundle_view_page.dart';
import 'viewer_page.dart';

/// 相册页搜索入口与搜索页顶部输入框共享的 Hero tag。
const String gallerySearchBoxHeroTag = 'gallery-search-box';

/// 搜索页转场时长：进出完全对称。
const Duration gallerySearchTransitionDuration = Duration(milliseconds: 600);

/// 打开搜索页的转场。
///
/// 整页位置固定，用裁剪从屏幕顶部向下逐渐揭开（退出时反向收回）；
/// 搜索框由 Hero 负责从相册页入口的矩形飞到顶部输入框的矩形。
Route<void> gallerySearchRoute() {
  return PageRouteBuilder<void>(
    transitionDuration: gallerySearchTransitionDuration,
    reverseTransitionDuration: gallerySearchTransitionDuration,
    pageBuilder: (context, animation, secondaryAnimation) =>
        const GallerySearchPage(),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final reveal = CurvedAnimation(
        parent: animation,
        curve: Curves.easeInOutCubic,
      );
      return AnimatedBuilder(
        animation: reveal,
        builder: (context, _) => ClipRect(
          clipper: _SearchRevealClipper(progress: reveal.value),
          // 玻璃主题下透明页面会透出下层相册页；转场期间垫一层同款极光，
          // 让幕布不透明，落位后立刻撤掉（全局极光就在同一位置）。
          child: _SearchCurtain(animation: animation, child: child),
        ),
      );
    },
  );
}

/// 转场期间的极光幕布：给玻璃主题的搜索页垫一层不透明背景。
///
/// 玻璃主题的 Scaffold 透明、极光又垫在 Navigator 下面，揭开过程中搜索页
/// 自己背后没有东西，下层的相册页会透出来，看起来不像一整块幕布。极光是
/// 固定构图，这里再画一份与全局完全相同的极光，就能让幕布不透明，且与
/// 落位后的背景逐像素一致，撤掉时不会被看出来。非玻璃主题的页面底色本来
/// 就不透明，直接返回 [child]。
///
/// 只在转场期间生效：状态进入 completed 就移除幕布，退场（reverse）时
/// 立刻挂回来，避免第一帧撤掉下层遮挡时闪出相册页。
class _SearchCurtain extends StatefulWidget {
  const _SearchCurtain({required this.animation, required this.child});

  /// 路由动画：用状态判断转场是否结束；值本身由外层 AnimatedBuilder 驱动。
  final Animation<double> animation;

  /// 路由页面。
  final Widget child;

  @override
  State<_SearchCurtain> createState() => _SearchCurtainState();
}

class _SearchCurtainState extends State<_SearchCurtain> {
  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_onStatusChanged);
  }

  @override
  void didUpdateWidget(covariant _SearchCurtain oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.animation, widget.animation)) return;
    oldWidget.animation.removeStatusListener(_onStatusChanged);
    widget.animation.addStatusListener(_onStatusChanged);
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatusChanged);
    super.dispose();
  }

  /// 状态一变就重建：退场第一帧就要把幕布挂回来，不能等下一次 value 通知。
  void _onStatusChanged(AnimationStatus status) {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // 玻璃主题之外底色本来就不透明，不需要这层幕布。
    final glass = GlassTokens.maybeOf(context) != null;
    final showCurtain =
        glass && widget.animation.status != AnimationStatus.completed;
    if (!showCurtain) return widget.child;
    return Stack(
      fit: StackFit.expand,
      children: [
        // 与 lib/app.dart 里垫在 Navigator 下的那一层同参数、同尺寸、纯静态，
        // 所以揭开的区域和最终背景完全一致。
        const LiquidBackdrop(),
        widget.child,
      ],
    );
  }
}

/// 从上往下揭开的裁剪：progress 0→1 时可见高度从 0 增长到整页。
class _SearchRevealClipper extends CustomClipper<Rect> {
  const _SearchRevealClipper({required this.progress});

  final double progress;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width, size.height * progress.clamp(0.0, 1.0));

  @override
  bool shouldReclip(covariant _SearchRevealClipper oldClipper) =>
      oldClipper.progress != progress;
}

/// 全库搜索页：文件名（本地）+ AI 语义（可选）检索图片和视频。
class GallerySearchPage extends StatefulWidget {
  const GallerySearchPage({super.key});

  @override
  State<GallerySearchPage> createState() => _GallerySearchPageState();
}

/// 搜索页的全部可变状态：关键词、AI 开关与命中、两行胶囊、选择集。
///
/// 业务数据仍实时从仓库读；这里只保存「这一次搜索」的临时状态。
class _GallerySearchPageState extends State<GallerySearchPage> {
  /// 搜索框文本；真正的关键词在 [_query]（已 trim）。
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  /// 只在第一次进入页面时自动弹出键盘。
  ///
  /// 进选择态会把标题栏换成 SelectionAppBar，退出时搜索框会重新插入；
  /// 若继续带着 autofocus，选完一批内容后键盘会自己弹回来，很打扰。
  bool _autoFocusSearch = true;

  /// 是否把首次聚焦推迟到页面转场结束。
  ///
  /// 搜索页进场有 600ms 的揭开动画，Hero 飞行期间输入框会被换成占位符；
  /// 此时 autofocus 会提前把键盘顶起来、改变页面布局并打断动画。确认是
  /// 带动画的 push 后，改由 [_onRouteAnimationStatus] 在落位后主动聚焦。
  bool _autofocusDeferred = false;

  /// 页面路由的入场动画；用于延迟聚焦，退出时摘掉监听。
  Animation<double>? _routeAnimation;

  /// 网格滚动控制器：网格与右侧滚动条共用，两者才能联动。
  final ScrollController _scrollController = ScrollController();

  /// 网格状态句柄：删除后恢复滚动锚点、滚动条气泡都靠它。
  final GlobalKey<MediaGridViewState> _gridKey =
      GlobalKey<MediaGridViewState>();

  /// AI 语义检索的防抖计时器；文件名匹配不需要等它。
  Timer? _debounce;

  /// 当前生效的关键词（已 trim）；为空时展示图片页式的浏览视图。
  String _query = '';

  /// AI 语义开关：默认关闭；仅当 AI 功能开启且模型就绪时可打开。
  bool _aiEnabled = false;

  /// AI 语义检索是否正在等待 / 进行；用于顶部细进度条与空态文案。
  bool _aiBusy = false;

  /// 语义检索失败时保留文件名结果，并在网格上方给出提示。
  String? _aiError;

  /// 检索代次：改词、改筛选或关掉 AI 时自增，旧请求回来直接丢弃。
  int _aiToken = 0;

  /// 语义命中的相似度：媒体 id → 分数；同时充当「哪些项来自语义检索」
  /// 的集合，文件名命中不需要额外记一份。
  Map<String, double> _aiScores = const <String, double>{};

  /// AI 服务实例与两个派生状态；只在可用性真正变化时重建页面。
  EmbeddingGemmaService? _aiService;
  bool _aiVisible = false;
  bool _aiAvailable = false;

  /// 相册筛选：'all' / 'unfiled' / 'favorites' / 相册 id。
  String _albumFilter = 'all';

  /// 类型筛选：'all' / 'image' / 'video'。
  String _kindFilter = 'all';

  /// 排序方向：false = 倒序（最新在前，默认），true = 正序。
  bool _ascending = false;

  /// 平铺的本地覆盖：null 时跟随仓库，和图片页的临时视角同一套规则。
  bool? _flatViewOverride;

  /// 当前生效的平铺状态：本页改过就用本页的，否则沿用仓库。
  bool _flatViewOf(GalleryRepository repo) =>
      _flatViewOverride ?? repo.flatView;

  /// 已选中的媒体 id；是否处于选择界面由 [_selecting] 合成判断。
  final Set<String> _selection = <String>{};

  /// 是否主动进入了选择模式（此时即使一项没选，也保持选择界面）。
  bool _selectMode = false;

  bool get _selecting => _selectMode || _selection.isNotEmpty;

  /// 双指捏合改列数（选择态上限压到 6，与图片页一致）。
  late final PinchColumnGesture _pinch = PinchColumnGesture(
    current: () => context.read<GalleryRepository>().columns,
    apply: (columns) => context.read<GalleryRepository>().setColumns(columns),
    min: GalleryRepository.minColumns,
    max: GalleryRepository.maxColumns,
    maxOverride: () => _selecting
        ? GalleryRepository.maxEditColumns
        : GalleryRepository.maxColumns,
  );

  /// 图片页「大列数只浏览」的同一阈值：超过 6 列不允许进入选择。
  bool get _selectionDisabled =>
      context.read<GalleryRepository>().columns >
      GalleryRepository.maxEditColumns;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attachRouteFocusListener();
    // maybeReadAi：测试或非 AI 环境下没有 Provider，图标直接隐藏。
    final service = maybeReadAi(context);
    if (identical(service, _aiService)) return;
    _aiService?.removeListener(_onAiChanged);
    _aiService = service;
    _aiService?.addListener(_onAiChanged);
    _aiVisible = _computeAiVisible(service);
    _aiAvailable = _computeAiAvailable(service);
    if (!_aiAvailable) {
      _aiEnabled = false;
      _aiScores = const <String, double>{};
    }
  }

  @override
  void dispose() {
    // 先停掉防抖，再销毁控制器：计时器回调不该再访问已释放的控制器。
    _debounce?.cancel();
    _routeAnimation?.removeStatusListener(_onRouteAnimationStatus);
    _aiService?.removeListener(_onAiChanged);
    _controller.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// 转场还没结束时，把首次聚焦推迟到动画完成。
  ///
  /// 直接挂载的页面（测试 / 首页）动画一开始就是 completed，保持原来的
  /// autofocus 行为不变。
  void _attachRouteFocusListener() {
    if (_routeAnimation != null) return;
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || animation.status == AnimationStatus.completed) {
      return;
    }
    _autofocusDeferred = true;
    _routeAnimation = animation..addStatusListener(_onRouteAnimationStatus);
  }

  /// 转场结束：Hero 已经落位、输入框也重新挂载，这时再请求焦点。
  void _onRouteAnimationStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    if (!mounted || !_autoFocusSearch || _selecting) return;
    // Hero 的占位符在同一帧内换回输入框，等这一帧结束再聚焦。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_autoFocusSearch || _selecting) return;
      _focusNode.requestFocus();
    });
  }

  bool _computeAiVisible(EmbeddingGemmaService? service) =>
      service != null && service.isSupported && service.enabled;

  bool _computeAiAvailable(EmbeddingGemmaService? service) =>
      service != null &&
      service.isSupported &&
      service.enabled &&
      service.isReady;

  /// 索引进度会频繁通知，只有「能否使用 AI」真的变化时才重建页面。
  void _onAiChanged() {
    final visible = _computeAiVisible(_aiService);
    final available = _computeAiAvailable(_aiService);
    if (visible == _aiVisible && available == _aiAvailable) return;
    setState(() {
      _aiVisible = visible;
      _aiAvailable = available;
      if (!available) {
        _aiEnabled = false;
        _aiBusy = false;
        _aiError = null;
        _aiScores = const <String, double>{};
        // 正在跑的请求回来时不该再把结果盖到界面上。
        _aiToken++;
      }
    });
  }

  /// 统一提示入口：本页所有轻提示都从这里出。
  void _notify(String message) => showGallerySnack(context, message);

  // ---------------- 搜索与 AI ----------------

  /// 关键词变化：本地文件名匹配立即生效，AI 语义检索按 300ms 防抖。
  void _onQueryChanged(String value) {
    final text = value.trim();
    final searchAi = text.isNotEmpty && _aiEnabled && _aiAvailable;
    _debounce?.cancel();
    // 旧请求作废：它对应的是上一版关键词 / 筛选条件。
    _aiToken++;
    setState(() {
      _query = text;
      _aiScores = const <String, double>{};
      _aiError = null;
      // 防抖等待期间就显示进度，避免空态先闪一下「没有找到」。
      _aiBusy = searchAi;
    });
    if (searchAi) {
      _debounce = Timer(
        const Duration(milliseconds: 300),
        () => _runAiSearch(text),
      );
    }
    // 换了关键词，结果可能完全换了一批；回顶部比停在旧偏移更符合预期。
    _scrollToTopSoon();
  }

  /// 提交（键盘搜索键）：跳过防抖立即跑一次语义检索，并收起键盘。
  void _submit() {
    FocusManager.instance.primaryFocus?.unfocus();
    _debounce?.cancel();
    if (_query.isNotEmpty && _aiEnabled && _aiAvailable) {
      _aiToken++;
      _runAiSearch(_query);
    }
  }

  /// 清空关键词：回到浏览视图，焦点留在搜索框。
  void _clearQuery() {
    _controller.clear();
    _onQueryChanged('');
    _focusNode.requestFocus();
  }

  /// 开关 AI：默认关闭；模型未就绪时只提示，不改变开关。
  void _toggleAi() {
    final s = AppStrings.of(context);
    final service = _aiService;
    if (service == null || !_aiVisible) return;
    if (!service.isReady) {
      _notify(s.libraryAiNotReady);
      return;
    }
    final next = !_aiEnabled;
    _debounce?.cancel();
    _aiToken++;
    setState(() {
      _aiEnabled = next;
      _aiScores = const <String, double>{};
      _aiBusy = false;
      _aiError = null;
    });
    // 已经有关键词时立刻按新开关重算；开关也把焦点还给输入框。
    if (next && _query.isNotEmpty) {
      _runAiSearch(_query);
      _scrollToTopSoon();
    }
    _focusNode.requestFocus();
  }

  /// 语义检索当前关键词。
  ///
  /// 只保存命中的 id 与分数；结果列表由 [_visibleItems] 按当前范围过滤
  /// 仓库项目后生成，复用了图片页的顺序与分组规则。
  Future<void> _runAiSearch(String text) async {
    final s = AppStrings.of(context);
    final service = _aiService;
    final query = text.trim();
    if (service == null ||
        !service.isSupported ||
        !service.enabled ||
        !service.isReady ||
        query.isEmpty) {
      // 调度后模型可能刚好被关掉 / 切走：把进度条收回去。
      if (mounted) setState(() => _aiBusy = false);
      return;
    }
    final repo = context.read<GalleryRepository>();
    final scope = _scopeItemIds(repo);
    final kinds = _aiKinds;
    final token = ++_aiToken;
    setState(() {
      _aiBusy = true;
      _aiError = null;
    });
    try {
      final hits = await service.searchByTextHits(
        query,
        kinds: kinds,
        scopeItemIds: scope,
      );
      if (!mounted || token != _aiToken) return;
      // 一次建表过滤已删除项：逐条命中各扫一遍全库在大库里会拖慢收尾帧。
      final byId = repo.itemLookup();
      setState(() {
        _aiScores = <String, double>{
          for (final hit in hits)
            if (byId.containsKey(hit.itemId)) hit.itemId: hit.score,
        };
        _aiBusy = false;
      });
    } catch (error) {
      if (!mounted || token != _aiToken) return;
      // 语义检索失败不影响文件名结果；给一句提示即可。
      setState(() {
        _aiBusy = false;
        _aiError = s.libraryAiFailed;
      });
    }
  }

  /// 语义检索的范围：全库时返回 null，让索引层少建一份 id 集合。
  Set<String>? _scopeItemIds(GalleryRepository repo) {
    if (_albumFilter == 'all' && _kindFilter == 'all') return null;
    return <String>{for (final item in _scopedItems(repo)) item.id};
  }

  /// 类型胶囊对应的向量种类；图片筛选也包含项目束封面。
  Set<AiVectorKind>? get _aiKinds => switch (_kindFilter) {
    'image' => const <AiVectorKind>{AiVectorKind.image},
    'video' => const <AiVectorKind>{
      AiVectorKind.videoFrame,
      AiVectorKind.audio,
    },
    _ => null,
  };

  /// 相册 + 类型筛选后的全量媒体（顺序沿用仓库的浏览顺序）。
  List<MediaItem> _scopedItems(GalleryRepository repo) {
    var list = switch (_albumFilter) {
      'all' => repo.items,
      'favorites' => repo.favoriteItems,
      'unfiled' => repo.unfiledItems,
      _ => repo.itemsOfAlbum(_albumFilter),
    };
    if (_kindFilter != 'all') {
      list = list
          .where((item) => item.kind.matchesFilter(_kindFilter))
          .toList(growable: false);
    }
    return list;
  }

  /// 当前可见结果：关键词为空时是图片页式浏览列表；否则是文件名与语义
  /// 命中的并集，再按图片页的排序 / 正序规则排好。
  List<MediaItem> _visibleItems(GalleryRepository repo) {
    final scoped = _scopedItems(repo);
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) {
      return mediaInBrowseOrder(scoped, ascending: _ascending);
    }
    final matchIds = <String>{
      for (final item in scoped)
        if (item.fileName.toLowerCase().contains(query)) item.id,
    };
    if (_aiEnabled && _aiAvailable) {
      // 语义命中的 id 直接并进来；范围过滤交给下面这一次扫描。
      matchIds.addAll(_aiScores.keys);
    }
    if (matchIds.isEmpty) return const <MediaItem>[];
    // 从 scoped 现扫一遍而不是拼接两份列表：结果顺序始终和图片页一致，
    // 已删除 / 已移出筛选范围的项目也自然被剔除。
    return mediaInBrowseOrder(<MediaItem>[
      for (final item in scoped)
        if (matchIds.contains(item.id)) item,
    ], ascending: _ascending);
  }

  /// 输入变化后把列表回顶部；网格可能还没完成本帧布局，等一帧再跳。
  void _scrollToTopSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(0);
    });
  }

  // ---------------- 筛选栏 ----------------

  /// 相册维度：全部 / 收藏 / 各相册 / 未分类（与图片页文案一致）。
  List<FilterOption> _albumOptions(GalleryRepository repo, AppStrings s) =>
      <FilterOption>[
        FilterOption('all', s.libraryAllFilter(repo.itemCount)),
        FilterOption('favorites', s.libraryFavoritesFilter(repo.favoriteCount)),
        for (final album in repo.albums)
          FilterOption(album.id, '${album.name} ${album.count}'),
        FilterOption('unfiled', s.libraryUnfiledFilter(repo.unfiledCount)),
      ];

  /// 相册 / 类型会收窄检索范围：改完立即按新范围重算（含语义检索）。
  void _onAlbumSelected(String key) {
    if (key == _albumFilter) return;
    _applyScopedFilterChange(() => _albumFilter = key);
  }

  void _onKindSelected(String key) {
    if (key == _kindFilter) return;
    _applyScopedFilterChange(() => _kindFilter = key);
  }

  void _applyScopedFilterChange(VoidCallback update) {
    _debounce?.cancel();
    _aiToken++;
    final rerunAi = _query.isNotEmpty && _aiEnabled && _aiAvailable;
    setState(() {
      update();
      _aiScores = const <String, double>{};
      _aiError = null;
      _aiBusy = rerunAi;
    });
    if (rerunAi) _runAiSearch(_query);
    _scrollToTopSoon();
  }

  /// 两行胶囊：相册页与搜索结果共用这一份构建逻辑。
  Widget _buildFilterBar(GalleryRepository repo) {
    final s = AppStrings.of(context);
    return MediaFilterBar(
      albumOptions: _albumOptions(repo, s),
      albumKey: _albumFilter,
      onAlbumSelected: _onAlbumSelected,
      kindKey: _kindFilter,
      onKindSelected: _onKindSelected,
      showKind: repo.showKindBar,
      showAlbums: repo.showAlbumBar,
      ascending: _ascending,
      onOrderSelected: (value) => setState(() => _ascending = value),
      flatView: _flatViewOf(repo),
      onFlatSelected: (value) => setState(() => _flatViewOverride = value),
    );
  }

  /// 随内容滚动的头部：图片页的胶囊栏原样搬过来。
  Widget _gridHeader(GalleryRepository repo) {
    return Column(children: [const SizedBox(height: 4), _buildFilterBar(repo)]);
  }

  // ---------------- 选择模式（与图片页一致） ----------------

  /// 显式进入选择模式；不预选任何项，避免误操作。
  void _enterSelection(GalleryRepository repo) {
    if (repo.columns > GalleryRepository.maxEditColumns) {
      repo.setColumns(GalleryRepository.maxEditColumns);
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _selectMode = true;
      _autoFocusSearch = false;
    });
  }

  void _clearSelection() {
    if (!_selecting) return;
    setState(() {
      _selection.clear();
      _selectMode = false;
    });
  }

  void _toggleSelection(MediaItem item) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selection.remove(item.id)) _selection.add(item.id);
    });
  }

  void _onLongPress(MediaItem item) {
    if (_selectionDisabled) return;
    // 双指捏合期间不进入编辑态，和图片页一致。
    if (_pinch.active) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _selectMode = true;
      _selection.add(item.id);
      _autoFocusSearch = false;
    });
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _onBrushSelect(MediaItem item) {
    if (_selectionDisabled || _selection.contains(item.id)) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selectMode = true;
      _selection.add(item.id);
      _autoFocusSearch = false;
    });
  }

  void _onBrushDeselect(MediaItem item) {
    if (_selectionDisabled || !_selection.contains(item.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _selection.remove(item.id));
  }

  void _selectAll(List<MediaItem> items) {
    setState(() {
      if (_selection.length == items.length) {
        _selection.clear();
      } else {
        _selection
          ..clear()
          ..addAll(items.map((e) => e.id));
      }
    });
  }

  /// 反选：只作用于当前可见（搜索 + 筛选后）的内容。
  void _invertSelection() {
    final repo = context.read<GalleryRepository>();
    final visible = _visibleItems(repo);
    final next = <String>{
      for (final item in visible)
        if (!_selection.contains(item.id)) item.id,
    };
    setState(() {
      _selectMode = true;
      _selection
        ..clear()
        ..addAll(next);
    });
  }

  /// 日期表头右端的「全选」：只增删这一组，不动其它日期。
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

  /// 收藏 / 取消收藏选中项，文案按操作后的真实状态给。
  Future<void> _toggleFavorite() async {
    if (_selection.isEmpty) return;
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    await repo.toggleFavorite(_selection);
    final favorite = repo.itemById(_selection.first)?.favorite ?? false;
    _notify(favorite ? s.libraryFavorited : s.libraryUnfavorited);
  }

  /// 添加到相册：交集 / 并集语义与图片页的批量动作完全一致。
  Future<void> _addToAlbum() async {
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    final pick = await showAlbumMultiPickerSheet(
      context,
      title: s.libraryAddToAlbum,
      initialSelectedIds: repo.commonAlbumIds(_selection),
      unionSelectedIds: repo.unionAlbumIds(_selection),
    );
    if (!mounted || pick.cancelled) return;
    if (pick.addOnly) {
      await repo.addToAlbums(_selection, pick.albumIds);
    } else {
      await repo.setItemAlbums(_selection, pick.albumIds);
    }
    if (!mounted) return;
    _clearSelection();
    _notify(
      pick.addOnly
          ? s.libraryAddedToAlbums(pick.albumIds.length)
          : pick.albumIds.isEmpty
          ? s.libraryRemovedFromAllAlbums
          : s.libraryAlbumMembershipUpdated(pick.albumIds.length),
    );
  }

  /// 导出选中项到系统相册。
  Future<void> _export() async {
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    final count = await repo.exportToGallery(_selection);
    _clearSelection();
    _notify(
      count > 0 ? s.libraryExportedToGallery(count) : s.libraryExportFailed,
    );
  }

  /// 删除选中项：确认、动画、撤销都交给共用流程。
  Future<void> _delete() async {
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

  /// 打开查看器：沿用当前结果顺序；语义分数带进查看器左下角。
  void _openViewer(List<MediaItem> items, MediaItem item, String heroScope) {
    FocusManager.instance.primaryFocus?.unfocus();
    // 项目束进入自己的图片网格页，页内点按再打开查看器
    if (openBundleViewIfNeeded(context, item)) return;
    final index = items.indexOf(item);
    Navigator.of(context).push(
      mediaViewerRoute<void>(
        (_) => MediaViewerPage(
          ids: <String>[for (final each in items) each.id],
          initialIndex: index < 0 ? 0 : index,
          scores: _aiScores.isEmpty ? null : _aiScores,
          heroScope: heroScope,
        ),
      ),
    );
  }

  /// 滚动条气泡：视口最上方那一项的日期。
  String _scrollLabel(double offset) => topItemDayLabel(context, _gridKey);

  // ---------------- 构建 ----------------

  @override
  Widget build(BuildContext context) {
    // watch：内容增删、列数、胶囊开关、平铺初值变化都要立刻反映到结果。
    final repo = context.watch<GalleryRepository>();
    final s = AppStrings.of(context);
    final visible = _visibleItems(repo);
    final selecting = _selecting;
    final scheme = Theme.of(context).colorScheme;
    final background = repo.backgroundSetting;
    final ids = <String>[for (final item in visible) item.id];

    return PopScope(
      // 选择态下先退出选择，而不是直接离开搜索页。
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        setState(() {
          _selectMode = false;
          _selection.clear();
        });
      },
      child: PageBackdrop(
        setting: background,
        child: Scaffold(
          // 底色交给 PageBackdrop，本页透明才能让背景图透出来。
          backgroundColor: Colors.transparent,
          appBar: selecting
              ? SelectionAppBar(
                  count: _selection.length,
                  allSelected:
                      ids.isNotEmpty && _selection.length == ids.length,
                  onClose: _clearSelection,
                  onSelectAll: () => _selectAll(visible),
                  onInvert: _invertSelection,
                  onSelected: (value) {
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
              : AppBar(
                  // 搜索框本身就是标题栏，不再额外占一行页面标题。
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  scrolledUnderElevation: 0,
                  titleSpacing: 0,
                  title: _buildSearchField(context),
                  actions: [
                    // 结果为空时不提供编辑入口；长按缩略图同样可以进入。
                    if (visible.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () => _enterSelection(repo),
                      ),
                  ],
                ),
          body: Listener(
            // 捏合改列数：搜索页之前没有把这层原始指针事件转给 _pinch，
            // 双指手势从未进入 PinchColumnGesture，列数自然改不了。
            behavior: HitTestBehavior.translucent,
            onPointerDown: _pinch.down,
            onPointerMove: _pinch.move,
            onPointerUp: _pinch.up,
            onPointerCancel: _pinch.up,
            child: Stack(
              children: [
                Column(
                  children: [
                    if (_aiBusy) const LinearProgressIndicator(minHeight: 2),
                    if (_aiError != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                        child: Text(
                          _aiError!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: scheme.error),
                        ),
                      ),
                    Expanded(
                      child: visible.isEmpty
                          ? _buildEmptyState(repo)
                          : MediaGridView(
                              // 保留 State：滚动条、删除锚点与刷选都靠它。
                              key: _gridKey,
                              controller: _scrollController,
                              items: visible,
                              // 结果始终按图片页的日期 / 手动顺序排列；
                              // 「时间 / 平铺」与「正序 / 倒序」胶囊照常生效。
                              groupByDay: !_flatViewOf(repo),
                              ascending: _ascending,
                              columns: repo.columns,
                              masonry: masonryEnabledForColumns(repo.columns),
                              selectionMode: selecting,
                              selectedIds: _selection,
                              onTapWithHero: (item, heroScope) =>
                                  _openViewer(visible, item, heroScope),
                              onSelectionToggle: _toggleSelection,
                              onLongPress: _onLongPress,
                              onBrushSelect: _onBrushSelect,
                              onBrushDeselect: _onBrushDeselect,
                              onSelectGroup: _toggleGroupSelection,
                              hideBadges: repo.columns > 8,
                              // 语义命中的条目左下角显示两位小数；纯文件名
                              // 命中的条目没有分数，不显示。
                              bottomLeftLabel: _aiEnabled && _query.isNotEmpty
                                  ? (item) {
                                      final score = _aiScores[item.id];
                                      return score == null
                                          ? null
                                          : formatSimilarity(score);
                                    }
                                  : null,
                              header: _gridHeader(repo),
                            ),
                    ),
                  ],
                ),
                // 选择态隐藏滚动条，避免和刷选抢手势（与图片页一致）。
                if (!selecting && visible.isNotEmpty)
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
        ),
      ),
    );
  }

  /// 顶部搜索框：输入、清空，以及搜索框内的 AI 开关。
  Widget _buildSearchField(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    final hasText = _controller.text.isNotEmpty;
    return Padding(
      // 右侧留出一点间距，和标题栏的返回箭头形成对称的呼吸感。
      // Padding 必须留在 Hero 外面：飞行矩形要和输入框可见区域完全重合，
      // 否则落位前后胶囊右边缘会横向跳一下。
      padding: const EdgeInsets.only(right: 10),
      child: Hero(
        // 与相册页的搜索入口共享同一个元素：边向上移动边缩小落到这里。
        tag: gallerySearchBoxHeroTag,
        flightShuttleBuilder: _buildSearchShuttle,
        child: ListenableBuilder(
          // 聚焦时整颗胶囊换成主色描边，和入口共用同一个外框。
          listenable: _focusNode,
          builder: (context, _) => GallerySearchBox(
            focused: _focusNode.hasFocus,
            // 点放大镜或空白处也把焦点交给输入框，保留整颗胶囊可点的体验。
            onTap: _focusNode.requestFocus,
            field: TextField(
              controller: _controller,
              focusNode: _focusNode,
              // 转场中先不 autofocus；动画结束后由 _onRouteAnimationStatus 聚焦。
              autofocus: _autoFocusSearch && !_autofocusDeferred,
              textInputAction: TextInputAction.search,
              onChanged: _onQueryChanged,
              onSubmitted: (_) => _submit(),
              style: TextStyle(fontSize: 14, color: scheme.onSurface),
              decoration: InputDecoration(
                // 外框、底色与图标由 GallerySearchBox 统一负责，输入框只留
                // 文字本身；这样与入口 / 飞行占位共用同一套几何。
                // 各状态都显式清空边框：主题里带 focusedBorder，不清掉就会
                // 在胶囊内部再套一圈蓝色描边。
                isCollapsed: true,
                // isCollapsed 只把「没写 contentPadding」当成零，而主题里的
                // contentPadding（上下 16 / 左右 18）会先并进 decoration
                // 再原样生效：输入区被压成 6px 高并顶到胶囊上沿，文字还会
                // 比入口整体右移。清零后输入框才和入口 / 放大镜几何一致。
                contentPadding: EdgeInsets.zero,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                errorBorder: InputBorder.none,
                focusedErrorBorder: InputBorder.none,
                // AI 开启后提示语明确说明可以描述画面；未开启时统一用入口文案。
                hintText: _aiEnabled
                    ? s.librarySearchHintAi
                    : s.librarySearchHint,
                hintStyle: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // AI 开关放在输入框内部，默认关闭；未就绪时置灰并提示。
                if (_aiVisible)
                  IconButton(
                    // 38 的点击区正好塞满 40 高胶囊的内侧，接近原来的触控大小。
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 38,
                      height: 38,
                    ),
                    iconSize: 19,
                    onPressed: _toggleAi,
                    icon: Icon(
                      _aiEnabled
                          ? Icons.auto_awesome_rounded
                          : Icons.auto_awesome_outlined,
                      color: !_aiAvailable
                          ? scheme.onSurfaceVariant.withValues(alpha: 0.38)
                          : _aiEnabled
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                if (hasText)
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 38,
                      height: 38,
                    ),
                    iconSize: 18,
                    onPressed: _clearQuery,
                    icon: Icon(
                      Icons.close_rounded,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 共享元素飞行中的轻量搜索框。
  ///
  /// 不搬真正的 TextField：它带着焦点节点与输入连接，飞行期间被 Hero
  /// 换成占位符时不应该连输入框一起出现在 Overlay 里。这里直接复用
  /// [GallerySearchBox] 的静态形态，与相册页入口逐像素一致：文字始终是
  /// 同一句，落回原位时圆角、图标与字形都不会再跳。
  Widget _buildSearchShuttle(
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection direction,
    BuildContext fromHeroContext,
    BuildContext toHeroContext,
  ) {
    return const GallerySearchBox();
  }

  /// 空态：保留胶囊栏，用户可以直接换筛选；AI 检索中则先显示提示。
  Widget _buildEmptyState(GalleryRepository repo) {
    final s = AppStrings.of(context);
    final repoEmpty = repo.itemCount == 0;
    final hasQuery = _query.isNotEmpty;
    final hasFilter = _albumFilter != 'all' || _kindFilter != 'all';
    final scheme = Theme.of(context).colorScheme;
    if (_aiBusy && hasQuery) {
      return Column(
        children: [
          const SizedBox(height: 4),
          _buildFilterBar(repo),
          Expanded(
            child: Center(
              child: Text(
                s.libraryAiSearching,
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        ],
      );
    }
    return Column(
      children: [
        const SizedBox(height: 4),
        _buildFilterBar(repo),
        Expanded(
          child: EmptyView(
            icon: hasQuery
                ? Icons.search_off_rounded
                : Icons.photo_library_outlined,
            title: repoEmpty
                ? s.libraryAlbumEmpty
                : hasQuery
                ? s.libraryNoSearchResults
                : s.libraryNoFilteredContent,
            message: repoEmpty
                ? s.librarySearchEmptyImport
                : hasQuery
                ? _aiEnabled && _aiAvailable
                      ? s.librarySearchEmptyAiHint
                      : s.librarySearchEmptyKeyword
                : s.librarySearchEmptyFilter,
            actions: [
              if (!repoEmpty && hasQuery)
                TextButton(
                  onPressed: _clearQuery,
                  child: Text(s.libraryClearKeyword),
                )
              else if (!repoEmpty && hasFilter)
                TextButton(
                  // 关键词为空时这里只可能是胶囊筛选，两维一起重置。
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
    );
  }
}
