// 项目束视图页：点项目束进入图片网格、页内点图进查看器、无胶囊筛选栏、
// 排序方向可切换；以及仓库层的「把图片并入项目束」。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:privatephotos/models/media_item.dart';
import 'package:privatephotos/pages/bundle_view_page.dart';
import 'package:privatephotos/pages/timeline_page.dart';
import 'package:privatephotos/pages/viewer_page.dart';
import 'package:privatephotos/services/gallery_repository.dart';
import 'package:privatephotos/services/native_gallery.dart';
import 'package:privatephotos/widgets/filter_bar.dart';
import 'package:privatephotos/widgets/media_grid.dart';
import 'package:privatephotos/widgets/media_thumbnail.dart';
import 'package:privatephotos/widgets/viewer/bundle_stage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<GalleryRepository> newRepository(
    WidgetTester tester,
    String prefix,
  ) async {
    final directory = Directory.systemTemp.createTempSync(prefix);
    addTearDown(() {
      try {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      } catch (_) {
        // Windows 上 index.json 可能短暂被占用，交给系统清理临时目录。
      }
    });
    final repository = GalleryRepository(baseDirectory: directory);
    await tester.runAsync(repository.load);
    await tester.runAsync(repository.seedDemoContent);
    return repository;
  }

  /// 取前 [count] 张非视频图片打包，返回项目束 id 与图片 id。
  Future<({String bundleId, List<String> imageIds})> createBundle(
    WidgetTester tester,
    GalleryRepository repository, {
    int count = 3,
  }) async {
    final imageIds = repository.items
        .where((item) => !item.isVideo && !item.isBundle)
        .take(count)
        .map((item) => item.id)
        .toList(growable: false);
    await tester.runAsync(() => repository.createBundle(imageIds));
    final bundle = repository.items.firstWhere((item) => item.isBundle);
    return (bundleId: bundle.id, imageIds: imageIds);
  }

  Future<void> pumpBundlePage(
    WidgetTester tester,
    GalleryRepository repository,
    String bundleId,
  ) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: MaterialApp(home: BundleViewPage(bundleId: bundleId)),
      ),
    );
    await tester.pump();
  }

  testWidgets('项目束页：平铺网格、无胶囊栏，点图进入查看器', (tester) async {
    final repository = await newRepository(tester, 'bundle_page_');
    final created = await createBundle(tester, repository);
    await pumpBundlePage(tester, repository, created.bundleId);

    // 标题与张数
    expect(find.text('项目束'), findsOneWidget);
    expect(find.text('内部 3 张图片'), findsOneWidget);
    // 与平铺视图一致：没有相册 / 类型胶囊筛选栏
    expect(find.byType(MediaFilterBar), findsNothing);
    // 三张子图都铺在网格里
    expect(find.byType(MediaThumbnail), findsNWidgets(3));

    // 点第一张：整个项目束作为一个大图页打开（原项目束查看器）
    await tester.tap(find.byType(MediaThumbnail).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(MediaViewerPage), findsOneWidget);
    expect(find.byType(BundleStage), findsOneWidget);
    // 底部缩略图条显示当前是第 1 张
    expect(find.textContaining('第 1 张'), findsOneWidget);

    // 让查看器的自动隐藏计时走完，避免测试结束时留下 pending timer。
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('项目束页：点第 3 张进入大图，从这张开始看', (tester) async {
    final repository = await newRepository(tester, 'bundle_page_start_');
    final created = await createBundle(tester, repository);
    await pumpBundlePage(tester, repository, created.bundleId);

    await tester.tap(find.byType(MediaThumbnail).at(2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(MediaViewerPage), findsOneWidget);
    expect(find.byType(BundleStage), findsOneWidget);
    // 竖向流定位到点中的那张：底部状态条同步高亮第 3 张
    expect(find.textContaining('第 3 张'), findsOneWidget);
    // 并且列表真的滚到了第 3 张：它的中心落在视口内（未定位时在第 2 屏外，
    // 懒加载不会构建这一项）。
    final third = find.byKey(
      ValueKey<String>('bundle-stream-${created.imageIds[2]}'),
    );
    expect(third, findsOneWidget);
    final viewportHeight =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(tester.getCenter(third).dy, inInclusiveRange(0, viewportHeight));

    // 让查看器的自动隐藏计时走完，避免测试结束时留下 pending timer。
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('项目束页：标题栏菜单可切换正序 / 倒序', (tester) async {
    final repository = await newRepository(tester, 'bundle_order_');
    final created = await createBundle(tester, repository);
    await pumpBundlePage(tester, repository, created.bundleId);

    List<String> visibleIds() => [
      for (final thumbnail in tester.widgetList<MediaThumbnail>(
        find.byType(MediaThumbnail),
      ))
        thumbnail.item.id,
    ];

    expect(visibleIds(), orderedEquals(created.imageIds));

    // 打开排序菜单，切到反向
    await tester.tap(find.byIcon(Icons.swap_vert_rounded));
    await tester.pumpAndSettle();
    // 点菜单项本体而不是文字：文字可能偏出弹层可视区，导致命中警告
    await tester.tap(
      find.ancestor(
        of: find.text('倒序（反向）'),
        matching: find.byWidgetPredicate(
          (widget) => widget is CheckedPopupMenuItem<bool>,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(visibleIds(), orderedEquals(created.imageIds.reversed));
  });

  testWidgets('图片页点项目束：进入项目束视图页', (tester) async {
    final repository = await newRepository(tester, 'bundle_entry_');
    // 把全部图片打包，顶层只留一个项目束，便于直接点中
    await createBundle(
      tester,
      repository,
      count: repository.items.where((item) => !item.isVideo).length,
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: const MaterialApp(home: TimelinePage()),
      ),
    );
    await tester.pump();

    final bundleCell = find.byWidgetPredicate(
      (widget) => widget is MediaThumbnail && widget.item.isBundle,
    );
    expect(bundleCell, findsOneWidget);
    await tester.tap(bundleCell);
    await tester.pumpAndSettle();

    expect(find.byType(BundleViewPage), findsOneWidget);
  });

  testWidgets('项目束页：从图片页添加图片', (tester) async {
    final repository = await newRepository(tester, 'bundle_page_add_');
    final created = await createBundle(tester, repository);
    // 页面里已有的三张都是束内子图；顶层第一张图片就是挑选项
    final candidate = repository.items.firstWhere((item) => !item.isBundle);

    await pumpBundlePage(tester, repository, created.bundleId);
    expect(find.byType(MediaThumbnail), findsNWidgets(3));

    // 标题栏「添加图片」→「从图片页添加」
    await tester.tap(find.byIcon(Icons.add_photo_alternate_outlined));
    await tester.pumpAndSettle();
    expect(find.text('添加图片'), findsOneWidget);
    await tester.tap(find.text('从图片页添加'));
    await tester.pumpAndSettle();

    // 选中第一张候选并提交
    final candidateThumb = find.byWidgetPredicate(
      (widget) =>
          widget is MediaThumbnail && widget.item.id == candidate.id,
    );
    expect(candidateThumb, findsOneWidget);
    await tester.tap(candidateThumb);
    await tester.pump();
    await tester.tap(find.text('加入项目束'));
    await tester.pumpAndSettle();

    final updated = repository.itemById(created.bundleId)!;
    expect(updated.bundleItemIds.length, 4);
    expect(updated.bundleItemIds.last, candidate.id);
    expect(find.text('内部 4 张图片'), findsOneWidget);
  });

  testWidgets('项目束网格：自由排序可跨日期换位且不留日期表头', (tester) async {
    final repository = await newRepository(tester, 'bundle_reorder_');
    // 两条不同日期的记录：默认排序模式下会被日期分组挡住
    MediaItem item(String id, DateTime day) => MediaItem(
      id: id,
      fileName: '$id.jpg',
      relativePath: 'media/$id.jpg',
      kind: MediaKind.image,
      sizeBytes: 1,
      createdAt: day,
      addedAt: day,
      width: 400,
      height: 400,
    );
    final items = <MediaItem>[
      item('d1', DateTime(2024, 1, 1)),
      item('d2', DateTime(2024, 2, 1)),
    ];
    List<String>? reordered;

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: MaterialApp(
          home: Scaffold(
            body: MediaGridView(
              items: items,
              columns: 4,
              groupByDay: false,
              reorderMode: true,
              reorderAcrossDays: true,
              onTap: (_) {},
              onReorderList: (ids) => reordered = ids,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    Finder thumbOf(String id) => find.byWidgetPredicate(
      (widget) => widget is MediaThumbnail && widget.item.id == id,
    );
    // 没有日期表头，第一行从顶部开始（默认模式会预留 44px）
    expect(tester.getRect(thumbOf('d1')).top, lessThan(20));

    // 长按第一张，拖到第二张上松手：跨日期也允许换位
    final gesture = await tester.startGesture(
      tester.getCenter(thumbOf('d1')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(thumbOf('d2')));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(reordered, orderedEquals(<String>['d2', 'd1']));
  });

  testWidgets('仓库：addToBundle 追加图片并更新张数', (tester) async {
    final repository = await newRepository(tester, 'bundle_add_');
    final images = repository.items
        .where((item) => !item.isVideo && !item.isBundle)
        .take(4)
        .toList(growable: false);
    final firstIds = [for (final item in images.take(2)) item.id];
    final extraIds = [for (final item in images.skip(2)) item.id];
    await tester.runAsync(() => repository.createBundle(firstIds));
    final bundle = repository.items.firstWhere((item) => item.isBundle);

    final error = await tester.runAsync(
      () => repository.addToBundle(bundle.id, extraIds),
    );
    expect(error, isNull);

    final updated = repository.itemById(bundle.id)!;
    expect(updated.bundleItemIds, orderedEquals([...firstIds, ...extraIds]));
    expect(updated.fileName, '项目束 · 4 张');
    // 加进束的图片不再出现在时间线顶层
    expect(repository.items.any((item) => extraIds.contains(item.id)), isFalse);

    // 批量移出：顺序保持，张数回落
    final removed = await tester.runAsync(
      () => repository.removeFromBundleMany(bundle.id, extraIds),
    );
    expect(removed, extraIds.length);
    final after = repository.itemById(bundle.id)!;
    expect(after.bundleItemIds, orderedEquals(firstIds));
    expect(after.fileName, '项目束 · 2 张');
    expect(
      repository.items.where((item) => extraIds.contains(item.id)).length,
      extraIds.length,
    );
  });
}
