// 视频编辑器拖动剪裁滑杆时，缩略图缓存要按「时间点」区分：
// 同一个视频的不同帧必须各抽一次、各自命中，不能互相覆盖。
// 另外覆盖结果缓存的 LRU 上限：条目只增不减会让长会话的内存基线持续抬高。
//
// 用 NativeGallery 的测试替身记录抽帧调用，不依赖 Android 平台通道。
import 'package:flutter_test/flutter_test.dart';
import 'package:privatephotos/services/gallery_repository.dart';
import 'package:privatephotos/services/native_gallery.dart';

/// 记录抽帧 / 解码参数并返回可预期的路径；不访问文件系统与原生通道。
class _FakeNativeGallery extends NativeGallery {
  final List<({String path, int timeMs, int pixels})> calls =
      <({String path, int timeMs, int pixels})>[];
  final List<({String path, int pixels})> imageCalls =
      <({String path, int pixels})>[];
  final List<List<String>> prewarmCalls = <List<String>>[];

  @override
  Future<String?> videoThumbnail({
    required String path,
    int timeMs = 0,
    int pixels = 320,
  }) async {
    calls.add((path: path, timeMs: timeMs, pixels: pixels));
    return 'thumbs/$timeMs-$pixels.jpg';
  }

  @override
  Future<String?> imageThumbnail({
    required String path,
    int pixels = 480,
  }) async {
    imageCalls.add((path: path, pixels: pixels));
    return 'thumbs/img-$pixels-${path.hashCode}.jpg';
  }

  @override
  Future<List<ImageThumbnailResult>> prewarmImageThumbnails({
    required List<String> paths,
    int pixels = 480,
  }) async {
    prewarmCalls.add(List<String>.of(paths));
    return <ImageThumbnailResult>[
      for (final path in paths)
        ImageThumbnailResult(
          path: path,
          thumbnail: 'thumbs/batch-$pixels-${path.hashCode}.jpg',
        ),
    ];
  }
}

