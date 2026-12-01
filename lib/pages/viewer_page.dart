// 全屏查看器外壳：PageView 翻页 + 顶部信息栏 + 按类型切换的内容 stage。
// 内容按 id 列表解析：默认从资料库取（repo.itemById），从回收站进入时
// 改用 repo.trashItemById，于是同一套壳可以承载「恢复」而不是「删除」。
// 壳只管手势、系统 UI 与删除后的页索引迁移；图片缩放、视频播放与
// 亮度/音量、项目束排版分别在 photo_stage / video_stage / bundle_stage。
// 关键取舍：删除或恢复后不退出，而是把该 id 从 _ids 移走并顺移到下一项，
// 只有列表空掉才 pop，避免用户逐张清理时反复进出。
// 状态栏样式同时用 AnnotatedRegion 与 SystemChrome 下发，兼容机型差异。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/media_item.dart';
import '../services/gallery_repository.dart';
import '../services/native_gallery.dart';
import '../utils/app_state.dart';
import '../utils/formatters.dart';
import '../utils/viewer_transition.dart';
import '../widgets/dialogs.dart';
import '../widgets/media_thumbnail.dart';
import '../widgets/snack.dart';
import '../widgets/theme_atmosphere.dart';
import '../widgets/viewer/bundle_flight.dart';
import '../widgets/viewer/bundle_stage.dart';
import '../widgets/viewer/photo_stage.dart';
import '../widgets/viewer/video_poster.dart';
import '../widgets/viewer/video_stage.dart';
import '../widgets/viewer/viewer_chrome.dart';
import '../widgets/viewer/viewer_image.dart';
import 'editor/editor_common.dart';
import 'editor/image_editor_page.dart';
import 'editor/video_editor_page.dart';

/// 全屏查看器。
///
/// * 图片和视频都支持双指放大缩小，双击放大图片；
/// * 顶部信息栏 3 秒后自动隐藏，点一下屏幕再出现；
/// * 右下角常驻「旋转屏幕」按钮，随信息栏一起隐藏；
/// * 视频不自动播放，点中央按钮或双击开始播放；
/// * 视频播放时左半边上下滑动调亮度、右半边上下滑动调音量。
/// 查看器的内容来源：资料库（照片/相册/收藏）或「最近删除」
///
/// 只影响 id 的解析方式与菜单项，翻页、缩放等手势完全一致。
enum ViewerSource { library, trash }

class MediaViewerPage extends StatefulWidget {
  const MediaViewerPage({
    super.key,
    required this.ids,
    required this.initialIndex,
    this.source = ViewerSource.library,
    this.scores,
    this.heroScope,
    this.heroTag,
    this.heroItemId,
    this.initialBundleChildId,
  });

  /// 按显示顺序排列的媒体 id；构造时拷一份到 [_ids]，后续增删不影响调用方。
  final List<String> ids;

  /// 打开时停留的下标，超出范围时 build 里会 clamp。
  final int initialIndex;

  /// 从「最近删除」打开时传 [ViewerSource.trash]：内容从回收站解析，菜单换成恢复/详情
  final ViewerSource source;

  /// 检索相似度（媒体 id → 分数）。从 AI 结果进入查看器时传入，
  /// 画面左下角用黑色小字显示当前项的分数；其它入口为 null，不显示。
  final Map<String, double>? scores;

  /// 来源网格的共享元素作用域。
  ///
  /// 网格打开查看器时把 `onTapWithHero` 回调里的作用域原样传进来，
  /// 查看器每一页都用同一作用域生成 tag，返回时能缩回对应格子；
  /// 不用作用域做 tag 时，首页 / 搜索页这类路由切换会误触发飞行。
  final String? heroScope;

  /// 自定义的共享元素 tag，配合 [heroItemId] 使用。
  ///
  /// 智能整理 / 相册相似的同一个媒体可能出现在多个组里，格子 tag 不能用
  /// 条目 id；这两处把被点格子的唯一 tag 传进来，查看器首项就用这个 tag，
  /// 返回时才能缩回原来那一格。其它入口不传，统一用 [heroScope]。
  final String? heroTag;

  /// [heroTag] 对应的媒体 id；只有这一项使用自定义 tag。
  final String? heroItemId;

  /// 从项目束视图页打开时，项目束查看器从这张子图开始看。
  ///
  /// 项目束视图页把整个项目束作为一页打开（[ids] 只有束 id），并把用户
  /// 点中的子图 id 传进来；其它入口为 null，仍从第一张开始。
  final String? initialBundleChildId;

