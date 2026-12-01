// 项目束（一次连拍/一组图片）的浏览层：竖向长图流 / 横向单张两种视图。
//
// 由 lib/pages/viewer_page.dart 在 item.isBundle 时创建。项目束本身没有
// 独立文件，内部图片仍各自是普通条目，顺序由 bundleItemIds 决定。
//
// 设计取舍：竖向模式按真实宽高比给每张图定高（不留缝），「现在看到第
// 几张」由累加的顶部偏移 + 视口中心算出，而不是再维护一套 index——省一次
// 布局，但要求 _tops 与列表高度严格一致，所以每次 build 都重算一遍。
// 用视口中心而不是滚动顶边：这样滚到项目束末尾时，最后一张也能成为
// 「当前」，顶栏编辑按钮不会一直作用在第一张。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/media_item.dart';
import '../../services/gallery_repository.dart';
import '../../utils/app_state.dart';
import '../../utils/viewer_transition.dart';
import '../../utils/viewer_zoom.dart';
import '../media_thumbnail.dart';
import 'viewer_image.dart';

/// 项目束的两种查看方式
enum _BundleViewMode {
  /// 竖向连续滑动：整个项目束一个长条往下读，图片之间没有间隔
  vertical,

  /// 横向单张：一屏一张，左右翻
  single,
}

/// 项目束查看器：
/// * 默认「竖向整体视图」，图片按原始比例首尾相接，一直往下滚就能读完；
/// * 底部栏右端按钮切换成「横向单张视图」，一次只看一张；
/// * 底部常驻内部图片缩略图：点一下跳过去，长按拖动可以调整内部顺序；
/// * 从项目束视图页进入时可传 [initialChildId]，直接定位到点中的那张。
class BundleStage extends StatefulWidget {
  const BundleStage({
    super.key,
    required this.bundle,
    required this.chromeVisible,
    required this.lightChrome,
    required this.onToggleChrome,
    this.initialChildId,
    this.onReorderDragChanged,
    this.onCurrentChanged,
  });

  /// 项目束本身（kind == bundle）；内部图片每次从仓库实时取
  final MediaItem bundle;

  /// 进入时从哪一张子图看起（项目束视图页点中的那张）。
  ///
  /// 找不到（已被移出 / 删除）或为 null 时从第一张开始；两种视图模式
  /// 都会用它定位，竖向流用无动画跳转，单张模式用它作为初始页。
  final String? initialChildId;

  /// 控制条是否可见；为 false 时底部缩略图条整体淡出且不可点
  final bool chromeVisible;

  /// 浅色主题且控制条可见：白底黑字，否则黑底白字
  final bool lightChrome;

  /// 单击画面：切换控制条显隐
  final VoidCallback onToggleChrome;

  /// 长按缩略图开始/结束拖动时通知查看器：拖动期间要把信息栏藏起来
  final ValueChanged<bool>? onReorderDragChanged;

  /// 当前正在看的子图变化时回调（滚动、翻页、拖动排序都会触发）。
  ///
  /// 查看器顶栏的「编辑」要用它：项目束本身没有文件，编辑对象是当前这张。
  final ValueChanged<String>? onCurrentChanged;

  @override
  State<BundleStage> createState() => _BundleStageState();
}

class _BundleStageState extends State<BundleStage> {
  /// 当前视图模式；默认竖向长图流（多数人只是想顺着看完）
  _BundleViewMode _mode = _BundleViewMode.vertical;

  /// 当前看到第几张（0 基），同时驱动底部缩略图高亮与标题文案
  int _current = 0;

  /// 竖向模式的滚动控制器；切到单张模式时停用但保留
  final ScrollController _scroll = ScrollController();

  /// 单张模式的分页控制器；延迟到真正需要时才创建（见 _buildSingle）
  PageController? _pages;

  /// 竖向模式里每张图的顶部偏移（按真实比例算，用来定位当前是第几张）
  List<double> _tops = const <double>[];

  /// 竖向模式里每张图的高度，与 [_tops] 同长；点缩略图时用它把目标居中。
  List<double> _heights = const <double>[];

  /// 程序触发的滚动（点缩略图跳转 / 切回竖向）进行中。
  ///
  /// 这期间不能用视口中心反推当前序号：短图（例如宽幅横图）跳过去后，
  /// 视口中心往往落在后面那张上，会把用户刚点选的序号覆盖掉。
  bool _programmaticScroll = false;

