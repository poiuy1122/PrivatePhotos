// 「找相似」结果视图编辑模式回归：找完之后才出现编辑入口，长按 / 编辑图标
// 进入选择态，批量动作菜单复用智能整理的一套。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/pages/ai_similar_page.dart';
import 'package:untitledflutterprogram/services/ai/embedding_gemma_service.dart';
import 'package:untitledflutterprogram/services/ai/embedding_index.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/widgets/media_grid.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';

/// 不加载真实模型：返回除查询图外的全部媒体，分数逐项递减。
class _FakeAiService extends EmbeddingGemmaService {
  _FakeAiService(super.repository);

  @override
  Future<List<AiSearchHit>> findSimilarHits(
    MediaItem item, {
    int limit = 60,
  }) async {
    final hits = <AiSearchHit>[];
    var score = 0.95;
    for (final each in repository.items) {
      if (each.id == item.id) continue;
      hits.add(AiSearchHit(each.id, score));
      score = (score - 0.02).clamp(0.0, 1.0);
    }
    return hits;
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
    await repository.seedDemoContent();
  });
  return repository;
}

void main() {
  testWidgets('找完相似后可进入编辑模式并执行批量动作', (tester) async {
    final repository = await _repository(tester, 'ai_similar_edit_');
    final ai = _FakeAiService(repository);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          ChangeNotifierProvider<EmbeddingGemmaService>.value(value: ai),
        ],
        child: const MaterialApp(home: AiSimilarPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // 选图视图不提供编辑入口（只在找完之后的结果视图里出现）。
    expect(find.byIcon(Icons.edit_outlined), findsNothing);

    final pickThumbs = find.descendant(
      of: find.byType(MediaGridView),
      matching: find.byType(MediaThumbnail),
    );
    await tester.tap(pickThumbs.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // 结果视图：编辑图标与「重新选择」并存。
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);

    // 编辑图标进入显式编辑态，不预选任何一项。
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pump();
    expect(find.text('已选择 0 项'), findsOneWidget);

    // 长按结果缩略图选中该项。
    final resultThumbs = find.descendant(
      of: find.byType(MediaGridView),
      matching: find.byType(MediaThumbnail),
    );
    await tester.longPress(resultThumbs.first);
    await tester.pump();
    expect(find.text('已选择 1 项'), findsOneWidget);

    // 批量动作菜单与智能整理一致。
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
