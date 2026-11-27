import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/pages/albums_page.dart';
import 'package:untitledflutterprogram/services/ai/embedding_gemma_service.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/widgets/ai/ai_feature_card.dart';

/// 只替换状态 getter 的假服务：卡片的布局与导航不依赖真实模型。
class _FakeAiService extends EmbeddingGemmaService {
  _FakeAiService(super.repository);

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
}

/// 建一个临时仓库；testWidgets 里的真实磁盘 IO 必须走 runAsync。
Future<GalleryRepository> _repository(
  WidgetTester tester,
  String prefix,
) async {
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
  });
  return repository;
}

/// 标题栏开关的图标随展开状态切换；tooltip 已经移除，按图标定位。
Finder _toggleIcon({required bool visible}) => find.descendant(
  of: find.byType(AiFeatureToggle),
  matching: find.byIcon(
    visible ? Icons.auto_awesome_rounded : Icons.auto_awesome_outlined,
  ),
);

void main() {
  testWidgets('AI 功能卡四个入口按 2×2 排布，搜图可进入页面', (tester) async {
    final repository = await _repository(tester, 'ai_card_');
    final ai = _FakeAiService(repository);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          ChangeNotifierProvider<EmbeddingGemmaService>.value(value: ai),
        ],
        child: const MaterialApp(home: Scaffold(body: AiFeatureCard())),
      ),
    );

    expect(find.text('EmbeddingGemma 2'), findsOneWidget);
    expect(find.text('5 条向量'), findsOneWidget);
    expect(find.text('语义搜图'), findsOneWidget);
    expect(find.text('搜寻相似'), findsOneWidget);
    expect(find.text('智能整理'), findsOneWidget);
    expect(find.text('相册相似'), findsOneWidget);
    // 视频 / 音频入口已删除：语义搜图本身就不限制媒体类型。
    expect(find.text('视频/音频'), findsNothing);

    // 四个入口按 2×2 排布：同一行纵向对齐，第二行整体在下方，
    // 上下两行左右两列分别对齐。
    final search = tester.getCenter(find.text('语义搜图'));
    final similar = tester.getCenter(find.text('搜寻相似'));
    final organize = tester.getCenter(find.text('智能整理'));
    final albumSimilar = tester.getCenter(find.text('相册相似'));
    expect(similar.dy, search.dy);
    expect(albumSimilar.dy, organize.dy);
    expect(organize.dy, greaterThan(search.dy));
    expect(organize.dx, closeTo(search.dx, 2));
    expect(albumSimilar.dx, closeTo(similar.dx, 2));

    await tester.tap(find.text('语义搜图'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('以文搜图'), findsOneWidget);
  });

  testWidgets('相册页标题栏图标可以收起 / 展开 AI 功能卡', (tester) async {
    final repository = await _repository(tester, 'ai_card_toggle_');
    final ai = _FakeAiService(repository);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          ChangeNotifierProvider<EmbeddingGemmaService>.value(value: ai),
        ],
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    // 首帧网格列数补间 + 滚动条淡入
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('EmbeddingGemma 2'), findsOneWidget);
    expect(_toggleIcon(visible: true), findsOneWidget);

    // 开关不再挂 Tooltip：长按不会弹出提示框，文案只留在图标语义标签里。
    expect(
      find.descendant(
        of: find.byType(AiFeatureToggle),
        matching: find.byType(Tooltip),
      ),
      findsNothing,
    );

    // 收起：卡片消失，图标换成「显示」，状态写入仓库。
    await tester.tap(_toggleIcon(visible: true));
    await tester.pumpAndSettle();
    expect(repository.aiCardVisible, isFalse);
    expect(find.text('EmbeddingGemma 2'), findsNothing);
    expect(_toggleIcon(visible: false), findsOneWidget);

    // 再展开：卡片回来，默认状态复位。
    await tester.tap(_toggleIcon(visible: false));
    await tester.pumpAndSettle();
    expect(repository.aiCardVisible, isTrue);
    expect(find.text('EmbeddingGemma 2'), findsOneWidget);
  });

  testWidgets('收起过程中卡片副本飞向图标，相册网格实时补位', (tester) async {
    final repository = await _repository(tester, 'ai_card_flight_');
    final ai = _FakeAiService(repository);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          ChangeNotifierProvider<EmbeddingGemmaService>.value(value: ai),
        ],
        child: const MaterialApp(home: AlbumsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 用第一张相册卡片的纵向位置衡量「网格有没有跟着补位」。
    final gridBefore = tester.getTopLeft(find.text('收藏')).dy;

    await tester.tap(_toggleIcon(visible: true));
    await tester.pump();
    // 真卡仍在树上但已透明，Overlay 里另有一份副本在飞，所以文案出现两次。
    final titleTexts = find.text('EmbeddingGemma 2');
    expect(titleTexts, findsNWidgets(2));
    // 副本必须继承真卡的文字样式（行高 / 字距 / 字体一致），起飞第一帧
    // 两份标题的矩形才完全重合；否则会看到文字突变。
    expect(tester.getRect(titleTexts.at(0)), tester.getRect(titleTexts.at(1)));

    // 飞到一半：网格已经上移（实时补位），但仓库还没落成隐藏，
    // 标题栏图标保持实心直到卡片真正到站。
    await tester.pump(const Duration(milliseconds: 240));
    final gridMid = tester.getTopLeft(find.text('收藏')).dy;
    expect(gridMid, lessThan(gridBefore));
    expect(repository.aiCardVisible, isTrue);
    expect(_toggleIcon(visible: true), findsOneWidget);

    // 到站：副本移除、状态落库、图标变成「显示」，网格继续上移。
    await tester.pumpAndSettle();
    expect(repository.aiCardVisible, isFalse);
    expect(find.text('EmbeddingGemma 2'), findsNothing);
    expect(_toggleIcon(visible: false), findsOneWidget);
    final gridHidden = tester.getTopLeft(find.text('收藏')).dy;
    expect(gridHidden, lessThan(gridMid));

    // 展开：副本从图标飞回原位，网格同步向下让位；落地前真卡仍透明，
    // 屏幕上只有副本，所以树里会短暂存在两份卡片内容。
    await tester.tap(_toggleIcon(visible: false));
    // 第一次 pump 让卡片完成布局并测量位置；Ticker 的第一帧 elapsed 为 0，
    // 还要再 pump 一帧，之后的 240ms 才真正走到飞行中段。
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(repository.aiCardVisible, isTrue);
    expect(
      find.text('EmbeddingGemma 2', skipOffstage: false),
      findsNWidgets(2),
    );
    expect(tester.getTopLeft(find.text('收藏')).dy, greaterThan(gridHidden));

    await tester.pumpAndSettle();
    expect(find.text('EmbeddingGemma 2'), findsOneWidget);
    expect(_toggleIcon(visible: true), findsOneWidget);
    // 卡片高度与收起前一致，网格应该回到原来的位置。
    expect(tester.getTopLeft(find.text('收藏')).dy, closeTo(gridBefore, 1));
  });

  testWidgets('窄屏大字号下标题行不溢出', (tester) async {
    final repository = await _repository(tester, 'ai_card_narrow_');
    final ai = _FakeAiService(repository);
    tester.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          ChangeNotifierProvider<EmbeddingGemmaService>.value(value: ai),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Center(
              // 240 宽 + 3 倍字号：标题与状态都放不下，必须一起省略，
              // 而不是把整行顶出黄色溢出条。
              child: SizedBox(width: 240, child: AiFeatureCard()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    // 文字仍在，只是被省略。
    expect(find.text('EmbeddingGemma 2'), findsOneWidget);
    expect(find.text('5 条向量'), findsOneWidget);
  });

  test('AI 功能卡默认显示，隐藏状态可以持久化', () async {
    final directory = await Directory.systemTemp.createTemp('ai_card_visible_');
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    final repo = GalleryRepository(baseDirectory: directory);
    await repo.load();
    expect(repo.aiCardVisible, isTrue);

    await repo.setAiCardVisible(false);
    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(restored.aiCardVisible, isFalse);
  });
}
