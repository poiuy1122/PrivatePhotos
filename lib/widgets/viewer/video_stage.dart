// 视频舞台：查看器里视频的播放层，含播放控制、进度条与手势。
// 由 lib/pages/viewer_page.dart 创建（每页一个），active 表示当前
// 是否可见页；离开时暂停，避免划走之后还在后台出声。
//
// 手势分工（全在 Listener 原始指针层，先于 PageView 翻页）：
// * 底部横滑拖进度，底部单击按比例跳转；
// * 左半屏上下滑调亮度，右半屏调音量；双指缩放，长按 2 倍速。
// 这些手势都要和翻页抢，所以没用更省事的 GestureDetector。
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../l10n/l10n.dart';
import '../../models/media_item.dart';
import '../../services/gallery_repository.dart';
import '../../services/native_gallery.dart';
import '../../utils/app_state.dart';
import '../../utils/formatters.dart';
import 'video_poster.dart';
import 'viewer_chrome.dart';

/// 视频播放舞台。
///
/// 控制器在 initState 里创建、dispose 里释放；这里不自动播放，用户点
/// 中央按钮（或双击画面）才开始，避免一进查看器就出声。
class VideoStage extends StatefulWidget {
  const VideoStage({
    super.key,
    // 视频条目；换页时父级会传新的 item，State 保持不变
    required this.item,
    required this.active,
    required this.chromeVisible,
    required this.onToggleChrome,
    this.lightChrome = false,
    this.autoPlay = false,
    this.onPlayingChanged,
  });

  /// 要播放的视频
  final MediaItem item;

  /// 是否为当前可见页：由 true 变 false 时暂停（省电，也避免后台出声）
  final bool active;

  /// 控制条是否可见；中央按钮与底部进度条都跟着它淡入淡出
  final bool chromeVisible;

  /// 单击画面：切换控制条显隐
  final VoidCallback onToggleChrome;

  /// 浅色主题且控制条可见：白底黑图标；自动隐藏时回到黑底白图标
  final bool lightChrome;

  /// 翻页进入本页时是否自动播放。
  ///
  /// 由查看器在手动翻页的瞬间决定：上一页视频正在播放、且本页也是视频时
  /// 置 true，让播放状态随翻页延续；从照片翻过来或上一页已暂停则为 false。
  /// 本组件只消费一次，并且总是从 0 开始播。
  final bool autoPlay;

  /// 播放状态变化回调（仅在真正变化时触发一次）。
  ///
  /// 查看器用它记录「翻页前上一页是否在播放」。约定回调里不要 setState：
  /// 暂停可能发生在父级 build 期间，重建父级会触发框架断言。
  final ValueChanged<bool>? onPlayingChanged;

  @override
  State<VideoStage> createState() => _VideoStageState();
}

/// 视频舞台的状态。
///
/// 控制器是 native 资源，创建/释放必须成对；初始化是异步的，期间先铺
/// 网格缓存的封面（没有封面就留空），不再显示转圈。
class _VideoStageState extends State<VideoStage> {
  /// 播放器控制器；初始化完成前可能为 null
  VideoPlayerController? _controller;

  /// 是否还在 initialize()；期间只铺缓存封面
  bool _initializing = true;

  /// 封面 → 视频首帧的交叉淡入是否已经结束。
  ///
  /// 初始化完成后的第一帧先把缓存封面盖在视频纹理上，再用 180ms 淡出；
  /// 结束时把这层移除，平时只保留纹理下方用于垫底的封面。
  bool _posterFaded = false;

  /// 自动播放标记：父级置 [VideoStage.autoPlay] 后只消费一次，
  /// 避免同一页反复获得焦点时每次都自动播放。
  bool _autoPlayPending = false;

  /// 上一次上报给父级的播放状态；null 表示还没上报过。
  bool? _reportedPlaying;

  /// 初始化失败的原因；非空时整页显示 [StageError]。
  ///
  /// 这里存类型而不是文案：错误在异步初始化里产生，界面文案在 build 里
  /// 按当前语言取，切换语言时也能跟着更新。
  _VideoFailure? _failure;

  /// 是否正在拖底部 Slider：拖动时用 _dragValue 覆盖真实进度，
  /// 否则每帧回调都会把滑块拽回去
  bool _dragging = false;

  /// 是否处于长按 2 倍速中
  bool _speedBoost = false;

  /// 拖动 Slider 时的临时进度（按 0~1 比例存，避免总时长变化时错位）
  double _dragValue = 0;

