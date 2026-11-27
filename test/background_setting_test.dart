// 背景图片设置的持久化与入口测试。
//
// 覆盖三件事：全局与相册配置各自落盘、删除相册时清理相册背景、
// 设置页提供入口且打开后进入选图状态。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/background_setting.dart';
import 'package:untitledflutterprogram/models/collection_ref.dart';
import 'package:untitledflutterprogram/pages/album_detail_page.dart';
import 'package:untitledflutterprogram/pages/settings_page.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/services/native_gallery.dart';
import 'package:untitledflutterprogram/theme/app_theme.dart';
import 'package:untitledflutterprogram/widgets/background_editor.dart';
import 'package:untitledflutterprogram/widgets/background_image.dart';
import 'package:untitledflutterprogram/widgets/background_thumbnail.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';

void main() {
  // 演示图用 Picture.toImage 渲染，需要先初始化测试绑定。
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Directory> tempDirectory(String prefix) async {
    final directory = await Directory.systemTemp.createTemp(prefix);
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    return directory;
  }

  test('全局与相册背景图分别持久化，删除相册时清理相册配置', () async {
    final directory = await tempDirectory('background_persist_');
    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    final seeded = await repository.seedDemoContent();
    expect(seeded.ok, isTrue);
    final itemId = repository.items.first.id;
    final album = await repository.createAlbum('旅行');

    await repository.setBackgroundSetting(
      BackgroundSetting(
        itemId: itemId,
        alignmentX: 0.3,
        alignmentY: -0.4,
        scale: 1.6,
      ),
    );
    await repository.setAlbumBackgroundSetting(
      album.id,
      const BackgroundSetting(itemId: '?', alignmentX: -1, alignmentY: 0.5),
    );
    // 上面故意用不存在的 id：仓库应拒绝写入
    expect(repository.albumBackgroundSetting(album.id), isNull);

    await repository.setAlbumBackgroundSetting(
      album.id,
      BackgroundSetting(
        itemId: itemId,
        alignmentX: -1,
        alignmentY: 0.5,
        scale: 2.2,
      ),
    );
    // 收藏页也是独立的一份配置
    await repository.setFavoritesBackgroundSetting(
      BackgroundSetting(itemId: itemId, alignmentX: 0.2, alignmentY: 0.1),
    );
    expect(repository.backgroundSetting?.itemId, itemId);
    expect(repository.backgroundFile(repository.backgroundSetting), isNotNull);
    expect(repository.albumBackgroundSetting(album.id)?.alignmentX, -1);
    expect(
      repository.favoritesBackgroundSetting?.alignmentX,
      closeTo(0.2, 1e-9),
    );

    // 重启后两份配置都还在，位置与放大倍数保持精度。
    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(restored.backgroundSetting?.itemId, itemId);
    expect(restored.backgroundSetting?.alignmentX, closeTo(0.3, 1e-9));
    expect(restored.backgroundSetting?.alignmentY, closeTo(-0.4, 1e-9));
    expect(restored.backgroundSetting?.scale, closeTo(1.6, 1e-9));
    final restoredAlbum = restored.albums.firstWhere((a) => a.name == '旅行');
    expect(
      restored.albumBackgroundSetting(restoredAlbum.id)?.alignmentY,
      closeTo(0.5, 1e-9),
    );
    expect(
      restored.albumBackgroundSetting(restoredAlbum.id)?.scale,
      closeTo(2.2, 1e-9),
    );
    expect(restored.favoritesBackgroundSetting?.scale, closeTo(1.0, 1e-9));
    expect(restored.favoritesBackgroundSetting?.alignmentY, closeTo(0.1, 1e-9));

    // 删除相册只清相册背景，全局与收藏页背景不受影响。
    await restored.deleteAlbum(restoredAlbum.id);
    expect(restored.albumBackgroundSetting(restoredAlbum.id), isNull);
    expect(restored.backgroundSetting?.itemId, itemId);
    expect(restored.favoritesBackgroundSetting?.itemId, itemId);

    final afterDelete = GalleryRepository(baseDirectory: directory);
    await afterDelete.load();
    expect(afterDelete.backgroundSetting?.itemId, itemId);
    expect(afterDelete.favoritesBackgroundSetting?.itemId, itemId);
    expect(afterDelete.albumBackgroundSetting(restoredAlbum.id), isNull);
  });

  testWidgets('设置页提供背景图片入口，打开后进入选图状态', (tester) async {
    late Directory directory;
    late GalleryRepository repository;
    await tester.runAsync(() async {
      directory = await tempDirectory('background_ui_');
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.seedDemoContent();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('背景图片'), findsOneWidget);
    await tester.tap(find.text('背景图片'));
    await tester.pumpAndSettle();

    // 没有已保存的配置：直接进入选图态，网格里是应用内的图片缩略图。
    expect(find.text('点选一张照片作为背景'), findsOneWidget);
    expect(find.byType(MediaThumbnail), findsWidgets);
    // 选图阶段还没有可保存的位置，保存按钮被禁用。
    final save = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '保存'),
    );
    expect(save.onPressed, isNull);
  });

  testWidgets('收藏页的更多菜单提供独立背景入口', (tester) async {
    late Directory directory;
    late GalleryRepository repository;
    await tester.runAsync(() async {
      directory = await tempDirectory('background_favorites_');
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.seedDemoContent();
      await repository.toggleFavorite(
        repository.items.take(2).map((item) => item.id).toSet(),
      );
      await repository.setFavoritesBackgroundSetting(
        BackgroundSetting(
          itemId: repository.favoriteItems.first.id,
          alignmentX: 0.2,
        ),
      );
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: const MaterialApp(
          home: AlbumDetailPage(collection: CollectionRef.favorites()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    expect(find.text('更改封面'), findsOneWidget);
    expect(find.text('背景图片'), findsOneWidget);
    // 已选背景在菜单里带一张缩略图
    expect(find.byType(BackgroundThumbnail), findsOneWidget);

    // 点进去打开的是收藏页自己的编辑器，标题与全局 / 相册入口区分开。
    await tester.tap(find.text('背景图片'));
    await tester.pumpAndSettle();
    expect(find.text('收藏背景'), findsOneWidget);
  });

  test('收藏 / 未分类的封面与未分类背景独立持久化，并校验封面属于对应分组', () async {
    final directory = await tempDirectory('virtual_card_setting_');
    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    final seeded = await repository.seedDemoContent();
    expect(seeded.ok, isTrue);

    // 收藏封面：只能从收藏项里挑
    final favorites = repository.favoriteItems;
    expect(favorites.length, greaterThan(1));
    final favoriteCover = favorites.last.id;
    await repository.setCardCover(
      GalleryRepository.favoritesCardKey,
      favoriteCover,
    );
    expect(
      repository.cardCoverItemIdFor(GalleryRepository.favoritesCardKey),
      favoriteCover,
    );
    final notFavorite = repository.items.firstWhere((item) => !item.favorite);
    await repository.setCardCover(
      GalleryRepository.favoritesCardKey,
      notFavorite.id,
    );
    // 非收藏项被拒绝，原封面保持不变
    expect(
      repository.cardCoverItemIdFor(GalleryRepository.favoritesCardKey),
      favoriteCover,
    );

    // 种子只生成图片、不建相册：这里自己建一个，造出「已入册」项，
    // 未分类项则直接取一张没进相册的图。
    final unfiledItem = repository.items.last;
    final inAlbumItem = repository.items.first.id;
    final album = await repository.createAlbum('个人相册');
    await repository.setItemAlbums(<String>[inAlbumItem], {album.id});
    expect(
      repository.unfiledItems.any((item) => item.id == unfiledItem.id),
      isTrue,
    );
    await repository.setCardCover(
      GalleryRepository.unfiledCardKey,
      unfiledItem.id,
    );
    // 已在相册里的项不能当未分类封面
    await repository.setCardCover(
      GalleryRepository.unfiledCardKey,
      inAlbumItem,
    );
    expect(
      repository.cardCoverItemIdFor(GalleryRepository.unfiledCardKey),
      unfiledItem.id,
    );

    // 未分类背景与收藏背景各存一份
    final background = BackgroundSetting(
      itemId: notFavorite.id,
      alignmentX: 0.35,
      alignmentY: -0.2,
    );
    await repository.setUnfiledBackgroundSetting(background);
    await repository.setFavoritesBackgroundSetting(
      BackgroundSetting(itemId: favoriteCover, alignmentX: -0.5),
    );

    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(
      restored.cardCoverItemIdFor(GalleryRepository.favoritesCardKey),
      favoriteCover,
    );
    expect(
      restored.cardCoverItemIdFor(GalleryRepository.unfiledCardKey),
      unfiledItem.id,
    );
    expect(restored.unfiledBackgroundSetting?.itemId, notFavorite.id);
    expect(restored.unfiledBackgroundSetting?.alignmentX, closeTo(0.35, 1e-9));
    expect(restored.favoritesBackgroundSetting?.itemId, favoriteCover);

    // 清除封面后回到「用最新一项」的默认行为
    await restored.setCardCover(GalleryRepository.favoritesCardKey, null);
    expect(
      restored.cardCoverItemIdFor(GalleryRepository.favoritesCardKey),
      isNull,
    );
  });

  test('背景放大倍数缺省为 1，越界值读取时夹紧', () {
    // 旧索引没有 s 键：按 1 倍处理，序列化时也不额外写 s。
    final legacy = BackgroundSetting.fromJson(<String, dynamic>{
      'itemId': 'a',
      'x': 0.2,
      'y': -0.1,
    });
    expect(legacy?.scale, 1.0);
    expect(legacy?.toJson().containsKey('s'), isFalse);

    expect(
      BackgroundSetting.fromJson(<String, dynamic>{'itemId': 'a', 's': 9})
          ?.scale,
      BackgroundSetting.maxScale,
    );
    expect(
      BackgroundSetting.fromJson(<String, dynamic>{'itemId': 'a', 's': 0.2})
          ?.scale,
      BackgroundSetting.minScale,
    );

    final scaled = BackgroundSetting(itemId: 'a', scale: 2.5);
    expect(scaled.toJson()['s'], 2.5);
    expect(scaled.copyWith(alignmentX: 0.5).scale, 2.5);
  });

  testWidgets('背景图放大时铺到更大的虚拟画布，1 倍保持普通 cover', (tester) async {
    final file = File('background_image_missing.png');
    Future<void> pump(double scale, {double x = 0, double y = 0}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 200,
              height: 100,
              child: BackgroundImage(
                file: file,
                scale: scale,
                alignmentX: x,
                alignmentY: y,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await pump(1);
    expect(find.byType(OverflowBox), findsNothing);

    await pump(2.5, x: -1, y: 1);
    final overflow = tester.widget<OverflowBox>(find.byType(OverflowBox));
    // 视口 200×100，放大 2.5 倍后虚拟画布为 500×250；对齐方式沿用归一化位置。
    expect(overflow.minWidth, 500);
    expect(overflow.maxWidth, 500);
    expect(overflow.minHeight, 250);
    expect(overflow.maxHeight, 250);
    expect(overflow.alignment, const Alignment(-1, 1));
  });

  testWidgets('背景编辑页底色跟随主题，不再固定纯黑', (tester) async {
    late Directory directory;
    late GalleryRepository repository;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('background_editor_');
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
    });
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    for (final theme in <ThemeData>[AppTheme.dark(), AppTheme.glassLight()]) {
      await tester.pumpWidget(
        ChangeNotifierProvider<GalleryRepository>.value(
          value: repository,
          child: MaterialApp(
            theme: theme,
            home: const BackgroundEditorPage(title: '测试背景'),
          ),
        ),
      );
      await tester.pump();
      // MaterialApp 的主题切换有 200ms 插值；等它结束再读 Scaffold 底色。
      await tester.pump(const Duration(milliseconds: 300));
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffold.backgroundColor, theme.scaffoldBackgroundColor);
      expect(scaffold.backgroundColor, isNot(Colors.black));
      // 顶部 / 底部栏不再铺渐变底色：编辑页里不应再出现带渐变的装饰层。
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).gradient != null,
        ),
        findsNothing,
      );
    }
  });

  testWidgets('背景编辑页双指捏合可放大，保存后写入放大倍数', (tester) async {
    late Directory directory;
    late GalleryRepository repository;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('background_pinch_');
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.seedDemoContent();
      final item = repository.items.firstWhere(
        (each) => !each.isVideo && !each.isBundle,
      );
      await repository.setBackgroundSetting(BackgroundSetting(itemId: item.id));
    });
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    BackgroundEditResult? result;
    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showBackgroundEditor(
                      context,
                      title: '测试背景',
                      initial: repository.backgroundSetting,
                    );
                  },
                  child: const Text('打开编辑器'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开编辑器'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(BackgroundImage), findsOneWidget);

    // 两指从 60px 间距拉到 180px：scale 应放大，上限 3 倍。
    final center = tester.getCenter(find.byType(BackgroundImage));
    final first = await tester.startGesture(center - const Offset(30, 0));
    final second = await tester.startGesture(center + const Offset(30, 0));
    await tester.pump();
    await first.moveBy(const Offset(-60, 0));
    await second.moveBy(const Offset(60, 0));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pump();

    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(result, isNotNull);
    expect(result!.setting, isNotNull);
    expect(result!.setting!.scale, greaterThan(1.0));
    expect(
      result!.setting!.scale,
      lessThanOrEqualTo(BackgroundSetting.maxScale),
    );
  });

  test('设置背景会复制独立副本，删除原图后背景仍然可用', () async {
    final directory = await tempDirectory('background_copy_');
    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    expect((await repository.seedDemoContent()).ok, isTrue);

    final item = repository.items.first;
    await repository.setBackgroundSetting(
      BackgroundSetting(itemId: item.id, alignmentX: 0.25),
    );
    final setting = repository.backgroundSetting!;
    expect(setting.fileName, isNotNull);
    final copy = repository.backgroundFile(setting);
    expect(copy, isNotNull);
    // 背景读取的是 backgrounds/ 下的副本，而不是原图
    expect(copy!.path, isNot(repository.fileOf(item).path));
    expect(copy.existsSync(), isTrue);

    // 删除原图（条目消失、原文件进回收站）后，背景副本仍在
    await repository.deleteItems(<String>[item.id]);
    expect(repository.itemById(item.id), isNull);
    final afterDelete = repository.backgroundFile(repository.backgroundSetting);
    expect(afterDelete, isNotNull);
    expect(afterDelete!.existsSync(), isTrue);
    final copyPath = afterDelete.path;

    // 重启后仍然可用；清除背景时才删掉副本
    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(restored.backgroundFile(restored.backgroundSetting), isNotNull);
    await restored.setBackgroundSetting(null);
    expect(File(copyPath).existsSync(), isFalse);
  });
}
