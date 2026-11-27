// 「相册找相似」规则的持久化回归：默认值、越界 clamp、重开沿用。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';

void main() {
  test('相册找相似规则有默认值、越界会 clamp 并持久化', () async {
    final directory = await Directory.systemTemp.createTemp(
      'album_similar_rules_',
    );
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    final repo = GalleryRepository(baseDirectory: directory);
    await repo.load();
    expect(repo.albumSimilarThreshold, closeTo(0.80, 0.0001));
    expect(repo.albumSimilarGroupSize, 3);
    expect(repo.albumSimilarQueryLimit, 24);

    // 越界值按范围夹紧
    await repo.setAlbumSimilarThreshold(2.0);
    await repo.setAlbumSimilarGroupSize(1);
    await repo.setAlbumSimilarQueryLimit(999);
    expect(
      repo.albumSimilarThreshold,
      closeTo(GalleryRepository.maxAlbumSimilarThreshold, 0.0001),
    );
    expect(
      repo.albumSimilarGroupSize,
      GalleryRepository.minAlbumSimilarGroupSize,
    );
    expect(
      repo.albumSimilarQueryLimit,
      GalleryRepository.maxAlbumSimilarQueryLimit,
    );

    // 正常值写入后重开仍然沿用
    await repo.setAlbumSimilarThreshold(0.71);
    await repo.setAlbumSimilarGroupSize(5);
    await repo.setAlbumSimilarQueryLimit(40);

    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(restored.albumSimilarThreshold, closeTo(0.71, 0.0001));
    expect(restored.albumSimilarGroupSize, 5);
    expect(restored.albumSimilarQueryLimit, 40);
  });
}
