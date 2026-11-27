import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/pages/albums_page.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';

/// 1×1 透明 PNG：测试里给相册塞几条真实可解码的图片，
/// 不用依赖磁盘上的示例照片。
const String _onePixelPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DAAAAE'
    'AQEARwbK3gAAAABJRU5ErkJggg==';

/// 建一个临时仓库；testWidgets 里的真实磁盘 IO 必须走 runAsync。
Future<GalleryRepository> _repository(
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
  late GalleryRepository repository;
  await tester.runAsync(() async {
    repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
  });
  return repository;
}

/// 照片层内部动画组件的 key，和 albums_page 里的拼法保持一致。
ValueKey<String> _layerKey(
  String cardKey,
  AlbumCardStyle style,
  int photoIndex,
  String part,
) => ValueKey<String>('$cardKey|${style.name}|$photoIndex|$part');

/// 建一个带一张相册、若干张 1×1 图片的临时仓库，用来验证图片数量上限。
Future<GalleryRepository> _repositoryWithAlbum(
  WidgetTester tester, {
  required String prefix,
  required int photoCount,
  required AlbumCardStyle style,
  int? cardPhotoCount,
}) async {
  final directory = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    try {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    } catch (_) {
      // Windows 上 index.json 可能短暂被占用，交给系统清理临时目录。
    }
  });
  final media = Directory('${directory.path}/media')
    ..createSync(recursive: true);
  final bytes = base64Decode(_onePixelPng);
  final now = DateTime(2026, 1, 1).millisecondsSinceEpoch;
  final ids = <String>[];
  final items = <Map<String, Object?>>[];
  for (var i = 0; i < photoCount; i++) {
    final id = 'photo$i';
    ids.add(id);
    final file = File('${media.path}/photo$i.png')..writeAsBytesSync(bytes);
    items.add(<String, Object?>{
      'id': id,
      'fileName': 'photo$i.png',
      'relativePath': 'media/photo$i.png',
      'kind': 'image',
      'sizeBytes': file.lengthSync(),
      'createdAt': now - i * 60000,
      'addedAt': now - i * 60000,
      'durationMs': 0,
      'width': 1,
      'height': 1,
      'mimeType': 'image/png',
      'favorite': false,
      'sortIndex': 0,
    });
  }
  final index = <String, Object?>{
    'version': 2,
    'settings': <String, Object?>{
      'albumCardStyles': <String, String>{'album1': style.name},
      if (cardPhotoCount != null)
        'albumCardPhotoCounts': <String, int>{'album1': cardPhotoCount},
    },
    'albums': <Map<String, Object?>>[
      <String, Object?>{
        'id': 'album1',
        'name': '旅行',
        'createdAt': now,
        'itemIds': ids,
        'coverItemId': null,
      },
    ],
    'items': items,
    'trash': <Object?>[],
  };
  File('${directory.path}/index.json').writeAsStringSync(jsonEncode(index));

  late GalleryRepository repository;
  await tester.runAsync(() async {
    repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
  });
  return repository;
}