  @override
  State<MediaViewerPage> createState() => _MediaViewerPageState();
}

/// 查看器状态：翻页控制器、当前页、可变的 id 列表与信息栏可见性。
class _MediaViewerPageState extends State<MediaViewerPage> {
  /// 翻页控制器。删除后顺移用 jumpToPage，避免重新创建控制器。
  late final PageController _controller;

  /// 当前页下标。PageView 回调与删除后的顺移都写这里。
  late int _index;

  /// 查看器打开后可变的 id 列表：删除某项后从这里移除，保持停留在当前页并顺移到下一项
  late List<String> _ids;

  /// 当前正在播放的视频 id。
  ///
  /// 只有视频舞台会上报；翻页的瞬间读它判断「上一页是否在播」，
  /// 让播放状态随手动翻页延续。这里刻意不 setState——播放/暂停可能
  /// 在父级 build 期间回调，重建父级会触发框架断言。
  final Set<String> _playingIds = <String>{};

  /// 已请求「翻页进入后自动播放」的媒体 id。
  ///
  /// 只在手动翻页时写入：上一页在播且目标页是视频。视频舞台消费一次后
  /// 失效；这里保留到下次翻页，不影响其它页面。
  String? _autoPlayId;

  /// 每个项目束当前正在看的子图 id（项目束 id → 子图 id）。
  ///
  /// 项目束本身没有文件，编辑按钮要落到「当前这张」上；BundleStage 会
  /// 在滚动 / 单张翻页 / 排序后回调这里，翻页时顶栏的编辑目标随之更新。
  final Map<String, String> _bundleCurrentIds = <String, String>{};

  /// 顶部信息栏是否可见：初始显示，3 秒后自动隐藏。
  bool _chromeVisible = true;

  /// 上一次显式设置过的状态栏样式，避免每帧重复下发
  bool? _lastDarkStatusBar;

