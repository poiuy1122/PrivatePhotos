// 批量操作的数据层回归测试（v160 优化后补）。
//
// deleteItems / toggleFavorite / unfiledCount 这次从「逐项线性查找」改成
// 「先建一次 id 表」，语义必须与旧实现一致：
// - 删除时把每项删除前所在的相册记进回收站，恢复后放回原相册；
// - 删除项目束里的图片时，束内列表同步收缩，束空了就一起消失；
// - 批量收藏项目束会同步内部图片；
// - unfiledCount 与 unfiledItems 同一口径。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Directory> newDirectory(String prefix) async {
    final directory = await Directory.systemTemp.createTemp(prefix);
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    return directory;
  }

  Future<GalleryRepository> newRepository(String prefix) async {
    final directory = await newDirectory(prefix);
    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    await repository.seedDemoContent();
    return repository;
  }

  List<MediaItem> imagesOf(GalleryRepository repo, int count) =>
      repo.items.where((item) => !item.isBundle).take(count).toList();

  MediaItem bundleOf(GalleryRepository repo) =>
      repo.items.firstWhere((item) => item.isBundle);

  test('批量删除把相册归属记进回收站，恢复后放回原相册', () async {
    final repo = await newRepository('bulk_delete_');
    final images = imagesOf(repo, 2);
    final albumA = await repo.createAlbum('A');
    final albumB = await repo.createAlbum('B');
    await repo.setItemAlbums([images[0].id], {albumA.id, albumB.id});
    await repo.setItemAlbums([images[1].id], {albumA.id});

    expect(await repo.deleteItems([images[0].id, images[1].id]), 0);

    // 主索引与相册引用都清掉了。
    expect(repo.itemById(images[0].id), isNull);
    expect(repo.itemById(images[1].id), isNull);
    expect(repo.isInAlbum(albumA.id, images[0].id), isFalse);
    expect(repo.isInAlbum(albumA.id, images[1].id), isFalse);
    expect(repo.isInAlbum(albumB.id, images[0].id), isFalse);
    expect(repo.albumById(albumA.id)!.itemIds, isEmpty);

    // 回收站仍记得删除前所在的相册（_albums 顺序不保证，按集合比较）。
    final trash = repo.trashItems;
    TrashEntry entryOf(String id) =>
        trash.firstWhere((entry) => entry.item.id == id);
    expect(entryOf(images[0].id).albumIds.toSet(), {albumA.id, albumB.id});
    expect(entryOf(images[1].id).albumIds.toSet(), {albumA.id});

    // 恢复后回到原来的两个相册。
    expect(await repo.restoreTrash([images[0].id]), 1);
    expect(repo.isInAlbum(albumA.id, images[0].id), isTrue);
    expect(repo.isInAlbum(albumB.id, images[0].id), isTrue);
  });

  test('删除束内图片时束同步收缩，删空后束消失', () async {
    final repo = await newRepository('bulk_delete_bundle_');
    final images = imagesOf(repo, 3);
    expect(
      await repo.createBundle(images.map((item) => item.id).toList()),
      isNull,
    );
    final bundle = bundleOf(repo);
    final children = List<String>.of(bundle.bundleItemIds);
    expect(children.length, 3);

    await repo.deleteItems([children[0]]);
    final remaining = repo.itemById(bundle.id);
    expect(remaining, isNotNull);
    expect(remaining!.bundleItemIds, isNot(contains(children[0])));
    expect(remaining.bundleItemIds.length, 2);

    await repo.deleteItems([children[1], children[2]]);
    expect(repo.itemById(bundle.id), isNull);
    expect(repo.items.where((item) => item.isBundle), isEmpty);
  });

  test('批量收藏项目束会同步内部图片，再点一次一起取消', () async {
    final repo = await newRepository('bulk_favorite_bundle_');
    final images = imagesOf(repo, 2);
    expect(
      await repo.createBundle(images.map((item) => item.id).toList()),
      isNull,
    );
    final bundle = bundleOf(repo);

    await repo.toggleFavorite([bundle.id]);
    expect(repo.itemById(bundle.id)!.favorite, isTrue);
    for (final childId in bundle.bundleItemIds) {
      expect(repo.itemById(childId)!.favorite, isTrue);
    }

    await repo.toggleFavorite([bundle.id]);
    expect(repo.itemById(bundle.id)!.favorite, isFalse);
    for (final childId in bundle.bundleItemIds) {
      expect(repo.itemById(childId)!.favorite, isFalse);
    }
  });

  test('打包时子图全在同一个相册，项目束随后也进该相册', () async {
    final repo = await newRepository('bulk_create_bundle_');
    final images = imagesOf(repo, 4);
    final album = await repo.createAlbum('共同');
    await repo.addToAlbum(album.id, images.map((item) => item.id));
    // 只打包前三张：它们共同属于该相册，第四张留在相册里不受影响。
    expect(
      await repo.createBundle(images.take(3).map((item) => item.id).toList()),
      isNull,
    );
    final bundle = bundleOf(repo);
    expect(bundle.bundleItemIds, [for (final item in images.take(3)) item.id]);
    expect(repo.isInAlbum(album.id, bundle.id), isTrue);
    for (final image in images.take(3)) {
      // 子图已换成束，不再单独占相册条目。
      expect(repo.isInAlbum(album.id, image.id), isFalse);
    }
    expect(repo.isInAlbum(album.id, images[3].id), isTrue);
  });

  test('albumBytes 与逐个 bytesOfAlbum 的结果一致', () async {
    final repo = await newRepository('bulk_album_bytes_');
    final images = imagesOf(repo, 4);
    final albumA = await repo.createAlbum('甲');
    final albumB = await repo.createAlbum('乙');
    await repo.addToAlbum(albumA.id, [images[0].id, images[1].id]);
    await repo.addToAlbum(albumB.id, [images[2].id]);
    // 同一张图可以同时在两个相册里，两个数字都要包含它的体积。
    await repo.addToAlbum(albumB.id, [images[0].id]);
    // 空相册也要在结果里，值为 0。
    final empty = await repo.createAlbum('空');

    final all = repo.albumBytes();
    for (final album in repo.albums) {
      expect(all[album.id], repo.bytesOfAlbum(album.id), reason: album.name);
    }
    expect(all[empty.id], 0);
  });

  test('unfiledCount 与 unfiledItems 同口径，随相册归属变化', () async {
    final repo = await newRepository('bulk_unfiled_count_');
    final before = repo.unfiledItems.length;
    expect(repo.unfiledCount, before);

    final images = imagesOf(repo, 2);
    final album = await repo.createAlbum('计数');
    expect(await repo.addToAlbum(album.id, images.map((e) => e.id)), 2);
    expect(repo.unfiledCount, repo.unfiledItems.length);
    expect(repo.unfiledCount, before - 2);

    await repo.removeFromAlbum(album.id, images.map((e) => e.id));
    expect(repo.unfiledCount, before);
  });
}
