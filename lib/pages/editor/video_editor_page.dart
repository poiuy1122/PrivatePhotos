// 视频编辑页：画面裁切（选比例 / 拖裁切框）+ 起止时间剪裁。
//
// 入口：查看器顶栏的编辑按钮（视频条目）。
// 导出：Android 原生 Media3 Transformer 重新编码；其它平台会明确提示
// 「仅支持 Android」，不会生成一个没裁过的假结果。
//
// 交互：
// * 预览区与查看器一致：AspectRatio + VideoPlayer，不自动播放；
// * 白框是裁切范围，拖动角/边调整，框内拖动平移；
// * 底部 RangeSlider 选保留片段，播放到终点会自动停在起点，方便预览；
// * 完成时可选覆盖原视频或另存为新视频。
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../l10n/l10n.dart';
import '../../models/media_item.dart';
import '../../services/gallery_repository.dart';
import '../../services/native_gallery.dart';
import '../../utils/crop_geometry.dart';
import '../../utils/formatters.dart';
import '../../widgets/editor/crop_overlay.dart';
import '../../widgets/snack.dart';
import 'editor_common.dart';

/// 单个视频的编辑页。
class VideoEditorPage extends StatefulWidget {
  const VideoEditorPage({super.key, required this.item});

  final MediaItem item;

  @override
  State<VideoEditorPage> createState() => _VideoEditorPageState();
}

class _VideoEditorPageState extends State<VideoEditorPage> {
  VideoPlayerController? _controller;
  bool _loading = true;
  bool _saving = false;

  /// 正在走关闭流程：拦住重复的 X / 返回，避免弹两层确认框或连续 pop
  /// 两次把下面的查看器也一起关掉。
  bool _closing = false;
  String? _error;

  /// 当前整帧的像素宽高比；初始化后从播放器取，取不到时回退 16:9
  double _videoAspect = 16 / 9;

  /// 视频总时长（毫秒）
  int _durationMs = 0;

  /// 归一化裁切框（0..1）
  Rect _crop = const Rect.fromLTWH(0, 0, 1, 1);
  int _ratioIndex = 0;

  /// 保留片段（毫秒，闭区间近似）；默认整段
  RangeValues _trim = const RangeValues(0, 0);

  /// 正在拖动的剪裁端点；null 表示没在拖或还没从第一次回调里判断出来。
  _TrimHandle? _trimHandle;

  /// 是否在 RangeSlider 的 onChangeStart / onChangeEnd 之间。
  bool _trimDragging = false;

  /// 气泡里要显示的时间点（毫秒）与已抽到的缩略图路径。
  int _previewTimeMs = 0;
  String? _previewPath;

  /// 是否正等待下一张缩略图（路径为空时显示转圈而不是失败图标）。
  bool _previewLoading = false;

  /// 抽帧同一时间只跑一个；拖动期间后续的位置只标记 [_previewPending]，
  /// 上一张返回后再取最新的一张，避免快速拖动时请求排队。
  bool _previewBusy = false;
  bool _previewPending = false;

  /// 每次开始拖动自增：上一次拖动遗留的抽帧结果回来时据此丢弃，
  /// 不会把旧端点的画面闪进新一轮的气泡。
  int _previewGeneration = 0;

  /// 依赖就绪后只初始化一次；语言切换触发的重建不重复打开播放器。
  bool _setupStarted = false;

  bool get _ready => _controller != null && _controller!.value.isInitialized;

  double get _maxTrimMs => _durationMs <= 0 ? 1 : _durationMs.toDouble();

  int get _trimStartMs => _trim.start.round().clamp(0, _durationMs);

  int get _trimEndMs => _trim.end.round().clamp(_trimStartMs, _durationMs);

  /// 当前拖动端点对应的毫秒数：拖左端预览片段开头，拖右端预览片段结尾。
  int get _trimPreviewTimeMs =>
      _trimHandle == _TrimHandle.end ? _trimEndMs : _trimStartMs;

  double? get _targetAspect =>
      kEditorAspectPresets[_ratioIndex].resolve(_videoAspect);

