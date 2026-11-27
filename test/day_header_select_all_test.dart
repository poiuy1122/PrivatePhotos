import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/models/system_asset.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/widgets/media_grid.dart';
import 'package:untitledflutterprogram/widgets/system/system_asset_tile.dart';
import 'package:untitledflutterprogram/widgets/system/system_day_header.dart';

/// 造一条只用于交互测试的媒体记录；文件不存在也没关系，缩略图会落到占位图。
MediaItem _item(String id, DateTime createdAt) {
  return MediaItem(
    id: id,
    fileName: '$id.jpg',
    relativePath: 'media/$id.jpg',
    kind: MediaKind.image,
    sizeBytes: 1,
    createdAt: createdAt,
    addedAt: createdAt,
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

/// 造一条只用于渲染测试的系统资产；缩略图会落到占位图。
SystemAsset _asset(String id) {
  final date = DateTime(2024, 1, 2);
  return SystemAsset(
    id: 1,
    kind: MediaKind.image,
    uri: 'content://media/external/images/media/$id',
    name: '$id.jpg',
    mimeType: 'image/jpeg',
    sizeBytes: 1,
    dateAdded: date,
    dateTaken: date,
    durationMs: 0,
    width: 400,
    height: 400,
    bucketId: 1,
    bucketName: 'Camera',
  );
}

void main() {
  testWidgets('编辑态每个日期表头最右端都有全选，且只回调这一组', (tester) async {
    final repository = await _repository(tester, 'day_header_all_');
    final received = <List<String>>[];
    final items = <MediaItem>[
      _item('a', DateTime(2024, 1, 2)),
      _item('b', DateTime(2024, 1, 2)),
      _item('c', DateTime(2024, 1, 1)),
    ];

    Future<void> pump({Set<String> selected = const <String>{}}) {
      return tester.pumpWidget(
        ChangeNotifierProvider<GalleryRepository>.value(
          value: repository,
          child: MaterialApp(
            home: Scaffold(
              body: MediaGridView(
                items: items,
                columns: 2,
                selectionMode: true,
                selectedIds: selected,
                onTap: (_) {},
                onSelectGroup: (group) =>
                    received.add(<String>[for (final it in group) it.id]),
              ),
            ),
          ),
        ),
      );
    }

    await pump();
    await tester.pump();

    // 两个日期各一个「全选」；点最新一天那一组，只回调该组的两项。
    expect(find.text('全选'), findsNWidgets(2));
    await tester.tap(find.text('全选').first);
    await tester.pump();
    expect(received, hasLength(1));
    expect(received.single, <String>['a', 'b']);

    // 该组全选后按钮变成「取消全选」，另一组仍是「全选」。
    await pump(selected: <String>{'a', 'b'});
    await tester.pump();
    expect(find.text('取消全选'), findsOneWidget);
    expect(find.text('全选'), findsOneWidget);
  });

  testWidgets('浏览态日期表头没有全选按钮', (tester) async {
    final repository = await _repository(tester, 'day_header_browse_');
    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: MaterialApp(
          home: Scaffold(
            body: MediaGridView(
              items: <MediaItem>[_item('a', DateTime(2024, 1, 2))],
              columns: 2,
              selectionMode: false,
              onTap: (_) {},
              onSelectGroup: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('全选'), findsNothing);
  });

  testWidgets('系统相册日期表头同样可以整组全选', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SystemDayHeader(
            date: DateTime(2024, 1, 2),
            count: 3,
            onSelectAll: () => taps++,
          ),
        ),
      ),
    );

    expect(find.text('全选'), findsOneWidget);
    await tester.tap(find.text('全选'));
    expect(taps, 1);
  });

  testWidgets('系统相册选中项缩到 0.92，且不再叠蓝色描边层', (tester) async {
    final repository = await _repository(tester, 'system_tile_selected_');
    Future<void> pump({required bool selected}) {
      return tester.pumpWidget(
        ChangeNotifierProvider<GalleryRepository>.value(
          value: repository,
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 100,
                  height: 100,
                  child: SystemAssetTile(
                    asset: _asset('a'),
                    selected: selected,
                    onTap: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    await pump(selected: true);
    await tester.pump();
    // 选中：缩略图缩到 0.92，与时间线等页面一致
    expect(
      tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
      0.92,
    );
    // 旧的蓝色描边 / 色块画在 IgnorePointer 覆盖层里，现在整层都不存在
    expect(
      find.descendant(
        of: find.byType(SystemAssetTile),
        matching: find.byType(IgnorePointer),
      ),
      findsNothing,
    );

    await pump(selected: false);
    await tester.pump();
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
  });
}
