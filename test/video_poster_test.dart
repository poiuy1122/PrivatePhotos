// 视频封面两层解码的回归测试。
//
// 行为目标（与图片的 ViewerImage 对齐）：
// 1. 384px 网格封面先铺底，屏幕物理宽度的高清抽帧叠在上面；
// 2. 高清层带 180ms 淡入（frameBuilder），预览层没有；
// 3. 飞行卡与查看器共用这一组件，落位时高清帧已在 ImageCache 命中，
//    不会二次淡入；allowFetch=false（播放中垫底）时不再触发原生抽帧。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/services/native_gallery.dart';
import 'package:untitledflutterprogram/utils/demo_image.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';
import 'package:untitledflutterprogram/widgets/viewer/video_poster.dart';

/// 记录抽帧参数并返回固定的封面文件；不访问视频文件与原生通道。
class _FakeNativeGallery extends NativeGallery {
  _FakeNativeGallery(this.poster);

  final File poster;
  final List<int> calls = <int>[];

  @override
  Future<String?> videoThumbnail({
    required String path,
    int timeMs = 0,
    int pixels = 320,
  }) async {
    calls.add(pixels);
    return poster.path;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 建临时目录、写一张真实 PNG（Image.file 需要能解析出文件）并加载仓库。
  Future<({GalleryRepository repo, _FakeNativeGallery native, MediaItem item})>
  setup(WidgetTester tester, String prefix) async {
    // testWidgets 的 FakeAsync 会拦住真实文件 I/O：临时目录、写图与仓库
    // 加载都必须放进 runAsync，否则 Future 永远不会完成。
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp(prefix),
    ))!;
    addTearDown(() async {
      try {
        if (await directory.exists()) await directory.delete(recursive: true);
      } catch (_) {
        // Windows 上文件偶尔被占用，留给系统清理临时目录。
      }
    });
    final demo = await tester.runAsync(
      () => renderDemoPngBytes(index: 0, width: 32, height: 32),
    );
    final poster = File('${directory.path}/poster.png');
    await tester.runAsync(() => poster.writeAsBytes(demo!.bytes));

    final native = _FakeNativeGallery(poster);
    final repo = GalleryRepository(baseDirectory: directory, native: native);
    await tester.runAsync(repo.load);

    final item = MediaItem(
      id: 'video-1',
      fileName: 'clip.mp4',
      relativePath: 'media/clip.mp4',
      kind: MediaKind.video,
      sizeBytes: 1,
      createdAt: DateTime(2026, 1, 1),
      addedAt: DateTime(2026, 1, 1),
      durationMs: 1000,
      width: 1920,
      height: 1080,
    );
    return (repo: repo, native: native, item: item);
  }

  Future<void> pumpPoster(
    WidgetTester tester,
    GalleryRepository repo,
    MediaItem item, {
    bool allowFetch = true,
  }) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repo,
        child: MaterialApp(
          home: Center(
            child: SizedBox(
              width: 400,
              height: 300,
              child: VideoPoster(item: item, allowFetch: allowFetch),
            ),
          ),
        ),
      ),
    );
    // 第一帧：FutureBuilder 拿到 initialData；再 pump 一次让抽帧 Future 完成。
    await tester.pump();
    await tester.pump();
  }

  List<Image> posterImages(WidgetTester tester) => tester
      .widgetList<Image>(
        find.descendant(
          of: find.byType(VideoPoster),
          matching: find.byType(Image),
        ),
      )
      .toList();

  testWidgets('384 封面垫底，屏幕宽度的高清帧带淡入叠在上面', (tester) async {
    // dpr 1、宽 800：高清抽帧宽度应为 800（原生上限 1080 以内）。
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final env = await setup(tester, 'video_poster_');
    await pumpPoster(tester, env.repo, env.item);

    // 两层都请求了抽帧：网格封面尺寸 + 屏幕宽度。
    expect(
      env.native.calls.toSet(),
      containsAll(<int>[MediaThumbnail.videoCoverPixels, 800]),
    );

    final images = posterImages(tester);
    expect(images, hasLength(2));
    final widths = images
        .map((image) => (image.image as ResizeImage).width)
        .toList();
    expect(widths, containsAll(<int?>[MediaThumbnail.defaultImagePixels, 800]));

    // 只有高清层包了淡入 frameBuilder；预览层维持原来的「直接铺图」。
    final hiRes = images.firstWhere(
      (image) => (image.image as ResizeImage).width == 800,
    );
    final preview = images.firstWhere(
      (image) =>
          (image.image as ResizeImage).width ==
          MediaThumbnail.defaultImagePixels,
    );
    expect(hiRes.frameBuilder, isNotNull);
    expect(preview.frameBuilder, isNull);
  });

  testWidgets('allowFetch=false 时只用同步缓存，不触发原生抽帧', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final env = await setup(tester, 'video_poster_cold_');
    await pumpPoster(tester, env.repo, env.item, allowFetch: false);

    expect(env.native.calls, isEmpty);
    expect(posterImages(tester), isEmpty);
  });

  testWidgets('缓存命中时 allowFetch=false 仍显示两层，落地不再重复抽帧', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final env = await setup(tester, 'video_poster_warm_');
    final path = env.repo.fileOf(env.item).path;
    // 预先把两档封面放进 ThumbnailCache，模拟飞行途中已经抽好、落位时命中。
    await tester.runAsync(() async {
      await env.repo.thumbnails.videoFrame(
        path,
        pixels: MediaThumbnail.videoCoverPixels,
      );
      await env.repo.thumbnails.videoFrame(path, pixels: 800);
    });
    env.native.calls.clear();

    await pumpPoster(tester, env.repo, env.item, allowFetch: false);

    expect(env.native.calls, isEmpty);
    final images = posterImages(tester);
    expect(images, hasLength(2));
    expect(
      images.map((image) => (image.image as ResizeImage).width).toSet(),
      containsAll(<int?>[MediaThumbnail.defaultImagePixels, 800]),
    );
  });
}
