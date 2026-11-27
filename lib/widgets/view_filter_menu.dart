// 「视图 / 筛选」下拉面板：标题栏右侧图标弹出的一级菜单，及挂在该行下沿
// 的二级菜单（视图模式 / 类型筛选）。
//
// 被图片页、相册内页调用：showViewFilterMenu 返回 ViewFilterResult，由调用
// 方决定如何刷新列表。
//
// 取舍：未用 PopupMenuButton（做不出一级缩小变暗 + 二级从行下沿贴出的动效），
// 改为 showGeneralDialog 自绘，并依赖一级行高固定，用行索引算二级纵坐标。
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';

/// 「视图 / 筛选」面板的返回值：哪一项都没点就是 null。
@immutable
class ViewFilterResult {
  /// 只带被改动的那一维，其余留 null，避免覆盖用户已有的选择
  const ViewFilterResult({
    this.flatView,
    this.ascending,
    this.kind,
    this.showKindBar,
    this.showAlbumBar,
  });

  /// 目标视图模式；null 表示这一栏没点，调用方保持原值
  final bool? flatView;

  /// 目标排序方向：false = 倒序（最新在前）；null 表示这一栏没点
  final bool? ascending;

  /// 目标类型筛选，取值 'all' / 'image' / 'video'；null 同上
  final String? kind;

  /// 目标类型胶囊栏显隐；null 表示这一栏没点，调用方保持原值
  final bool? showKindBar;

  /// 目标相册胶囊栏显隐；null 同上
  final bool? showAlbumBar;
}

/// 一级菜单每一行的高度（固定值，便于二级菜单精确定位到行的下沿）。
const double _rowExtent = 56;

/// 面板宽度（一级、二级同宽，右端对齐）。
const double _menuWidth = 188;

/// 面板相对屏幕右侧的内缩：靠近右边缘但留出适当留白（宽度不变、只改横坐标）。
const double _panelRightInset = 50;

/// 二级菜单相对行下沿上移的距离。
const double _submenuLift = 8;

/// 二级菜单最大可视高度（相册多时内部滚动）。
const double _submenuMaxHeight = 320;

/// 展开「视图 / 相册筛选 / 类型筛选」二级面板。
///
/// 一级菜单里点某一项后，一级缩小变暗，二级从该行下沿贴着浮现（只改纵坐标）；
/// 点屏幕其他位置时先收回二级，再点一次才关闭。
///
/// 「视图」里的排序与布局是两行原地翻转的开关：点一下只改文案、不关闭面板，
/// 关闭时把改动随 [ViewFilterResult] 一起交回，方便连着改两项。
Future<ViewFilterResult?> showViewFilterMenu(
  BuildContext context, {
  required bool flatView,
  required bool ascending,
  required String kind,
  required bool showKindBar,
  required bool showAlbumBar,
  bool includeView = true,
  bool includeAlbumBar = true,
}) {
  return showGeneralDialog<ViewFilterResult>(
    context: context,
    barrierLabel: AppStrings.of(context).libraryViewFilterMenuLabel,
    barrierColor: Colors.black.withValues(alpha: 0.16),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (dialogContext, _, _) => _ViewFilterPanel(
      flatView: flatView,
      ascending: ascending,
      kind: kind,
      showKindBar: showKindBar,
      showAlbumBar: showAlbumBar,
      includeView: includeView,
      includeAlbumBar: includeAlbumBar,
    ),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.9, end: 1).animate(curved),
          alignment: Alignment.topRight,
          child: child,
        ),
      );
    },
  );
}

/// 面板本体：一级菜单固定在顶部，二级菜单用 Stack 浮在对应行的下沿。
class _ViewFilterPanel extends StatefulWidget {
  const _ViewFilterPanel({
    required this.flatView,
    required this.ascending,
    required this.kind,
    required this.showKindBar,
    required this.showAlbumBar,
    required this.includeView,
    required this.includeAlbumBar,
  });

  /// 当前是否「连续平铺」（false 表示按日期分开）
  final bool flatView;

  /// 当前排序方向：false = 倒序（最新在前），true = 正序（最早在前）
  final bool ascending;

