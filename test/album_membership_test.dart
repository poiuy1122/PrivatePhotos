// 相册归属替换（多选面板确认）的回归测试。
//
// 背景：智能整理「创建相册」旧实现只做 addToAlbum，原来已在其它相册的
// 照片会同时留在多个相册里。现在多选面板按「最终归属 = 勾选集」结算，
// 这里锁定数据层语义：勾选补上、未勾选移除、空集落入未分类。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/widgets/dialogs.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';

void main() {
  // 演示图写盘依赖真实文件系统，先初始化测试绑定。
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Directory> tempDirectory(String prefix) async {
    final directory = await Directory.systemTemp.createTemp(prefix);
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    return directory;
  }

  test('setItemAlbums 按勾选集替换归属，空集落入未分类', () async {
    final directory = await tempDirectory('album_membership_');
    final repo = GalleryRepository(baseDirectory: directory);
    await repo.load();
    await repo.seedDemoContent();

    final items = repo.items.where((item) => !item.isBundle).take(3).toList();
    final albumA = await repo.createAlbum('A');
    final albumB = await repo.createAlbum('B');
    final albumC = await repo.createAlbum('C');

    // 第一项同时进 A、B；第二项只进 A。
    await repo.setItemAlbums([items[0].id], {albumA.id, albumB.id});
    await repo.setItemAlbums([items[1].id], {albumA.id});
    expect(repo.isInAlbum(albumA.id, items[0].id), isTrue);
    expect(repo.isInAlbum(albumB.id, items[0].id), isTrue);

    // 交集预勾选：只有 A 同时包含两项。
    expect(repo.commonAlbumIds([items[0].id, items[1].id]), {albumA.id});
    // 并集预勾选：A、B 都至少包含其中一项。
    expect(repo.unionAlbumIds([items[0].id, items[1].id]), {
      albumA.id,
      albumB.id,
    });

    // 替换：第一项最终只属于 C，原来的 A、B 都被摘掉。
    await repo.setItemAlbums([items[0].id], {albumC.id});
    expect(repo.isInAlbum(albumA.id, items[0].id), isFalse);
    expect(repo.isInAlbum(albumB.id, items[0].id), isFalse);
    expect(repo.isInAlbum(albumC.id, items[0].id), isTrue);

    // 空集：移出所有相册，自动出现在「未分类」。
    await repo.setItemAlbums([items[0].id], const <String>{});
    expect(repo.isInAlbum(albumC.id, items[0].id), isFalse);
    expect(repo.unfiledItems.any((item) => item.id == items[0].id), isTrue);

    // 持久化：重开后仍是最终归属，不会把中间状态带回来。
    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(restored.isInAlbum(albumC.id, items[0].id), isFalse);
    expect(restored.unfiledItems.any((item) => item.id == items[0].id), isTrue);
  });

  test('addToAlbums 只追加，不移除原有归属', () async {
    final directory = await tempDirectory('album_add_only_');
    final repo = GalleryRepository(baseDirectory: directory);
    await repo.load();
    await repo.seedDemoContent();

    final item = repo.items.firstWhere((item) => !item.isBundle);
    final albumA = await repo.createAlbum('A');
    final albumB = await repo.createAlbum('B');
    await repo.setItemAlbums([item.id], {albumA.id});

    final changed = await repo.addToAlbums([item.id], {albumB.id});
    expect(changed, 1);
    expect(repo.isInAlbum(albumA.id, item.id), isTrue);
    expect(repo.isInAlbum(albumB.id, item.id), isTrue);

    // 重复追加不增加关联，也不报错
    expect(await repo.addToAlbums([item.id], {albumB.id}), 0);
    expect(repo.albumById(albumB.id)!.itemIds.where((id) => id == item.id), [
      item.id,
    ]);
  });

  test('setItemAlbums 会把项目束展开到内部图片', () async {
    final directory = await tempDirectory('album_membership_bundle_');
    final repo = GalleryRepository(baseDirectory: directory);
    await repo.load();
    await repo.seedDemoContent();

    final images = repo.items.where((item) => !item.isBundle).take(2).toList();
    final album = await repo.createAlbum('合集');
    expect(await repo.createBundle([images[0].id, images[1].id]), isNull);
    final bundle = repo.items.firstWhere((item) => item.isBundle);

    // 加入相册时束和内部图片一起进：与旧 addToAlbum 的展开口径一致。
    await repo.setItemAlbums([bundle.id], {album.id});
    expect(repo.isInAlbum(album.id, bundle.id), isTrue);
    for (final childId in bundle.bundleItemIds) {
      expect(repo.isInAlbum(album.id, childId), isTrue);
    }

    // 替换为空集时一起移出，不会留下「束不在、图还在」的状态。
    await repo.setItemAlbums([bundle.id], const <String>{});
    expect(repo.isInAlbum(album.id, bundle.id), isFalse);
    for (final childId in bundle.bundleItemIds) {
      expect(repo.isInAlbum(album.id, childId), isFalse);
    }
  });

  // 多选面板的交互契约：预勾选可保留，点相册切换勾选，确定返回勾选集；
  // 一个都不勾直接确定时返回空集（调用方据此移入未分类），不是取消。
  testWidgets('多选面板返回勾选集，不勾选返回空集', (tester) async {
    late Directory directory;
    late GalleryRepository repository;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('album_picker_');
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.seedDemoContent();
      // 种子只生成图片、不建相册；多选面板需要两个有内容的相册。
      final images = repository.items.take(4).toList();
      final albumA = await repository.createAlbum('甲');
      final albumB = await repository.createAlbum('乙');
      await repository.setItemAlbums(
        <String>[images[0].id, images[1].id],
        {albumA.id},
      );
      await repository.setItemAlbums(
        <String>[images[2].id, images[3].id],
        {albumB.id},
      );
    });
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    AlbumMultiPick? pick;
    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    pick = await showAlbumMultiPickerSheet(
                      context,
                      title: '测试相册',
                      // 预勾选第一个相册
                      initialSelectedIds: {repository.albums.first.id},
                    );
                  },
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final first = repository.albums[0];
    final second = repository.albums[1];

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    // 预勾选不丢：再点第二个相册 → 勾选集为前两个
    await tester.tap(find.text(second.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(pick?.cancelled, isFalse);
    expect(pick?.albumIds, {first.id, second.id});

    // 再打开一次，不做任何勾选直接确定：空集表示「进未分类」。
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(pick?.cancelled, isTrue);

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    // 取消预勾选第一个，再取消该弹层以外没有别的选择 → 空集
    await tester.tap(find.text(first.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(pick?.cancelled, isFalse);
    expect(pick?.albumIds, isEmpty);
  });

  // 缩略图 + 交集/并集切换：切换只改预勾选，确认后仍按勾选集返回。
  testWidgets('相册选择器显示缩略图；并集方式只追加并隐藏交集相册', (tester) async {
    late Directory directory;
    late GalleryRepository repository;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('album_picker_union_');
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.seedDemoContent();
      // 种子只生成图片、不建相册；这里建两个有内容的相册供选择器展示。
      final images = repository.items.take(4).toList();
      final albumA = await repository.createAlbum('甲');
      final albumB = await repository.createAlbum('乙');
      await repository.setItemAlbums(
        <String>[images[0].id, images[1].id],
        {albumA.id},
      );
      await repository.setItemAlbums(
        <String>[images[2].id, images[3].id],
        {albumB.id},
      );
    });
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    final first = repository.albums[0];
    final second = repository.albums[1];

    AlbumMultiPick? pick;
    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    pick = await showAlbumMultiPickerSheet(
                      context,
                      title: '测试相册',
                      // 交集只有第一个；并集再加上第二个
                      initialSelectedIds: {first.id},
                      unionSelectedIds: {first.id, second.id},
                    );
                  },
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    // 有内容的相册行显示封面缩略图（上面建的两个相册都加了图片）
    expect(find.byType(MediaThumbnail), findsWidgets);
    // 数量文字已被切换按钮取代
    expect(find.textContaining('已选'), findsNothing);
    // 交集相册是普通勾选；并集独有的第二个相册只有蓝色对钩提示
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    // 默认交集：原样确定 → 只返回第一个相册，写入方式是替换
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(pick?.addOnly, isFalse);
    expect(pick?.albumIds, {first.id});

    // 切到并集：交集相册整行隐藏，蓝色提示不会自动变成勾选
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('并集'));
    await tester.pumpAndSettle();
    expect(find.text(first.name), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '确定'))
          .onPressed,
      isNull,
    );
    // 点一下蓝色提示的相册才真正勾选；确定返回“只增不减”的并集方式
    await tester.tap(find.text(second.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(pick?.addOnly, isTrue);
    expect(pick?.albumIds, {second.id});
  });
}
