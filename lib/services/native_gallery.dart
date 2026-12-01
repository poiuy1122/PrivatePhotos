// 系统相册能力的 Flutter 侧封装：把原生通道上的 MethodChannel 调用
// 收成一个可注入的服务类。
//
// 位置：app.dart 用 Provider 注入；GalleryRepository 负责文件与索引，
// MediaStore 查询 / 缩略图 / 导入导出都由它下到原生侧执行。系统相册
// 页与查看器也会直接用它取缩略图。
//
// 取舍：非 Android（含 Web）一律返回中性值而不抛异常；可恢复的失败
// catch PlatformException 后降级为空结果，导入/导出失败才向上抛。
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_data.dart';
import '../models/media_item.dart';
import '../models/system_asset.dart';

/// 应用媒体目录的存储信息（原生侧算好后回传的只读快照）。
///
/// 根目录约定为 `/storage/emulated/0/PrivatePhotos`：放在公共目录里，
/// 卸载重装后用户的照片还在；代价是写入需要「所有文件访问」权限。因此
/// [writable]（现在能不能写）与 [allFilesAccess]（权限给没给）要分开看。
class StorageInfo {
  const StorageInfo({
    required this.publicRoot,
    required this.privateRoot,
    required this.writable,
    required this.allFilesAccess,
  });

  /// 公共目录绝对路径，例如 `/storage/emulated/0/PrivatePhotos`。
  ///
  /// 为空表示设备上不存在这个目录（或原生侧没算出来），此时只能退回私有
  /// 目录，见仓库 load() 里的目录选择逻辑。
  final String publicRoot;

  /// 旧版本的私有目录，仅作为迁移来源。
  ///
  /// 老版本把媒体存在应用私有目录里，升级后要搬到公共目录，否则用户
  /// 卸载重装就丢照片；这个字段只在迁移时用得到。
  final String privateRoot;

  /// 现在是否真的能往 [publicRoot] 写文件。
  final bool writable;

  /// 是否已授予「所有文件访问」（MANAGE_EXTERNAL_STORAGE）权限。
  ///
  /// 和 [writable] 分开：权限刚给但目录还没建好时，writable 也可能是
  /// false。只有「有公共目录却写不进去」才该提示用户去授权。
  final bool allFilesAccess;

  /// 非 Android、通道异常或字段缺失时使用的空值。
  ///
  /// 全是空串 / false：调用方按「没有公共目录、没有权限」统一处理，
  /// 不用到处判 null。
  static const StorageInfo empty = StorageInfo(
    publicRoot: '',
    privateRoot: '',
    writable: false,
    allFilesAccess: false,
  );

  /// 解析原生 map；缺失字段按「空 / 不可写」处理，不抛异常。
  factory StorageInfo.fromMap(Object? raw) {
    // 通道解码出来的类型不保证是 Map<String, dynamic>，先挡一层再读。
    if (raw is! Map) return empty;
    // 路径统一 toString()：原生侧可能给 null 或非 String 的 CharSequence。
    String read(String key) => raw[key]?.toString() ?? '';
    return StorageInfo(
      publicRoot: read('publicRoot'),
      privateRoot: read('privateRoot'),
      // 用 `== true` 而不是 `as bool`：键缺失时是 null，强转会直接抛。
      writable: raw['writable'] == true,
      allFilesAccess: raw['allFilesAccess'] == true,
    );
  }
}

/// 一条批量预生成结果：原图路径 → 缓存中的缩略图文件路径。
///
/// 只给 [NativeGallery.prewarmImageThumbnails] 用；生成失败的图片不会出现
/// 在结果里，下一次预生成会再试。
class ImageThumbnailResult {
  const ImageThumbnailResult({required this.path, required this.thumbnail});

  /// 原图绝对路径；同时是 Flutter 侧缩略图缓存键的一部分。
  final String path;

  /// `cache/thumbs/` 下的小尺寸 JPEG 路径，可直接交给 `Image.file`。
  final String thumbnail;
}

