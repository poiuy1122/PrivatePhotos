// 缩略图组件集合：把「应用内媒体」与「系统相册资产」统一渲染成方形封面，
// 供网格（media_grid）、选择器与查看器列表复用。
// 位置在 widgets 层，只负责「解析路径 → 铺图 → 叠角标」三件事，不缓存像素、
// 不修改数据；文件路径一律经 GalleryRepository 取，组件内不自己拼路径。
// 设计取舍：解码尺寸按网格场景固定死（图片 cacheWidth 480、视频封面抽帧
// 384px），网格里同时铺几十张图时，解码内存与耗时比极限清晰度更值得省；
// 视频封面靠 ThumbnailCache 按「路径 + 尺寸」去重，格子回收后重抽不会重复
// 解码。角标则全部用半透明黑底 + 白字，保证在任何缩略图上都能读清。

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/media_item.dart';
import '../models/system_asset.dart';
import '../services/gallery_repository.dart';
import '../utils/formatters.dart';

/// 应用内媒体的缩略图（视频自动抽帧作为封面）
///
/// 三种媒体类型走三条渲染路径：
/// * 普通图片：直接 `Image.file`，解码失败时落到占位图；
/// * 视频：交给 [_VideoCover]，先同步取已缓存的封面再异步抽帧；
/// * 项目束（bundle）：自身没有文件，取内部第一张图当封面。
///
/// 组件是无状态的，路径解析与缓存都发生在 [GalleryRepository] 一侧，因此
/// 滚动回收导致的重建不会带来额外 IO。
class MediaThumbnail extends StatelessWidget {
  const MediaThumbnail({
    super.key,
    required this.item,
    this.radius = 14,
    this.showBadge = true,
    this.scale = 1.0,
    this.imagePixels = defaultImagePixels,
  });

  /// 网格缩略图的默认解码宽度（物理像素）。
  ///
  /// 查看器等「复用网格已解码图像」的地方也要用同一个宽度，
  /// ImageCache 的 provider key 才会一致。
  static const int defaultImagePixels = 480;

  /// 视频封面的抽帧尺寸（物理像素）。
  ///
  /// 网格、查看器与飞行卡共用这个尺寸，ThumbnailCache 的 key 才会一致；
  /// 查看器 / 飞行卡会在此基础上再抽一张屏幕宽度的高清帧叠上来淡入。
  static const int videoCoverPixels = 384;

  /// 要展示的媒体项；项目束只用它的内嵌项列表，不用它自己的文件。
  final MediaItem item;

  /// 图片解码宽度（物理像素）。
  ///
  /// 默认 480 服务于网格格子；查看器底部那种 50dp 的小缩略图可以传更小的
  /// 值，解码量按平方下降，打开大项目束时不会和主图抢首帧。
  final int imagePixels;

  /// 圆角半径：网格里传 0（格子与格子无缝相接），独立卡片保留默认 14。
  final double radius;

  /// 是否绘制角标（视频时长 / 项目束张数 / 收藏心）；密排网格可关掉。
  final bool showBadge;

  /// 徽标（收藏心、视频时长）随网格密度缩放的系数
  ///
  /// 网格列数越多格子越小，角标字号与内边距按同一系数收缩，以免盖住画面；
  /// 注意它只缩放角标「内容」，不缩放角标到边缘的距离（见下方 Positioned）。
  final double scale;

