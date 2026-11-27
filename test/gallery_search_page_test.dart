import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/pages/albums_page.dart';
import 'package:untitledflutterprogram/pages/gallery_search_page.dart';
import 'package:untitledflutterprogram/services/ai/embedding_gemma_service.dart';
import 'package:untitledflutterprogram/services/ai/embedding_index.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/theme/app_theme.dart';
import 'package:untitledflutterprogram/theme/glass/liquid_backdrop.dart';
import 'package:untitledflutterprogram/widgets/filter_bar.dart';
import 'package:untitledflutterprogram/widgets/gallery_search_box.dart';
import 'package:untitledflutterprogram/widgets/media_grid.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';

/// 只记录参数、按当前范围返回全量命中的假服务；不依赖真实模型。
class _FakeAiService extends EmbeddingGemmaService {
  _FakeAiService(super.repository);

  int calls = 0;
  String? lastQuery;
  Set<String>? lastScope;
  Set<AiVectorKind>? lastKinds;

  @override
  bool get isSupported => true;

  @override
  bool get enabled => true;

  @override
  AiModelStatus get status => AiModelStatus.ready;

  @override
  bool get isReady => true;

  @override
  bool get indexing => false;

  @override
  int get indexedRecords => 5;

  @override
  Future<List<AiSearchHit>> searchByTextHits(
    String query, {
    Set<AiVectorKind>? kinds,
    Set<String>? scopeItemIds,
    int limit = 60,
  }) async {
    calls++;
    lastQuery = query;
    lastScope = scopeItemIds;
    lastKinds = kinds;
    final items = scopeItemIds == null
        ? repository.items
        : repository.items
              .where((item) => scopeItemIds.contains(item.id))
              .toList(growable: false);
    return <AiSearchHit>[
      for (var i = 0; i < items.length; i++)
        AiSearchHit(items[i].id, 0.9 - i * 0.01),
    ];
  }
}

Future<GalleryRepository> _seed(WidgetTester tester, String prefix) async {
  final directory = Directory.systemTemp.createTempSync(prefix);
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
  return repository;
}

