// 查看器转场：用共享元素（Hero）把点中的缩略格移动到屏幕中央并放大，
// 路由本身只负责让查看器的底色 / 信息栏淡入，取代默认的滑入转场。
//
// 为什么用 Hero 而不是自绘 Overlay：格子与查看器分处两个路由，Hero 会
// 自动计算两端的 Rect 并负责返回时的反向缩回；查看器路由在转场开始时
// 就已经构建，高清图 / 视频播放器在飞行动画进行期间就开始解码与初始化。
// 位置：lib/utils/，被网格格子、查看器与各入口共用。
import 'package:material_ui/material_ui.dart';

import '../models/media_item.dart';

/// 查看器转场时长；Hero 飞行也使用这个时长。
const Duration kViewerTransitionDuration = Duration(milliseconds: 480);

/// 共享元素 tag：网格格子与查看器里同一项使用同一个 tag。
///
/// [scope] 是每个网格实例自己的作用域。必须带上它，否则首页网格和搜索页
/// 网格会使用同一个「媒体 id」tag，打开搜索页时也会误触发飞行动画——
/// 只有「这个网格」和「由它打开的查看器」才应该配对。
String viewerHeroTag(String scope, String itemId) => 'viewer-$scope-$itemId';

/// 查看器里内容的实际显示矩形。
///
/// [box] 是查看器舞台（整页）的矩形；照片和视频按 contain 居中，
/// 项目束的第一张封面从顶部开始、宽度撑满（见 bundle_stage 的竖向流）。
/// [aspect] 是内容宽高比（宽 / 高）。尺寸未知时调用方会跳过裁剪，
/// 保持原来的全屏落位。
///
/// [topInset] 是项目束竖向流顶部让出的系统区域（状态栏高度）。列表会
/// 以顶部内边距避开它，Hero 终点必须用同一个值，否则落位那一帧整组
/// 图片会向下跳一个状态栏高度。
Rect viewerContentRect(
  Rect box,
  double aspect, {
  bool topAligned = false,
  double topInset = 0,
}) {
  if (!aspect.isFinite || aspect <= 0 || box.isEmpty) return box;
  if (topAligned) {
    return Rect.fromLTWH(
      box.left,
      box.top + topInset,
      box.width,
      box.width / aspect,
    );
  }
  final height = box.width / aspect;
  if (height <= box.height) {
    return Rect.fromLTWH(
      box.left,
      box.top + (box.height - height) / 2,
      box.width,
      height,
    );
  }
  final width = box.height * aspect;
  return Rect.fromLTWH(
    box.left + (box.width - width) / 2,
    box.top,
    width,
    box.height,
  );
}

/// 查看器 Hero 的矩形补间：把查看器那一端收进内容实际显示区域。
///
/// 飞行的两端：一端是网格格子（小），另一端是查看器舞台（全屏）。
/// 格子端保持原样，飞行卡仍从 cover 裁切开始；舞台端换成真实内容区域，
/// 终点正好与查看器里的图片 / 视频画面 / 项目束封面重合。矩形比例在飞行
/// 途中从格子逐渐过渡到内容自身比例，起点和终点都不会跳裁切。
///
/// [viewerBox] 是查看器整页在 Overlay 里的矩形（通常是整块屏幕），用它
/// 和内容比例计算落点，不依赖 Hero 在首帧测到的目标框。[begin] / [end]
/// 为 null 时按默认补间；[aspect] 缺失（旧数据没有尺寸）时回退到整屏落位。
///
/// [topInset] 只对项目束（[topAligned]）生效：竖向流顶部会让出状态栏高度，
/// Hero 落点也要同步下移，列表项与飞行卡才会在落位那一帧重合。
RectTween viewerHeroRectTween(
  Rect? begin,
  Rect? end, {
  required Rect viewerBox,
  required double? aspect,
  bool topAligned = false,
  double topInset = 0,
}) {
  if (begin == null || end == null) {
    return MaterialRectArcTween(begin: begin, end: end);
  }
  // 用已知的查看器整页矩形算落点，而不是 Hero 首帧测到的目标框：
  // 查看器刚构建时页面可能还按图片固有尺寸布局，目标框会是顶对齐的
  // 图片框，直接使用会让飞行终点偏离实际居中显示区域。
  final viewerRect = aspect != null && aspect.isFinite && aspect > 0
      ? viewerContentRect(
          viewerBox,
          aspect,
          topAligned: topAligned,
          topInset: topInset,
        )
      : viewerBox;
  // 查看器舞台总是比格子大；比较面积即可判断哪一端是查看器。
  // 推入时替换 end，返回时替换 begin，两个方向共用同一套落点。
  if (begin.width * begin.height >= end.width * end.height) {
    return MaterialRectArcTween(begin: viewerRect, end: end);
  }
  return MaterialRectArcTween(begin: begin, end: viewerRect);
}