/// 与 Android 原生 `gallery/native` 通道的封装。
///
/// 所有系统相册（MediaStore）相关能力都在原生侧实现：
/// 查询 / 缩略图 / 复制到应用目录 / 导出到系统相册 / 请求删除系统媒体。
///
/// 返回值约定：查询类方法失败时返回空集合 / null，让界面走空态；
/// [copyAsset]、[exportToGallery]、[deleteSystemMedia] 失败时抛异常，
/// 由调用方决定提示文案（这类失败用户必须知道）。
class NativeGallery {
  const NativeGallery();

  /// 通道名必须与 Android 侧注册的一致（`gallery/native`），改名要两边
  /// 同时改，否则所有调用都会变成 MissingPluginException。
  static const MethodChannel channel = MethodChannel('gallery/native');

  /// 仅 Android 走原生实现。
  ///
  /// 必须先判 `kIsWeb`：Web 上访问 `Platform` 本身就会抛异常，顺序不能反。
  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  /// 原生侧提供的应用目录（键为 `documents` / `cache` 等）。
  ///
  /// 这里不兜异常：调用方（仓库的 load）已经 catch 并退回临时目录，
  /// 重复吞异常只会掩盖「原生没注册通道」这种真正的配置错误。
  Future<Map<String, String>> paths() async {
    if (!isSupported) return const <String, String>{};
    final raw = await channel.invokeMapMethod<String, String>('getPaths');
    return raw ?? const <String, String>{};
  }

  /// 公共/私有媒体目录信息。
  ///
  /// 失败时返回 [StorageInfo.empty]，让仓库退回私有目录继续跑——存储
  /// 探测失败不该阻止应用启动。
  Future<StorageInfo> storageInfo() async {
    if (!isSupported) return StorageInfo.empty;
    try {
      final raw = await channel.invokeMapMethod<String, Object?>('storageInfo');
      return StorageInfo.fromMap(raw);
    } on PlatformException catch (error) {
      debugPrint('storageInfo failed: $error');
      return StorageInfo.empty;
    }
  }

  /// 设置窗口亮度（0–1）；传负数表示恢复系统默认亮度。
  ///
  /// 只影响本应用窗口，不改系统设置，退出即恢复；失败仅打日志，因为
  /// 亮度是加分项而不是关键路径。
  Future<void> setBrightness(double value) async {
    if (!isSupported) return;
    try {
      await channel.invokeMethod<bool>('setBrightness', {'value': value});
    } on PlatformException catch (error) {
      debugPrint('setBrightness failed: $error');
    }
  }

  /// 设置媒体音量（0–1）。
  ///
  /// 原生侧调的是 AudioManager 的媒体流，用户按音量键会立刻覆盖它，
  /// 所以这里不需要（也无法）做持久化。
  Future<void> setVolume(double value) async {
    if (!isSupported) return;
    try {
      await channel.invokeMethod<bool>('setVolume', {'value': value});
    } on PlatformException catch (error) {
      debugPrint('setVolume failed: $error');
    }
  }

  /// 跳转到系统的「所有文件访问权限」设置页（用户手动开启后返回）。
  ///
  /// 只是跳转、不返回结果：Android 6+ 不提供直接申请的接口，必须由用户
  /// 在设置页手动打开，回来后调用方再查 [storageInfo] 判断是否生效。
  Future<void> requestAllFilesAccess() async {
    if (!isSupported) return;
    try {
      await channel.invokeMethod<bool>('requestAllFilesAccess');
    } on PlatformException catch (error) {
      debugPrint('requestAllFilesAccess failed: $error');
    }
  }

  /// 查询系统相册读取权限（不弹框）。
  ///
  /// 非 Android 返回 [GalleryPermission.full]，避免上层到处写平台判断；
  /// 通道异常按「未授权」处理，宁可引导用户授权也不要显示空列表。
  Future<GalleryPermission> permissionStatus() async {
    if (!isSupported) return GalleryPermission.full;
    try {
      final value = await channel.invokeMethod<String>('permissionStatus');
      return GalleryPermission.fromValue(value);
    } on PlatformException {
      return GalleryPermission.denied;
    }
  }