  /// 白色背景时状态栏图标要转深色，黑底时转白色。
  /// AnnotatedRegion 在个别机型/路由组合下不生效，这里直接下发一次。
  void _syncSystemUi(bool lightChrome) {
    final dark = lightChrome;
    if (_lastDarkStatusBar == dark) return;
    _lastDarkStatusBar = dark;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      SystemChrome.setSystemUIOverlayStyle(
        dark ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
      );
    });
  }

  /// 旋转按钮的本地开关：只记录「切到横屏了吗」，不读系统实际方向；
  /// 退出时统一把方向交还系统。
  bool _landscape = false;

  /// 信息栏自动隐藏计时器；每次重新显示都要取消并重排。
  Timer? _chromeTimer;

  /// 是否还在入场转场中。
  ///
  /// 转场期间把舞台内部的控件（视频播放条、项目束底部缩略图条）藏起来，
  /// 避免它们跟着 Hero 一起放大；转场结束再随信息栏一起淡入。
  bool _entering = true;

  /// 入场转场结束的计时器；时长与 [kViewerTransitionDuration] 一致。
  Timer? _enterTimer;

  /// 原生通道，只在退出时把亮度恢复为系统默认（-1）。
  late final NativeGallery _native;

  /// 建立控制器、id 副本与自动隐藏计时；此时 widget 参数已就绪。
  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _ids = List<String>.of(widget.ids);
    _controller = PageController(initialPage: widget.initialIndex);
    // 在 initState 里取一次并缓存：dispose 时 context 已不可靠，
    // 提前存好才能安全地恢复亮度。
    _native = context.read<NativeGallery>();
    // 撤掉全局氛围层，改由本页画在照片 / 视频之下。放到下一帧再改：
    // initState 发生在 Navigator 本轮 build 中，直接改会让上层
    // ValueListenableBuilder 在 build 期间被标记重建。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) kViewerAtmosphereSuppressed.value = true;
    });
    // 入场动画（Hero 飞行 + 路由淡入）期间先不显示舞台内部控件，
    // 飞行结束后它们再按信息栏的节奏淡入。
    _enterTimer = Timer(kViewerTransitionDuration, () {
      if (mounted) setState(() => _entering = false);
    });
    _scheduleChromeHide();
  }

  /// 退出前必须显式清理：计时器、方向与亮度都不能漏到上一个页面。
  @override
  void dispose() {
    _lastDarkStatusBar = null;
    _chromeTimer?.cancel();
    _enterTimer?.cancel();
    // 退出时把方向与亮度交还给系统
    SystemChrome.setPreferredOrientations(const <DeviceOrientation>[]);
    _native.setBrightness(-1);
    _controller.dispose();
    // 退场动画结束后恢复全局氛围层；同样放到下一帧，避免在销毁阶段
    // 直接触发上层重建。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      kViewerAtmosphereSuppressed.value = false;
    });
    super.dispose();
  }

  /// 重排自动隐藏：先取消旧计时，再重新等 3 秒。
  void _scheduleChromeHide() {
    _chromeTimer?.cancel();
    // 3 秒足够读完标题，又不会让信息栏长期压住画面。
    _chromeTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _chromeVisible) setState(() => _chromeVisible = false);
    });
  }

  /// 点屏幕切换信息栏；重新显示时顺便重新开始计时。
  void _toggleChrome() {
    setState(() => _chromeVisible = !_chromeVisible);
    if (_chromeVisible) _scheduleChromeHide();
  }

  /// 在竖屏与横屏之间切换，并锁定到对应方向。
  ///
  /// 方向是页面级设置，退出时 dispose 会交还系统；这里切换完重置计时，
  /// 让信息栏在旋转后重新可见一会儿。
  void _toggleOrientation() {
    _landscape = !_landscape;
    SystemChrome.setPreferredOrientations(
      _landscape
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const [DeviceOrientation.portraitUp],
    );
    // 空回调只为让按钮图标跟着 _landscape 重绘。
    setState(() {});
    _scheduleChromeHide();
  }

  /// 切换收藏：仓库会 notify，顶栏的心形状态随之更新。
  Future<void> _toggleFavorite(MediaItem item) async {
    final repo = context.read<GalleryRepository>();
    await repo.toggleFavorite(<String>[item.id]);
  }

  /// 导出当前项到系统相册，并提示实际落在哪个公共目录。
  ///
  /// 项目束会展开成内部所有图片，所以成功时的数量未必是 1。
  Future<void> _export(MediaItem item) async {
    // 文案在 await 之前取好：回来时页面可能已经销毁。
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    final count = await repo.exportToGallery(<String>[item.id]);
    if (!mounted) return;
    // 视频与图片在系统相册里分属不同的公共目录。
    final folder = item.isVideo ? 'Movies' : 'Pictures';
    showGallerySnack(
      context,
      count <= 0
          ? s.viewerExportFailed
          : item.isBundle
          ? s.viewerBundleExportedToGallery(item.bundleCount, folder)
          : s.viewerExportedToGallery(folder),
    );
  }

  /// 解开项目束：内部图片回到「图片」页，束本身消失。
  ///
  /// 当前项解开后就不存在了，所以提示完直接退出查看器。
  Future<void> _unpack(MediaItem item) async {
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    // 先记下数量，稍后的提示文案还要用。
    final count = item.bundleCount;
    final confirmed = await showConfirmDialog(
      context,
      title: s.viewerUnpackTitle,
      message: s.viewerUnpackMessage(count),
      confirmText: s.viewerUnpackConfirm,
    );
    if (!confirmed || !mounted) return;
    await repo.unbundle(item.id);
    if (!mounted) return;
    showGallerySnack(context, s.viewerUnpackedSnack(count));
    Navigator.of(context).maybePop();
  }

  /// 把项目束里「当前正在看」的那张图片移出项目束。
  ///
  /// 移出后这张图回到「图片」页，项目束与其余图片保持原样；如果移出的是
  /// 最后一张，项目束本身会消失，查看器顺移到下一项（或直接退出）。
  Future<void> _removeFromBundle(MediaItem bundle) async {
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    final childId =
        _bundleCurrentIds[bundle.id] ?? repo.bundleCover(bundle)?.id;
    final child = childId == null ? null : repo.itemById(childId);
    if (childId == null || child == null) {
      showGallerySnack(context, s.viewerCannotRemovePhoto);
      return;
    }
    final isLast = bundle.bundleCount <= 1;
    final confirmed = await showConfirmDialog(
      context,
      title: s.viewerRemoveTitle,
      message: isLast
          ? s.viewerRemoveLastMessage
          : s.viewerRemoveMessage(child.fileName),
      confirmText: s.viewerRemoveConfirm,
    );
    if (!confirmed || !mounted) return;
    final error = await repo.removeFromBundle(bundle.id, childId);
    if (!mounted) return;
    if (error != null) {
      showGallerySnack(context, error);
      return;
    }
    _bundleCurrentIds.remove(bundle.id);
    final stillExists = repo.itemById(bundle.id) != null;
    showGallerySnack(
      context,
      stillExists ? s.viewerRemovedOne : s.viewerRemovedLast,
    );
    if (stillExists) return;
    // 空束会被仓库删掉：把它从查看器自己的 id 列表里摘掉并顺移。
    _ids.remove(bundle.id);
    if (_ids.isEmpty) {
      Navigator.of(context).maybePop();
      return;
    }
    if (_index >= _ids.length) _index = _ids.length - 1;
    setState(() {});
    _controller.jumpToPage(_index);
    _scheduleChromeHide();
  }

  /// 删除当前项：移入最近删除（30 天内可恢复），然后留在查看器里顺移。
  Future<void> _delete(MediaItem item) async {
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    final confirmed = await showConfirmDialog(
      context,
      title: s.viewerDeleteTitle,
      message: s.viewerDeleteMessage,
      confirmText: s.delete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    // 返回值是「从系统相册删除成功」的条数；这里没传 alsoFromSystem，
    // 所以通常是 0，提示会落到下面两个分支。
    final removed = await repo.deleteItems(<String>[item.id]);
    if (!mounted) return;
    showGallerySnack(
      context,
      removed > 0
          ? s.viewerDeletedFromSystem(removed)
          : item.isBundle
          ? s.viewerDeletedBundle(item.bundleCount)
          : s.viewerDeletedSnack,
    );
    // 删除后留在查看器里：自动进入下一项；删的是最后一项则进入上一项；都删完才退出
    _ids.remove(item.id);
    if (_ids.isEmpty) {
      Navigator.of(context).maybePop();
      return;
    }
    if (_index >= _ids.length) _index = _ids.length - 1;
    setState(() {});
    _controller.jumpToPage(_index);
    _scheduleChromeHide();
  }

  /// 在回收站查看器里点「恢复」：恢复后顺移到下一项，都恢复完才退出
  Future<void> _restore(MediaItem item) async {
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    // 返回成功条数：0 说明文件已不在回收站（可能刚被过期清理）。
    final count = await repo.restoreTrash(<String>[item.id]);
    if (!mounted) return;
    showGallerySnack(
      context,
      count > 0 ? s.viewerRestored : s.viewerRestoreFailed,
    );
    // 与删除一致：能从列表里顺移就不退出查看器。
    _ids.remove(item.id);
    if (_ids.isEmpty) {
      Navigator.of(context).maybePop();
      return;
    }
    if (_index >= _ids.length) _index = _ids.length - 1;
    setState(() {});
    _controller.jumpToPage(_index);
    _scheduleChromeHide();
  }

  /// 当前顶栏「编辑」要作用在哪一项上。
  ///
  /// 普通图片 / 视频就是自己；项目束取它当前正在看的那张子图（拿不到时
  /// 退回封面第一张）。回收站入口不会调用到这里。
  MediaItem? _editTargetOf(GalleryRepository repo, MediaItem item) {
    if (!item.isBundle) return item;
    final currentId = _bundleCurrentIds[item.id];
    final current = currentId == null ? null : repo.itemById(currentId);
    return current ?? repo.bundleCover(item);
  }

  /// 生成 Hero 矩形补间：终点用整页矩形和内容比例算出的实际显示区域。
  ///
  /// 项目束的竖向流顶部会让出状态栏高度（见 BundleStage 的 ListView
  /// padding），Hero 终点必须同样下移，否则落位那一帧会整组向下跳。
  RectTween _heroRectTween(
    Rect? begin,
    Rect? end,
    MediaItem item,
    double? aspect,
  ) {
    final bundle = item.isBundle;
    return viewerHeroRectTween(
      begin,
      end,
      viewerBox: Offset.zero & MediaQuery.sizeOf(context),
      aspect: aspect,
      topAligned: bundle,
      topInset: bundle ? MediaQuery.paddingOf(context).top : 0,
    );
  }

  /// 内容在查看器里的宽高比（宽 / 高）；旧数据没有尺寸时返回 null。
  ///
  /// 项目束自身没有文件尺寸，用第一张封面的尺寸：飞行终点落在竖向流顶部
  /// 封面图的实际位置，而不是整屏。
  double? _heroAspectOf(GalleryRepository repo, MediaItem item) {
    if (item.width > 0 && item.height > 0) return item.width / item.height;
    if (item.isBundle) {
      final cover = repo.bundleCover(item);
      if (cover != null && cover.width > 0 && cover.height > 0) {
        return cover.width / cover.height;
      }
    }
    return null;
  }

  /// Hero 飞行期间用的卡片。
  ///
  /// 图片与查看器共用同一张大图（解码宽度一致，命中同一份 ImageCache；
  /// 大图没就绪前由 [ViewerImage] 先铺 480 预览）；视频用 [VideoPoster]，
  /// 384 缓存封面垫底、屏幕宽度高清抽帧就绪后 180ms 淡入（飞行中或落地后
  /// 完成都行）；项目束用封面图，并把落位后屏幕上还能看到的副图一起带上
  /// （见 [BundleFlightShuttle]）。飞行矩形由 [viewerHeroRectTween] 从格子
  /// 逐渐展开到内容真实比例，落位时和查看器显示的画面完全重合。
  ///
  /// [animation] 由 Hero 的 flightShuttleBuilder 传入，只有项目束需要：
  /// 副图要靠飞行进度决定滑出的时机。
  Widget _buildHeroShuttle(MediaItem item, {Animation<double>? animation}) {
    final repo = context.read<GalleryRepository>();
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    if (item.isBundle) {
      final cover = repo.bundleCover(item);
      if (cover != null) {
        // 与 bundle_stage 竖向流的封面解码宽度保持一致。
        final pixels = (screenWidth * dpr).clamp(480, 2400).round();
        final followers = _bundleFlightFollowers(repo, item, cover);
        if (animation != null && followers.isNotEmpty) {
          return BundleFlightShuttle(
            cover: repo.fileOf(cover),
            followers: followers,
            screenWidth: screenWidth,
            decodeWidth: pixels,
            animation: animation,
            coverErrorBuilder: (context, error, stack) =>
                MediaThumbnail(item: item, radius: 0, showBadge: false),
          );
        }
        return ViewerImage(
          file: repo.fileOf(cover),
          width: pixels,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stack) =>
              MediaThumbnail(item: item, radius: 0, showBadge: false),
        );
      }
    } else if (!item.isVideo) {
      // 与 photo_stage 的大图解码宽度保持一致，复用同一份缓存。
      final pixels = (screenWidth * dpr).clamp(600, 3200).round();
      return ViewerImage(
        file: repo.fileOf(item),
        width: pixels,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stack) =>
            MediaThumbnail(item: item, radius: 0, showBadge: false),
      );
    }
    // 视频：384 封面垫底 + 屏幕宽度高清抽帧，就绪后 180ms 淡入。
    // 与查看器里的 VideoPoster 使用同一档尺寸，ImageCache 命中即可无缝落位。
    return VideoPoster(item: item, fit: BoxFit.cover);
  }

  /// 项目束飞行卡里要带上的副图。
  ///
  /// 只取落位后屏幕上还能看到的几张（[bundleFlightFollowerRects] 负责筛选
  /// 与限张）；高度按 [viewerBundleRatio] 算，与 bundle_stage 的竖向流同
  /// 口径，落位时才能严丝合缝。封面尺寸未知时 Hero 会退回整屏落位，此时
  /// 屏内没有副图可见，直接返回空。
  List<BundleFlightFollower> _bundleFlightFollowers(
    GalleryRepository repo,
    MediaItem bundle,
    MediaItem cover,
  ) {
    if (cover.width <= 0 || cover.height <= 0) {
      return const <BundleFlightFollower>[];
    }
    final screen = MediaQuery.sizeOf(context);
    final children = repo.bundleChildren(bundle);
    final rects = bundleFlightFollowerRects(
      screenWidth: screen.width,
      screenBottom: screen.height,
      // 与 viewerHeroRectTween 的 topAligned 落点一致：封面顶部让出状态栏，
      // 高度只由屏幕宽度和封面比例决定。
      coverHeight: screen.width * viewerBundleRatio(cover),
      topInset: MediaQuery.paddingOf(context).top,
      ratios: <double>[
        for (final child in children.skip(1)) viewerBundleRatio(child),
      ],
    );
    return <BundleFlightFollower>[
      for (var i = 0; i < rects.length; i++)
        BundleFlightFollower(
          file: repo.fileOf(children[i + 1]),
          height: rects[i].height,
        ),
    ];
  }

  /// 打开编辑页；保存成功后由编辑页通过轻提示反馈结果。
  Future<void> _openEditor(GalleryRepository repo, MediaItem item) async {
    final s = AppStrings.of(context);
    final target = _editTargetOf(repo, item);
    if (target == null) {
      showGallerySnack(context, s.viewerCannotEdit);
      return;
    }
    // 编辑期间暂停顶栏自动隐藏，回来后再重新计时。
    _chromeTimer?.cancel();
    final result = await Navigator.of(context).push<MediaEditorResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => target.isVideo
            ? VideoEditorPage(item: target)
            : ImageEditorPage(
                item: target,
                // 反查父束而不是只看 bundleId：旧数据可能还指向已删除的
                // 旧束，直接判空会让「另存」文案与实际保存位置不一致。
                insideBundle: repo.parentBundleOf(target.id) != null,
              ),
      ),
    );
    if (!mounted) return;
    // 编辑页把状态栏图标设成了白色；清掉缓存，让本页下一帧重新按主题下发，
    // 避免回到浅色查看器时图标还是白的。
    _lastDarkStatusBar = null;
    if (result != null) showGallerySnack(context, result.message);
    _scheduleChromeHide();
  }

  /// 弹出详细信息面板；项目束没有独立文件，改用内部图片数说明。
  void _showInfo(MediaItem item) {
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => ViewerInfoSheet(
        item: item,
        // 项目束没有独立文件，展示内部图片数量更有意义
        path: item.isBundle
            ? s.viewerBundleInfoPath(item.bundleCount)
            : repo.fileOf(item).path,
      ),
    );
  }

  /// 把 id 解析成 MediaItem，并装配当前页对应的 stage。
  ///
  /// 两种来源都会跳过已删除 / 过期清理的 id：资料库走批量解析（itemsByIds
  /// 一次建表），回收站逐项查找；少几项也不该让查看器崩掉。
  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    // watch：收藏、删除、恢复都会即时反映到这一页。
    final repo = context.watch<GalleryRepository>();
    // 同一个壳，两种解析来源。
    final fromTrash = widget.source == ViewerSource.trash;
    // 两种来源都用批量解析：查看器带着整份列表的 id 打开，逐项 itemById /
    // trashItemById 是 O(id 数 × 列表长度) 的线性扫描，大库第一帧会明显卡顿。
    final items = fromTrash
        ? repo.trashItemsByIds(_ids)
        : repo.itemsByIds(_ids);

    // 全都被删光（例如在别处清空了回收站）：给一个能返回的空壳。
    if (items.isEmpty) {
      return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
        ),
        body: Center(
          child: Text(
            s.viewerContentsDeleted,
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      );
    }

    // _ids 变短后 _index 可能越界，clamp 到最后一页继续看。
    final index = _index.clamp(0, items.length - 1);
    final item = items[index];
    // 当前页的检索分数；只有从 AI 结果进入时才非空。
    final score = widget.scores?[item.id];
    // 回收站不提供编辑；项目束取当前正在看的子图。
    final editTarget = fromTrash ? null : _editTargetOf(repo, item);
    // 浅色主题 + 控制条可见时整页转白（自动隐藏后回到黑色）
    final lightChrome =
        Theme.of(context).brightness == Brightness.light && _chromeVisible;
    // 每帧都调，但内部会去重，真正下发的次数很少。
    _syncSystemUi(lightChrome);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // 与 _syncSystemUi 双保险：个别机型只认其中一种。
      value: Theme.of(context).brightness == Brightness.light && _chromeVisible
          ? SystemUiOverlayStyle.dark
          : SystemUiOverlayStyle.light,
      child: Scaffold(
        // 底色交给下面那层 AnimatedContainer，切换黑白时才有过渡
        backgroundColor: Colors.transparent,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: AnimatedContainer(
                // 240ms 比信息栏淡出稍慢，黑白切换不抢注意力。
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOut,
                color: lightChrome ? Colors.white : Colors.black,
              ),
            ),
            // 氛围层放在底色之上、内容之下：照片 / 视频正常挡住粒子，
            // 画面外的空白背景仍然能看到飘雪、月光或雨幕。
            // 全局氛围层在进入本页时已经让位，这里用的是同一套参数。
            Positioned.fill(
              child: ThemeAtmosphere(
                repository: repo,
                child: const SizedBox.expand(),
              ),
            ),
            // 双指缩放或拖视频进度时锁住翻页，避免手势被 PageView 抢走。
            ListenableBuilder(
              listenable: Listenable.merge(<Listenable>[
                kViewerBottomLock,
                kPinchLock,
              ]),
              builder: (context, child) => PageView.builder(
                controller: _controller,
                physics: (kViewerBottomLock.value || kPinchLock.value)
                    ? const NeverScrollableScrollPhysics()
                    : const BouncingScrollPhysics(),
                itemCount: items.length,
                // 换页后重置隐藏计时，新的一页重新露一下标题栏。
                onPageChanged: (value) {
                  // 播放状态随翻页延续：翻页前的视频还在播、目标页也是
                  // 视频时，让目标页从开头自动播放；从照片翻过来或原本
                  // 已暂停则保持暂停（视频默认仍不自动播放）。
                  // fromId 还要在当前列表里：删除/恢复后的顺移会换页，
                  // 那不是「用户划走」，不该把播放状态带过去。
                  final fromId = items[index].id;
                  final to = value >= 0 && value < items.length
                      ? items[value]
                      : null;
                  final carry =
                      to != null &&
                      to.isVideo &&
                      _ids.contains(fromId) &&
                      _playingIds.contains(fromId);
                  setState(() {
                    _index = value;
                    _autoPlayId = carry ? to.id : null;
                  });
                  _scheduleChromeHide();
                },
                // 三种内容各用各的 stage：项目束可重排、视频带手势、
                // 图片可缩放，外壳不关心它们内部怎么画。
                itemBuilder: (context, i) {
                  final current = items[i];
                  // 智能整理里同一项可能出现在多个组：被点的那一格用传进来的
                  // 唯一 tag，其它页仍按条目 id（没有对应源格子就不飞行）。
                  final heroTag =
                      widget.heroTag != null && current.id == widget.heroItemId
                      ? widget.heroTag!
                      : viewerHeroTag(
                          widget.heroScope ??
                              'standalone-${identityHashCode(this)}',
                          current.id,
                        );
                  // 飞行终点对齐查看器里的实际显示区域：图片/视频画面、
                  // 项目束顶部封面。尺寸未知时 aspect 为 null，回退全屏落位。
                  final heroAspect = _heroAspectOf(repo, current);
                  if (current.isBundle) {
                    // Hero：从网格格子飞到封面实际位置；查看器构建时项目束
                    // 内部的首图也开始解码，飞行结束正好接上（或走 180ms 淡入）。
                    return Hero(
                      tag: heroTag,
                      createRectTween: (begin, end) =>
                          _heroRectTween(begin, end, current, heroAspect),
                      flightShuttleBuilder: (
                        context,
                        animation,
                        direction,
                        from,
                        to,
                      ) => _buildHeroShuttle(current, animation: animation),
                      child: BundleStage(
                        bundle: current,
                        // 从项目束视图页进入时定位到点中的子图
                        initialChildId: widget.initialBundleChildId,
                        // 入场飞行期间先不显示底部缩略图条
                        chromeVisible: _chromeVisible && !_entering,
                        // 只暂停自动隐藏计时，不在「按下」时强行把信息栏叫出来。
                        //
                        // BundleStage 外层 Listener 在手指按下时就会上报 true，
                        // 紧接着 onTap 又会切换一次信息栏。如果这里顺手把
                        // _chromeVisible 设为 true，两次判定会互相抵消：信息栏
                        // 隐藏后点图片，永远只能闪一下又消失，顶栏的「详细信息」
                        // 再也打不开。
                        onReorderDragChanged: (dragging) {
                          if (dragging) {
                            _chromeTimer?.cancel();
                          } else {
                            _scheduleChromeHide();
                          }
                        },
                        // 记住「当前看的是哪张」，顶栏编辑按钮据此定位
                        onCurrentChanged: (childId) {
                          if (!mounted) return;
                          if (_bundleCurrentIds[current.id] == childId) return;
                          setState(
                            () => _bundleCurrentIds[current.id] = childId,
                          );
                        },
                        lightChrome: lightChrome,
                        onToggleChrome: _toggleChrome,
                      ),
                    );
                  }
                  if (current.isVideo) {
                    return Hero(
                      tag: heroTag,
                      createRectTween: (begin, end) =>
                          _heroRectTween(begin, end, current, heroAspect),
                      flightShuttleBuilder: (
                        context,
                        animation,
                        direction,
                        from,
                        to,
                      ) => _buildHeroShuttle(current, animation: animation),
                      child: VideoStage(
                        // 覆盖保存会换 relativePath；用 key 强制新建播放器，
                        // 否则旧 controller 还抓着已经被删除的旧文件。
                        key: ValueKey<String>(
                          '${current.id}:${current.relativePath}',
                        ),
                        item: current,
                        // 只有可见页为 true；划走后 VideoStage 会暂停，
                        // 不会在后台继续出声。
                        active: i == index,
                        // 翻页瞬间由上一页的播放状态决定，见 onPageChanged。
                        autoPlay: current.id == _autoPlayId,
                        // 记录播放状态供翻页时读取；只改集合、不重建。
                        onPlayingChanged: (playing) {
                          if (playing) {
                            _playingIds.add(current.id);
                          } else {
                            _playingIds.remove(current.id);
                          }
                        },
                        // 入场飞行期间先不显示播放按钮 / 进度条
                        chromeVisible: _chromeVisible && !_entering,
                        lightChrome: lightChrome,
                        onToggleChrome: _toggleChrome,
                      ),
                    );
                  }
                  return Hero(
                    tag: heroTag,
                    createRectTween: (begin, end) =>
                        _heroRectTween(begin, end, current, heroAspect),
                    flightShuttleBuilder: (
                      context,
                      animation,
                      direction,
                      from,
                      to,
                    ) => _buildHeroShuttle(current, animation: animation),
                    child: PhotoStage(
                      // 同上：编辑覆盖后重置缩放，直接看到新图。
                      key: ValueKey<String>(
                        '${current.id}:${current.relativePath}',
                      ),
                      item: current,
                      onToggleChrome: _toggleChrome,
                    ),
                  );
                },
              ),
            ),
            // 相似度：画面左下角常驻（不跟信息栏一起隐藏），翻页后
            // 自动换成当前项的分数。控制条可见时抬高，避免压在视频
            // 进度条 / 项目束缩略图栏上；隐藏后落回画面左下角。
            if (score != null)
              AnimatedPositioned(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                left: 16,
                bottom:
                    MediaQuery.paddingOf(context).bottom +
                    (_chromeVisible ? 104 : 14),
                child: IgnorePointer(
                  child: Text(
                    s.viewerSimilarity(formatSimilarity(score)),
                    style: TextStyle(
                      // 黑色、不加粗：与缩略图左下角的分数保持一致；
                      // 白色阴影让它压在深色画面上也能读出来。
                      color: Colors.black,
                      // 14 比缩略图基准（12）再大一档：全屏画面上距离更远，
                      // 分数是进入查看器时的主要上下文。
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                      height: 1.0,
                      shadows: <Shadow>[
                        Shadow(
                          color: Colors.white.withValues(alpha: 0.85),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            // 顶部信息栏：自动隐藏，点屏幕再出现
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              // 隐藏时连点击一起忽略，透明标题栏不能挡住画面手势。
              child: IgnorePointer(
                ignoring: !_chromeVisible,
                child: AnimatedOpacity(
                  opacity: _chromeVisible ? 1 : 0,
                  // 220ms 比背景切换稍快，收起时更利落。
                  duration: const Duration(milliseconds: 220),
                  child: ViewerTopBar(
                    item: item,
                    lightChrome: lightChrome,
                    // 页码按解析后的列表算，删除后分母立刻更新。
                    position: '${index + 1} / ${items.length}',
                    onFavorite: () => _toggleFavorite(item),
                    onExport: () => _export(item),
                    onDelete: () => _delete(item),
                    onInfo: () => _showInfo(item),
                    trashMode: fromTrash,
                    onRestore: fromTrash ? () => _restore(item) : null,
                    onUnpack: item.isBundle && !fromTrash
                        ? () => _unpack(item)
                        : null,
                    // 当前子图来自 BundleStage 的实时回调；刚进入时还没
                    // 回调就用封面兜底，保证菜单不会因为时序而缺席。
                    onRemoveFromBundle:
                        item.isBundle && !fromTrash && editTarget != null
                        ? () => _removeFromBundle(item)
                        : null,
                    onEdit: editTarget == null
                        ? null
                        : () => _openEditor(repo, item),
                    landscape: _landscape,
                    onRotate: fromTrash ? null : _toggleOrientation,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
