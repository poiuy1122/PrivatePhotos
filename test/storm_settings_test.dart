import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';

void main() {
  test('雷雨设置会持久化，并夹到合法范围', () async {
    final directory = await Directory.systemTemp.createTemp('storm_settings_');
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    await repository.setStormEnabled(true);
    await repository.setStormDensity(99);
    await repository.setStormWind(-1);
    await repository.setStormRate(0.5);

    expect(repository.stormEnabled, isTrue);
    expect(repository.stormDensity, 0.5);
    expect(repository.stormWind, 0.0);
    expect(repository.stormRate, 0.5);

    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(restored.stormEnabled, isTrue);
    expect(restored.stormDensity, 0.5);
    expect(restored.stormWind, 0.0);
    expect(restored.stormRate, 0.5);
  });
}