  /// 当前类型筛选，取值 'all' / 'image' / 'video'
  final String kind;

  /// 当前是否显示筛选栏里的类型胶囊行
  final bool showKindBar;

  /// 当前是否显示筛选栏里的相册胶囊行
  final bool showAlbumBar;

  /// 是否显示「视图」这一行；相册内页只筛类型时传 false
  final bool includeView;

  /// 当前页面是否有相册胶囊行；相册内页 / 收藏页传 false
  final bool includeAlbumBar;

  @override
  State<_ViewFilterPanel> createState() => _ViewFilterPanelState();
}

/// 面板状态：记录当前展开的二级菜单及其测量出来的位置。
class _ViewFilterPanelState extends State<_ViewFilterPanel> {
  /// 当前展开的二级菜单：`view` / `album` / `kind` / null
  String? _open;

  /// 面板里已切换、但还没交回调用方的视图模式。
  ///
  /// 这两行是「原地翻转」的开关，不立即关闭面板；点空白或返回键时
  /// 由 [_close] 与其它被点的项一起交回。
  late bool _flatView = widget.flatView;

  /// 面板里已切换、但还没交回调用方的排序方向，语义同 [_flatView]
  late bool _ascending = widget.ascending;

  /// 一级菜单的行键：用于定位二级菜单，文案在 build 时按语言生成
  List<String> get _rowKeys => <String>[if (widget.includeView) 'view', 'kind'];

  /// 当前展开行在一级菜单里的下标；-1 表示没有展开任何二级菜单
  int get _openIndex {
    final open = _open;
    return open == null ? -1 : _rowKeys.indexOf(open);
  }

  /// 相对「零间隙」的纵向偏移：视图二级 +3，筛选二级再上移 1px（−1 → −2）
  double get _submenuDrop => switch (_open) {
    // 两个值都是贴合行下沿的补偿量，改动会直接影响二级与一级的接缝
    'view' => 3,
    'kind' => -2,
    _ => 0,
  };

  /// 二级菜单顶边 = 展开行下沿（行号 + 1 再乘行高）− 上移量 + 补偿量
  double get _submenuTop =>
      (_openIndex < 0 ? 0 : (_openIndex + 1) * _rowExtent) -
      _submenuLift +
      _submenuDrop;

  /// 二级菜单有几行：视图 3~4 项（相册内页没有相册胶囊开关）、筛选 3 项
  int get _submenuRows => switch (_open) {
    'view' => widget.includeAlbumBar ? 4 : 3,
    'kind' => 3,
    _ => 0,
  };

  /// 二级菜单实际高度；超过 _submenuMaxHeight 就截断，交给内部滚动
  double get _submenuHeight {
    if (_open == null) return 0;
    final raw = _submenuRows * _rowExtent;
    return raw > _submenuMaxHeight ? _submenuMaxHeight : raw;
  }

  /// 外层盒子要把二级菜单高度算进去，否则它超出盒子范围就点不动。
  double get _panelHeight {
    final primary = _rowKeys.length * _rowExtent;
    if (_open == null) return primary;
    final bottom = _submenuTop + _submenuHeight;
    return bottom > primary ? bottom : primary;
  }

  /// 把「原地翻转」过的状态并进结果；没改动的一维仍是 null。
  ViewFilterResult _mergeToggles(ViewFilterResult result) {
    return ViewFilterResult(
      flatView:
          result.flatView ?? (_flatView == widget.flatView ? null : _flatView),
      ascending:
          result.ascending ??
          (_ascending == widget.ascending ? null : _ascending),
      kind: result.kind,
      showKindBar: result.showKindBar,
      showAlbumBar: result.showAlbumBar,
    );
  }

  /// 选中某项后立即关闭面板，把结果交回给 showViewFilterMenu 的调用方
  void _pick(ViewFilterResult result) =>
      Navigator.of(context).pop(_mergeToggles(result));

