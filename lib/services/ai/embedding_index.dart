// 语义索引的本地存储：每条媒体对应一条或多条归一化向量。
//
// 取舍：向量写二进制、元数据写 JSON manifest，而不是把 float 数组塞进
// index.json（后者会被仓库整体重写）。维度固定 256：EmbeddingGemma 2
// 原生输出 768 维，截断到 256 后重新归一化，检索质量接近无损，存储只有
// 三分之一。读写都带版本与维度校验，换模型或换维度时直接丢弃旧索引。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 一条向量来自哪种媒体。
enum AiVectorKind {
  /// 图片 / 项目束封面
  image,

  /// 视频关键帧
  videoFrame,

  /// 视频音轨（m4a）
  audio,
}

/// 一条索引记录。
class AiVectorRecord {
  const AiVectorRecord({
    required this.id,
    required this.itemId,
    required this.kind,
    required this.vector,
    required this.updatedAtMs,
    this.frameMs,
  });

  /// 同一条媒体可能有多条记录（视频帧、音轨），用 id 区分。
  final String id;

  /// 仓库里的媒体 id；检索结果按它去重。
  final String itemId;

  final AiVectorKind kind;

  /// L2 归一化后的向量，长度等于 [EmbeddingIndex.dimension]。
  final Float32List vector;

  /// 源文件修改时间（毫秒）；增量索引据此判断是否需要重算。
  final int updatedAtMs;

  /// 视频帧对应的时间点；图片 / 音轨为空。
  final int? frameMs;

  Map<String, Object?> toJson(int offset) => <String, Object?>{
    'id': id,
    'itemId': itemId,
    'kind': kind.name,
    'updatedAtMs': updatedAtMs,
    if (frameMs != null) 'frameMs': frameMs,
    'offset': offset,
  };

  static AiVectorRecord? fromJson(
    Map<String, Object?> json,
    Float32List vector,
  ) {
    final id = json['id'];
    final itemId = json['itemId'];
    final kindName = json['kind'];
    if (id is! String || itemId is! String || kindName is! String) return null;
    final kind = AiVectorKind.values
        .where((value) => value.name == kindName)
        .firstOrNull;
    if (kind == null) return null;
    return AiVectorRecord(
      id: id,
      itemId: itemId,
      kind: kind,
      vector: vector,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      frameMs: (json['frameMs'] as num?)?.toInt(),
    );
  }
}

/// 一条检索命中：媒体 id + 最高相似度。
class AiSearchHit {
  const AiSearchHit(this.itemId, this.score);

  final String itemId;
  final double score;
}

/// 把向量与 manifest 落在一个独立目录里。
class EmbeddingIndex {
  EmbeddingIndex(this.directory);

  /// 存 768 维模型输出的前 256 维。
  ///
  /// MRL 截断后必须重新归一化，否则点积不再是余弦相似度。
  static const int dimension = 256;

  static const int _version = 1;

  final Directory directory;

  final Map<String, AiVectorRecord> _records = <String, AiVectorRecord>{};

  int get length => _records.length;

  Iterable<AiVectorRecord> get records => _records.values;

  File get _manifestFile => File('${directory.path}/manifest.json');

  File get _vectorsFile => File('${directory.path}/vectors.bin');

  /// 读取已有索引；文件缺失、版本或维度不符时当作空索引。
  Future<void> load() async {
    _records.clear();
    if (!await _manifestFile.exists() || !await _vectorsFile.exists()) return;
    try {
      final manifest = jsonDecode(await _manifestFile.readAsString());
      if (manifest is! Map<String, Object?>) return;
      if (manifest['version'] != _version || manifest['dim'] != dimension) {
        return;
      }
      final rawRecords = manifest['records'];
      if (rawRecords is! List) return;
      final bytes = await _vectorsFile.readAsBytes();
      final data = ByteData.sublistView(bytes);
      final recordBytes = dimension * 4;
      for (final raw in rawRecords) {
        if (raw is! Map<String, Object?>) continue;
        final offset = (raw['offset'] as num?)?.toInt();
        if (offset == null ||
            offset < 0 ||
            offset * recordBytes + recordBytes > bytes.length) {
          continue;
        }
        final vector = Float32List(dimension);
        for (var i = 0; i < dimension; i++) {
          vector[i] = data.getFloat32(
            offset * recordBytes + i * 4,
            Endian.little,
          );
        }
        final record = AiVectorRecord.fromJson(raw, vector);
        if (record != null) _records[record.id] = record;
      }
    } catch (_) {
      // 索引坏了不阻塞主流程：当作空索引，下次索引会重建。
      _records.clear();
    }
  }

