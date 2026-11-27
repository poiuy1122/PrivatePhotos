import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/services/ai/embedding_index.dart';

Float32List _vector(int hot) {
  final vector = Float32List(EmbeddingIndex.dimension);
  vector[hot] = 1;
  return vector;
}

AiVectorRecord _record(
  String id,
  String itemId, {
  required int hot,
  int updatedAtMs = 1,
  AiVectorKind kind = AiVectorKind.image,
}) {
  return AiVectorRecord(
    id: id,
    itemId: itemId,
    kind: kind,
    vector: _vector(hot),
    updatedAtMs: updatedAtMs,
  );
}

void main() {
  late Directory temp;
  late EmbeddingIndex index;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('ai_index_');
    index = EmbeddingIndex(temp);
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('向量与 manifest 能完整往返', () async {
    index.replaceItem('a', <AiVectorRecord>[_record('a', 'a', hot: 3)]);
    index.replaceItem('b', <AiVectorRecord>[
      _record('b#f1', 'b', hot: 7, kind: AiVectorKind.videoFrame),
    ]);
    await index.save();

    final restored = EmbeddingIndex(temp);
    await restored.load();
    expect(restored.length, 2);
    expect(restored.vectorForItem('a')?[3], 1);
    expect(restored.vectorForItem('b')?[7], 1);
  });

  test('检索按媒体去重并保留最高分', () async {
    index.replaceItem('a', <AiVectorRecord>[
      _record('a#f1', 'a', hot: 0, kind: AiVectorKind.videoFrame),
      _record('a#f2', 'a', hot: 1, kind: AiVectorKind.videoFrame),
    ]);
    index.replaceItem('b', <AiVectorRecord>[_record('b', 'b', hot: 1)]);

    final query = Float32List(EmbeddingIndex.dimension)..[1] = 1;
    final hits = index.search(query);
    expect(hits.length, 2);
    expect(hits.first.itemId, anyOf('a', 'b'));
    // a 的最高分来自第二帧，和 b 并列 1.0；两条媒体各出现一次。
    expect(hits.map((hit) => hit.itemId).toSet(), <String>{'a', 'b'});

    // 相册 / 收藏范围过滤只返回集合内的媒体。
    final scoped = index.search(query, itemIds: <String>{'b'});
    expect(scoped.map((hit) => hit.itemId), <String>['b']);
  });

  test('search 可以排除一组媒体', () {
    index.replaceItem('a', <AiVectorRecord>[_record('a', 'a', hot: 0)]);
    index.replaceItem('b', <AiVectorRecord>[_record('b', 'b', hot: 0)]);
    index.replaceItem('c', <AiVectorRecord>[_record('c', 'c', hot: 0)]);

    final query = Float32List(EmbeddingIndex.dimension)..[0] = 1;
    final hits = index.search(query, excludeItemIds: <String>{'a', 'c'});
    expect(hits.map((hit) => hit.itemId), <String>['b']);
  });

  test('按源文件时间判断增量，旧记录可被替换与清理', () async {
    index.replaceItem('a', <AiVectorRecord>[
      _record('a', 'a', hot: 0, updatedAtMs: 10),
    ]);
    expect(index.isFresh('a', 10), isTrue);
    expect(index.isFresh('a', 11), isFalse);

    index.replaceItem('a', <AiVectorRecord>[
      _record('a-new', 'a', hot: 2, updatedAtMs: 11),
    ]);
    expect(index.recordsForItem('a'), hasLength(1));
    expect(index.recordsForItem('a').single.id, 'a-new');
    expect(index.vectorForItem('a')?[2], 1);
    expect(index.isFresh('a', 11), isTrue);

    index.retainItems(<String>{'b'});
    expect(index.length, 0);
  });

  test('清空后磁盘文件也删除', () async {
    index.replaceItem('a', <AiVectorRecord>[_record('a', 'a', hot: 0)]);
    await index.save();
    expect(File('${temp.path}/manifest.json').existsSync(), isTrue);
    await index.clear();
    expect(index.length, 0);
    expect(File('${temp.path}/manifest.json').existsSync(), isFalse);
    expect(File('${temp.path}/vectors.bin').existsSync(), isFalse);
  });
}