  /// 连续点缩略图时，只有最后一次动画结束才解锁 [_programmaticScroll]。
  int _jumpToken = 0;

  /// 当前展示顺序（长按拖动后先本地生效，再写回仓库）
  List<String> _order = const <String>[];

  /// 上一次通知给外层的子图 id；只在真正换图时回调，避免滚动时每帧都回调
  String? _notifiedCurrentId;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _syncOuterLock();
    _locateInitialChild();
  }

  /// 把当前序号对齐到 [BundleStage.initialChildId]。
  ///
  /// initState 里先从仓库取子图顺序算出下标；竖向流的滚动位置依赖首帧
  /// 布局（视口尺寸与 [_tops]），所以跳转放到 postFrame。首帧先画在顶部，
  /// 下一帧无动画跳到位——此时入场还在淡入 / 飞行，跳动看不见。
  void _locateInitialChild() {
    final initialId = widget.initialChildId;
    if (initialId == null) return;
    final children = context.read<GalleryRepository>().bundleChildren(
      widget.bundle,
    );
    final target = children.indexWhere((item) => item.id == initialId);
    // 第一张也走默认的顶部起点：长截图从中部开始反而看不到开头。
    if (target <= 0) return;
    _current = target;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _current >= _tops.length) return;
      // 与 [_jumpTo] 同一个原因：程序滚动期间屏蔽中心反推，否则短图被
      // 居中后视口中心落在下一张上，会把用户点选的序号覆盖掉。
      _programmaticScroll = true;
      _scroll.jumpTo(_verticalOffsetFor(_current));
      _programmaticScroll = false;
    });
  }

  @override
  void didUpdateWidget(covariant BundleStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 换成另一个项目束时，当前序号与本地顺序都失效（列表长度也变了）
    if (oldWidget.bundle.id != widget.bundle.id) {
      _current = 0;
      _order = const <String>[];
      _tops = const <double>[];
      _heights = const <double>[];
      _programmaticScroll = false;
      _jumpToken++;
      _notifiedCurrentId = null;
      _syncOuterLock();
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _pages?.dispose();
    // 离开项目束时把外层翻页解锁
    kViewerBottomLock.value = false;
    super.dispose();
  }

  /// 单张模式要接管左右滑动，先锁住外层 PageView，免得翻到别的条目
  void _syncOuterLock() {
    kViewerBottomLock.value = _mode == _BundleViewMode.single;
  }

  /// 竖向模式滚动时反推「当前第几张」。
  ///
  /// [_tops] 存的是每张图的顶部偏移（构建时算好）。这里取屏幕中心所在
  /// 的那张，而不是滚动顶边所在的那张：项目束末尾往往滚不到顶（内容比
  /// 视口高不了多少），按顶边算的话最后几张永远成不了「当前」，顶栏的
  /// 编辑按钮会一直作用在第一张上。按中心算，用户看到画面主体是哪张，
  /// 顶栏和底部缩略图就选哪张。只在序号真变化时 setState。
  void _onScroll() {
    // 点缩略图触发的动画期间不要反推：目标序号已经由 _jumpTo 设定，
    // 短图会让视口中心落到后面一张上，反推会把高亮抢走。
    if (_programmaticScroll) return;
    if (!_scroll.hasClients || _tops.isEmpty) return;
    final center = _scroll.offset + _scroll.position.viewportDimension / 2;
    var index = 0;
    for (var i = 0; i < _tops.length; i++) {
      // +1 容忍像素取整的误差，避免停在两张交界处时序号来回跳
      if (_tops[i] <= center + 1) index = i;
    }
    if (index != _current) setState(() => _current = index);
  }

  /// 在「竖向整体」与「横向单张」之间切换。
  ///
  /// 两种模式的滚动位置不在同一个坐标系里（一个按像素、一个按页），
  /// 所以切换后用 postFrame 回调把另一侧对齐到当前这张：
  /// 切换当帧 PageController 还没建好，只能等下一帧再跳。
  void _switchMode() {
    setState(() {
      _mode = _mode == _BundleViewMode.vertical
          ? _BundleViewMode.single
          : _BundleViewMode.vertical;
    });
    _syncOuterLock();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_mode == _BundleViewMode.single) {
        // 旧 PageController 记着旧页数，换模式后重建比复用更省事
        _pages?.dispose();
        _pages = PageController(initialPage: _current);
        setState(() {});
      } else if (_scroll.hasClients && _current < _tops.length) {
        // 从单张切回竖向：直接定位，不做动画（刚切模式不需要过程）。
        // 程序滚动期间屏蔽中心反推，避免短图把 _current 改成后一张。
        _programmaticScroll = true;
        _scroll.jumpTo(_verticalOffsetFor(_current));
        _programmaticScroll = false;
      }
    });
  }

  /// 第 [index] 张在竖向列表里的目标滚动位置：尽量让这张图落在视口中心。
  ///
  /// 直接滚到 `_tops[index]`（顶部对齐）只适合比半屏高的图；宽幅短图
  /// 顶部对齐后，视口中心会落在后面那张上，看起来像“点了没跳过去”。
  /// 这里按图高居中，并在首尾 / 内容不足一屏时 clamp 到可滚动范围。
  double _verticalOffsetFor(int index) {
    if (!_scroll.hasClients || index < 0 || index >= _tops.length) return 0;
    final viewport = _scroll.position.viewportDimension;
    final height = index < _heights.length ? _heights[index] : 0.0;
    final max = _scroll.position.maxScrollExtent;
    return (_tops[index] + height / 2 - viewport / 2).clamp(0.0, max);
  }

  /// 跳到第 index 张（点缩略图时用）。
  ///
  /// [total] 由列表长度传入，先 clamp 一次，避免索引越界。
  void _jumpTo(int index, int total) {
    final target = index.clamp(0, total - 1);
    setState(() => _current = target);
    if (_mode == _BundleViewMode.vertical) {
      if (_scroll.hasClients && target < _tops.length) {
        // 程序触发的滚动不参与“视口中心反推当前序号”：用户点的是哪张，
        // 高亮与顶栏编辑目标就应该是哪张，哪怕它短到不占视口中心。
        final token = ++_jumpToken;
        _programmaticScroll = true;
        _scroll
            .animateTo(
              _verticalOffsetFor(target),
              // 240ms：即使跨好几张也只是“一眨眼”，再长会显得拖
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              // 连续快速点缩略图时，旧动画的完成回调不能提前解锁。
              if (token == _jumpToken) _programmaticScroll = false;
            });
      }
    } else {
      _pages?.jumpToPage(target);
    }
  }

  /// 长按拖动改变内部顺序：先改本地顺序（列表自带动画），再写回索引
  void _reorder(int oldIndex, int newIndex) {
    final repo = context.read<GalleryRepository>();
    final next = List<String>.of(_order);
    // ReorderableListView 给的 newIndex 是「删除前的插入位置」，
    // 往后拖时要减 1 才是最终落点（官方文档的经典修正）
    if (newIndex > oldIndex) newIndex -= 1;
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    setState(() {
      _order = next;
      _current = newIndex;
    });
    // 顺序写回交给仓库（内部会过滤失效 id、补齐缺失项再持久化）。
    // 这里不等待结果：拖完立刻走，别让列表卡在“正在保存”。
    repo.setBundleOrder(widget.bundle.id, next);
    // 单张模式下列表在 PageView 里，得让 PageView 跟着换页
    if (_mode == _BundleViewMode.single) _pages?.jumpToPage(newIndex);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    final children = repo.bundleChildren(widget.bundle);
    if (children.isEmpty) {
      return Center(
        child: Text(
          s.viewerBundleEmpty,
          style: TextStyle(
            color: widget.lightChrome ? Colors.black54 : Colors.white70,
          ),
        ),
      );
    }
    final byId = <String, MediaItem>{
      for (final item in children) item.id: item,
    };
    // 顺序缓存与当前子项对不上（首次进入、增删过子项）就重建。
    // 这里直接改字段而不 setState：这一帧本来就要用它，
    // 再触发一次重建只是白跑一遍 build。
    if (_order.length != children.length || !_order.every(byId.containsKey)) {
      _order = <String>[for (final item in children) item.id];
    }
    final ordered = <MediaItem>[for (final id in _order) byId[id]!];
    // total/index 用局部快照：异步回调里 _current 可能已经变了
    final total = ordered.length;
    final index = _current.clamp(0, total - 1);

    // 通知外层「现在看的是哪张」：滚动 / 单张翻页 / 拖动排序最终都会走到
    // 这里。放到下一帧再回调——build 期间让父级 setState 会直接报错。
    final currentId = ordered[index].id;
    if (currentId != _notifiedCurrentId) {
      _notifiedCurrentId = currentId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onCurrentChanged?.call(currentId);
      });
    }

    return LayoutBuilder(
      builder: (context, constraints) => Listener(
        // 只要手指落在项目束里（点图片、点缩略图、长按拖动排序都算），
        // 就告诉查看器「正在交互」：暂停 3 秒自动隐藏，信息栏不会在操作中途消失。
        onPointerDown: (_) => widget.onReorderDragChanged?.call(true),
        onPointerUp: (_) => widget.onReorderDragChanged?.call(false),
        onPointerCancel: (_) => widget.onReorderDragChanged?.call(false),
        child: _buildStack(repo, ordered, total, index, s),
      ),
    );
  }

  /// 项目束的舞台：竖向长图流或横向单张，两者共用一个底部控制条。
  ///
  /// 注意这里会写 [_tops]（构建产物），供 [_onScroll] 反查当前序号；
  /// 因为 tops 只随宽度/子项变化，每次 build 重算一遍足够便宜。
  Widget _buildStack(
    GalleryRepository repo,
    List<MediaItem> children,
    int total,
    int index,
    AppStrings s,
  ) {
    final width = MediaQuery.sizeOf(context).width;
    // 竖向模式：每张图高度按真实比例，首尾相接不留缝
    final tops = <double>[];
    final heights = <double>[];
    var cursor = 0.0;
    for (final item in children) {
      final height = width * viewerBundleRatio(item);
      tops.add(cursor);
      heights.add(height);
      cursor += height;
    }
    _tops = tops;
    _heights = heights;
    // 底部缩略图只有 50dp 宽：按物理像素解码即可，不必沿用网格的 480。
    // 项目束第一次打开时，小解码不会和主图的大解码抢首帧。
    final stripPixels = (50 * MediaQuery.devicePixelRatioOf(context))
        .clamp(96, 240)
        .round();

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: _mode == _BundleViewMode.vertical
              ? _buildVertical(repo, children, width)
              : _buildSingle(repo, children, total),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            ignoring: !widget.chromeVisible,
            child: AnimatedOpacity(
              opacity: widget.chromeVisible ? 1 : 0,
              // 220ms 与顶栏的渐隐节奏一致，上下两条“同时出现/消失”
              duration: const Duration(milliseconds: 220),
              child: Container(
                // 左右留 10/6：右侧要给切换按钮留位，左侧只做呼吸边距；
                // 底部再加安全区，避免缩略图压到手势条
                padding: EdgeInsets.fromLTRB(
                  10,
                  8,
                  6,
                  8 + MediaQuery.paddingOf(context).bottom,
                ),
                // 半透明：主题氛围可以从这条详情栏后面透出来。
                color: (widget.lightChrome ? Colors.white : Colors.black)
                    .withValues(alpha: 0.72),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.viewerBundleStripStatus(total, index),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: widget.lightChrome
                                  ? Colors.black54
                                  : Colors.white70,
                            ),
                          ),
                          const SizedBox(height: 6),
                          SizedBox(
                            // 54 = 缩略图 50 + 上下各 2 的描边余量，
                            // 正好不让选中框被裁掉
                            height: 54,
                            // 手指一碰缩略图就先通知外层「正在操作排序条」：
                            // 这样 3 秒自动隐藏的计时会立刻停掉，长按拖动全程信息栏都在
                            child: Listener(
                              onPointerDown: (_) =>
                                  widget.onReorderDragChanged?.call(true),
                              onPointerUp: (_) =>
                                  widget.onReorderDragChanged?.call(false),
                              onPointerCancel: (_) =>
                                  widget.onReorderDragChanged?.call(false),
                              child: ReorderableListView.builder(
                                scrollDirection: Axis.horizontal,
                                itemCount: total,
                                // ignore: deprecated_member_use
                                onReorder: _reorder,
                                onReorderStart: (index) =>
                                    widget.onReorderDragChanged?.call(true),
                                onReorderEnd: (index) =>
                                    widget.onReorderDragChanged?.call(false),
                                proxyDecorator: (child, i, animation) =>
                                    AnimatedBuilder(
                                      animation: animation,
                                      builder: (context, inner) =>
                                          Transform.scale(
                                            // 拖动时放大 12%：明确告诉用户
                                            // “这张正被拎起来”，幅度再大会糊
                                            scale: 1 + animation.value * 0.12,
                                            child: Material(
                                              color: Colors.transparent,
                                              // elevation 6 的阴影让拖动项
                                              // 浮在缩略图条之上
                                              elevation: 6,
                                              child: inner,
                                            ),
                                          ),
                                      child: child,
                                    ),
                                itemBuilder: (context, i) {
                                  final selected = i == index;
                                  return Padding(
                                    key: ValueKey<String>(children[i].id),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 2.5,
                                    ),
                                    child: GestureDetector(
                                      onTap: () => _jumpTo(i, total),
                                      child: AnimatedContainer(
                                        // 140ms：焦点框在相邻缩略图之间
                                        // 快速移动时不拖影
                                        duration: const Duration(
                                          milliseconds: 140,
                                        ),
                                        // 1.5 内边距给描边留出空间，
                                        // 否则边框会盖住图片边缘
                                        padding: const EdgeInsets.all(1.5),
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          border: Border.all(
                                            // 选中用品牌蓝 0xFF2F6BFF，
                                            // 与列表里的选中色保持一致
                                            color: selected
                                                ? const Color(0xFF2F6BFF)
                                                : Colors.transparent,
                                            // 2 宽：缩略图只有 50，
                                            // 再细的描边在手机上几乎看不见
                                            width: 2,
                                          ),
                                        ),
                                        child: SizedBox(
                                          // 50 宽 + 54 高的条：一屏能露出
                                          // 六七张，足够判断整体顺序
                                          width: 50,
                                          child: MediaThumbnail(
                                            item: children[i],
                                            radius: 5,
                                            showBadge: false,
                                            imagePixels: stripPixels,
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // 两种视图的切换按钮放在底部栏右端
                    IconButton(
                      icon: Icon(
                        _mode == _BundleViewMode.vertical
                            ? Icons.view_carousel_outlined
                            : Icons.view_day_outlined,
                        size: 20,
                        color: widget.lightChrome
                            ? Colors.black87
                            : Colors.white,
                      ),
                      onPressed: _switchMode,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildVertical(
    GalleryRepository repo,
    List<MediaItem> children,
    double width,
  ) {
    return ListView.builder(
      controller: _scroll,
      physics: const BouncingScrollPhysics(),
      // 显式写出上下安全区内边距：ListView 不传 padding 时也会自动吃掉
      // MediaQuery 的上下内边距，但 Hero 落点不知道这件事，落位会跳。
      // 这里保留「内容避开状态栏」的外观，并让 viewer_page 用同一个
      // MediaQuery.padding.top 作为飞行终点，两套坐标才对齐。
      padding: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top,
        bottom: MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: children.length,
      itemBuilder: (context, i) {
        final item = children[i];
        // 按真实比例给高度：相邻两张紧贴在一起，没有缝隙
        return _BundleStreamImage(
          // 用 id 做 key：列表回收 / 重排后，缩放状态跟着图片走
          key: ValueKey<String>('bundle-stream-${item.id}'),
          file: repo.fileOf(item),
          width: width,
          height: width * viewerBundleRatio(item),
          // 先铺缩略图、再淡入大图：项目束第一次打开时不用等一整屏
          // 的按宽度解码，底部缩略图条也不会和它抢首帧。
          // 按屏幕像素宽解码并限幅：480 是低端机省内存的下限，
          // 2400 是长截图/全景图不至于一次占满内存的上限
          pixels: (width * MediaQuery.devicePixelRatioOf(context))
              .clamp(480, 2400)
              .round(),
          onToggleChrome: widget.onToggleChrome,
        );
      },
    );
  }

  /// 横向单张：PageView + InteractiveViewer，只在单张模式用到。
  Widget _buildSingle(
    GalleryRepository repo,
    List<MediaItem> children,
    int total,
  ) {
    // 延迟创建：竖向模式根本用不到 PageController，
    // 提前建会多一份状态，还要处理它和 ListView 的先后
    _pages ??= PageController(initialPage: _current);
    return PageView.builder(
      controller: _pages,
      physics: const BouncingScrollPhysics(),
      itemCount: total,
      onPageChanged: (value) => setState(() => _current = value),
      itemBuilder: (context, i) => _BundleSingleImage(
        key: ValueKey<String>('bundle-single-${children[i].id}'),
        file: repo.fileOf(children[i]),
        pixels:
            (MediaQuery.sizeOf(context).width *
                    MediaQuery.devicePixelRatioOf(context))
                .clamp(480, 2400)
                .round(),
        onToggleChrome: widget.onToggleChrome,
      ),
    );
  }
}

/// 竖向流里的一张图：单击切信息栏，双击以落点为锚点放大 / 复原。
///
/// 竖向流本身是 ListView，内部不再放 InteractiveViewer：缩放手势会和
/// 列表的竖直拖动抢竞技场。这里只做双击切换的纯视觉缩放，放大后的画面
/// 被裁剪在本张图片的范围里，不影响上下滚动。
class _BundleStreamImage extends StatefulWidget {
  const _BundleStreamImage({
    super.key,
    required this.file,
    required this.width,
    required this.height,
    required this.pixels,
    required this.onToggleChrome,
  });

  final File file;
  final double width;
  final double height;
  final int pixels;
  final VoidCallback onToggleChrome;

  @override
  State<_BundleStreamImage> createState() => _BundleStreamImageState();
}

class _BundleStreamImageState extends State<_BundleStreamImage> {
  /// 双击落点：放大后保持这个点不动。
  Offset _doubleTapPosition = Offset.zero;

  /// 当前是否处于双击放大态；再次双击恢复。
  bool _zoomed = false;

  void _onDoubleTapDown(TapDownDetails details) {
    _doubleTapPosition = details.localPosition;
  }

  void _onDoubleTap() {
    setState(() => _zoomed = !_zoomed);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      // 单击 / 双击同时注册：单击会等双击窗口结束再切换信息栏，
      // 双击只放大，信息栏不会先闪一下。
      onTap: widget.onToggleChrome,
      onDoubleTapDown: _onDoubleTapDown,
      onDoubleTap: _onDoubleTap,
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        // 放大后超出本张的范围由 ClipRect 裁掉，不会盖住相邻图片
        child: ClipRect(
          child: Transform(
            // 矩阵按左上角原点推导，双击落点就是本地坐标
            alignment: Alignment.topLeft,
            // 未放大也走 Transform：切换时只换矩阵，图片不用重新布局
            transform: _zoomed
                ? doubleTapZoomMatrix(_doubleTapPosition)
                : Matrix4.identity(),
            child: ViewerImage(
              file: widget.file,
              // 高度已按真实比例算好，用 fill 不会变形，还能消掉
              // 相邻两张之间因取整产生的亚像素缝
              fit: BoxFit.fill,
              width: widget.pixels,
            ),
          ),
        ),
      ),
    );
  }
}

/// 横向单张模式下的一页：双指缩放之外，双击在 1× 与放大之间切换。
class _BundleSingleImage extends StatefulWidget {
  const _BundleSingleImage({
    super.key,
    required this.file,
    required this.pixels,
    required this.onToggleChrome,
  });

  final File file;
  final int pixels;
  final VoidCallback onToggleChrome;

  @override
  State<_BundleSingleImage> createState() => _BundleSingleImageState();
}

class _BundleSingleImageState extends State<_BundleSingleImage> {
  final TransformationController _transform = TransformationController();

  /// 双击落点：放大后保持这个点不动。
  Offset _doubleTapPosition = Offset.zero;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _onDoubleTapDown(TapDownDetails details) {
    _doubleTapPosition = details.localPosition;
  }

  void _onDoubleTap() {
    if (isViewerZoomed(_transform.value)) {
      _transform.value = Matrix4.identity();
      return;
    }
    _transform.value = doubleTapZoomMatrix(_doubleTapPosition);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      // 与图片舞台一致：单击缓冲到双击窗口结束后才切信息栏
      onTap: widget.onToggleChrome,
      onDoubleTapDown: _onDoubleTapDown,
      onDoubleTap: _onDoubleTap,
      child: InteractiveViewer(
        transformationController: _transform,
        // 单张模式允许放大看细节；父级 PageView 的翻页已由
        // kViewerBottomLock 锁住，这里放大后拖动不会误翻页
        minScale: 1,
        maxScale: 4,
        child: ViewerImage(
          file: widget.file,
          fit: BoxFit.contain,
          width: widget.pixels,
        ),
      ),
    );
  }
}
