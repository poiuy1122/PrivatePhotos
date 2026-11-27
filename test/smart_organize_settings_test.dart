// 智能整理阈值的持久化回归：默认值、越界 clamp、重开沿用。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';

void main() {
  test('智能整理阈值有默认值、越界会 clamp 并持久化', () async {
    final directory = await Directory.systemTemp.createTemp(
      'smart_organize_rules_',
    );
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    final repo = GalleryRepository(baseDirectory: directory);
    await repo.load();
    expect(repo.smartOrganizeThreshold, closeTo(0.86, 0.0001));

    // 越界值按范围夹紧
    await repo.setSmartOrganizeThreshold(2.0);
    expect(
      repo.smartOrganizeThreshold,
      closeTo(GalleryRepository.maxSmartOrganizeThreshold, 0.0001),
    );
    await repo.setSmartOrganizeThreshold(0.1);
    expect(
      repo.smartOrganizeThreshold,
      closeTo(GalleryRepository.minSmartOrganizeThreshold, 0.0001),
    );

    // 正常值写入后重开仍然沿用
    await repo.setSmartOrganizeThreshold(0.77);
    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(restored.smartOrganizeThreshold, closeTo(0.77, 0.0001));
  });
}