  bool get _hasChanges {
    final cropChanged = !isFullCrop(_crop);
    // 100ms 容差：RangeSlider 的浮点误差不该被当成「剪过」。
    final trimChanged =
        _trim.start > 100 || (_durationMs > 0 && _trim.end < _durationMs - 100);
    return cropChanged || trimChanged;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_setupStarted) return;
    _setupStarted = true;
    _setup();
  }

  Future<void> _setup() async {
    // 文案在 await 之前取好；之后的提示统一用本次载入时的语言。
    final s = AppStrings.of(context);
    if (!NativeGallery.isSupported) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = s.editorVideoUnsupportedPlatform;
      });
      return;
    }
    final repo = context.read<GalleryRepository>();
    final file = repo.fileOf(widget.item);
    if (!await file.exists()) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = s.editorVideoMissing;
      });
      return;
    }

    final controller = VideoPlayerController.file(file);
    _controller = controller;
    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      final value = controller.value;
      // 少数文件（例如部分 screenrecord/缺少 moov 元数据的 MP4）解码器能
      // 播画面，但报告的 size / duration 是 0；这时退回导入时读到的宽高与
      // 时长，裁切框和剪裁滑杆才有正确坐标系。
      final size = value.size;
      final aspect = (size.width > 0 && size.height > 0)
          ? size.width / size.height
          : (widget.item.width > 0 && widget.item.height > 0)
          ? widget.item.width / widget.item.height
          : 16 / 9;
      final playerDurationMs = value.duration.inMilliseconds;
      final durationMs = playerDurationMs > 0
          ? playerDurationMs
          : widget.item.durationMs;
      controller.addListener(_onTick);
      setState(() {
        _videoAspect = aspect;
        _durationMs = durationMs;
        _trim = RangeValues(0, durationMs <= 0 ? 1 : durationMs.toDouble());
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = s.editorVideoPlayFailed;
      });
      debugPrint('视频编辑预览初始化失败: $error');
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    super.dispose();
  }

  /// 播放器的周期回调：刷新时间文案，并在播放越过剪裁终点时停回起点。
  void _onTick() {
    if (!mounted) return;
    final controller = _controller;
    if (controller == null) return;
    final value = controller.value;
    if (!value.isInitialized) return;
    final posMs = value.position.inMilliseconds.toDouble();
    if (value.isPlaying && posMs >= _trim.end - 60) {
      controller.pause();
      controller.seekTo(Duration(milliseconds: _trimStartMs));
    } else if (value.isPlaying && posMs < _trim.start - 150) {
      controller.seekTo(Duration(milliseconds: _trimStartMs));
    }
    // 播放中每秒会有多次回调；只更新文案与播放按钮，重建很轻。
    setState(() {});
  }

  Future<void> _togglePlay() async {
    final controller = _controller;
    if (controller == null || !_ready || _saving) return;
    if (controller.value.isPlaying) {
      await controller.pause();
      return;
    }
    final posMs = controller.value.position.inMilliseconds;
    if (posMs < _trimStartMs || posMs >= _trimEndMs - 100) {
      await controller.seekTo(Duration(milliseconds: _trimStartMs));
    }
    await controller.play();
  }

  /// 选比例：自由时保留当前裁切框，其它比例取当前中心的最大框。
  void _selectRatio(int index) {
    if (_loading || _saving || !_ready) return;
    if (index == _ratioIndex) return;
    setState(() {
      _ratioIndex = index;
      if (index != 0) {
        final ratio = kEditorAspectPresets[index].resolve(_videoAspect);
        final normalizedAspect = ratio == null ? null : ratio / _videoAspect;
        _crop = centeredCropRect(
          const Rect.fromLTWH(0, 0, 1, 1),
          normalizedAspect,
          center: _crop.center,
        );
      }
    });
  }

  /// 剪裁滑块的实时更新；保证至少保留 300ms，避免导出 0 帧视频。
  void _onTrimChanged(RangeValues values) {
    if (!_ready) return;
    // 先比较原始值判断拖的是哪一端：夹到 300ms 最小片段后，被夹的那一端
    // 可能完全不动，只能靠「哪端变了」反推。
    final startDelta = (values.start - _trim.start).abs();
    final endDelta = (values.end - _trim.end).abs();
    const minGap = 300.0;
    var start = values.start;
    var end = values.end;
    if (end - start < minGap) {
      // 哪一端在动就把哪一端往回推；start 变大说明拖的是左端。
      if (start > _trim.start) {
        start = (end - minGap).clamp(0.0, _maxTrimMs);
      } else {
        end = (start + minGap).clamp(0.0, _maxTrimMs);
      }
    }
    if (end - start < minGap) {
      // 总时长本身不足 300ms：整段保留，不再互相挤。
      start = 0;
      end = _maxTrimMs;
    }
    // 两端都没动说明已经顶在最小片段处继续往外拖；保留上一次的判断，
    // 预览就停在边界那一帧。
    if (startDelta > 0.5 || endDelta > 0.5) {
      _trimHandle = endDelta > startDelta ? _TrimHandle.end : _TrimHandle.start;
    }
    setState(() {
      _trim = RangeValues(start, end);
      if (_trimHandle != null) _previewTimeMs = _trimPreviewTimeMs;
    });
    _refreshTrimPreview();
  }

  void _onTrimStartChange(RangeValues _) {
    _controller?.pause();
    setState(() {
      _trimDragging = true;
      // 端点在第一次 onChanged 才能判断；先清掉上一轮的画面，
      // 免得气泡里闪一下上次拖动留下的帧。
      _trimHandle = null;
      _previewPath = null;
      _previewLoading = false;
      _previewPending = false;
      _previewGeneration++;
    });
  }

  void _onTrimEndChange(RangeValues values) {
    // 松手后跳到片段开头，用户能立刻看到保留范围的第一帧。
    _controller?.seekTo(Duration(milliseconds: values.start.round()));
    if (!_trimDragging) return;
    // 正在跑的抽帧结果回来后会看到 _trimDragging 为 false 自然退出，
    // 这里只负责把气泡收起来。
    setState(() {
      _trimDragging = false;
      _previewPending = false;
    });
  }

  /// 标记「需要一张新缩略图」：不在这里等待，交给 [_pumpTrimPreview]。
  void _refreshTrimPreview() {
    if (!_trimDragging || _trimHandle == null || !_ready) return;
    _previewPending = true;
    // 还没有图时先转圈；已有上一帧的话 loading 只影响失败分支，画面不闪。
    if (!_previewLoading) setState(() => _previewLoading = true);
    if (_previewBusy) return;
    _pumpTrimPreview();
  }

  /// 抽帧循环：一次只等一张；等的时候位置又变了，就再取最新的一张。
  Future<void> _pumpTrimPreview() async {
    _previewBusy = true;
    final generation = _previewGeneration;
    final repo = context.read<GalleryRepository>();
    final path = repo.fileOf(widget.item).path;
    try {
      while (_previewPending &&
          mounted &&
          _trimDragging &&
          _trimHandle != null) {
        _previewPending = false;
        // 100ms 粒度：每个像素都抽一帧既慢，又会在缓存目录堆出大量小文件；
        // 预览气泡上肉眼也分辨不出 100ms 以内的差别。
        final target = (_trimPreviewTimeMs ~/ 100) * 100;
        final thumb = await repo.thumbnails.videoFrame(
          path,
          timeMs: target,
          // 320 与查看器封面同档：气泡只有一百多逻辑像素宽，不再取更大。
          pixels: 320,
        );
        if (!mounted) break;
        // 拖动已结束或已经换了一轮拖动：结果过期，直接放弃。
        if (!_trimDragging || generation != _previewGeneration) break;
        setState(() {
          _previewPath = thumb;
          _previewLoading = false;
        });
      }
    } catch (error) {
      // 预览只是辅助信息：抽帧失败就保留上一张或占位图标，不影响剪裁。
      debugPrint('剪裁预览抽帧失败: $error');
      if (mounted && _trimDragging) {
        setState(() => _previewLoading = false);
      }
    } finally {
      _previewBusy = false;
    }
    // 旧一轮的请求结束时，新一轮可能已经攒了待取的位置；不补这一次，
    // 用户停手不动就等不到新端点的画面。
    if (mounted && _previewPending && _trimDragging && _trimHandle != null) {
      _pumpTrimPreview();
    }
  }

  void _reset() {
    if (_loading || _saving || !_ready) return;
    _controller?.pause();
    setState(() {
      _ratioIndex = 0;
      _crop = const Rect.fromLTWH(0, 0, 1, 1);
      _trim = RangeValues(0, _maxTrimMs);
      // 拖动中点重置时把气泡和待取的帧一起收掉。
      _trimDragging = false;
      _trimHandle = null;
      _previewPending = false;
    });
    _controller?.seekTo(Duration.zero);
  }

  /// 完成：选保存方式 → 二次确认 → 原生导出 → 落库。
  Future<void> _save() async {
    if (_loading || _saving || !_ready || _error != null) return;
    if (!_hasChanges) {
      Navigator.of(context).pop();
      return;
    }
    // 提前读取依赖：后面的保存面板、临时文件 I/O 都是 await，等回来时
    // widget 可能已卸载，届时再访问 context 会触发
    // use_build_context_synchronously。
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    final native = context.read<NativeGallery>();
    final mode = await showEditorSaveSheet(
      context,
      isVideo: true,
      insideBundle: false,
    );
    if (mode == null || !mounted) return;
    if (mode == MediaEditSaveMode.overwrite) {
      final confirmed = await confirmEditorOverwrite(
        context,
        isVideo: true,
        insideBundle: false,
      );
      if (!confirmed || !mounted) return;
    }

    await _controller?.pause();
    setState(() => _saving = true);
    File? temp;
    try {
      final tempDir = await getTemporaryDirectory();
      temp = File(
        '${tempDir.path}/edit_video_${DateTime.now().microsecondsSinceEpoch}.mp4',
      );
      if (await temp.exists()) await temp.delete();

      // 归一化裁切框 → Media3 的 NDC（-1..1，左/右/下/上）。
      // 归一化 y 向下为正，NDC 的 bottom/top 与之相反。
      final left = (_crop.left * 2 - 1).clamp(-1.0, 1.0);
      final right = (_crop.right * 2 - 1).clamp(-1.0, 1.0);
      final bottom = (1 - _crop.bottom * 2).clamp(-1.0, 1.0);
      final top = (1 - _crop.top * 2).clamp(-1.0, 1.0);

      final sourcePath = repo.fileOf(widget.item).path;
      await native.editVideo(
        sourcePath: sourcePath,
        destPath: temp.path,
        cropLeft: left,
        cropRight: right,
        cropBottom: bottom,
        cropTop: top,
        trimStartMs: _trimStartMs,
        trimEndMs: _trimEndMs,
      );
      if (!mounted) return;

      final outcome = await repo.saveEditedVideo(
        source: widget.item,
        editedFile: temp,
        overwrite: mode == MediaEditSaveMode.overwrite,
      );
      if (!mounted) return;
      if (!outcome.ok) {
        setState(() => _saving = false);
        showGallerySnack(context, outcome.error ?? s.editorVideoSaveFailed);
        return;
      }
      final message = mode == MediaEditSaveMode.overwrite
          ? s.editorVideoSavedOverwrite
          : s.editorVideoSavedCopy;
      Navigator.of(context).pop(MediaEditorResult(message));
    } on UnsupportedError catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showGallerySnack(context, error.message ?? s.editorVideoUnsupported);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showGallerySnack(
        context,
        s.editorVideoExportFailed(_friendlyError(error)),
      );
    } finally {
      // 仓库成功接手后临时文件已经被 rename / copy 走了；失败时留在这里
      // 只会白占空间，统一清掉。删除失败不影响结果。
      final leftover = temp;
      if (leftover != null) {
        try {
          if (await leftover.exists()) await leftover.delete();
        } catch (_) {
          // 忽略清理失败
        }
      }
    }
  }

  /// PlatformException 的 message 比 toString 干净；其它错误直接 toString。
  String _friendlyError(Object error) {
    if (error is PlatformException && (error.message?.isNotEmpty ?? false)) {
      return error.message!;
    }
    return error.toString();
  }

  /// 关闭页面前确认：有修改就问一次，保存中则忽略。
  ///
  /// 与图片编辑页相同：有改动时外层 [PopScope] 的 `canPop` 为 false，
  /// `maybePop` 会被同一个回调再拦一次造成无限循环；确认后改用 `pop` 直接关闭。
  Future<void> _handleClose() async {
    if (_saving || _closing) return;
    _closing = true;
    if (_hasChanges) {
      final discard = await confirmEditorDiscard(context);
      if (!discard || !mounted) {
        _closing = false;
        return;
      }
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // 编辑页始终黑底：状态栏图标固定用白色。
      value: SystemUiOverlayStyle.light,
      child: PopScope<void>(
        // 没有改动时让系统返回直接关闭；有改动才拦下来问一次。
        // 恒为 false 会让「确认放弃」后仍需自己 pop，多一条出错路径。
        canPop: !_hasChanges && !_saving,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) _handleClose();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: Stack(
              children: [
                Column(
                  children: [
                    EditorTopBar(
                      title: s.editorVideoTitle,
                      onClose: _handleClose,
                      onDone: _loading || _saving || _error != null || !_ready
                          ? null
                          : _save,
                    ),
                    Expanded(child: _buildViewport(s)),
                    if (_error == null) _buildBottomBar(s),
                  ],
                ),
                if (_saving)
                  Positioned.fill(
                    child: Stack(
                      children: [
                        const ModalBarrier(
                          dismissible: false,
                          color: Colors.black54,
                        ),
                        Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(
                                width: 34,
                                height: 34,
                                child: CircularProgressIndicator(
                                  strokeWidth: 3,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                s.editorVideoExporting,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  height: 1.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildViewport(AppStrings s) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Colors.white70,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              s.editorVideoLoading,
              style: const TextStyle(color: Colors.white54),
            ),
          ],
        ),
      );
    }
    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.videocam_off_outlined,
                color: Colors.white38,
                size: 44,
              ),
              const SizedBox(height: 12),
              Text(
                error,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, height: 1.5),
              ),
              const SizedBox(height: 16),
              TextButton(
                // PopScope 会拦下 maybePop，这里必须直接 pop 才能退出。
                onPressed: () => Navigator.of(context).pop(),
                child: Text(s.back),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final fitted = applyBoxFit(
            BoxFit.contain,
            Size(_videoAspect, 1),
            constraints.biggest,
          );
          final imageSize = fitted.destination;
          final imageRect = Rect.fromLTWH(
            (constraints.maxWidth - imageSize.width) / 2,
            (constraints.maxHeight - imageSize.height) / 2,
            imageSize.width,
            imageSize.height,
          );
          final controller = _controller;
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fromRect(
                rect: imageRect,
                child: ColoredBox(
                  color: Colors.black,
                  child: controller == null
                      ? const SizedBox.shrink()
                      : Center(
                          child: AspectRatio(
                            aspectRatio: _videoAspect,
                            child: VideoPlayer(controller),
                          ),
                        ),
                ),
              ),
              CropOverlay(
                crop: _crop,
                imageRect: imageRect,
                targetAspect: _targetAspect,
                onChanged: (next) => setState(() => _crop = next),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildBottomBar(AppStrings s) {
    final duration = _durationMs > 0 ? _durationMs : 1;
    final disabled = _loading || _saving || !_ready;
    final positionMs = _controller?.value.position.inMilliseconds ?? 0;
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF111111),
        border: Border(top: BorderSide(color: Colors.white12)),
      ),
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                IconButton(
                  onPressed: disabled ? null : _togglePlay,
                  icon: Icon(
                    (_controller?.value.isPlaying ?? false)
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    color: disabled ? Colors.white24 : Colors.white,
                  ),
                ),
                Text(
                  '${formatDuration(positionMs)} / '
                  '${formatDuration(_trimEndMs - _trimStartMs)}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const Spacer(),
                TextButton(
                  onPressed: disabled ? null : _reset,
                  child: Text(s.editorReset),
                ),
              ],
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final sliderTheme = SliderThemeData(
                trackHeight: 3,
                activeTrackColor: Colors.white,
                inactiveTrackColor: Colors.white24,
                thumbColor: Colors.white,
                overlayColor: Colors.white24,
                rangeThumbShape: const RoundRangeSliderThumbShape(
                  enabledThumbRadius: 7,
                ),
                rangeTrackShape: const RoundedRectRangeSliderTrackShape(),
                tickMarkShape: SliderTickMarkShape.noTickMark,
              );
              // RangeSlider 的轨道左右各缩进「overlay 与拇指里较大的
              // 那个半径」（BaseRangeSliderTrackShape 的算法），气泡要跟着
              // 滑块中心走，就得用同一条轨道坐标系算锚点。
              final overlayWidth =
                  sliderTheme.overlayShape
                      ?.getPreferredSize(true, false)
                      .width ??
                  48;
              final thumbWidth =
                  sliderTheme.rangeThumbShape
                      ?.getPreferredSize(true, false)
                      .width ??
                  14;
              final inset = math.max(overlayWidth, thumbWidth) / 2;
              final trackWidth = math.max(
                0.0,
                constraints.maxWidth - inset * 2,
              );
              final handle = _trimHandle;
              final ratio = _trimDragging && handle != null
                  ? (handle == _TrimHandle.end ? _trim.end : _trim.start) /
                        duration
                  : 0.0;
              final anchorX = inset + trackWidth * ratio.clamp(0.0, 1.0);
              // 预览框按视频比例装进 128×96 的框：横屏宽一点、竖屏高一点，
              // 都不至于把底栏上方挡出一大块。
              final aspect = _videoAspect > 0 ? _videoAspect : 16 / 9;
              final previewWidth = aspect >= 1
                  ? 128.0
                  : (96 * aspect).clamp(48.0, 128.0).toDouble();
              final previewHeight = aspect >= 1
                  ? (128 / aspect).clamp(48.0, 96.0).toDouble()
                  : 96.0;
              final left = (anchorX - previewWidth / 2)
                  .clamp(
                    6.0,
                    math.max(6.0, constraints.maxWidth - previewWidth - 6),
                  )
                  .toDouble();
              return Stack(
                // 气泡画在滑杆上方（负 top），不能被 Stack 自身裁掉。
                clipBehavior: Clip.none,
                children: [
                  SliderTheme(
                    data: sliderTheme,
                    child: RangeSlider(
                      values: _trim,
                      min: 0,
                      max: duration.toDouble(),
                      labels: RangeLabels(
                        formatDuration(_trim.start.round()),
                        formatDuration(_trim.end.round()),
                      ),
                      onChanged: disabled ? null : _onTrimChanged,
                      onChangeStart: disabled ? null : _onTrimStartChange,
                      onChangeEnd: disabled ? null : _onTrimEndChange,
                    ),
                  ),
                  if (_trimDragging && handle != null)
                    Positioned(
                      left: left,
                      // 图片 + 5 间隔 + 17 时间胶囊 + 10 与滑杆的间隙。
                      top: -(previewHeight + 32),
                      child: IgnorePointer(
                        child: _TrimFramePreview(
                          width: previewWidth,
                          height: previewHeight,
                          path: _previewPath,
                          loading: _previewLoading,
                          timeMs: _previewTimeMs,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    s.editorTrimKeep(
                      formatDuration(_trimStartMs),
                      formatDuration(_trimEndMs),
                    ),
                    style: const TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                ),
                Text(
                  s.editorTrimTotal(formatDuration(_durationMs)),
                  style: const TextStyle(color: Colors.white38, fontSize: 11),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          AspectPresetBar(
            selectedIndex: _ratioIndex,
            onSelected: disabled ? (_) {} : _selectRatio,
          ),
          const SizedBox(height: 4),
          Text(
            s.editorVideoCropHint,
            style: const TextStyle(color: Colors.white38, fontSize: 10.5),
          ),
        ],
      ),
    );
  }
}

/// 剪裁滑杆被拖动的是哪一端。
enum _TrimHandle { start, end }

/// 拖动剪裁滑杆时悬浮在端点上方的小预览：当前帧缩略图 + 时间。
///
/// 只负责展示；抽帧与节流在 [_VideoEditorPageState] 里。缩略图还没回来
/// 时先转圈，失败则显示占位图标，气泡不会一直停在空白上。
class _TrimFramePreview extends StatelessWidget {
  const _TrimFramePreview({
    required this.width,
    required this.height,
    required this.path,
    required this.loading,
    required this.timeMs,
  });

  /// 缩略图显示尺寸；由编辑页按视频比例算好，保证气泡不遮挡过多画面。
  final double width;
  final double height;

  /// 已抽到帧的缓存文件路径；为空时看 [loading] 决定转圈还是失败图标。
  final String? path;
  final bool loading;

  /// 气泡下方的时间胶囊。
  final int timeMs;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: const Color(0xFF1A1A1A),
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          // 白边放在前景层：图片铺满整个框时，背景层的边框会被盖住。
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white, width: 1.4),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: path == null
                ? Center(
                    child: loading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: Colors.white70,
                            ),
                          )
                        : const Icon(
                            Icons.broken_image_outlined,
                            size: 20,
                            color: Colors.white38,
                          ),
                  )
                : Image.file(
                    File(path!),
                    fit: BoxFit.cover,
                    // 换图时保留上一帧：连续拖动不会在两张之间闪白。
                    gaplessPlayback: true,
                    cacheWidth: 320,
                    errorBuilder: (context, error, stack) => const Icon(
                      Icons.broken_image_outlined,
                      size: 20,
                      color: Colors.white38,
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 5),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            formatDuration(timeMs),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              height: 1.0,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
