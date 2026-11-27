import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/services/ai/embedding_gemma_service.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/widgets/ai/ai_settings_panel.dart';

/// 只替换界面相关状态的假服务：不加载插件与真实模型。
class _FakeAiService extends EmbeddingGemmaService {
  _FakeAiService(super.repository);

  static const AiModelEntry catalogEntry = AiModelEntry(
    id: 'embeddinggemma-2-740m/generic',
    filename: 'embeddinggemma-2-740m.litertlm',
    displayName: 'EmbeddingGemma 2 · 740M · 通用版 · CPU',
    familyLabel: 'EmbeddingGemma 2 · 740M',
    sizeBytes: 485,
    supportsImage: true,
    supportsAudio: true,
  );

  @override
  bool get isSupported => true;

  @override
  AiModelStatus get status => AiModelStatus.notInstalled;

  @override
  AiModelEntry? get activeModel => null;

  @override
  List<AiModelEntry> get catalogEntries => const <AiModelEntry>[catalogEntry];

  @override
  List<AiModelEntry> get installedEntries => const <AiModelEntry>[];

  @override
  List<AiModelEntry> get customEntries => const <AiModelEntry>[];

  @override
  bool get isBusy => false;

  @override
  bool get indexing => false;

  @override
  int get indexedRecords => 0;
}

void main() {
  test('模型条目的能力文案与复制不影响安装状态', () {
    const full = _FakeAiService.catalogEntry;
    expect(full.capabilityLabel, '文本 · 图片 · 音频');
    // 行内短标题去掉分组标题里已有的系列名。
    expect(full.variantLabel, '通用版 · CPU');
    expect(full.installed, isFalse);

    final installed = full.copyWith(installed: true);
    expect(installed.installed, isTrue);
    expect(installed.filename, full.filename);
    expect(installed.displayName, full.displayName);
  });

  test('模型目录只保留 740M 通用版，且带音频能力', () async {
    final directory = await Directory.systemTemp.createTemp('ai_catalog_');
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });
    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    final service = EmbeddingGemmaService(repository);
    addTearDown(service.dispose);

    final entries = service.catalogEntries;
    expect(entries, hasLength(1));
    final entry = entries.single;
    // 只提供通用 CPU 版，不列按 SoC 编译的 NPU 变体。
    expect(entry.familyLabel, 'EmbeddingGemma 2 · 740M');
    expect(entry.variantLabel, '通用版 · CPU');
    expect(entry.variant?.npuTarget, isNull);
    expect(entry.supportsImage, isTrue);
    expect(entry.supportsAudio, isTrue);
    expect(service.installedEntries, isEmpty);
  });

  testWidgets('设置页直接提供 740M 下载与本地导入', (tester) async {
    final directory = Directory.systemTemp.createTempSync('ai_panel_');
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
    final ai = _FakeAiService(repository);
    addTearDown(ai.dispose);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(420, 1400);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: AiSettingsPanel(service: ai),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('EmbeddingGemma 2'), findsOneWidget);
    expect(find.text('740M · 通用版 · 仅 Android'), findsOneWidget);
    expect(find.text('下载 740M 模型'), findsOneWidget);
    expect(find.text('从文件导入'), findsOneWidget);
    // 独立的管理页已移除，设置页不再提供跳转入口。
    expect(find.text('管理模型'), findsNothing);
  });
}