  /// 弹系统授权框请求相册读取权限（Android 13+ 是 READ_MEDIA_*）。
  ///
  /// Android 14+ 用户可能只选「部分照片」，此时返回 partial——界面要提示
  /// 「只看到部分内容」，而不是当成完全没权限。
  Future<GalleryPermission> requestPermission() async {
    if (!isSupported) return GalleryPermission.full;
    try {
      final value = await channel.invokeMethod<String>('requestPermission');
      return GalleryPermission.fromValue(value);
    } on PlatformException {
      return GalleryPermission.denied;
    }
  }

  /// 分页查询系统媒体，按时间倒序。
  ///
  /// [limit] 为 0 表示不分页（一次拿全）；[offset] 用于翻页；
  /// [bucketId] 非空时只查该相册目录。结果会过滤掉 `id == 0` 的脏数据：
  /// 原生侧遇到读不到的行会给占位值，混进列表就成了点不开的空格子。
  Future<List<SystemAsset>> queryMedia({
    String type = 'all',
    int? bucketId,
    int limit = 0,
    int offset = 0,
  }) async {
    if (!isSupported) return const <SystemAsset>[];
    try {
      final raw = await channel.invokeListMethod<Object?>('queryMedia', {
        'type': type,
        'bucketId': bucketId,
        'limit': limit,
        'offset': offset,
      });
      return (raw ?? const <Object?>[])
          .map(SystemAsset.fromMap)
          .where((asset) => asset.id != 0)
          .toList();
    } on PlatformException catch (error) {
      debugPrint('queryMedia failed: $error');
      return const <SystemAsset>[];
    }
  }

  /// 查询系统相册的目录分组（带封面候选），用于系统相册页的相册页签。
  Future<List<SystemBucket>> queryBuckets() async {
    if (!isSupported) return const <SystemBucket>[];
    try {
      final raw = await channel.invokeListMethod<Object?>('queryBuckets');
      return (raw ?? const <Object?>[]).map(SystemBucket.fromMap).toList();
    } on PlatformException catch (error) {
      debugPrint('queryBuckets failed: $error');
      return const <SystemBucket>[];
    }
  }

  /// 系统媒体缩略图缓存文件路径。
  ///
  /// [pixels] 是请求的边长（像素），默认 256：网格最密时一格约 1/4 屏宽，
  /// 这个尺寸够清晰又不至于让原生侧生成大图。返回的是缓存文件路径，可以
  /// 直接交给 `Image.file`，省掉一次内存解码。
  Future<String?> thumbnail({
    required int id,
    required MediaKind kind,
    int pixels = 256,
  }) async {
    if (!isSupported) return null;
    try {
      return await channel.invokeMethod<String>('thumbnail', {
        'id': id,
        'type': kind.value,
        'pixels': pixels,
      });
    } on PlatformException catch (error) {
      debugPrint('thumbnail failed: $error');
      return null;
    }
  }

  /// 从视频文件抽帧（作为视频封面）。
  ///
  /// [timeMs] 取 0 即首帧，往往是黑场或纯色，所以调用方通常会传一个偏移；
  /// [pixels] 默认 320，比系统缩略图略大，因为查看器封面会等比放大。
  Future<String?> videoThumbnail({
    required String path,
    int timeMs = 0,
    int pixels = 320,
  }) async {
    if (!isSupported) return null;
    try {
      return await channel.invokeMethod<String>('videoThumbnail', {
        'path': path,
        'timeMs': timeMs,
        'pixels': pixels,
      });
    } on PlatformException catch (error) {
      debugPrint('videoThumbnail failed: $error');
      return null;
    }
  }

  /// 应用内图片的网格缩略图缓存文件路径。
  ///
  /// 原生侧按「路径 + 文件长度 + 修改时间 + 像素」命名，文件已存在时直接
  /// 返回路径，不重复解码。返回 null 表示图片读不出来（损坏 / 不支持的
  /// 格式），调用方继续用原图兜底即可。
  Future<String?> imageThumbnail({
    required String path,
    int pixels = 480,
  }) async {
    if (!isSupported) return null;
    try {
      return await channel.invokeMethod<String>('imageThumbnail', {
        'path': path,
        'pixels': pixels,
      });
    } on PlatformException catch (error) {
      debugPrint('imageThumbnail failed: $error');
      return null;
    }
  }

