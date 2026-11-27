// 「相册」页：网格列出所有相册（含「收藏」「未分类」两个虚拟分组），
// 负责新建、重命名、改封面、删除，以及长按拖动调整卡片顺序。
// 与其它页面的关系：由 HomeShell 作为第二个 Tab 常驻；点任意卡片都 push
// AlbumDetailPage，并用 CollectionRef 区分真实相册 / 收藏 / 未分类。
//
// 设计取舍：排序模式没有用 Draggable/Overlay，而是自己在 Stack 里按行列
// 坐标摆放卡片（见 _buildMoveSliver）——拖动中的卡片要能自由跟手，其余
// 卡片要平滑让位，且松手前不能写仓库，官方组件凑不齐这几点。
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/collection_ref.dart';
import '../models/media_item.dart';
import '../services/gallery_repository.dart';
import '../utils/album_card_layout.dart';
import '../utils/app_state.dart';
import '../utils/column_morph.dart';
import '../utils/layout_probe.dart';
import '../utils/formatters.dart';
import '../utils/pinch_columns.dart';
import '../widgets/ai/ai_card_flight.dart';
import '../widgets/ai/ai_feature_card.dart';
import '../widgets/background_editor.dart';
import '../widgets/cover_picker.dart';
import '../widgets/dialogs.dart';
import '../widgets/gallery_search_box.dart';
import '../widgets/page_chrome.dart';
import '../widgets/scroll_rail.dart';
import '../widgets/snack.dart';
import '../widgets/stamp_clipper.dart';
import 'album_detail_page.dart';
import 'gallery_search_page.dart';

/// 封面下方的间距；和 [_albumCaptionBlock] 一起固定，不随列数缩放。
const double _captionGap = 7;

/// 网格给底部文字预留的高度。
///
/// 标题 14.5 / 副标题 11.5 固定字号，加上「更多」图标、行距与
/// [_captionGap] 后实际约 44.3；留 46 是为了最后 1~2px 的呼吸。
/// 以前这块高度会随列数缩小，现在文字不再缩，高度也必须保持常量，
/// 否则 4 列时标题会被裁掉。
const double _albumCaptionBlock = 46;

/// 列表底部留白：与图片页 MediaGridView 的默认 bottomPadding（120）一致，
/// 两页滚到底时最后一行到屏幕底边留出同样的呼吸空间。
const double _gridBottomPadding = 120;

/// 线性插值；照片按压动画里插值位置 / 尺寸 / 角度用。
double _mix(double from, double to, double t) => from + (to - from) * t;

/// 按卡片自己的图片数量设置截取照片；至少 1 张（封面），最多 13 张。
List<MediaItem> _limitCardPhotos(int limit, Iterable<MediaItem> photos) {
  final count = limit.clamp(
    GalleryRepository.minAlbumCardPhotos,
    GalleryRepository.maxAlbumCardPhotos,
  );
  return photos.take(count).toList(growable: false);
}

/// 收藏 / 未分类卡片的照片栈：自定义封面排在最前，再按分组原顺序补齐。
///
/// 真实相册的照片栈由 [GalleryRepository.albumCardPhotos] 负责；虚拟分组
/// 没有 Album 实体，封面 id 存在仓库的虚拟封面表里，这里统一换算成
/// 「封面在前、最多 N 张」的列表，卡片和照片样式就能共用同一份数据。
List<MediaItem> _virtualCardPhotos(
  GalleryRepository repo,
  String cardKey,
  List<MediaItem> items,
) {
  if (items.isEmpty) return const <MediaItem>[];
  final ordered = List<MediaItem>.of(items);
  final coverId = repo.cardCoverItemIdFor(cardKey);
  if (coverId != null) {
    final index = ordered.indexWhere((item) => item.id == coverId);
    // 封面项可能已不在分组里（取消收藏 / 加入相册）：找不到就退回第一项
    if (index > 0) ordered.insert(0, ordered.removeAt(index));
  }
  return _limitCardPhotos(repo.cardPhotoCountFor(cardKey), ordered);
}

/// 「相册」页：相册的新建、重命名、删除、拖动排序，以及进入相册
class AlbumsPage extends StatefulWidget {
  const AlbumsPage({super.key});

  @override
  State<AlbumsPage> createState() => _AlbumsPageState();
}

/// 页面状态分两块：常规浏览（几乎无状态）与排序模式（自绘拖拽）。
/// 相册数据全部来自 GalleryRepository，这里只存「正在拖谁」这类瞬时状态。
class _AlbumsPageState extends State<AlbumsPage> with TickerProviderStateMixin {
  /// 拖动排序模式
  bool _reordering = false;

  /// 移动模式下的自绘拖拽状态（不再使用 Draggable/Overlay）
  /// 拖拽期间的顺序副本：拖动中只改这里，松手才通过 setCardOrder 落库。
  List<_AlbumEntry> _moveEntries = const <_AlbumEntry>[];

  /// 拖拽层 Stack 的 key：把全局指针坐标换算成拖拽层内的局部坐标。
  final GlobalKey _moveStackKey = GlobalKey();

  /// 当前按在页面上的手指数。
  ///
  /// 卡片用它取消按压缩放：第二根手指一落下就收回正在展开的照片层，
  /// 不用等捏合真正越过 2% 阈值，双指操作期间不会白跑动画。
  final ValueNotifier<int> _activePointers = ValueNotifier<int>(0);

  /// 正在被拖动的卡片 key；null 表示当前没有拖动。
  String? _movingKey;

  /// 交换模式下手指指向的目标卡片：拖动中只高亮，松手才互换。
  String? _hoverKey;

  /// 手指在拖拽层坐标系里的位置，被拖动的卡片据此跟手。
  Offset? _movingPointer;

  /// 双指缩放列数时记录起始列数
  /// 起始列数由 PinchColumnGesture 内部记录，页面这边不需要再保存。

  /// 本次手势是否出现过第二根手指。
  ///
  /// 卡片里的长按计时器不会因第二指落下自动取消，所以要一直压制到所有
  /// 手指抬起（而不是只看「此刻是否还有两根」），否则抬起第二指之后
  /// 残余的长按仍会在 500ms 到点时弹出菜单。
  bool _hadPinch = false;

  /// 双指捏合改相册卡片列数（第二指落下即锁定滚动）
  /// 上下限用仓库的「相册专用」常量（1~4），和相册内页的 2~16 是两套。
  late final PinchColumnGesture _pinch = PinchColumnGesture(
    current: () => context.read<GalleryRepository>().albumColumns,
    // setAlbumColumns 会 clamp、通知监听者并持久化，这里不用再判断是否变化
    apply: (columns) =>
        context.read<GalleryRepository>().setAlbumColumns(columns),
    min: GalleryRepository.minAlbumColumns,
    max: GalleryRepository.maxAlbumColumns,
  );

  /// 同时给 CustomScrollView 与右侧 ScrollRail 用：共享控制器两者才能联动。
  final ScrollController _scrollController = ScrollController();

  /// 标题栏折叠进度（0~1）：由滚动偏移换算，只驱动标题文字的透明度。
  double _collapse = 0;

  // ---------------- AI 功能卡收起 / 展开飞行 ----------------

  /// AI 卡片飞行进度：0 = 卡片在位，1 = 已收进标题栏图标。
  ///
  /// 收起 forward、展开 reverse；中途再点图标只改播放方向，不重新起一段。
  late final AnimationController _aiFlight;

  /// 标题栏 AI 图标的轻弹 + 微光，卡片到达 / 离开图标时各播一次。
  late final AnimationController _aiPulse;

  /// 卡片与图标的几何探针：飞行起点 / 终点都从这两个盒子实时量。
  final GlobalKey _aiCardKey = GlobalKey();
  final GlobalKey _aiToggleKey = GlobalKey();

  /// 飞行期间挂在根 Overlay 上的卡片副本；结束或反向落回时移除。
  OverlayEntry? _aiFlightEntry;

  /// 本次飞行的卡片矩形与图标中心；反向时不重新量，路径保持稳定。
  Rect? _aiFlightRect;
  Offset? _aiIconCenter;

  /// 飞行副本是否在场：为 true 时真卡隐藏，布局槽按 [_aiFlight] 收放。
  bool _aiFlying = false;

  /// 本次飞行的目标；true = 收起，false = 展开。中途反向只翻转它。
  bool _aiFlightTargetHidden = false;

  /// 展开时是否已排队「等卡片完成一帧布局再起飞」的回调。
  ///
  /// 卡片重新插回树上之前量不到位置，只能等下一帧；这一帧里的重复点击
  /// 直接忽略，避免同时起两段飞行。
  bool _aiShowPending = false;

  /// 列数切换动画：显示值可以带小数，卡片在相邻两套列布局之间逐格滑动。
  ///
  /// 初值取首帧仓库值；之后每次 build 把仓库里的目标列数交给控制器，
  /// 连续捏合时从当前显示值接着补，不会跳回上一列。
  late final ColumnMorphController _columnMorph;

  @override
  void initState() {
    super.initState();
    // 折叠量交给监听器算，避免每滚一像素就重建整个页面
    _scrollController.addListener(_onScrollChanged);
    final repo = context.read<GalleryRepository>();
    _columnMorph = ColumnMorphController(
      vsync: this,
      initialColumns: repo.albumColumns,
    );
    // 飞行进度初值与仓库对齐：上次是收起状态的话，卡片本来就不在布局里，
    // 槽位必须从 0 高度开始，展开时才不会先满高再闪一下。
    _aiFlight = AnimationController(
      vsync: this,
      duration: kAiCardFlightDuration,
      value: repo.aiCardVisible ? 0 : 1,
    )..addStatusListener(_onAiFlightStatus);
    _aiPulse = AnimationController(vsync: this, duration: kAiCardPulseDuration);
  }

  @override
  void dispose() {
    // 先摘监听再销毁控制器：顺序反了会在销毁过程中收到滚动回调
    _scrollController.removeListener(_onScrollChanged);
    // 只销毁自己 new 出来的控制器；ScrollRail 只是借用，不负责它的生命周期
    _scrollController.dispose();
    _columnMorph.dispose();
    _activePointers.dispose();
    // Overlay 副本不归任何页面元素管，页面销毁时必须自己摘掉
    _removeAiFlightEntry();
    _aiFlight
      ..removeStatusListener(_onAiFlightStatus)
      ..dispose();
    _aiPulse.dispose();
    super.dispose();
  }

  /// 把滚动位置折算成 0~1 的折叠量：前 90px 内线性收起标题。
  ///
  /// 阈值与死区在 [collapseProgress] / [collapseChanged] 里统一定义，
  /// 与图片页、相册内页保持一致，几页的顶栏收放手感才相同。
  void _onScrollChanged() {
    if (!_scrollController.hasClients) return;
    final next = collapseProgress(_scrollController.offset);
    if (!collapseChanged(_collapse, next)) return;
    setState(() => _collapse = next);
  }