void main() {
  test('不同时间点各抽一帧并分别命中缓存', () async {
    final native = _FakeNativeGallery();
    final cache = ThumbnailCache(native);

    // 未抽过帧时同步缓存为空。
    expect(cache.cachedVideoFrame('a.mp4', timeMs: 500), isNull);

    expect(await cache.videoFrame('a.mp4', timeMs: 0), 'thumbs/0-320.jpg');
    expect(await cache.videoFrame('a.mp4', timeMs: 500), 'thumbs/500-320.jpg');

    // 两次都是不同时间点，原生侧应该各被调用一次。
    expect(native.calls.length, 2);
    expect(native.calls[0].timeMs, 0);
    expect(native.calls[1].timeMs, 500);

    // 两个时间点现在都能同步取到，且互不覆盖。
    expect(cache.cachedVideoFrame('a.mp4', timeMs: 0), 'thumbs/0-320.jpg');
    expect(cache.cachedVideoFrame('a.mp4', timeMs: 500), 'thumbs/500-320.jpg');
    expect(cache.cachedVideoFrame('a.mp4', pixels: 384), isNull);
  });

  test('并发请求同一时间点只抽一次帧', () async {
    final native = _FakeNativeGallery();
    final cache = ThumbnailCache(native);

    final results = await Future.wait<String?>([
      cache.videoFrame('a.mp4', timeMs: 1000),
      cache.videoFrame('a.mp4', timeMs: 1000),
      cache.videoFrame('a.mp4', timeMs: 1000),
    ]);

    expect(results, <String>[
      'thumbs/1000-320.jpg',
      'thumbs/1000-320.jpg',
      'thumbs/1000-320.jpg',
    ]);
    expect(native.calls.length, 1);
    expect(native.calls.single.timeMs, 1000);
  });

  test('默认时间点仍是封面（0ms），旧调用不受影响', () async {
    final native = _FakeNativeGallery();
    final cache = ThumbnailCache(native);

    expect(await cache.videoFrame('a.mp4'), 'thumbs/0-320.jpg');
    expect(native.calls.single.timeMs, 0);
    expect(cache.cachedVideoFrame('a.mp4'), 'thumbs/0-320.jpg');
  });

  test('结果缓存超过上限时淘汰最久未使用的一条', () async {
    final native = _FakeNativeGallery();
    final cache = ThumbnailCache(native, maxResolvedEntries: 3);

    for (var timeMs = 0; timeMs < 3; timeMs++) {
      await cache.videoFrame('a.mp4', timeMs: timeMs);
    }
    expect(cache.resolvedCount, 3);

    // 0ms 是最久未使用的一条；再写一帧时应该先被淘汰。
    await cache.videoFrame('a.mp4', timeMs: 3);
    expect(cache.resolvedCount, 3);
    expect(cache.cachedVideoFrame('a.mp4', timeMs: 0), isNull);
    expect(cache.cachedVideoFrame('a.mp4', timeMs: 1), 'thumbs/1-320.jpg');
    expect(cache.cachedVideoFrame('a.mp4', timeMs: 2), 'thumbs/2-320.jpg');
    expect(cache.cachedVideoFrame('a.mp4', timeMs: 3), 'thumbs/3-320.jpg');

    // 被淘汰的条目重新请求时会再走一次原生抽帧（但有磁盘缓存兜底）。
    expect(await cache.videoFrame('a.mp4', timeMs: 0), 'thumbs/0-320.jpg');
    expect(native.calls.where((call) => call.timeMs == 0).length, 2);
  });

  test('图片缩略图按路径与尺寸分别缓存，并发请求只解码一次', () async {
    final native = _FakeNativeGallery();
    final cache = ThumbnailCache(native);

    expect(cache.cachedImageThumb('a.jpg'), isNull);

    // 同一路径并发请求三次：复用同一个 Future，原生只被调用一次。
    final results = await Future.wait<String?>([
      cache.imageThumb('a.jpg'),
      cache.imageThumb('a.jpg'),
      cache.imageThumb('a.jpg'),
    ]);
    final expected = 'thumbs/img-480-${'a.jpg'.hashCode}.jpg';
    expect(results, <String>[expected, expected, expected]);
    expect(native.imageCalls.length, 1);
    expect(native.imageCalls.single.pixels, ThumbnailCache.gridImagePixels);

    // 生成后同步可取；尺寸不同则是另一条缓存。
    expect(cache.cachedImageThumb('a.jpg'), expected);
    expect(cache.cachedImageThumb('a.jpg', pixels: 256), isNull);
    await cache.imageThumb('a.jpg', pixels: 256);
    expect(native.imageCalls.length, 2);
    expect(cache.cachedImageThumb('a.jpg', pixels: 256), isNotNull);
  });

  test('批量预生成写入缓存，并跳过网格已经请求过的路径', () async {
    final native = _FakeNativeGallery();
    final cache = ThumbnailCache(native);

    // 模拟网格先对这一张发起了按需生成（Future 还没完成）。
    final pending = cache.imageThumb('a.jpg');
    await cache.prewarmImages(<String>['a.jpg', 'b.jpg']);

    // a.jpg 已经在 _pending 里，不应该重复送进批量接口。
    expect(native.prewarmCalls.single, <String>['b.jpg']);
    expect(
      cache.cachedImageThumb('b.jpg'),
      'thumbs/batch-480-${'b.jpg'.hashCode}.jpg',
    );
    // 网格自己的请求仍然正常完成，不会被批量的结果覆盖。
    expect(await pending, 'thumbs/img-480-${'a.jpg'.hashCode}.jpg');
  });

  test('批量预生成结果可直接写入内存缓存，不再走平台通道', () {
    final native = _FakeNativeGallery();
    final cache = ThumbnailCache(native);

    cache.recordImageThumb('b.jpg', 'thumbs/prewarmed.jpg');
    expect(cache.cachedImageThumb('b.jpg'), 'thumbs/prewarmed.jpg');
    expect(
      cache.cachedImageThumb('b.jpg', pixels: ThumbnailCache.gridImagePixels),
      'thumbs/prewarmed.jpg',
    );
    expect(cache.cachedImageThumb('b.jpg', pixels: 256), isNull);
    expect(native.imageCalls, isEmpty);
  });

  test('同步读取会刷新热度，不读取的次旧条目先被淘汰', () async {
    final native = _FakeNativeGallery();
    final cache = ThumbnailCache(native, maxResolvedEntries: 3);

    for (var timeMs = 0; timeMs < 3; timeMs++) {
      await cache.videoFrame('a.mp4', timeMs: timeMs);
    }
    // 读一次 0ms，把它挪到最近使用；此时 1ms 成了最旧的一条。
    expect(cache.cachedVideoFrame('a.mp4', timeMs: 0), 'thumbs/0-320.jpg');
    await cache.videoFrame('a.mp4', timeMs: 3);

    expect(cache.cachedVideoFrame('a.mp4', timeMs: 1), isNull);
    expect(cache.cachedVideoFrame('a.mp4', timeMs: 0), 'thumbs/0-320.jpg');
    expect(cache.cachedVideoFrame('a.mp4', timeMs: 2), 'thumbs/2-320.jpg');
    expect(cache.cachedVideoFrame('a.mp4', timeMs: 3), 'thumbs/3-320.jpg');
  });
}