void main() {
  test('每张卡片的样式独立保存，重载后恢复', () async {
    final directory = Directory.systemTemp.createTempSync('album_card_style_');
    addTearDown(() {
      try {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      } catch (_) {
        // 允许 Windows 上短暂的句柄占用
      }
    });

    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    final travel = await repository.createAlbum('旅行');
    final work = await repository.createAlbum('工作');
    expect(repository.cardStyleFor(travel.id), AlbumCardStyle.classic);

    await repository.setAlbumCardStyleFor(travel.id, AlbumCardStyle.stacked);
    await repository.setAlbumCardStyleFor(
      GalleryRepository.favoritesCardKey,
      AlbumCardStyle.film,
    );
    await repository.setAlbumCardStyleFor(
      GalleryRepository.unfiledCardKey,
      AlbumCardStyle.carousel,
    );

    final reopened = GalleryRepository(baseDirectory: directory);
    await reopened.load();
    expect(reopened.cardStyleFor(travel.id), AlbumCardStyle.stacked);
    expect(reopened.cardStyleFor(work.id), AlbumCardStyle.classic);
    expect(
      reopened.cardStyleFor(GalleryRepository.favoritesCardKey),
      AlbumCardStyle.film,
    );
    expect(
      reopened.cardStyleFor(GalleryRepository.unfiledCardKey),
      AlbumCardStyle.carousel,
    );
  });

  test('每张卡片的文字位置独立保存，靠左恢复默认', () async {
    final directory = Directory.systemTemp.createTempSync('album_text_align_');
    addTearDown(() {
      try {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      } catch (_) {
        // 允许 Windows 上短暂的句柄占用
      }
    });

    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    final travel = await repository.createAlbum('旅行');
    final work = await repository.createAlbum('工作');
    expect(repository.cardTextAlignFor(travel.id), AlbumCardTextAlign.left);

    await repository.setAlbumCardTextAlignFor(
      travel.id,
      AlbumCardTextAlign.center,
    );
    await repository.setAlbumCardTextAlignFor(
      GalleryRepository.favoritesCardKey,
      AlbumCardTextAlign.right,
    );
    // 改到靠左应该移除覆盖项，回到默认值
    await repository.setAlbumCardTextAlignFor(
      work.id,
      AlbumCardTextAlign.right,
    );
    await repository.setAlbumCardTextAlignFor(work.id, AlbumCardTextAlign.left);

    final reopened = GalleryRepository(baseDirectory: directory);
    await reopened.load();
    expect(reopened.cardTextAlignFor(travel.id), AlbumCardTextAlign.center);
    expect(reopened.cardTextAlignFor(work.id), AlbumCardTextAlign.left);
    expect(
      reopened.cardTextAlignFor(GalleryRepository.favoritesCardKey),
      AlbumCardTextAlign.right,
    );
  });

  test('每张卡片的图片数量独立保存，默认 13 张', () async {
    final directory = Directory.systemTemp.createTempSync('album_photo_count_');
    addTearDown(() {
      try {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      } catch (_) {
        // 允许 Windows 上短暂的句柄占用
      }
    });

    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    final travel = await repository.createAlbum('旅行');
    final work = await repository.createAlbum('工作');
    expect(
      repository.cardPhotoCountFor(travel.id),
      GalleryRepository.maxAlbumCardPhotos,
    );

    await repository.setAlbumCardPhotoCountFor(travel.id, 5);
    await repository.setAlbumCardPhotoCountFor(
      GalleryRepository.favoritesCardKey,
      3,
    );
    // 改回上限应该移除覆盖项
    await repository.setAlbumCardPhotoCountFor(work.id, 4);
    await repository.setAlbumCardPhotoCountFor(
      work.id,
      GalleryRepository.maxAlbumCardPhotos,
    );

    final reopened = GalleryRepository(baseDirectory: directory);
    await reopened.load();
    expect(reopened.cardPhotoCountFor(travel.id), 5);
    expect(
      reopened.cardPhotoCountFor(work.id),
      GalleryRepository.maxAlbumCardPhotos,
    );
    expect(reopened.cardPhotoCountFor(GalleryRepository.favoritesCardKey), 3);
    expect(
      reopened.cardPhotoCountFor(GalleryRepository.unfiledCardKey),
      GalleryRepository.maxAlbumCardPhotos,
    );
  });

  test('旧版全局样式迁移到每张卡片，之后各卡片互不影响', () async {
    final directory = Directory.systemTemp.createTempSync('album_card_legacy_');
    addTearDown(() {
      try {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      } catch (_) {
        // 允许 Windows 上短暂的句柄占用
      }
    });

    // 模拟旧索引：只有一个全局 albumCardStyle 键
    File('${directory.path}/index.json').writeAsStringSync(
      '{"version":2,"settings":{"albumCardStyle":"stacked"},'
      '"items":[],"albums":[],"trash":[]}',
    );
    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    expect(
      repository.cardStyleFor(GalleryRepository.favoritesCardKey),
      AlbumCardStyle.stacked,
    );
    expect(
      repository.cardStyleFor(GalleryRepository.unfiledCardKey),
      AlbumCardStyle.stacked,
    );

    // 只改收藏这张卡片，未分类保持迁移过来的层叠样式
    await repository.setAlbumCardStyleFor(
      GalleryRepository.favoritesCardKey,
      AlbumCardStyle.fan,
    );
    final reopened = GalleryRepository(baseDirectory: directory);
    await reopened.load();
    expect(
      reopened.cardStyleFor(GalleryRepository.favoritesCardKey),
      AlbumCardStyle.fan,
    );
    expect(
      reopened.cardStyleFor(GalleryRepository.unfiledCardKey),
      AlbumCardStyle.stacked,
    );
  });

  testWidgets('卡片菜单列出全部样式，选样式只影响这张卡片', (tester) async {
    final repository = await _repository(tester, 'album_card_style_ui_');
    late String travelId;
    await tester.runAsync(() async {
      travelId = (await repository.createAlbum('旅行')).id;
      await repository.createAlbum('工作');
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    // 首帧网格列数补间 + 滚动条淡入
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 卡片底部不再有「更多」按钮，菜单只能靠长按打开
    expect(find.byIcon(Icons.more_horiz_rounded), findsNothing);

    // 长按第一张（收藏）卡片打开菜单
    await tester.longPress(find.text('收藏'));
    await tester.pumpAndSettle();

    expect(find.text('卡片样式'), findsOneWidget);
    expect(find.text('只影响这张卡片'), findsOneWidget);
    // 所有样式、图片数量滑杆和三种文字位置都在菜单里；默认样式排第一
    for (final style in AlbumCardStyle.values) {
      expect(find.text(style.label), findsOneWidget);
    }
    expect(find.text('图片数量'), findsOneWidget);
    expect(
      find.text(
        '照片样式 · 含封面 · 最多 '
        '${GalleryRepository.maxAlbumCardPhotos} 张',
      ),
      findsOneWidget,
    );
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('文字位置'), findsOneWidget);
    expect(find.text('底部文字'), findsOneWidget);
    for (final align in AlbumCardTextAlign.values) {
      expect(find.text(align.label), findsOneWidget);
    }
    // 收藏虽然是虚拟相册，也有自己的封面与背景；重命名 / 删除不出现
    expect(find.text('更改封面'), findsOneWidget);
    expect(find.text('背景图片'), findsOneWidget);
    expect(find.text('重命名相册'), findsNothing);
    expect(find.text('删除相册'), findsNothing);

    await tester.tap(find.text('层叠'));
    await tester.pumpAndSettle();

    expect(
      repository.cardStyleFor(GalleryRepository.favoritesCardKey),
      AlbumCardStyle.stacked,
    );
    expect(repository.cardStyleFor(travelId), AlbumCardStyle.classic);
    // 只有收藏卡换成层叠：这张卡的封面层有独立 key，其余卡片仍是默认样式
    expect(
      find.byKey(
        _layerKey(
          GalleryRepository.favoritesCardKey,
          AlbumCardStyle.stacked,
          0,
          'scale',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(_layerKey(travelId, AlbumCardStyle.stacked, 0, 'scale')),
      findsNothing,
    );
    // 换样式后仍然不出现「更多」按钮
    expect(find.byIcon(Icons.more_horiz_rounded), findsNothing);
  });

  testWidgets('样式区固定两行，上下拖动可看到后面的样式', (tester) async {
    final repository = await _repository(tester, 'album_style_scroll_');
    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.longPress(find.text('收藏'));
    await tester.pumpAndSettle();

    final scroll = find.byKey(const ValueKey<String>('album_style_scroll'));
    expect(scroll, findsOneWidget);
    // 两行 × 78 高 + 行距 8
    expect(tester.getSize(scroll).height, moreOrLessEquals(164));
    // 最后一种样式已经构建，但还没滚进视口
    final lastLabel = AlbumCardStyle.values.last.label;
    expect(find.text(lastLabel).hitTestable(), findsNothing);

    await tester.drag(scroll, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text(lastLabel).hitTestable(), findsOneWidget);
  });

  testWidgets('长按菜单可改底部文字位置，居中 / 靠右只影响这张卡片', (tester) async {
    final repository = await _repository(tester, 'album_text_align_ui_');
    late String travelId;
    await tester.runAsync(() async {
      travelId = (await repository.createAlbum('旅行')).id;
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    Future<void> choose(String label) async {
      await tester.longPress(find.text('旅行'));
      await tester.pumpAndSettle();
      // 菜单加上图片数量后变高，先把目标滚进可视区再点
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await choose('居中');
    expect(repository.cardTextAlignFor(travelId), AlbumCardTextAlign.center);
    expect(tester.widget<Text>(find.text('旅行')).textAlign, TextAlign.center);
    // 两张 0 项卡片：旅行居中、收藏仍靠左
    expect(
      tester
          .widgetList<Text>(find.text('0 项 · 0 B'))
          .where((text) => text.textAlign == TextAlign.center),
      hasLength(1),
    );
    expect(tester.widget<Text>(find.text('收藏')).textAlign, TextAlign.left);

    await choose('靠右');
    expect(repository.cardTextAlignFor(travelId), AlbumCardTextAlign.right);
    expect(tester.widget<Text>(find.text('旅行')).textAlign, TextAlign.right);
  });

  testWidgets('长按菜单拖动图片数量滑杆会保存新数量', (tester) async {
    final repository = await _repository(tester, 'album_photo_count_ui_');

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.longPress(find.text('收藏'));
    await tester.pumpAndSettle();

    final slider = find.byType(Slider);
    expect(slider, findsOneWidget);
    // 菜单较长，先滚到滑杆再拖
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    await tester.drag(slider, const Offset(-120, 0));
    await tester.pumpAndSettle();

    expect(
      repository.cardPhotoCountFor(GalleryRepository.favoritesCardKey),
      inInclusiveRange(1, 11),
    );
  });

  testWidgets('按住照片卡片时每层放大到 1.02，并展开到新的角度', (tester) async {
    final repository = await _repository(tester, 'album_card_press_');
    await tester.runAsync(
      () => repository.setAlbumCardStyleFor(
        GalleryRepository.favoritesCardKey,
        AlbumCardStyle.stacked,
      ),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    final scaleFinder = find.byKey(
      _layerKey(
        GalleryRepository.favoritesCardKey,
        AlbumCardStyle.stacked,
        0,
        'scale',
      ),
    );
    final rotationFinder = find.byKey(
      _layerKey(
        GalleryRepository.favoritesCardKey,
        AlbumCardStyle.stacked,
        0,
        'rotation',
      ),
    );
    final positionFinder = find.byKey(
      _layerKey(
        GalleryRepository.favoritesCardKey,
        AlbumCardStyle.stacked,
        0,
        'position',
      ),
    );

    double scaleOf(Transform transform) => transform.transform.storage[0];
    double sinOf(Transform transform) => transform.transform.storage[1];
    expect(scaleOf(tester.widget<Transform>(scaleFinder)), 1);
    final idleSin = sinOf(tester.widget<Transform>(rotationFinder));
    final idleWidth = tester.widget<Positioned>(positionFinder).width!;

    // 按在标题文字上：整组都由同一个 GestureDetector 接收
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('收藏')),
    );
    // 先走一帧让按压控制器的 Ticker 开始计时，再推进 250ms
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      scaleOf(tester.widget<Transform>(scaleFinder)),
      closeTo(1.02, 0.0001),
    );
    expect(sinOf(tester.widget<Transform>(rotationFinder)), isNot(idleSin));
    expect(
      tester.widget<Positioned>(positionFinder).width,
      greaterThan(idleWidth),
    );

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(scaleOf(tester.widget<Transform>(scaleFinder)), 1);
  });

  testWidgets('列数补间期间照片按目标尺寸解码，不再逐帧换分辨率', (tester) async {
    final repository = await _repositoryWithAlbum(
      tester,
      prefix: 'album_cache_freeze_',
      photoCount: 6,
      style: AlbumCardStyle.stacked,
      cardPhotoCount: 6,
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    int cacheWidthOf(int photoIndex) {
      final layer = find.byKey(
        _layerKey('album1', AlbumCardStyle.stacked, photoIndex, 'scale'),
      );
      final image = tester.widget<Image>(
        find.descendant(of: layer, matching: find.byType(Image)).first,
      );
      return (image.image as ResizeImage).width!;
    }

    final before = cacheWidthOf(0);
    // 2 → 4 列：补间一开始就按目标尺寸解码
    await tester.runAsync(() => repository.setAlbumColumns(4));
    await tester.pump();
    final target = cacheWidthOf(0);
    expect(target, isNot(before));

    // 补间中途的任意一帧解码宽度都保持目标值，不会跟着插值尺寸变化
    await tester.pump(const Duration(milliseconds: 60));
    expect(cacheWidthOf(0), target);
    await tester.pump(const Duration(milliseconds: 60));
    expect(cacheWidthOf(0), target);
    // 收尾时当前尺寸正好等于目标尺寸，不需要再解码一次
    await tester.pump(const Duration(milliseconds: 200));
    expect(cacheWidthOf(0), target);
  });

  testWidgets('第二根手指落下会收回照片卡的按压展开', (tester) async {
    final repository = await _repository(tester, 'album_multi_touch_press_');
    await tester.runAsync(
      () => repository.setAlbumCardStyleFor(
        GalleryRepository.favoritesCardKey,
        AlbumCardStyle.stacked,
      ),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    final scaleFinder = find.byKey(
      _layerKey(
        GalleryRepository.favoritesCardKey,
        AlbumCardStyle.stacked,
        0,
        'scale',
      ),
    );
    double scale() =>
        tester.widget<Transform>(scaleFinder).transform.storage[0];

    final first = await tester.startGesture(tester.getCenter(find.text('收藏')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(scale(), closeTo(1.02, 0.0001));

    // 第二根手指落在页面其它位置：不必等捏合真正开始，直接收回
    final second = await tester.startGesture(
      tester.getCenter(find.byType(CustomScrollView)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(scale(), closeTo(1, 0.0001));

    await second.cancel();
    await first.cancel();
    await tester.pump();
  });

  testWidgets('列数补间期间收回按压展开，结束后恢复可按', (tester) async {
    final repository = await _repositoryWithAlbum(
      tester,
      prefix: 'album_morph_press_',
      photoCount: 6,
      style: AlbumCardStyle.stacked,
      cardPhotoCount: 6,
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    final scaleFinder = find.byKey(
      _layerKey('album1', AlbumCardStyle.stacked, 0, 'scale'),
    );
    double scale() =>
        tester.widget<Transform>(scaleFinder).transform.storage[0];

    final gesture = await tester.startGesture(tester.getCenter(scaleFinder));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(scale(), closeTo(1.02, 0.0001));

    // 列数补间一开始就把展开收回，不再和网格抢帧。
    // 80ms 后就取消这次触摸（总按住 330ms）：既不会触发长按菜单，
    // 也不会因为松手被识别成点击而跳进相册详情。
    await tester.runAsync(() => repository.setAlbumColumns(4));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await gesture.cancel();
    await tester.pump();
    // 补间 180ms + 按压收回 210ms 都走完
    await tester.pump(const Duration(milliseconds: 250));
    expect(scale(), closeTo(1, 0.0001));

    // 补间结束后再按，展开动画恢复正常
    final again = await tester.startGesture(tester.getCenter(scaleFinder));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(scale(), closeTo(1.02, 0.0001));
    await again.cancel();
    await tester.pump();
  });

  testWidgets('默认样式底部文字保持 14.5 / 11.5，不随列数缩小', (tester) async {
    final repository = await _repository(tester, 'album_card_text_');
    await tester.runAsync(() => repository.createAlbum('旅行'));

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 默认 2 列：字号就是基准字号（收藏卡同样是 0 项，一并检查）
    expect(tester.widget<Text>(find.text('旅行')).style?.fontSize, 14.5);
    expect(
      tester
          .widgetList<Text>(find.text('0 项 · 0 B'))
          .every((text) => text.style?.fontSize == 11.5),
      isTrue,
    );

    // 4 列：卡片明显变小，但底部文字仍是同一字号
    await tester.runAsync(() => repository.setAlbumColumns(4));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.widget<Text>(find.text('旅行')).style?.fontSize, 14.5);
    expect(
      tester
          .widgetList<Text>(find.text('0 项 · 0 B'))
          .every((text) => text.style?.fontSize == 11.5),
      isTrue,
    );

    // 再切回 2 列：字号仍不跟着卡片一起放大
    await tester.runAsync(() => repository.setAlbumColumns(2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.widget<Text>(find.text('旅行')).style?.fontSize, 14.5);
  });

  testWidgets('默认样式按压只缩封面，底部文字不参与缩放', (tester) async {
    final repository = await _repository(tester, 'album_cover_press_');
    await tester.runAsync(() => repository.createAlbum('旅行'));

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 两张经典卡片各有一个 AnimatedScale，它只包住封面
    expect(find.byType(AnimatedScale), findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byType(AnimatedScale),
        matching: find.text('旅行'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(AnimatedScale),
        matching: find.text('收藏'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(AnimatedScale),
        matching: find.byType(ClipRRect),
      ),
      findsWidgets,
    );

    // 按下去封面仍然有 0.97 的反馈，但文字不在缩放树里
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('旅行')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(
      tester
          .widgetList<AnimatedScale>(find.byType(AnimatedScale))
          .map((scale) => scale.scale),
      contains(0.97),
    );
    await gesture.up();
  });

  testWidgets('图片数量限制照片样式的层数，默认上限 13 张', (tester) async {
    final repository = await _repositoryWithAlbum(
      tester,
      prefix: 'album_photo_count_ui_',
      photoCount: 13,
      style: AlbumCardStyle.stacked,
      cardPhotoCount: 5,
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    int layers() {
      var count = 0;
      for (var index = 0; index < 13; index++) {
        final key = _layerKey('album1', AlbumCardStyle.stacked, index, 'scale');
        if (find.byKey(key).evaluate().isNotEmpty) count++;
      }
      return count;
    }

    expect(layers(), 5);

    // 回到默认上限：13 张相册照片全部铺开
    await tester.runAsync(
      () => repository.setAlbumCardPhotoCountFor('album1', 13),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(layers(), 13);

    // 1 张时只剩封面那一层
    await tester.runAsync(
      () => repository.setAlbumCardPhotoCountFor('album1', 1),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(layers(), 1);
  });

  testWidgets('所有照片样式在 13 张照片下都能渲染', (tester) async {
    final repository = await _repositoryWithAlbum(
      tester,
      prefix: 'album_card_styles_full_',
      photoCount: 13,
      style: AlbumCardStyle.stacked,
      cardPhotoCount: 13,
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    for (final style in AlbumCardStyle.values) {
      if (style == AlbumCardStyle.classic) continue;
      await tester.runAsync(
        () => repository.setAlbumCardStyleFor('album1', style),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));

      expect(tester.takeException(), isNull, reason: style.name);
      expect(
        find.byKey(_layerKey('album1', style, 0, 'scale')),
        findsOneWidget,
        reason: '${style.name} 的封面层没有渲染',
      );
      expect(
        find.byKey(_layerKey('album1', style, 12, 'scale')),
        findsOneWidget,
        reason: '${style.name} 没有用满 13 张照片',
      );
    }
  });

  testWidgets('所有照片样式在空相册上都能渲染并完成进场动画', (tester) async {
    final repository = await _repository(tester, 'album_card_styles_all_');

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    for (final style in AlbumCardStyle.values) {
      if (style == AlbumCardStyle.classic) continue;
      await tester.runAsync(
        () => repository.setAlbumCardStyleFor(
          GalleryRepository.favoritesCardKey,
          style,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));

      expect(
        find.byKey(
          _layerKey(GalleryRepository.favoritesCardKey, style, 0, 'scale'),
        ),
        findsOneWidget,
        reason: '${style.name} 的封面层没有渲染',
      );
      expect(tester.takeException(), isNull, reason: style.name);
    }
  });

  testWidgets('双指按住不弹卡片长按菜单，单指长按仍然正常', (tester) async {
    final repository = await _repository(tester, 'album_pinch_menu_');
    await tester.runAsync(() async {
      await repository.createAlbum('旅行');
      await repository.createAlbum('工作');
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    // 首帧网格列数补间 + 滚动条淡入
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 两根手指分别按在两张可见卡片上（收藏 / 工作）：长按计时器会照常
    // 到点，但页面在双指手势期间要把菜单吞掉（不震动、不弹层）。
    final first = await tester.startGesture(tester.getCenter(find.text('收藏')));
    final second = await tester.startGesture(tester.getCenter(find.text('工作')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('卡片样式'), findsNothing);

    await first.up();
    await second.up();
    await tester.pumpAndSettle();

    // 全部抬起后复位：单指长按仍能打开菜单
    await tester.longPress(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(find.text('卡片样式'), findsOneWidget);
  });
}