  /// 新建相册：弹输入框 → 写仓库 → 用仓库返回的名字提示。
  ///
  /// 重名时仓库会自动改成「旅行 (2)」，所以提示语要用返回的 album.name，
  /// 不能直接用用户输入的 name。
  Future<void> _createAlbum(BuildContext context) async {
    final repo = context.read<GalleryRepository>();
    // 文案在 await 之前取好：回来时页面可能已销毁或语言已切换
    final s = AppStrings.of(context);
    final name = await showTextInputDialog(
      context,
      title: s.albumCreateTitle,
      hint: s.albumNameHint,
    );
    // 取消对话框时返回 null，此时不留空相册
    if (name == null) return;
    final album = await repo.createAlbum(name);
    // await 期间页面可能已被 pop，再用 context 取 Messenger 会抛异常
    if (!context.mounted) return;
    showGallerySnack(context, s.albumCreated(album.name));
  }

  /// 卡片长按菜单：每张卡片都能选自己的样式、文字位置与封面 / 背景；
  /// 真实相册另有重命名 / 删除。
  ///
  /// 样式与文字位置只写回当前这张卡片，其余卡片保持原样。
  Future<void> _showCardActions(BuildContext context, _AlbumEntry entry) async {
    final repo = context.read<GalleryRepository>();
    // 整个菜单与后续提示共用同一份文案：await 之后页面可能已切走
    final s = AppStrings.of(context);
    final hasCover = repo.cardCoverItemIdFor(entry.cardKey) != null;
    final background = repo.cardBackgroundSetting(entry.cardKey);
    final result = await showAlbumActionsSheet(
      context,
      title: entry.title,
      count: entry.count,
      album: entry.album,
      currentStyle: repo.cardStyleFor(entry.cardKey),
      currentTextAlign: repo.cardTextAlignFor(entry.cardKey),
      currentPhotoCount: repo.cardPhotoCountFor(entry.cardKey),
      coverSubtitle: hasCover ? s.albumCoverCustom : s.albumCoverAuto,
      backgroundSubtitle: background == null
          ? s.albumBackgroundTheme
          : s.albumBackgroundSet,
      currentBackground: background,
    );
    // result 为 null：点在遮罩上关掉了弹层
    if (result == null || !context.mounted) return;

    final nextStyle = result.style;
    if (nextStyle != null) {
      // 选中当前样式时仓库会直接返回，不写盘也不弹提示
      if (nextStyle == repo.cardStyleFor(entry.cardKey)) return;
      await repo.setAlbumCardStyleFor(entry.cardKey, nextStyle);
      if (!context.mounted) return;
      return;
    }

    final nextAlign = result.textAlign;
    if (nextAlign != null) {
      if (nextAlign == repo.cardTextAlignFor(entry.cardKey)) return;
      await repo.setAlbumCardTextAlignFor(entry.cardKey, nextAlign);
      if (!context.mounted) return;
      return;
    }

    final nextPhotoCount = result.photoCount;
    if (nextPhotoCount != null) {
      if (nextPhotoCount == repo.cardPhotoCountFor(entry.cardKey)) return;
      await repo.setAlbumCardPhotoCountFor(entry.cardKey, nextPhotoCount);
      if (!context.mounted) return;
      return;
    }

    final action = result.action;
    if (action == null) return;

    if (action == 'cover') {
      // 候选集统一从集合入口取：真实相册、收藏、未分类各取自己的内容，
      // 封面不会指到集合外面去。
      final items = repo.itemsOfCollection(entry.collection);
      // 空分组没有可选的封面，先提示再返回
      if (items.isEmpty) {
        showGallerySnack(context, s.albumEmptyCollection);
        return;
      }
      final pick = await showCoverPickerSheet(
        context,
        albumTitle: entry.title,
        items: items,
        currentItemId: repo.cardCoverItemIdFor(entry.cardKey),
      );
      // 取消与「恢复默认」要分开：cancelled 什么都不改，
      // itemId 为 null 才是把封面恢复成「最新一项」
      if (pick.cancelled || !context.mounted) return;
      await repo.setCardCover(entry.cardKey, pick.itemId);
      if (!context.mounted) return;
      return;
    }

    if (action == 'background') {
      final result = await showBackgroundEditor(
        context,
        title: s.albumBackgroundEditorTitle(
          entry.album == null ? entry.title : s.albumQuotedName(entry.title),
        ),
        initial: repo.cardBackgroundSetting(entry.cardKey),
      );
      if (!context.mounted || result.cancelled) return;
      await repo.setCardBackgroundSetting(
        entry.cardKey,
        result.cleared ? null : result.setting,
      );
      if (!context.mounted) return;
      final quoted = s.albumQuotedName(entry.title);
      showGallerySnack(
        context,
        result.cleared
            ? s.albumBackgroundCleared(quoted)
            : s.albumBackgroundUpdated(quoted),
      );
      return;
    }

    // 重命名 / 删除只对真实相册开放
    final album = entry.album;
    if (album == null) return;

    if (action == 'rename') {
      final name = await showTextInputDialog(
        context,
        title: s.albumRenameTitle,
        initialValue: album.name,
      );
      if (name == null) return;
      // 仓库内部会 trim，并对空名/同名直接返回，这里不用重复校验
      await repo.renameAlbum(album.id, name);
      return;
    }

    // 剩下的只可能是 'delete'：删除相册不动媒体文件，提示文案照实说明
    final confirmed = await showConfirmDialog(
      context,
      title: s.albumDeleteTitle,
      message: s.albumDeleteConfirmMessage(album.name, album.count),
      confirmText: s.delete,
      destructive: true,
    );
    if (!confirmed) return;
    await repo.deleteAlbum(album.id);
    if (!context.mounted) return;
    showGallerySnack(context, s.albumDeletedSnack(album.name));
  }

  /// 指针按下：转给捏合控制器，并记录本次手势是否已出现第二根手指。
  void _onPagePointerDown(PointerDownEvent event) {
    _activePointers.value++;
    _pinch.down(event);
    if (_pinch.pointerCount > 1) _hadPinch = true;
  }

  /// 指针抬起 / 取消：所有手指都离开后才复位双指标记。
  void _onPagePointerEnd(PointerEvent event) {
    if (_activePointers.value > 0) _activePointers.value--;
    _pinch.up(event);
    if (_pinch.pointerCount == 0) _hadPinch = false;
  }

  /// 卡片长按菜单的统一入口：双指操作期间吞掉弹菜单与震动。
  ///
  /// 第二根手指落下后，卡片里 GestureDetector 的长按计时器并不会自动
  /// 取消，500ms 到点仍会回调；这里在真正弹出前再检查一次指针状态，
  /// 本次手势出现过两根手指、或捏合锁已经生效，就不弹菜单也不震动。
  void _handleCardMenu(BuildContext context, _AlbumEntry entry) {
    if (_hadPinch || _pinch.active || kPinchLock.value) return;
    // 中等强度震动：确认「菜单已唤起」，又不至于打扰
    HapticFeedback.mediumImpact();
    _showCardActions(context, entry);
  }

