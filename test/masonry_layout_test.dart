import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/utils/masonry_layout.dart';
import 'package:untitledflutterprogram/widgets/media_grid.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';

/// 造一条只用于布局测试的媒体记录；文件不存在也不影响格子尺寸，
/// 缩略图会落到 errorBuilder 的占位图。
MediaItem _item(
  String id, {
  required int width,
  required int height,
  MediaKind kind = MediaKind.image,
  int day = 1,
}) {
  return MediaItem(
    id: id,
    fileName: '$id.jpg',
    relativePath: 'media/$id.jpg',
    kind: kind,
    sizeBytes: 1,
    createdAt: DateTime(2024, 1, day),
    addedAt: DateTime(2024, 1, day),
    width: width,
    height: height,
  );
}

Future<GalleryRepository> _repository(
  WidgetTester tester,
  String prefix,
) async {
  // testWidgets 里的真实磁盘 IO 必须走 runAsync，否则会被 FakeAsync 挂住。
  final directory = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    try {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    } catch (_) {
      // 设置写入可能还在落盘，Windows 会短暂占用 index.json；
      // 临时目录交给系统清理，不影响测试结论。
    }
  });
  late GalleryRepository repository;
  await tester.runAsync(() async {
    repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
  });
  return repository;
}

void main() {
  test('瀑布流比例夹在 2/3~3/2，缺失尺寸与视频退回正方形', () {
    expect(masonryAspectRatio(width: 0, height: 800), 1);
    expect(masonryAspectRatio(width: 800, height: 0), 1);
    // 长截图与全景图按原比例会排成极端高度，必须夹住。
    expect(masonryAspectRatio(width: 300, height: 2400), 2 / 3);
    expect(masonryAspectRatio(width: 2400, height: 300), 3 / 2);
    // 普通横竖图保留原始比例。
    expect(masonryAspectRatio(width: 300, height: 400), closeTo(0.75, 1e-9));
    expect(masonryAspectRatio(width: 400, height: 300), closeTo(4 / 3, 1e-9));
    // 视频的编码尺寸不含旋转信息，统一按正方形处理。
    expect(masonryAspectRatio(width: 1920, height: 1080, forceSquare: true), 1);
  });

  test('列数低于 4 自动使用瀑布流，4 列及以上回到正方形', () {
    expect(masonryEnabledForColumns(1), isTrue);
    expect(masonryEnabledForColumns(2), isTrue);
    expect(masonryEnabledForColumns(3), isTrue);
    expect(masonryEnabledForColumns(4), isFalse);
    expect(masonryEnabledForColumns(16), isFalse);
  });

  test('瀑布流布局把每个条目放进最矮的一列', () {
    // 可用宽 203、2 列、间距 1：每格宽 101。
    final equal = computeMasonryTileLayout(
      aspectRatios: const <double>[1, 1, 1, 1],
      columns: 2,
      crossAxisExtent: 203,
      spacing: 1,
    );
    expect(equal.tileExtent, 101);
    expect(equal.mainAxisOffsets, <double>[0, 0, 102, 102]);
    expect(equal.crossAxisOffsets, <double>[0, 102, 0, 102]);
    expect(equal.totalExtent, 203);

    // 第一格是 2:1 横图（高 50.5），第三格会补进它的短列。
    final mixed = computeMasonryTileLayout(
      aspectRatios: const <double>[2, 1, 1],
      columns: 2,
      crossAxisExtent: 203,
      spacing: 1,
    );
    expect(mixed.mainAxisOffsets[0], 0);
    expect(mixed.mainAxisOffsets[1], 0);
    expect(mixed.mainAxisOffsets[2], closeTo(51.5, 1e-9));
    expect(mixed.crossAxisOffsets, <double>[0, 102, 0]);
    expect(mixed.totalExtent, closeTo(152.5, 1e-9));
  });

  testWidgets('瀑布流格高随图片比例变化，切换布局不抛重复 GlobalKey', (tester) async {
    final repository = await _repository(tester, 'masonry_app_');

    final items = <MediaItem>[
      _item('portrait', width: 300, height: 400),
      _item('landscape', width: 400, height: 300),
    ];

    var masonry = false;
    var columns = 4;
    late StateSetter setHostState;
    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return MediaGridView(
                  items: items,
                  columns: columns,
                  groupByDay: false,
                  masonry: masonry,
                  onTap: (_) {},
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    Finder thumbOf(String id) => find.byWidgetPredicate(
      (widget) => widget is MediaThumbnail && widget.item.id == id,
    );

    // 正方形模式：两张图同高同宽（1dp 间距不参与比较）。
    final squarePortrait = tester.getSize(thumbOf('portrait'));
    final squareLandscape = tester.getSize(thumbOf('landscape'));
    expect(squarePortrait.height, closeTo(squarePortrait.width, 0.01));
    expect(squareLandscape.height, closeTo(squarePortrait.height, 0.01));

    // 原地切到瀑布流：同一组 GlobalKey 换布局，不能报重复 Key。
    setHostState(() {
      masonry = true;
      columns = 3;
    });
    // 列数切换现在是一段 180ms 的逐格补间，等它播完再量尺寸。
    await tester.pumpAndSettle();

    final portrait2 = tester.getSize(thumbOf('portrait'));
    final landscape2 = tester.getSize(thumbOf('landscape'));
    // 3:4 竖图比 4:3 横图高，宽度仍按三列均分。
    expect(portrait2.height, greaterThan(landscape2.height));
    expect(portrait2.width, closeTo(landscape2.width, 0.01));
    expect(portrait2.height / portrait2.width, closeTo(4 / 3, 0.01));
    expect(landscape2.height / landscape2.width, closeTo(3 / 4, 0.01));

    // 列数变化：格宽缩小，格高按同一宽高比等比重算。
    setHostState(() => columns = 2);
    await tester.pumpAndSettle();

    final portrait3 = tester.getSize(thumbOf('portrait'));
    final landscape3 = tester.getSize(thumbOf('landscape'));
    expect(portrait3.width, greaterThan(portrait2.width));
    expect(portrait3.width, closeTo(landscape3.width, 0.01));
    expect(portrait3.height / portrait3.width, closeTo(4 / 3, 0.01));
    expect(landscape3.height / landscape3.width, closeTo(3 / 4, 0.01));
  });

  testWidgets('改列数跨过 3 / 4 时布局自动切换且锚点不跳', (tester) async {
    final repository = await _repository(tester, 'masonry_scroll_');

    final items = <MediaItem>[
      for (var i = 0; i < 36; i++)
        _item(
          'item$i',
          width: i.isEven ? 300 : 400,
          height: i.isEven ? 400 : 300,
        ),
    ];

    var columns = 3;
    late StateSetter setHostState;
    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return MediaGridView(
                  items: items,
                  columns: columns,
                  groupByDay: false,
                  // 与页面一致：列数 < 4 自动瀑布流。
                  masonry: masonryEnabledForColumns(columns),
                  onTap: (_) {},
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // 滚到中段，让首个可见项不是下标 0。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pump(const Duration(milliseconds: 300));

    // 记下视口里最靠上的那张缩略图及其屏幕位置。
    Finder topThumb() {
      final thumbs = tester
          .widgetList<MediaThumbnail>(find.byType(MediaThumbnail))
          .toList();
      MediaThumbnail? top;
      var topY = double.infinity;
      for (final thumb in thumbs) {
        final y = tester.getTopLeft(find.byWidget(thumb)).dy;
        if (y < topY) {
          topY = y;
          top = thumb;
        }
      }
      return find.byWidget(top!);
    }

    final topBefore = tester.widget<MediaThumbnail>(topThumb());
    final yBefore = tester.getTopLeft(topThumb()).dy;

    // 3 列（瀑布流）→ 4 列（正方形）：自动切换，且顶部那一项留在原高度。
    // 补间 180ms 播完再量坐标；播放期间锚点应一直被钉住。
    setHostState(() => columns = 4);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final topAfterFinder = find.byWidgetPredicate(
      (widget) =>
          widget is MediaThumbnail && widget.item.id == topBefore.item.id,
    );
    expect(topAfterFinder, findsOneWidget);
    expect(
      tester.getTopLeft(topAfterFinder).dy,
      closeTo(yBefore, 1.5),
      reason: '切换布局后视口顶部项应留在原来的屏幕高度',
    );
    // 4 列生效：可见格宽等于四列均分值。
    final expectedWidth = (800.0 - 1.0 * 3) / 4;
    final thumbs = tester.widgetList<MediaThumbnail>(
      find.byType(MediaThumbnail),
    );
    for (final thumb in thumbs) {
      final size = tester.getSize(find.byWidget(thumb));
      expect(size.width, closeTo(expectedWidth, 0.01));
    }
  });

  testWidgets('改列数按移动模式的 180ms 节奏逐格补间', (tester) async {
    final repository = await _repository(tester, 'masonry_anim_');
    final items = <MediaItem>[
      for (var i = 0; i < 24; i++) _item('anim$i', width: 400, height: 400),
    ];

    var columns = 4;
    late StateSetter setHostState;
    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return MediaGridView(
                  items: items,
                  columns: columns,
                  groupByDay: false,
                  masonry: masonryEnabledForColumns(columns),
                  onTap: (_) {},
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    Finder thumb(int index) => find.byWidgetPredicate(
      (widget) => widget is MediaThumbnail && widget.item.id == 'anim$index',
    );
    final width4 = tester.getSize(thumb(0)).width;

    setHostState(() => columns = 6);
    // 第一帧只启动补间，显示值仍停在 4 列。
    await tester.pump();
    expect(tester.getSize(thumb(0)).width, closeTo(width4, 0.01));

    // 90ms 时（easeOutCubic 约 87.5%）尺寸必须夹在 4 列与 6 列之间：
    // 既不是瞬间跳变，也不是完全没有动画。
    await tester.pump(const Duration(milliseconds: 90));
    final width6 = (800.0 - 1.0 * 5) / 6;
    final mid = tester.getSize(thumb(0)).width;
    expect(mid, lessThan(width4));
    expect(mid, greaterThan(width6));

    // 180ms 后到达目标列数。
    await tester.pumpAndSettle();
    expect(tester.getSize(thumb(0)).width, closeTo(width6, 0.01));
  });

  testWidgets('按日期分组时改列数也不跳（表头高度在差值里抵消）', (tester) async {
    final repository = await _repository(tester, 'masonry_grouped_');

    final items = <MediaItem>[
      for (var i = 0; i < 60; i++)
        _item(
          'item$i',
          width: i.isEven ? 300 : 400,
          height: i.isEven ? 400 : 300,
          day: i < 30 ? 2 : 1,
        ),
    ];

    var columns = 3;
    late StateSetter setHostState;
    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return MediaGridView(
                  items: items,
                  columns: columns,
                  groupByDay: true,
                  masonry: masonryEnabledForColumns(columns),
                  onTap: (_) {},
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
    await tester.pump(const Duration(milliseconds: 300));

    // 取视口里（底边在屏幕内）最靠上的缩略图。
    Finder visibleTopThumb() {
      MediaThumbnail? top;
      var topY = double.infinity;
      for (final thumb in tester.widgetList<MediaThumbnail>(
        find.byType(MediaThumbnail),
      )) {
        final rect = tester.getRect(find.byWidget(thumb));
        if (rect.bottom <= 0) continue;
        if (rect.top < topY) {
          topY = rect.top;
          top = thumb;
        }
      }
      return find.byWidget(top!);
    }

    final before = tester.widget<MediaThumbnail>(visibleTopThumb());
    final yBefore = tester.getTopLeft(visibleTopThumb()).dy;

    setHostState(() => columns = 4);
    await tester.pumpAndSettle();

    final after = find.byWidgetPredicate(
      (widget) => widget is MediaThumbnail && widget.item.id == before.item.id,
    );
    expect(after, findsOneWidget);
    expect(
      tester.getTopLeft(after).dy,
      closeTo(yBefore, 1.5),
      reason: '有日期表头时切换列数也应把顶部内容钉住',
    );
  });
}
