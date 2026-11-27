// 查看器编辑模式的回归测试：关闭 / 返回能真正退出，重置不会让页面出错。
//
// 背景：编辑页外层是 `PopScope`，关闭按钮曾经用 `Navigator.maybePop()`。
// 有改动时 `canPop` 为 false，maybePop 会被同一个 `onPopInvokedWithResult`
// 再拦一次，形成「取消 → 确认放弃 → 又被拦下」的无限循环，编辑模式永远
// 退不出去。这里覆盖 X、系统返回、确认放弃三条退出路径，并走一遍
// 查看器 → 编辑 → 重置 → 关闭的完整链路。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/pages/editor/image_editor_page.dart';
import 'package:untitledflutterprogram/pages/editor/video_editor_page.dart';
import 'package:untitledflutterprogram/pages/viewer_page.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/services/native_gallery.dart';

Future<GalleryRepository> _repository(WidgetTester tester) async {
  final directory = Directory.systemTemp.createTempSync('editor_close_');
  addTearDown(() {
    try {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    } catch (_) {
      // Windows 上 index.json 偶尔被占用，交给系统清理临时目录。
    }
  });
  final repository = GalleryRepository(baseDirectory: directory);
  // 走一遍 load，让 fileOf 指向临时目录而不是盘符根目录。
  await tester.runAsync(repository.load);
  return repository;
}

MediaItem _imageItem({String name = 'missing.png'}) => MediaItem(
  id: 'editor_image',
  fileName: name,
  relativePath: 'media/$name',
  kind: MediaKind.image,
  sizeBytes: 1,
  createdAt: DateTime(2026),
  addedAt: DateTime(2026),
  width: 120,
  height: 90,
  mimeType: 'image/png',
);

MediaItem _videoItem() => MediaItem(
  id: 'editor_video',
  fileName: 'missing.mp4',
  relativePath: 'media/missing.mp4',
  kind: MediaKind.video,
  sizeBytes: 1,
  createdAt: DateTime(2026),
  addedAt: DateTime(2026),
  durationMs: 1000,
  mimeType: 'video/mp4',
);

/// 在仓库根目录写一张 120×90 的小图，返回对应的媒体条目。
MediaItem _writeTinyImage(GalleryRepository repository) {
  final directory = repository.baseDirectory!;
  final bytes = img.encodePng(
    img.Image(width: 120, height: 90, numChannels: 4),
  );
  File('${directory.path}/tiny.png').writeAsBytesSync(bytes);
  return MediaItem(
    id: 'tiny',
    fileName: 'tiny.png',
    relativePath: 'tiny.png',
    kind: MediaKind.image,
    sizeBytes: bytes.length,
    createdAt: DateTime(2026),
    addedAt: DateTime(2026),
    width: 120,
    height: 90,
    mimeType: 'image/png',
  );
}

/// 打开图片编辑页并等它完成文件读取与预览生成。
Future<void> _pumpLoadedEditor(
  WidgetTester tester,
  GalleryRepository repository,
  MediaItem item,
) async {
  await tester.pumpWidget(_wrap(repository, ImageEditorPage(item: item)));
  await _waitFor(
    tester,
    () => find.text('正在载入图片…').evaluate().isEmpty,
    '图片载入完成',
  );
}

Widget _wrap(GalleryRepository repository, Widget page) {
  return ChangeNotifierProvider<GalleryRepository>.value(
    value: repository,
    child: MaterialApp(home: page),
  );
}

/// 让真实异步（文件读取 / compute）推进，同时按测试时钟重建界面。
Future<void> _settleReal(WidgetTester tester) async {
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 30));
  });
  await tester.pump();
}

/// 轮询等待某个条件成立；超时直接失败，避免测试挂死。
Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition,
  String description,
) async {
  for (var i = 0; i < 200; i++) {
    await _settleReal(tester);
    if (condition()) return;
  }
  fail('等待超时：$description');
}

void main() {
  testWidgets('图片编辑页：X 关闭按钮能退出', (tester) async {
    final repository = await _repository(tester);
    await tester.pumpWidget(
      _wrap(repository, ImageEditorPage(item: _imageItem())),
    );

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    expect(find.byType(ImageEditorPage), findsNothing);
  });

  testWidgets('图片编辑页：系统返回能退出', (tester) async {
    final repository = await _repository(tester);
    // 真实入口是从查看器 push 上来的，这里用一个宿主页面模拟同样的路由栈；
    // 直接把编辑页当 home 时它是首路由，系统返回本来就会冒泡退出。
    await tester.pumpWidget(
      ChangeNotifierProvider<GalleryRepository>.value(
        value: repository,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ImageEditorPage(item: _imageItem()),
                  ),
                ),
                child: const Text('打开编辑页'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开编辑页'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(ImageEditorPage), findsOneWidget);

    // 模拟系统返回键：没改动时由 PopScope 放行，页面正常退出。
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(find.byType(ImageEditorPage), findsNothing);
  });

  testWidgets('视频编辑页：X 关闭按钮能退出', (tester) async {
    final repository = await _repository(tester);
    await tester.pumpWidget(
      _wrap(repository, VideoEditorPage(item: _videoItem())),
    );
    await tester.pump();

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    expect(find.byType(VideoEditorPage), findsNothing);
  });

  testWidgets('查看器 → 编辑 → 重置 → 关闭，回到查看器', (tester) async {
    final repository = await _repository(tester);
    await tester.runAsync(repository.seedDemoContent);
    final item = repository.items.first;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: MaterialApp(
          home: MediaViewerPage(ids: [item.id], initialIndex: 0),
        ),
      ),
    );
    await tester.pump();

    // 顶栏「编辑」进入独立的全屏编辑页。查看器本身有常驻动画，
    // 这里不用 pumpAndSettle，手动把路由转场走完即可。
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _waitFor(
      tester,
      () =>
          find.text('编辑图片').evaluate().isNotEmpty &&
          find.text('正在载入图片…').evaluate().isEmpty,
      '编辑页载入完成',
    );

    await tester.tap(find.text('1:1'));
    await tester.pump();
    await tester.tap(find.text('重置'));
    await tester.pump();
    await _waitFor(
      tester,
      () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
      '重置的预览重建完成',
    );
    expect(tester.takeException(), isNull);

    // 关闭编辑页后应回到查看器，而不是把查看器也一起关掉。
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byType(ImageEditorPage), findsNothing);
    expect(find.byType(MediaViewerPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('图片编辑页：有改动时确认放弃后能退出', (tester) async {
    final repository = await _repository(tester);
    await _pumpLoadedEditor(tester, repository, _writeTinyImage(repository));

    // 1:1 会改裁切框，制造「未保存的改动」；此时 canPop 为 false，
    // 必须先弹确认，点「放弃」后仍然要能真正退出。
    await tester.tap(find.text('1:1'));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('放弃编辑？'), findsOneWidget);

    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();

    expect(find.byType(ImageEditorPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('图片编辑页：切比例后重置不出错，之后仍能退出', (tester) async {
    final repository = await _repository(tester);
    // 用一张真实的小图走完整载入流程（文件读取 + compute 预览）。
    await _pumpLoadedEditor(tester, repository, _writeTinyImage(repository));

    // 锁定 1:1 后再重置：分辨率、裁切框、比例一起回到初始值。
    await tester.tap(find.text('1:1'));
    await tester.pump();
    await tester.tap(find.text('重置'));
    await tester.pump();
    await _waitFor(
      tester,
      () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
      '重置的预览重建完成',
    );

    expect(tester.takeException(), isNull);
    expect(find.text('编辑图片'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(ImageEditorPage), findsNothing);
  });
}
