// 应用的媒体数据模型：MediaKind 枚举 + MediaItem / Album / TrashEntry。
//
// 位置：整个 App 的持久化单元。GalleryRepository 持有内存列表，并把它们
// 序列化进根目录的 index.json；时间线、相册、回收站、查看器读的都是这里
// 的不可变对象。
//
// 取舍：手写 toJson/fromJson 而不用 json_serializable——字段不多，且必须
// 对旧索引做宽松兼容（缺字段给默认值，绝不能让一条脏数据毁掉整份索引）。
import 'package:flutter/foundation.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_data.dart';

/// 媒体类型：图片 / 视频 / 项目束
///
/// 「项目束」是本应用自己的一种复合条目：它本身没有音视频文件，
/// 内部按顺序引用若干张**图片**（子项仍各自保留文件），
/// 对外表现为一条「图片」——可以进相册、收藏、按图片筛选、导出。
enum MediaKind {
  image('image'),
  video('video'),
  bundle('bundle');

  const MediaKind(this.value);

  /// 持久化用的字符串标识，写在 index.json 里。
  ///
  /// 这几个值一旦发布就不能改：老索引存的就是它们，改名会让旧数据全部
  /// 退化成图片。
  final String value;

  /// 从索引里读回来；未知 / 缺失一律当图片。
  ///
  /// 兜底成 image 而不是抛：宁可显示成一张打不开的图片，也别因为一条
  /// 脏数据让整个索引读取失败。
  static MediaKind fromValue(Object? value) => switch (value) {
    'video' => MediaKind.video,
    'bundle' => MediaKind.bundle,
    _ => MediaKind.image,
  };

  /// 界面上显示的类型名。
  ///
  /// 保持中文原样，供既有测试与按字面量取用的地方使用；需要跟随界面
  /// 语言展示时请用 [localizedLabel]（中文下两者完全一致）。
  String get label => switch (this) {
    MediaKind.video => '视频',
    MediaKind.bundle => '项目束',
    MediaKind.image => '图片',
  };

  /// 当前语言下的类型名；数据层没有 BuildContext，走 AppStrings.current。
  String get localizedLabel => switch (this) {
    MediaKind.video => AppStrings.current.dataKindVideo,
    MediaKind.bundle => AppStrings.current.dataKindBundle,
    MediaKind.image => AppStrings.current.dataKindImage,
  };

  bool get isVideo => this == MediaKind.video;

  bool get isBundle => this == MediaKind.bundle;

  /// 类型筛选使用的口径：项目束按图片算（用户要求「筛选时也按图片处理」）。
  ///
  /// 所以「图片」页签也要列出项目束——它对外就是一张图，只有 video 才
  /// 算视频。未知的 key 返回 true，等价于「全部」。
  bool matchesFilter(String key) => switch (key) {
    'video' => isVideo,
    'image' => !isVideo,
    _ => true,
  };
}

/// 应用自己管理的一条媒体记录（文件保存在应用根目录下的 media/ 里）。
///
/// 不可变：任何修改都走 [copyWith] 生成新对象，由仓库整体替换列表后再
/// 通知界面；相等性只比 [id]，这样改过收藏 / 排序的快照仍算同一项，
/// `Set` 与 `contains` 不会把同一项判成两条。
@immutable
class MediaItem {
  const MediaItem({
    required this.id,
    required this.fileName,
    required this.relativePath,
    required this.kind,
    required this.sizeBytes,
    required this.createdAt,
    required this.addedAt,
    this.durationMs = 0,
    this.width = 0,
    this.height = 0,
    this.mimeType = '',
    this.favorite = false,
    this.originId,
    this.sortIndex = 0,
    this.bundleId,
    this.bundleItemIds = const <String>[],
  });

  /// 应用内唯一 ID
  final String id;

  /// 展示用的文件名，例如 `IMG_20240102_101500.jpg`
  final String fileName;

  /// 相对相册根目录的路径，例如 `media/xxxx.jpg`
  final String relativePath;

  /// 媒体类型；为 [MediaKind.bundle] 时本项没有实际文件。
  final MediaKind kind;

  /// 文件字节数，用于统计页与列表副标题。
  final int sizeBytes;

  /// 拍摄时间（导入时取系统拍摄时间，取不到则用导入时间）
  final DateTime createdAt;

  /// 加入本应用的时间
  final DateTime addedAt;

  /// 视频时长（毫秒）；图片与项目束恒为 0。
  final int durationMs;

  /// 像素尺寸；取不到时为 0，界面此时按原始比例布局而不是硬撑一个框。
  final int width;
  final int height;

  /// MIME 类型；旧索引可能为空，读的时候用 [effectiveMimeType] 兜底。
  final String mimeType;

  /// 是否已收藏；改它必须走 [copyWith]，直接改字段在 @immutable 下不允许。
  final bool favorite;

  /// 来源：系统相册里的 media id（用于防止重复导入 / 同步删除）
  final int? originId;

  /// 同一天内的手动排序位次（越小越靠前），由拖动排序写入
  final int sortIndex;

