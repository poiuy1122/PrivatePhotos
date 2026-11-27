import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/pages/ai_organize_page.dart';
import 'package:untitledflutterprogram/services/ai/embedding_gemma_service.dart';
import 'package:untitledflutterprogram/services/ai/embedding_index.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/widgets/ai/ai_organize_view.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';

/// 只记录聚类参数、返回预设分组的假服务：不加载真实模型。
class _FakeAiService extends EmbeddingGemmaService {
  _FakeAiService(super.repository);

  Set<String>? lastItemIds;
  AiVectorKind? lastKind;
  double? lastThreshold;
  int? lastMinSize;
  List<AiPhotoCluster> result = const <AiPhotoCluster>[];

  @override
  Future<List<AiPhotoCluster>> buildClusters({
    double threshold = 0.86,
    int minSize = 3,
    Set<String>? itemIds,
    AiVectorKind kind = AiVectorKind.image,
  }) async {
    lastItemIds = itemIds;
    lastKind = kind;
    lastThreshold = threshold;
    lastMinSize = minSize;
    return result;
  }
}

Future<GalleryRepository> _repository(
  WidgetTester tester,
  String prefix,
) async {
  final directory = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    try {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    } catch (_) {
      // Windows 上 index.json 可能短暂被占用，交给系统清理临时目录。
    }
  });
  late GalleryRepository repository;
  await tester.runAsync(() async {
    repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
  });
  return repository;
}

Future<void> _pumpPage(
  WidgetTester tester,
  GalleryRepository repository,
  EmbeddingGemmaService ai,
) async {
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<GalleryRepository>.value(value: repository),
        ChangeNotifierProvider<EmbeddingGemmaService>.value(value: ai),
      ],
      child: const MaterialApp(home: AiOrganizePage()),
    ),
  );
  // 等 _load 的异步结果回来。
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// 准备 3 个未分类的演示项，返回仓库里的媒体对象。
Future<List<MediaItem>> _unfiledItems(
  WidgetTester tester,
  GalleryRepository repository,
) async {
  const ids = <String>['devseed_item_1', 'devseed_item_2', 'devseed_item_3'];
  late List<MediaItem> items;
  await tester.runAsync(() async {
    await repository.seedDemoContent();
    await repository.setItemAlbums(ids, const <String>[]);
    items = <MediaItem>[for (final id in ids) ?repository.itemById(id)];
  });
  return items;
}

