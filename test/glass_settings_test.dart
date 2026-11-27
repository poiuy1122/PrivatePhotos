import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';

void main() {
  test('液体玻璃设置会持久化，旧索引默认关闭', () async {
    final directory = await Directory.systemTemp.createTemp('glass_settings_');
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    // 新安装、旧索引都没有这个键：默认必须是关闭，不能改变老用户观感。
    expect(repository.glassEnabled, isFalse);

    await repository.setGlassEnabled(true);
    expect(repository.glassEnabled, isTrue);

    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(restored.glassEnabled, isTrue);

    await restored.setGlassEnabled(false);
    final again = GalleryRepository(baseDirectory: directory);
    await again.load();
    expect(again.glassEnabled, isFalse);
  });
}