  /// 若本项被装进了某个项目束，这里是那个项目束的 id（子项不出现在时间线里）
  final String? bundleId;

  /// 项目束内部图片的 id（按阅读顺序）；普通条目的这个列表为空
  final List<String> bundleItemIds;

  bool get isVideo => kind == MediaKind.video;

  bool get isBundle => kind == MediaKind.bundle;

  /// 项目束内有几张图片
  int get bundleCount => bundleItemIds.length;

  /// 文件扩展名（小写、不带点）；没有扩展名时按类型兜底。
  ///
  /// 兜底是必要的：早期导入的文件名可能没有后缀，而导出到系统相册时要
  /// 靠扩展名推 MIME。
  String get extension {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) {
      return isVideo ? 'mp4' : 'jpg';
    }
    return fileName.substring(dot + 1).toLowerCase();
  }

  /// 实际使用的 MIME：记录里有就用记录的，没有就按类型猜一个。
  String get effectiveMimeType {
    if (mimeType.isNotEmpty) return mimeType;
    return isVideo ? 'video/mp4' : 'image/jpeg';
  }

  /// 复制一份并替换指定字段。
  ///
  /// 只开放「会变」的字段：id / 时间 / 类型在创建后就不该动，免得调用方
  /// 改出索引与文件对不上的记录。尺寸与时长单独开放：编辑（裁切 / 剪裁）
  /// 会换掉文件内容，这三个字段必须跟新文件一起更新。
  /// [bundleId] 用 [_unset] 哨兵做区分——传 `null` 表示「移出项目束」，
  /// 完全不传才表示「保持原值」，否则没法表达「清空」这个语义。
  MediaItem copyWith({
    String? fileName,
    String? relativePath,
    int? sizeBytes,
    int? width,
    int? height,
    int? durationMs,
    String? mimeType,
    bool? favorite,
    int? sortIndex,
    Object? bundleId = _unset,
    List<String>? bundleItemIds,
  }) {
    return MediaItem(
      id: id,
      fileName: fileName ?? this.fileName,
      relativePath: relativePath ?? this.relativePath,
      kind: kind,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      createdAt: createdAt,
      addedAt: addedAt,
      durationMs: durationMs ?? this.durationMs,
      width: width ?? this.width,
      height: height ?? this.height,
      mimeType: mimeType ?? this.mimeType,
      favorite: favorite ?? this.favorite,
      sortIndex: sortIndex ?? this.sortIndex,
      originId: originId,
      bundleId: identical(bundleId, _unset)
          ? this.bundleId
          : bundleId as String?,
      bundleItemIds: bundleItemIds ?? this.bundleItemIds,
    );
  }

  /// `copyWith(bundleId: ...)` 想传 null（把子项从项目束里放出来）时用它占位
  static const Object _unset = Object();

  /// 序列化为索引里的一条记录。
  ///
  /// 时间存毫秒时间戳而不是 ISO 字符串：解析更快，也没有时区歧义。
  /// [bundleId] / [bundleItemIds] 用 `if` 跳过空值，普通条目能少两个键，
  /// 条目多的时候索引文件能小不少。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'fileName': fileName,
    'relativePath': relativePath,
    'kind': kind.value,
    'sizeBytes': sizeBytes,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'addedAt': addedAt.millisecondsSinceEpoch,
    'durationMs': durationMs,
    'width': width,
    'height': height,
    'mimeType': mimeType,
    'favorite': favorite,
    'sortIndex': sortIndex,
    'originId': originId,
    if (bundleId != null) 'bundleId': bundleId,
    if (bundleItemIds.isNotEmpty) 'bundleItemIds': bundleItemIds,
  };

  /// 从索引恢复；每个字段都有默认值，旧版本索引缺字段也能读出来。
  ///
  /// 数字统一走 `as num?` 再 toInt()：JSON 里的整数可能被解成 double，
  /// 直接 `as int` 会抛 `_TypeError`，一条记录就能让整份索引读失败。
  factory MediaItem.fromJson(Map<String, dynamic> json) {
    final createdAtMs = (json['createdAt'] as num?)?.toInt() ?? 0;
    // 老索引没有 addedAt，退回拍摄时间，排序不会因此乱掉。
    final addedAtMs = (json['addedAt'] as num?)?.toInt() ?? createdAtMs;
    return MediaItem(
      id: json['id'] as String? ?? '',
      fileName:
          json['fileName'] as String? ?? AppStrings.current.dataUntitledName,
      relativePath: json['relativePath'] as String? ?? '',
      kind: MediaKind.fromValue(json['kind']),
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdAtMs),
      addedAt: DateTime.fromMillisecondsSinceEpoch(addedAtMs),
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      mimeType: json['mimeType'] as String? ?? '',
      favorite: json['favorite'] as bool? ?? false,
      originId: (json['originId'] as num?)?.toInt(),
      sortIndex: (json['sortIndex'] as num?)?.toInt() ?? 0,
      bundleId: json['bundleId'] as String?,
      bundleItemIds: <String>[
        for (final id in (json['bundleItemIds'] as List<dynamic>? ?? const []))
          // 丢掉 null / 空串：子项被删后可能留下空洞，留着会让
          // bundleCount 虚高、点开是空白页。
          if (id is String && id.isNotEmpty) id,
      ],
    );
  }

  /// 只按 [id] 判等，配合 [hashCode] 让同一项的不同快照可以互相替换。
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is MediaItem && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// 应用内相册
///
/// 和系统相册目录不同：这里只存 id 列表，重命名 / 换封面都不动文件；
/// 条目被删或移出时由仓库负责把它从各相册里摘掉。
class Album {
  Album({
    required this.id,
    required this.name,
    required this.createdAt,
    List<String>? itemIds,
    this.coverItemId,
  }) : itemIds = itemIds ?? <String>[];