  /// 整份写盘。调用方控制频率，避免索引过程中反复重写。
  Future<void> save() async {
    await directory.create(recursive: true);
    final builder = BytesBuilder(copy: false);
    final entries = <Map<String, Object?>>[];
    var offset = 0;
    for (final record in _records.values) {
      final data = ByteData(record.vector.length * 4);
      for (var i = 0; i < record.vector.length; i++) {
        data.setFloat32(i * 4, record.vector[i], Endian.little);
      }
      builder.add(data.buffer.asUint8List());
      entries.add(record.toJson(offset));
      offset++;
    }
    await _vectorsFile.writeAsBytes(builder.takeBytes(), flush: true);
    await _manifestFile.writeAsString(
      jsonEncode(<String, Object?>{
        'version': _version,
        'dim': dimension,
        'records': entries,
      }),
      flush: true,
    );
  }

  /// 清空内存与磁盘。
  Future<void> clear() async {
    _records.clear();
    if (await _manifestFile.exists()) await _manifestFile.delete();
    if (await _vectorsFile.exists()) await _vectorsFile.delete();
  }

  /// 某条媒体是否已经有指定版本（源文件修改时间）的记录。
  bool isFresh(String itemId, int updatedAtMs) {
    for (final record in _records.values) {
      if (record.itemId == itemId && record.updatedAtMs == updatedAtMs) {
        return true;
      }
    }
    return false;
  }

  /// 用一批新记录替换这条媒体的全部旧记录（视频帧数量可能变化）。
  void replaceItem(String itemId, List<AiVectorRecord> records) {
    _records.removeWhere((_, record) => record.itemId == itemId);
    for (final record in records) {
      _records[record.id] = record;
    }
  }

  /// 删除一条媒体的全部记录（媒体已从仓库删除时用）。
  void removeItem(String itemId) {
    _records.removeWhere((_, record) => record.itemId == itemId);
  }

  /// 删掉仓库里已经不存在或不该再索引的媒体的记录。
  void retainItems(Set<String> itemIds) {
    _records.removeWhere((_, record) => !itemIds.contains(record.itemId));
  }

  /// 某条媒体的全部记录（调试 / 测试与后续去重用）。
  List<AiVectorRecord> recordsForItem(String itemId) => <AiVectorRecord>[
    for (final record in _records.values)
      if (record.itemId == itemId) record,
  ];

  /// 取某条媒体的代表向量：优先图片，其次视频帧，最后音轨。
  Float32List? vectorForItem(String itemId) {
    AiVectorRecord? best;
    for (final record in _records.values) {
      if (record.itemId != itemId) continue;
      if (best == null || _kindRank(record.kind) < _kindRank(best.kind)) {
        best = record;
      }
    }
    return best?.vector;
  }

  /// 一次扫描取全库的代表向量：口径与 [vectorForItem] 相同。
  ///
  /// 多向量检索（相册找相似）要对几百条候选逐个取值，逐条调
  /// [vectorForItem] 会反复扫全表；这里 O(记录数) 建一份 map 复用。
  Map<String, Float32List> representativeVectors() {
    final vectors = <String, Float32List>{};
    final ranks = <String, int>{};
    for (final record in _records.values) {
      final rank = _kindRank(record.kind);
      final previous = ranks[record.itemId];
      if (previous == null || rank < previous) {
        vectors[record.itemId] = record.vector;
        ranks[record.itemId] = rank;
      }
    }
    return vectors;
  }

  /// 余弦相似度检索；同一媒体多条记录只保留最高分。
  ///
  /// [excludeItemIds] 用于排除一整组媒体（例如相册自身成员）；与单个
  /// [excludeItemId] 同时传入时取并集。
  List<AiSearchHit> search(
    Float32List query, {
    Set<AiVectorKind>? kinds,
    Set<String>? itemIds,
    String? excludeItemId,
    Set<String>? excludeItemIds,
    int limit = 60,
  }) {
    final best = <String, double>{};
    for (final record in _records.values) {
      if (kinds != null && !kinds.contains(record.kind)) continue;
      if (itemIds != null && !itemIds.contains(record.itemId)) continue;
      if (excludeItemId != null && record.itemId == excludeItemId) continue;
      if (excludeItemIds != null && excludeItemIds.contains(record.itemId)) {
        continue;
      }
      final score = _dot(query, record.vector);
      final previous = best[record.itemId];
      if (previous == null || score > previous) best[record.itemId] = score;
    }
    final hits = <AiSearchHit>[
      for (final entry in best.entries) AiSearchHit(entry.key, entry.value),
    ]..sort((a, b) => b.score.compareTo(a.score));
    return hits.length > limit ? hits.sublist(0, limit) : hits;
  }

  static int _kindRank(AiVectorKind kind) => switch (kind) {
    AiVectorKind.image => 0,
    AiVectorKind.videoFrame => 1,
    AiVectorKind.audio => 2,
  };

  static double _dot(Float32List a, Float32List b) {
    var sum = 0.0;
    final length = a.length < b.length ? a.length : b.length;
    for (var i = 0; i < length; i++) {
      sum += a[i] * b[i];
    }
    return sum;
  }
}