  // 手势状态：全部按原始指针自己算，见文件头的分工说明
  /// 当前缩放倍数（1 = 适应屏幕）
  double _zoom = 1;

  /// 每次缩放开始时的倍数，ScaleUpdate 的 scale 是相对它的增量
  double _zoomStart = 1;

  /// 画面平移量（像素），只在放大后才有意义
  Offset _pan = Offset.zero;

  /// 本次缩放开始时的平移量
  Offset _panStart = Offset.zero;

  /// 第一根手指按下时的位置；抬起时用它算「是不是点击」
  Offset? _pointerDown;

  /// 当前按在屏幕上的手指数，回到 0 才认为一次触摸结束
  int _activePointers = 0;

  /// 本次触摸是否出现过双指（出现后忽略单击/调整/拖动）
  bool _pinchSeen = false;

  /// 亮度/音量指示条是否显示
  bool _adjusting = false;

  /// 正在调的是亮度还是音量（左半屏亮度、右半屏音量）
  _AdjustKind? _adjustKind;

  /// 亮度缓存（0~1）：下次手势从上次的值继续，而不是回到 0.5
  double _brightness = 0.5;

  /// 音量缓存；0.6 是保守初值，不主动改系统音量，只在用户滑过之后保留
  double _volume = 0.6;

  /// 指示条上显示的当前值（跟手变化）
  double _adjustValue = 0;

  /// 上一次移动事件相对起点的纵向位移，用来取两次事件之间的增量。
  /// 亮度/音量按增量累计，而不是把总位移映射回起点的值。
  double _adjustLastDy = 0;

  /// 松手后延迟隐藏指示条的计时器，连续调整时不闪
  Timer? _adjustTimer;

  // 底部进度区：点按 = 播放/暂停，左右滑 = 拖动进度
  bool _seekZoneDown = false;

  /// 是否正在横滑拖进度
  bool _seeking = false;

  /// 双击判定窗口；也用作单击切换信息栏的缓冲时间。
  static const Duration _doubleTapWindow = Duration(milliseconds: 420);

  /// 两次点击落点的最大距离，避免分开的两次单击被误判成双击。
  static const double _doubleTapSlop = 90;

  /// 上一次抬手的时间与位置，用来判定双击窗口内的双击
  DateTime? _lastUpAt;
  Offset? _lastUpPos;

  /// 单击切换信息栏的缓冲计时器：双击命中时取消，详情栏不会先闪一下。
  Timer? _tapToggleTimer;

  /// 拖动进度开始时的播放位置（毫秒）
  double _seekStartMs = 0;

  /// 拖动中待提交的位置（毫秒），抬起时才真正 seekTo
  double _seekValueMs = 0;

  /// 底部可交互区域高度（进度条 + 一点余量）
  /// 底部拖动进度的检测区（从 140 缩小 40）
  // 取 100 而不是底栏实际高度：手指常落在进度条上方一点，
  // 留余量才不会「想拖进度却变成调音量」；再大又会挤掉调音量的区域
  static const double _seekZoneHeight = 100;

  /// 底部「单击跳转进度」的检测区
  static const double _tapSeekHeight = 40;

  NativeGallery get _native => context.read<NativeGallery>();