void main() {
  testWidgets('默认只整理「未分类」的图片和项目束，两个及以上才成组', (tester) async {
    final repository = await _repository(tester, 'ai_organize_scope_');
    await _unfiledItems(tester, repository);
    final expected = <String>{
      for (final item in repository.unfiledItems) item.id,
    };

    final ai = _FakeAiService(repository);
    await _pumpPage(tester, repository, ai);

    expect(ai.lastItemIds, expected);
    expect(ai.lastKind, AiVectorKind.image);
    expect(ai.lastMinSize, 2);
    expect(ai.lastThreshold, closeTo(repository.smartOrganizeThreshold, 1e-9));
    // 三颗平分筛选固定在标题栏下面
    expect(find.text('图片和项目束'), findsOneWidget);
    expect(find.text('视频的音频'), findsOneWidget);
    expect(find.text('视频的画面'), findsOneWidget);
    // 标题副文案与空态都按「图片和项目束」口径
    expect(find.text('未分类 · 0 组 · 阈值 0.86'), findsOneWidget);
    expect(find.text('未分类里还没有足够相似的图片或项目束'), findsOneWidget);
  });

  testWidgets('标题栏「全局分类」切换范围，再点切回「未分类」', (tester) async {
    final repository = await _repository(tester, 'ai_organize_global_');
    await _unfiledItems(tester, repository);
    final unfiled = <String>{
      for (final item in repository.unfiledItems) item.id,
    };
    final all = <String>{for (final item in repository.items) item.id};

    final ai = _FakeAiService(repository);
    await _pumpPage(tester, repository, ai);
    expect(ai.lastItemIds, unfiled);

    await tester.tap(find.byIcon(Icons.public_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(ai.lastItemIds, all);
    expect(find.text('全库 · 0 组 · 阈值 0.86'), findsOneWidget);
    expect(find.text('全库里还没有足够相似的图片或项目束'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.public_rounded),
          )
          .isSelected,
      isTrue,
    );

    await tester.tap(find.byIcon(Icons.public_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(ai.lastItemIds, unfiled);
    expect(find.text('未分类 · 0 组 · 阈值 0.86'), findsOneWidget);
  });

  testWidgets('三颗筛选互斥切换，分别使用图片 / 音频 / 画面向量', (tester) async {
    final repository = await _repository(tester, 'ai_organize_tabs_');
    await _unfiledItems(tester, repository);
    final ai = _FakeAiService(repository);
    await _pumpPage(tester, repository, ai);
    expect(ai.lastKind, AiVectorKind.image);

    await tester.tap(find.text('视频的音频'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(ai.lastKind, AiVectorKind.audio);
    expect(find.text('未分类里还没有足够相似的视频音频'), findsOneWidget);

    await tester.tap(find.text('视频的画面'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(ai.lastKind, AiVectorKind.videoFrame);
    expect(find.text('未分类里还没有足够相似的视频画面'), findsOneWidget);

    await tester.tap(find.text('图片和项目束'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(ai.lastKind, AiVectorKind.image);
  });

  testWidgets('分组直接平铺展示，单个项目不成组', (tester) async {
    final repository = await _repository(tester, 'ai_organize_flat_');
    final items = await _unfiledItems(tester, repository);
    final ai = _FakeAiService(repository)
      ..result = <AiPhotoCluster>[
        // 单个项目：不展示
        AiPhotoCluster(<MediaItem>[items[0]]),
        // 两个项目：成组，直接铺在页面上
        AiPhotoCluster(<MediaItem>[items[1], items[2]]),
      ];

    await _pumpPage(tester, repository, ai);
    expect(find.byType(AiOrganizeView), findsOneWidget);
    expect(find.byType(MediaThumbnail), findsNWidgets(2));
    expect(find.text('未分类 · 1 组 · 阈值 0.86'), findsOneWidget);
    // 不再进入单独的组内页
    expect(find.textContaining('相似照片 ·'), findsNothing);
  });

  testWidgets('跨组重复的媒体一个被选中时全部一起选中', (tester) async {
    final repository = await _repository(tester, 'ai_organize_duplicate_');
    final items = await _unfiledItems(tester, repository);
    final ai = _FakeAiService(repository)
      ..result = <AiPhotoCluster>[
        // items[0] 同时出现在两个组里。
        AiPhotoCluster(<MediaItem>[items[0], items[1]]),
        AiPhotoCluster(<MediaItem>[items[0], items[2]]),
      ];

    await _pumpPage(tester, repository, ai);
    expect(find.byType(MediaThumbnail), findsNWidgets(4));

    // 长按第一处出现：选中集合按媒体 id 记录，另一组里的同一项也高亮。
    await tester.longPress(find.byType(MediaThumbnail).first);
    await tester.pump();
    expect(find.text('已选择 1 项'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(2));
  });

  testWidgets('长按后横向滑动可跨格刷选', (tester) async {
    final repository = await _repository(tester, 'ai_organize_brush_');
    final items = await _unfiledItems(tester, repository);
    final ai = _FakeAiService(repository)
      ..result = <AiPhotoCluster>[AiPhotoCluster(items)];

    await _pumpPage(tester, repository, ai);
    expect(find.byType(MediaThumbnail), findsNWidgets(3));

    // 长按第一格进入编辑态，保持手指不抬起，向右拖过一格。
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(MediaThumbnail).first),
    );
    await tester.pump(const Duration(milliseconds: 600));
    // 默认 4 列、测试画布 800dp 宽，每格约 200dp；右移 220dp 落到第二格。
    await gesture.moveBy(const Offset(220, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // 起点 + 经过的一格都被选中（长按已选中起点，刷选补上第二格）。
    expect(find.text('已选择 2 项'), findsOneWidget);
  });

  testWidgets('长按或标题栏编辑图标进入批量编辑', (tester) async {
    final repository = await _repository(tester, 'ai_organize_edit_');
    final items = await _unfiledItems(tester, repository);
    final ai = _FakeAiService(repository)
      ..result = <AiPhotoCluster>[AiPhotoCluster(items)];

    await _pumpPage(tester, repository, ai);
    expect(find.byType(MediaThumbnail), findsNWidgets(3));

    // 长按缩略图：进入编辑态并选中该项。
    await tester.longPress(find.byType(MediaThumbnail).first);
    await tester.pump();
    expect(find.text('已选择 1 项'), findsOneWidget);

    // 左上角 X 退出后回到普通标题栏。
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();
    expect(find.text('已选择 1 项'), findsNothing);

    // 标题栏编辑图标：同样进入编辑态，但不预选。
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pump();
    expect(find.text('已选择 0 项'), findsOneWidget);

    // 批量菜单沿用原有动作。
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('归入相册'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
  });
}
