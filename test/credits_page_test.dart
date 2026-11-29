import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/pages/about_page.dart';
import 'package:untitledflutterprogram/pages/credits_page.dart';

void main() {
  testWidgets('鸣谢页列出组件、声明与完整许可入口', (tester) async {
    // 页面很长：拉高测试视口，让底部许可卡片也真正构建出来。
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(400, 4200);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(home: CreditsPage(applicationVersion: '1.0.0')),
    );
    await tester.pump();

    expect(find.text('鸣谢'), findsOneWidget);
    expect(find.text('声明'), findsOneWidget);
    expect(find.text('许可'), findsOneWidget);
    expect(find.text('© 2026 PrivatePhotos'), findsOneWidget);
    expect(find.text('flutter_edge_ai_litertlm'), findsOneWidget);
    expect(find.text('EmbeddingGemma 2（740M）'), findsOneWidget);
    expect(find.text('Gemma Prohibited Use Policy'), findsOneWidget);
    expect(
      find.text('https://ai.google.dev/gemma/prohibited_use_policy'),
      findsOneWidget,
    );
    expect(find.text('原生加速运行时'), findsNothing);
    expect(find.textContaining('无隶属、赞助或背书关系'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '查看完整开源许可'), findsOneWidget);
  });

  testWidgets('来源链接点击后交给外部打开器', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(400, 4200);
    addTearDown(tester.view.reset);

    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: CreditsPage(
          applicationVersion: '1.0.0',
          linkOpener: (uri) async {
            opened.add(uri);
            return true;
          },
        ),
      ),
    );
    await tester.pump();

    final link = find.text('https://flutter.dev');
    expect(link, findsOneWidget);
    await tester.ensureVisible(link);
    await tester.pumpAndSettle();
    await tester.tap(link);
    await tester.pump();

    expect(opened, [Uri.parse('https://flutter.dev')]);
  });

  testWidgets('关于页保留隐私与许可，不再重复存储 / 功能 / 技术信息', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(900, 5000);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: AboutPage()));
    await tester.pump();

    expect(find.text('存储位置'), findsNothing);
    expect(find.text('能做什么'), findsNothing);
    expect(find.text('技术信息'), findsNothing);
    expect(find.textContaining('联网只发生在主动下载 AI 模型'), findsOneWidget);
    expect(find.textContaining('只保存在本机'), findsOneWidget);

    final entry = find.text('鸣谢、声明与开源许可');
    expect(entry, findsOneWidget);
    // 页面比视口长时，条目可能已构建但在屏幕外；先滚到可见再点。
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(CreditsPage), findsOneWidget);
  });

  testWidgets('关于页 GitHub 入口点击后直接交给外部打开器', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(900, 5000);
    addTearDown(tester.view.reset);

    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: AboutPage(
          linkOpener: (uri) async {
            opened.add(uri);
            return true;
          },
        ),
      ),
    );
    await tester.pump();

    expect(find.text('GitHub 仓库'), findsOneWidget);
    expect(find.text('源码与发布版本'), findsOneWidget);

    final entry = find.text('GitHub 仓库');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pump();

    expect(opened, [Uri.parse(kGithubRepositoryUrl)]);
  });

  testWidgets('GitHub 打不开时用轻提示告知', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(900, 5000);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: AboutPage(linkOpener: (_) async => false)),
    );
    await tester.pump();

    final entry = find.text('GitHub 仓库');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.text('没有可以打开这个链接的应用'), findsOneWidget);

    // 等提示自己退场，避免测试结束时留下计时器。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
