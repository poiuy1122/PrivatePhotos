// 统计页的项目束统计：顶部数量胶囊、「项目束统计」分组的汇总 / 每束张数 /
// 占用空间，以及点一行进入项目束查看器；没有项目束时给出引导文案。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/pages/stats_page.dart';
import 'package:untitledflutterprogram/pages/viewer_page.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/services/native_gallery.dart';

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
    return repository;
  }

  Future<void> pumpStats(
    WidgetTester tester,
    GalleryRepository repository,
  ) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: const MaterialApp(home: StatsPage()),
      ),
    );
    await tester.pump();
  }

  testWidgets('统计页展示项目束数量、汇总与每束张数，点行进入查看器', (tester) async {
    final repository = await tester.runAsync(
      () => newRepository('stats_bundle_'),
    );
    await tester.runAsync(() async {
      await repository!.seedDemoContent();
      // 取两张演示图打包：束内 2 张，顶层只剩 1 个项目束。
      final ids = repository.items
          .where((item) => !item.isBundle && !item.isVideo)
          .take(2)
          .map((item) => item.id)
          .toList(growable: false);
      expect(await repository.createBundle(ids), isNull);
    });

    await pumpStats(tester, repository!);

    // 顶部渐变卡：项目束数量胶囊。
    expect(find.text('1 个项目束'), findsOneWidget);
    // 分组标题 + 汇总；「内含 2 张」是展开后的张数。
    expect(find.text('项目束统计'), findsOneWidget);
    expect(find.text('共 1 个 · 内含 2 张图片'), findsOneWidget);
    // 每束一行：张数与第二行的最早日期。
    expect(find.text('项目束 · 2 张'), findsOneWidget);
    expect(find.textContaining('最早一张 · '), findsOneWidget);

    await tester.tap(find.text('项目束 · 2 张'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(MediaViewerPage), findsOneWidget);

    // 让查看器的 3 秒自动隐藏计时走完，避免测试结束时留下 pending timer。
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('没有项目束时显示空态引导', (tester) async {
    final repository = await tester.runAsync(
      () => newRepository('stats_no_bundle_'),
    );

    await pumpStats(tester, repository!);

    expect(find.text('0 个项目束'), findsOneWidget);
    expect(find.text('项目束统计'), findsOneWidget);
    expect(find.text('还没有项目束。选中多张图片打包后会显示在这里。'), findsOneWidget);
  });
}
