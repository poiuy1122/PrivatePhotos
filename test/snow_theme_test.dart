import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/app.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/theme/app_theme.dart';
import 'package:untitledflutterprogram/theme/atmosphere/snow_layer.dart';
import 'package:untitledflutterprogram/theme/atmosphere/snow2_layer.dart';

import 'support/chinese_locale.dart';

void main() {
  testWidgets('合并后的雪主题同时渲染两种粒子，默认使用原雪色板', (tester) async {
    useChineseTestLocale(tester);
    final directory = Directory.systemTemp.createTempSync('snow_theme_');
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });

    late GalleryRepository repository;
    await tester.runAsync(() async {
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.setSnowEnabled(true);
      await repository.setThemeModeSetting(ThemeModeSetting.dark);
    });

    await tester.pumpWidget(MyApp(repository: repository));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    expect(find.text('相册还是空的'), findsOneWidget);
    // 两种粒子固定同时存在，不再互相接管。
    expect(find.byType(SnowLayer), findsOneWidget);
    expect(find.byType(Snow2Layer), findsOneWidget);
    final context = tester.element(find.byType(Scaffold).first);
    expect(
      Theme.of(context).scaffoldBackgroundColor,
      AppTheme.snowNightBackground,
    );
    expect(Theme.of(context).brightness, Brightness.dark);
  });

  testWidgets('雪 2.0 配色开关会切换到冰川青色板', (tester) async {
    useChineseTestLocale(tester);
    final directory = Directory.systemTemp.createTempSync('snow_palette_');
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });

    late GalleryRepository repository;
    await tester.runAsync(() async {
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.setSnowEnabled(true);
      await repository.setSnow2Palette(true);
      await repository.setThemeModeSetting(ThemeModeSetting.dark);
    });

    await tester.pumpWidget(MyApp(repository: repository));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    final context = tester.element(find.byType(Scaffold).first);
    expect(
      Theme.of(context).scaffoldBackgroundColor,
      AppTheme.snow2NightBackground,
    );
    expect(Theme.of(context).colorScheme.surface, AppTheme.snow2DarkSurface);
  });

  test('旧索引里的雪 2.0 / 单雪速设置会迁移到合并后的雪主题', () async {
    final directory = await Directory.systemTemp.createTemp('snow_migrate_');
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });
    await File('${directory.path}/index.json').writeAsString(
      jsonEncode(<String, dynamic>{
        'version': 2,
        'settings': <String, dynamic>{
          'theme': 'system',
          // 旧版本两个雪主题的键：雪 2.0 开启后迁移成雪开启 + 冰川配色。
          'snow2ThemeEnabled': true,
          'snowEnabled': false,
          'snowDensity': 1.6,
          'snowSpeed': 1.4,
          // 已删除的氛围层月光键应当被忽略；月光主题键仍然有效。
          'moonEnabled': true,
          'moonlightThemeEnabled': true,
        },
        'albums': <dynamic>[],
        'items': <dynamic>[],
        'trash': <dynamic>[],
      }),
      flush: true,
    );

    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    expect(repository.snowEnabled, isTrue);
    expect(repository.snow2Palette, isTrue);
    expect(repository.snowDensity, 1.6);
    // 旧版本只有一个雪速：升级后圆粒与冰晶都沿用这个值。
    expect(repository.snowSpeed, 1.4);
    expect(repository.snowCrystalSpeed, 1.4);
    expect(repository.moonlightThemeEnabled, isTrue);
  });
}
