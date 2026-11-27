// 项目束查看与编辑联动的回归测试。
//
// 覆盖四件事：
// 1. 信息栏隐藏后点项目束里的图片，只切换一次显隐（曾经 pointerDown 强显 +
//    onTap 切换互相抵消，顶栏/详细信息永远出不来）；
// 2. 点击底部缩略图索引时，短图（宽幅横图）也能保持被选中的序号；
// 3. 项目束里的图片编辑后「另存为新图片」会留在束里，并同步相册/收藏；
// 4. 可以把当前图片移出项目束；移出最后一张时束会消失。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/pages/viewer_page.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/services/native_gallery.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';
import 'package:untitledflutterprogram/widgets/viewer/bundle_stage.dart';
import 'package:untitledflutterprogram/widgets/viewer/viewer_chrome.dart';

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

  /// 按演示图的像素尺寸挑两张图打包，顺序即传入顺序。
  Future<MediaItem> bundleOf(
    GalleryRepository repository,
    List<(int, int)> sizes,
  ) async {
    final ids = <String>[];
    for (final (width, height) in sizes) {
      final item = repository.items.firstWhere(
        (item) =>
            !item.isBundle &&
            !item.isVideo &&
            item.width == width &&
            item.height == height &&
            !ids.contains(item.id),
      );
      ids.add(item.id);
    }
    expect(await repository.createBundle(ids), isNull);
    return repository.items.firstWhere((item) => item.isBundle);
  }

  testWidgets('项目束：信息栏隐藏后点图片能一次呼出顶栏', (tester) async {
    final repository = await tester.runAsync(
      () => newRepository('bundle_tap_'),
    );
    final bundle = await tester.runAsync(
      () => bundleOf(repository!, [(900, 1200), (1200, 900)]),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository!),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: MaterialApp(
          home: MediaViewerPage(ids: [bundle!.id], initialIndex: 0),
        ),
      ),
    );
    await tester.pump();

    // 等 3 秒自动隐藏计时走完，再让 220ms 的淡出动画结束。
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 300));

    AnimatedOpacity topBarOpacity() => tester.widget<AnimatedOpacity>(
      find
          .ancestor(
            of: find.byType(ViewerTopBar),
            matching: find.byType(AnimatedOpacity),
          )
          .first,
    );
    expect(topBarOpacity().opacity, 0);

    // 点项目束里的图片：旧实现 pointerDown 先强制显示、onTap 又切成隐藏，
    // 最终 opacity 仍是 0；修复后应该稳定显示。
    await tester.tapAt(const Offset(200, 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(topBarOpacity().opacity, 1);

    // 让新一轮自动隐藏计时跑完，避免测试结束时留下 pending timer。
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('项目束：点底部缩略图时短图也能保持选中序号', (tester) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final repository = await tester.runAsync(
      () => newRepository('bundle_index_'),
    );
    // 第一张是宽幅短图（1500×900，渲染高度仅 240），第二张是长图。
    // 视口 1200 高时，短图顶部对齐后中心会落在第二张上，必须由点击结果
    // 明确覆盖中心反推，否则索引会跳到第 2 张。
    final bundle = await tester.runAsync(
      () => bundleOf(repository!, [(1500, 900), (900, 1500)]),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository!,
        child: MaterialApp(
          home: Scaffold(
            body: BundleStage(
              bundle: bundle!,
              chromeVisible: true,
              lightChrome: false,
              onToggleChrome: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('第 1 张'), findsOneWidget);

    // 先点第二张，确认确实跳到第 2 张。
    await tester.tap(find.byType(MediaThumbnail).at(1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('第 2 张'), findsOneWidget);

    // 再点回第一张：短图即使不在视口中心，也必须保持为当前选中。
    await tester.tap(find.byType(MediaThumbnail).at(0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('第 1 张'), findsOneWidget);
  });

  test('项目束内另存编辑图片：留在束里并同步收藏/相册', () async {
    final repository = await newRepository('bundle_edit_copy_');
    final album = await repository.createAlbum('束相册');
    final bundle = await bundleOf(repository, [(900, 1200), (1200, 900)]);
    await repository.addToAlbum(album.id, [bundle.id]);
    await repository.toggleFavorite([bundle.id]);

    final child = repository.bundleChildren(bundle).first;
    expect(child.favorite, isTrue);
    expect(repository.isInAlbum(album.id, child.id), isTrue);

    final outcome = await repository.saveEditedImage(
      source: child,
      bytes: Uint8List.fromList(List<int>.filled(32, 7)),
      extension: 'jpg',
      width: 10,
      height: 8,
      overwrite: false,
    );
    expect(outcome.error, isNull);
    final copy = outcome.item!;

    // 新图片排在原图后面、留在同一个项目束里。
    final updated = repository.itemById(bundle.id)!;
    expect(copy.bundleId, bundle.id);
    expect(
      updated.bundleItemIds.indexOf(copy.id),
      updated.bundleItemIds.indexOf(child.id) + 1,
    );
    expect(repository.bundleChildren(updated).length, 3);
    // 收藏与相册归属跟随项目束。
    expect(copy.favorite, isTrue);
    expect(repository.isInAlbum(album.id, copy.id), isTrue);
    // 束大小按新的子图集合重算。
    final total = repository
        .bundleChildren(updated)
        .fold<int>(0, (sum, item) => sum + item.sizeBytes);
    expect(updated.sizeBytes, total);
    expect(updated.fileName, '项目束 · 3 张');

    // 落盘后重开：新图片仍在束里，没有被清理成孤儿。
    final reopened = GalleryRepository(
      baseDirectory: repository.baseDirectory!,
    );
    await reopened.load();
    expect(reopened.itemById(copy.id)?.bundleId, bundle.id);
    expect(reopened.itemById(bundle.id)?.bundleItemIds, contains(copy.id));
  });

  test('再次打包吸收项目束后，子图改指新束，编辑另存仍留在束里', () async {
    final repository = await newRepository('bundle_absorb_edit_');
    final first = await bundleOf(repository, [(900, 1200), (1200, 900)]);
    final firstChildIds = List<String>.of(first.bundleItemIds);
    final extra = repository.items.firstWhere(
      (item) =>
          !item.isBundle && !item.isVideo && !firstChildIds.contains(item.id),
    );

    // 选中旧束 + 一张新图再次打包：旧束被摊平，图片并入新束。
    expect(await repository.createBundle([first.id, extra.id]), isNull);
    final bundles = repository.items.where((item) => item.isBundle).toList();
    expect(bundles, hasLength(1));
    final merged = bundles.single;
    expect(merged.bundleItemIds, containsAll(firstChildIds));
    expect(merged.bundleItemIds, contains(extra.id));

    // 被吸收的子图必须改指向新束，而不是已经删掉的旧束。
    for (final childId in merged.bundleItemIds) {
      expect(repository.itemById(childId)?.bundleId, merged.id);
    }

    final child = repository.itemById(firstChildIds.first)!;
    final outcome = await repository.saveEditedImage(
      source: child,
      bytes: Uint8List.fromList(List<int>.filled(32, 9)),
      extension: 'jpg',
      width: 20,
      height: 16,
      overwrite: false,
    );
    expect(outcome.error, isNull);
    final copy = outcome.item!;
    expect(copy.bundleId, merged.id);
    final updated = repository.itemById(merged.id)!;
    expect(
      updated.bundleItemIds.indexOf(copy.id),
      updated.bundleItemIds.indexOf(child.id) + 1,
    );
    // 时间线（items）不会把束内图片再列一遍。
    expect(repository.items.any((item) => item.id == copy.id), isFalse);
  });

  test('旧索引里子图丢失 bundleId 时，加载后按束内引用修复', () async {
    final repository = await newRepository('bundle_legacy_link_');
    final bundle = await bundleOf(repository, [(900, 1200), (1200, 900)]);
    final childId = bundle.bundleItemIds.first;
    final indexFile = File('${repository.baseDirectory!.path}/index.json');
    final index =
        jsonDecode(await indexFile.readAsString()) as Map<String, dynamic>;
    final items = (index['items'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final childJson = items.firstWhere((item) => item['id'] == childId);
    // 模拟旧版本留下的索引：束里列着它，但子项自己的反向链接丢了。
    childJson.remove('bundleId');
    await indexFile.writeAsString(jsonEncode(index));

    final reopened = GalleryRepository(
      baseDirectory: repository.baseDirectory!,
    );
    await reopened.load();
    expect(reopened.itemById(childId)?.bundleId, bundle.id);
    expect(reopened.parentBundleOf(childId)?.id, bundle.id);

    // 修复后的数据再走一次「编辑另存」，新图也应留在束里。
    final outcome = await reopened.saveEditedImage(
      source: reopened.itemById(childId)!,
      bytes: Uint8List.fromList(List<int>.filled(32, 5)),
      extension: 'jpg',
      width: 18,
      height: 12,
      overwrite: false,
    );
    expect(outcome.error, isNull);
    expect(outcome.item?.bundleId, bundle.id);
    expect(
      reopened.itemById(bundle.id)?.bundleItemIds,
      contains(outcome.item!.id),
    );
  });

  test('移出项目束：图片回到时间线，移出最后一张时束消失', () async {
    final repository = await newRepository('bundle_remove_');
    final bundle = await bundleOf(repository, [(900, 1200), (1200, 900)]);
    final children = repository.bundleChildren(bundle);
    final first = children.first;
    final second = children.last;
    final album = await repository.createAlbum('束相册');
    await repository.addToAlbum(album.id, [bundle.id]);
    await repository.toggleFavorite([bundle.id]);

    // 不在束里的 id 会被拒绝。
    expect(await repository.removeFromBundle(bundle.id, 'missing'), isNotNull);

    expect(await repository.removeFromBundle(bundle.id, first.id), isNull);
    expect(repository.items.any((item) => item.id == first.id), isTrue);
    expect(repository.itemById(first.id)?.bundleId, isNull);
    // 束的收藏状态下放给移出的图片；相册归属保持原样。
    expect(repository.itemById(first.id)?.favorite, isTrue);
    expect(repository.isInAlbum(album.id, first.id), isTrue);

    final remainingBundle = repository.itemById(bundle.id)!;
    expect(remainingBundle.bundleItemIds, [second.id]);
    expect(remainingBundle.fileName, '项目束 · 1 张');
    expect(remainingBundle.sizeBytes, second.sizeBytes);
    expect(repository.itemById(second.id)?.bundleId, bundle.id);

    // 移出最后一张：束本身消失，相册里的引用也被清掉。
    expect(await repository.removeFromBundle(bundle.id, second.id), isNull);
    expect(repository.itemById(bundle.id), isNull);
    expect(repository.itemById(second.id)?.bundleId, isNull);
    expect(repository.items.any((item) => item.id == second.id), isTrue);
    expect(
      repository.albums.every((album) => !album.itemIds.contains(bundle.id)),
      isTrue,
    );

    // 落盘后重开：两张图都是普通顶层图片，不残留项目束。
    final reopened = GalleryRepository(
      baseDirectory: repository.baseDirectory!,
    );
    await reopened.load();
    expect(reopened.itemById(bundle.id), isNull);
    expect(reopened.itemById(first.id)?.bundleId, isNull);
    expect(reopened.itemById(second.id)?.bundleId, isNull);
  });
}
