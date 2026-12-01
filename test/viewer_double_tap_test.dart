// 查看器双击手势的回归测试。
//
// 覆盖三件事：
// 1. 图片双击以落点为锚点放大，再次双击复原；
// 2. 项目束竖向流里的图片也能双击放大 / 复原；
// 3. 单击切换信息栏会等双击窗口结束（缓冲），双击只执行自身功能，
//    不会让信息栏先闪一下。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:privatephotos/models/media_item.dart';
import 'package:privatephotos/pages/viewer_page.dart';
import 'package:privatephotos/services/gallery_repository.dart';
import 'package:privatephotos/services/native_gallery.dart';
import 'package:privatephotos/widgets/viewer/viewer_chrome.dart';
import 'package:privatephotos/widgets/viewer/viewer_image.dart';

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

  /// 用前两张竖图打包项目束，保证第一张足够高、双击点一定落在画面里。
  Future<MediaItem> bundleOf(GalleryRepository repository) async {
    final images = repository.items
        .where(
          (item) => !item.isVideo && !item.isBundle && item.height > item.width,
        )
        .take(2)
        .toList();
    expect(images.length, 2);
    expect(
      await repository.createBundle(images.map((item) => item.id).toList()),
      isNull,
    );
    return repository.items.firstWhere((item) => item.isBundle);
  }

  Widget viewer(GalleryRepository repository, String id) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<GalleryRepository>.value(value: repository),
        Provider<NativeGallery>.value(value: const NativeGallery()),
      ],
      child: MaterialApp(
        home: MediaViewerPage(ids: <String>[id], initialIndex: 0),
      ),
    );
  }

  AnimatedOpacity topBarOpacity(WidgetTester tester) =>
      tester.widget<AnimatedOpacity>(
        find
            .ancestor(
              of: find.byType(ViewerTopBar),
              matching: find.byType(AnimatedOpacity),
            )
            .first,
      );

  /// 双击：两下之间留 60ms（大于 40ms 的最小间隔）。
  Future<void> doubleTapAt(WidgetTester tester, Offset position) async {
    await tester.tapAt(position);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(position);
    await tester.pump();
  }

  testWidgets('图片：双击放大且不切换信息栏，单击缓冲后才切换', (tester) async {
    final repository = await tester.runAsync(
      () => newRepository('viewer_double_photo_'),
    );
    final item = repository!.items.firstWhere(
      (item) => !item.isVideo && !item.isBundle,
    );

    await tester.pumpWidget(viewer(repository, item.id));
    await tester.pump();
    // 等 3 秒自动隐藏 + 220ms 淡出结束。
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 300));
    expect(topBarOpacity(tester).opacity, 0);

    final interactive = find.byType(InteractiveViewer);
    expect(interactive, findsOneWidget);
    final center = tester.getCenter(interactive);
    final controller = tester
        .widget<InteractiveViewer>(interactive)
        .transformationController!;

    await doubleTapAt(tester, center);
    expect(controller.value.getMaxScaleOnAxis(), greaterThan(2.0));
    expect(topBarOpacity(tester).opacity, 0, reason: '双击不应闪出信息栏');

    // 再次双击复原。
    await doubleTapAt(tester, center);
    expect(controller.value.getMaxScaleOnAxis(), closeTo(1.0, 1e-6));

    // 单击先进入缓冲：双击窗口内不切换信息栏。
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 100));
    expect(topBarOpacity(tester).opacity, 0, reason: '缓冲期间不应切换信息栏');
    await tester.pump(const Duration(milliseconds: 350));
    expect(topBarOpacity(tester).opacity, 1);

    // 冲掉重新显示后的 3 秒自动隐藏计时。
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('项目束：双击放大且不切换信息栏，单击缓冲后才切换', (tester) async {
    final repository = await tester.runAsync(
      () => newRepository('viewer_double_bundle_'),
    );
    final bundle = await tester.runAsync(() => bundleOf(repository!));

    await tester.pumpWidget(viewer(repository!, bundle!.id));
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 300));
    expect(topBarOpacity(tester).opacity, 0);

    bool firstImageZoomed() {
      final transforms = tester.widgetList<Transform>(
        find.ancestor(
          of: find.byType(ViewerImage).first,
          matching: find.byType(Transform),
        ),
      );
      return transforms.any((t) => t.transform.getMaxScaleOnAxis() > 1.01);
    }

    const spot = Offset(200, 300);
    await doubleTapAt(tester, spot);
    expect(topBarOpacity(tester).opacity, 0, reason: '双击不应闪出信息栏');
    expect(firstImageZoomed(), isTrue);

    // 再次双击复原。
    await doubleTapAt(tester, spot);
    expect(firstImageZoomed(), isFalse);

    // 单击先进入缓冲：双击窗口内不切换信息栏。
    await tester.tapAt(spot);
    await tester.pump(const Duration(milliseconds: 100));
    expect(topBarOpacity(tester).opacity, 0, reason: '缓冲期间不应切换信息栏');
    await tester.pump(const Duration(milliseconds: 350));
    expect(topBarOpacity(tester).opacity, 1);

    await tester.pump(const Duration(seconds: 4));
  });
}