  /// 长按开始 2× 倍速。
  ///
  /// 暂停状态下不改实际速度（改了也听不出来），但仍显示提示条，
  /// 让用户确认手势已经被识别；恢复播放时会从 1× 开始，符合预期。
  void _startBoost() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    // 长按本身没有画面变化，用中等触感确认「已经进倍速」
    HapticFeedback.mediumImpact();
    if (controller.value.isPlaying) {
      controller.setPlaybackSpeed(2.0);
    }
    setState(() => _speedBoost = true);
  }

  /// 长按结束恢复 1×。
  ///
  /// 不在倍速中就直接返回：长按取消/抬起都会走到这里，
  /// 没做过改动就不必再触发一次 setState。
  void _endBoost() {
    if (!_speedBoost) return;
    _controller?.setPlaybackSpeed(1.0);
    setState(() => _speedBoost = false);
  }

  @override
  void initState() {
    super.initState();
    _autoPlayPending = widget.autoPlay;
    _setup();
  }

  /// 初始化播放器：先查文件，再建 controller，最后才挂进度监听。
  ///
  /// 顺序有讲究：
  /// 1. 文件不存在时直接给可读的错误，不让 player 抛底层异常；
  /// 2. initialize 之前挂 _onTick 会拿到一堆未就绪的 value，
  ///    既浪费重建也没有可用信息，所以放到 initialize 之后；
  /// 3. 不自动播放——查看器里连续翻页，自动播放会一路出声。
  Future<void> _setup() async {
    final repo = context.read<GalleryRepository>();
    final file = repo.fileOf(widget.item);
    if (!await file.exists()) {
      if (mounted) {
        setState(() {
          _failure = _VideoFailure.fileMissing;
          _initializing = false;
        });
      }
      return;
    }
    final controller = VideoPlayerController.file(file);
    _controller = controller;
    try {
      await controller.initialize();
      await controller.setLooping(false);
      // 关键：不自动播放，等用户点按
      if (!mounted) {
        // 初始化期间被划走/关掉：没人用这个 controller 了，就地释放
        await controller.dispose();
        return;
      }
      // 暂停状态下做一次极小的 seek，强制解码器把首帧送进纹理。
      // 个别机型 / 编码在 prepare 完成后不会主动刷新画面，表现为进入
      // 查看器后视频区域一直是空的，看起来像「首帧加载失败」。
      try {
        await controller.seekTo(const Duration(milliseconds: 1));
      } catch (error) {
        debugPrint('视频首帧 seek 失败: $error');
      }
      controller.addListener(_onTick);
      setState(() => _initializing = false);
      // 翻页进来时若已被标记自动播放，初始化完成后立刻从头播放。
      _autoPlayFromStart();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _failure = _VideoFailure.playbackFailed;
        _initializing = false;
      });
      // 这里只打日志：错误详情对用户没有意义，界面给统一文案即可
      debugPrint('视频初始化失败: $error');
    }
  }

  /// 播放器的值（位置、缓冲、播放状态）变化回调。
  ///
  /// 播放中会高频触发，这里无差别 setState 重建整个舞台；
  /// 单页查看器同时只有一个视频在播，成本可以接受，
  /// 但不要在这个回调里再做额外计算或动画。
  void _onTick() {
    if (!mounted) return;
    // 播放状态变化先上报：查看器翻页时据此决定下一页要不要接着播。
    _reportPlaying();
    setState(() {});
  }

  /// 把播放状态上报给父级，只在真正变化时触发一次。
  ///
  /// 父级只用它维护一个普通集合（不重建页面），所以播放器回调里
  /// 可以直接调用，不必再调度到下一帧。
  void _reportPlaying() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final playing = controller.value.isPlaying;
    if (playing == _reportedPlaying) return;
    _reportedPlaying = playing;
    widget.onPlayingChanged?.call(playing);
  }

  /// 消费一次自动播放标记：从头播放本页视频。
  ///
  /// 只在本页仍是可见页时真正播放；控制器尚未就绪时保留标记，
  /// 等 _setup 完成或下次激活时再试。先 seek 到 0 再 play，
  /// 保证即使之前看过一半也从开头开始。
  Future<void> _autoPlayFromStart() async {
    if (!_autoPlayPending || !widget.active) return;
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    _autoPlayPending = false;
    try {
      await controller.seekTo(Duration.zero);
    } catch (error) {
      debugPrint('自动连播回到开头失败: $error');
    }
    // seek 期间可能已经划走或页面销毁：不再出声。
    if (!mounted || !widget.active) return;
    await controller.play();
  }

  /// 播放/暂停切换：中央大按钮与底栏小按钮共用。
  ///
  /// 未初始化时静默忽略——刚进页面的一两帧里按钮已可见但 controller
  /// 还没就绪，这里报错只会制造无意义的崩溃。
  void _playPause() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      controller.pause();
    } else {
      controller.play();
    }
    setState(() {});
  }

  @override
  void didUpdateWidget(covariant VideoStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 父级刚标记「这一页要自动播放」：记下来，等本页激活后消费。
    final autoPlayRequested = widget.autoPlay && !oldWidget.autoPlay;
    if (autoPlayRequested) _autoPlayPending = true;
    // 被划出屏幕就暂停：PageView 会保留相邻页，不暂停会同时有两个
    // 视频在播放（出声、耗电），回来时也保持暂停，由用户决定是否续播
    if (oldWidget.active && !widget.active) {
      _controller?.pause();
      // 还没开始播就被划走：这次「随翻页延续」的目标已经失效。
      _autoPlayPending = false;
    } else if ((!oldWidget.active && widget.active) || autoPlayRequested) {
      // 从正在播放的视频翻到本页：初始化若已完成，立刻从头播放；
      // 没完成则由 _setup 在就绪后接手。
      _autoPlayFromStart();
    }
    // 换成另一条视频时重新播一次封面淡入（正常情况 key 变了会新建 State，
    // 这里只是兜底）。
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.relativePath != widget.item.relativePath) {
      _posterFaded = false;
    }
  }

  @override
  void dispose() {
    // 计时器回调里会 setState：不取消的话，销毁后触发会报错
    _adjustTimer?.cancel();
    _tapToggleTimer?.cancel();
    // 先摘监听再 dispose：dispose 过程中也可能有 value 回调
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    super.dispose();
  }

  // ---------------- 手势：缩放 / 亮度音量 ----------------

  /// 缩放开始：记下起点。
  ///
  /// ScaleUpdate 的 scale/focalPointDelta 都是相对手势起点的增量，
  /// 不保存起点就会出现「越缩越快」或平移量瞬间跳变。
  void _onScaleStart(ScaleStartDetails details) {
    _zoomStart = _zoom;
    _panStart = _pan;
  }

  /// 缩放/平移中：双指缩放，放大后单指拖动画面。
  ///
  /// 每次 update 都 setState，因为要跟手；但计算本身很轻（几次乘加），
  /// 不会成为掉帧点。
  void _onScaleUpdate(ScaleUpdateDetails details) {
    setState(() {
      if (details.pointerCount >= 2) {
        // 判定更松：1.45 次幂放大微小捏合的效果，小幅移动也能看到缩放
        _zoom = (_zoomStart * math.pow(details.scale, 1.45)).clamp(1.0, 5.0);
        // 1.2 的倍率：手指移动 1px 画面移 1.2px，放大后有“推着走”的跟手度
        _pan = _panStart + details.focalPointDelta * 1.2;
      } else if (_zoom > 1) {
        // 单指且已放大：拖动画面看细节；未放大时不接管，留给 PageView 翻页
        _pan += details.focalPointDelta;
      }
    });
  }

  /// 开始亮度/音量调节：用上一次的值作为起点，并弹一次轻触感。
  void _startAdjust(_AdjustKind kind) {
    _adjustKind = kind;
    _adjustValue = kind == _AdjustKind.brightness ? _brightness : _volume;
    setState(() => _adjusting = true);
    HapticFeedback.selectionClick();
  }

  /// 按本次移动的纵向位移增量累计更新亮度/音量。
  ///
  /// [deltaY] 只是两次移动事件之间的位移，不是整次手势的总位移：
  /// 每次把这一小段换算成百分比加在当前值上。相比「总位移映射回起点值」，
  /// 滑到顶/底后反向滑动会立刻响应，不会先“回卷”超出的距离。
  /// 除调值外还会重置 900ms 的隐藏计时器——连续上下滑时指示条一直亮着，
  /// 停手后才淡出。
  void _updateAdjust(double deltaY) {
    final kind = _adjustKind;
    if (kind == null) return;
    // 手感：向上滑变大，每累计 450px 走完 100%；
    // 每帧限幅 6%：快速滑动时不会从 0 直接跳到 100，看起来像“跟手”而不是闪
    final step = (-deltaY / 450).clamp(-0.06, 0.06);
    // 下限 0.02 而非 0：全黑/全静音后用户可能找不到界面，留一点可恢复
    final next = (_adjustValue + step).clamp(0.02, 1.0);
    // 变化小于 0.1% 就不重建：连续手势末尾常出现这种微小增量
    if ((next - _adjustValue).abs() < 0.001) return;
    setState(() => _adjustValue = next);
    if (kind == _AdjustKind.brightness) {
      _brightness = next;
      _native.setBrightness(next);
    } else {
      _volume = next;
      _native.setVolume(next);
    }
    _adjustTimer?.cancel();
    // 900ms 后再淡出：给用户留出“松手后还能再看一眼数值”的时间
    _adjustTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _adjusting = false);
    });
  }

  /// 手指按下：累计手指数，并判断是否落在底部进度区。
  ///
  /// 第二根手指一落下就切到「双指模式」：取消进行中的调整/拖动，
  /// 立刻锁住外层翻页（holdPinchLock）——否则 PageView 可能在
  /// 第二指刚落下时就把这一页判成横滑，画面直接翻走。
  void _onPointerDown(PointerDownEvent event) {
    _activePointers++;
    if (_activePointers > 1) {
      // 双指优先：立刻取消亮度/音量、进度拖动与底部锁，交给缩放手势
      _pinchSeen = true;
      _adjusting = false;
      _adjustTimer?.cancel();
      _seeking = false;
      _seekZoneDown = false;
      kViewerBottomLock.value = false;
      holdPinchLock();
      // 清掉起点：之后的 move 不再按「单指拖动」处理
      _pointerDown = null;
      _seekZoneDown = false;
      return;
    }
    _pointerDown = event.localPosition;
    // 新一次触摸重新累计，上一段手势的位移不带进来
    _adjustLastDy = 0;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    // 底部安全区要一起扣掉：进度条本身就在安全区上方
    _seekZoneDown =
        event.localPosition.dy > screenHeight - bottomInset - _seekZoneHeight;
    // 底部按下时先锁住翻页，抬起再解开
    if (_seekZoneDown) kViewerBottomLock.value = true;
    _seeking = false;
  }

  /// 手指移动：按落点位置分流成「拖进度」或「调亮度/音量」。
  ///
  /// 这里自己算方向而不是依赖 GestureDetector：底部进度区与中间区域
  /// 的语义不同，需要先看落点再决定认哪种滑动。
  void _onPointerMove(PointerMoveEvent event) {
    final start = _pointerDown;
    // 已放大时单指留给平移画面（由 ScaleUpdate 处理），这里不再分流
    if (start == null || _activePointers > 1 || _pinchSeen || _zoom > 1.01) {
      return;
    }
    final delta = event.localPosition - start;
    if (delta.distance < 12) return; // 小位移交给点按处理
    // 底部区域：横滑拖动进度（幅度随视频长度自适应）
    if (_seekZoneDown) {
      if (!_seeking) {
        // 水平必须明显大于竖直（14px 且 1.2 倍）才认成拖进度，
        // 斜着滑的时候不抢手势，避免误触
        if (delta.dx.abs() < 14 || delta.dx.abs() < delta.dy.abs() * 1.2) {
          return;
        }
        final controller = _controller;
        if (controller == null) return;
        _seekStartMs = controller.value.position.inMilliseconds.toDouble();
        _seekValueMs = _seekStartMs;
        _seeking = true;
        // 进入拖动态的确认触感：之后画面只在松手时才 seek
        HapticFeedback.selectionClick();
      }
      final controller = _controller;
      if (controller == null) return;
      final durationMs = controller.value.duration.inMilliseconds.toDouble();
      // 幅度随视频长度自适应：横滑约 1600px 走完整段，短视频也不会一点就到底
      final msPerPx = durationMs > 0
          ? (durationMs / 1600).clamp(8.0, 300.0)
          : 40.0;
      final targetMs = (_seekStartMs + delta.dx * msPerPx).clamp(
        0.0,
        durationMs > 0 ? durationMs : 0.0,
      );
      // 单帧最多前进 400ms：快速甩动时预览时间也不会跳得太离谱
      final step = (targetMs - _seekValueMs).clamp(-400.0, 400.0);
      setState(() => _seekValueMs += step);
      return;
    }
    if (!_adjusting) {
      // 走过 12px 死区后仍可能是抖动（上面 seek 分支提前 return 的情况），
      // 再挡一次，只有明确纵向位移才进入亮度/音量
      if (delta.distance < 12) return;
      if (delta.dy.abs() <= delta.dx.abs() * 1.15) return; // 横向滑动不做处理
      final width = MediaQuery.sizeOf(context).width;
      // 以屏幕中线分界：左半屏亮度、右半屏音量，符合多数播放器习惯
      _startAdjust(
        start.dx < width / 2 ? _AdjustKind.brightness : _AdjustKind.volume,
      );
      // 起手死区里的位移不计入累计，从识别为调节的这一刻开始算
      _adjustLastDy = delta.dy;
    }
    // 累计计算：只取本次事件相对上一次事件的位移增量
    final stepY = delta.dy - _adjustLastDy;
    _adjustLastDy = delta.dy;
    _updateAdjust(stepY);
  }

  /// 抬手：判定这次是单击/双击、拖过进度，还是什么都不做。
  ///
  /// 优先级：双指收尾 → 拖过/调过就不算点击 → 底部点按跳转 →
  /// 双击播放/暂停 → 单击切换信息栏（延迟到双击窗口结束，避免双击时闪栏）。
  void _onPointerUp(PointerUpEvent event) {
    // 双指过程中抬起任何一根手指：只收尾，不触发单击/双击
    if (_pinchSeen) {
      _activePointers = (_activePointers - 1).clamp(0, 8);
      if (_activePointers == 0) {
        _pinchSeen = false;
        _resetPointer();
      }
      return;
    }
    final start = _pointerDown;
    // 没有起点（如从双指切换过来）就当成“移动过”，不触发点击
    final moved = start == null
        ? 999.0
        : (event.localPosition - start).distance;
    // 14px 内仍算点击：手指按在屏幕上难免有 1~2mm 的抖动
    if (!_seeking && !_adjusting && moved < 14 && _zoom <= 1.01) {
      final screenHeight = MediaQuery.sizeOf(context).height;
      final bottomInset = MediaQuery.paddingOf(context).bottom;
      final inTapSeekZone =
          event.localPosition.dy > screenHeight - bottomInset - _tapSeekHeight;
      if (inTapSeekZone) {
        // 单击底部不同位置：按横向比例跳到对应时间点
        final controller = _controller;
        if (controller != null && controller.value.isInitialized) {
          final width = MediaQuery.sizeOf(context).width;
          final durationMs = controller.value.duration.inMilliseconds;
          if (durationMs > 0 && width > 0) {
            final ratio = (event.localPosition.dx / width).clamp(0.0, 1.0);
            controller.seekTo(
              Duration(milliseconds: (durationMs * ratio).round()),
            );
          }
        }
      } else {
        final now = DateTime.now();
        final lastAt = _lastUpAt;
        // 双击阈值比系统（约 300ms）宽：全屏看视频时用户愿意“慢一点但准确”；
        // 落点收到 90px，避免两次分开的单击被误判成双击
        final isDouble =
            lastAt != null &&
            now.difference(lastAt) <= _doubleTapWindow &&
            (_lastUpPos == null ||
                (_lastUpPos! - event.localPosition).distance < _doubleTapSlop);
        _lastUpAt = now;
        _lastUpPos = event.localPosition;
        final pendingToggle = _tapToggleTimer;
        if (isDouble) {
          // 命中双击：清掉记录与单击缓冲，只播放/暂停，不切换信息栏
          pendingToggle?.cancel();
          _tapToggleTimer = null;
          _lastUpAt = null;
          _playPause();
        } else {
          // 上一次单击已确定不是双击（落点差太远）：先补上它的切换，
          // 再为本次单击重新开始缓冲
          if (pendingToggle != null) {
            pendingToggle.cancel();
            widget.onToggleChrome();
          }
          // 单击延迟到双击窗口结束才切换信息栏：
          // 这样第二下点击到来时详情栏不会先闪一下
          _tapToggleTimer = Timer(_doubleTapWindow, () {
            _tapToggleTimer = null;
            if (mounted) widget.onToggleChrome();
          });
        }
      }
    }
    _resetPointer();
  }

  /// 一次触摸的收尾：提交进度、解锁、清空计数。
  ///
  /// 点击、拖动、双指、取消四条路径最后都会走到这里，
  /// 清理集中在一处，避免哪条分支漏了解锁、外层永远翻不了页。
  void _resetPointer() {
    if (_seeking) {
      // 拖动时只更新预览，到这里才真正 seek（减少解码器来回跳）
      _controller?.seekTo(Duration(milliseconds: _seekValueMs.round()));
      _seeking = false;
    }
    _seekZoneDown = false;
    // 底部锁必须立刻解开：拖完进度若还锁着，用户会以为查看器卡死
    kViewerBottomLock.value = false;
    // 双指锁走延迟释放（内部 250ms），等 PageView 把当前手势判定完
    releasePinchLock();
    _activePointers = 0;
    _pointerDown = null;
    if (_adjusting) {
      _adjustTimer?.cancel();
      // 500ms 后才隐藏：双指刚结束还想再看一眼刚才调到的数值
      _adjustTimer = Timer(const Duration(milliseconds: 500), () {
        if (mounted) setState(() => _adjusting = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    if (_failure != null) {
      return StageError(
        message: _failure == _VideoFailure.fileMissing
            ? s.viewerVideoMissing
            : s.viewerVideoPlaybackFailed,
      );
    }
    final controller = _controller;
    if (_initializing ||
        controller == null ||
        !controller.value.isInitialized) {
      // 初始化期间只铺缓存封面，不再叠转圈：封面本身就是首帧占位，
      // 转圈压在画面中心反而像卡住了。高清帧会叠在封面上淡入。
      return VideoPoster(item: widget.item);
    }
    final value = controller.value;
    final duration = value.duration;
    final position = _dragging
        ? Duration(milliseconds: (_dragValue * duration.inMilliseconds).round())
        : value.position;
    // 少数编码器给不出显示宽高比（返回 0），回退 16:9：
    // AspectRatio 要求正数，传 0 会直接断言失败
    final aspect = value.aspectRatio > 0 ? value.aspectRatio : 16 / 9;

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: (_) => _resetPointer(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onScaleStart: _onScaleStart,
        onScaleUpdate: _onScaleUpdate,
        onLongPressStart: (_) => _startBoost(),
        onLongPressEnd: (_) => _endBoost(),
        onLongPressCancel: _endBoost,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 视频纹理之下垫一层缓存封面：个别机型 / 编码在初始化完成后
            // 的头一两帧里纹理还是空的，露出底色就会像「首帧没加载出来」。
            // 视频画面一旦真正渲染就会盖住它，不影响正常播放。
            Positioned.fill(
              child: VideoPoster(item: widget.item, allowFetch: false),
            ),
            ClipRect(
              child: Transform.translate(
                offset: _pan,
                child: Transform.scale(
                  scale: _zoom,
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: aspect,
                      child: VideoPlayer(controller),
                    ),
                  ),
                ),
              ),
            ),
            // 封面 → 视频首帧的交叉淡入：初始化完成后的第一帧先把同一张
            // 缓存封面盖在视频纹理上，再用 180ms 淡出（与图片查看器一致），
            // 避免封面硬切成视频首帧时闪一下。结束后移除这一层。
            if (!_posterFaded)
              Positioned.fill(
                child: IgnorePointer(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 1, end: 0),
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    onEnd: () {
                      if (mounted) setState(() => _posterFaded = true);
                    },
                    builder: (context, opacity, child) =>
                        Opacity(opacity: opacity, child: child),
                    child: VideoPoster(item: widget.item, allowFetch: false),
                  ),
                ),
              ),
            // 播放/暂停：常驻屏幕正中，随信息栏一起自动隐藏
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !widget.chromeVisible,
                child: Center(
                  child: AnimatedOpacity(
                    opacity: widget.chromeVisible ? 1 : 0,
                    // 200ms 与底部进度栏一致：上下两块一起淡入淡出
                    duration: const Duration(milliseconds: 200),
                    // 中央大按钮：唯一的播放/暂停入口
                    child: GestureDetector(
                      onTap: _playPause,
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        // 68 直径：比默认 FAB 略小，不挡画面主体；
                        // 图标 38 保证在深浅两种背景上都看得清
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          color: widget.lightChrome
                              ? Colors.white
                              : Colors.black.withValues(alpha: 0.42),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          value.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: widget.lightChrome
                              ? Colors.black87
                              : Colors.white,
                          size: 38,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // 长按倍速提示
            Positioned(
              // 顶栏下方约 64：不压返回键与标题，又尽量靠近顶部，
              // 不遮挡画面中心的内容
              top: MediaQuery.paddingOf(context).top + 64,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _speedBoost ? 1 : 0,
                  // 160ms：长按即出现、松手即消失，比其它提示更“即时”
                  duration: const Duration(milliseconds: 160),
                  child: Center(
                    child: Pill(
                      text: s.viewerSpeedBoost,
                      icon: Icons.fast_forward_rounded,
                    ),
                  ),
                ),
              ),
            ),
            // 亮度 / 音量指示
            Positioned(
              top: 0,
              bottom: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: AnimatedOpacity(
                    opacity: _adjusting ? 1 : 0,
                    // 150ms 是最快的一档：调节过程中指示条要一直在，
                    // 淡入再慢就会有“滑了但没反应”的错觉
                    duration: const Duration(milliseconds: 150),
                    child: _AdjustIndicator(
                      kind: _adjustKind ?? _AdjustKind.brightness,
                      value: _adjustValue,
                    ),
                  ),
                ),
              ),
            ),
            // 拖动进度提示
            Positioned(
              top: 0,
              bottom: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: AnimatedOpacity(
                    opacity: _seeking ? 1 : 0,
                    // 120ms：拖动时几乎瞬间出现，松手立刻消失，
                    // 不拖泥带水，免得挡住要看的画面
                    duration: const Duration(milliseconds: 120),
                    child: Pill(
                      text:
                          '${formatDuration(_seekValueMs.round())}'
                          ' / ${formatDuration(value.duration.inMilliseconds)}',
                      icon: Icons.fast_forward_rounded,
                    ),
                  ),
                ),
              ),
            ),
            // 播放进度条：与顶部信息栏一起自动隐藏
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: !widget.chromeVisible,
                child: AnimatedOpacity(
                  opacity: widget.chromeVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Container(
                    // 上 24：手指通常按在轨道上方，留出余量才算进底栏；
                    // 下 10 + 安全区：进度条不会被系统手势条盖住
                    padding: EdgeInsets.fromLTRB(
                      16,
                      24,
                      16,
                      10 + MediaQuery.paddingOf(context).bottom,
                    ),
                    // 半透明纯色底：不再用「透明→黑」的渐变条，
                    // 同时让画面外背景里的主题效果从栏后透出来。
                    decoration: BoxDecoration(
                      color: (widget.lightChrome ? Colors.white : Colors.black)
                          .withValues(alpha: 0.72),
                    ),
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: _playPause,
                          child: Icon(
                            value.isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            color: widget.lightChrome
                                ? Colors.black87
                                : Colors.white,
                          ),
                        ),
                        Text(
                          formatDuration(position.inMilliseconds),
                          style: TextStyle(
                            color: widget.lightChrome
                                ? Colors.black87
                                : Colors.white,
                            fontSize: 12,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              // 2.5 的细轨：视频画面上越不起眼越好
                              trackHeight: 2.5,
                              // 拇指半径 6（直径 12）够手指点中；
                              // overlay 14 把实际触控热区扩到 28
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 6,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 14,
                              ),
                              activeTrackColor: widget.lightChrome
                                  ? Colors.black87
                                  : Colors.white,
                              inactiveTrackColor: widget.lightChrome
                                  ? Colors.black26
                                  : Colors.white.withValues(alpha: 0.28),
                              thumbColor: widget.lightChrome
                                  ? Colors.black87
                                  : Colors.white,
                            ),
                            child: Slider(
                              value:
                                  (_dragging
                                          ? _dragValue
                                          // 时长未知时退回 0：避免除以 0 得到
                                          // NaN，Slider 会因此断言失败
                                          : (duration.inMilliseconds == 0
                                                ? 0.0
                                                : position.inMilliseconds /
                                                      duration.inMilliseconds))
                                      .clamp(0.0, 1.0),
                              onChangeStart: (v) => setState(() {
                                _dragging = true;
                                _dragValue = v;
                              }),
                              onChanged: (v) => setState(() => _dragValue = v),
                              onChangeEnd: (v) {
                                controller.seekTo(
                                  Duration(
                                    milliseconds: (v * duration.inMilliseconds)
                                        .round(),
                                  ),
                                );
                                setState(() => _dragging = false);
                              },
                            ),
                          ),
                        ),
                        Text(
                          formatDuration(duration.inMilliseconds),
                          style: TextStyle(
                            color: widget.lightChrome
                                ? Colors.black87
                                : Colors.white,
                            fontSize: 12,
                            fontFeatures: const [FontFeature.tabularFigures()],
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
      ),
    );
  }
}

