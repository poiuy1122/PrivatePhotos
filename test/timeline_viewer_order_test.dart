// 回归：图片页筛选后打开查看器，翻页范围应沿用筛选后的可见顺序。
//
// 旧行为把全量 repo.items 传给查看器：筛选「收藏」后点开第一张，
// 顶栏仍显示按全库算出的页码，左右滑也会混入未收藏的项。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:privatephotos/pages/timeline_page.dart';
import 'package:privatephotos/pages/viewer_page.dart';
import 'package:privatephotos/services/gallery_repository.dart';
import 'package:privatephotos/services/native_gallery.dart';
import 'package:privatephotos/widgets/media_thumbnail.dart';

Future<GalleryRepository> _repository(WidgetTester tester) async {
  final directory = Directory.systemTemp.createTempSync('timeline_viewer_');
  addTearDown(() {
    try {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    } catch (_) {
      // Windows 上 index.json 可能短暂被占用，交给系统清理临时目录。
    }
  });
  final repository = GalleryRepository(baseDirectory: directory);
  await tester.runAsync(repository.load);
  return repository;
}

void main() {
  testWidgets('筛选收藏后打开查看器，页码与翻页范围只按收藏项计算', (tester) async {
    final repository = await _repository(tester);
    await tester.runAsync(repository.seedDemoContent);
    final favorites = repository.favoriteItems;
    // 演示内容里收藏只是全库的一部分，页码才能区分「筛选后」与「全库」。
    expect(favorites.length, greaterThan(1));
    expect(favorites.length, lessThan(repository.itemCount));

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

    // 点「收藏」胶囊，网格只保留收藏项。
    await tester.tap(find.text('收藏 ${favorites.length}'));
    await tester.pump();

    // 点第二格：查看器应停留在收藏列表的第 2 项，分母是收藏数而不是全库数。
    // 网格按视口懒加载，不要求所有收藏格都已构建，只要有第二格可点。
    final cells = find.byType(MediaThumbnail);
    expect(cells, findsAtLeastNWidgets(2));
    await tester.tap(cells.at(1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(MediaViewerPage), findsOneWidget);
    // 顶栏把页码、类型与体积拼在同一行文本里，用包含匹配。
    expect(find.textContaining('2 / ${favorites.length}'), findsOneWidget);
    expect(find.textContaining('2 / ${repository.itemCount}'), findsNothing);
  });
}
