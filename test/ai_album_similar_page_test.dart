// 「相册相似」流程回归：一级页过滤空相册、显示封面 + 相似预览；
// 二级页用智能整理的分组网格，范围切换收进标题栏图标，多选加入相册。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/pages/ai_album_similar_page.dart';
import 'package:untitledflutterprogram/services/ai/embedding_gemma_service.dart';
import 'package:untitledflutterprogram/services/ai/embedding_index.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/widgets/ai/ai_organize_view.dart';
import 'package:untitledflutterprogram/widgets/glass_surface.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';

/// 不加载真实模型：记录检索参数，返回预设候选与分组。
class _FakeAiService extends EmbeddingGemmaService {
  _FakeAiService(super.repository);

  Set<String>? lastQueryIds;
  Set<String>? lastScope;
  Set<String>? lastExclude;
  int? lastQueryLimit;
  List<AiSearchHit> result = const <AiSearchHit>[];
  List<AiPhotoCluster> clusters = const <AiPhotoCluster>[];

  @override
  bool get isReady => true;

  @override
  Future<List<AiSearchHit>> findSimilarToItemsHits(
    Iterable<String> queryItemIds, {
    Set<String>? scopeItemIds,
    Set<String> excludeItemIds = const <String>{},
    int queryLimit = 24,
    int prefilterLimit = 400,
    int limit = 200,
  }) async {
    lastQueryIds = queryItemIds.toSet();
    lastScope = scopeItemIds;
    lastExclude = excludeItemIds;
    lastQueryLimit = queryLimit;
    return result;
  }

  @override
  Future<List<AiPhotoCluster>> buildClusters({
    double threshold = 0.86,
    int minSize = 3,
    Set<String>? itemIds,
    AiVectorKind kind = AiVectorKind.image,
  }) async => clusters;
}

void main() {
  testWidgets('相册相似：一级页过滤空相册并预览，二级页智能整理分组与加入相册', (tester) async {
    final directory = Directory.systemTemp.createTempSync('ai_album_similar_');
    addTearDown(() {
      try {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      } catch (_) {
        // Windows 上索引文件可能短暂被占用，交给系统清理临时目录。
      }
    });

    late GalleryRepository repository;
    late Album album;
    late List<MediaItem> candidates;
    await tester.runAsync(() async {
      repository = GalleryRepository(baseDirectory: directory);
      await repository.load();
      await repository.seedDemoContent();
      album = await repository.createAlbum('测试相册');
      await repository.addToAlbum(album.id, <String>[
        'devseed_item_1',
        'devseed_item_2',
        'devseed_item_3',
      ]);
      // 空相册：一级页不应展示它。
      await repository.createAlbum('空相册');
      // 种子不再自动建相册：把其余图片放进另一个相册，只留 6/7/8
      // 在「未分类」，作为二级页的默认候选范围。
      const keptUnfiled = <String>{
        'devseed_item_1',
        'devseed_item_2',
        'devseed_item_3',
        'devseed_item_6',
        'devseed_item_7',
        'devseed_item_8',
      };
      final others = await repository.createAlbum('其它相册');
      await repository.addToAlbum(others.id, <String>[
        for (final item in repository.items)
          if (!keptUnfiled.contains(item.id)) item.id,
      ]);
      candidates = <MediaItem>[
        for (final id in <String>[
          'devseed_item_6',
          'devseed_item_7',
          'devseed_item_8',
        ])
          ?repository.itemById(id),
      ];
    });
    expect(candidates, hasLength(3));

    final ai = _FakeAiService(repository)
      ..result = <AiSearchHit>[
        for (final item in candidates) AiSearchHit(item.id, 0.9),
      ]
      ..clusters = <AiPhotoCluster>[AiPhotoCluster(candidates)];

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          ChangeNotifierProvider<EmbeddingGemmaService>.value(value: ai),
        ],
        child: const MaterialApp(home: AiAlbumSimilarPage()),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    // 一级页：空相册被过滤掉；每行是封面 + 竖线 + 最多 4 张相似预览。
    expect(find.text('相册相似'), findsOneWidget);
    expect(find.textContaining('空相册'), findsNothing);
    final albumTitle = find.text('测试相册 · 3 项');
    expect(albumTitle, findsOneWidget);
    final row = find.ancestor(
      of: albumTitle,
      matching: find.byType(GlassSurface),
    );
    // 封面 1 张 + 候选 3 张。
    expect(
      find.descendant(of: row, matching: find.byType(MediaThumbnail)),
      findsNWidgets(4),
    );
    expect(
      find.descendant(of: row, matching: find.byType(VerticalDivider)),
      findsOneWidget,
    );

    // 进入二级页：默认只查「未分类」，并排除相册自身成员。
    await tester.tap(albumTitle);
    await tester.pumpAndSettle();
    expect(find.byType(AiOrganizeView), findsOneWidget);
    expect(ai.lastQueryIds, <String>{
      'devseed_item_1',
      'devseed_item_2',
      'devseed_item_3',
    });
    expect(ai.lastExclude, ai.lastQueryIds);
    expect(ai.lastScope, <String>{
      'devseed_item_6',
      'devseed_item_7',
      'devseed_item_8',
    });
    expect(ai.lastQueryLimit, 24);

    // 未分类 / 全局切换是标题栏上的一枚图标。
    await tester.tap(find.byIcon(Icons.public_rounded));
    await tester.pumpAndSettle();
    expect(ai.lastScope, isNull);
    expect(ai.lastExclude, <String>{
      'devseed_item_1',
      'devseed_item_2',
      'devseed_item_3',
    });
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.public_rounded),
          )
          .isSelected,
      isTrue,
    );

    // 长按分组里的一张进入选择态，再追加到当前相册。
    final thumbs = find.descendant(
      of: find.byType(AiOrganizeView),
      matching: find.byType(MediaThumbnail),
    );
    await tester.longPress(thumbs.first);
    await tester.pump();
    expect(find.text('已选择 1 项'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '添加到相册'));
    // addToAlbum 会真实写盘：给真实事件循环一点时间。
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(
      candidates.any((item) => repository.isInAlbum(album.id, item.id)),
      isTrue,
    );

    // 让 SnackBar 的计时器走完，避免测试结束时仍有挂起的 Timer。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