/// 项目束竖向流里一项的高度比例（高 / 宽）。
///
/// 竖向流（bundle_stage）与 Hero 飞行卡必须用同一个口径，否则落位那一帧
/// 第二张图会跳一下。尺寸未知时回退 1.1：略高于 1，接近常见竖拍。
double viewerBundleRatio(MediaItem item) {
  if (item.width > 0 && item.height > 0) return item.height / item.width;
  return 1.1;
}

/// 项目束飞行卡里最多带几张副图。
///
/// 480ms 的转场里屏幕最多也就露出两三张；再多只是把屏外图片也解码一遍，
/// 拖慢首帧却没有画面收益。
const int kBundleFlightMaxFollowers = 3;

/// 副图落位后至少露出多少逻辑像素，才值得放进飞行卡。
///
/// 只露几像素的图在转场里看不出来，单独解码却要几十毫秒。
const double kBundleFlightMinVisible = 24;

/// 项目束飞行时，副图在屏幕上的最终矩形（与竖向流一致）。
///
/// [ratios] 是封面之后各张图的高 / 宽比例（见 [viewerBundleRatio]），
/// [coverHeight] 是封面落位后的高度（见 [viewerContentRect] 的 topAligned），
/// [screenBottom] 是竖向流底边。[topInset] 是封面顶部让出的状态栏高度，
/// 与竖向流的顶部内边距、Hero 终点保持同一个值。返回值与 [ratios] 的前缀
/// 一一对应：只有落位后还能看到 [minVisible] 以上的图片才进飞行卡，且最多
/// [maxCount] 张。落位后完全在屏外的副图交给查看器自己的懒加载，不参与飞行。
List<Rect> bundleFlightFollowerRects({
  required double screenWidth,
  required double screenBottom,
  required double coverHeight,
  required List<double> ratios,
  int maxCount = kBundleFlightMaxFollowers,
  double minVisible = kBundleFlightMinVisible,
  double topInset = 0,
}) {
  if (!screenWidth.isFinite ||
      screenWidth <= 0 ||
      !screenBottom.isFinite ||
      screenBottom <= 0 ||
      !coverHeight.isFinite) {
    return const <Rect>[];
  }
  final rects = <Rect>[];
  var top = topInset + coverHeight;
  for (final ratio in ratios) {
    if (rects.length >= maxCount) break;
    // 与 viewerBundleRatio 的兜底保持一致；调用方传进非有限值时也不崩。
    final safe = ratio.isFinite && ratio > 0 ? ratio : 1.1;
    final height = screenWidth * safe;
    // 竖向流里只会越来越低：这一张都露不出来，后面的更不用看。
    if (top >= screenBottom - minVisible) break;
    rects.add(Rect.fromLTWH(0, top, screenWidth, height));
    top += height;
  }
  return rects;
}

/// 打开全屏查看器的路由。
///
/// 使用方把原来的 `MaterialPageRoute(builder: ...)` 换成
/// `mediaViewerRoute((context) => MediaViewerPage(...))` 即可。
Route<T> mediaViewerRoute<T>(WidgetBuilder builder) =>
    _MediaViewerRoute<T>(builder: builder);

class _MediaViewerRoute<T> extends PageRouteBuilder<T> {
  _MediaViewerRoute({required WidgetBuilder builder})
    : super(
        transitionDuration: kViewerTransitionDuration,
        reverseTransitionDuration: kViewerTransitionDuration,
        pageBuilder: (context, animation, secondaryAnimation) =>
            builder(context),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          // 位移与缩放交给 Hero；页面只做淡入，避免默认滑入把整页网格
          // 推走，也避免和飞行的缩略图抢视觉焦点。
          return FadeTransition(
            opacity: animation.drive(CurveTween(curve: Curves.easeOutCubic)),
            child: child,
          );
        },
      );
}