  /// 相册 id，持久化在索引里。
  final String id;

  /// 相册名；可重命名，所以不是 final。
  String name;

  /// 创建时间，作为相册列表的默认排序依据。
  final DateTime createdAt;

  /// 自定义封面（相册内某一项的 id）；为空表示用最新的一项当封面。
  ///
  /// 存 id 而不是缓存图片路径：条目被删或移出相册时只需判空，不用清理
  /// 任何缓存文件。
  String? coverItemId;

  /// 相册内媒体 ID（按加入顺序，新的在前）。
  ///
  /// 只存 id，媒体本体留在仓库的 items 里——同一份数据存两处迟早会不
  /// 一致，删条目时也不好同步。
  final List<String> itemIds;

  /// 相册内条目数；直接读列表长度，不额外维护计数器。
  int get count => itemIds.length;

  /// 序列化；itemIds 直接存字符串数组（相册通常只有几十项，不做压缩）。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'itemIds': itemIds,
    'coverItemId': coverItemId,
  };

  /// 从索引恢复；缺名字时给「相册」而不是空串，列表里不至于出现空白行。
  factory Album.fromJson(Map<String, dynamic> json) {
    return Album(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? AppStrings.current.dataDefaultAlbumName,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (json['createdAt'] as num?)?.toInt() ?? 0,
      ),
      // toString() 兜一层：旧索引里 id 有可能是数字。
      itemIds: (json['itemIds'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => e.toString())
          .toList(),
      coverItemId: json['coverItemId'] as String?,
    );
  }

  /// 相册同样只按 [id] 判等。
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is Album && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// 「最近删除」中的一项：媒体本身 + 进入回收站的时间。
///
/// 回收站不是给记录打个软删除标记：条目移进来时文件已经被搬到 trash/
/// 目录，所以这里要把 [MediaItem] 整份内嵌下来，光存 id 的话主索引里
/// 已经没有这条记录了。
class TrashEntry {
  const TrashEntry({
    required this.item,
    required this.deletedAt,
    this.albumIds = const <String>[],
  });

  /// 被删除的媒体记录（文件此时在 trash/ 里）。
  final MediaItem item;

  /// 进入回收站的时间，[daysLeft] 与 [expired] 都以它为基准。
  final DateTime deletedAt;

  /// 删除时这项所在的相册（恢复时放回原相册）。
  ///
  /// 一起备份是必要的：删条目时已把它从各相册摘掉，不记下来恢复后就
  /// 找不回原来的归类了。
  final List<String> albumIds;

  /// 距离自动清理还剩多少天（[retention] 保留期）。
  ///
  /// 用小时整除 24 而不是 `inDays`：剩余不足一天也要显示「0 天」，
  /// 已经过期的（负数）统一夹到 0，界面上不会出现「-1 天」。
  int get daysLeft {
    final remaining =
        TrashEntry.retention - DateTime.now().difference(deletedAt);
    final days = remaining.inHours ~/ 24;
    return days < 0 ? 0 : days;
  }

  /// 是否已过保留期；仓库在启动、删除、恢复时据此清文件。
  bool get expired =>
      DateTime.now().difference(deletedAt) >= TrashEntry.retention;

  /// 保留期 30 天。
  ///
  /// 30 天是同类相册应用里最常见的时限：给用户足够的反悔时间，又不至于
  /// 让回收站长期占着磁盘。改这个值时设置页文案与仓库清理会一起生效。
  static const Duration retention = Duration(days: 30);

  /// 序列化；条目整份内嵌（原始 JSON 里是个嵌套对象）。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'item': item.toJson(),
    'deletedAt': deletedAt.millisecondsSinceEpoch,
    if (albumIds.isNotEmpty) 'albumIds': albumIds,
  };

  /// 从索引恢复；条目缺失时给一个空壳，别让整份回收站读不出来。
  factory TrashEntry.fromJson(Map<String, dynamic> json) {
    return TrashEntry(
      item: MediaItem.fromJson(
        (json['item'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{},
      ),
      deletedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['deletedAt'] as num?)?.toInt() ?? 0,
      ),
      albumIds:
          (json['albumIds'] as List?)?.map((e) => e.toString()).toList() ??
          const <String>[],
    );
  }
}
