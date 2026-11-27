// 收藏页进入编辑态的回归测试。
//
// 历史上从「编辑 → 批量选择」进入编辑态时会自动选中第一项，用户很容易
// 把「自动勾选」误当成自己的操作，随后批量取消收藏 / 删除就误删了这一项。
// 这里直接检查网格拿到的 selectedIds 为空。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/collection_ref.dart';
import 'package:untitledflutterprogram/pages/album_detail_page.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/services/native_gallery.dart';
import 'package:untitledflutterprogram/widgets/media_grid.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('编辑菜单进入批量选择时不预选第一项', (tester) async {
    late Directory directory;
    late GalleryRepository repository;
    // 文件读写必须在 runAsync 的真实事件循环里执行，否则 testWidgets 的
    // FakeAsync 区里 Future 永远不会完成，测试会直接挂住。
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('favorites_select_');
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.seedDemoContent();
      await repository.toggleFavorite(
        repository.items.take(2).map((item) => item.id).toSet(),
      );
    });
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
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

    // 收藏已经并入相册详情页，但仍没有「添加内容」入口。
    expect(find.text('收藏'), findsOneWidget);
    expect(find.byIcon(Icons.add_photo_alternate_outlined), findsNothing);
    // 收藏也改用相册详情的 detailColumns。
    final initialGrid = tester.widget<MediaGridView>(
      find.byType(MediaGridView),
    );
    expect(initialGrid.columns, repository.detailColumns);

    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('批量选择'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final grid = tester.widget<MediaGridView>(find.byType(MediaGridView));
    expect(grid.selectionMode, isTrue);
    // 关键断言：进入编辑态后没有任何项被自动勾选
    expect(grid.selectedIds, isEmpty);
  });
}
