import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/widgets/media_grid.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';

/// 造一条只用于交互测试的媒体记录；文件不存在也没关系，缩略图会落到占位图。
MediaItem _item(String id) {
  return MediaItem(
    id: id,
    fileName: '$id.jpg',
    relativePath: 'media/$id.jpg',
    kind: MediaKind.image,
    sizeBytes: 1,
    createdAt: DateTime(2024, 1, 1),
    addedAt: DateTime(2024, 1, 1),
    width: 400,
    height: 400,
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

/// 单格、两列、编辑态：格子尺寸足够大，右上角热区与中心点不会重叠。
Future<Rect> _pumpSelectionGrid(
  WidgetTester tester,
  GalleryRepository repository, {
  required ValueChanged<MediaItem> onTap,
  required ValueChanged<MediaItem> onSelectionToggle,
  required ValueChanged<MediaItem> onLongPress,
}) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<GalleryRepository>.value(
      value: repository,
      child: MaterialApp(
        home: Scaffold(
          body: MediaGridView(
            items: <MediaItem>[_item('a')],
            columns: 2,
            groupByDay: false,
            selectionMode: true,
            onTap: onTap,
            onSelectionToggle: onSelectionToggle,
            onLongPress: onLongPress,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return tester.getRect(
    find.byWidgetPredicate(
      (widget) => widget is MediaThumbnail && widget.item.id == 'a',
    ),
  );
}

void main() {
  testWidgets('编辑态只有右上角按钮热区切换选中，其余区域打开查看', (tester) async {
    final repository = await _repository(tester, 'media_grid_tap_');
    var taps = 0;
    var toggles = 0;

    final rect = await _pumpSelectionGrid(
      tester,
      repository,
      onTap: (_) => taps++,
      onSelectionToggle: (_) => toggles++,
      onLongPress: (_) {},
    );

    // 格子中心：打开查看器，不改变勾选。
    await tester.tapAt(rect.center);
    await tester.pump();
    expect(taps, 1);
    expect(toggles, 0);

    // 右上角勾选圈周围：切换选中，不打开查看器。
    await tester.tapAt(Offset(rect.right - 10, rect.top + 10));
    await tester.pump();
    expect(taps, 1);
    expect(toggles, 1);

    // 热区之外的右下角仍然是打开查看。
    await tester.tapAt(Offset(rect.right - 10, rect.bottom - 10));
    await tester.pump();
    expect(taps, 2);
    expect(toggles, 1);
  });

  testWidgets('双指操作期间长按不会进入编辑态，单指长按仍然有效', (tester) async {
    final repository = await _repository(tester, 'media_grid_longpress_');
    var longPresses = 0;

    final rect = await _pumpSelectionGrid(
      tester,
      repository,
      onTap: (_) {},
      onSelectionToggle: (_) {},
      onLongPress: (_) => longPresses++,
    );

    // 第一根手指按住，第二根手指随后落下：长按计时器到点也不能回调。
    final first = await tester.startGesture(rect.center);
    await tester.pump(const Duration(milliseconds: 100));
    final second = await tester.startGesture(
      rect.center + const Offset(30, 30),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await first.up();
    await second.up();
    await tester.pumpAndSettle();
    expect(longPresses, 0);

    // 单指长按不受影响。
    final single = await tester.startGesture(rect.center);
    await tester.pump(const Duration(milliseconds: 600));
    await single.up();
    await tester.pumpAndSettle();
    expect(longPresses, 1);
  });

  testWidgets('排序模式在 2/3 列输入下按 4 列布局且不白屏', (tester) async {
    final repository = await _repository(tester, 'media_grid_reorder_');
    final items = <MediaItem>[for (var i = 0; i < 5; i++) _item('r$i')];

    Future<void> pump(int columns) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<GalleryRepository>.value(
          value: repository,
          child: MaterialApp(
            home: Scaffold(
              body: MediaGridView(
                items: items,
                columns: columns,
                // 真实页面在 2 / 3 列会开瀑布流；排序态仍应回退正方形。
                masonry: columns < 4,
                groupByDay: true,
                reorderMode: true,
                onTap: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Finder thumbOf(String id) => find.byWidgetPredicate(
      (widget) => widget is MediaThumbnail && widget.item.id == id,
    );

    for (final columns in <int>[2, 3]) {
      await pump(columns);
      // 表头里的 Expanded 以前在无界宽度下会抛异常，导致整页白屏。
      expect(tester.takeException(), isNull);

      // 虽然传入 2 / 3 列，移动层仍按 4 列摆放：前四张同一行。
      final firstRow = <Rect>[
        for (var i = 0; i < 4; i++) tester.getRect(thumbOf('r$i')),
      ];
      for (final rect in firstRow.skip(1)) {
        expect(rect.top, closeTo(firstRow.first.top, 0.01));
      }
      // 第五张换到下一行。
      final fifth = tester.getRect(thumbOf('r4'));
      expect(fifth.top, greaterThan(firstRow.first.top));
    }
  });
}
