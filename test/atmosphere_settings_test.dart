import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/pages/settings_page.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/services/native_gallery.dart';
import 'package:untitledflutterprogram/theme/atmosphere/atmosphere_layer.dart';
import 'package:untitledflutterprogram/theme/atmosphere/moonlight_layer.dart';
import 'package:untitledflutterprogram/theme/atmosphere/snow_layer.dart';
import 'package:untitledflutterprogram/theme/atmosphere/snow2_layer.dart';

void main() {
  test('氛围设置会持久化，并夹到合法范围', () async {
    final directory = await Directory.systemTemp.createTemp('atmosphere_');
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    // 旧索引没有这些键：雪量 1.0、两种雪速 1.0，月光主题取克制默认值。
    expect(repository.snowDensity, 1.0);
    expect(repository.snowSpeed, 1.0);
    expect(repository.snowCrystalSpeed, 1.0);
    expect(repository.snow2Palette, isFalse);
    expect(repository.moonlightStarCount, 96);
    expect(repository.moonlightStarRate, 1.0);
    expect(repository.moonlightMeteorCount, 2);
    expect(repository.moonlightMeteorRate, 1);
    // 月光本体默认开启：老索引缺键也保持原有观感。
    expect(repository.moonlightGlowEnabled, isTrue);

    // 雪量、两种雪速、色板与月光主题一起落盘。
    await repository.setSnowDensity(3);
    await repository.setSnowSpeed(1.6);
    await repository.setSnowCrystalSpeed(0.7);
    await repository.setSnow2Palette(true);
    await repository.setMoonlightGlowEnabled(false);
    await repository.setMoonlightStarCount(50);
    await repository.setMoonlightStarRate(2.4);
    await repository.setMoonlightMeteorCount(7);
    await repository.setMoonlightMeteorRate(3);

    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(restored.snowDensity, 3.0);
    expect(restored.snowSpeed, 1.6);
    expect(restored.snowCrystalSpeed, 0.7);
    expect(restored.snow2Palette, isTrue);
    expect(restored.moonlightGlowEnabled, isFalse);
    expect(restored.moonlightStarCount, 50);
    expect(restored.moonlightStarRate, 2.4);
    expect(restored.moonlightMeteorCount, 7);
    expect(restored.moonlightMeteorRate, 3);

    // 越界值在写入时夹回：雪量 0.2~3.0、圆粒速度 0.2~2.0、
    // 冰晶速度 0.2~4.0、闪烁 0~3、流星数量 0~8、频率 1~4。
    await restored.setSnowDensity(99);
    await restored.setSnowSpeed(9);
    await restored.setSnowCrystalSpeed(0);
    await restored.setMoonlightStarCount(999);
    await restored.setMoonlightStarRate(9);
    await restored.setMoonlightMeteorCount(99);
    await restored.setMoonlightMeteorRate(0);
    expect(restored.snowDensity, 3.0);
    expect(restored.snowSpeed, 2.0);
    expect(restored.snowCrystalSpeed, 0.2);
    expect(restored.moonlightStarCount, 160);
    expect(restored.moonlightStarRate, 3.0);
    expect(restored.moonlightMeteorCount, 8);
    expect(restored.moonlightMeteorRate, 1);
  });

  testWidgets('氛围层把雪量与两种雪速分开透传，并透传月光主题参数', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AtmosphereOverlay(
          snow: true,
          density: 2.4,
          snowSpeed: 1.8,
          snowCrystalSpeed: 0.6,
          moonlight: true,
          moonlightGlow: false,
          moonlightStarCount: 40,
          moonlightStarRate: 0,
          moonlightMeteorCount: 6,
          moonlightMeteorRate: 2,
          dark: true,
          child: const SizedBox.expand(),
        ),
      ),
    );

    // 合并后的雪主题固定显示圆粒雪 + 六角冰晶两层，雪量共用、速度分开。
    final snow = tester.widget<SnowLayer>(find.byType(SnowLayer));
    expect(snow.density, 2.4);
    expect(snow.speed, 1.8);
    final crystals = tester.widget<Snow2Layer>(find.byType(Snow2Layer));
    expect(crystals.density, 2.4);
    expect(crystals.speed, 0.6);

    final night = tester.widget<MoonlightLayer>(find.byType(MoonlightLayer));
    expect(night.glow, isFalse);
    expect(night.starCount, 40);
    expect(night.starRate, 0);
    expect(night.meteorCount, 6);
    expect(night.meteorRate, 2);

    // 卸载时各层会 dispose 自己的 Ticker。
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('设置页展示月光主题、雪量与两种雪速、雪 2.0 配色', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(900, 5000);
    addTearDown(tester.view.reset);

    late GalleryRepository repository;
    await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp('atmosphere_ui_');
      addTearDown(() async {
        try {
          if (await directory.exists()) {
            await directory.delete(recursive: true);
          }
        } catch (_) {
          // 设置写入可能还在落盘，Windows 会短暂占用 index.json；
          // 临时目录交给系统清理，不影响测试结论。
        }
      });
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.setSnowEnabled(true);
      await repository.setMoonlightThemeEnabled(true);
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
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('月光主题'), findsOneWidget);
    // 月光主题下的「月光」本体开关；氛围层的旧月光入口仍然是删除状态。
    expect(find.text('月光'), findsOneWidget);
    expect(find.text('星星'), findsOneWidget);
    expect(find.text('闪烁'), findsOneWidget);
    expect(find.text('雪量'), findsOneWidget);
    expect(find.text('圆粒速度'), findsOneWidget);
    expect(find.text('冰晶速度'), findsOneWidget);
    expect(find.text('雪 2.0 配色'), findsOneWidget);
    expect(find.text('冰晶雪花'), findsNothing);
    expect(find.text('雪 2.0'), findsNothing);
    // 外观区四个主题开关已改为紧凑行：不再有 subtitle，也不再使用
    // 会为空副标题预留高度的 SwitchListTile。
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.textContaining('极光背景、玻璃描边、边缘折射与导航倒影'), findsNothing);
    // 「浏览」分组及其说明卡整体删除。
    expect(find.text('浏览'), findsNothing);
    expect(find.textContaining('缩略图列数请在'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
