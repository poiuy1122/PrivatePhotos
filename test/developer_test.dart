import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/pages/developer_page.dart';
import 'package:untitledflutterprogram/pages/easter_egg_page.dart';
import 'package:untitledflutterprogram/pages/log_viewer_page.dart';
import 'package:untitledflutterprogram/pages/settings_page.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/services/native_gallery.dart';
import 'package:untitledflutterprogram/theme/atmosphere/moonlight_layer.dart';
import 'package:untitledflutterprogram/theme/atmosphere/snow2_layer.dart';
import 'package:untitledflutterprogram/theme/atmosphere/snow_layer.dart';
import 'package:untitledflutterprogram/theme/atmosphere/storm_layer.dart';
import 'package:untitledflutterprogram/utils/app_state.dart';
import 'package:untitledflutterprogram/widgets/theme_atmosphere.dart';

void main() {
  // 演示图用 Picture.toImage 渲染，需要先初始化测试绑定。
  TestWidgetsFlutterBinding.ensureInitialized();

  test('演示内容可以生成、持久化、重复生成并清除', () async {
    final directory = await Directory.systemTemp.createTemp('dev_seed_');
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();

    final outcome = await repository.seedDemoContent();
    expect(outcome.ok, isTrue);
    expect(outcome.items, 24);
    expect(repository.demoItemCount, 24);
    expect(repository.demoAlbumCount, 0);
    expect(repository.itemCount, 24);
    // 只生成图片，不再自动创建相册。
    expect(repository.albums, isEmpty);

    // 每张演示图都必须真的落盘，并且尺寸与索引记录一致。
    final seededFiles = <String>[];
    for (final item in repository.items) {
      expect(item.mimeType, 'image/png');
      expect(item.sizeBytes, greaterThan(0));
      final file = File('${directory.path}/${item.relativePath}');
      expect(await file.exists(), isTrue);
      expect(await file.length(), item.sizeBytes);
      seededFiles.add(file.path);
    }

    // 重新加载后记录仍在。
    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(restored.demoItemCount, 24);
    expect(restored.demoAlbumCount, 0);

    // 重复生成是替换而不是追加；旧文件已被删掉。
    final again = await restored.seedDemoContent();
    expect(again.items, 24);
    expect(restored.demoItemCount, 24);
    expect(restored.demoAlbumCount, 0);
    for (final path in seededFiles) {
      expect(await File(path).exists(), isFalse);
    }

    // 清除只影响演示数据。
    final removed = await restored.removeDemoContent();
    expect(removed, 24);
    expect(restored.demoItemCount, 0);
    expect(restored.demoAlbumCount, 0);
    expect(restored.itemCount, 0);
    expect(restored.albums, isEmpty);
  });

  testWidgets('全局暂停开关透传到所有氛围层，关闭后恢复', (tester) async {
    late Directory directory;
    late GalleryRepository repository;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('dev_pause_');
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.setSnowEnabled(true);
      await repository.setMoonlightThemeEnabled(true);
      await repository.setStormEnabled(true);
    });
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });
    addTearDown(() => kAtmospherePaused.value = false);

    kAtmospherePaused.value = true;
    await tester.pumpWidget(
      MaterialApp(
        home: ThemeAtmosphere(
          repository: repository,
          child: const SizedBox.expand(),
        ),
      ),
    );
    await tester.pump();

    expect(tester.widget<SnowLayer>(find.byType(SnowLayer)).paused, isTrue);
    expect(tester.widget<Snow2Layer>(find.byType(Snow2Layer)).paused, isTrue);
    expect(
      tester.widget<MoonlightLayer>(find.byType(MoonlightLayer)).paused,
      isTrue,
    );
    expect(tester.widget<StormLayer>(find.byType(StormLayer)).paused, isTrue);

    kAtmospherePaused.value = false;
    await tester.pump();
    expect(tester.widget<SnowLayer>(find.byType(SnowLayer)).paused, isFalse);
    expect(
      tester.widget<MoonlightLayer>(find.byType(MoonlightLayer)).paused,
      isFalse,
    );

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('设置页「开发者测试」入口直接进入开发者页', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(900, 5000);
    addTearDown(tester.view.reset);

    late Directory directory;
    late GalleryRepository repository;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('dev_direct_');
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
    });
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pump();

    // 入口可见、可点，不再依赖连点手势。
    expect(find.text('开发者测试'), findsOneWidget);
    await tester.tap(find.text('开发者测试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(DeveloperPage), findsOneWidget);

    // 日志卡里的入口直接打开完整日志查看器；此处 uiErrorLogFile 尚未初始化，
    // 查看器会显示未初始化提示，不影响路由断言。
    await tester.tap(find.text('打开日志查看器'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(LogViewerPage), findsOneWidget);
  });

  testWidgets('设置页底部连点 7 次进入彩蛋页', (tester) async {
    // 设置页内容很长，把测试视口拉高，底部版本号才会被 ListView 构建出来。
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(900, 5000);
    addTearDown(tester.view.reset);

    late Directory directory;
    late GalleryRepository repository;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('dev_entry_');
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
    });
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pump();

    final entry = find.text('PrivatePhotos v1.0.0 · 本地优先');
    expect(entry, findsOneWidget);
    for (var i = 0; i < 7; i++) {
      await tester.tap(entry);
      await tester.pump(const Duration(milliseconds: 50));
    }
    // 路由推入后再多推几帧让页面完成进场。
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(EasterEggPage), findsOneWidget);
    expect(find.byType(DeveloperPage), findsNothing);
  });
}