  /// 点卡片：真实相册、收藏、未分类都进入同一个集合详情页。
  ///
  /// 用整页 push 而不是切 Tab：详情页有自己的 AppBar、选择态和排序模式，
  /// 返回时还能回到本页原来的滚动位置。
  void _openEntry(BuildContext context, _AlbumEntry entry) {
    // 不 await 返回的 Future：详情页的所有改动都通过仓库通知回本页
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => AlbumDetailPage(collection: entry.collection),
      ),
    );
  }

  /// 点顶部搜索栏：进入独立搜索页。
  ///
  /// 相册页这里只是入口，不持有输入框与检索状态；真正的搜索框、胶囊栏和
  /// 结果网格都在 GallerySearchPage 里，返回后仍停在相册页原来的位置。
  void _openSearch(BuildContext context) {
    // 自定义转场：搜索页从顶部向下揭开，搜索框由 Hero 从本页入口
    // 上移 + 缩小飞进标题栏，退出时完全镜像。
    Navigator.of(context).push(gallerySearchRoute());
  }

  // ---------------- AI 功能卡收起 / 展开飞行 ----------------

  /// 系统要求减少动画时不做飞行，直接切换状态。
  bool get _reduceMotionEnabled =>
      MediaQuery.maybeOf(context)?.disableAnimations ?? false;

  /// 标题栏 AI 图标点击：飞行中反向，否则按仓库状态收起 / 展开。
  void _onAiTogglePressed() {
    final repo = context.read<GalleryRepository>();
    if (_aiFlying) {
      // 飞行途中再点：把当前这段往回放。收起中再点 = 取消收起，
      // 展开中再点 = 重新收起；路径与副本都沿用，不会跳位置。
      final hide = !_aiFlightTargetHidden;
      setState(() => _aiFlightTargetHidden = hide);
      if (hide) {
        _aiFlight.forward();
      } else {
        _aiFlight.reverse();
      }
      return;
    }
    if (_aiShowPending) return;
    if (repo.aiCardVisible) {
      _hideAiCard(repo);
    } else {
      _showAiCard(repo);
    }
  }

  /// 收起：卡片副本飞向图标，布局槽同步收窄，下方网格实时上移。
  ///
  /// 仓库的可见状态特意留到动画结束才写：这样图标在飞行期间保持实心，
  /// 卡片真正到站时才变空心，并配合一次轻弹 + 微光。
  void _hideAiCard(GalleryRepository repo) {
    final rect = safeGlobalRect(_aiCardKey);
    final iconRect = safeGlobalRect(_aiToggleKey);
    // 卡片不在树上（滚出缓存区）/ 路由过渡中量不到 / 系统要求减少动画：
    // 直接写状态。动画只是表现层，不能挡住开关本身。
    if (rect == null || iconRect == null || _reduceMotionEnabled) {
      repo.setAiCardVisible(false);
      return;
    }
    _aiFlight.stop();
    _aiFlight.value = 0;
    _beginAiFlight(rect: rect, iconCenter: iconRect.center, hide: true);
  }

  /// 展开：卡片先以 0 高度回到布局，再让副本从图标处飞回来并撑开。
  ///
  /// 仓库立刻写 true：图标马上变成实心并轻弹；但真卡在飞行期间是透明的，
  /// 副本落位那一帧才显形，所以看不到「原位一张、空中一张」的重影。
  void _showAiCard(GalleryRepository repo) {
    // 先把进度放到「完全隐藏」：卡片这一帧刚插回树上，槽位应从 0 开始长，
    // 否则会先以满高出现一帧，网格先跳下去再被动画拉回来。
    _aiFlight.stop();
    _aiFlight.value = 1;
    repo.setAiCardVisible(true);
    if (_reduceMotionEnabled) {
      _aiFlight.value = 0;
      return;
    }
    _pulseAiIcon();
    _aiShowPending = true;
    setState(() {});
    // 卡片要经过一次布局才有可靠的屏幕矩形；等这一帧结束再起飞。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_aiShowPending) return;
      _aiShowPending = false;
      final rect = safeGlobalRect(_aiCardKey);
      final iconRect = safeGlobalRect(_aiToggleKey);
      if (rect == null || iconRect == null) {
        // 量不到就收尾成「直接显示」，功能不能被动画卡住。
        _aiFlight.value = 0;
        setState(() {});
        return;
      }
      _beginAiFlight(rect: rect, iconCenter: iconRect.center, hide: false);
    });
  }

  /// 量好位置后统一起飞：插入 Overlay 副本，真卡随即隐藏。
  void _beginAiFlight({
    required Rect rect,
    required Offset iconCenter,
    required bool hide,
  }) {
    _aiFlightRect = rect;
    _aiIconCenter = iconCenter;
    _aiFlightTargetHidden = hide;
    _insertAiFlightEntry();
    setState(() => _aiFlying = true);
    if (hide) {
      _aiFlight.forward(from: 0);
    } else {
      _aiFlight.reverse(from: 1);
    }
  }

  /// 飞行到两端：收起完成时落库并触发图标反馈，展开完成时只收尾。
  void _onAiFlightStatus(AnimationStatus status) {
    if (!_aiFlying) return;
    if (status == AnimationStatus.completed) {
      // 到站收起：图标此刻才从实心变空心，并轻弹一下表示「收好了」
      if (_aiFlightTargetHidden) {
        context.read<GalleryRepository>().setAiCardVisible(false);
        _pulseAiIcon();
      }
      _finishAiFlight();
    } else if (status == AnimationStatus.dismissed) {
      // 回到卡片原位：展开完成，或收起被中途取消
      _finishAiFlight();
    }
  }

  /// 移除副本、恢复真卡，复位飞行临时状态。
  void _finishAiFlight() {
    _removeAiFlightEntry();
    setState(() {
      _aiFlying = false;
      _aiFlightRect = null;
      _aiIconCenter = null;
    });
  }

  /// 插入根 Overlay：副本要飞过透明标题栏，不能留在列表的裁剪区里。
  void _insertAiFlightEntry() {
    final rect = _aiFlightRect;
    final iconCenter = _aiIconCenter;
    if (rect == null || iconCenter == null) return;
    _removeAiFlightEntry();
    // 副本挂在根 Overlay 上，不在页面 Material 的 DefaultTextStyle 之下。
    // 不补这一层，文字会按兜底样式排版：行高 / 字距与真卡不同，起飞和
    // 落位时会看到一次文字突变，宽度差还可能让标题行出现黄色溢出条。
    final cardContext = _aiCardKey.currentContext;
    final textStyle = cardContext == null
        ? DefaultTextStyle.fallback().style
        : DefaultTextStyle.of(cardContext).style;
    final entry = OverlayEntry(
      builder: (_) => DefaultTextStyle(
        style: textStyle,
        child: AiCardFlightLayer(
          hidden: _aiFlight,
          cardRect: rect,
          iconCenter: iconCenter,
          child: const AiFeatureCard(replica: true),
        ),
      ),
    );
    _aiFlightEntry = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  /// 摘掉飞行副本；Overlay 已随整棵树销毁时安静跳过。
  void _removeAiFlightEntry() {
    final entry = _aiFlightEntry;
    _aiFlightEntry = null;
    if (entry == null) return;
    if (entry.mounted) entry.remove();
  }

  /// 标题栏图标轻弹 + 微光；减少动画时完全跳过。
  void _pulseAiIcon() {
    if (_reduceMotionEnabled) return;
    _aiPulse.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    // watch：相册增删、封面与卡片顺序变化都会通知到这里，整页重建
    final repo = context.watch<GalleryRepository>();
    // 目标列数一有变化就起一段补间；控制器只在目标不同时才会真正开始，
    // 普通重建（增删相册、换封面）不会无谓地重播动画。
    _columnMorph.animateTo(repo.albumColumns);
    final scheme = Theme.of(context).colorScheme;
    final albums = repo.albums;
    // 卡片缩略图跟集合自己的顺序走：用户拖过收藏 / 未分类后，卡片封面
    // 也跟着更新，而不是仍按时间线顺序取「最新一项」。
    final unfiled = repo.itemsOfCollection(const CollectionRef.unfiled());
    final favorites = repo.itemsOfCollection(const CollectionRef.favorites());

    // 标题栏压住内容的高度必须在 Scaffold 外层算：`extendBodyBehindAppBar`
    // 开启后，Scaffold 会把 body 的 MediaQuery 顶部 padding 提升为
    // 「状态栏 + AppBar 高度」，若在 body 里再调 appBarInset，会把工具栏
    // 高度多加一次（实测首行相册被多推下 56），滚动收起标题后顶部就空一截。
    final double topInset = appBarInset(context);

    // 每张真实相册的照片栈（封面在前），按该卡片的图片数量设置截断。
    // 在这里一次算好，卡片渲染时不再反查相册成员。id 表只建一次，
    // 相册多时不会每张卡片都重扫一遍全库。
    final byId = albums.isEmpty
        ? const <String, MediaItem>{}
        : repo.itemLookup();
    final albumPhotos = <String, List<MediaItem>>{
      for (final album in albums)
        album.id: repo.albumCardPhotos(
          album,
          limit: repo.cardPhotoCountFor(album.id),
          byId: byId,
        ),
    };
    // 各相册总大小一次算完，下面合成卡片描述时直接查。
    final bytesByAlbum = albums.isEmpty
        ? const <String, int>{}
        : repo.albumBytes();
    // 收藏 / 未分类两张虚拟卡片的照片栈同样把自定义封面排在最前。
    final favoritePhotos = _virtualCardPhotos(
      repo,
      GalleryRepository.favoritesCardKey,
      favorites,
    );
    final unfiledPhotos = _virtualCardPhotos(
      repo,
      GalleryRepository.unfiledCardKey,
      unfiled,
    );
    // 三种卡片合成同一份描述：收藏（虚拟）、每个相册、未分类（虚拟）。
    // 先按 key 建索引，再按仓库顺序取，排序时就不用反复遍历列表。
    final cardEntries = <String, _AlbumEntry>{
      GalleryRepository.favoritesCardKey: _AlbumEntry(
        collection: const CollectionRef.favorites(),
        title: s.favorites,
        count: favorites.length,
        // 收藏跨多个相册，没有预存总量；上面已经取过成员，直接累加，
        // 不再为了总量把整份收藏重新查一遍。
        bytes: favorites.fold<int>(0, (sum, item) => sum + item.sizeBytes),
        // 自定义封面（若有）排在照片栈最前；没有时退回最新的收藏项
        cover: favorites.isEmpty ? null : favoritePhotos.first,
        photos: favoritePhotos,
      ),
      for (final album in albums)
        album.id: _AlbumEntry(
          collection: CollectionRef.album(album.id),
          title: album.name,
          count: album.count,
          // 相册只存 id 列表，总大小按成员累加
          bytes: bytesByAlbum[album.id] ?? 0,
          // albumCardPhotos 已把自定义封面排到最前，取第一张即可
          cover: (albumPhotos[album.id] ?? const <MediaItem>[]).isEmpty
              ? null
              : albumPhotos[album.id]!.first,
          photos: albumPhotos[album.id] ?? const <MediaItem>[],
          album: album,
        ),
      // 全部内容都已分类时没有「未分类」卡片：藏在 if 里也顺带解释了空相册页
      if (unfiled.isNotEmpty)
        GalleryRepository.unfiledCardKey: _AlbumEntry(
          collection: const CollectionRef.unfiled(),
          title: s.uncategorized,
          count: unfiled.length,
          bytes: unfiled.fold<int>(0, (sum, item) => sum + item.sizeBytes),
          cover: unfiledPhotos.isEmpty ? null : unfiledPhotos.first,
          photos: unfiledPhotos,
        ),
    };
    // 缺 key（例如刚在别处删掉的相册）直接跳过，
    // 顺序本身由 setCardOrder 持久化，重启后仍是用户拖出来的样子
    final entries = <_AlbumEntry>[
      for (final key in repo.orderedCardKeys(hasUnfiled: unfiled.isNotEmpty))
        if (cardEntries[key] != null) cardEntries[key]!,
    ];
    // 样式按卡片各自读取；所有样式共用同一套网格几何，
    // 单张卡片换样式时列宽、行高与滚动位置都不会跳。

    // 排序态拦截系统返回：这次返回只退出排序，不直接关掉页面
    return PopScope(
      canPop: !_reordering,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // 系统返回已被拦下，这里只复原排序态
        setState(() => _reordering = false);
      },
      child: Scaffold(
        // 底色交给 HomeShell 的 PageBackdrop（主题色或用户设置的背景图），
        // 本页保持透明，壁纸才能从卡片间隙与透明组件里透出来
        backgroundColor: Colors.transparent,
        // 浏览态让内容铺到状态栏下方，卡片滚动时从透明标题栏下穿过，
        // 和图片页 / 相册内页一致；排序态内容不铺进标题栏，
        // 避免拖动时卡片和标题互相干扰。
        extendBodyBehindAppBar: !_reordering,
        // 排序态换成专用 AppBar：关闭、拖动语义开关、完成
        appBar: _reordering
            ? AppBar(
                leading: IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => setState(() => _reordering = false),
                ),
                title: Text(s.albumReorderTitle),
                actions: [
                  // 两种拖动语义：插入 = 其余相册顺延；交换 = 只互换两格。
                  // 选择直接写进仓库，_updateCardMove 每次移动都读它来分派，
                  // 所以中途切换也会立刻生效
                  IconButton(
                    icon: Icon(
                      repo.moveInsert
                          ? Icons.playlist_add_rounded
                          : Icons.swap_horiz_rounded,
                    ),
                    onPressed: () => repo.setMoveInsert(!repo.moveInsert),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _reordering = false),
                    child: Text(s.done),
                  ),
                  // 给最右侧按钮留 6 的边距，避免贴边
                  const SizedBox(width: 6),
                ],
              )
            : AppBar(
                // 标题栏保持全透明：卡片可以一直滚到状态栏下面
                backgroundColor: Colors.transparent,
                // 收起时左部标题整体淡出，右侧功能图标不跟着动
                title: AnimatedOpacity(
                  // _collapse 由滚动驱动；clamp 防惯性回弹时越界
                  opacity: (1 - _collapse).clamp(0.0, 1.0),
                  // 160ms 与其它页面一致：太快会闪，太慢跟不上手指
                  duration: const Duration(milliseconds: 160),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(s.albums),
                      // 副标题给规模感：相册数 + 全部顶层内容数。
                      // itemCount 不含项目束里的子项，避免重复计数
                      Text(
                        s.albumCount(albums.length),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  // AI 功能卡开关：AI 可用时才出现；隐藏只收起卡片，
                  // 不停用索引，也不影响搜索页里的 AI 入口。
                  // 点击走本页的飞行入口：卡片缩进这个图标，网格同步补位。
                  AiFeatureToggle(
                    key: _aiToggleKey,
                    onToggle: _onAiTogglePressed,
                    pulse: _aiPulse,
                  ),
                  if (entries.length > 1)
                    IconButton(
                      icon: const Icon(Icons.swap_vert_rounded),
                      onPressed: () => setState(() => _reordering = true),
                    ),
                  IconButton(
                    icon: const Icon(Icons.create_new_folder_outlined),
                    onPressed: () => _createAlbum(context),
                  ),
                ],
              ),
        body: Listener(
          // 原始指针级双指捏合：第二个手指落下即锁住滚动，
          // 缩放比例直接由两指间距算出
          // 用 Listener 而不是 GestureDetector：这里需要原始指针数，
          // 才能分辨「第二根手指」；判定细节收在 _pinch 里
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onPagePointerDown,
          onPointerMove: _pinch.move,
          onPointerUp: _onPagePointerEnd,
          onPointerCancel: _onPagePointerEnd,
          child: LayoutBuilder(
            builder: (context, constraints) {
              // side 是卡片区净宽（左右各 16 内边距），下面的列宽都由它推出来
              final side = constraints.maxWidth - 16 * 2; // 左右各 16 的内边距
              // 当前位置对应的相册名（滚动条拖动时显示）
              String labelAt(double offset) {
                if (entries.isEmpty) return '';
                // 与仓库的 minAlbumColumns/maxAlbumColumns 对齐，兜住脏值
                final columns = repo.albumColumns.toDouble().clamp(1.0, 4.0);
                // 列少时卡片大、间距也放大；三列以上收紧，密度更均匀
                final gap = columns <= 2 ? 14.0 : 10.0;
                // 单格宽度：净宽减去间距后按列数均分
                final cell = (side - gap * (columns - 1)) / columns;
                // 行高 = 格宽 + 固定文字块 + 间距；和网格的
                // childAspectRatio 用同一套算法，气泡所属的相册才准
                final rowHeight =
                    cell + gap + (_reordering ? 0 : _albumCaptionBlock);
                // clamp 兜住滚到底时的越界
                final index = (offset / rowHeight).floor().clamp(
                  0,
                  entries.length - 1,
                );
                return entries[index].title;
              }

              // Stack：滚动视图铺底，右侧滚动条浮在上面
              return Stack(
                children: [
                  // 捏合期间把物理效果换成 NeverScrollable：
                  // 双指缩放时列表不跟着滑，松手后才恢复
                  ValueListenableBuilder<bool>(
                    valueListenable: kPinchLock,
                    builder: (context, pinch, _) => CustomScrollView(
                      controller: _scrollController,
                      // 内容不足一屏也允许下拉回弹，提示「列表可拖」
                      physics: pinch
                          ? const NeverScrollableScrollPhysics()
                          : const BouncingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                      slivers: [
                        // 浏览态内容铺到标题栏下面，首行卡片要先让出标题栏
                        // 高度，否则会藏在透明 AppBar 后面；排序态没有铺进去，
                        // 不需要这块留白。
                        if (!_reordering)
                          SliverToBoxAdapter(
                            // 用 Scaffold 外层算好的值：body 里的 MediaQuery
                            // 顶部 padding 已包含 AppBar 高度，不能再叠加一次
                            child: SizedBox(height: topInset),
                          ),
                        // 搜索入口永远排在相册页内容最上方；开启 AI 后
                        // 功能卡排在它下面，搜索仍然是最上面的一层。
                        if (!_reordering)
                          SliverToBoxAdapter(
                            child: _SearchEntry(
                              onTap: () => _openSearch(context),
                            ),
                          ),
                        // 设置里开启 AI 功能后，首行相册之前出现功能卡；
                        // 未开启 / 非 Android 时卡片自己返回零高度。
                        // 槽位高度随飞行进度实时收放，下方网格因此在同一
                        // 帧里连续补位，而不是等动画结束再跳一下。
                        if (!_reordering)
                          SliverToBoxAdapter(
                            child: AiCardSlot(
                              hidden: _aiFlight,
                              flightActive: _aiFlying || _aiShowPending,
                              child: AiFeatureCard(key: _aiCardKey),
                            ),
                          ),
                        // 排序态顶部多一条操作提示，随列表一起滚走
                        if (_reordering)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.drag_indicator_rounded,
                                    // 把手 18 号，与 11.5 号说明
                                    // 文字的视觉重量相仿
                                    size: 18,
                                    color: scheme.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      s.albumReorderHint,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        // AppBar 与首行卡片之间留 10 的呼吸
                        const SliverToBoxAdapter(child: SizedBox(height: 10)),
                        // 左右 16 与上面 side 减去的内边距保持一致
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          sliver: _reordering
                              // 排序态换成自绘拖拽层：
                              // SliverGrid 无法让单张卡片脱离网格跟手
                              ? _buildMoveSliver(context, entries)
                              // 浏览态：列数变化时逐格插值，卡片从旧槽位滑到
                              // 新槽位，与排序模式的让位动画同一套手感
                              : AnimatedBuilder(
                                  animation: _columnMorph,
                                  builder: (context, _) => _buildCardGrid(
                                    context,
                                    repo,
                                    entries,
                                    side,
                                  ),
                                ),
                        ),
                        // 和图片页一样在最后一行下方留白，
                        // 滚到底时内容不会贴着屏幕边缘收住
                        const SliverToBoxAdapter(
                          child: SizedBox(height: _gridBottomPadding),
                        ),
                      ],
                    ),
                  ),
                  // 右侧悬浮滚动条：拖动时用 labelAt 显示当前位置的相册名
                  Positioned(
                    top: 0,
                    right: 0,
                    bottom: 0,
                    child: ScrollRail(
                      controller: _scrollController,
                      labelAt: labelAt,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// 浏览态的相册卡片网格。
  ///
  /// 按控制器当前的连续列数，在相邻两套整数列布局之间逐格插值：卡片从
  /// 旧槽位滑到新槽位、宽高同步过渡，效果与排序模式里的让位动画一致。
  /// 静止时显示值是整数，几何与固定列数网格完全相同（也顺便避开了
  /// MaxCrossAxisExtent 反推列数时多算一列、把最右一列挤出屏幕的老问题）。
  Widget _buildCardGrid(
    BuildContext context,
    GalleryRepository repo,
    List<_AlbumEntry> entries,
    double side,
  ) {
    // 与 labelAt 里的 1..4 保持一致
    final display = _columnMorph.columns.clamp(1.0, 4.0);
    final pair = columnMorphPair(display, min: 1, max: 4);
    final morphing = _columnMorph.isAnimating;
    // 过渡期间按照「目标列数」的最终尺寸解码一次，而不是每帧跟着插值
    // 换分辨率：13 层照片 × 多张卡片 × 每个补间帧都重新解码，是列数
    // 切换卡顿的主要来源。补间结束时当前尺寸就等于目标尺寸，不会再多
    // 解码一次。
    final targetColumns = _columnMorph.target.clamp(1, 4);
    final targetGap = targetColumns <= 2 ? 14.0 : 10.0;
    final targetBox = (side - targetGap * (targetColumns - 1)) / targetColumns;
    final decodeBox = morphing && targetBox > 0 ? targetBox : null;
    // 列数过渡期间不再启动新的按压展开；已经在展开的卡片会在
    // didUpdateWidget 里收回，避免动画和网格补间抢帧。
    final pressEnabled = !morphing;
    return SliverGrid(
      gridDelegate: ColumnMorphGridDelegate(
        // 相册卡片是等宽等高的：几何只由相邻列数与比例决定，
        // 父页面因为滚动折叠等无关原因重建时不必重排网格。
        signature: (pair.lower, pair.upper, pair.fraction),
        layoutFor: (width) => morphGridLayout(
          crossAxisExtent: width,
          pair: pair,
          build: (columns, extent) {
            // 与 labelAt 用同一套间距规则：列少时卡片大、间距也放大
            final gap = columns <= 2 ? 14.0 : 10.0;
            return regularGridLayout(
              crossAxisExtent: extent,
              columns: columns,
              spacing: gap,
              // 文字块高度固定：标题 / 副标题不随列数缩小，网格必须始终
              // 为它们预留同样的高度，否则 4 列时标题会被裁掉。
              extraMainAxisExtent: _albumCaptionBlock,
            );
          },
        ),
      ),
      delegate: SliverChildBuilderDelegate((context, index) {
        final entry = entries[index];
        // 相框 / 图标随连续列数缩放；底部文字固定字号
        final artScale = (3 / display).clamp(0.55, 1.3);
        // 虚拟卡片也挂菜单：收藏 / 未分类同样可以
        // 单独选择自己的样式与文字位置；双指操作期间由入口统一吞掉
        void onMenu() => _handleCardMenu(context, entry);
        void onTap() => _openEntry(context, entry);
        final style = repo.cardStyleFor(entry.cardKey);
        final textAlign = repo.cardTextAlignFor(entry.cardKey);
        // classic 走原来的封面卡片，其余样式共用同一套白框照片绘制，
        // 只是摆放方式不同
        return style == AlbumCardStyle.classic
            ? _AlbumCard(
                entry: entry,
                artScale: artScale,
                textAlign: textAlign,
                onTap: onTap,
                onMenu: onMenu,
                pressEnabled: pressEnabled,
                activePointers: _activePointers,
              )
            : _StyledAlbumCard(
                style: style,
                entry: entry,
                artScale: artScale,
                textAlign: textAlign,
                onTap: onTap,
                onMenu: onMenu,
                pressEnabled: pressEnabled,
                activePointers: _activePointers,
                decodeBox: decodeBox,
              );
      }, childCount: entries.length),
    );
  }

  // ---------------- 相册卡片移动（自绘拖拽层） ----------------

  /// 比较两份卡片列表的 key 序列是否完全一致。
  ///
  /// 只比 key 不比内容：拖动中别处改了标题/数量（比如正好在新建相册），
  /// 只要顺序没变就不该重置 [_moveEntries]、把手里的卡片弹回原位。
  bool _sameKeys(List<_AlbumEntry> a, List<_AlbumEntry> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i].cardKey != b[i].cardKey) {
        return false;
      }
    }
    return true;
  }

  /// 排序态的自绘拖拽层。
  ///
  /// 为什么不用 SliverGrid：需要单张卡片跟手移动、其余卡片自动让位，
  /// 网格的固定布局做不到，所以用 Stack + AnimatedPositioned 自己摆。
  /// [_moveEntries] 是拖动期间的本地顺序，松手才经 setCardOrder 落库。
  Widget _buildMoveSliver(BuildContext context, List<_AlbumEntry> entries) {
    // read：每次构建取一次即可，顺序变化不靠仓库通知驱动
    final repo = context.read<GalleryRepository>();
    // 只有不在拖动中才接受外部顺序；拖动期间以本地 _moveEntries 为准
    if (_movingKey == null && !_sameKeys(_moveEntries, entries)) {
      _moveEntries = List<_AlbumEntry>.of(entries);
    }
    return SliverToBoxAdapter(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columns = repo.albumColumns.clamp(1, 4);
          final gap = columns <= 2 ? 14.0 : 10.0;
          // 与 sliver 的左右 16 内边距对应
          final side = constraints.maxWidth - 32;
          final cell = side > 0 ? (side - gap * (columns - 1)) / columns : 0.0;
          // 首帧或极窄宽度下先不画，避免负尺寸报错
          if (cell <= 0) {
            return const SizedBox.shrink();
          }
          // 向上取整：最后一行不满也占一整行高度
          final rows = (_moveEntries.length + columns - 1) ~/ columns;
          final children = <Widget>[];
          for (var i = 0; i < _moveEntries.length; i++) {
            final entry = _moveEntries[i];
            // 16 是左内边距，i % columns 决定第几列
            final left = 16.0 + (i % columns) * (cell + gap);
            // 行号 × 行高，行高 = 格高 + 间距
            final top = (i ~/ columns) * (cell + gap);
            final dragging = entry.cardKey == _movingKey;
            // 移动模式也沿用每张卡片自己的样式：classic 只画封面，
            // 其余样式画各自的照片排版，拖动时看到的就是最终样子。
            final style = repo.cardStyleFor(entry.cardKey);
            final textAlign = repo.cardTextAlignFor(entry.cardKey);
            final artScale = (3 / columns).clamp(0.55, 1.3);
            children.add(
              AnimatedPositioned(
                // 稳定 key：换位后 Flutter 仍认得出是同一张卡片，才有位移动画
                key: ValueKey<String>('mv_${entry.cardKey}'),
                // 正在拖的那张 Duration.zero 直接跟手；
                // 其余卡片 180ms 让位，看得出「谁挪去了哪」
                duration: dragging
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                // 让位动画不要弹，收尾快一点
                curve: Curves.easeOutCubic,
                // 拖动中按指针位置摆，减半格让卡片中心落在手指下
                left: dragging && _movingPointer != null
                    ? _movingPointer!.dx - cell / 2
                    : left,
                top: dragging && _movingPointer != null
                    ? _movingPointer!.dy - cell / 2
                    : top,
                width: cell,
                height: cell,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  // 默认 500ms 长按才起拖，避免和点击进相册抢手势
                  onLongPressStart: (details) =>
                      _startCardMove(entry.cardKey, details.globalPosition),
                  onLongPressMoveUpdate: (details) => _updateCardMove(
                    repo,
                    details.globalPosition,
                    columns,
                    cell,
                    gap,
                  ),
                  onLongPressEnd: (_) => _endCardMove(repo),
                  // 手势被系统打断（来电、切后台）也要收尾，否则卡片卡在半空
                  onLongPressCancel: () => _endCardMove(repo),
                  child: AnimatedScale(
                    // 交换模式下：被拖的和被指向的都缩到 0.9 并描蓝边
                    scale: dragging || entry.cardKey == _hoverKey ? 0.9 : 1,
                    // 160ms 足够短，跟手时不会觉得滞后
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      decoration: BoxDecoration(
                        // 20 = _AlbumCard 的 18 圆角 + 2 边框，两层圆角贴合
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          // 蓝边只在交换模式出现，提示「这两格要对调」；
                          // 插入模式靠位移动画表达，不需要描边
                          color:
                              !repo.moveInsert &&
                                  (dragging || entry.cardKey == _hoverKey)
                              ? const Color(0xFF2F6BFF)
                              : Colors.transparent,
                          // 2 宽刚好压在圆角上，不显脏
                          width: 2,
                        ),
                      ),
                      child: Opacity(
                        // 拖起来略微透明，能看见被压住的卡片
                        opacity: dragging ? 0.86 : 1,
                        // thumbOnly：只留画面，文字在拖动中会抖且挡视线；
                        // 两种卡片都关闭自己的按压动画，由外层统一缩放。
                        child: style == AlbumCardStyle.classic
                            ? _AlbumCard(
                                entry: entry,
                                artScale: artScale,
                                thumbOnly: true,
                                onTap: () {},
                              )
                            : _StyledAlbumCard(
                                style: style,
                                entry: entry,
                                artScale: artScale,
                                textAlign: textAlign,
                                thumbOnly: true,
                                onTap: () {},
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }
          return SizedBox(
            // Stack 必须给高，否则在 sliver 里高度为 0、卡片不显示
            height: rows * (cell + gap),
            child: Stack(
              // 取全局坐标用（见 _startCardMove）
              key: _moveStackKey,
              // 拖到边缘的卡片允许画到 Stack 外面，不被裁掉
              clipBehavior: Clip.none,
              children: children,
            ),
          );
        },
      ),
    );
  }

  /// 长按开始拖动：记下卡片 key，并把指针换算成拖拽层内的局部坐标。
  ///
  /// 副作用：一次 setState（重建出跟手位置）。若拖拽层还没完成布局，
  /// safeGlobalOffset 会返回 null，这里直接放弃本次拖动。
  void _startCardMove(String cardKey, Offset globalPosition) {
    final origin = safeGlobalOffset(_moveStackKey);
    if (origin == null) return;
    setState(() {
      _movingKey = cardKey;
      // 减掉拖拽层原点：AnimatedPositioned 的 left/top 是相对这层的
      _movingPointer = globalPosition - origin;
    });
  }

  /// 拖动过程中的每次移动：算出指针落在哪个格子，再按当前模式处理。
  ///
  /// - 插入模式：立即把卡片挪到目标位，其余卡片顺延（只改本地列表）；
  /// - 交换模式：只记下 _hoverKey，真正互换留到松手，避免拖动中反复抖。
  /// 副作用：只 setState，不写仓库；落库统一在 _endCardMove。
  void _updateCardMove(
    GalleryRepository repo,
    Offset globalPosition,
    int columns,
    double cell,
    double gap,
  ) {
    if (_movingKey == null) return;
    final origin = safeGlobalOffset(_moveStackKey);
    if (origin == null) return;
    // 与 _startCardMove 同一套坐标系：全局指针减拖拽层原点
    final local = globalPosition - origin;
    // 先减 16 的左内边距，再按「格宽 + 间距」算列号；
    // clamp 到 0..columns-1，指针滑出左右边界时仍落在最近一列
    final col = ((local.dx - 16) / (cell + gap)).floor().clamp(0, columns - 1);
    // 行号不 clamp：滑出末尾时交给下面的越界判断
    final row = (local.dy / (cell + gap)).floor();
    final target = row * columns + col;
    final from = _moveEntries.indexWhere((e) => e.cardKey == _movingKey);
    // 落点越界、或者还停在原位：只更新指针位置，不重排
    if (from < 0 ||
        target < 0 ||
        target >= _moveEntries.length ||
        from == target) {
      setState(() => _movingPointer = local);
      return;
    }
    if (!repo.moveInsert) {
      // 交换方式：拖动中只记住目标，松手才互换
      setState(() {
        _movingPointer = local;
        _hoverKey = _moveEntries[target].cardKey;
      });
      return;
    }
    setState(() {
      _movingPointer = local;
      // 插入方式：立刻重排本地列表，位移交给 AnimatedPositioned 补间
      final next = List<_AlbumEntry>.of(_moveEntries);
      final moved = next.removeAt(from);
      next.insert(target, moved);
      _moveEntries = next;
    });
  }

  /// 松手（或手势取消）结束拖动：交换模式先结算互换，再统一落库。
  ///
  /// 副作用：最后一次 setState 复位拖动状态，然后 setCardOrder 持久化并
  /// notify，普通网格立刻按新顺序排。
  void _endCardMove(GalleryRepository repo) {
    if (_movingKey == null) return;
    // 交换模式且悬停过别的卡片：把两个位置对调
    if (!repo.moveInsert && _hoverKey != null) {
      final from = _moveEntries.indexWhere((e) => e.cardKey == _movingKey);
      final to = _moveEntries.indexWhere((e) => e.cardKey == _hoverKey);
      if (from >= 0 && to >= 0 && from != to) {
        final next = List<_AlbumEntry>.of(_moveEntries);
        final tmp = next[to];
        next[to] = next[from];
        next[from] = tmp;
        _moveEntries = next;
      }
    }
    // 先清悬停态：否则列表重建时被指向的卡片还带着蓝边
    _hoverKey = null;
    final keys = <String>[for (final entry in _moveEntries) entry.cardKey];
    setState(() {
      _movingKey = null;
      _movingPointer = null;
    });
    // 仓库会再过滤一次非法 key、补齐缺失项，然后持久化
    repo.setCardOrder(keys);
  }
}

/// 相册网格里一张卡片的展示数据。
///
/// 收藏、未分类是同一套卡片的「虚拟形态」：没有 Album 实体，
/// 但共用布局与拖拽逻辑，靠 cardKey 区分并作为排序的稳定 key。
class _AlbumEntry {
  _AlbumEntry({
    required this.collection,
    required this.title,
    required this.count,
    required this.bytes,
    this.cover,
    this.photos = const <MediaItem>[],
    this.album,
  });

  /// 集合引用：真实相册、收藏或未分类。
  final CollectionRef collection;

  /// 拖拽排序、封面、背景、样式共用的稳定 key。
  String get cardKey => collection.cardKey;

  /// 「收藏」虚拟分组；空占位图标与颜色依赖它。
  bool get favorite => collection.isFavorites;

  final String title;

  /// 数量与体积在 data 层算好带下来，卡片构建时不再遍历成员
  final int count;
  final int bytes;

  /// 封面；为 null 时卡片退化成渐变占位块
  final MediaItem? cover;

  /// 照片样式要用的照片栈：封面排在第一位，按该卡片的图片数量设置截断
  /// （默认最多 13 张，含封面）。空相册为空列表，卡片画占位照片。
  final List<MediaItem> photos;

  /// 仅真实相册有值：菜单里的重命名/换封面/删除都依赖它
  final Album? album;
}

/// 单张相册卡片（默认样式）：封面 + 标题 + 「数量 · 大小」 + 右上角「更多」。
///
/// 数据全来自 [entry]，交互通过回调抛出；浏览态按住会轻微缩小，
/// 排序态（thumbOnly）关闭缩放，避免和拖拽层的 0.9 叠加。
class _AlbumCard extends StatefulWidget {
  const _AlbumCard({
    required this.entry,
    required this.onTap,
    this.onMenu,
    this.artScale = 1,
    this.textAlign = AlbumCardTextAlign.left,
    this.thumbOnly = false,
    this.pressEnabled = true,
    this.activePointers,
  });

  final _AlbumEntry entry;

  /// 移动模式下只显示封面缩略图，隐藏文字描述
  final bool thumbOnly;

  /// 列数补间期间为 false：不再启动按压缩放。
  final bool pressEnabled;

  /// 页面上按着的手指数量；大于 1 时取消按压缩放。
  final ValueNotifier<int>? activePointers;

  /// 相框 / 占位图标等画面元素的缩放；底部文字固定字号，不用它
  final double artScale;

  /// 底部文字位置（靠左 / 居中 / 靠右）
  final AlbumCardTextAlign textAlign;
  final VoidCallback onTap;

  /// 长按卡片时弹出菜单；为空时连长按也不响应
  final VoidCallback? onMenu;

  @override
  State<_AlbumCard> createState() => _AlbumCardState();
}

class _AlbumCardState extends State<_AlbumCard> {
  /// 手指按下：默认样式缩到 0.97，点击 / 长按都有即时反馈
  bool _pressed = false;

  /// 按下时的位置；移动超过阈值（开始滚动）就取消按压反馈
  Offset? _downPosition;

  /// 排序态由外层拖拽层统一缩放，本层不再叠加
  bool get _interactive => !widget.thumbOnly;

  @override
  void initState() {
    super.initState();
    widget.activePointers?.addListener(_onActivePointersChanged);
    kPinchLock.addListener(_onPinchLockChanged);
  }

  @override
  void didUpdateWidget(covariant _AlbumCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activePointers != widget.activePointers) {
      oldWidget.activePointers?.removeListener(_onActivePointersChanged);
      widget.activePointers?.addListener(_onActivePointersChanged);
    }
    // 父级已经在本帧重建，直接改字段即可，不用再 setState
    if (!widget.pressEnabled) _pressed = false;
  }

  @override
  void dispose() {
    widget.activePointers?.removeListener(_onActivePointersChanged);
    kPinchLock.removeListener(_onPinchLockChanged);
    super.dispose();
  }

  void _onActivePointersChanged() {
    if ((widget.activePointers?.value ?? 0) > 1) _setPressed(false);
  }

  void _onPinchLockChanged() {
    if (kPinchLock.value) _setPressed(false);
  }

  void _setPressed(bool value) {
    if (!_interactive) return;
    if (value &&
        (!widget.pressEnabled ||
            (widget.activePointers?.value ?? 0) > 1 ||
            kPinchLock.value)) {
      return;
    }
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  void _onPointerDown(PointerDownEvent event) {
    if (!_interactive) return;
    _downPosition = event.position;
    _setPressed(true);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_interactive) return;
    final down = _downPosition;
    if (down == null) return;
    // 10px 死区：手指轻抖仍算按住，真正开始滚动了才收回缩放
    if ((event.position - down).distance > 10) _setPressed(false);
  }

  void _onPointerEnd() {
    if (!_interactive) return;
    _downPosition = null;
    _setPressed(false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entry = widget.entry;
    // 只用来缩放画面元素；标题与副标题的字号固定，不随列数缩小
    final scale = widget.artScale;
    // 18 的圆角是卡片主视觉；封面和描边共用同一份，保证两层贴合
    final radius = BorderRadius.circular(18);

    return Listener(
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: (_) => _onPointerEnd(),
      onPointerCancel: (_) => _onPointerEnd(),
      child: GestureDetector(
        onTap: widget.onTap,
        // opaque：空白处也算命中，整张卡都能点进相册
        behavior: HitTestBehavior.opaque,
        // 卡片上不再显示「更多」按钮：长按整张卡弹出菜单。
        // 震动与「双指时让路」的判断都在页面侧统一处理（见 _handleCardMenu）。
        onLongPress: widget.onMenu,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 封面吃掉剩余高度，文字块的高度由 childAspectRatio 预留
            Expanded(
              // 按压缩放只包住封面：底部文字固定字号，也不跟着一起缩
              child: AnimatedScale(
                scale: _pressed ? 0.97 : 1,
                // 140ms 与网格里其它按压反馈同速
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOut,
                child: ClipRRect(
                  borderRadius: radius,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _AlbumCover(entry: entry, scale: scale),
                      // 细描边，浅色背景下也能看出封面边界
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: radius,
                              border: Border.all(
                                // alpha 0.45：只勾一层淡边，不抢封面内容
                                color: scheme.outlineVariant.withValues(
                                  alpha: 0.45,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // 排序态（thumbOnly）不画文字块，卡片高度收敛成纯方形
            if (!widget.thumbOnly) ...[
              // 封面与文字之间固定 7；和 _albumCaptionBlock 对应
              const SizedBox(height: _captionGap),
              _AlbumCaption(entry: entry, align: widget.textAlign),
            ],
          ],
        ),
      ),
    );
  }
}

/// 卡片底部文字：标题 + 数量/体积。
///
/// 卡片上不再显示「更多」按钮，长按卡片才会弹菜单；文字因此可以用满
/// 整行宽度。字号固定为 14.5 / 11.5，不随列数或封面按压缩小：
/// 4 列时卡片再小，标题也保持可读；网格用 [_albumCaptionBlock] 预留
/// 固定高度，换列数时文字块不会裁切，也不会把上下行挤变形。
class _AlbumCaption extends StatelessWidget {
  const _AlbumCaption({required this.entry, required this.align});

  final _AlbumEntry entry;

  /// 底部文字位置：靠左 / 居中 / 靠右
  final AlbumCardTextAlign align;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    final crossAxisAlignment = switch (align) {
      AlbumCardTextAlign.left => CrossAxisAlignment.start,
      AlbumCardTextAlign.center => CrossAxisAlignment.center,
      AlbumCardTextAlign.right => CrossAxisAlignment.end,
    };
    final textAlign = switch (align) {
      AlbumCardTextAlign.left => TextAlign.left,
      AlbumCardTextAlign.center => TextAlign.center,
      AlbumCardTextAlign.right => TextAlign.right,
    };
    // 文字块必须占满卡片宽度，居中 / 靠右才有可对齐的空间
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: crossAxisAlignment,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            entry.title,
            // 单行省略：相册名可能很长，宁可截断也不撑高卡片
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: textAlign,
            style: TextStyle(
              color: scheme.onSurface,
              fontWeight: FontWeight.w700,
              // 标题 14.5 号加粗，是卡片里唯一的主信息
              fontSize: 14.5,
              // 1.2 倍行高：单行文本，不需要更松
              height: 1.2,
            ),
          ),
          // 标题与副标题只隔 1.5，贴得近才像一组
          const SizedBox(height: 1.5),
          Text(
            '${s.itemCount(entry.count)} · ${formatBytes(entry.bytes)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: textAlign,
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              // 副标题 11.5 号弱化：数量与体积，扫一眼就够
              fontSize: 11.5,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// 相册封面内容：有封面铺图，无封面用主题色渐变 + 图标占位。
///
/// 默认卡片和所有照片样式的封面层共用，保证空相册观感一致。
class _AlbumCover extends StatelessWidget {
  const _AlbumCover({
    required this.entry,
    required this.scale,
    this.cacheWidth = 600,
  });

  final _AlbumEntry entry;
  final double scale;

  /// 封面解码宽度；默认卡片用 600，照片样式按自己那一层的实际尺寸传。
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cover = entry.cover;
    if (cover != null) {
      return _CoverImage(item: cover, cacheWidth: cacheWidth);
    }
    // 空相册/无封面：用主题色的浅渐变占位，不留白洞
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.surfaceContainerHighest, scheme.surfaceContainerHigh],
        ),
      ),
      child: Center(
        child: Icon(
          entry.favorite ? Icons.favorite_rounded : Icons.photo_album_outlined,
          // 38 是空相册大图标的基准大小，随卡片缩放
          size: 38 * scale,
          color: entry.favorite
              // 收藏用固定的珊瑚粉，与主题色区分开
              ? const Color(0xFFFF6B81).withValues(alpha: 0.75)
              : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 除默认样式外的照片卡片实现。
///
/// 摆放参数全部来自 [albumCardPrints]：每张照片的静止 / 按住位置、
/// 尺寸与角度都在 utils 层算好，这里只负责画出来、播放进场与按压动画。
/// 所有照片样式共用同一套白框照片、胶片相框、按压反馈与底部文字。
class _StyledAlbumCard extends StatefulWidget {
  const _StyledAlbumCard({
    required this.style,
    required this.entry,
    required this.artScale,
    required this.textAlign,
    required this.onTap,
    this.onMenu,
    this.thumbOnly = false,
    this.pressEnabled = true,
    this.activePointers,
    this.decodeBox,
  });

  /// 除 classic 外的照片样式；classic 由 _AlbumCard 绘制
  final AlbumCardStyle style;
  final _AlbumEntry entry;

  /// 画面元素缩放（相框 / 占位图标）；底部文字固定字号，不用它
  final double artScale;

  /// 底部文字位置（靠左 / 居中 / 靠右）
  final AlbumCardTextAlign textAlign;
  final VoidCallback onTap;

  /// 长按卡片时弹出菜单；为空时连长按也不响应
  final VoidCallback? onMenu;

  /// 移动模式下只画照片排版：隐藏底部文字，并关闭按压展开。
  /// 拖拽层已经用 0.9 缩放在表达「拿起来了」，这里再叠一层会打架。
  final bool thumbOnly;

  /// 列数补间期间为 false：不再启动新的按压展开。
  final bool pressEnabled;

  /// 页面上按着的手指数量；大于 1 时收回正在展开的照片层。
  final ValueNotifier<int>? activePointers;

  /// 列数补间期间固定的解码尺寸；null 时跟随卡片当前尺寸。
  ///
  /// 补间每帧都在改卡片大小，如果解码宽度也跟着变，每一帧都会生成
  /// 新的图片缓存键。过渡期间先用目标尺寸解码一次，照片仍按当前卡片
  /// 尺寸排版；补间结束后当前尺寸正好等于目标尺寸，不会重复解码。
  final double? decodeBox;

  @override
  State<_StyledAlbumCard> createState() => _StyledAlbumCardState();
}

class _StyledAlbumCardState extends State<_StyledAlbumCard>
    with SingleTickerProviderStateMixin {
  /// 按压展开的补间：0 = 静止，1 = 完全展开。
  ///
  /// 用显式控制器而不是 AnimatedPositioned：双指改列数时卡片每帧都在
  /// 变大小，隐式动画会一直追着新目标跑，照片会落后于卡片；这里按下标
  /// 读进度，位置由当前 box 现算，卡片怎么缩照片都跟得上。
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 210),
  );
  late final Animation<double> _pressCurve = CurvedAnimation(
    parent: _press,
    curve: Curves.easeOutCubic,
  );

  /// 按下时的位置；移动超过阈值（开始滚动）就收回展开
  Offset? _downPosition;

  /// 排版缓存：位置只由样式 / 照片数量 / 种子决定，和卡片尺寸无关。
  /// 列数补间时同一张卡会被重建很多次，缓存后不必每帧重算 13 层。
  AlbumCardStyle? _printsStyle;
  int? _printsBackCount;
  int? _printsSeed;
  List<AlbumCardPrint> _prints = const <AlbumCardPrint>[];

  /// 排序态由外层拖拽层统一缩放，本层不再叠加按压动画。
  bool get _interactive => !widget.thumbOnly;

  List<AlbumCardPrint> _printsFor(AlbumCardStyle style, int backCount) {
    final seed = albumCardSeed(widget.entry.cardKey);
    if (_printsStyle == style &&
        _printsBackCount == backCount &&
        _printsSeed == seed) {
      return _prints;
    }
    _printsStyle = style;
    _printsBackCount = backCount;
    _printsSeed = seed;
    _prints = albumCardPrints(style, backPhotoCount: backCount, seed: seed);
    return _prints;
  }

  @override
  void initState() {
    super.initState();
    widget.activePointers?.addListener(_onActivePointersChanged);
    kPinchLock.addListener(_onPinchLockChanged);
  }

  @override
  void didUpdateWidget(covariant _StyledAlbumCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activePointers != widget.activePointers) {
      oldWidget.activePointers?.removeListener(_onActivePointersChanged);
      widget.activePointers?.addListener(_onActivePointersChanged);
    }
    // 列数补间一开始就收回已经展开的照片层，别再和网格抢帧。
    // 只在「刚变为禁用」时收一次，补间每帧重建不会反复重启收尾动画。
    if (oldWidget.pressEnabled && !widget.pressEnabled) _setPressed(false);
  }

  @override
  void dispose() {
    widget.activePointers?.removeListener(_onActivePointersChanged);
    kPinchLock.removeListener(_onPinchLockChanged);
    _press.dispose();
    super.dispose();
  }

  void _onActivePointersChanged() {
    if ((widget.activePointers?.value ?? 0) > 1) _setPressed(false);
  }

  void _onPinchLockChanged() {
    if (kPinchLock.value) _setPressed(false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 系统关闭动画时按压也直接到位，和进场动画保持一致
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    _press.duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 210);
  }

  void _setPressed(bool value) {
    if (!_interactive) return;
    if (value) {
      // 双指 / 列数过渡期间不允许再展开；第二根手指落下时
      // _onActivePointersChanged 会把已经展开的层收回去。
      if (!widget.pressEnabled ||
          (widget.activePointers?.value ?? 0) > 1 ||
          kPinchLock.value) {
        return;
      }
      _press.forward();
    } else if (_press.value > 0 && _press.status != AnimationStatus.reverse) {
      _press.reverse();
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    if (!_interactive) return;
    _downPosition = event.position;
    _setPressed(true);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_interactive) return;
    final down = _downPosition;
    if (down == null) return;
    // 10px 死区：轻点 / 长按保持展开，开始滚动则收回
    if ((event.position - down).distance > 10) _setPressed(false);
  }

  void _onPointerEnd() {
    if (!_interactive) return;
    _downPosition = null;
    _setPressed(false);
  }

  @override
  Widget build(BuildContext context) {
    final backCount = widget.entry.photos.isEmpty
        ? 0
        : widget.entry.photos.length - 1;
    // 排版只和样式 / 数量有关：放到 LayoutBuilder 外面缓存，
    // 列数补间每帧重建时直接复用。
    final prints = _printsFor(widget.style, backCount);
    return Listener(
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: (_) => _onPointerEnd(),
      onPointerCancel: (_) => _onPointerEnd(),
      child: GestureDetector(
        onTap: widget.onTap,
        // 空白处也算命中：整组（图 + 文字）都是同一个点击区
        behavior: HitTestBehavior.opaque,
        // 长按与震动统一走页面入口（见 _handleCardMenu）
        onLongPress: widget.onMenu,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // 用较短边当基准；极窄屏或首帧尚未布局时先不画
                  final box = constraints.biggest.shortestSide;
                  if (box <= 0) return const SizedBox.shrink();
                  return Center(
                    child: SizedBox.square(
                      dimension: box,
                      child: _PhotoTable(
                        entry: widget.entry,
                        style: widget.style,
                        prints: prints,
                        box: box,
                        decodeBox: widget.decodeBox ?? box,
                        artScale: widget.artScale,
                        press: _pressCurve,
                      ),
                    ),
                  );
                },
              ),
            ),
            // 移动模式只留照片布局，整格都是缩略图，和 classic 的
            // thumbOnly 行为保持一致。
            if (!widget.thumbOnly) ...[
              // 和默认卡片一样固定 7，不再随列数缩放
              const SizedBox(height: _captionGap),
              _AlbumCaption(entry: widget.entry, align: widget.textAlign),
            ],
          ],
        ),
      ),
    );
  }
}

/// 把排版算出的每一层照片画到卡片上。
///
/// 每层都监听同一个按压动画，把静止 / 展开两套位置、尺寸、角度插值过去：
/// 照片可以从任意位置、任意角度滑到另一处，而不只是围着中心放大。
/// 进场动画由 [_AnimatedPhotoPrint] 里的 TweenAnimationBuilder 负责。
class _PhotoTable extends StatelessWidget {
  const _PhotoTable({
    required this.entry,
    required this.style,
    required this.prints,
    required this.box,
    required this.decodeBox,
    required this.artScale,
    required this.press,
  });

  final _AlbumEntry entry;
  final AlbumCardStyle style;
  final List<AlbumCardPrint> prints;
  final double box;

  /// 解码宽度用的基准尺寸；列数补间期间固定在目标尺寸，避免每帧换分辨率
  final double decodeBox;
  final double artScale;

  /// 0 = 静止，1 = 完全展开；每层照片自己监听这个动画做补间
  final Animation<double> press;

  @override
  Widget build(BuildContext context) {
    final layers = <Widget>[];
    for (var index = 0; index < prints.length; index++) {
      final print = prints[index];
      final keyPrefix = '${entry.cardKey}|${style.name}|${print.photoIndex}';
      layers.add(
        _AnimatedPhotoPrint(
          key: ValueKey<String>(keyPrefix),
          keyPrefix: keyPrefix,
          print: print,
          box: box,
          press: press,
          // 底层先落位、封面最后落位：像把照片一张张放到桌上。
          delay: (index * 0.05).clamp(0.0, 0.45).toDouble(),
          child: _buildPhoto(context, print),
        ),
      );
    }
    return Stack(clipBehavior: Clip.none, children: layers);
  }

  /// 一层照片的内容：封面用现有封面（含空相册占位），其余按照片下标取图。
  Widget _buildPhoto(BuildContext context, AlbumCardPrint print) {
    // 按当前卡片上的实际大小解码：底部小照片不需要主图那么高的分辨率。
    final cacheWidth = _cacheWidthFor(context, print);
    final Widget content;
    if (print.photoIndex == 0) {
      content = _AlbumCover(
        entry: entry,
        scale: artScale,
        cacheWidth: cacheWidth,
      );
    } else {
      final index = print.photoIndex;
      if (index < 0 || index >= entry.photos.length) {
        // 理论上不会发生（photoIndex 由照片数量生成），兜底成空白相框。
        content = const SizedBox.expand();
      } else {
        content = _CoverImage(
          item: entry.photos[index],
          cacheWidth: cacheWidth,
        );
      }
    }
    return _PhotoPrint(
      scale: artScale,
      back: !print.isCover,
      polaroid: print.polaroid,
      film: print.film,
      vinyl: print.vinyl,
      stamp: print.stamp,
      child: content,
    );
  }

  /// 这一层照片在屏幕上的解码宽度：跟着 [decodeBox] 和 DPR 走，
  /// 样式的照片越多越省内存（小底片不再按封面的 600 宽解码）。
  ///
  /// 宽度按 16px 一档取整：列数补间期间 decodeBox 是冻结的，收尾时
  /// 浮点误差不足以跨档，就不会在动画最后一帧又触发一次解码。
  int _cacheWidthFor(BuildContext context, AlbumCardPrint print) {
    final ratio = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
    final edge = print.width > print.height ? print.width : print.height;
    final raw = decodeBox * edge * ratio;
    final stepped = (raw / 16).ceil() * 16;
    return stepped.clamp(120, 720).toInt();
  }
}

/// 一层会动的照片。
///
/// 两个动画叠在一起：
/// - 按压：显式控制器给出 0..1 的展开进度，每层按进度插值位置 / 尺寸 /
///   角度 / 斜切。卡片改列数时位置直接用新 box 现算，不会像隐式动画
///   那样追着旧尺寸跑；
/// - 进场：TweenAnimationBuilder 从图片区中心、缩小 14% 的状态落到
///   最终位置，按 [delay] 错峰，像发牌一样。
///
/// 斜切用于「立方」风格的顶面 / 右面：矩阵把矩形变成平行四边形，
/// 其它样式的 skew 为 0，不产生额外形变。
class _AnimatedPhotoPrint extends StatelessWidget {
  const _AnimatedPhotoPrint({
    super.key,
    required this.keyPrefix,
    required this.print,
    required this.box,
    required this.press,
    required this.delay,
    required this.child,
  });

  /// 当前层在卡片里的唯一前缀，用来给内部动画组件加测试 key
  final String keyPrefix;
  final AlbumCardPrint print;

  /// 图片区边长（逻辑像素）
  final double box;

  /// 按压展开进度（0 = 静止，1 = 完全展开）
  final Animation<double> press;

  /// 进场延迟（0..1 的动画时间比例）
  final double delay;

  /// 已经画好内容的相框
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return AnimatedBuilder(
      animation: press,
      builder: (context, _) {
        final t = press.value;
        final center = Offset.lerp(print.center, print.pressedCenter, t)!;
        final width = box * _mix(print.width, print.pressedWidth, t);
        final height = box * _mix(print.height, print.pressedHeight, t);
        final turns = _mix(print.turns, print.pressedTurns, t);
        final skewX = _mix(print.skewX, print.pressedSkewX, t);
        final skewY = _mix(print.skewY, print.pressedSkewY, t);
        // 立方体顶面 / 右面的斜切：用矩阵的剪切项，在照片中心处变换。
        final shear = Matrix4.identity()
          ..setEntry(0, 1, skewX)
          ..setEntry(1, 0, skewY);

        return Positioned(
          key: ValueKey<String>('$keyPrefix|position'),
          left: center.dx * box - width / 2,
          top: center.dy * box - height / 2,
          width: width,
          height: height,
          child: Transform.rotate(
            key: ValueKey<String>('$keyPrefix|rotation'),
            angle: turns * math.pi * 2,
            child: Transform.scale(
              key: ValueKey<String>('$keyPrefix|scale'),
              scale: 1 + 0.02 * t,
              child: Transform(
                key: ValueKey<String>('$keyPrefix|shear'),
                alignment: Alignment.center,
                transform: shear,
                child: TweenAnimationBuilder<double>(
                  // 每层独立从 0 到 1；delay 用 Interval 表达，不用真的等。
                  // Tween 的父级 key 含样式名，换样式时它会重新插入，进场重播。
                  tween: Tween<double>(begin: 0, end: 1),
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 620),
                  curve: Interval(delay, 1.0, curve: Curves.easeOutCubic),
                  child: child,
                  builder: (context, value, child) {
                    // 从图片区中心出发；最终位置由 Positioned 决定。
                    final startX = box / 2 - center.dx * box;
                    final startY = box / 2 - center.dy * box;
                    final direction = print.photoIndex.isEven ? 1.0 : -1.0;
                    return Opacity(
                      opacity: value,
                      child: Transform.translate(
                        offset: Offset(
                          startX * (1 - value),
                          startY * (1 - value),
                        ),
                        child: Transform.rotate(
                          angle: (1 - value) * 0.12 * direction,
                          child: Transform.scale(
                            scale: 0.86 + 0.14 * value,
                            child: child,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 一张实体照片：白色相框 + 圆角内图 + 柔和投影。
///
/// 所有照片样式共用；[back] 的底卡相框更窄、投影更浅，
/// [polaroid] 在底部留出更宽的白边，形成拍立得的特征；
/// [film] 换成深色胶片框并画上齿孔。
class _PhotoPrint extends StatelessWidget {
  const _PhotoPrint({
    required this.child,
    required this.scale,
    this.back = false,
    this.polaroid = false,
    this.film = false,
    this.vinyl = false,
    this.stamp = false,
  });

  final Widget child;

  /// 与卡片画面元素同一个缩放系数，列数越多圆角 / 相框越小
  final double scale;

  /// 是否是需要垫在主图下面的底卡
  final bool back;

  /// 是否是底部留白的拍立得相框
  final bool polaroid;

  /// 是否是深色胶片框（横向画幅）
  final bool film;

  /// 是否是黑胶唱片相框
  final bool vinyl;

  /// 是否是邮票相框
  final bool stamp;

  @override
  Widget build(BuildContext context) {
    if (film) return _FilmPrint(scale: scale, child: child);
    if (vinyl) return _VinylPrint(scale: scale, child: child);
    if (stamp) return _StampPrint(scale: scale, child: child);
    // 相框 3.5~7.5px：列数多时卡片小，固定厚度会显得太笨重
    final double frame = (back ? 4 * scale : 5.5 * scale)
        .clamp(3.5, 7.5)
        .toDouble();
    // 拍立得底部留白约为其它三边的 2.4 倍，是它最好认的特征
    final double bottomFrame = polaroid ? frame * 2.4 : frame;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 圆角同时受卡片缩放和这一层实际短边约束：瀑布墙的窄条、
        // 立方体的顶面 / 右面如果仍用大圆角会变成胶囊，棱角就没了。
        final shortest = constraints.biggest.shortestSide;
        final baseRadius = (16 * scale).clamp(10.0, 20.0).toDouble();
        final innerRadius = math.min(baseRadius, shortest * 0.18);
        return Container(
          padding: EdgeInsets.fromLTRB(frame, frame, frame, bottomFrame),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(innerRadius + frame),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: back ? 0.10 : 0.16),
                blurRadius: (back ? 9 : 16) * scale,
                offset: Offset(0, (back ? 3 : 7) * scale),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(innerRadius),
            child: child,
          ),
        );
      },
    );
  }
}

/// 黑胶唱片相框：黑色圆盘 + 同心纹 + 中央圆形照片标签 + 中心孔。
class _VinylPrint extends StatelessWidget {
  const _VinylPrint({required this.child, required this.scale});

  final Widget child;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final hole = (7 * scale).clamp(4.0, 9.0).toDouble();
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 14 * scale,
            offset: Offset(0, 5 * scale),
          ),
        ],
      ),
      child: ClipOval(
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(painter: _VinylDiscPainter()),
            Center(
              child: FractionallySizedBox(
                widthFactor: 0.52,
                heightFactor: 0.52,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xFFE6D6AE),
                      width: 1.4,
                    ),
                  ),
                  child: ClipOval(child: child),
                ),
              ),
            ),
            Center(
              child: Container(
                width: hole,
                height: hole,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF121212),
                  border: Border.all(color: const Color(0xFF4A4A4A)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 黑胶盘面：深灰径向底色 + 一圈圈细纹 + 一道高光弧。
class _VinylDiscPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final disc = Paint()
      ..shader = const RadialGradient(
        colors: [Color(0xFF2C2C2C), Color(0xFF111111)],
        stops: [0.18, 1],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, disc);

    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.white.withValues(alpha: 0.055);
    for (var r = radius * 0.30; r < radius * 0.96; r += radius * 0.045) {
      canvas.drawCircle(center, r, groove);
    }

    final highlight = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * 0.03
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.10);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius * 0.82),
      -2.4,
      1.1,
      false,
      highlight,
    );
  }

  @override
  bool shouldRepaint(_VinylDiscPainter oldDelegate) => false;
}

/// 邮票相框：白色齿孔边 + 照片。
///
/// 齿孔只切白色边框，内边距大于齿孔半径，照片不会被啃到。
class _StampPrint extends StatelessWidget {
  const _StampPrint({required this.child, required this.scale});

  final Widget child;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final notch = (1.9 * scale).clamp(1.1, 2.6).toDouble();
    final pad = (4.2 * scale).clamp(2.4, 5.0).toDouble();
    return PhysicalShape(
      clipper: StampClipper(notch: notch, spacing: notch * 2.6, radius: 1.6),
      color: Colors.white,
      elevation: 2,
      shadowColor: Colors.black.withValues(alpha: 0.28),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.all(pad),
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(
              color: Colors.black.withValues(alpha: 0.10),
              width: 0.6,
            ),
            borderRadius: BorderRadius.circular(1.2),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(1.0),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 胶片相框：深色边框 + 上下两排白色齿孔。
///
/// 齿孔用 CustomPaint 画在相框留白上，不在照片内部，所以不会挡画面；
/// 画幅是横向的，与其它白框照片一眼就能区分。
class _FilmPrint extends StatelessWidget {
  const _FilmPrint({required this.child, required this.scale});

  final Widget child;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final edge = (6 * scale).clamp(3.5, 7.0).toDouble();
    final radius = (7 * scale).clamp(4.0, 9.0).toDouble();
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF17181A),
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 12 * scale,
            offset: Offset(0, 5 * scale),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: edge, vertical: edge),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius * 0.42),
              child: child,
            ),
          ),
          IgnorePointer(
            child: CustomPaint(painter: _FilmHolesPainter(edge: edge)),
          ),
        ],
      ),
    );
  }
}

