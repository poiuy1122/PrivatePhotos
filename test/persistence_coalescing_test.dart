// 索引落盘的合并写回归测试。
//
// 设置页滑杆每帧都会调用 setter。旧实现每次调用都并发写同一个 .tmp，
// 连续拖动时写盘会互相穿插；现在改成串行 + 合并，这里确认：
// 1. 高频调用只产生少量磁盘写；
// 2. 合并不会丢状态，await 返回时最终值已经完整落盘；
// 3. 连续两次调用的 Future 都指向「包含最终状态」的那次写；
// 4. 写完后不留下 .tmp 文件。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Directory> tempDirectory(String prefix) async {
    final directory = await Directory.systemTemp.createTemp(prefix);
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    return directory;
  }

  test('滑杆式的连续写入被合并，最终状态完整落盘', () async {
    final directory = await tempDirectory('persist_coalesce_');
    final repo = GalleryRepository(baseDirectory: directory);
    await repo.load();
    // 先放一个相册：合并写只能减少写盘次数，不能把已有数据冲掉。
    await repo.createAlbum('合并写测试');
    final writesBefore = repo.debugIndexWriteCount;

    // 模拟一次拖动：不逐个 await，让 120 次调用堆在同一轮事件循环里。
    final pending = <Future<void>>[
      for (var i = 0; i < 119; i++) repo.setStormDensity(0.2 + i * 0.002),
      // 混入其它设置：不同字段也走同一条流水线。
      repo.setStormEnabled(true),
      repo.setStormDensity(0.37),
      repo.setSnowDensity(1.7),
      repo.setColumns(5),
      repo.setMoonlightStarRate(2.5),
    ];
    await Future.wait(pending);

    // 合并不等于丢写：120+ 次变化应该只触发个位数次磁盘写。
    expect(repo.debugIndexWriteCount - writesBefore, lessThanOrEqualTo(4));

    final index = File('${directory.path}/index.json');
    final decoded =
        jsonDecode(await index.readAsString()) as Map<String, dynamic>;
    final settings = decoded['settings'] as Map<String, dynamic>;
    expect(settings['stormEnabled'], isTrue);
    expect(settings['stormDensity'] as num, closeTo(0.37, 1e-9));
    expect(settings['snowDensity'] as num, closeTo(1.7, 1e-9));
    expect(settings['columns'], 5);
    expect(settings['moonlightStarRate'] as num, closeTo(2.5, 1e-9));
    expect(decoded['albums'] as List<dynamic>, hasLength(1));
    // 合并写不应该残留临时文件，否则下次启动会当成半截索引。
    expect(await File('${index.path}.tmp').exists(), isFalse);

    // 重开仓库：内存与磁盘一致，说明写下去的是最终快照。
    final restored = GalleryRepository(baseDirectory: directory);
    await restored.load();
    expect(restored.stormEnabled, isTrue);
    expect(restored.stormDensity, closeTo(0.37, 1e-9));
    expect(restored.snowDensity, closeTo(1.7, 1e-9));
    expect(restored.columns, 5);
    expect(restored.moonlightStarRate, closeTo(2.5, 1e-9));
    expect(restored.albums, hasLength(1));
  });

  test('连续两次调用都等待包含最终状态的那次写盘', () async {
    final directory = await tempDirectory('persist_awaited_');
    final repo = GalleryRepository(baseDirectory: directory);
    await repo.load();

    final first = repo.setStormDensity(0.28);
    // 让第一轮流水线先跑起来，再在途中追加一次变更。
    await Future<void>.delayed(Duration.zero);
    final second = repo.setStormDensity(0.44);
    await Future.wait(<Future<void>>[first, second]);

    // 两个 Future 都完成时，磁盘上必须是最后一次调用的值。
    final decoded = jsonDecode(
      await File('${directory.path}/index.json').readAsString(),
    ) as Map<String, dynamic>;
    expect(
      (decoded['settings'] as Map<String, dynamic>)['stormDensity'] as num,
      closeTo(0.44, 1e-9),
    );
  });
}
