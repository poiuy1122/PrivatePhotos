// 系统相册（MediaStore）的数据模型：SystemAsset / SystemBucket，以及读取
// 权限枚举 GalleryPermission 和它们的 map 解析。
//
// 位置：native_gallery.dart 把通道返回的 List<Map> 交给这里的 fromMap；
// 系统相册页用它渲染列表与相册分组，导入流程再拿 id / uri 去取缩略图、
// 复制文件。
//
// 取舍：字段全部非空并给默认值（id=0、时间=epoch、字符串=''），因为原生
// 侧读到异常的 MediaStore 行时会给 null；这样 UI 不用逐字段判空，脏数据
// 由调用方按 id==0 统一过滤。
import '../l10n/app_strings.dart';
import '../l10n/strings_data.dart';
import 'media_item.dart';

/// 系统相册（MediaStore）里的一条媒体，只读。
///
/// 这是「别人家的数据」：字段由原生查询决定，应用既不能改也不该缓存太久；
/// 导入时复制到自己的目录后，后续就都用 [MediaItem] 了。
class SystemAsset {
  const SystemAsset({
    required this.id,
    required this.kind,
    required this.uri,
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
    required this.dateAdded,
    required this.dateTaken,
    required this.durationMs,
    required this.width,
    required this.height,
    required this.bucketId,
    required this.bucketName,
  });

  /// MediaStore 的 `_ID`。
  ///
  /// 单独的 id 不唯一：图片与视频各自从 1 开始编号，两个集合里的 id 会
  /// 撞号，所以选择态必须配合 [kind] 一起当 key（见 [selectionKey]）。
  final int id;

  /// 类型；系统侧只有图片 / 视频，不会出现 bundle。
  final MediaKind kind;

  /// content:// uri，原生侧取缩略图 / 复制文件时用。
  final String uri;

  /// 文件名（MediaStore 的 DISPLAY_NAME）。
  final String name;

  final String mimeType;

  /// 文件字节数；部分媒体（如云同步占位）可能为 0。
  final int sizeBytes;

  /// 加入系统相册的时间
  final DateTime dateAdded;

  /// 拍摄时间；取不到时为 [DateTime.fromMillisecondsSinceEpoch] 的 0
  final DateTime dateTaken;

  /// 视频时长（毫秒）；图片恒为 0。
  final int durationMs;

  /// 像素尺寸；没有 EXIF 的图片（截图、下载图）可能为 0。
  final int width;
  final int height;

  /// 所属相册目录的 id（MediaStore 的 BUCKET_ID），查该目录时回传。
  final int bucketId;

  /// 相册目录名，通常是文件夹名（如 Camera、Weixin）。
  final String bucketName;

  bool get isVideo => kind == MediaKind.video;

  /// 优先使用拍摄时间。
  ///
  /// 截图和下载图常常没有拍摄时间（dateTaken 为 0），这时退回「加入系统
  /// 相册的时间」，否则它们会全部堆到 1970 年去。
  DateTime get capturedAt =>
      dateTaken.millisecondsSinceEpoch > 0 ? dateTaken : dateAdded;

  /// 选择态用的复合 key：图片和视频的 id 是两套，必须带类型前缀。
  String get selectionKey => '${kind.value}_$id';

  /// 解析原生 map；所有字段都容错，缺了就用默认值。
  factory SystemAsset.fromMap(Object? raw) {
    // 通道解出来的是 Map<Object?, Object?>，先 cast 一次再按 key 取值。
    final map = (raw as Map).cast<Object?, Object?>();
    // 两个小工具：数值 / 字符串各一个，省掉每行重复的判空与强转。
    int asInt(String key) => (map[key] as num?)?.toInt() ?? 0;
    String asString(String key) => (map[key] ?? '').toString();
    return SystemAsset(
      id: asInt('id'),
      kind: MediaKind.fromValue(map['type']),
      uri: asString('uri'),
      name: asString('name'),
      mimeType: asString('mimeType'),
      sizeBytes: asInt('size'),
      dateAdded: DateTime.fromMillisecondsSinceEpoch(asInt('dateAdded')),
      dateTaken: DateTime.fromMillisecondsSinceEpoch(asInt('dateTaken')),
      durationMs: asInt('durationMs'),
      width: asInt('width'),
      height: asInt('height'),
      bucketId: asInt('bucketId'),
      bucketName: asString('bucketName'),
    );
  }
}

/// 系统相册分组（系统里的「相册」目录）。
///
/// 和 [Album] 的区别：这是 MediaStore 按 BUCKET 聚合出来的只读目录，
/// 用户不能在应用里改名、增删，只能整体导入或按它筛选。
class SystemBucket {
  const SystemBucket({
    required this.bucketId,
    required this.name,
    required this.count,
    required this.covers,
  });

  /// BUCKET_ID；查询该目录的媒体时回传给 queryMedia。
  final int bucketId;

  /// 目录名；原生侧取不到时给「系统相册」，避免列表出现空白标题。
  final String name;

  /// 该目录内的媒体总数，不是 [covers] 的长度。
  final int count;

  /// 封面候选（该分组最新的 4 条媒体）。
  ///
  /// 为什么是 4：分组卡片最多拼 4 宫格封面，多查了也用不上，反而拖慢
  /// 一次要列几十个分组的首屏。
  final List<SystemAsset> covers;

  /// 解析原生 map。
  factory SystemBucket.fromMap(Object? raw) {
    final map = (raw as Map).cast<Object?, Object?>();
    // 封面只带回 id / type / uri，没有名称、大小、时间：下面补零占位，
    // 让 SystemAsset 的非空字段成立（封面本来也不需要这些）。
    final coversRaw = map['covers'] as List<dynamic>? ?? const <dynamic>[];
    return SystemBucket(
      bucketId: (map['bucketId'] as num?)?.toInt() ?? 0,
      name: (map['bucketName'] ?? AppStrings.current.dataDefaultSystemAlbumName)
          .toString(),
      count: (map['count'] as num?)?.toInt() ?? 0,
      covers: coversRaw
          .map(
            (c) => SystemAsset.fromMap(<String, Object?>{
              // 先铺原生给的键，再用默认值补齐；同名键后面覆盖前面，
              // 所以顺序不能调过来。
              ...(c as Map).cast<String, Object?>(),
              'name': '',
              'mimeType': '',
              'size': 0,
              'dateAdded': 0,
              'dateTaken': 0,
              'durationMs': 0,
              'width': 0,
              'height': 0,
              'bucketId': map['bucketId'],
              'bucketName': map['bucketName'],
            }),
          )
          .toList(),
    );
  }
}

/// 系统相册读取权限状态。
///
/// 三态而不是 bool：Android 14+ 的「仅选中的照片」既不是全有也不是全无，
/// 界面要据此提示「只能看到你选中的部分」，也不能当成未授权去挡页面。
enum GalleryPermission {
  /// 可以读取所有图片和视频。
  full,

  /// Android 14+ 用户只授权了「部分照片」。
  partial,

  /// 未授权（含用户点了「不允许」）。
  denied;

  /// 从原生字符串解析；未知值按未授权处理（失败关闭）。
  static GalleryPermission fromValue(Object? value) {
    switch (value) {
      case 'full':
        return GalleryPermission.full;
      case 'partial':
        return GalleryPermission.partial;
      default:
        return GalleryPermission.denied;
    }
  }

  /// 能不能读到东西（full 或 partial 都算能读）。
  bool get canRead => this != GalleryPermission.denied;
}
