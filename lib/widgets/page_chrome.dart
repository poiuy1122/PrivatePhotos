// 图片页 / 相册内页 / 收藏页共用的「页面外框」细节：
// 标题栏留白、随滚动收起的进度、滚动条旁的日期、常驻的「视图 / 筛选」面板。
//
// 这三个页面的骨架一致（内容铺到状态栏下 + 透明标题栏 + 滚动收起筛选栏），
// 原先各自抄了一份，改一处要改三处；抽到这里后行为按定义对齐。
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/gallery_repository.dart';
import '../utils/formatters.dart';
import 'media_grid.dart';
import 'view_filter_menu.dart';

/// 标题栏（状态栏 + AppBar）压住内容的高度：内容顶到最上面时留出这一块。
///
/// 必须在 Scaffold 外层调用：开启 `extendBodyBehindAppBar` 后，Scaffold 会把
/// body 的 MediaQuery 顶部 padding 提升为「状态栏 + AppBar 高度」；在 body
/// 的 Builder 里再调用本函数，会重复加上 [kToolbarHeight]，把内容多推下
/// 一个工具栏高度（相册页曾因此在滚动收起标题后留下大块空白）。
double appBarInset(BuildContext context) =>
    MediaQuery.paddingOf(context).top + kToolbarHeight;

/// 向上滚动多少逻辑像素后标题栏完全收起。
const double kCollapseDistance = 90;

/// 收起进度的死区：变化小于这个值就不重建页面，避免逐像素 setState。
const double kCollapseDeadZone = 0.02;

/// 由滚动偏移算收起进度：0 = 完全展开，1 = 完全收起。
double collapseProgress(double offset) =>
    (offset / kCollapseDistance).clamp(0.0, 1.0);

/// 收起进度是否需要重绘（超过死区才返回 true）。
bool collapseChanged(double current, double next) =>
    (next - current).abs() >= kCollapseDeadZone;

/// 拖动滚动条时显示的日期：取视口最上方那一项的拍摄时间。
String topItemDayLabel(
  BuildContext context,
  GlobalKey<MediaGridViewState> gridKey,
) {
  final anchor = gridKey.currentState?.topAnchor();
  if (anchor == null) return '';
  final item = context.read<GalleryRepository>().itemById(anchor.$1);
  if (item == null) return '';
  return formatDayHeader(item.createdAt, strings: AppStrings.of(context));
}

/// 打开常驻的「视图 / 筛选」面板，并把结果写回仓库与页面筛选。
///
/// 面板只返回被改动的那一维。视图模式默认写回仓库；页面传了 [flatView]
/// 与 [onFlatView] 时改用页面的临时状态（胶囊与菜单共用，不落盘）。
/// 排序方向始终交给调用方 setState（每个页面自己持有 `_ascending`），
/// 与胶囊一样不落盘。类型筛选同理。
Future<void> openViewFilterMenu(
  BuildContext context,
  GalleryRepository repo, {
  required String kind,
  required ValueChanged<String> onKind,
  bool includeAlbumBar = true,
  bool? flatView,
  ValueChanged<bool>? onFlatView,
  bool ascending = false,
  ValueChanged<bool>? onAscending,
}) async {
  final result = await showViewFilterMenu(
    context,
    // 面板里显示页面当前生效的值（可能是本页临时改过的），而不是仓库旧值
    flatView: flatView ?? repo.flatView,
    ascending: ascending,
    kind: kind,
    showKindBar: repo.showKindBar,
    showAlbumBar: repo.showAlbumBar,
    includeAlbumBar: includeAlbumBar,
  );
  if (result == null || !context.mounted) return;
  final nextFlatView = result.flatView;
  if (nextFlatView != null) {
    if (onFlatView != null) {
      onFlatView(nextFlatView);
    } else {
      await repo.setFlatView(nextFlatView);
    }
  }
  final showKindBar = result.showKindBar;
  if (showKindBar != null) await repo.setShowKindBar(showKindBar);
  final showAlbumBar = result.showAlbumBar;
  if (showAlbumBar != null) await repo.setShowAlbumBar(showAlbumBar);
  final nextKind = result.kind;
  if (nextKind != null) onKind(nextKind);
  final nextAscending = result.ascending;
  if (nextAscending != null) onAscending?.call(nextAscending);
}