enum _AdjustKind { brightness, volume }

/// 视频初始化失败的两类原因：文件不存在 / 解码播放失败。
enum _VideoFailure { fileMissing, playbackFailed }

/// 亮度/音量的浮层指示：图标 + 进度条 + 百分比。
///
/// 只做展示，真正的系统亮度/音量在 [VideoStage] 里通过平台通道设置。
class _AdjustIndicator extends StatelessWidget {
  const _AdjustIndicator({required this.kind, required this.value});

  /// 当前在调的是亮度还是音量，决定图标
  final _AdjustKind kind;

  /// 0~1 的当前值，直接用于进度条与百分比
  final double value;

  @override
  Widget build(BuildContext context) {
    final percent = (value * 100).round();
    return Container(
      // 132 固定宽：百分比 digits 变化时浮层不会左右伸缩
      width: 132,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        // 0.62 半透明黑：压在亮画面或白字视频上也能读清
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            kind == _AdjustKind.brightness
                ? Icons.brightness_6_rounded
                : Icons.volume_up_rounded,
            color: Colors.white,
            // 22：比数字大一档，扫一眼就知道在调亮度还是音量
            size: 22,
          ),
          const SizedBox(height: 8),
          ClipRRect(
            // 圆角 3 配 4 高：细条两端也保持圆润，不露出直角
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: value,
              minHeight: 4,
              backgroundColor: Colors.white24,
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '$percent%',
            // 11 号是浮层里仍能看清的最小字号；再加粗会显得笨重，
            // 这里只用白色正文
            style: const TextStyle(color: Colors.white, fontSize: 11),
          ),
        ],
      ),
    );
  }
}