/// 胶片上下留白里的白色齿孔；间距随相框厚度一起缩。
class _FilmHolesPainter extends CustomPainter {
  const _FilmHolesPainter({required this.edge});

  final double edge;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white.withValues(alpha: 0.55);
    final holeWidth = edge * 0.9;
    final holeHeight = edge * 0.42;
    final gap = holeWidth * 1.8;
    final radius = Radius.circular(holeHeight / 2);
    for (
      var x = edge * 0.6;
      x + holeWidth <= size.width - edge * 0.6;
      x += holeWidth + gap
    ) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, edge * 0.28, holeWidth, holeHeight),
          radius,
        ),
        paint,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            x,
            size.height - edge * 0.28 - holeHeight,
            holeWidth,
            holeHeight,
          ),
          radius,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FilmHolesPainter oldDelegate) =>
      oldDelegate.edge != edge;
}

/// 相册页顶部的搜索入口。
///
/// 外观是一颗与筛选胶囊同风格的搜索框，但实际只是按钮：真正的输入框在
/// [GallerySearchPage] 里。外观与飞行占位共用 [GallerySearchBox]，Hero
/// 落位换回真身时不会因为圆角 / 字号 / 图标尺寸不同而轻跳。
class _SearchEntry extends StatelessWidget {
  const _SearchEntry({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      // 左右 16 与 AI 功能卡、相册网格对齐；上 2 只留一点呼吸。
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
      // 与搜索页的输入框共享同一个 Hero 元素：进场时从这里起飞。
      child: Hero(
        tag: gallerySearchBoxHeroTag,
        child: GallerySearchBox(onTap: onTap),
      ),
    );
  }
}

