// 视频查看器「播放状态随手动翻页延续」的回归测试。
//
// 规则：
// 1. 当前视频正在播放，手动翻到下一个 / 上一个视频时，目标视频从 0 自动播放；
// 2. 从照片翻过来，或当前视频已暂停 / 播完，目标视频保持暂停；
// 3. 自动播放只消费一次，不影响用户手动点按的播放行为。
//
// video_player 依赖原生解码，这里用一个假的 [VideoPlayerPlatform] 替换：
// 只上报「已初始化」事件并记录 play / pause / seek 调用，不真正解码。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:privatephotos/pages/viewer_page.dart';
import 'package:privatephotos/services/gallery_repository.dart';
import 'package:privatephotos/services/native_gallery.dart';
import 'package:privatephotos/utils/viewer_transition.dart';
import 'package:provider/provider.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// 1×1 透明 PNG：照片页能真实解码，不需要依赖示例素材。
const String _onePixelPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DAAAAE'
    'AQEARwbK3gAAAABJRU5ErkJggg==';

/// 假视频平台：每个播放器立刻上报「已初始化」，并记录控制调用。
class _FakeVideoPlatform extends VideoPlayerPlatform {
  final Map<int, StreamController<VideoEvent>> _events =
      <int, StreamController<VideoEvent>>{};

  /// play 的调用顺序（playerId）
  final List<int> played = <int>[];

  /// seek 的调用记录，用于断言「从头播」
  final List<({int playerId, Duration position})> seeks =
      <({int playerId, Duration position})>[];

  int _nextId = 1;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _nextId++;
    _events[id] = StreamController<VideoEvent>.broadcast();
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final events = _events[playerId]!;
    return Stream<VideoEvent>.multi((listener) {
      // 订阅一建立就上报初始化完成：controller.initialize() 在等这个事件。
      listener.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 10),
          size: const Size(1920, 1080),
          rotationCorrection: 0,
        ),
      );
      final subscription = events.stream.listen(
        listener.add,
        onError: listener.addError,
        onDone: listener.close,
      );
      listener.onCancel = subscription.cancel;
    });
  }

  @override
  Future<void> play(int playerId) async => played.add(playerId);

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async =>
      seeks.add((playerId: playerId, position: position));

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(
    int playerId,
    bool preventDisplaySleep,
  ) async {}

  @override
  Future<void> dispose(int playerId) async {
    await _events.remove(playerId)?.close();
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();
}

/// 建一个临时仓库，按 [kinds] 的顺序写入条目：
/// 'video' 写一个占位 mp4（不真正解码），'image' 写 1×1 PNG。
///
/// 返回仓库；条目 id 固定为 item0 / item1 / ...，与 [kinds] 下标对应。
Future<GalleryRepository> _repositoryWith(
  WidgetTester tester, {
  required String prefix,
  required List<String> kinds,
}) async {
  final directory = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    try {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    } catch (_) {
      // Windows 上 index.json 可能短暂被占用，交给系统清理临时目录。
    }
  });
  final media = Directory('${directory.path}/media')
    ..createSync(recursive: true);
  final now = DateTime(2026, 1, 1).millisecondsSinceEpoch;
  final items = <Map<String, Object?>>[];
  for (var i = 0; i < kinds.length; i++) {
    final isVideo = kinds[i] == 'video';
    final fileName = isVideo ? 'video$i.mp4' : 'photo$i.png';
    final file = File('${media.path}/$fileName')
      ..writeAsBytesSync(
        isVideo ? const <int>[0, 0, 0, 0] : base64Decode(_onePixelPng),
      );
    items.add(<String, Object?>{
      'id': 'item$i',
      'fileName': fileName,
      'relativePath': 'media/$fileName',
      'kind': kinds[i],
      'sizeBytes': file.lengthSync(),
      'createdAt': now - i * 60000,
      'addedAt': now - i * 60000,
      'durationMs': isVideo ? 10000 : 0,
      'width': isVideo ? 1920 : 1,
      'height': isVideo ? 1080 : 1,
      'mimeType': isVideo ? 'video/mp4' : 'image/png',
      'favorite': false,
      'sortIndex': 0,
    });
  }
  File('${directory.path}/index.json').writeAsStringSync(
    jsonEncode(<String, Object?>{
      'version': 2,
      'settings': <String, Object?>{},
      'albums': <Object?>[],
      'items': items,
      'trash': <Object?>[],
    }),
  );

  late GalleryRepository repository;
  await tester.runAsync(() async {
    repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
  });
  return repository;
}

