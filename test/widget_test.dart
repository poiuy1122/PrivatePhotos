import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/app.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/theme/glass/glass_tokens.dart';
import 'package:untitledflutterprogram/widgets/sliding_nav.dart';

import 'support/chinese_locale.dart';

void main() {
  test('MediaItem 序列化往返保持关键字段', () {
    final item = MediaItem(
      id: 'abc',
      fileName: 'IMG_0001.jpg',
      relativePath: 'media/abc_IMG_0001.jpg',
      kind: MediaKind.image,
      sizeBytes: 1234,
      createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      addedAt: DateTime.fromMillisecondsSinceEpoch(1700000005000),
      mimeType: 'image/jpeg',
      favorite: true,
      originId: 42,
    );

    final restored = MediaItem.fromJson(item.toJson());

    expect(restored.id, 'abc');
    expect(restored.kind, MediaKind.image);
    expect(restored.sizeBytes, 1234);
    expect(restored.createdAt, item.createdAt);
    expect(restored.favorite, isTrue);
    expect(restored.originId, 42);
    expect(restored.extension, 'jpg');
  });

  testWidgets('空相册时首页展示引导内容', (tester) async {
    // 语言默认跟随系统；测试平台固定中文，才能断言中文首页文案。
    useChineseTestLocale(tester);
    // testWidgets 默认跑在 FakeAsync 里，真实磁盘 I/O 要放进 runAsync，
    // 否则 createTemp / load 的 Future 永远不会完成。
    final directory = Directory.systemTemp.createTempSync(
      'shiguang_gallery_test',
    );
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });

    late GalleryRepository repository;
    await tester.runAsync(() async {
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
    });

    await tester.pumpWidget(MyApp(repository: repository));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    expect(find.text('图片'), findsWidgets);
    expect(find.text('相册还是空的'), findsOneWidget);
    expect(find.text('从系统相册导入'), findsWidgets);

    // Material 内置按钮（返回 / 关闭 / ⋮ 菜单）的 tooltip 文案被清空，
    // Tooltip 收到空串时不会建浮层，长按也就不会再弹提示框。
    final context = tester.element(find.byType(Scaffold).first);
    final localizations = MaterialLocalizations.of(context);
    expect(localizations.backButtonTooltip, isEmpty);
    expect(localizations.closeButtonTooltip, isEmpty);
    expect(localizations.showMenuTooltip, isEmpty);
  });

  testWidgets('开启液体玻璃后首页正常渲染，主题扩展就位', (tester) async {
    useChineseTestLocale(tester);
    final directory = Directory.systemTemp.createTempSync(
      'shiguang_glass_test',
    );
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });

    late GalleryRepository repository;
    await tester.runAsync(() async {
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.setGlassEnabled(true);
    });

    await tester.pumpWidget(MyApp(repository: repository));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    expect(find.text('图片'), findsWidgets);
    expect(find.text('相册还是空的'), findsOneWidget);

    // 主题扩展是玻璃组件的唯一开关：没有它，面板会自动退回普通样式。
    final context = tester.element(find.byType(Scaffold).first);
    expect(Theme.of(context).extension<GlassTokens>(), isNotNull);
    // 普通面板只剩配色与描线；底部导航仍保留真实的背景模糊。
    expect(find.byType(BackdropFilter), findsWidgets);
  });

  testWidgets('玻璃主题导航图标按默认主题白 / 黑配色渐变', (tester) async {
    useChineseTestLocale(tester);
    final directory = Directory.systemTemp.createTempSync(
      'shiguang_glass_nav_test',
    );
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });

    late GalleryRepository repository;
    await tester.runAsync(() async {
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.setGlassEnabled(true);
    });

    await tester.pumpWidget(MyApp(repository: repository));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    final nav = find.byType(SlidingNavBar);
    final icons = find.descendant(of: nav, matching: find.byType(Icon));
    expect(icons, findsNWidgets(2));
    final onSurfaceVariant = Theme.of(tester.element(nav))
        .colorScheme
        .onSurfaceVariant;
    // 玻璃主题下选中图标不再用主题主色，而是默认主题的白色。
    expect(tester.widget<Icon>(icons.at(0)).color, Colors.white);
    expect(tester.widget<Icon>(icons.at(1)).color, onSurfaceVariant);

    // 切到第二个页签，120ms 时两个图标都应该处在颜色渐变中途。
    await tester.tap(icons.at(1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    final midFirst = tester.widget<Icon>(icons.at(0)).color;
    final midSecond = tester.widget<Icon>(icons.at(1)).color;
    expect(midFirst, isNot(Colors.white));
    expect(midFirst, isNot(onSurfaceVariant));
    expect(midSecond, isNot(onSurfaceVariant));
    expect(midSecond, isNot(Colors.white));

    // 图标颜色动画是 480ms：340ms 时仍在中途，540ms 时才完全落定。
    await tester.pump(const Duration(milliseconds: 220));
    expect(tester.widget<Icon>(icons.at(0)).color, isNot(onSurfaceVariant));
    expect(tester.widget<Icon>(icons.at(1)).color, isNot(Colors.white));

    // 过渡结束后选中图标为白色，另一个回到未选中色。
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<Icon>(icons.at(0)).color, onSurfaceVariant);
    expect(tester.widget<Icon>(icons.at(1)).color, Colors.white);
  });
}
