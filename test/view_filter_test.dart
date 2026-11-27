import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/widgets/filter_bar.dart';
import 'package:untitledflutterprogram/widgets/view_filter_menu.dart';

void main() {
  test('类型 / 相册胶囊栏开关默认显示并持久化', () async {
    final directory = await Directory.systemTemp.createTemp('capsule_bars_');
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    // 旧索引没有这些键：升级后保持原来的界面，两行都默认显示。
    expect(repository.showKindBar, isTrue);
    expect(repository.showAlbumBar, isTrue);

    await repository.setShowKindBar(false);
    await repository.setShowAlbumBar(false);
    expect(repository.showKindBar, isFalse);
    expect(repository.showAlbumBar, isFalse);

    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(restored.showKindBar, isFalse);
    expect(restored.showAlbumBar, isFalse);

    await restored.setShowKindBar(true);
    await restored.setShowAlbumBar(true);
    final again = GalleryRepository(baseDirectory: directory);
    await again.load();
    expect(again.showKindBar, isTrue);
    expect(again.showAlbumBar, isTrue);
  });

  testWidgets('两行胶囊可以独立隐藏，全部收起时整块让位', (tester) async {
    Widget build({required bool showKind, required bool showAlbums}) {
      return MaterialApp(
        home: Scaffold(
          body: MediaFilterBar(
            albumOptions: const <FilterOption>[FilterOption('album', '相册 A')],
            albumKey: 'album',
            onAlbumSelected: (_) {},
            kindKey: 'all',
            onKindSelected: (_) {},
            showKind: showKind,
            showAlbums: showAlbums,
          ),
        ),
      );
    }

    // 只隐藏类型行：相册行保留。
    await tester.pumpWidget(build(showKind: false, showAlbums: true));
    expect(find.text('相册 A'), findsOneWidget);
    expect(find.text('全部'), findsNothing);

    // 只隐藏相册行：类型行保留。
    await tester.pumpWidget(build(showKind: true, showAlbums: false));
    expect(find.text('相册 A'), findsNothing);
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('图片'), findsOneWidget);
    expect(find.text('视频'), findsOneWidget);

    // 两行都隐藏：整块不占高度，界面上没有胶囊文案。
    await tester.pumpWidget(build(showKind: false, showAlbums: false));
    expect(find.text('相册 A'), findsNothing);
    expect(find.text('全部'), findsNothing);

    // 恢复两行。
    await tester.pumpWidget(build(showKind: true, showAlbums: true));
    expect(find.text('相册 A'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
  });

  testWidgets('类型行五颗胶囊等宽，排序 / 视图可来回切换', (tester) async {
    var ascending = false;
    var flatView = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return MediaFilterBar(
                kindKey: 'all',
                onKindSelected: (_) {},
                ascending: ascending,
                onOrderSelected: (value) => setState(() => ascending = value),
                flatView: flatView,
                onFlatSelected: (value) => setState(() => flatView = value),
              );
            },
          ),
        ),
      ),
    );

    // 去掉行首「类型」后，五颗胶囊平分整行。
    expect(find.text('类型'), findsNothing);
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('图片'), findsOneWidget);
    expect(find.text('视频'), findsOneWidget);
    expect(find.text('倒序'), findsOneWidget);
    expect(find.text('时间'), findsOneWidget);

    final labels = <String>['全部', '图片', '视频', '倒序', '时间'];
    final pills = <Size>[
      for (final label in labels)
        tester.getSize(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(AnimatedContainer),
          ),
        ),
    ];
    for (final size in pills.skip(1)) {
      expect((size.width - pills.first.width).abs(), lessThan(0.5));
    }
    // 等分模式不能把胶囊撑高：高度应保持在单行胶囊的范围内。
    for (final size in pills) {
      expect(size.height, lessThan(48));
    }

    await tester.tap(find.text('倒序'));
    await tester.pumpAndSettle();
    expect(find.text('正序'), findsOneWidget);
    expect(find.text('倒序'), findsNothing);
    expect(ascending, isTrue);

    await tester.tap(find.text('时间'));
    await tester.pumpAndSettle();
    expect(find.text('平铺'), findsOneWidget);
    expect(find.text('时间'), findsNothing);
    expect(flatView, isTrue);

    // 再点一次切回另一半。
    await tester.tap(find.text('正序'));
    await tester.pumpAndSettle();
    expect(find.text('倒序'), findsOneWidget);
    expect(ascending, isFalse);
  });

  testWidgets('视图子菜单的排序 / 布局两行原地切换，关闭时一并交回', (tester) async {
    ViewFilterResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showViewFilterMenu(
                  context,
                  flatView: false,
                  ascending: false,
                  kind: 'all',
                  showKindBar: true,
                  showAlbumBar: true,
                );
              },
              child: const Text('打开面板'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开面板'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('视图'));
    await tester.pumpAndSettle();
    // 两行各显示当前状态，不再拆成两个互斥选项。
    expect(find.text('倒序（最新在前）'), findsOneWidget);
    expect(find.text('按日期分开'), findsOneWidget);
    expect(find.text('正序（最早在前）'), findsNothing);
    expect(find.text('连续平铺'), findsNothing);
    expect(find.text('显示类型胶囊栏'), findsOneWidget);
    expect(find.text('显示相册胶囊栏'), findsOneWidget);

    // 点一下原地翻转，面板仍然开着、还没有返回值。
    await tester.tap(find.text('倒序（最新在前）'));
    await tester.pumpAndSettle();
    expect(find.text('正序（最早在前）'), findsOneWidget);
    expect(find.text('倒序（最新在前）'), findsNothing);
    expect(result, isNull);

    await tester.tap(find.text('按日期分开'));
    await tester.pumpAndSettle();
    expect(find.text('连续平铺'), findsOneWidget);
    expect(find.text('按日期分开'), findsNothing);

    // 点会关闭面板的项时，两个切换结果随返回值一起交回。
    await tester.tap(find.text('显示类型胶囊栏'));
    await tester.pumpAndSettle();
    expect(result?.showKindBar, isFalse);
    expect(result?.ascending, isTrue);
    expect(result?.flatView, isTrue);
    // 没点过的维度仍为 null，不覆盖调用方原值。
    expect(result?.showAlbumBar, isNull);
    expect(result?.kind, isNull);
  });

  testWidgets('返回键关闭面板时也会交回切换过的排序 / 布局', (tester) async {
    ViewFilterResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showViewFilterMenu(
                  context,
                  flatView: false,
                  ascending: false,
                  kind: 'all',
                  showKindBar: true,
                  showAlbumBar: true,
                );
              },
              child: const Text('打开面板'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开面板'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('视图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('按日期分开'));
    await tester.pumpAndSettle();
    expect(find.text('连续平铺'), findsOneWidget);

    // 系统返回键走 _close，切过的布局不会丢。
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(result?.flatView, isTrue);
    expect(result?.ascending, isNull);
    expect(result?.kind, isNull);
  });

  testWidgets('视图子菜单在类型胶囊栏下面提供相册胶囊栏开关', (tester) async {
    ViewFilterResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showViewFilterMenu(
                  context,
                  flatView: false,
                  ascending: false,
                  kind: 'all',
                  showKindBar: true,
                  showAlbumBar: true,
                );
              },
              child: const Text('打开面板'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开面板'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('视图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('显示相册胶囊栏'));
    await tester.pumpAndSettle();
    expect(result?.showAlbumBar, isFalse);
    expect(result?.showKindBar, isNull);
    expect(result?.flatView, isNull);
    expect(result?.ascending, isNull);
    expect(result?.kind, isNull);
  });

  testWidgets('没有相册胶囊行的页面不显示相册栏开关', (tester) async {
    ViewFilterResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showViewFilterMenu(
                  context,
                  flatView: false,
                  ascending: false,
                  kind: 'all',
                  showKindBar: true,
                  showAlbumBar: true,
                  includeAlbumBar: false,
                );
              },
              child: const Text('打开面板'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开面板'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('视图'));
    await tester.pumpAndSettle();
    expect(find.text('显示类型胶囊栏'), findsOneWidget);
    expect(find.text('显示相册胶囊栏'), findsNothing);
    expect(result, isNull);
  });
}