  @override
  Widget build(BuildContext context) {
    // read 而非 watch：缩略图不订阅仓库变更。滚动时一帧内可能重建几十个
    // 格子，订阅只会带来无谓的依赖开销；数据变化由上层页面驱动重建。
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    // 路径解析只是字符串拼接，不触碰磁盘，可以放心放在 build 里。
    final file = repo.fileOf(item);
    final scheme = Theme.of(context).colorScheme;

    Widget content;
    if (item.isBundle) {
      // 项目束没有自己的文件：用第一张内部图片当封面
      // 取不到内部图片时（空束 / 内嵌项已被删）退回到带文字说明的占位图。
      final cover = repo.bundleCover(item);
      content = cover == null
          ? _Placeholder(
              icon: Icons.auto_stories_outlined,
              hint: s.libraryEmptyBundle,
            )
          : _FileImage(
              file: repo.fileOf(cover),
              icon: Icons.broken_image_outlined,
              pixels: imagePixels,
            );
    } else if (item.isVideo) {
      // 封面只当缩略图用，更大的抽帧尺寸在网格里看不出差别，却会拖慢
      // 首屏滚动（每个新格子都要过一次原生解码）。查看器会另抽高清帧。
      content = _VideoCover(
        file: file,
        repo: repo,
        pixels: MediaThumbnail.videoCoverPixels,
      );
    } else {
      content = _FileImage(
        file: file,
        icon: Icons.broken_image_outlined,
        pixels: imagePixels,
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          content,
          if (showBadge && item.isVideo)
            // 6dp 的边距是固定的：角标内容随 scale 缩小，但位置不缩，
            // 保证小格子里角标仍贴着右下角，而不是缩到画面中间。
            Positioned(
              right: 6,
              bottom: 6,
              child: _BadgePill(
                text: item.durationMs > 0
                    ? formatDuration(item.durationMs)
                    : s.libraryVideoBadge,
                icon: Icons.videocam_rounded,
                scale: scale,
              ),
            ),
          if (showBadge && item.isBundle)
            Positioned(
              right: 6,
              bottom: 6,
              child: _BadgePill(
                text: s.libraryBundleCount(item.bundleCount),
                icon: Icons.auto_stories_rounded,
                scale: scale,
              ),
            ),
          if (showBadge && item.favorite)
            // 收藏心放左上角：右下角已被时长/张数胶囊占用，两个角标不重叠。
            Positioned(
              left: 6,
              top: 6,
              child: Container(
                padding: EdgeInsets.all(4 * scale),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.35),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.favorite_rounded,
                  size: 13 * scale,
                  color: scheme.error,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 系统相册媒体的缩略图
///
/// 系统资产的缩略图由原生侧按 id 生成后返回临时文件路径，只能异步等待，
/// 因此这里用 [FutureBuilder]：路径就绪前先铺 [_Placeholder]，格子不会空着。
/// 与 [_VideoCover] 不同，这里没有「同步缓存 + 初始图」的做法——系统缩略图
/// 只能异步回调，短暂占位可以接受，也少一份需要维护的同步状态。
class SystemThumbnail extends StatelessWidget {
  const SystemThumbnail({
    super.key,
    required this.asset,
    this.radius = 14,
    this.showBadge = true,
    this.scale = 1.0,
  });

  /// 系统相册里的资产（原生 id + 类型），缩略图由原生侧按 id 反查。
  final SystemAsset asset;
  final double radius;
  final bool showBadge;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 每次 build 都会重新调用 systemThumb，但 ThumbnailCache 内部按
          // 「类型 + id + 尺寸」缓存了 Future 与结果，不会重复走原生通道；
          // 这里不传 pixels，用仓库默认的 256。
          FutureBuilder<String?>(
            future: repo.thumbnails.systemThumb(asset.id, asset.kind),
            builder: (context, snapshot) {
              final path = snapshot.data;
              if (path == null) {
                return const _Placeholder(icon: Icons.image_outlined);
              }
              return _FileImage(file: File(path), icon: Icons.image_outlined);
            },
          ),
          if (showBadge && asset.isVideo)
            Positioned(
              right: 6,
              bottom: 6,
              child: _BadgePill(
                text: asset.durationMs > 0
                    ? formatDuration(asset.durationMs)
                    : s.libraryVideoBadge,
                icon: Icons.videocam_rounded,
                scale: scale,
              ),
            ),
        ],
      ),
    );
  }
}

/// 视频封面：先同步取「已缓存」的封面路径，再异步抽帧补齐。
///
/// 之所以做成 StatefulWidget 而不是在 build 里直接建 Future：FutureBuilder
/// 的 future 若每次 build 都新建，就会反复重新订阅，封面在占位与图片之间
/// 来回闪。这里把 Future 存在 State 里，只在路径/尺寸变化时替换。
class _VideoCover extends StatefulWidget {
  const _VideoCover({
    required this.file,
    required this.repo,
    required this.pixels,
  });

  /// 视频文件；[GalleryRepository.thumbnails] 以它的 path 作为缓存键。
  final File file;

  /// 由上层传入而非在本组件里 read：抽帧要在 initState 发起，那时还没有
  /// 可用的 BuildContext 去 read Provider。
  final GalleryRepository repo;

  /// 抽帧的像素尺寸；参与缓存键，同一视频不同尺寸各缓存一份。
  final int pixels;

  @override
  State<_VideoCover> createState() => _VideoCoverState();
}

class _VideoCoverState extends State<_VideoCover> {
  /// 抽帧任务；由 initState 或 didUpdateWidget 填上，
  /// build 时交给 FutureBuilder。
  Future<String?>? _future;

  /// 首帧直接可用的封面路径（缓存命中时不闪占位）
  String? _initial;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(_VideoCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path ||
        oldWidget.pixels != widget.pixels) {
      _start();
    }
  }

