import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/app.dart';
import 'package:untitledflutterprogram/pages/settings_page.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/services/native_gallery.dart';
import 'package:untitledflutterprogram/theme/atmosphere/storm_layer.dart';

import 'support/chinese_locale.dart';

/// 测试里的 Repository 要做真实磁盘读写，必须放在 runAsync 里，
/// 否则会被 testWidgets 的 FakeAsync 挂住。
Future<GalleryRepository> _repository(WidgetTester tester) async {
  late GalleryRepository repository;
  await tester.runAsync(() async {
    final directory = await Directory.systemTemp.createTemp('storm_test_');
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });
    repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    await repository.setStormEnabled(true);
  });
  return repository;
}

void main() {
  testWidgets('设置页展示雷雨开关、滑杆与手动闪电', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(900, 3200);
    addTearDown(tester.view.reset);

    final repository = await _repository(tester);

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
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('雷雨'), findsOneWidget);
    expect(find.text('雨量'), findsOneWidget);
    expect(find.text('风力'), findsOneWidget);
    expect(find.text('频率'), findsOneWidget);
    expect(find.text('召唤闪电'), findsOneWidget);

    await tester.tap(find.text('召唤闪电'));
    await tester.pump();
    expect(tester.takeException(), isNull);

    expect(repository.stormEnabled, isTrue);
    expect(repository.stormDensity, 0.5);
    expect(repository.stormWind, 1.0);
    expect(repository.stormRate, 1.0);
  });

  testWidgets('开启雷雨后主界面挂载氛围层且不拦截内容', (tester) async {
    useChineseTestLocale(tester);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(tester.view.reset);

    final repository = await _repository(tester);

    await tester.pumpWidget(MyApp(repository: repository));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.byType(StormLayer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
