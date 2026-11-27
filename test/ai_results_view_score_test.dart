import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/widgets/ai/ai_results_view.dart';
import 'package:untitledflutterprogram/widgets/media_thumbnail.dart';

/// 造一条只用于布局测试的媒体记录；文件不存在时缩略图会落到占位图。
MediaItem _item(String id) {
  return MediaItem(
    id: id,
    fileName: '$id.jpg',
    relativePath: 'media/$id.jpg',
    kind: MediaKind.image,
    sizeBytes: 1,
    createdAt: DateTime(2024, 1, 1),
    addedAt: DateTime(2024, 1, 1),
    width: 400,
    height: 400,
  );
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

Future<void> _pumpResults(
  WidgetTester tester,
  GalleryRepository repository, {
  Map<String, double>? scores,
}) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<GalleryRepository>.value(
      value: repository,
      child: MaterialApp(
        home: Scaffold(
          body: AiResultsView(
            items: <MediaItem>[_item('a'), _item('b')],
            scores: scores,
            emptyTitle: '没有结果',
            emptyMessage: '换个查询再试。',
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('相似度以两位小数显示在缩略图左下角', (tester) async {
    final repository = await _repository(tester, 'ai_results_score_');
    await _pumpResults(
      tester,
      repository,
      scores: <String, double>{'a': 0.876, 'b': 0.5},
    );

    // 0.876 → 0.88；0.5 → 0.50，固定两位小数。
    expect(find.text('0.88'), findsOneWidget);
    expect(find.text('0.50'), findsOneWidget);

    final tile = tester.getRect(
      find.byWidgetPredicate(
        (widget) => widget is MediaThumbnail && widget.item.id == 'a',
      ),
    );
    final label = tester.getRect(find.text('0.88'));
    // 左下角：水平靠近格子左边，垂直靠近格子底边。
    expect(label.left, lessThan(tile.left + 24));
    expect(label.bottom, greaterThan(tile.bottom - 24));

    // 样式：黑色、不加粗（白色阴影只负责在深色画面上托底）。
    final style = tester.widget<Text>(find.text('0.88')).style;
    expect(style?.color, Colors.black);
    expect(style?.fontWeight, FontWeight.w400);
    // 字号基准 12，仍随网格列数等比缩放（默认 4 列 → 9）。
    expect(
      style?.fontSize,
      closeTo(12 * (3 / repository.columns).clamp(0.55, 1.0), 0.01),
    );
  });

  testWidgets('分数越界夹到 0.00 ~ 1.00，缺失时不显示', (tester) async {
    final repository = await _repository(tester, 'ai_results_score_clamp_');
    await _pumpResults(tester, repository, scores: <String, double>{'a': -0.3});

    expect(find.text('0.00'), findsOneWidget);
    // b 没有分数：页面上只有 a 那一条两位小数标签。
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.data != null &&
            RegExp(r'^\d\.\d\d$').hasMatch(widget.data!),
      ),
      findsOneWidget,
    );

    await _pumpResults(tester, repository, scores: <String, double>{'a': 1.4});
    expect(find.text('1.00'), findsOneWidget);
  });

  testWidgets('不传 scores 时不出现任何相似度文字', (tester) async {
    final repository = await _repository(tester, 'ai_results_score_none_');
    await _pumpResults(tester, repository);

    expect(find.text('0.00'), findsNothing);
    expect(find.text('0.50'), findsNothing);
  });
}