class _CoverImage extends StatelessWidget {
  const _CoverImage({required this.item, this.cacheWidth = 600});

  /// 原条目：可能是单张图片/视频，也可能是项目束
  final MediaItem item;

  /// 解码宽度；主图用 600，垫在后面的小照片可以用更小的值省内存
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    final repo = context.read<GalleryRepository>();
    // 项目束没有自己的文件：用内部第一张图当封面
    final resolved = item.isBundle ? (repo.bundleCover(item) ?? item) : item;
    final file = repo.fileOf(resolved);

    if (!resolved.isVideo) {
      // 静态图直接解码，交给框架的图片缓存复用
      return Image.file(
        file,
        fit: BoxFit.cover,
        // 默认 600 宽解码：卡片最多两三百逻辑像素，再大只是浪费内存
        cacheWidth: cacheWidth,
        // 换封面/重建时保留上一帧，避免闪白
        gaplessPlayback: true,
        // 文件被删或读失败：退成纯色块，不让整个网格报错
        errorBuilder: (context, error, stack) => Container(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
        ),
      );
    }

    // 视频没有现成图片：异步取一帧；默认 320 像素，卡片尺寸够用
    return FutureBuilder<String?>(
      future: repo.thumbnails.videoFrame(file.path),
      builder: (context, snapshot) {
        final path = snapshot.data;
        // 还在生成或生成失败都拿不到路径，先显示摄像机占位
        if (path == null) {
          return Container(
            color: Colors.black26,
            alignment: Alignment.center,
            child: const Icon(
              Icons.videocam_rounded,
              color: Colors.white54,
              // 34 的占位图标，居中时大小合适
              size: 34,
            ),
          );
        }
        return Image.file(
          File(path),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          // 帧文件读失败：同样退成深色块，不抛到上层
          errorBuilder: (context, error, stack) =>
              Container(color: Colors.black26),
        );
      },
    );
  }
}