  /// 批量预生成应用内图片的缩略图。
  ///
  /// 原生侧在后台线程串行解码，线程优先级降到 BACKGROUND；返回成功生成的
  /// 结果列表（失败的跳过）。一次调用不要传太多路径：调用方按小批量分片，
  /// 既能让预生成任务及时让位，也避免单次平台通道消息过大。
  Future<List<ImageThumbnailResult>> prewarmImageThumbnails({
    required List<String> paths,
    int pixels = 480,
  }) async {
    if (!isSupported || paths.isEmpty) return const <ImageThumbnailResult>[];
    try {
      final raw = await channel.invokeListMethod<Object?>(
        'prewarmImageThumbnails',
        {'paths': paths, 'pixels': pixels},
      );
      final results = <ImageThumbnailResult>[];
      for (final entry in raw ?? const <Object?>[]) {
        if (entry is! Map) continue;
        final path = entry['path']?.toString() ?? '';
        final thumbnail = entry['thumb']?.toString() ?? '';
        if (path.isEmpty || thumbnail.isEmpty) continue;
        results.add(ImageThumbnailResult(path: path, thumbnail: thumbnail));
      }
      return results;
    } on PlatformException catch (error) {
      debugPrint('prewarmImageThumbnails failed: $error');
      return const <ImageThumbnailResult>[];
    }
  }

  /// 把视频音轨导出成 m4a，供 EmbeddingGemma 2 做音频向量。
  ///
  /// [maxDurationMs] 限制只取开头一段，长视频不做整段解码；返回导出后的
  /// 临时文件路径，视频没有音轨或提取失败时返回 null。
  Future<String?> extractAudio({
    required String path,
    required String destPath,
    int maxDurationMs = 60000,
  }) async {
    if (!isSupported) return null;
    try {
      return await channel.invokeMethod<String>('extractAudio', {
        'path': path,
        'destPath': destPath,
        'maxDurationMs': maxDurationMs,
      });
    } on PlatformException catch (error) {
      debugPrint('extractAudio failed: $error');
      return null;
    }
  }

  /// 用 Android 原生（Media3 Transformer）导出「画面裁切 + 时间剪裁」后的视频。
  ///
  /// [cropLeft] / [cropRight] / [cropBottom] / [cropTop] 是归一化设备坐标
  /// （-1..1，整帧对应 -1..1），与 Media3 的 `Crop` 构造参数一一对应；
  /// 传 -1/1/-1/1 表示不裁画面。时间范围单位毫秒，传 0 与完整时长表示不剪。
  ///
  /// 不 catch 异常：导出失败（编码器不支持、磁盘满等）必须让编辑页知道，
  /// 不能悄悄返回成功让用户以为文件已经替换。
  Future<void> editVideo({
    required String sourcePath,
    required String destPath,
    required double cropLeft,
    required double cropRight,
    required double cropBottom,
    required double cropTop,
    required int trimStartMs,
    required int trimEndMs,
  }) async {
    if (!isSupported) {
      throw UnsupportedError(AppStrings.current.dataNativeVideoEditAndroidOnly);
    }
    await channel.invokeMethod<Object?>('editVideo', <String, Object?>{
      'sourcePath': sourcePath,
      'destPath': destPath,
      'cropLeft': cropLeft,
      'cropRight': cropRight,
      'cropBottom': cropBottom,
      'cropTop': cropTop,
      'trimStartMs': trimStartMs,
      'trimEndMs': trimEndMs,
    });
  }

  /// 打开系统文件选择器，把选中的文件复制到 [destPath]。
  ///
  /// 用于设置页「从文件导入 EmbeddingGemma 模型」。用户取消返回 null。
  Future<String?> pickModelFile({required String destPath}) async {
    if (!isSupported) return null;
    try {
      return await channel.invokeMethod<String>('pickModelFile', {
        'destPath': destPath,
      });
    } on PlatformException catch (error) {
      debugPrint('pickModelFile failed: $error');
      return null;
    }
  }