Future<void> _pumpSearch(
  WidgetTester tester,
  GalleryRepository repository, {
  EmbeddingGemmaService? ai,
}) async {
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<GalleryRepository>.value(value: repository),
        if (ai != null)
          ChangeNotifierProvider<EmbeddingGemmaService>.value(value: ai),
      ],
      child: const MaterialApp(home: GallerySearchPage()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

/// 语义结果缩略图左下角的两位小数标签。
Finder _scoreLabels() => find.byWidgetPredicate(
  (widget) =>
      widget is Text &&
      widget.data != null &&
      RegExp(r'^0\.\d\d$').hasMatch(widget.data!),
);

void main() {
  testWidgets('搜索页默认是图片页式浏览视图，文件名输入即时过滤', (tester) async {
    final repo = await _seed(tester, 'gallery_search_basic_');
    await _pumpSearch(tester, repo);

    // 两行胶囊与浏览网格都在；AI 服务缺失时搜索框里没有 AI 图标。
    expect(find.byType(MediaFilterBar), findsOneWidget);
    expect(find.text('全部 24'), findsOneWidget);
    expect(find.text('收藏 6'), findsOneWidget);
    expect(find.text('倒序'), findsOneWidget);
    expect(find.text('时间'), findsOneWidget);
    expect(find.byType(MediaThumbnail), findsWidgets);
    expect(find.byIcon(Icons.auto_awesome_outlined), findsNothing);
    expect(find.byIcon(Icons.auto_awesome_rounded), findsNothing);

    // 文件名子串匹配：demo 内容里只有 devseed_01。
    await tester.enterText(find.byType(TextField), 'devseed_01');
    await tester.pump();
    expect(find.byType(MediaThumbnail), findsOneWidget);

    // 没有命中时保留胶囊栏，只把网格换成空态。
    await tester.enterText(find.byType(TextField), '找不到的词');
    await tester.pump();
    expect(find.text('没有找到相关内容'), findsOneWidget);
    expect(find.text('全部 24'), findsOneWidget);
    expect(find.byType(MediaThumbnail), findsNothing);

    // 空态里的「清除关键词」回到浏览视图。
    await tester.tap(find.text('清除关键词'));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      isEmpty,
    );
    expect(find.byType(MediaThumbnail), findsWidgets);
  });

  testWidgets('AI 默认关闭；开启后并入语义结果，并随收藏胶囊收窄范围', (tester) async {
    final repo = await _seed(tester, 'gallery_search_ai_');
    final ai = _FakeAiService(repo);
    await _pumpSearch(tester, repo, ai: ai);

    // 默认关闭：图标是空心星，输入文件名不会触发语义检索。
    expect(find.byIcon(Icons.auto_awesome_outlined), findsOneWidget);
    expect(find.byIcon(Icons.auto_awesome_rounded), findsNothing);
    await tester.enterText(find.byType(TextField), 'devseed_01');
    await tester.pump(const Duration(milliseconds: 400));
    expect(ai.calls, 0);
    expect(find.byType(MediaThumbnail), findsOneWidget);

    // 打开 AI：立刻补一次检索，语义命中与文件名命中合并。
    await tester.tap(find.byIcon(Icons.auto_awesome_outlined));
    await tester.pump();
    expect(find.byIcon(Icons.auto_awesome_rounded), findsOneWidget);
    expect(ai.lastQuery, 'devseed_01');
    expect(ai.lastScope, isNull);
    expect(ai.lastKinds, isNull);
    expect(find.byType(MediaThumbnail), findsWidgets);
    expect(_scoreLabels(), findsWidgets);

    // 点「收藏」胶囊：检索范围收窄到 6 项，结果只剩这 6 项。
    await tester.tap(find.text('收藏 6'));
    await tester.pump();
    expect(ai.lastQuery, 'devseed_01');
    expect(ai.lastScope, isNotNull);
    expect(ai.lastScope, hasLength(6));
    // 网格懒构建，只数可见缩略图不可靠；直接看网格收到的结果数量。
    expect(
      tester.widget<MediaGridView>(find.byType(MediaGridView)).items,
      hasLength(6),
    );
    expect(_scoreLabels(), findsWidgets);

    // 关掉 AI：语义补充项消失，只留下收藏里文件名命中的 devseed_01。
    await tester.tap(find.byIcon(Icons.auto_awesome_rounded));
    await tester.pump();
    expect(find.byIcon(Icons.auto_awesome_outlined), findsOneWidget);
    expect(
      tester.widget<MediaGridView>(find.byType(MediaGridView)).items,
      hasLength(1),
    );
    expect(find.byType(MediaThumbnail), findsOneWidget);
    expect(_scoreLabels(), findsNothing);
  });

  testWidgets('AI 开启后没有文件名命中，也能显示语义结果', (tester) async {
    final repo = await _seed(tester, 'gallery_search_semantic_');
    final ai = _FakeAiService(repo);
    await _pumpSearch(tester, repo, ai: ai);

    // AI 关闭时「猫」没有任何文件名命中。
    await tester.enterText(find.byType(TextField), '猫');
    await tester.pump(const Duration(milliseconds: 400));
    expect(ai.calls, 0);
    expect(find.text('没有找到相关内容'), findsOneWidget);

    // 打开 AI 后立即检索，命中结果来自语义层。
    await tester.tap(find.byIcon(Icons.auto_awesome_outlined));
    await tester.pump();
    expect(ai.lastQuery, '猫');
    expect(find.byType(MediaThumbnail), findsWidgets);
    expect(_scoreLabels(), findsWidgets);

    // 再关掉：语义结果撤回，回到空态。
    await tester.tap(find.byIcon(Icons.auto_awesome_rounded));
    await tester.pump();
    expect(find.text('没有找到相关内容'), findsOneWidget);
    expect(find.byType(MediaThumbnail), findsNothing);
  });

  testWidgets('长按搜索结果进入选择态，批量菜单与图片页一致', (tester) async {
    final repo = await _seed(tester, 'gallery_search_select_');
    await _pumpSearch(tester, repo);

    final firstId = repo.items.first.id;
    final before = repo.itemById(firstId)!.favorite;

    await tester.longPress(find.byType(MediaThumbnail).first);
    await tester.pump();
    expect(find.text('已选择 1 项'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    expect(find.text('收藏 / 取消收藏'), findsOneWidget);
    expect(find.text('添加到相册'), findsOneWidget);
    expect(find.text('打包成项目束'), findsOneWidget);
    expect(find.text('导出到系统相册'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);

    await tester.tap(find.text('收藏 / 取消收藏'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(repo.itemById(firstId)!.favorite, !before);
  });

  testWidgets('窄屏下搜索框、AI 图标与编辑入口不溢出', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = await _seed(tester, 'gallery_search_narrow_');
    final ai = _FakeAiService(repo);
    await _pumpSearch(tester, repo, ai: ai);

    // 输入后同时出现清空、AI 图标和标题栏编辑图标，这是最挤的状态。
    await tester.enterText(find.byType(TextField), 'devseed');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byIcon(Icons.auto_awesome_outlined), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('标题栏搜索框的文字与放大镜垂直居中', (tester) async {
    final repo = await _seed(tester, 'gallery_search_align_');
    // 用应用主题：它带上下 16 的 contentPadding，正是会把输入区压扁的来源。
    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repo,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const GallerySearchPage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));

    final box = tester.getRect(find.byType(GallerySearchBox));
    final icon = tester.getRect(find.byIcon(Icons.search_rounded));
    final editable = tester.getRect(find.byType(EditableText));
    final hint = tester.getRect(find.text('搜索照片、视频'));

    // 输入区与提示文字的垂直中心都应落在胶囊中心附近（半个像素内）。
    expect((icon.center.dy - box.center.dy).abs(), lessThan(1));
    expect((editable.center.dy - box.center.dy).abs(), lessThan(1));
    expect((hint.center.dy - box.center.dy).abs(), lessThan(1));
    // 提示文字紧接放大镜（与入口共用 8dp 间距），不被主题左右内边距右移。
    expect(hint.left - icon.right, closeTo(gallerySearchBoxIconGap, 0.5));
    // 输入高度跟随一行文字，而不是被主题的上下内边距压成几像素。
    expect(editable.height, greaterThan(15));
  });

  testWidgets('相册页搜索入口在 AI 功能卡上方，点击进入独立搜索页', (tester) async {
    final repo = await _seed(tester, 'gallery_search_entry_');
    final ai = _FakeAiService(repo);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repo),
          ChangeNotifierProvider<EmbeddingGemmaService>.value(value: ai),
        ],
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 开启 AI 功能后，搜索入口仍在功能卡上方。
    final entry = find.text('搜索照片、视频');
    expect(entry, findsOneWidget);
    expect(find.text('EmbeddingGemma 2'), findsOneWidget);
    expect(
      tester.getTopLeft(entry).dy,
      lessThan(tester.getTopLeft(find.text('EmbeddingGemma 2')).dy),
    );

    await tester.tap(entry);
    await tester.pump();
    // 转场进行到一半：页面已经 push，但输入框还在 Hero 飞行中，树里是占位符。
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(GallerySearchPage), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    // 飞行占位与入口共用同一句提示；落位后变成输入框提示，文字不变。
    expect(find.text('搜索照片、视频'), findsOneWidget);
    // 600ms 揭开转场 + Hero 落位后，输入框才重新挂载。
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('搜索照片、视频'), findsOneWidget);
    expect(find.text('搜索文件名'), findsNothing);
    expect(find.byType(MediaFilterBar), findsOneWidget);

    // 退回相册页：入口还是同一句文案，飞行途中也没有换字。
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('搜索照片、视频'), findsOneWidget);
  });

  testWidgets('玻璃主题搜索转场期间铺不透明极光幕布，落位后撤掉', (tester) async {
    final repo = await _seed(tester, 'gallery_search_curtain_');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repo),
        ],
        child: MaterialApp(
          theme: AppTheme.glassLight(),
          home: const AlbumsPage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('搜索照片、视频'));
    await tester.pump();
    // 转场中：搜索页底下多一份与全局同款的极光，挡住下层相册页。
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LiquidBackdrop), findsOneWidget);

    // 落位后撤掉幕布，保持玻璃主题原有的透明观感。
    await tester.pumpAndSettle();
    expect(find.byType(LiquidBackdrop), findsNothing);

    // 退场第一帧就要把幕布挂回来，避免收起时闪出下层相册页。
    await tester.pageBack();
    await tester.pump();
    expect(find.byType(LiquidBackdrop), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byType(LiquidBackdrop), findsNothing);
  });

  testWidgets('非玻璃主题不铺极光幕布', (tester) async {
    final repo = await _seed(tester, 'gallery_search_curtain_plain_');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repo),
        ],
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('搜索照片、视频'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LiquidBackdrop), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byType(LiquidBackdrop), findsNothing);
  });

  testWidgets('双指捏合搜索结果可改列数', (tester) async {
    final repo = await _seed(tester, 'gallery_search_pinch_');
    await _pumpSearch(tester, repo);

    final before = repo.columns;
    final rect = tester.getRect(find.byType(MediaGridView));
    final center = rect.center;
    // 两指收拢：间距变小，按换算应显示更多列。
    final first = await tester.startGesture(center - const Offset(60, 0));
    final second = await tester.startGesture(center + const Offset(60, 0));
    await first.moveTo(center - const Offset(20, 0));
    await second.moveTo(center + const Offset(20, 0));
    await tester.pump();

    expect(repo.columns, greaterThan(before));

    await first.up();
    await second.up();
    // 让捏合锁的延迟释放计时器跑完，避免影响后续测试。
    await tester.pump(const Duration(milliseconds: 300));
  });
}
