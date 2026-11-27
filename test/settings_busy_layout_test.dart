// 设置页的「清理缩略图缓存」「重新扫描相册」在操作期间要显示进度，但不能
// 改变卡片高度或行内宽度：旧实现把进度条插在卡片底部、并把可点行的箭头
// 抽走，页面会上下跳。这里用可控耗时的仓库替身把操作钉在「进行中」，
// 逐项比对行位置与尾部箭头槽位；另有一条仓库级用例确认 reload 不会在
// 读完磁盘前把列表清空（否则「已占用空间」会先闪成 0 项再跳回）。
// 还覆盖常驻的公共目录授权入口：已授权时仍在，以及迁移 / 导入去向说明；
// 存储切换用例覆盖启动合并、撤销切回内部目录、再次授权同名加后缀、
// 回到前台自动切换。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/models/media_item.dart';
import 'package:untitledflutterprogram/pages/settings_page.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/services/native_gallery.dart';

/// 用 Completer 把两个存储操作挂起，便于在「进行中」这一帧检查布局。
class _GatedRepository extends GalleryRepository {
  _GatedRepository({required super.baseDirectory});

  final Completer<void> clearGate = Completer<void>();
  final Completer<void> reloadGate = Completer<void>();

  @override
  Future<void> clearThumbnailCache() => clearGate.future;

  @override
  Future<void> reload() => reloadGate.future;
}

/// 存储探测替身：绕过 Android 通道，直接给出公共目录与授权状态。
class _FakeStorageNative extends NativeGallery {
  _FakeStorageNative({
    required this.publicRoot,
    required this.privateRoot,
    required this.documents,
  });

  final String publicRoot;
  final String privateRoot;
  final String documents;
  bool writable = true;
  bool allFilesAccess = true;

  @override
  Future<Map<String, String>> paths() async => <String, String>{
    'documents': documents,
    'cache': '$documents/cache',
  };

  @override
  Future<StorageInfo> storageInfo() async => StorageInfo(
    publicRoot: publicRoot,
    privateRoot: privateRoot,
    writable: writable,
    allFilesAccess: allFilesAccess,
  );
}

/// 已授权、已迁到公共目录的仓库替身：只覆盖设置页读取的存储状态。
class _AuthorizedRepository extends GalleryRepository {
  _AuthorizedRepository({required super.baseDirectory});

  @override
  String get publicRootPath => '/storage/emulated/0/PrivatePhotos';

  @override
  String get rootPath => publicRootPath;

  @override
  bool get hasAllFilesAccess => true;

  @override
  bool get storedInPublicDirectory => true;
}