  /// 点空白 / 返回键关闭面板：带上两行切换过但还没交回的状态
  void _close() {
    final result = _mergeToggles(const ViewFilterResult());
    // 两维都没变时仍返回 null，与「什么都没点」保持同一语义
    Navigator.of(
      context,
    ).pop(result.flatView == null && result.ascending == null ? null : result);
  }

  void _toggle(String which) {
    // 只要有二级页展开，点任意一级行都先收回二级页（等同于点空白），
    // 不会从一个二级页直接跳到另一个二级页
    setState(() => _open = _open == null ? which : null);
  }

  /// 点空白处：先收回二级菜单，再点一次才关闭面板
  void _tapOutside() {
    if (_open != null) {
      setState(() => _open = null);
      return;
    }
    _close();
  }

  /// 按 _open 生成二级行；胶囊开关的勾选态取自 widget 传入的当前值，
  /// 排序 / 布局两行则先改本地的翻转状态，关闭面板时再交回。
  List<Widget> _submenuChildren(AppStrings s) {
    switch (_open) {
      case 'view':
        return <Widget>[
          // 排序与布局各占一行：文案就是当前状态，点一下原地切到另一半。
          // ⇅ 与勾选区分开——它不是「选中某一项」，而是「这一行可翻转」。
          _MenuRow(
            label: _ascending
                ? s.libraryAscendingOldestFirst
                : s.libraryDescendingNewestFirst,
            trailing: Icons.swap_vert_rounded,
            onTap: () => setState(() => _ascending = !_ascending),
          ),
          _MenuRow(
            label: _flatView
                ? s.libraryFlatViewContinuous
                : s.libraryGroupByDate,
            trailing: Icons.swap_vert_rounded,
            onTap: () => setState(() => _flatView = !_flatView),
          ),
          // 勾选态表示「当前显示」，再点一次就隐藏；类型筛选仍可在
          // 上面的「筛选」二级菜单里修改，不会因为收起胶囊而失效。
          _MenuRow(
            label: s.libraryShowKindBar,
            selected: widget.showKindBar,
            onTap: () =>
                _pick(ViewFilterResult(showKindBar: !widget.showKindBar)),
          ),
          // 相册胶囊只在图片时间线存在；相册内页 / 收藏页不显示这一项，
          // 避免出现一个点了没有任何变化的开关。
          if (widget.includeAlbumBar)
            _MenuRow(
              label: s.libraryShowAlbumBar,
              selected: widget.showAlbumBar,
              onTap: () =>
                  _pick(ViewFilterResult(showAlbumBar: !widget.showAlbumBar)),
            ),
        ];
      case 'kind':
        return <Widget>[
          _MenuRow(
            label: s.all,
            selected: widget.kind == 'all',
            onTap: () => _pick(const ViewFilterResult(kind: 'all')),
          ),
          _MenuRow(
            label: s.libraryImagesOnly,
            selected: widget.kind == 'image',
            onTap: () => _pick(const ViewFilterResult(kind: 'image')),
          ),
          _MenuRow(
            label: s.libraryVideosOnly,
            selected: widget.kind == 'video',
            onTap: () => _pick(const ViewFilterResult(kind: 'video')),
          ),
        ];
      default:
        return const <Widget>[];
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    // 有二级展开时一级整体变暗缩小，把注意力让给二级
    final dimmed = _open != null;
    // 目前二级最多 3 行、不会触发滚动，留作二级项变多时的兜底
    final scrollable = _submenuRows * _rowExtent > _submenuMaxHeight;

    return PopScope(
      // 返回键也要走 _close：面板里可能刚切换过排序 / 视图，不能丢
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Stack(
        children: <Widget>[
          // 全屏透明层：两级关闭逻辑（先收二级、再关面板）都在 _tapOutside
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _tapOutside,
            ),
          ),
          SafeArea(
            bottom: false,
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                // 右端落在「视图与筛选」图标的正中间；纵向贴着标题栏下沿
                padding: const EdgeInsets.only(
                  // 减 8：让卡片上沿压住标题栏下沿一点，不露出中间那条缝
                  top: kToolbarHeight - 8,
                  right: _panelRightInset,
                ),
                child: SizedBox(
                  width: _menuWidth,
                  height: _panelHeight,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: AnimatedOpacity(
                          // 160ms 与二级浮现同节奏，两者看起来是一组的
                          duration: const Duration(milliseconds: 160),
                          // 0.45 仍能看清一级文案，只是明显退到后层
                          opacity: dimmed ? 0.45 : 1,
                          child: AnimatedScale(
                            duration: const Duration(milliseconds: 160),
                            curve: Curves.easeOutCubic,
                            // 缩到 0.9 并以右上角为锚点，右端保持不动
                            scale: dimmed ? 0.9 : 1,
                            alignment: Alignment.topRight,
                            child: _MenuCard(
                              children: <Widget>[
                                for (
                                  var i = 0;
                                  i < _rowKeys.length;
                                  i++
                                ) ...<Widget>[
                                  if (i > 0) _cardDivider(scheme),
                                  _MenuRow(
                                    label: _rowKeys[i] == 'view'
                                        ? s.libraryViewMenuRow
                                        : s.libraryFilterMenuRow,
                                    trailing: _open == _rowKeys[i]
                                        ? Icons.expand_less_rounded
                                        : Icons.expand_more_rounded,
                                    onTap: () => _toggle(_rowKeys[i]),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_open != null)
                        Positioned(
                          top: _submenuTop,
                          // 一级缩放时以 topRight 为锚点，右端不动；二级同为满宽、右端对齐
                          left: 0,
                          right: 0,
                          child: _DropIn(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                maxHeight: _submenuMaxHeight,
                              ),
                              child: scrollable
                                  ? SingleChildScrollView(
                                      child: _MenuCard(
                                        children: _submenuChildren(s),
                                      ),
                                    )
                                  : _MenuCard(children: _submenuChildren(s)),
                            ),
                          ),
                        ),
                    ],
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

/// 二级菜单出现动画：只做纵向位移 + 淡入，和标题栏图标弹出的节奏一致。
class _DropIn extends StatelessWidget {
  const _DropIn({required this.child});

  /// 要浮现的二级菜单卡片
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      // 150ms 比一级的 160ms 略快，二级显得更「跟手」
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          // 只从上方 8px 落下：位移很小，提示「从这行长出来」而不抢戏
          offset: Offset(0, -8 * (1 - t)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// 一级菜单行与行之间的细分隔线。
Widget _cardDivider(ColorScheme scheme) => Divider(
  height: 1,
  thickness: 1,
  // 45% 透明度：存在感够弱，不会把 56px 的行切成一块块
  color: scheme.outlineVariant.withValues(alpha: 0.45),
);

/// 菜单卡片外壳：一级、二级共用同一套圆角与阴影，两层看起来是一体的。
class _MenuCard extends StatelessWidget {
  const _MenuCard({required this.children});

  /// 卡片里的行（分隔线也作为一项放进来）
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      // elevation 8 保证在浅色缩略图上也能浮起来
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.18),
      // 24 的圆角与全局卡片风格一致，并裁掉行的水波纹溢出
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

/// 菜单的一行：左对齐文案，右侧可带「已选中」勾或展开箭头。
class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.label,
    this.selected = false,
    this.trailing,
    this.onTap,
  });

  /// 行文案（单行显示，超长省略）
  final String label;

  /// 是否是当前生效的选项；true 时文案与勾选图标改用主题色
  final bool selected;

  /// 一级行用来显示展开 / 收起箭头，二级行不传
  final IconData? trailing;

  /// 为空时该行不可点
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        // 行高必须等于 _rowExtent，二级菜单的纵向定位全靠它
        height: _rowExtent,
        child: Padding(
          // 左右 20 与 _menuWidth 共同决定文案的可用宽度
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    // 15.5 介于正文与标题之间：菜单要清楚，但不当主角
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: selected ? scheme.primary : scheme.onSurface,
                  ),
                ),
              ),
              // 勾与箭头同为 20px：切换二级菜单时右侧宽度不变，不会跳动
              if (selected)
                Icon(Icons.check_rounded, size: 20, color: scheme.primary),
              if (trailing != null)
                Icon(trailing, size: 20, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