  /// 重新发起一次「读同步缓存 + 抽帧」。
  ///
  /// 副作用：替换 [_future]，之前那个 Future 完成后不会再被界面消费（结果
  /// 仍会写回 ThumbnailCache，所以下次命中缓存即可）。因此只在路径或尺寸
  /// 真正变化时调用，避免无谓的抽帧。
  void _start() {
    // 只在路径/尺寸变化时重新发起，避免每次重绘都新建 Future 导致封面反复重载
    _initial = widget.repo.thumbnails.cachedVideoFrame(
      widget.file.path,
      pixels: widget.pixels,
    );
    _future = widget.repo.thumbnails.videoFrame(
      widget.file.path,
      pixels: widget.pixels,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: _future,
      // 用同步缓存当初始值：命中时第一帧就有图，不会先闪灰底再跳变成封面。
      initialData: _initial,
      builder: (context, snapshot) {
        final path = snapshot.data ?? _initial;
        if (path == null) {
          return const _Placeholder(icon: Icons.movie_outlined);
        }
        // 视频封面只保留右下角的时长胶囊，不再盖中央播放按钮
        return _FileImage(file: File(path), icon: Icons.movie_outlined);
      },
    );
  }
}

/// 铺一张本地图片，加载失败时落到占位图。
///
/// 图片、视频封面、系统缩略图最后都收敛到这里，解码参数只写一份，
/// 避免各调用点各配一套（内存表现不一致，问题也不好查）。
class _FileImage extends StatelessWidget {
  const _FileImage({
    required this.file,
    required this.icon,
    this.pixels = MediaThumbnail.defaultImagePixels,
  });

  final File file;

  /// 解码失败时占位图上的图标：用来区分「图片损坏」与「视频取帧失败」。
  final IconData icon;

  /// 图片解码宽度（物理像素），见 [MediaThumbnail.imagePixels]。
  final int pixels;

  @override
  Widget build(BuildContext context) {
    return Image.file(
      file,
      // 铺满并裁掉溢出部分：格子可能是正方形，也可能是瀑布流按原图
      // 比例算出的高度，统一 cover 才不会在格子边缘留白。
      fit: BoxFit.cover,
      // 按目标宽度解码而非按原图，内存约为原尺寸的 (宽/原宽)²。
      // 网格默认 480 已经够清晰；底部缩略图条这类更小的格子可以传更小的值。
      cacheWidth: pixels,
      // 换图时保留上一帧：格子被回收复用、换成另一张图时不会闪一下白底。
      gaplessPlayback: true,
      // 缩小采样对画质要求不高，低质量档最省 GPU 采样时间。
      filterQuality: FilterQuality.low,
      errorBuilder: (context, error, stack) => _Placeholder(icon: icon),
    );
  }
}

/// 缩略图占位：渐变底色 + 居中图标（可选一行说明文字）。
///
/// 用于三种时机：文件还没解码出来、解码失败、内容为空（空项目束）。
/// 用主题色而不是纯灰，暗色/亮色主题下都不会突兀。
class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.icon, this.hint});

  /// 居中图标，语义上表示当前缺失的原因。
  final IconData icon;

  /// 可选的说明文字（例如「空项目束」）
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.surfaceContainerHighest, scheme.surfaceContainerHigh],
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              // 26：占位图标要在格子中心占一小块，既醒目又不至于撑破小格子。
              size: 26,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            if (hint != null) ...[
              const SizedBox(height: 4),
              Text(
                hint!,
                style: TextStyle(
                  // 10.5 与角标字号同档：说明文字比正文小，才不像主要内容。
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 右下角胶囊角标（视频时长 / 项目束张数）。
///
/// 半透明黑底 + 白字是刻意的「非主题色」选择：缩略图内容颜色不可控，
/// 只有纯白配黑底在任何画面上都有足够对比度。
class _BadgePill extends StatelessWidget {
  const _BadgePill({required this.text, required this.icon, this.scale = 1.0});

  final String text;
  final IconData icon;

  /// 与 [MediaThumbnail.scale] 同源，随网格密度整体收缩内边距与字号。
  final double scale;

  @override
  Widget build(BuildContext context) {
    return Container(
      // 内边距与圆角都乘 scale：格子越小，胶囊越薄，避免遮住缩略图主体。
      padding: EdgeInsets.symmetric(horizontal: 6 * scale, vertical: 3 * scale),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(8 * scale),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11 * scale, color: Colors.white),
          SizedBox(width: 3 * scale),
          Text(
            text,
            style: TextStyle(
              color: Colors.white,
              fontSize: 10 * scale,
              fontWeight: FontWeight.w600,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}
