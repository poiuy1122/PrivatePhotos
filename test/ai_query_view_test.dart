import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/services/ai/embedding_gemma_service.dart';
import 'package:untitledflutterprogram/services/ai/embedding_index.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/widgets/ai/ai_query_view.dart';
import 'package:untitledflutterprogram/widgets/filter_bar.dart';
import 'package:untitledflutterprogram/widgets/media_grid.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';

/// 只记录调用参数的假服务：布局与检索范围测试不依赖真实模型。
class _FakeAiService extends EmbeddingGemmaService {
  _FakeAiService(super.repository);

  String? lastQuery;
  Set<String>? lastScope;

  @override
  Future<List<AiSearchHit>> searchByTextHits(
    String query, {
    Set<AiVectorKind>? kinds,
    Set<String>? scopeItemIds,
    int limit = 60,
  }) async {
    lastQuery = query;
    lastScope = scopeItemIds;
    // 返回全库：由视图层按胶囊范围再过滤一遍。分数逐项递减，
    // 方便断言缩略图左下角的标签确实按条目显示。
    return <AiSearchHit>[
      for (var i = 0; i < repository.items.length; i++)
        AiSearchHit(repository.items[i].id, 0.9 - i * 0.01),
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('进入即展示浏览网格；搜索栏在底部且无示例词；胶囊限定检索范围', (tester) async {
    final directory = Directory.systemTemp.createTempSync('ai_query_view_');
    addTearDown(() {
      try {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      } catch (_) {
        // Windows 上 index.json 可能短暂被占用。
      }
    });
    late GalleryRepository repository;
    await tester.runAsync(() async {
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.seedDemoContent();
    });
    final ai = _FakeAiService(repository);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          ChangeNotifierProvider<EmbeddingGemmaService>.value(value: ai),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AiQueryView(
              title: '以文搜图',
              service: ai,
              hintText: '描述你想找的画面',
              emptyTitle: '没有找到相关画面',
              emptyMessage: '换个说法再试。',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // 进入页面直接是浏览网格，而不是空态引导。
    expect(find.byType(MediaFilterBar), findsOneWidget);
    expect(find.byType(MediaThumbnail), findsWidgets);
    expect(find.byType(ActionChip), findsNothing);
    expect(find.byType(TextField), findsOneWidget);

    // 相册行与功能行都在：全部 / 收藏 + 类型 / 排序 / 平铺。
    expect(find.text('全部 24'), findsOneWidget);
    expect(find.text('收藏 6'), findsOneWidget);
    expect(find.text('倒序'), findsOneWidget);
    expect(find.text('时间'), findsOneWidget);

    // 底部搜索栏提交后进入结果视图；未选胶囊时检索范围是全库。
    await tester.enterText(find.byType(TextField), '猫');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump();
    expect(ai.lastQuery, '猫');
    expect(ai.lastScope, isNull);

    // 点「收藏」胶囊：重新检索，并把范围收窄到收藏项（演示数据 6 张）。
    await tester.tap(find.text('收藏 6'));
    await tester.pump();
    await tester.pump();
    expect(ai.lastQuery, '猫');
    expect(ai.lastScope, isNotNull);
    expect(ai.lastScope, hasLength(6));
    expect(find.byType(MediaThumbnail), findsNWidgets(6));
    // 每个结果缩略图左下角都有相似度，固定两位小数。
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.data != null &&
            RegExp(r'^0\.\d\d$').hasMatch(widget.data!),
      ),
      findsNWidgets(6),
    );

    // 点「倒序」：结果始终按相似度排序，切排序会收起结果回到浏览视图。
    await tester.tap(find.text('倒序'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('正序'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      isEmpty,
    );
    // 回到浏览视图；相册筛选仍停在「收藏」。按日期分组后不一定全部在
    // 视口内完成构建，这里只确认网格已经回来。
    expect(find.byType(MediaThumbnail), findsWidgets);
    expect(find.text('没有找到相关画面'), findsNothing);
  });

  testWidgets('检索完成后可进入编辑模式，批量动作与智能整理一致', (tester) async {
    final directory = Directory.systemTemp.createTempSync('ai_query_edit_');
    addTearDown(() {
      try {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      } catch (_) {
        // Windows 上 index.json 可能短暂被占用。
      }
    });
    late GalleryRepository repository;
    await tester.runAsync(() async {
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.seedDemoContent();
    });
    final ai = _FakeAiService(repository);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          ChangeNotifierProvider<EmbeddingGemmaService>.value(value: ai),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AiQueryView(
              title: '以文搜图',
              service: ai,
              hintText: '描述你想找的画面',
              emptyTitle: '没有找到相关画面',
              emptyMessage: '换个说法再试。',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // 找之前（浏览视图）没有编辑入口。
    expect(find.byIcon(Icons.edit_outlined), findsNothing);

    await tester.enterText(find.byType(TextField), '猫');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump();

    // 结果视图出现编辑图标；点它进入编辑态但不预选。
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pump();
    expect(find.text('已选择 0 项'), findsOneWidget);
    // 编辑态收起底部搜索栏。
    expect(find.byType(TextField), findsNothing);

    // 长按结果缩略图：进入编辑态并选中该项。
    final gridThumbs = find.descendant(
      of: find.byType(MediaGridView),
      matching: find.byType(MediaThumbnail),
    );
    await tester.longPress(gridThumbs.first);
    await tester.pump();
    expect(find.text('已选择 1 项'), findsOneWidget);

    // 批量动作菜单复用智能整理的一套。
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    expect(find.text('归入相册'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);

    // 执行收藏：动作确实作用到仓库。落盘在测试假时钟里不会完成，
    // 这里只断言内存中的收藏状态已经变化。
    final favoritesBefore = repository.favoriteItems.length;
    await tester.tap(find.text('收藏 / 取消收藏'));
    // 菜单退场动画结束后 onSelected 才回调；先让它走完，动作才开始。
    await tester.pump(const Duration(milliseconds: 400));
    expect(repository.favoriteItems.length, isNot(favoritesBefore));

    // X 退出编辑态，回到结果视图的普通标题栏。
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();
    expect(find.text('已选择 1 项'), findsNothing);
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
  });
}