  /// 读取媒体元数据：durationMs / width / height / mimeType。
  ///
  /// 用本地文件路径而不是 content:// uri：导入后文件已经在应用目录里，
  /// 走路径不需要再申请 uri 权限。失败返回空 map，调用方按 0 处理。
  Future<Map<String, dynamic>> metadata(String path) async {
    if (!isSupported) return const <String, dynamic>{};
    try {
      final raw = await channel.invokeMapMethod<String, dynamic>(
        'mediaMetadata',
        {'path': path},
      );
      return raw ?? const <String, dynamic>{};
    } on PlatformException catch (error) {
      debugPrint('mediaMetadata failed: $error');
      return const <String, dynamic>{};
    }
  }

  /// 用系统相册已有的缩略图，给应用内视频预置封面缓存。
  ///
  /// 刚导入的视频如果等网格现抽帧，一屏好几个就会明显卡顿；系统那边其实
  /// 早就缓存过缩略图，直接取过来存成封面几乎零成本。
  ///
  /// [pixels] 384 略大于网格用的 320，给查看器全屏留出余量。
  Future<String?> seedVideoPoster({
    required int sourceId,
    required String path,
    int pixels = 384,
  }) async {
    if (!isSupported) return null;
    try {
      return await channel.invokeMethod<String>('seedVideoPoster', {
        'id': sourceId,
        'path': path,
        'pixels': pixels,
      });
    } on PlatformException catch (error) {
      debugPrint('seedVideoPoster failed: $error');
      return null;
    }
  }

  /// 把系统媒体复制到应用目录，返回写入的字节数。
  ///
  /// 不 catch 异常：导入失败必须让用户看到（权限被撤、空间不足等），
  /// 静默返回 0 会让界面以为导入成功了。
  Future<int> copyAsset({
    required int id,
    required MediaKind kind,
    required String destPath,
  }) async {
    if (!isSupported) return 0;
    final bytes = await channel.invokeMethod<int>('copyAsset', {
      'id': id,
      'type': kind.value,
      'destPath': destPath,
    });
    return bytes ?? 0;
  }

  /// 把应用内文件导出到系统相册（Pictures/PrivatePhotos、
  /// Movies/PrivatePhotos）。
  ///
  /// 失败抛异常：[UnsupportedError] 用于非 Android；[StateError] 用于
  /// 原生没回写 uri（例如 scoped storage 写入被拒）。调用方统一捕获后
  /// 提示「导出失败」，不在这里吞掉。
  Future<void> exportToGallery({
    required String path,
    required String mimeType,
    required String displayName,
  }) async {
    if (!isSupported) {
      throw UnsupportedError(AppStrings.current.dataNativeExportUnsupported);
    }
    final raw = await channel.invokeMethod<Object?>('exportToGallery', {
      'path': path,
      'mimeType': mimeType,
      'displayName': displayName,
    });
    // 原生返回 {uri, path, displayName}，只要拿到 uri 就算成功。
    if (raw is Map) {
      final uri = raw['uri'];
      if (uri is String && uri.isNotEmpty) return;
    }
    throw StateError(AppStrings.current.dataNativeExportNoResult);
  }

  /// 请求删除系统相册媒体。系统会弹出确认框，用户同意后返回 true。
  ///
  /// Android 11+ 的 MediaStore 删除必须走系统确认框（不能静默删别人的
  /// 文件），所以这里只能等用户点确定。返回类型在不同 API 上可能是
  /// bool，也可能是 `{confirmed: bool}`，两种都接。
  Future<bool> deleteSystemMedia({
    required List<int> ids,
    required List<MediaKind> kinds,
  }) async {
    if (ids.isEmpty || !isSupported) return false;
    final raw = await channel.invokeMethod<Object?>('deleteSystemMedia', {
      'ids': ids,
      'types': [for (final kind in kinds) kind.value],
    });
    if (raw is bool) return raw;
    if (raw is Map) return raw['confirmed'] == true;
    return false;
  }
}
