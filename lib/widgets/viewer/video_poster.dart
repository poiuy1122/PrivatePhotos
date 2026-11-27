// 视频封面（两层）：384px 网格抽帧垫底 + 屏幕宽度高清抽帧 180ms 淡入。
//
// 位置：lib/widgets/viewer/，被 lib/pages/viewer_page.dart 的 Hero 飞行卡
// 与 lib/widgets/viewer/video_stage.dart 共用。
//
// 为什么需要两层：网格里已经解码过 384 封面，飞行 / 打开查看器的第一帧就
// 有画面；但卡片会放大到整屏，384 在高分屏上明显发糊。这里像 ViewerImage
// 一样再抽一张屏幕物理宽度（最高 1080，原生侧上限）的帧，就绪后淡入：
// - 飞行途中就绪 → 180ms 替换在飞行中完成，卡片由糊变清晰；
// - 落地后才就绪 → 落地后继续显示 384，高清帧到达后再淡入；
// - 落地时已解码进 ImageCache → frameBuilder 的 wasSynchronouslyLoaded
//   为 true，直接出图，不再有第二次淡入。
//
// 抽帧统一走 GalleryRepository.thumbnails，按「路径 + 时间点 + 尺寸」去重；
// 飞行卡与查看器用同一档尺寸、同一解码宽度，才能命中同一份 ImageCache。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/media_item.dart';
import '../../services/gallery_repository.dart';
import '../media_thumbnail.dart';

/// 视频封面/首帧占位：低清封面垫底，高清帧到达后淡入覆盖。
///
/// 只负责画，不启动播放器；视频画面仍由 video_stage 的播放器纹理负责。
class VideoPoster extends StatefulWidget {
  const VideoPoster({
    super.key,
    required this.item,
    this.fit = BoxFit.contain,
    this.allowFetch = true,
  });

  /// 要取封面的视频条目。
  final MediaItem item;

  /// 画面填充方式。
  ///
  /// 查看器用 contain，与视频纹理的居中显示对齐；飞行卡用 cover，
  /// 与网格缩略图一致地铺满 Hero 矩形。
  final BoxFit fit;

  /// 同步缓存未命中时是否允许异步抽帧。
  ///
  /// 初始化阶段允许（尽快补上高清帧）；播放器已经出画后的垫底层不允许，
  /// 避免播放中再触发一次原生抽帧。
  final bool allowFetch;

  @override
  State<VideoPoster> createState() => _VideoPosterState();
}

class _VideoPosterState extends State<VideoPoster> {
  /// 预览层：与网格完全相同的 384 抽帧，命中时第一帧同步出图。
  String? _previewPath;
  Future<String?>? _previewFuture;

  /// 高清层：屏幕物理宽度抽帧；同步缓存命中时第一帧就有。
  String? _hiResPath;
  Future<String?>? _hiResFuture;

  /// 当前屏幕对应的抽帧宽度；MediaQuery 变化（旋转 / 分屏）时重算。
  int? _hiResPixels;

  /// 与查看器大图一致的淡入时长。
  static const Duration _fadeDuration = Duration(milliseconds: 180);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // MediaQuery 只能在 didChangeDependencies 之后读：initState 里读会触发
    // 「依赖 InheritedWidget」的断言。
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // 原生侧把抽帧尺寸限制在 1080 以内；480 是下限，保证一定比预览清晰。
    final pixels = (size.width * dpr).round().clamp(480, 1080);
    if (_hiResPixels == pixels) return;
    _hiResPixels = pixels;
    _start();
  }

  @override
  void didUpdateWidget(covariant VideoPoster oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.relativePath != widget.item.relativePath ||
        oldWidget.allowFetch != widget.allowFetch) {
      _start();
    }
  }

  /// 读同步缓存，并按需挂上异步抽帧。
  ///
  /// 尺寸参数必须与网格 / 查看器严格一致（见 [MediaThumbnail.videoCoverPixels]），
  /// 否则 ThumbnailCache 与 ImageCache 都会各存一份。
  void _start() {
    final pixels = _hiResPixels;
    if (pixels == null) return;
    final repo = context.read<GalleryRepository>();
    final path = repo.fileOf(widget.item).path;
    _previewPath = repo.thumbnails.cachedVideoFrame(
      path,
      pixels: MediaThumbnail.videoCoverPixels,
    );
    _previewFuture = widget.allowFetch
        ? repo.thumbnails.videoFrame(
            path,
            pixels: MediaThumbnail.videoCoverPixels,
          )
        : null;
    _hiResPath = repo.thumbnails.cachedVideoFrame(path, pixels: pixels);
    _hiResFuture = widget.allowFetch
        ? repo.thumbnails.videoFrame(path, pixels: pixels)
        : null;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        _layer(
          future: _previewFuture,
          initial: _previewPath,
          // 与 MediaThumbnail._FileImage 相同的解码宽度，共享 ImageCache。
          cacheWidth: MediaThumbnail.defaultImagePixels,
        ),
        _layer(
          future: _hiResFuture,
          initial: _hiResPath,
          cacheWidth: _hiResPixels ?? MediaThumbnail.defaultImagePixels,
          fadeIn: true,
        ),
      ],
    );
  }

  /// 铺一层抽帧图片；路径为空（未抽到 / 失败）时不占位。
  ///
  /// [fadeIn] 打开后与 ViewerImage 的大图一致：首帧到达时 180ms 淡入；
  /// 若图片已在 ImageCache 中（wasSynchronouslyLoaded），直接出图。
  Widget _layer({
    required Future<String?>? future,
    required String? initial,
    required int cacheWidth,
    bool fadeIn = false,
  }) {
    return FutureBuilder<String?>(
      future: future,
      initialData: initial,
      builder: (context, snapshot) {
        final path = snapshot.data;
        if (path == null || path.isEmpty) return const SizedBox.shrink();
        return Image.file(
          File(path),
          fit: widget.fit,
          cacheWidth: cacheWidth,
          gaplessPlayback: true,
          filterQuality: FilterQuality.low,
          frameBuilder: !fadeIn
              ? null
              : (context, child, frame, wasSynchronouslyLoaded) {
                  if (wasSynchronouslyLoaded) return child;
                  return AnimatedOpacity(
                    opacity: frame == null ? 0 : 1,
                    duration: _fadeDuration,
                    curve: Curves.easeOut,
                    child: child,
                  );
                },
          errorBuilder: (context, error, stack) => const SizedBox.shrink(),
        );
      },
    );
  }
}