/// 打开查看器并推进到「入场转场结束、播放器初始化完成」的状态。
Future<_FakeVideoPlatform> _pumpViewer(
  WidgetTester tester,
  GalleryRepository repository,
  List<String> ids,
) async {
  final platform = _FakeVideoPlatform();
  final original = VideoPlayerPlatform.instance;
  VideoPlayerPlatform.instance = platform;
  addTearDown(() => VideoPlayerPlatform.instance = original);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<GalleryRepository>.value(value: repository),
        Provider<NativeGallery>.value(value: const NativeGallery()),
      ],
      child: MaterialApp(home: MediaViewerPage(ids: ids, initialIndex: 0)),
    ),
  );
  // 第一帧建 VideoStage。文件存在性检查是真实磁盘 IO，测试的假异步
  // 时钟里不会完成，要在 runAsync 里放行。
  await tester.pump();
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  // 再等入场转场结束：转场期间中央按钮被 IgnorePointer 挡住，点不到。
  await tester.pump();
  await tester.pump(
    kViewerTransitionDuration + const Duration(milliseconds: 50),
  );
  return platform;
}

/// 手动翻到 [page]（等价于 PageView 翻页完成后的 onPageChanged），
/// 并让目标页的异步初始化 / 自动播放跑完。
Future<void> _flipTo(WidgetTester tester, int page) async {
  final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
  scrollable.position.jumpTo(scrollable.position.viewportDimension * page);
  await tester.pump();
  // 目标页的播放器初始化同样是真实文件 IO + 异步播放调用。
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// 卸载查看器：释放播放器、取消信息栏与单击缓冲计时器。
Future<void> _tearDownViewer(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  // 点按抬手后还有 250ms 的双指锁释放计时器，跑完再结束测试。
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('正在播放的视频翻到下一个视频时，目标从头自动播放', (tester) async {
    final repository = await _repositoryWith(
      tester,
      prefix: 'video_autoplay_next_',
      kinds: <String>['video', 'video'],
    );
    final platform = await _pumpViewer(tester, repository, <String>[
      'item0',
      'item1',
    ]);

    // 点中央按钮，让第一个视频开始播放（playerId 1）。
    await tester.tap(find.byIcon(Icons.play_arrow_rounded).first);
    await tester.pump();
    expect(platform.played, <int>[1]);

    await _flipTo(tester, 1);

    // 第二个播放器（playerId 2）被要求回到开头并播放。
    expect(platform.played, <int>[1, 2]);
    expect(platform.seeks, contains((playerId: 2, position: Duration.zero)));

    await _tearDownViewer(tester);
  });

  testWidgets('往回翻到上一个视频时，也从开头自动播放', (tester) async {
    final repository = await _repositoryWith(
      tester,
      prefix: 'video_autoplay_back_',
      kinds: <String>['video', 'video'],
    );
    final platform = await _pumpViewer(tester, repository, <String>[
      'item0',
      'item1',
    ]);

    await tester.tap(find.byIcon(Icons.play_arrow_rounded).first);
    await tester.pump();
    // 向前翻：第二个视频自动播放。
    await _flipTo(tester, 1);
    expect(platform.played, <int>[1, 2]);

    // 再往回翻：第一页的播放器已被 PageView 回收，重建后也应从头自动
    // 播放（此时它刚从播放状态被暂停），所以会多一个新 playerId。
    await _flipTo(tester, 0);
    expect(platform.played, hasLength(3));
    final reopened = platform.played.last;
    expect(
      platform.seeks,
      contains((playerId: reopened, position: Duration.zero)),
    );

    await _tearDownViewer(tester);
  });

  testWidgets('视频暂停时翻到下一个视频，保持暂停', (tester) async {
    final repository = await _repositoryWith(
      tester,
      prefix: 'video_autoplay_paused_',
      kinds: <String>['video', 'video'],
    );
    final platform = await _pumpViewer(tester, repository, <String>[
      'item0',
      'item1',
    ]);

    await _flipTo(tester, 1);

    expect(platform.played, isEmpty);
    expect(
      platform.seeks.where((seek) => seek.position == Duration.zero),
      isEmpty,
    );

    await _tearDownViewer(tester);
  });

  testWidgets('从照片翻到视频时，保持暂停', (tester) async {
    final repository = await _repositoryWith(
      tester,
      prefix: 'video_autoplay_photo_',
      kinds: <String>['image', 'video'],
    );
    final platform = await _pumpViewer(tester, repository, <String>[
      'item0',
      'item1',
    ]);

    await _flipTo(tester, 1);

    expect(platform.played, isEmpty);
    expect(
      platform.seeks.where((seek) => seek.position == Duration.zero),
      isEmpty,
    );

    await _tearDownViewer(tester);
  });
}
