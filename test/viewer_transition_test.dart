// 查看器转场的回归测试：
// 1. 点击网格格子后，查看器通过带 Hero 的路由打开，转场期间不抛重复 tag /
//    找不到 Hero 之类的异常；
// 2. 返回时反向缩回，路由能正常 pop 且没有遗留异常；
// 3. tag 带网格实例作用域，仅供「该网格 → 它打开的查看器」配对。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/pages/viewer_page.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/services/native_gallery.dart';
import 'package:untitledflutterprogram/utils/viewer_transition.dart';
import 'package:untitledflutterprogram/widgets/media_grid.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';
import 'package:untitledflutterprogram/widgets/viewer/bundle_flight.dart';
import 'package:untitledflutterprogram/widgets/viewer/bundle_stage.dart';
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

  test('查看器转场固定 480ms，推入与返回一致', () {
    final route =
        mediaViewerRoute<void>((_) => const SizedBox.shrink())
            as PageRoute<void>;
    expect(route.transitionDuration, kViewerTransitionDuration);
    expect(route.reverseTransitionDuration, kViewerTransitionDuration);
    expect(kViewerTransitionDuration, const Duration(milliseconds: 480));
  });

  group('viewerHeroRectTween', () {
    test('contain 区域按内容比例居中', () {
      const box = Rect.fromLTWH(0, 0, 400, 800);
      expect(viewerContentRect(box, 1), const Rect.fromLTWH(0, 200, 400, 400));
      expect(viewerContentRect(box, 2), const Rect.fromLTWH(0, 300, 400, 200));
      expect(
        viewerContentRect(box, 0.25),
        const Rect.fromLTWH(100, 0, 200, 800),
      );
    });

    test('项目束封面从舞台顶部开始', () {
      const box = Rect.fromLTWH(0, 0, 400, 800);
      final rect = viewerContentRect(box, 0.75, topAligned: true);
      expect(rect.left, 0);
      expect(rect.top, 0);
      expect(rect.width, 400);
      expect(rect.height, closeTo(400 / 0.75, 0.001));
    });

    test('项目束落点让出状态栏高度', () {
      const box = Rect.fromLTWH(0, 0, 400, 800);
      final rect = viewerContentRect(
        box,
        0.75,
        topAligned: true,
        topInset: 24,
      );
      expect(rect.top, 24);
      expect(rect.height, closeTo(400 / 0.75, 0.001));
    });

    test('推入时落到查看器实际区域，返回时从实际区域出发', () {
      const cell = Rect.fromLTWH(10, 20, 100, 100);
      const stage = Rect.fromLTWH(0, 0, 400, 800);
      final viewerRect = viewerContentRect(stage, 1);
      final push = viewerHeroRectTween(
        cell,
        stage,
        viewerBox: stage,
        aspect: 1,
      );
      expect(push.begin, cell);
      expect(push.end, viewerRect);
      final pop = viewerHeroRectTween(stage, cell, viewerBox: stage, aspect: 1);
      expect(pop.begin, viewerRect);
      expect(pop.end, cell);
    });

    test('项目束推入 / 返回两端都带状态栏内边距', () {
      const cell = Rect.fromLTWH(10, 20, 100, 100);
      const stage = Rect.fromLTWH(0, 0, 400, 800);
      final push = viewerHeroRectTween(
        cell,
        stage,
        viewerBox: stage,
        aspect: 0.75,
        topAligned: true,
        topInset: 24,
      );
      expect(push.end!.top, 24);
      expect(push.end!.width, 400);
      expect(push.end!.height, closeTo(400 / 0.75, 0.001));
      final pop = viewerHeroRectTween(
        stage,
        cell,
        viewerBox: stage,
        aspect: 0.75,
        topAligned: true,
        topInset: 24,
      );
      expect(pop.begin!.top, 24);
      expect(pop.end, cell);
    });

    test('尺寸未知时回退整屏落位', () {
      const cell = Rect.fromLTWH(10, 20, 100, 100);
      const stage = Rect.fromLTWH(0, 0, 400, 800);
      final tween = viewerHeroRectTween(
        cell,
        stage,
        viewerBox: stage,
        aspect: null,
      );
      expect(tween.begin, cell);
      expect(tween.end, stage);
    });
  });

  group('项目束飞行副图', () {
    test('副图依次接在封面下面，只保留还看得见的', () {
      final rects = bundleFlightFollowerRects(
        screenWidth: 400,
        screenBottom: 800,
        coverHeight: 533,
        ratios: <double>[0.5, 0.5, 0.5],
      );
      // 每张高 400×0.5 = 200：顶部 533、733；第三张顶部 933，
      // 已经落到底边 800 之下 24px 以外，不再进飞行卡。
      expect(rects, hasLength(2));
      expect(rects[0], const Rect.fromLTWH(0, 533, 400, 200));
      expect(rects[1], const Rect.fromLTWH(0, 733, 400, 200));
    });

    test('顶部内边距参与副图落点与可见性', () {
      final rects = bundleFlightFollowerRects(
        screenWidth: 400,
        screenBottom: 800,
        coverHeight: 533,
        topInset: 24,
        ratios: <double>[0.5],
      );
      expect(rects.single.top, closeTo(557, 1e-9));
      // 落点下移后只剩 23px 可见，低于 24px 阈值，不该再进飞行卡。
      expect(
        bundleFlightFollowerRects(
          screenWidth: 400,
          screenBottom: 580,
          coverHeight: 533,
          topInset: 24,
          ratios: <double>[0.5],
        ),
        isEmpty,
      );
    });

    test('最多带 kBundleFlightMaxFollowers 张', () {
      final rects = bundleFlightFollowerRects(
        screenWidth: 400,
        screenBottom: 4000,
        coverHeight: 100,
        // 每张高 40，全部都在屏内，数量上限负责收口。
        ratios: List<double>.filled(6, 0.1),
      );
      expect(rects, hasLength(kBundleFlightMaxFollowers));
      expect(rects[2].top, closeTo(100 + 2 * 40, 1e-9));
    });

    test('封面占满屏幕或宽度无效时没有副图', () {
      expect(
        bundleFlightFollowerRects(
          screenWidth: 400,
          screenBottom: 800,
          coverHeight: 800,
          ratios: <double>[0.5],
        ),
        isEmpty,
      );
      expect(
        bundleFlightFollowerRects(
          screenWidth: 0,
          screenBottom: 800,
          coverHeight: 0,
          ratios: <double>[0.5],
        ),
        isEmpty,
      );
    });

    test('viewerBundleRatio 与竖向流同口径，尺寸未知回退 1.1', () {
      final item = MediaItem(
        id: 'ratio',
        fileName: 'ratio.jpg',
        relativePath: 'media/ratio.jpg',
        kind: MediaKind.image,
        sizeBytes: 1,
        createdAt: DateTime(2026),
        addedAt: DateTime(2026),
        width: 900,
        height: 1200,
      );
      expect(viewerBundleRatio(item), closeTo(4 / 3, 1e-9));
      expect(viewerBundleRatio(item.copyWith(width: 0, height: 0)), 1.1);
    });
  });

  testWidgets('点网格打开查看器走 Hero 转场，返回时能反向缩回', (tester) async {
    final repository = await tester.runAsync(
      () => newRepository('viewer_transition_'),
    );
    final item = repository!.items.firstWhere((item) => !item.isVideo);
    String? tappedScope;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => MediaGridView(
                items: repository.items,
                columns: 4,
                onTapWithHero: (tapped, heroScope) {
                  tappedScope = heroScope;
                  Navigator.of(context).push(
                    mediaViewerRoute<void>(
                      (_) => MediaViewerPage(
                        ids: <String>[tapped.id],
                        initialIndex: 0,
                        heroScope: heroScope,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byType(MediaThumbnail).first);
    // 走完路由 + Hero 飞行（480ms）和舞台入场。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(MediaViewerPage), findsOneWidget);
    expect(tappedScope, isNotNull);
    // 源格子与查看器首项必须使用同一个作用域 tag。
    final expectedTag = viewerHeroTag(tappedScope!, item.id);
    expect(
      tester
          .widgetList<Hero>(find.byType(Hero))
          .any((hero) => hero.tag == expectedTag),
      isTrue,
    );
    expect(tester.takeException(), isNull);

    // 等查看器 3 秒自动隐藏计时结束，避免测试结束时留下 pending timer。
    await tester.pump(const Duration(seconds: 4));

    // 反向：从查看器 pop，Hero 缩回网格格子。
    final viewerContext = tester.element(find.byType(MediaViewerPage));
    Navigator.of(viewerContext).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(MediaViewerPage), findsNothing);
    expect(tester.takeException(), isNull);

    // 再跑几帧让退场时的 post-frame 清理完成。
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('打开项目束时飞行卡带副图，落位后交给 BundleStage', (tester) async {
    // 400×800，状态栏 24：封面 900×1200（高 533）从 24 开始，
    // 第二张 1200×900（高 300）从 24+533=557 开始，屏内可见，应该进飞行卡。
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
    });

    final repository = await tester.runAsync(
      () => newRepository('viewer_bundle_flight_'),
    );
    final ids = repository!.items
        .where((item) => !item.isVideo && !item.isBundle)
        .take(2)
        .map((item) => item.id)
        .toList();
    // createBundle 会落盘：FakeAsync 里必须放进 runAsync。
    expect(await tester.runAsync(() => repository.createBundle(ids)), isNull);
    final bundle = repository.items.firstWhere((item) => item.isBundle);
    expect(repository.bundleChildren(bundle), hasLength(2));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => MediaGridView(
                items: repository.items,
                columns: 4,
                onTapWithHero: (tapped, heroScope) {
                  Navigator.of(context).push(
                    mediaViewerRoute<void>(
                      (_) => MediaViewerPage(
                        ids: <String>[tapped.id],
                        initialIndex: 0,
                        heroScope: heroScope,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final bundleCell = find.byWidgetPredicate(
      (widget) => widget is MediaThumbnail && widget.item.id == bundle.id,
    );
    expect(bundleCell, findsOneWidget);
    await tester.tap(bundleCell);

    // 起飞 100ms：飞行卡里是封面 + 一张屏内可见的副图。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final shuttle = find.byType(BundleFlightShuttle);
    expect(shuttle, findsOneWidget);
    expect(
      find.descendant(of: shuttle, matching: find.byType(ViewerImage)),
      findsNWidgets(2),
    );
    // 副图由飞行卡自己解码，用的是与竖向流一致的大图宽度。
    final widths = tester
        .widgetList<ViewerImage>(
          find.descendant(of: shuttle, matching: find.byType(ViewerImage)),
        )
        .map((image) => image.width)
        .toSet();
    expect(widths, <int>{480});
    expect(tester.takeException(), isNull);

    // 接近落位（475 / 480ms）：飞行卡已经贴到状态栏下沿，副图滑到
    // 24 + 533 = 557 的位置；这是落位前的最后一帧参照。
    await tester.pump(const Duration(milliseconds: 375));
    expect(find.byType(BundleFlightShuttle), findsOneWidget);
    final flightTop = tester
        .getRect(find.byType(BundleFlightShuttle))
        .top;
    final flightFollowerTop = tester
        .getRect(find.byKey(const ValueKey<String>('bundle-flight-follower-0')))
        .top;
    expect(flightTop, closeTo(24, 0.5));
    expect(flightFollowerTop, closeTo(24 + 400 / 0.75, 2));

    // 落位：Hero 撤掉，项目束竖向流接管；封面和副图位置必须与飞行末帧
    // 一致，不能出现整组向下跳一个状态栏高度（本次修复的回归点）。
    await tester.pump(const Duration(milliseconds: 10));
    expect(find.byType(BundleFlightShuttle), findsNothing);
    expect(find.byType(BundleStage), findsOneWidget);
    final landedImages = find.descendant(
      of: find.byType(BundleStage),
      matching: find.byType(ViewerImage),
    );
    expect(landedImages, findsAtLeastNWidgets(2));
    final landedCoverTop = tester.getRect(landedImages.at(0)).top;
    final landedFollowerTop = tester.getRect(landedImages.at(1)).top;
    expect(landedCoverTop, closeTo(24, 0.01));
    expect(landedFollowerTop, closeTo(24 + 400 / 0.75, 0.01));
    expect(landedCoverTop, closeTo(flightTop, 1.5));
    expect(landedFollowerTop, closeTo(flightFollowerTop, 2));
    expect(tester.takeException(), isNull);

    // 返回：飞行卡重新出现（推入的镜像），副图跟着封面缩回格子。
    Navigator.of(tester.element(find.byType(MediaViewerPage))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    // pop 起步从查看器的实际显示区域出发，顶部同样带着状态栏内边距。
    expect(find.byType(BundleFlightShuttle), findsOneWidget);
    expect(
      tester.getRect(find.byType(BundleFlightShuttle)).top,
      closeTo(24, 2),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(BundleFlightShuttle), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(MediaViewerPage), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 100));
  });
}