void main() {
  // 演示图用 Picture.toImage 渲染，需要先初始化测试绑定。
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reload 在磁盘读完前保留旧列表，不会先闪成 0 项', () async {
    final directory = await Directory.systemTemp.createTemp('reload_snapshot_');
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });
    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    await repository.seedDemoContent();
    expect(repository.itemCount, 24);
    final bytesBefore = repository.totalBytes;
    expect(bytesBefore, greaterThan(0));

    final pending = repository.reload();
    // 旧实现 reload 先同步清空 _items，这里会读到 0 项 / 0 B；
    // 设置页在忙碌帧重建时就会把「已占用空间」闪成空。
    expect(repository.itemCount, 24);
    expect(repository.totalBytes, bytesBefore);

    await pending;
    expect(repository.itemCount, 24);
    expect(repository.totalBytes, bytesBefore);
  });

  test('启动时自动合并内部库，回到前台时自动切回内部目录', () async {
    final root = await Directory.systemTemp.createTemp('storage_boot_');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final publicDir = Directory('${root.path}/public');
    final privateDir = Directory('${root.path}/private');
    await publicDir.create(recursive: true);
    final privateMedia = Directory('${privateDir.path}/media');
    await privateMedia.create(recursive: true);
    final privateFile = File('${privateMedia.path}/old.jpg');
    await privateFile.writeAsBytes(<int>[7, 7]);
    final item = MediaItem(
      id: 'private_old',
      fileName: 'old.jpg',
      relativePath: 'media/old.jpg',
      kind: MediaKind.image,
      sizeBytes: 2,
      createdAt: DateTime(2026, 1, 1),
      addedAt: DateTime(2026, 1, 1),
    );
    await File('${privateDir.path}/index.json').writeAsString(
      jsonEncode(<String, dynamic>{
        'items': <dynamic>[item.toJson()],
        // 首次迁移要保留内部索引里的设置（公共索引还不存在时以它为底）。
        'settings': <String, dynamic>{'theme': 'dark', 'columns': 7},
      }),
    );

    final native = _FakeStorageNative(
      publicRoot: publicDir.path,
      privateRoot: privateDir.path,
      documents: root.path,
    );
    final repository = GalleryRepository(native: native);
    await repository.load();

    // 启动时公共目录可用：内部库已合并过去，内部副本已删。
    expect(repository.storedInPublicDirectory, isTrue);
    expect(repository.itemCount, 1);
    expect(repository.items.single.relativePath, 'media/old.jpg');
    expect(await File('${publicDir.path}/media/old.jpg').readAsBytes(), <int>[
      7,
      7,
    ]);
    expect(await privateFile.exists(), isFalse);
    // 公共索引原本不存在：以内部索引打底，主题与列数设置被保留。
    expect(repository.themeModeSetting, ThemeModeSetting.dark);
    expect(repository.columns, 7);

    // 模拟去系统设置撤销权限后回到前台：自动切回内部目录继续运行。
    native.writable = false;
    native.allFilesAccess = false;
    await repository.syncStorageAccess();
    expect(repository.storedInPublicDirectory, isFalse);
    expect(repository.rootPath, privateDir.path);
    expect(repository.itemCount, 0);
  });

  test('撤销权限切回内部目录，再次授权合并并给同名文件加后缀', () async {
    final root = await Directory.systemTemp.createTemp('storage_access_');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final publicDir = Directory('${root.path}/public');
    final privateDir = Directory('${root.path}/private');
    await publicDir.create(recursive: true);
    final native = _FakeStorageNative(
      publicRoot: publicDir.path,
      privateRoot: privateDir.path,
      documents: root.path,
    );
    final repository = GalleryRepository(native: native);
    await repository.load();

    // 启动时已落到公共目录，授权入口应显示为「已授权」。
    expect(repository.storedInPublicDirectory, isTrue);
    expect(repository.hasAllFilesAccess, isTrue);
    expect(await repository.refreshStorageAccess(), isTrue);
    expect(repository.storedInPublicDirectory, isTrue);

    // 事先在公共目录放一个同名文件，模拟上次迁移留下的内容。
    final publicCollision = File('${publicDir.path}/media/dup.jpg');
    await publicCollision.parent.create(recursive: true);
    await publicCollision.writeAsBytes(<int>[1, 2, 3]);

    // 撤销权限：不搬文件，索引/根目录切回内部目录，内部库为空也继续。
    native.writable = false;
    native.allFilesAccess = false;
    expect(await repository.refreshStorageAccess(), isFalse);
    expect(repository.storedInPublicDirectory, isFalse);
    expect(repository.rootPath, privateDir.path);
    expect(repository.hasAllFilesAccess, isFalse);
    expect(repository.needsAllFilesAccess, isTrue);
    expect(repository.itemCount, 0);

    // 内部目录里新建一条同名媒体：手写索引 + 文件，模拟撤销期间导入。
    final privateMedia = Directory('${privateDir.path}/media');
    await privateMedia.create(recursive: true);
    final privateFile = File('${privateMedia.path}/dup.jpg');
    await privateFile.writeAsBytes(<int>[9, 9, 9, 9]);
    final item = MediaItem(
      id: 'private_dup',
      fileName: 'dup.jpg',
      relativePath: 'media/dup.jpg',
      kind: MediaKind.image,
      sizeBytes: 4,
      createdAt: DateTime(2026, 1, 1),
      addedAt: DateTime(2026, 1, 1),
    );
    final privateIndex = File('${privateDir.path}/index.json');
    final privateJson =
        jsonDecode(await privateIndex.readAsString()) as Map<String, dynamic>;
    privateJson['items'] = <dynamic>[item.toJson()];
    await privateIndex.writeAsString(jsonEncode(privateJson));

    // 再次授权：内部条目合并进公共目录，同名文件改成 dup_2.jpg。
    native.writable = true;
    native.allFilesAccess = true;
    expect(await repository.refreshStorageAccess(), isTrue);
    expect(repository.storedInPublicDirectory, isTrue);
    expect(repository.itemCount, 1);
    final merged = repository.items.single;
    expect(merged.id, 'private_dup');
    expect(merged.relativePath, 'media/dup_2.jpg');
    expect(await publicCollision.readAsBytes(), <int>[1, 2, 3]);
    expect(await File('${publicDir.path}/media/dup_2.jpg').readAsBytes(), <int>[
      9,
      9,
      9,
      9,
    ]);
    // 内部副本已迁走：内部文件删除，内部索引里不再保留该条目。
    expect(await privateFile.exists(), isFalse);
    final privateAfter =
        jsonDecode(await privateIndex.readAsString()) as Map<String, dynamic>;
    expect(privateAfter['items'], isEmpty);

    // 再次撤销：内部索引是空的，应用继续运行。
    native.writable = false;
    native.allFilesAccess = false;
    expect(await repository.refreshStorageAccess(), isFalse);
    expect(repository.storedInPublicDirectory, isFalse);
    expect(repository.rootPath, privateDir.path);
    expect(repository.itemCount, 0);
    // 公共目录里的文件没有被搬走。
    expect(await File('${publicDir.path}/media/dup_2.jpg').exists(), isTrue);
  });

  testWidgets('清理缩略图与重新扫描时页面不跳变', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    // 足够高，整页都在视口内，位置对比不受滚动影响。
    tester.view.physicalSize = const Size(900, 5000);
    addTearDown(tester.view.reset);

    late Directory directory;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('settings_busy_');
    });
    addTearDown(() {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });
    // 仓库在测试的 FakeAsync 区里构造：两个 Completer 也落在同一区，
    // 完成后继续执行 _runBusy 的微任务，pump 才能推进界面。
    final repository = _GatedRepository(baseDirectory: directory);
    await tester.runAsync(repository.load);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pump();

    // 基准：入口行与下方内容的位置、尾部箭头数量。
    final aboutTop = tester.getTopLeft(find.text('关于「PrivatePhotos」')).dy;
    final rescanTop = tester.getTopLeft(find.text('重新扫描相册')).dy;
    final trashTop = tester.getTopLeft(find.text('最近删除')).dy;
    final chevrons = find.byIcon(Icons.chevron_right_rounded).evaluate().length;

    /// 点一下 [actionTitle]，检查整个「进行中 → 完成」过程中布局不变。
    Future<void> expectStable(String actionTitle, Completer<void> gate) async {
      await tester.tap(find.text(actionTitle));
      await tester.pump();

      // 只有发起操作的行换成转圈；其它行的箭头仍在（只被压暗）。
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        find.byIcon(Icons.chevron_right_rounded).evaluate().length,
        chevrons - 1,
      );
      // 不再往卡片里插进度条。
      expect(find.byType(LinearProgressIndicator), findsNothing);

      // 操作进行中：所有行的纵向位置与操作前一致。
      expect(tester.getTopLeft(find.text('关于「PrivatePhotos」')).dy, aboutTop);
      expect(tester.getTopLeft(find.text('重新扫描相册')).dy, rescanTop);
      expect(tester.getTopLeft(find.text('最近删除')).dy, trashTop);

      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // 撑过轻提示的 4 秒停留与 220ms 退场，避免留下 pending timer。
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));

      // 操作结束：转圈消失、箭头回来，位置仍然不变。
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        find.byIcon(Icons.chevron_right_rounded).evaluate().length,
        chevrons,
      );
      expect(tester.getTopLeft(find.text('关于「PrivatePhotos」')).dy, aboutTop);
      expect(tester.getTopLeft(find.text('重新扫描相册')).dy, rescanTop);
      expect(tester.getTopLeft(find.text('最近删除')).dy, trashTop);
    }

    await expectStable('清理缩略图缓存', repository.clearGate);
    await expectStable('重新扫描相册', repository.reloadGate);
  });

  testWidgets('已授权后权限入口仍在，并展示迁移与撤销权限说明', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(900, 5000);
    addTearDown(tester.view.reset);

    late Directory directory;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('settings_storage_');
    });
    addTearDown(() {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });
    final repository = _AuthorizedRepository(baseDirectory: directory);
    await tester.runAsync(repository.load);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GalleryRepository>.value(value: repository),
          Provider<NativeGallery>.value(value: const NativeGallery()),
        ],
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pump();

    // 授权成功后入口不再消失，标题改成状态式文案，点击仍可去系统设置。
    expect(find.text('所有文件访问权限'), findsOneWidget);
    expect(find.textContaining('已授权，媒体保存在公共目录'), findsOneWidget);
    expect(find.text('授予所有文件访问权限'), findsNothing);

    // 存储说明：迁移后应用内内容不变 + 撤销权限后的合并规则。
    expect(find.textContaining('迁移到公共目录后'), findsOneWidget);
    expect(find.textContaining('应用内的照片、相册、收藏和最近删除都会原样保留'), findsOneWidget);
    expect(find.textContaining('取消权限后'), findsOneWidget);
    expect(find.textContaining('再次授权时，内部目录里的新内容会合并回公共目录'), findsOneWidget);
    expect(find.textContaining('遇到同名文件自动加后缀'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
