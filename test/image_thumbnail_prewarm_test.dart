// 网格图片缩略图「预生成文件优先」的回归测试。
//
// 行为目标：
// 1. 有预生成结果时首帧直接用缩略图文件，不再解码原图；
// 2. 还没有预生成结果时先用原图兜底，生成完成后无缝切到缩略图文件；
// 3. 预生成结果写入 ThumbnailCache 后，重建格子不会再请求原生。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:privatephotos/models/media_item.dart';
import 'package:privatephotos/services/gallery_repository.dart';
import 'package:privatephotos/services/native_gallery.dart';
import 'package:privatephotos/utils/demo_image.dart';
import 'package:privatephotos/widgets/media_thumbnail.dart';

/// 返回固定的预生成缩略图路径，并记录被请求的原图路径。
class _FakeNativeGallery extends NativeGallery {
  _FakeNativeGallery(this.thumbFile);

  final File thumbFile;
  final List<String> calls = <String>[];

  @override
  Future<String?> imageThumbnail({
    required String path,
    int pixels = 480,
  }) async {
    calls.add(path);
    return thumbFile.path;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 建临时目录、写原图与缩略图、加载仓库；返回可直接使用的媒体条目。
  Future<
    ({
      GalleryRepository repo,
      _FakeNativeGallery native,
      MediaItem item,
      File original,
      File thumbnail,
    })
  >
  setup(WidgetTester tester, String prefix) async {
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
      () => renderDemoPngBytes(index: 0, width: 64, height: 64),
    );
    final original = File('${directory.path}/media/original.png');
    final thumbnail = File('${directory.path}/thumbs/thumb.png');
    await tester.runAsync(() async {
      await original.parent.create(recursive: true);
      await original.writeAsBytes(demo!.bytes);
      await thumbnail.parent.create(recursive: true);
      await thumbnail.writeAsBytes(demo.bytes);
    });

    final native = _FakeNativeGallery(thumbnail);
    final repo = GalleryRepository(baseDirectory: directory, native: native);
    await tester.runAsync(repo.load);

    final item = MediaItem(
      id: 'image-1',
      fileName: 'original.png',
      relativePath: 'media/original.png',
      kind: MediaKind.image,
      sizeBytes: demo!.bytes.length,
      createdAt: DateTime(2026, 1, 1),
      addedAt: DateTime(2026, 1, 1),
      width: 64,
      height: 64,
    );
    return (
      repo: repo,
      native: native,
      item: item,
      original: original,
      thumbnail: thumbnail,
    );
  }

  Future<void> pumpThumbnail(
    WidgetTester tester,
    GalleryRepository repo,
    MediaItem item,
  ) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repo,
        child: MaterialApp(
          home: Center(
            child: SizedBox(
              width: 120,
              height: 120,
              child: MediaThumbnail(item: item),
            ),
          ),
        ),
      ),
    );
  }

  File currentImageFile(WidgetTester tester) {
    final image = tester.widget<Image>(find.byType(Image));
    final provider = image.image;
    // 原图兜底会带 cacheWidth，Image.file 内部把它包成 ResizeImage；
    // 预生成文件不再重采样，provider 直接是 FileImage。
    if (provider is ResizeImage) {
      return (provider.imageProvider as FileImage).file;
    }
    return (provider as FileImage).file;
  }

  testWidgets('预生成结果已入缓存时首帧直接读缩略图文件', (tester) async {
    final env = await setup(tester, 'image_thumb_warm_');
    // 模拟启动时的批量预生成已经写进 ThumbnailCache。
    env.repo.thumbnails.recordImageThumb(env.original.path, env.thumbnail.path);

    await pumpThumbnail(tester, env.repo, env.item);

    expect(env.native.calls, isEmpty);
    expect(currentImageFile(tester).path, env.thumbnail.path);
  });

  testWidgets('没有预生成结果时先铺原图，生成完成后切到缩略图', (tester) async {
    final env = await setup(tester, 'image_thumb_cold_');

    await pumpThumbnail(tester, env.repo, env.item);
    // 第一帧：同步缓存没有结果，先用原图兜底。
    expect(env.native.calls, <String>[env.original.path]);
    expect(currentImageFile(tester).path, env.original.path);

    // 让生成 Future 完成并由 FutureBuilder 重建这一格。
    await tester.pump();
    await tester.pump();

    expect(currentImageFile(tester).path, env.thumbnail.path);
    expect(
      env.repo.thumbnails.cachedImageThumb(env.original.path),
      env.thumbnail.path,
    );
  });
}
