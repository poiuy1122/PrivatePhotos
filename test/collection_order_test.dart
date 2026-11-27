// 收藏 / 未分类的集合内排序回归测试。
//
// 目标：两套顺序各自独立，拖收藏不会改未分类，也不会再写回全局 sortIndex
// 而连带改变时间线；重开仓库后顺序仍然保持。筛选后拖动只合并可见项，
// 隐藏项的槽位不能被打乱。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/models/collection_ref.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';

int _dayKey(DateTime time) => time.year * 10000 + time.month * 100 + time.day;

void main() {
  // seedDemoContent 会写真实文件，先初始化测试绑定。
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Directory> tempDirectory(String prefix) async {
    final directory = await Directory.systemTemp.createTemp(prefix);
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    return directory;
  }

  test('收藏与未分类的集合内顺序互不影响，也不改时间线', () async {
    final directory = await tempDirectory('collection_order_');
    final repo = GalleryRepository(baseDirectory: directory);
    await repo.load();
    await repo.seedDemoContent();

    // 全量收藏，保证收藏集合有多天、每天多张。种子不再建相册，这里先把
    // 所有图片放进一个相册，再把同一天的两张移出，让未分类也有可拖的同日项。
    final items = repo.items.where((item) => !item.isBundle).toList();
    await repo.toggleFavorite(items.map((item) => item.id));
    final home = await repo.createAlbum('种子');
    await repo.addToAlbums(items.map((item) => item.id).toList(), {home.id});
    final byDay = <int, List<String>>{};
    for (final item in items) {
      (byDay[_dayKey(item.createdAt)] ??= <String>[]).add(item.id);
    }
    final movedToUnfiled = byDay.values
        .firstWhere((ids) => ids.length >= 2)
        .take(2)
        .toList();
    await repo.setItemAlbums(movedToUnfiled, const <String>{});

    const favorites = CollectionRef.favorites();
    const unfiled = CollectionRef.unfiled();
    final favoritesBefore = repo
        .itemsOfCollection(favorites)
        .map((item) => item.id)
        .toList();
    final unfiledBefore = repo
        .itemsOfCollection(unfiled)
        .map((item) => item.id)
        .toList();
    expect(unfiledBefore.length, 2);

    final timelineBefore = repo.items.map((item) => item.id).toList();
    final sortIndexBefore = <String, int>{
      for (final item in repo.items) item.id: item.sortIndex,
    };

    // 收藏里把同一天的两项互换；其余项保持原位。
    final favoritesNext = List<String>.of(favoritesBefore);
    final first = favoritesNext.indexOf(unfiledBefore[0]);
    final second = favoritesNext.indexOf(unfiledBefore[1]);
    expect(first, isNonNegative);
    expect(second, isNonNegative);
    favoritesNext[first] = favoritesBefore[second];
    favoritesNext[second] = favoritesBefore[first];
    await repo.reorderCollection(favorites, favoritesNext);

    expect(
      repo.itemsOfCollection(favorites).map((item) => item.id).toList(),
      favoritesNext,
    );
    expect(
      repo.itemsOfCollection(unfiled).map((item) => item.id).toList(),
      unfiledBefore,
      reason: '收藏排序不应影响未分类',
    );
    expect(
      repo.items.map((item) => item.id).toList(),
      timelineBefore,
      reason: '集合内排序不应改动时间线顺序',
    );
    expect(
      {for (final item in repo.items) item.id: item.sortIndex},
      sortIndexBefore,
      reason: '集合内排序不应再写全局 sortIndex',
    );

    // 未分类里把两项互换，收藏顺序不受影响。
    final unfiledNext = <String>[unfiledBefore[1], unfiledBefore[0]];
    await repo.reorderCollection(unfiled, unfiledNext);
    expect(
      repo.itemsOfCollection(unfiled).map((item) => item.id).toList(),
      unfiledNext,
    );
    expect(
      repo.itemsOfCollection(favorites).map((item) => item.id).toList(),
      favoritesNext,
      reason: '未分类排序不应影响收藏',
    );

    // 重开仓库：两套顺序都从 index.json 读回。
    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(
      restored.itemsOfCollection(favorites).map((item) => item.id).toList(),
      favoritesNext,
    );
    expect(
      restored.itemsOfCollection(unfiled).map((item) => item.id).toList(),
      unfiledNext,
    );
  });

  test('筛选后拖动只合并可见项，隐藏项保持原槽位', () async {
    final directory = await tempDirectory('collection_order_filtered_');
    final repo = GalleryRepository(baseDirectory: directory);
    await repo.load();
    await repo.seedDemoContent();

    final items = repo.items.where((item) => !item.isBundle).toList();
    await repo.toggleFavorite(items.map((item) => item.id));
    const favorites = CollectionRef.favorites();
    final before = repo
        .itemsOfCollection(favorites)
        .map((item) => item.id)
        .toList();

    // 按天分组，取同一天至少两项作为可见项；有第三项时让它当隐藏项。
    final byDay = <int, List<String>>{};
    for (final id in before) {
      final item = repo.itemById(id)!;
      (byDay[_dayKey(item.createdAt)] ??= <String>[]).add(id);
    }
    final group = byDay.values.firstWhere((ids) => ids.length >= 2);
    final first = group[0];
    final hidden = group.length >= 3 ? group[1] : null;
    final second = group.length >= 3 ? group[2] : group[1];

    // 网格只回调可见的两项；隐藏项没有出现在 orderedIds 里。
    await repo.reorderCollection(favorites, <String>[second, first]);

    final expected = List<String>.of(before);
    final firstIndex = expected.indexOf(first);
    final secondIndex = expected.indexOf(second);
    if (hidden != null) {
      // 隐藏项仍停在原来的槽位。
      final hiddenIndex = expected.indexOf(hidden);
      expect(
        hiddenIndex,
        inInclusiveRange(firstIndex, secondIndex),
        reason: '测试前提：隐藏项应夹在两项可见项之间',
      );
    }
    expected[firstIndex] = second;
    expected[secondIndex] = first;
    expect(
      repo.itemsOfCollection(favorites).map((item) => item.id).toList(),
      expected,
    );
  });
}
