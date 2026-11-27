// 查看器首帧性能的回归测试。
//
// 覆盖三件事：
// 1. 仓库的批量 id 解析（资料库 / 回收站）保持请求顺序、跳过已失效的 id
//    （查看器打开时用它代替逐项线性扫描，避免大库第一帧 O(n²)）；
// 2. 图片舞台用 ViewerImage：480px 缩略图垫底 + 按屏幕宽度解码的大图；
// 3. 项目束底部缩略图条按 50dp 的实际像素解码，不再沿用网格的 480。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/pages/viewer_page.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/services/native_gallery.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';
import 'package:untitledflutterprogram/widgets/viewer/viewer_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<GalleryRepository> newRepository(String prefix) async {
    final directory = await Directory.systemTemp.createTemp(prefix);
    addTearDown(() async {
      try {
        if (await directory.exists()) await directory.delete(recursive: true);
      } catch (_) {
        // Windows 上 index.json 偶尔被占用，交给系统清理临时目录。
      }
    });
    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    await repository.seedDemoContent();
    return repository;
  }

  testWidgets('itemsByIds / trashItemsByIds 保持顺序并跳过失效 id', (tester) async {
    final repository = await tester.runAsync(
      () => newRepository('viewer_ids_'),
    );
    final ids = repository!.items.map((item) => item.id).toList();
    expect(ids.length, greaterThan(2));

    expect(
      repository
          .itemsByIds(<String>[ids[2], 'not-a-real-id', ids[0]])
          .map((item) => item.id)
          .toList(),
      <String>[ids[2], ids[0]],
    );

    // 删除一项后它只应出现在回收站的批量解析里。
    await tester.runAsync(() => repository.deleteItems(<String>[ids[1]]));
    expect(repository.itemsByIds(<String>[ids[1]]), isEmpty);
    expect(
      repository
          .trashItemsByIds(<String>[ids[1], 'not-a-real-id'])
          .map((item) => item.id)
          .toList(),
      <String>[ids[1]],
    );
  });

  testWidgets('图片舞台先铺 480 缩略图，再叠按屏幕宽度解码的大图', (tester) async {
    final repository = await tester.runAsync(
      () => newRepository('viewer_preview_'),
    );
    final item = repository!.items.firstWhere((item) => !item.isVideo);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: MaterialApp(
          home: MediaViewerPage(ids: <String>[item.id], initialIndex: 0),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(ViewerImage), findsOneWidget);
    final widths = tester
        .widgetList<Image>(
          find.descendant(
            of: find.byType(ViewerImage),
            matching: find.byType(Image),
          ),
        )
        .map((image) => (image.image as ResizeImage).width)
        .toList();
    // 两层：缩略图固定 480，大图按屏幕物理宽度解码且一定更大。
    expect(widths, contains(ViewerImage.previewWidth));
    expect(
      widths.where(
        (width) => width != null && width > ViewerImage.previewWidth,
      ),
      isNotEmpty,
    );

    // 让 3 秒自动隐藏计时跑完，避免测试结束时留下 pending timer。
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('项目束底部缩略图按实际像素解码', (tester) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final repository = await tester.runAsync(
      () => newRepository('viewer_bundle_strip_'),
    );
    final ids = repository!.items
        .where((item) => !item.isVideo && !item.isBundle)
        .take(2)
        .map((item) => item.id)
        .toList();
    // createBundle 会落盘：testWidgets 的 FakeAsync 里必须放进 runAsync，
    // 否则真实文件 I/O 的 Future 永远不会完成。
    expect(await tester.runAsync(() => repository.createBundle(ids)), isNull);
    final bundle = repository.items.firstWhere((item) => item.isBundle);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: MaterialApp(
          home: MediaViewerPage(ids: <String>[bundle.id], initialIndex: 0),
        ),
      ),
    );
    await tester.pump();

    final thumbnails = tester
        .widgetList<MediaThumbnail>(find.byType(MediaThumbnail))
        .toList();
    expect(thumbnails, isNotEmpty);
    // 50dp × dpr 1 = 50，下限 96；绝不能再按网格的 480 解码。
    expect(thumbnails.every((thumb) => thumb.imagePixels == 96), isTrue);

    // 让 3 秒自动隐藏计时跑完，避免测试结束时留下 pending timer。
    await tester.pump(const Duration(seconds: 4));
  });
}
