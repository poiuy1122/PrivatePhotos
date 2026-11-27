import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/app.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/theme/app_theme.dart';
import 'package:untitledflutterprogram/theme/atmosphere/moonlight_layer.dart';

import 'support/chinese_locale.dart';

void main() {
  test('月光主题有独立的昼夜色板', () {
    final light = AppTheme.moonlightLight();
    final dark = AppTheme.moonlightDark();

    expect(light.brightness, Brightness.light);
    expect(dark.brightness, Brightness.dark);
    expect(light.colorScheme.surface, AppTheme.moonlightLightSurface);
    expect(dark.colorScheme.surface, AppTheme.moonlightDarkSurface);
    expect(light.scaffoldBackgroundColor, AppTheme.moonlightDayBackground);
    expect(dark.scaffoldBackgroundColor, AppTheme.moonlightNightBackground);
  });

  test('月光主题会持久化，且不依赖氛围层开关', () async {
    final directory = await Directory.systemTemp.createTemp('moonlight_theme_');
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    // 旧索引没有这个键：默认关闭；月光本体默认开启。
    expect(repository.moonlightThemeEnabled, isFalse);
    expect(repository.moonlightGlowEnabled, isTrue);

    await repository.setMoonlightThemeEnabled(true);
    await repository.setMoonlightGlowEnabled(false);
    await repository.setMoonlightStarCount(40);
    await repository.setMoonlightStarRate(2.2);
    await repository.setMoonlightMeteorCount(6);
    await repository.setMoonlightMeteorRate(3);
    expect(repository.moonlightThemeEnabled, isTrue);

    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(restored.moonlightThemeEnabled, isTrue);
    expect(restored.moonlightGlowEnabled, isFalse);
    expect(restored.moonlightStarCount, 40);
    expect(restored.moonlightStarRate, 2.2);
    expect(restored.moonlightMeteorCount, 6);
    expect(restored.moonlightMeteorRate, 3);

    await restored.setMoonlightStarCount(999);
    expect(restored.moonlightStarCount, 160);
    await restored.setMoonlightStarCount(-1);
    expect(restored.moonlightStarCount, 0);

    await restored.setMoonlightThemeEnabled(false);
    final again = GalleryRepository(baseDirectory: directory);
    await again.load();
    expect(again.moonlightThemeEnabled, isFalse);
  });

  testWidgets('开启月光主题后使用月夜色板并显示夜景层', (tester) async {
    useChineseTestLocale(tester);
    final directory = Directory.systemTemp.createTempSync('moonlight_app_');
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });

    late GalleryRepository repository;
    await tester.runAsync(() async {
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.setMoonlightThemeEnabled(true);
      await repository.setThemeModeSetting(ThemeModeSetting.dark);
    });

    await tester.pumpWidget(MyApp(repository: repository));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    expect(find.text('相册还是空的'), findsOneWidget);
    expect(find.byType(MoonlightLayer), findsOneWidget);
    final context = tester.element(find.byType(Scaffold).first);
    expect(
      Theme.of(context).scaffoldBackgroundColor,
      AppTheme.moonlightNightBackground,
    );
    // 月光主题不提供玻璃材质：面板保持普通卡片。
    expect(
      Theme.of(context).colorScheme.surface,
      AppTheme.moonlightDarkSurface,
    );
  });
}
