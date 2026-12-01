// 应用内相册的数据层：媒体、相册、回收站与设置的唯一读写入口；由
// lib/app.dart 注入（连同 AppState），页面靠 ChangeNotifier 通知刷新，
// 文件 I/O 与系统相册能力全部委托给 NativeGallery。关键取舍：
// 1. 用单份 index.json 而非数据库：数据量在万级内，一次读入内存后查询
//    都是纯内存操作，也省掉建表、迁移与第三方依赖。
// 2. 落盘用「写 .tmp → 删旧文件 → rename」的替换式原子写，避免写一半
//    失败时留下半截 JSON。
// 3. 缩略图不进索引，交给 ThumbnailCache 按 key 在进程内去重缓存。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../l10n/app_language.dart';
import '../l10n/app_strings.dart';
import '../l10n/strings_data.dart';
import '../models/background_setting.dart';
import '../models/collection_ref.dart';
import '../models/media_item.dart';
import '../models/system_asset.dart';
import '../utils/demo_image.dart';
import '../utils/formatters.dart';
import 'native_gallery.dart';

/// 一次导入任务的进度快照（不可变：回调频率高，用值对象最省事）。
///
/// 由 importSystemAssets 在每项开始前回调一次；done 是「已经开始处理」
/// 的项数，所以处理第 i 项时 done = i，全部结束后再单独回调一次
/// done = total 收尾。
@immutable
class ImportProgress {
  const ImportProgress({
    required this.done,
    required this.total,
    this.currentName = '',
  });

  /// 已处理（含成功/跳过/失败）的项数
  final int done;

  /// 本次待处理总数
  final int total;

  /// 正在处理的资源名，仅用于进度文案
  final String currentName;

  /// 0~1 的进度；total 为 0 时返回 0，避免除零得到 NaN 让进度条异常
  double get ratio => total == 0 ? 0 : done / total;
}

/// 一次导入的结果汇总（不抛异常，失败数量在这里体现）。
@immutable
class ImportOutcome {
  const ImportOutcome({
    this.imported = 0,
    this.skipped = 0,
    this.failed = 0,
    this.removedFromSystem = 0,
  });

  /// 成功复制进应用的项数
  final int imported;

  /// 命中 originId 去重规则、未重复导入的项数
  final int skipped;

  /// 复制或校验失败、已清理残留文件的项数
  final int failed;

  /// 导入成功后从系统相册删除成功的项数（需系统确认）
  final int removedFromSystem;

  /// 参与导入的项数；不含 removedFromSystem（那是额外的副作用）
  int get total => imported + skipped + failed;

  /// 给轻提示用的摘要；四项全为 0 时给一句兜底文案。
  ///
  /// 没有 BuildContext，按 [AppStrings.current] 取当前语言（默认中文）。
  String get summary {
    final strings = AppStrings.current;
    final parts = <String>[];
    if (imported > 0) parts.add(strings.dataImportImported(imported));
    if (skipped > 0) parts.add(strings.dataImportSkipped(skipped));
    if (failed > 0) parts.add(strings.dataImportFailed(failed));
    if (removedFromSystem > 0) {
      parts.add(strings.dataImportRemovedFromSystem(removedFromSystem));
    }
    if (parts.isEmpty) return strings.dataImportEmpty;
    return parts.join(strings.dataImportSeparator);
  }
}

/// 一次图片 / 视频编辑保存的结果。
///
/// 与 [ImportOutcome] 一样不走异常：失败原因放在 [error] 里，编辑页直接
/// 展示给用户；成功时 [item] 是替换后或新加入的条目。
@immutable
class MediaEditOutcome {
  const MediaEditOutcome({this.item, this.error});

  const MediaEditOutcome.failure(String message) : this(error: message);

  /// 保存后的条目；覆盖时 id 不变、路径换新，另存时是全新条目
  final MediaItem? item;

  /// 失败原因；为 null 表示成功
  final String? error;

  bool get ok => item != null;
}

/// 开发者测试「生成演示内容」的结果。
///
/// 与 [ImportOutcome] 一样不抛业务异常：生成失败通过 [error] 返回，
/// 界面直接展示文案即可。
@immutable
class DemoSeedOutcome {
  const DemoSeedOutcome({this.items = 0, this.error});

  /// 实际写入索引的演示图片数
  final int items;

  /// 失败原因；为 null 表示成功
  final String? error;

  bool get ok => error == null;

  /// 给轻提示用的摘要；按 [AppStrings.current] 取当前语言
  String get summary => error ?? AppStrings.current.dataDemoSeedSummary(items);
}

/// 缩略图缓存（图片缩略图 / 视频封面 / 系统相册缩略图）。
///
/// 两级缓存配合使用：
/// - _resolved 存已完成的结果，cachedImageThumb / cachedVideoFrame /
///   cachedSystemThumb 因此能同步取到路径，首帧就能直接铺图，不会先闪
///   一下占位图；
/// - _pending 存进行中的 Future，同一张图被多个格子同时请求时共用一次
///   生成，避免并发重复调用原生层。
///
/// _resolved 按 LRU 限制条数：key 是路径 + 时间点 + 尺寸的组合，浏览系统
/// 相册或反复拖视频剪裁滑杆时会不断产生新条目，不设上限的话，长会话的
/// 内存基线会一直抬高。
class ThumbnailCache {
  ThumbnailCache(this._native, {this.maxResolvedEntries = 2048});

  /// 网格图片缩略图的生成宽度（物理像素）。
  ///
  /// 480 与原网格 `Image.file(cacheWidth: 480)` 一致：多数手机 4 列时
  /// 一格约 270px，480 已经足够清晰；再大只会让预生成更慢、缓存更占盘。
  /// 高度按比例缩放，超长图由原生侧加防爆上限。
  static const int gridImagePixels = 480;

  /// 网格视频封面的抽帧边长（物理像素）。
  ///
  /// 与 `MediaThumbnail.videoCoverPixels` 共用；预生成时也按这一档抽帧，
  /// 网格里的视频格子才能直接命中同一个缓存文件。
  static const int gridVideoPixels = 384;

  final NativeGallery _native;

  /// 已完成结果的容量上限（按条数计）。
  ///
  /// 每条只是一个路径字符串（约 250~500 字节），2048 条约 1MB。
  /// 淘汰后重新请求会先命中原生侧 `cache/thumbs` 磁盘缓存，通常只是一次
  /// 平台通道往返；只有磁盘文件被系统清掉才需要重新解码视频帧。
  final int maxResolvedEntries;

  /// key 形如 `v:<路径>:<时间>:<像素>` / `s:<类型>:<id>:<像素>`，
  /// 值为进行中的请求
  final Map<String, Future<String?>> _pending = <String, Future<String?>>{};

  /// 已完成的结果；值为 null 表示抽帧失败，同样不必再试。
  ///
  /// 迭代顺序即「从最久到最新」：读取时把 key 删掉再插回，写入时超额就从
  /// 头部淘汰。
  final Map<String, String?> _resolved = <String, String?>{};

  /// 当前缓存的结果条数；只用于测试 LRU 上限。
  @visibleForTesting
  int get resolvedCount => _resolved.length;

  /// 已经抽好帧的封面路径（同步返回，首帧就能直接铺图，不会闪一下占位）。
  ///
  /// 默认 320：够网格卡片清晰显示，再大只是白占内存。
  /// [timeMs] 是抽帧时间点，默认 0（封面）；视频编辑器拖剪裁滑杆时会按
  /// 当前端点的毫秒数取帧，同一时间点只抽一次。
  String? cachedVideoFrame(String path, {int pixels = 320, int timeMs = 0}) =>
      _readResolved('v:$path:$timeMs:$pixels');

  /// 已经取到的系统相册缩略图路径（同步返回）。
  ///
  /// 默认 256：系统相册面板的格子比时间线更小。
  String? cachedSystemThumb(int id, MediaKind kind, {int pixels = 256}) =>
      _readResolved('s:${kind.value}:$id:$pixels');

  /// 已经预生成的图片缩略图路径（同步返回）。
  ///
  /// 网格首帧就用它，不必先解码原图；返回 null 表示还没生成或生成失败，
  /// 调用方先按原图兜底，等 [imageThumb] 完成后自然切到缩略图。
  String? cachedImageThumb(String path, {int pixels = gridImagePixels}) =>
      _readResolved('i:$path:$pixels');

  /// 取图片缩略图；命中缓存直接返回，未命中则调用原生生成并写入两级缓存。
  ///
  /// 预生成任务（`GalleryRepository.prewarmGridThumbnails`）会提前把大
  /// 部分图片写进缓存；这里主要服务「还没轮到预生成的那几格」，同一个
  /// 路径被多格同时请求时由 [_pending] 合并成一次解码。
  /// 返回 null 表示生成失败（失败也会被缓存，坏文件不会被反复重试）。
  Future<String?> imageThumb(String path, {int pixels = gridImagePixels}) {
    final key = 'i:$path:$pixels';
    if (_resolved.containsKey(key)) {
      return Future<String?>.value(_readResolved(key));
    }
    return _pending.putIfAbsent(key, () async {
      String? result;
      try {
        result = await _native.imageThumbnail(path: path, pixels: pixels);
      } catch (error) {
        debugPrint('生成图片缩略图失败 $path: $error');
      }
      _storeResolved(key, result);
      _pending.remove(key);
      return result;
    });
  }

  /// 记录批量预生成的结果，避免同一路径再走一次平台通道。
  ///
  /// 原生批量接口已经完成了解码与落盘；这里只把「原图 → 缩略图文件」
  /// 写进内存缓存，网格下一次重建就能同步命中。
  void recordImageThumb(
    String path,
    String thumbnail, {
    int pixels = gridImagePixels,
  }) {
    _storeResolved('i:$path:$pixels', thumbnail);
  }

  /// 批量预生成图片缩略图，并把结果写进两级缓存。
  ///
  /// 与 [imageThumb] 共用 `_pending`：网格已经先请求过的路径不会再送进
  /// 原生批量接口，首屏格子与后台预生成不会同时解码同一张原图。
  /// 生成失败的路径同样写入 null，避免下一批反复重试坏图。
  Future<void> prewarmImages(
    Iterable<String> paths, {
    int pixels = gridImagePixels,
  }) async {
    final candidates = <String>[];
    final completers = <String, Completer<String?>>{};
    for (final path in paths) {
      final key = 'i:$path:$pixels';
      if (_resolved.containsKey(key) || _pending.containsKey(key)) continue;
      final completer = Completer<String?>();
      _pending[key] = completer.future;
      completers[key] = completer;
      candidates.add(path);
    }
    if (candidates.isEmpty) return;

    try {
      final generated = await _native.prewarmImageThumbnails(
        paths: candidates,
        pixels: pixels,
      );
      final byPath = <String, String>{
        for (final result in generated) result.path: result.thumbnail,
      };
      for (final path in candidates) {
        final key = 'i:$path:$pixels';
        final thumb = byPath[path];
        _storeResolved(key, thumb);
        completers[key]?.complete(thumb);
        _pending.remove(key);
      }
    } catch (error) {
      debugPrint('批量预生成图片缩略图失败: $error');
      for (final path in candidates) {
        final key = 'i:$path:$pixels';
        _storeResolved(key, null);
        completers[key]?.complete(null);
        _pending.remove(key);
      }
    }
  }

  /// 取视频封面；命中缓存直接返回，未命中则抽帧并写入两级缓存。
  ///
  /// [timeMs] 取帧时间点（毫秒），默认 0 即封面位置。视频编辑器拖动剪裁
  /// 滑杆时按端点时间取帧，key 带上时间点后不同位置互不覆盖。
  /// 返回 null 表示抽帧失败（失败也会被缓存，坏文件不会被反复重试）。
  Future<String?> videoFrame(String path, {int pixels = 320, int timeMs = 0}) {
    final key = 'v:$path:$timeMs:$pixels';
    if (_resolved.containsKey(key)) {
      return Future<String?>.value(_readResolved(key));
    }
    return _pending.putIfAbsent(key, () async {
      final result = await _native.videoThumbnail(
        path: path,
        timeMs: timeMs,
        pixels: pixels,
      );
      _storeResolved(key, result);
      _pending.remove(key);
      return result;
    });
  }

  /// 取系统相册缩略图；语义同 videoFrame。
  ///
  /// key 里带 kind：图片与视频来自系统不同表，id 可能重号。
  Future<String?> systemThumb(int id, MediaKind kind, {int pixels = 256}) {
    final key = 's:${kind.value}:$id:$pixels';
    if (_resolved.containsKey(key)) {
      return Future<String?>.value(_readResolved(key));
    }
    return _pending.putIfAbsent(key, () async {
      final result = await _native.thumbnail(
        id: id,
        kind: kind,
        pixels: pixels,
      );
      _storeResolved(key, result);
      _pending.remove(key);
      return result;
    });
  }

  /// 读一条已完成结果，并把它标成「最近使用」。
  ///
  /// Dart 的 Map 按插入顺序迭代：先 remove 再插回就把 key 挪到队尾。
  String? _readResolved(String key) {
    if (!_resolved.containsKey(key)) return null;
    final value = _resolved.remove(key);
    _resolved[key] = value;
    return value;
  }

  /// 写入一条结果；超过上限时淘汰最久未使用的那条。
  ///
  /// 失败结果（null）同样缓存：坏文件不该在每次滚动时重试。
  void _storeResolved(String key, String? value) {
    _resolved
      ..remove(key)
      ..[key] = value;
    while (_resolved.length > maxResolvedEntries) {
      _resolved.remove(_resolved.keys.first);
    }
  }

  /// 清空两级缓存（媒体被删、或用户在设置里清缓存时调用）。
  ///
  /// 只清内存，不删磁盘上的封面文件；clearThumbnailCache 会顺带删缓存目录。
  void clear() {
    _pending.clear();
    _resolved.clear();
  }
}

/// 应用内相册数据仓库。
///
/// 默认存放到公共存储的 `/storage/emulated/0/PrivatePhotos`，并在其中写入
/// `.nomedia`；这样文件在文件管理器里可见，但不会被系统相册索引展示。
/// 没有「所有文件访问」权限时，自动退回应用私有目录
/// `/storage/emulated/0/Android/data/<pkg>/files/gallery`。
///
/// 约定（改任何 setter / 增删方法都要遵守）：
/// - 内存状态是唯一事实来源：先改内存、再 notifyListeners、最后落盘；
///   写盘失败只打日志、不回滚内存，避免一次磁盘错误把当前操作打断。
/// - 交给外部的集合都是 unmodifiable 副本或重新排序的新列表，防止调用方
///   绕过持久化直接改内部数据。
/// - 不抛业务异常：失败通过返回值（数量 / 错误文案）或 debugPrint 反馈。
class GalleryRepository extends ChangeNotifier {
  /// 构造函数只做依赖装配，不碰磁盘；建目录、读索引都在 load 里。
  ///
  /// [native] 默认用无状态实现，测试可注入假通道；
  /// [thumbnails] 不传时用同一个 native 新建，保证两处走同一条通道；
  /// [baseDirectory] 见下方字段说明。
  GalleryRepository({
    NativeGallery native = const NativeGallery(),
    ThumbnailCache? thumbnails,
    this.baseDirectory,
  }) : _native = native,
       thumbnails = thumbnails ?? ThumbnailCache(native);

  final NativeGallery _native;

  /// 图片 / 视频 / 系统缩略图缓存，网格滚动时会被高频调用
  final ThumbnailCache thumbnails;

  /// 正在执行的网格缩略图预生成任务；同一时刻只跑一个。
  Future<void>? _thumbnailPrewarm;

  /// 预生成期间又被请求了一次：当前轮结束后补跑一轮，收进新导入的媒体。
  bool _thumbnailPrewarmQueued = false;

  /// 测试或特殊场景下可直接指定根目录
  ///
  /// 指定后 load 会跳过权限探测与目录迁移，也就不会切到公共目录；不指定
  /// 时走原生通道拿公共/私有目录。
  final Directory? baseDirectory;

  /// 全量媒体，含项目束内部的图片（它们的 bundleId 非空）
  final List<MediaItem> _items = <MediaItem>[];
  final List<Album> _albums = <Album>[];

  /// 相册页卡片顺序（含「收藏」「未分类」两个虚拟分组）
  ///
  /// 这两个 key 不是真实相册 id，只是排序表里的占位符；用双下划线包起来
  /// 是为了跟 _generateId() 生成的 id（纯 36 进制字符）不可能撞车。
  /// 常量本体在 [CollectionRef] 里，这里保留别名让旧调用点继续可读。
  static const String favoritesCardKey = CollectionRef.favoritesCardKey;
  static const String unfiledCardKey = CollectionRef.unfiledCardKey;

  /// 开发者测试种子的 id / 文件名前缀，用来精确识别与清理演示内容。
  ///
  /// 用固定前缀而不是「当前有哪些相册」来判断：用户可以把演示图片拖进
  /// 自己的相册，清理时仍要能全部找出来，不能误删真实照片。
  static const String _demoItemPrefix = 'devseed_item_';
  static const String _demoAlbumPrefix = 'devseed_album_';
  static const String _demoFilePrefix = 'devseed_';

  /// 用户排好的卡片 key；缺的 key 由 orderedCardKeys 在末尾补齐
  final List<String> _cardOrder = <String>[];

  final List<TrashEntry> _trash = <TrashEntry>[];

  // 目录布局（由 load / refreshStorageAccess 解析出来）：
  //   <_rootPath>/index.json   索引
  //   <_rootPath>/media/       媒体文件
  //   <_rootPath>/trash/       最近删除
  String _rootPath = '';

  /// 系统缓存目录，只放缩略图之类可再生数据
  String _cachePath = '';

  /// 公共存储下的理想根目录；用来判断当前是否已存到用户可见的位置
  String _publicRootPath = '';

  /// 应用内部目录（旧版私有目录）；没有公共目录权限时用它继续运行。
  ///
  /// 权限被撤销后不搬文件，只把索引/读写根目录切回这里；再次授权时
  /// 再把这里新增的内容合并回公共目录。
  String _privateRootPath = '';

  /// 是否缺少「所有文件访问」权限导致当前存不进公共目录。
  ///
  /// 只在「有公共目录但写不进去」时为 true；设备本来没有公共目录
  /// （或测试指定了 baseDirectory）时不该提示用户去授权。
  bool _needsAllFilesAccess = false;

  /// 原生侧报告的「所有文件访问」授权状态。
  ///
  /// 与 [needsAllFilesAccess] 分开：这里只表示权限本身给没给，用于设置页
  /// 常驻入口的文案；即使已经授权、公共目录也可写，入口也继续保留，
  /// 用户可以随时去系统设置修改。权限被撤销时这里会重新变为 false。
  bool _allFilesAccess = false;

  /// 正在执行的存储切换任务；同一时刻只允许一个。
  ///
  /// 设置页的授权流程与应用回到前台的自动检测可能同时触发切换：
  /// 共用同一个 Future，后来者等前一个完成，避免重复迁移/合并。
  Future<bool>? _storageRefresh;

  /// 目录/文件句柄在启动时建好；存储位置切换后必须重建，见
  /// refreshStorageAccess
  Directory? _mediaDirectory;
  Directory? _trashDirectory;

  /// 背景副本目录：设置背景时把选中的图片复制到这里，原图删除后背景仍可用。
  Directory? _backgroundDirectory;
  File? _indexFile;

  ThemeModeSetting _themeMode = ThemeModeSetting.system;

  /// 界面语言；默认跟随系统。
  ///
  /// 老索引没有 `language` 键时也读成 [AppLanguage.system]，不改变旧用户
  /// 的观感（他们本来看到的就是中文 / 跟随系统）。
  AppLanguage _language = AppLanguage.system;

  /// 是否启用液体玻璃外观。
  ///
  /// 与基础明暗模式正交（浅色/深色都有玻璃变体），也和雪/月光/雷雨
  /// 独立：玻璃决定「材质」，氛围决定「天气」，两者可以同时开。
  bool _glassEnabled = false;

  /// 是否启用月光主题。
  ///
  /// 与明暗模式正交（浅色/深色各一套月白色板），同时带一套独立的夜景层
  /// （月晕、星空、可调流星）。氛围层的旧「月光」已删除；夜景层由
  /// [moonlightThemeEnabled] 单独控制，开启主题时叠加到页面上。
  bool _moonlightThemeEnabled = false;

  /// 月光主题是否绘制三层月晕（「月光」本体）；关掉后仍保留星空与流星。
  bool _moonlightGlowEnabled = true;

  // ---- 氛围效果（可叠加在任意基础模式之上） ----
  // 每个开关/参数都独立落盘，互斥关系交给 UI 决定；默认值取「克制」那一档，
  // 没进过设置页的用户看到的就是稳定的默认画面。越界的旧数据会在
  // _readIndex 里逐项 clamp，不会传到渲染层。
  bool _snowEnabled = false;

  /// 雪主题是否使用雪 2.0 的冰川青色板；关闭时用原雪的冰蓝色板。
  bool _snow2Palette = false;
  bool _stormEnabled = false;

  double _snowDensity = 1.0;

  /// 圆粒雪的下落速度倍率 0.2~2.0。
  double _snowSpeed = 1.0;

  /// 六角冰晶的下落速度倍率 0.2~4.0；与圆粒雪分开调节。
  double _snowCrystalSpeed = 1.0;
  // 雨量默认取上限 0.5：既够看出暴雨，又不至于糊住缩略图。
  double _stormDensity = 0.5;
  double _stormWind = 1.0;
  double _stormRate = 1.0;
  // 月光主题的星点数量、闪烁与流星。星点 0 = 无星；闪烁 0 = 静止；
  // 流星数量 0 = 无流星。
  int _moonlightStarCount = 96;
  double _moonlightStarRate = 1.0;
  int _moonlightMeteorCount = 2;
  int _moonlightMeteorRate = 1;
  // 列数默认值：时间线 4 列是竖屏下一屏能看清缩略图的常见密度；相册页卡片
  // 带标题文字，2 列才不至于把名字挤没；详情页格子稍大用 3 列；回收站与
  // 系统导入面板都用 4 列，跟时间线保持视觉一致。
  int _columns = 4;
  int _albumColumns = 2;
  int _detailColumns = 3;
  int _trashColumns = 4;
  int _systemColumns = 4;

  /// 每张相册卡片各自的展示样式，key 为卡片 key（相册 id / 收藏 / 未分类）。
  ///
  /// 样式是「单张卡片」的偏好：从哪张卡片的菜单里改，就只影响那张卡片。
  /// 没有记录时用 [AlbumCardStyle.classic]；持久化在 settings.albumCardStyles。
  final Map<String, AlbumCardStyle> _cardStyles = <String, AlbumCardStyle>{};

  /// 每张卡片底部文字的位置；缺省为靠左。
  ///
  /// 和样式一样是单张卡片的偏好，持久化在 settings.albumCardTextAligns。
  /// 只有偏离默认的卡片才写盘，保持索引紧凑。
  final Map<String, AlbumCardTextAlign> _cardTextAligns =
      <String, AlbumCardTextAlign>{};

  /// 每张卡片的图片数量（含封面）；缺省使用上限 13 张。
  ///
  /// 只影响照片样式（default 样式只显示封面）。和样式 / 文字位置一样
  /// 是单卡偏好，持久化在 settings.albumCardPhotoCounts。
  final Map<String, int> _cardPhotoCounts = <String, int>{};

  /// 收藏 / 未分类各自的集合内顺序。
  ///
  /// 真实相册的顺序存在 Album.itemIds；这两个虚拟分组没有实体，单独
  /// 保存用户拖过的顺序。列表按「日期倒序 + 同日顺序」解释，跨天拖动
  /// 仍不会生效。持久化在 settings.virtualCardOrders。
  final Map<String, List<String>> _virtualCardOrders = <String, List<String>>{};

  /// 「收藏」「未分类」两张虚拟卡片的自定义封面。
  ///
  /// 真实相册的封面存在 [Album.coverItemId]；这两个虚拟分组没有相册实体，
  /// 所以单独存一份，key 只用 [favoritesCardKey] / [unfiledCardKey]。
  /// 持久化在 settings.albumCardCoverItemIds。
  final Map<String, String> _virtualCardCovers = <String, String>{};

  /// 全局背景图片（设置页 / 图片页 / 相册页 / 最近删除页共用）。
  ///
  /// null 表示未设置，各页面保持原来的主题底色。持久化在
  /// settings.backgroundImage；图片被删除后由渲染层退回底色，不阻塞启动。
  BackgroundSetting? _backgroundSetting;

  /// 相册内页各自的背景图片，key 为相册 id。
  ///
  /// 与全局背景相互独立：相册内只有设置了这一项才显示背景，未设置时
  /// 保持主题底色（不继承全局配置）。持久化在
  /// settings.albumBackgroundImages；相册删除时一并清掉。
  final Map<String, BackgroundSetting> _albumBackgrounds =
      <String, BackgroundSetting>{};

  /// 收藏页的独立背景图片。
  ///
  /// 收藏是跨相册的虚拟分组，没有相册实体，所以单独存一份；与全局背景、
  /// 各相册背景都互不影响。持久化在 settings.favoritesBackgroundImage。
  BackgroundSetting? _favoritesBackground;

  /// 「未分类」内页的独立背景图片。
  ///
  /// 未分类同样没有相册实体，背景单独存一份；与收藏页背景、各相册背景
  /// 互不影响。持久化在 settings.unfiledBackgroundImage。
  BackgroundSetting? _unfiledBackground;

  /// 时间线 / 选择态 / 相册详情页的每行列数范围
  ///
  /// 下限 2：单列等于一张大图，失去网格浏览的意义；上限 16：再密就只能
  /// 靠猜哪张是哪张了。
  static const int minColumns = 2;
  static const int maxColumns = 16;

  /// 相册页卡片的列数范围
  ///
  /// 上限 4：卡片带相册名与数量，再多一行就放不下标题。
  static const int minAlbumColumns = 1;
  static const int maxAlbumColumns = 4;

  /// 照片样式每张卡片使用的图片数量范围（含封面）。
  ///
  /// 下限 1：至少要保留封面；上限 13：再多在这么小的卡片上只会互相
  /// 盖住，解码开销也白涨。可在每张卡片的长按菜单里单独调整。
  static const int minAlbumCardPhotos = 1;
  static const int maxAlbumCardPhotos = 13;

  /// 系统相册导入面板的列数范围
  ///
  /// 只在 4~6 之间调：导入面板是临时浮层，格子太小容易点错。
  static const int minSystemColumns = 4;
  static const int maxSystemColumns = 6;

  /// 编辑 / 移动模式下的列数上限。
  ///
  /// 列数超过 6 时缩略图太小，长按进入编辑与滑动刷选都会失效，因此
  /// 进入这两种模式前会先把列数降到 6，模式存续期间捏合也不允许再超过。
  static const int maxEditColumns = 6;

  /// 最近删除页的列数上限（缩略图太小就没法看了）
  static const int maxTrashColumns = 6;

  /// 相册找相似的可调范围：阈值越高越严格，组大小 / 查询上限都有硬边界。
  static const double minAlbumSimilarThreshold = 0.60;
  static const double maxAlbumSimilarThreshold = 0.95;
  static const int minAlbumSimilarGroupSize = 2;
  static const int maxAlbumSimilarGroupSize = 10;
  static const int minAlbumSimilarQueryLimit = 4;
  static const int maxAlbumSimilarQueryLimit = 64;

  /// 相册找相似的聚类阈值（余弦相似度，默认 0.80）
  double _albumSimilarThreshold = 0.80;

  /// 相册找相似的分组最少张数（默认 3）
  int _albumSimilarGroupSize = 3;

  /// 相册找相似最多用多少个相册项目参与检索（默认 24）
  int _albumSimilarQueryLimit = 24;

  /// 智能整理的可调阈值范围：越高越严格，0.60~0.95。
  static const double minSmartOrganizeThreshold = 0.60;
  static const double maxSmartOrganizeThreshold = 0.95;

  /// 智能整理的聚类阈值（余弦相似度，默认 0.86）。
  ///
  /// 与「相册找相似」的阈值分开保存：两边整理的对象与默认严格度不同，
  /// 共用会让改一处影响另一处。
  double _smartOrganizeThreshold = 0.86;

  /// 移动时的落点语义：插入（默认，其余顺延）或交换
  bool _moveInsert = true;

  /// 时间线视图 / 连续平铺视图
  bool _flatView = false;

  /// 是否显示筛选栏里的「类型」胶囊行（全部 / 图片 / 视频）。
  ///
  /// 与 [flatView] 一样是全局浏览偏好：用户可能希望把这一行收起来，
  /// 给缩略图多留一行高度；类型筛选仍可通过标题栏「筛选」面板修改。
  /// 默认 true，旧索引缺这个键时保持显示。
  bool _showKindBar = true;

  /// 是否显示筛选栏里的相册胶囊行。
  ///
  /// 相册行只在图片时间线出现（相册内页没有相册胶囊）。与类型行一样，
  /// 收起后当前相册筛选仍然生效，可以再打开菜单恢复显示。
  bool _showAlbumBar = true;

  /// 相册页顶部的 AI 功能卡是否展开显示。
  ///
  /// 标题栏的 AI 图标可以直接收起 / 展开卡片；与 AI 服务自身的启用开关
  /// 相互独立——隐藏卡片不会停用索引，也不影响搜索页里的 AI 入口。
  /// 默认 true，旧索引缺这个键时保持显示。
  bool _aiCardVisible = true;

  /// true = 拖到落点时插入（其余顺延），false = 与落点那一项交换
  bool get moveInsert => _moveInsert;

  /// true = 连续平铺（不按日期分组）
  bool get flatView => _flatView;

  /// 相册找相似的聚类阈值：0.60~0.95，越高分组越严格
  double get albumSimilarThreshold => _albumSimilarThreshold;

  /// 相册找相似的分组最少张数：小于它的组不展示
  int get albumSimilarGroupSize => _albumSimilarGroupSize;

  /// 相册找相似最多用多少个相册项目查询（多了会等距抽样）
  int get albumSimilarQueryLimit => _albumSimilarQueryLimit;

  /// 智能整理的聚类阈值：0.60~0.95，越高分组越严格
  double get smartOrganizeThreshold => _smartOrganizeThreshold;

  /// true = 在筛选栏显示类型胶囊行；false = 只保留相册行
  bool get showKindBar => _showKindBar;

  /// true = 在筛选栏显示相册胶囊行；false = 只保留类型行
  bool get showAlbumBar => _showAlbumBar;

  /// true = 相册页显示 AI 功能卡；false = 用标题栏图标收起
  bool get aiCardVisible => _aiCardVisible;

  /// 时间线/选择态的列数，范围 minColumns~maxColumns。
  ///
  /// 收藏与未分类已统一到相册详情页，改用 [detailColumns]。
  /// 小于 4 时网格自动使用瀑布流（2 / 3 列），4 列及以上是正方形网格；
  /// 瀑布流不再是独立开关，见 `masonryEnabledForColumns`。
  int get columns => _columns;

  /// 相册页卡片列数
  int get albumColumns => _albumColumns;

  /// 指定卡片的展示样式；没有单独设置过的卡片用默认样式。
  AlbumCardStyle cardStyleFor(String cardKey) =>
      _cardStyles[cardKey] ?? AlbumCardStyle.classic;

  /// 指定卡片底部文字的位置；没有设置过的卡片默认靠左。
  AlbumCardTextAlign cardTextAlignFor(String cardKey) =>
      _cardTextAligns[cardKey] ?? AlbumCardTextAlign.left;

  /// 指定卡片可用的图片数量（含封面）；没有设置过的卡片使用上限。
  int cardPhotoCountFor(String cardKey) =>
      _cardPhotoCounts[cardKey] ?? maxAlbumCardPhotos;

  /// 指定卡片的封面项 id；null 表示使用该分组里最新的一项。
  ///
  /// 真实相册读 [Album.coverItemId]，收藏 / 未分类读单独保存的虚拟封面。
  String? cardCoverItemIdFor(String cardKey) {
    final album = albumById(cardKey);
    if (album != null) return album.coverItemId;
    return _virtualCardCovers[cardKey];
  }

  /// 指定卡片自己的背景配置；null 表示沿用主题底色。
  ///
  /// 真实相册与收藏 / 未分类各存一份，互不影响。
  BackgroundSetting? cardBackgroundSetting(String cardKey) {
    final album = albumById(cardKey);
    if (album != null) return albumBackgroundSetting(album.id);
    if (cardKey == favoritesCardKey) return _favoritesBackground;
    if (cardKey == unfiledCardKey) return _unfiledBackground;
    return null;
  }

  /// 某张卡片是否只用收藏 / 未分类这两张虚拟卡片的 key。
  bool _isVirtualCardKey(String cardKey) =>
      cardKey == favoritesCardKey || cardKey == unfiledCardKey;

  /// 指定项是否属于对应的虚拟分组。
  ///
  /// 收藏分组按 favorite 标记判断；未分类要求是顶层项且没有加入任何相册。
  bool _isInVirtualGroup(String cardKey, String itemId) {
    final item = itemById(itemId);
    if (item == null) return false;
    if (cardKey == favoritesCardKey) return item.favorite;
    if (cardKey != unfiledCardKey || item.bundleId != null) return false;
    for (final album in _albums) {
      if (album.itemIds.contains(itemId)) return false;
    }
    return true;
  }

  /// 相册卡片 key 的全集：收藏 / 未分类 + 所有真实相册。
  ///
  /// 用于读取索引时过滤掉已删除相册留下的悬空样式。
  Set<String> get _validCardKeys => <String>{
    favoritesCardKey,
    unfiledCardKey,
    for (final album in _albums) album.id,
  };

  /// 相册详情页（真实相册 / 收藏 / 未分类）的列数。
  int get detailColumns => _detailColumns;

  /// 最近删除页列数
  int get trashColumns => _trashColumns;

  /// 系统相册导入面板列数
  int get systemColumns => _systemColumns;

  /// 当前主题模式（持久化在 index.json 的 settings.theme）
  ThemeModeSetting get themeModeSetting => _themeMode;

  /// 当前界面语言设置（持久化在 index.json 的 settings.language）
  AppLanguage get language => _language;

  /// 当前媒体根目录绝对路径，用于设置页展示与调试
  String get rootPath => _rootPath;

  /// 是否因为缺少「所有文件访问」权限而存放在私有目录
  bool get needsAllFilesAccess => _needsAllFilesAccess;

  /// 是否已获得「所有文件访问」权限。
  ///
  /// 设置页的授权入口常驻，按这个值切换「已授权 / 去授权」文案；
  /// 已迁到公共目录后权限被撤销时，它会在下次回到应用时变为 false。
  bool get hasAllFilesAccess => _allFilesAccess;

  /// 公共目录的路径（即使当前不可写也会返回，供设置页说明文案使用）
  String get publicRootPath => _publicRootPath;

  /// 当前是否已经存放在公共目录（用户可见）
  bool get storedInPublicDirectory =>
      _publicRootPath.isNotEmpty && _rootPath == _publicRootPath;

  /// 时间线/相册能看到的内容：项目束内部的图片不再单独出现
  ///
  /// 每次访问都会新建并过滤一个不可修改列表，所以别在 build 里反复取；
  /// 页面通常取一次再往下传。
  List<MediaItem> get items => List<MediaItem>.unmodifiable(
    _items.where((item) => item.bundleId == null),
  );

  /// 全部记录（含项目束内部的图片），只给仓库内部与项目束查看器用
  ///
  /// 返回值同样是副本，改它不会影响仓库。
  List<MediaItem> get allItems => List<MediaItem>.unmodifiable(_items);

  /// 相册列表（顺序即 _albums 顺序，新建的插在最前）
  List<Album> get albums => List<Album>.unmodifiable(_albums);

  /// 顶层项 = 不属于任何项目束。
  ///
  /// 统计与时间线只算顶层项，否则项目束里的图片会被重复计算。
  bool _isTopLevel(MediaItem item) => item.bundleId == null;

  /// 图片数：项目束按图片算（用户要求筛选/统计都按图片处理）
  int get imageCount =>
      _items.where((item) => _isTopLevel(item) && !item.isVideo).length;

  /// 视频数（只算时间线上的，束内图片不计）
  int get videoCount =>
      _items.where((item) => _isTopLevel(item) && item.isVideo).length;

  /// 项目束数量
  int get bundleCount =>
      _items.where((item) => _isTopLevel(item) && item.isBundle).length;

  /// 顶层项占用空间。
  ///
  /// 只累加顶层：项目束的 sizeBytes 已经等于内部图片之和，再加子项会重复。
  int get totalBytes => _items
      .where(_isTopLevel)
      .fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// 顶层项数量（不含项目束内部的图片）。
  ///
  /// 只为了「全部 N 项」这类文案，避免为了一个长度去新建整份 items 列表。
  int get itemCount => _items.where(_isTopLevel).length;

  /// 已收藏的记录数（不区分层级，束内图片也算）
  int get favoriteCount => _items.where((item) => item.favorite).length;

  /// 当前索引里的演示图片数（开发者页用来提示「已生成」）。
  int get demoItemCount =>
      _items.where((item) => item.id.startsWith(_demoItemPrefix)).length;

  /// 当前索引里的演示相册数。
  int get demoAlbumCount =>
      _albums.where((album) => album.id.startsWith(_demoAlbumPrefix)).length;

  /// 「最近删除」里的条目（按删除时间倒序）
  /// 在「最近删除」里按 id 找媒体（查看器从回收站打开时用）
  ///
  /// 线性扫描：回收站一般只有几十项；找不到返回 null。
  MediaItem? trashItemById(String id) {
    for (final entry in _trash) {
      if (entry.item.id == id) return entry.item;
    }
    return null;
  }

  /// 按 id 批量取回收站里的媒体，保持 [ids] 的顺序；已恢复 / 找不到的跳过。
  ///
  /// 与 [itemsByIds] 同理：回收站平时只有几十项，但一次删掉几千张后，
  /// 查看器打开时逐项调 [trashItemById] 会退化成 O(n²)。
  List<MediaItem> trashItemsByIds(Iterable<String> ids) {
    if (ids.isEmpty) return const <MediaItem>[];
    final byId = <String, MediaItem>{
      for (final entry in _trash) entry.item.id: entry.item,
    };
    final result = <MediaItem>[];
    for (final id in ids) {
      final item = byId[id];
      if (item != null) result.add(item);
    }
    return result;
  }

  /// 「最近删除」条目，按 deletedAt 倒序（刚删的在最前）。
  ///
  /// 排序在副本上做，不打乱 _trash 本身的存储顺序，免得影响删除/恢复逻辑
  /// 里的遍历。
  List<TrashEntry> get trashItems {
    final copy = List<TrashEntry>.of(_trash)
      ..sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    return List<TrashEntry>.unmodifiable(copy);
  }

  /// 回收站条目数
  int get trashCount => _trash.length;

  /// 回收站占用空间（含未清理的过期项）
  int get trashBytes =>
      _trash.fold<int>(0, (sum, entry) => sum + entry.item.sizeBytes);

  /// 按 id 找媒体（含项目束与束内图片），找不到返回 null。
  ///
  /// 线性扫描：数据量在万级内，单次查找比维护「id → 下标」索引更省事，也
  /// 省掉增删/排序后同步索引这个容易出错的环节。
  ///
  /// 一次要查多项时不要循环调用：先取 [itemLookup] 建一次表，否则总代价是
  /// O(项数 × 全库项)。批量数据操作（收藏、删除、打包）都走后者。
  MediaItem? itemById(String id) {
    for (final item in _items) {
      if (item.id == id) return item;
    }
    return null;
  }

  /// 按 id 批量取媒体，保持 [ids] 的顺序；已不存在的 id 直接跳过。
  ///
  /// 专门给「一屏要解析几十上百个 id」的入口用（查看器打开时会把整份列表
  /// 解析一遍）。逐项调 [itemById] 是 O(id 数 × 全库项数) 的线性扫描，
  /// 几千张照片的库在第一帧会明显卡一下；这里先建一次 id → 项 映射，
  /// 总代价降到 O(全库 + id 数)。
  List<MediaItem> itemsByIds(Iterable<String> ids) {
    // 空列表直接返回：查看器删光最后一项时会走这一帧，不必白建整张表。
    if (ids.isEmpty) return const <MediaItem>[];
    final byId = itemLookup();
    final result = <MediaItem>[];
    for (final id in ids) {
      final item = byId[id];
      if (item != null) result.add(item);
    }
    return result;
  }

  /// 全库「id → 项」映射，供一次解析多组旧快照的入口复用。
  ///
  /// 与逐项调 [itemById] 的线性扫描不同，这里只建一次表；AI 聚类的
  /// 「按仓库最新对象重解析」会在 build 里遍历所有分组成员，逐项扫描是
  /// O(结果项 × 全库项)，分组多时一次重建就能卡住一帧。
  ///
  /// 每次调用都会新建一张表，仓库不持有它：媒体增删 / 编辑后没有失效
  /// 通知可依赖，调用方也不要把它存进字段跨通知复用。
  Map<String, MediaItem> itemLookup() => <String, MediaItem>{
    for (final item in _items) item.id: item,
  };

  /// 按 id 找相册；相册通常只有几十个，同样线性扫描。
  Album? albumById(String id) {
    for (final album in _albums) {
      if (album.id == id) return album;
    }
    return null;
  }

  /// 某相册里的媒体，按时间线规则排序，已不存在的 id 会被跳过。
  ///
  /// [albumId] 传 null 表示「未分类」：先收集所有相册的 itemIds 求并集，
  /// 再取差集，因此同一张图在多个相册里也不会被重复算进未分类。
  List<MediaItem> itemsOfAlbum(String? albumId) {
    if (albumId == null) {
      final grouped = <String>{};
      for (final album in _albums) {
        grouped.addAll(album.itemIds);
      }
      final rest = _items
          .where((item) => item.bundleId == null && !grouped.contains(item.id))
          .toList();
      return _sorted(rest);
    }
    final album = albumById(albumId);
    if (album == null) return const <MediaItem>[];
    // 先建一次 id → 项 的映射再按相册顺序取：直接对每个 id 调 itemById 是
    // O(相册项数 × 全库项数)，几千张的相册在详情页每次重建都会明显卡一下。
    // 这里换成 O(全库 + 相册)，同时保持 itemIds 里的自定义顺序不变。
    final byId = <String, MediaItem>{for (final item in _items) item.id: item};
    final result = <MediaItem>[];
    for (final id in album.itemIds) {
      final item = byId[id];
      if (item != null && item.bundleId == null) result.add(item);
    }
    return result;
  }

  /// 相册内全部 id 的集合。
  ///
  /// 给「候选集里剔除已在相册的项」这类批量判断用：对每一项单独调
  /// [isInAlbum] 是 O(项数 × 相册大小)，先取集合就只剩 O(项数 + 相册大小)。
  Set<String> albumItemIds(String albumId) {
    final album = albumById(albumId);
    return album == null ? const <String>{} : album.itemIds.toSet();
  }

  /// 未归入任何相册的媒体
  List<MediaItem> get unfiledItems => itemsOfAlbum(null);

  /// 未归入任何相册的媒体数量。
  ///
  /// 与 [unfiledItems] 同一口径，但不建结果列表、也不按时间排序：筛选
  /// 菜单每次重建都只要一个数字，为此把全库过滤 + 排序一遍不划算。
  int get unfiledCount {
    final grouped = <String>{};
    for (final album in _albums) {
      grouped.addAll(album.itemIds);
    }
    var count = 0;
    for (final item in _items) {
      if (item.bundleId == null && !grouped.contains(item.id)) count++;
    }
    return count;
  }

  /// 集合的统一查询入口：真实相册、收藏、未分类都从这里取内容。
  ///
  /// 收藏 / 未分类会额外套上各自保存的「集合内顺序」；真实相册继续用
  /// Album.itemIds 的顺序。返回的是新列表或仓库内部只读列表，调用方不要
  /// 原地修改。
  List<MediaItem> itemsOfCollection(CollectionRef collection) {
    switch (collection.kind) {
      case CollectionKind.album:
        final albumId = collection.albumId;
        return albumId == null ? const <MediaItem>[] : itemsOfAlbum(albumId);
      case CollectionKind.favorites:
        return _withVirtualOrder(favoriteItems, favoritesCardKey);
      case CollectionKind.unfiled:
        return _withVirtualOrder(unfiledItems, unfiledCardKey);
    }
  }

  /// 集合对应的真实相册；收藏 / 未分类返回 null。
  Album? albumOfCollection(CollectionRef collection) {
    final albumId = collection.albumId;
    return albumId == null ? null : albumById(albumId);
  }

  /// 集合占用空间；[itemsOfCollection] 的累加版本。
  int bytesOfCollection(CollectionRef collection) =>
      itemsOfCollection(collection)
          .fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// 成员判断；相册不存在时当作「不在里面」，不抛异常。
  bool isInAlbum(String albumId, String itemId) =>
      albumById(albumId)?.itemIds.contains(itemId) ?? false;

  /// 选中内容的「共同相册」（交集），给多选面板做预勾选。
  ///
  /// 项目束按展开后的 id 判断（束本身和内部图片必须都在该相册里），
  /// 与 [addToAlbum] / [removeFromAlbum] 的展开口径保持一致。
  Set<String> commonAlbumIds(Iterable<String> itemIds) {
    // 过滤掉已经不存在的 id：悬空 id 会让交集永远为空
    final byId = itemLookup();
    final expanded = <String>{
      for (final id in _expandBundleIds(itemIds, byId: byId))
        if (byId.containsKey(id)) id,
    };
    if (expanded.isEmpty) return const <String>{};
    return <String>{
      for (final album in _albums)
        if (expanded.every(album.itemIds.toSet().contains)) album.id,
    };
  }

  /// 选中内容的「相关相册」（并集），给多选面板的「并集」预勾选使用。
  ///
  /// 只要包含其中任意一项就算；项目束的展开口径与 [commonAlbumIds] 一致。
  Set<String> unionAlbumIds(Iterable<String> itemIds) {
    final byId = itemLookup();
    final expanded = <String>{
      for (final id in _expandBundleIds(itemIds, byId: byId))
        if (byId.containsKey(id)) id,
    };
    if (expanded.isEmpty) return const <String>{};
    return <String>{
      for (final album in _albums)
        if (expanded.any(album.itemIds.toSet().contains)) album.id,
    };
  }

  /// 读取磁盘索引（启动时调一次；切换存储目录由 refreshStorageAccess 处理）。
  ///
  /// 流程：定根目录 → 建 media/ trash/ → 写 .nomedia → 读 index.json →
  /// 清理过期回收站 → 通知界面。会顺带写盘（首次建索引、清理后回写）。
  ///
  /// 权限决定当前根目录：
  /// - 有「所有文件访问」：用公共目录；若内部目录还留着上次没迁走的库，
  ///   先读出快照，再在公共索引上合并（同名文件加 `_2` / `_3` 后缀，
  ///   不覆盖公共目录已有文件）；
  /// - 没有权限：切回内部目录继续运行，公共目录里的文件原地保留。
  Future<void> load() async {
    final override = baseDirectory;
    if (override != null) {
      // 指定了根目录（测试）：不探测权限也不合并，缓存放到同一棵树下
      _rootPath = override.path;
      _privateRootPath = override.path;
      _cachePath = '${override.path}/.cache';
      await _bindRoot(_rootPath);
      await _readIndex();
      await _purgeExpiredTrash();
      notifyListeners();
      return;
    }

    Map<String, String> paths = const <String, String>{};
    try {
      paths = await _native.paths();
    } catch (_) {
      // 路径查询失败不致命：下面用系统临时目录兜底，至少让应用能起来
      paths = const <String, String>{};
    }
    final documents = paths['documents'] ?? Directory.systemTemp.path;
    // 缓存目录缺失时退回 documents：缩略图缓存不在关键路径上
    _cachePath = paths['cache'] ?? documents;

    final info = await _native.storageInfo();
    _publicRootPath = info.publicRoot;
    _allFilesAccess = info.allFilesAccess;
    _privateRootPath = info.privateRoot.isNotEmpty
        ? info.privateRoot
        : '$documents/gallery';

    if (info.writable && info.publicRoot.isNotEmpty) {
      _needsAllFilesAccess = false;
      // 内部目录里可能还留着「取消权限期间」的库：先读快照，等公共索引
      // 读进来后再合并。没有内部索引就直接跳过，不创建多余的空库。
      _LibrarySnapshot? pending;
      Map<String, dynamic>? pendingJson;
      final privateIndex = File('$_privateRootPath/index.json');
      if (_privateRootPath != info.publicRoot && await privateIndex.exists()) {
        await _bindRoot(_privateRootPath);
        await _readIndex();
        pendingJson = await _readIndexJson(privateIndex.path);
        pending = _snapshotLibrary();
        // 公共索引还不存在（首次迁移）：先用内部索引打底，保留主题、
        // 列数、相册样式等设置；媒体文件仍由 _mergeLibrary 按条目复制。
        await _seedPublicIndexFromPrivate(_privateRootPath, info.publicRoot);
      }
      await _bindRoot(info.publicRoot);
      await _readIndex();
      if (pending != null) await _mergeLibrary(pending, pendingJson);
      await _purgeExpiredTrash();
      notifyListeners();
      return;
    }

    // 没有「所有文件访问」权限：内部目录继续用，公共目录文件一个不动。
    _needsAllFilesAccess = info.publicRoot.isNotEmpty && !info.writable;
    await _bindRoot(_privateRootPath);
    await _readIndex();
    await _purgeExpiredTrash();
    notifyListeners();
  }

  /// 把当前根目录的目录句柄与索引文件指到 [root]。
  ///
  /// 切存储位置时要整套重建：media/ trash/ backgrounds/ 三个目录、
  /// index.json 句柄，以及防系统相册扫描的 .nomedia。
  Future<void> _bindRoot(String root) async {
    _rootPath = root;
    _mediaDirectory = Directory('$root/media');
    await _mediaDirectory!.create(recursive: true);
    _trashDirectory = Directory('$root/trash');
    await _trashDirectory!.create(recursive: true);
    _backgroundDirectory = Directory('$root/backgrounds');
    await _backgroundDirectory!.create(recursive: true);
    _indexFile = File('$root/index.json');
    await _ensureHiddenMarkers();
  }

  /// 在媒体目录里放 .nomedia，避免系统相册把应用的媒体扫进去
  ///
  /// 根目录与 media/ 两处都放：扫描器可能只看其中一层。没有写权限时静默
  /// 忽略（私有目录本来也不会被扫）。
  Future<void> _ensureHiddenMarkers() async {
    for (final path in <String>[
      '$_rootPath/.nomedia',
      '$_rootPath/media/.nomedia',
    ]) {
      try {
        final marker = File(path);
        if (!await marker.exists()) await marker.writeAsString('');
      } catch (_) {
        // 没有写权限时忽略
      }
    }
  }

  /// 读取一份索引 JSON；文件不存在、损坏或顶层不是对象时返回 null。
  ///
  /// 与 [_readIndex] 的区别：这里不改内存状态，只给跨目录合并提供原始
  /// 文档，合并后可以只删掉已迁走的条目再写回，保留其余设置不动。
  Future<Map<String, dynamic>?> _readIndexJson(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map ? decoded.cast<String, dynamic>() : null;
    } catch (error) {
      debugPrint('读取索引失败 $path: $error');
      return null;
    }
  }

  /// 原子写一份 JSON：先写 .tmp，再删旧文件、rename 替换。
  ///
  /// 与 [_persist] 共用同一套顺序，避免写一半失败留下半截索引。
  /// 返回是否写成功：跨目录合并只有在公共索引落盘后才会删除内部副本。
  Future<bool> _writeJsonAtomic(File file, Map<String, dynamic> payload) async {
    try {
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(payload), flush: true);
      if (await file.exists()) await file.delete();
      await temp.rename(file.path);
      return true;
    } catch (error) {
      debugPrint('保存索引失败 ${file.path}: $error');
      return false;
    }
  }

  /// 申请「所有文件访问」权限（跳到系统设置页）
  ///
  /// 只是跳转，结果要等用户回来后调用 refreshStorageAccess 才知道。
  Future<void> requestAllFilesAccess() => _native.requestAllFilesAccess();

  /// 从系统设置返回 / 应用回到前台时调用：按权限切换存储根目录。
  ///
  /// 返回 true 表示当前已使用公共目录；false 表示当前使用内部目录。
  /// - 授权：把内部目录的库合并进公共目录（同名文件自动加 `_2` / `_3`
  ///   后缀，不覆盖已有文件），然后切到公共目录；
  /// - 撤销：不搬任何文件，索引与读写根目录切回内部目录；内部库可以是
  ///   空的，应用照常继续运行；
  /// - 已经在目标位置：只刷新授权状态，不重复迁移或重读索引。
  ///
  /// 同一时刻只执行一个切换：设置页的授权流程与回到前台的自动检测
  /// 可能同时触发，共用同一个 Future。
  Future<bool> refreshStorageAccess() {
    return _storageRefresh ??= _performStorageRefresh().whenComplete(() {
      _storageRefresh = null;
    });
  }

  Future<bool> _performStorageRefresh() async {
    // 测试指定的根目录不该被系统目录覆盖
    if (baseDirectory != null) return false;
    final info = await _native.storageInfo();
    final previousAll = _allFilesAccess;
    final previousNeeds = _needsAllFilesAccess;
    _allFilesAccess = info.allFilesAccess;
    _publicRootPath = info.publicRoot;
    final publicUsable = info.writable && info.publicRoot.isNotEmpty;

    if (!publicUsable) {
      // 取消权限：文件一个都不搬，只把索引/根目录切回内部目录继续用。
      _needsAllFilesAccess = info.publicRoot.isNotEmpty && !info.writable;
      final privateRoot = _privateRootPath.isNotEmpty
          ? _privateRootPath
          : info.privateRoot;
      final switching = privateRoot.isNotEmpty && _rootPath != privateRoot;
      if (switching) {
        final previous = _rootPath;
        await _bindRoot(privateRoot);
        await _readIndex();
        await _purgeExpiredTrash();
        debugPrint('存储权限已撤销，切换到内部目录：$previous → $_rootPath');
        // 换了一棵库：为新的媒体列表补一轮缩略图。
        unawaited(prewarmGridThumbnails());
      }
      if (switching ||
          previousAll != _allFilesAccess ||
          previousNeeds != _needsAllFilesAccess) {
        notifyListeners();
      }
      return false;
    }

    _needsAllFilesAccess = false;
    // 已经就在公共目录：只是去系统设置查看 / 重新授权，不需要再迁移
    // 或重读索引，刷新一下状态就够了。
    if (_rootPath == info.publicRoot) {
      if (previousAll != _allFilesAccess ||
          previousNeeds != _needsAllFilesAccess) {
        notifyListeners();
      }
      return true;
    }

    // 重新授权：先把内部目录的库读成快照（没有索引就跳过），再读公共
    // 索引并在上面合并，最后切到公共目录。
    final privateRoot = _privateRootPath.isNotEmpty
        ? _privateRootPath
        : info.privateRoot;
    Map<String, dynamic>? pendingJson;
    _LibrarySnapshot? pending;
    if (privateRoot.isNotEmpty && privateRoot != info.publicRoot) {
      final privateIndex = File('$privateRoot/index.json');
      if (await privateIndex.exists()) {
        await _bindRoot(privateRoot);
        await _readIndex();
        pendingJson = await _readIndexJson(privateIndex.path);
        pending = _snapshotLibrary();
        // 首次迁移：公共索引先用内部索引打底，保留主题 / 列数 / 相册样式。
        await _seedPublicIndexFromPrivate(privateRoot, info.publicRoot);
      }
    }
    final previous = _rootPath;
    await _bindRoot(info.publicRoot);
    await _readIndex();
    if (pending != null) await _mergeLibrary(pending, pendingJson);
    await _purgeExpiredTrash();
    notifyListeners();
    debugPrint('存储目录已切换到公共目录：$previous → $_rootPath');
    // 公共目录里的媒体可能比之前的私有库多：为新列表补一轮缩略图。
    unawaited(prewarmGridThumbnails());
    return true;
  }

  /// 应用回到前台时调用：重新探测权限，需要时切换根目录。
  ///
  /// 与 [refreshStorageAccess] 的区别：先做一次轻量判断，避免每次回到
  /// 前台都重读索引；真正的切换仍走同一个串行入口。
  Future<void> syncStorageAccess() async {
    if (baseDirectory != null) return;
    if (_storageRefresh != null) return;
    final info = await _native.storageInfo();
    final publicUsable = info.writable && info.publicRoot.isNotEmpty;
    final onPublic = _publicRootPath.isNotEmpty && _rootPath == _publicRootPath;
    final needsSwitch = publicUsable ? !onPublic : onPublic;
    if (needsSwitch) {
      await refreshStorageAccess();
      return;
    }
    final previousAll = _allFilesAccess;
    final previousNeeds = _needsAllFilesAccess;
    _publicRootPath = info.publicRoot;
    _allFilesAccess = info.allFilesAccess;
    _needsAllFilesAccess = info.publicRoot.isNotEmpty && !info.writable;
    if (previousAll != _allFilesAccess ||
        previousNeeds != _needsAllFilesAccess) {
      notifyListeners();
    }
  }

  /// 复制当前资料库的内容与相册样式，供切换根目录后合并。
  ///
  /// 媒体条目不可变，浅拷贝列表即可；相册的 itemIds 会被合并逻辑修改，
  /// 必须逐本复制，不能把原 Album 对象直接带过去。
  _LibrarySnapshot _snapshotLibrary() {
    return _LibrarySnapshot(
      rootPath: _rootPath,
      items: List<MediaItem>.of(_items),
      albums: <Album>[
        for (final album in _albums)
          Album(
            id: album.id,
            name: album.name,
            createdAt: album.createdAt,
            itemIds: List<String>.of(album.itemIds),
            coverItemId: album.coverItemId,
          ),
      ],
      trash: List<TrashEntry>.of(_trash),
      cardStyles: Map<String, AlbumCardStyle>.of(_cardStyles),
      cardTextAligns: Map<String, AlbumCardTextAlign>.of(_cardTextAligns),
      cardPhotoCounts: Map<String, int>.of(_cardPhotoCounts),
    );
  }

  /// 公共索引不存在时，用内部索引打底。
  ///
  /// 只复制 `index.json` 本身：这样主题、列数、相册样式、背景配置等设置
  /// 能跟着首次迁移过去；媒体 / 回收站文件仍由 [_mergeLibrary] 按条目复制
  /// （公共目录已有同名文件时会自动改名）。
  Future<void> _seedPublicIndexFromPrivate(
    String privateRoot,
    String publicRoot,
  ) async {
    if (privateRoot.isEmpty || privateRoot == publicRoot) return;
    final target = File('$publicRoot/index.json');
    if (await target.exists()) return;
    final source = File('$privateRoot/index.json');
    if (!await source.exists()) return;
    try {
      await target.parent.create(recursive: true);
      await source.copy(target.path);
    } catch (error) {
      debugPrint('复制内部索引到公共目录失败: $error');
    }
  }

  /// 把内部目录的 [source] 合并进当前根目录（公共目录）。
  ///
  /// - 条目按 id 去重；新条目复制文件，目标同名时改用 `_2` / `_3` 后缀，
  ///   绝不覆盖公共目录已有文件；
  /// - 已有相册只加入这次新复制过来的条目，内部新建的相册整册并入；
  /// - 回收站按条目 id 去重，文件同样避开同名；
  /// - 成功迁走的条目从 [sourceIndexJson] 删掉后写回内部索引，内部库
  ///   只留下迁移失败的内容；公共索引已有的设置和收藏不被覆盖。
  ///
  /// 返回是否改动了公共索引。
  Future<bool> _mergeLibrary(
    _LibrarySnapshot source,
    Map<String, dynamic>? sourceIndexJson,
  ) async {
    var changed = false;
    final publicById = <String, MediaItem>{
      for (final item in _items) item.id: item,
    };
    final mergedItemIds = <String>{};
    final newItemIds = <String>{};

    for (final item in source.items) {
      final existing = publicById[item.id];
      if (existing != null) {
        if (item.isBundle) {
          mergedItemIds.add(item.id);
          continue;
        }
        // 公共索引里有记录但文件不在了：用内部目录的副本补上。
        if (await File('$_rootPath/${existing.relativePath}').exists()) {
          mergedItemIds.add(item.id);
          continue;
        }
        final repaired = await _copyIntoCurrentRoot(
          source.rootPath,
          item.relativePath,
        );
        if (repaired == null) continue;
        final index = _items.indexOf(existing);
        if (index >= 0) {
          final updated = existing.copyWith(relativePath: repaired);
          _items[index] = updated;
          publicById[item.id] = updated;
          changed = true;
        }
        mergedItemIds.add(item.id);
        continue;
      }

      if (item.isBundle) {
        _items.add(item);
        publicById[item.id] = item;
        mergedItemIds.add(item.id);
        newItemIds.add(item.id);
        changed = true;
        continue;
      }

      final copied = await _copyIntoCurrentRoot(
        source.rootPath,
        item.relativePath,
      );
      if (copied == null) continue;
      final merged = item.copyWith(relativePath: copied);
      _items.add(merged);
      publicById[item.id] = merged;
      mergedItemIds.add(item.id);
      newItemIds.add(item.id);
      changed = true;
    }

    // 相册：已有相册只补这次新复制进来的条目；内部新建的相册整册合并。
    final albumsById = <String, Album>{
      for (final album in _albums) album.id: album,
    };
    for (final sourceAlbum in source.albums) {
      final target = albumsById[sourceAlbum.id];
      if (target != null) {
        final additions = <String>[
          for (final id in sourceAlbum.itemIds)
            if (newItemIds.contains(id) && !target.itemIds.contains(id)) id,
        ];
        if (additions.isNotEmpty) {
          target.itemIds.insertAll(0, additions);
          changed = true;
        }
        continue;
      }
      final itemIds = <String>[
        for (final id in sourceAlbum.itemIds)
          if (publicById.containsKey(id)) id,
      ];
      final cover = sourceAlbum.coverItemId;
      final album = Album(
        id: sourceAlbum.id,
        name: sourceAlbum.name,
        createdAt: sourceAlbum.createdAt,
        itemIds: itemIds,
        coverItemId: cover != null && publicById.containsKey(cover)
            ? cover
            : null,
      );
      _albums.add(album);
      albumsById[album.id] = album;
      final style = source.cardStyles[album.id];
      if (style != null) _cardStyles[album.id] = style;
      final align = source.cardTextAligns[album.id];
      if (align != null) _cardTextAligns[album.id] = align;
      final count = source.cardPhotoCounts[album.id];
      if (count != null) _cardPhotoCounts[album.id] = count;
      changed = true;
    }

    // 回收站：已在公共库或公共回收站里的条目直接去掉内部副本。
    final publicTrashIds = <String>{for (final entry in _trash) entry.item.id};
    final mergedTrashIds = <String>{};
    for (final entry in source.trash) {
      final id = entry.item.id;
      if (publicTrashIds.contains(id) || publicById.containsKey(id)) {
        mergedTrashIds.add(id);
        continue;
      }
      if (entry.item.isBundle) {
        _trash.add(entry);
        mergedTrashIds.add(id);
        changed = true;
        continue;
      }
      final copied = await _copyIntoCurrentRoot(
        source.rootPath,
        entry.item.relativePath,
      );
      if (copied == null) continue;
      _trash.add(
        TrashEntry(
          item: entry.item.copyWith(relativePath: copied),
          deletedAt: entry.deletedAt,
          albumIds: entry.albumIds,
        ),
      );
      mergedTrashIds.add(id);
      changed = true;
    }

    if (newItemIds.isNotEmpty) _sortItems();

    // 先把合并结果落盘，再删内部副本：中途崩溃或写盘失败时内部索引还在，
    // 下次按 id 跳过已合并项，最多多复制一次，不会丢照片。
    await _cleanupIndex();
    // 首次迁移时公共索引是从内部索引复制的，背景副本文件还没跟过来；
    // 等媒体就位后按条目重新生成，设置里的旧路径会被替换。
    await _ensureBackgroundCopies();
    final saved = await _persist();
    if (!saved) {
      debugPrint('合并结果未能写入公共索引，保留内部副本等待重试');
      return changed;
    }

    // 成功迁走后删除内部副本；删不掉的继续留在内部索引里，下次再试。
    final removedItemIds = <String>{};
    for (final item in source.items) {
      if (!mergedItemIds.contains(item.id)) continue;
      if (item.isBundle ||
          await _deleteIfExists('${source.rootPath}/${item.relativePath}')) {
        removedItemIds.add(item.id);
      }
    }
    final removedTrashIds = <String>{};
    for (final entry in source.trash) {
      if (!mergedTrashIds.contains(entry.item.id)) continue;
      if (entry.item.isBundle ||
          await _deleteIfExists(
            '${source.rootPath}/${entry.item.relativePath}',
          )) {
        removedTrashIds.add(entry.item.id);
      }
    }
    await _stripMergedFromPrivateIndex(
      sourceIndexJson,
      source.rootPath,
      removedItemIds,
      removedTrashIds,
    );
    return changed;
  }

  /// 把 [sourceRoot]/[relativePath] 复制到当前根目录的同名位置。
  ///
  /// 目标已存在时自动改用 `<原名>_2.<扩展名>`、`_3`…，返回新的相对
  /// 路径；源文件不存在或复制失败时返回 null。
  Future<String?> _copyIntoCurrentRoot(
    String sourceRoot,
    String relativePath,
  ) async {
    if (relativePath.isEmpty) return null;
    final normalized = relativePath.replaceAll('\\', '/');
    final slash = normalized.lastIndexOf('/');
    final dir = slash < 0 ? '' : normalized.substring(0, slash + 1);
    final name = slash < 0 ? normalized : normalized.substring(slash + 1);
    try {
      final source = File('$sourceRoot/$normalized');
      if (!await source.exists()) return null;
      var targetRelative = normalized;
      if (await File('$_rootPath/$normalized').exists()) {
        final dot = name.lastIndexOf('.');
        final base = dot > 0 ? name.substring(0, dot) : name;
        final ext = dot > 0 ? name.substring(dot) : '';
        var suffix = 2;
        String candidate;
        do {
          candidate = '${base}_$suffix$ext';
          suffix++;
        } while (await File('$_rootPath/$dir$candidate').exists());
        targetRelative = '$dir$candidate';
      }
      final target = File('$_rootPath/$targetRelative');
      await target.parent.create(recursive: true);
      await source.copy(target.path);
      return targetRelative;
    } catch (error) {
      debugPrint('复制文件失败 $sourceRoot/$relativePath: $error');
      return null;
    }
  }

  /// 删除文件；不存在也算成功。失败返回 false，让调用方保留索引条目。
  Future<bool> _deleteIfExists(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
      return true;
    } catch (error) {
      debugPrint('删除内部目录副本失败 $path: $error');
      return false;
    }
  }

  /// 从内部索引 JSON 里删掉已迁走的条目，其余设置原样写回。
  ///
  /// 只动 items / albums.itemIds / trash / 虚拟封面与顺序里的引用；
  /// 主题、背景、列数等设置保持不变，取消权限后仍按原来的偏好运行。
  Future<void> _stripMergedFromPrivateIndex(
    Map<String, dynamic>? json,
    String privateRoot,
    Set<String> removedItemIds,
    Set<String> removedTrashIds,
  ) async {
    if (json == null || privateRoot.isEmpty) return;
    if (removedItemIds.isEmpty && removedTrashIds.isEmpty) return;

    final items = json['items'];
    if (items is List) {
      items.removeWhere((raw) {
        final id = raw is Map ? raw['id'] : null;
        return id is String && removedItemIds.contains(id);
      });
    }
    final albums = json['albums'];
    if (albums is List) {
      for (final raw in albums) {
        if (raw is! Map) continue;
        final ids = raw['itemIds'];
        if (ids is List) {
          ids.removeWhere(
            (id) => removedItemIds.contains(id?.toString() ?? ''),
          );
        }
        final cover = raw['coverItemId'];
        if (cover is String && removedItemIds.contains(cover)) {
          raw.remove('coverItemId');
        }
      }
    }
    final trash = json['trash'];
    if (trash is List) {
      trash.removeWhere((raw) {
        final item = raw is Map ? raw['item'] : null;
        final id = item is Map ? item['id'] : null;
        return id is String && removedTrashIds.contains(id);
      });
    }
    final settings = json['settings'];
    if (settings is Map) {
      final covers = settings['albumCardCoverItemIds'];
      if (covers is Map) {
        covers.removeWhere(
          (_, value) => removedItemIds.contains(value?.toString() ?? ''),
        );
      }
      final orders = settings['virtualCardOrders'];
      if (orders is Map) {
        for (final key in orders.keys.toList()) {
          final list = orders[key];
          if (list is List) {
            list.removeWhere(
              (id) => removedItemIds.contains(id?.toString() ?? ''),
            );
          }
        }
      }
    }
    await _writeJsonAtomic(File('$privateRoot/index.json'), json);
  }

  /// 解析 index.json，按 items / albums / settings / trash 四段分别容错。
  ///
  /// 容错分三层：
  /// 1. 单条记录解析失败只跳过这一条（最要紧的是兼容升级后新增或改名的字段）；
  /// 2. 某个字段类型不对（不是 List / Map）就整段忽略，沿用默认值；
  /// 3. 整个文件读不出来（损坏、编码错误）时备份旧文件，再按 media/ 重建。
  ///
  /// 读完会调 _cleanupIndex 做一次自愈。索引不存在时直接写一份空索引。
  Future<void> _readIndex() async {
    final file = _indexFile;
    if (file == null) return;
    // 重读索引（切目录 / 外部改动 / 损坏重建）一律以磁盘为准，
    // 先清掉内存里的旧样式与文字位置，避免磁盘上已删除的配置继续生效。
    _cardStyles.clear();
    _cardTextAligns.clear();
    _cardPhotoCounts.clear();
    _virtualCardCovers.clear();
    _virtualCardOrders.clear();
    _backgroundSetting = null;
    _favoritesBackground = null;
    _unfiledBackground = null;
    _albumBackgrounds.clear();
    if (!await file.exists()) {
      // 索引被外部删掉了：内存也要跟着空，下面再落一份空索引，
      // 后面各处的「读不到就当空」才有一致语义。
      _items.clear();
      _albums.clear();
      _trash.clear();
      await _persist();
      return;
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      // 顶层不是 Map：文件结构已经不对，但内容还算合法 JSON，这里直接
      // 返回（不备份也不重建），内存保持为空
      if (decoded is! Map) {
        _items.clear();
        _albums.clear();
        _trash.clear();
        return;
      }
      final map = decoded.cast<String, dynamic>();
      // 列表在解析前清空、在同一段同步代码里重新填好（中间没有 await），
      // 界面不会读到「只清了一半」的中间态；reload 也因此不需要提前清空。
      final items = map['items'];
      _items.clear();
      if (items is List) {
        for (final raw in items) {
          if (raw is! Map) continue;
          try {
            final item = MediaItem.fromJson(raw.cast<String, dynamic>());
            // 项目束没有独立文件，relativePath 本来就为空
            if (item.id.isEmpty) continue;
            // 没有相对路径就定位不到文件；项目束本来就没有独立文件，放行
            if (!item.isBundle && item.relativePath.isEmpty) continue;
            _items.add(item);
          } catch (error) {
            // 升级后旧记录字段可能不兼容：跳过坏条目，不让整份索引失效
            debugPrint('跳过损坏的媒体记录: $error');
          }
        }
      }
      final storedAlbums = map['albums'];
      _albums.clear();
      if (storedAlbums is List) {
        for (final raw in storedAlbums) {
          if (raw is! Map) continue;
          try {
            final album = Album.fromJson(raw.cast<String, dynamic>());
            if (album.id.isEmpty) continue;
            _albums.add(album);
          } catch (error) {
            debugPrint('跳过损坏的相册记录: $error');
          }
        }
      }
      final settings = map['settings'];
      if (settings is Map) {
        // 设置逐项读、逐项兜底：老版本索引里没有这些键，缺了就沿用默认值
        final theme = settings['theme']?.toString();
        _themeMode = ThemeModeSetting.values.firstWhere(
          (mode) => mode.name == theme,
          orElse: () => ThemeModeSetting.system,
        );
        // 语言是新键：老索引没有它时按跟随系统读，未知值同样兜底。
        _language = AppLanguage.fromName(settings['language']);
        // 玻璃外观是新键：老索引没有它，按关闭处理，不改变旧用户观感。
        _glassEnabled = settings['glassEnabled'] == true;
        // 月光主题：老索引缺键时关闭。
        _moonlightThemeEnabled = settings['moonlightThemeEnabled'] == true;
        // 月光本身（三层月晕）：老索引缺键时按开启读，保持原有观感。
        _moonlightGlowEnabled = settings['moonlightGlowEnabled'] != false;
        // 背景图：老索引缺键时视为未设置；指向已删除图片的配置先保留，
        // 渲染层会退回底色，用户恢复图片后背景也会跟着回来。
        _backgroundSetting = BackgroundSetting.fromJson(
          settings['backgroundImage'],
        );
        // 收藏页是虚拟分组，背景单独存一份。
        _favoritesBackground = BackgroundSetting.fromJson(
          settings['favoritesBackgroundImage'],
        );
        // 未分类同样是虚拟分组，背景也单独存一份。
        _unfiledBackground = BackgroundSetting.fromJson(
          settings['unfiledBackgroundImage'],
        );
        _albumBackgrounds.clear();
        final albumBackgrounds = settings['albumBackgroundImages'];
        if (albumBackgrounds is Map) {
          albumBackgrounds.forEach((key, value) {
            final albumId = key.toString();
            // 相册已经不存在时直接丢弃，避免索引里堆悬空配置
            if (!_albums.any((album) => album.id == albumId)) return;
            final parsed = BackgroundSetting.fromJson(value);
            if (parsed != null) _albumBackgrounds[albumId] = parsed;
          });
        }
        // 开关按「等于 true 才算开」读：缺键、旧值类型写错都回落到 false。
        // 两个雪主题已合并：老索引里只要「雪」或「雪 2.0」任一开启，
        // 升级后都落到同一个雪主题上；雪 2.0 开启过的用户继续使用其
        // 冰川配色，原雪用户则保留冰蓝配色。
        _snowEnabled =
            settings['snowEnabled'] == true ||
            settings['snow2ThemeEnabled'] == true;
        _snow2Palette =
            settings['snow2Palette'] == true ||
            settings['snow2ThemeEnabled'] == true;
        _stormEnabled = settings['stormEnabled'] == true;
        final stormDensity = settings['stormDensity'];
        if (stormDensity is num) {
          // 下限 0.2 而不是 0：开着的雷雨不该出现「一滴雨都没有」的空档；
          // 上限 0.5 是给内容留可读性——再密雨幕就把整页糊住了。
          _stormDensity = stormDensity.toDouble().clamp(0.2, 0.5);
        }
        final stormWind = settings['stormWind'];
        if (stormWind is num) {
          _stormWind = stormWind.toDouble().clamp(0.0, 2.0);
        }
        final stormRate = settings['stormRate'];
        if (stormRate is num) {
          _stormRate = stormRate.toDouble().clamp(0.0, 2.0);
        }
        if (theme == 'snow') {
          // 旧版本「雪」是第 4 种主题：迁移成「基础模式跟随系统 + 飘雪开启」
          _themeMode = ThemeModeSetting.system;
          _snowEnabled = true;
        }
        final snowDensity = settings['snowDensity'];
        if (snowDensity is num) {
          // 0.2 是小雪，3.0 是能堆出纵深的暴雪；两层雪共用这个值。
          _snowDensity = snowDensity.toDouble().clamp(0.2, 3.0);
        }
        final snowSpeed = settings['snowSpeed'];
        if (snowSpeed is num) {
          // 0.2~2.0：慢雪到紧凑的雪；缺键时沿用 1.0。
          // 旧索引里大于 2.0 的值也在这里收回上限。
          _snowSpeed = snowSpeed.toDouble().clamp(0.2, 2.0);
        }
        final crystalSpeed = settings['snowCrystalSpeed'];
        if (crystalSpeed is num) {
          _snowCrystalSpeed = crystalSpeed.toDouble().clamp(0.2, 4.0);
        } else if (snowSpeed is num) {
          // 旧版本只有一个雪速：升级后圆粒与冰晶都沿用这个值。
          _snowCrystalSpeed = _snowSpeed;
        }
        final moonlightStarCount = settings['moonlightStarCount'];
        if (moonlightStarCount is num) {
          // 0~160：太多会盖住内容，太少夜空会空。
          _moonlightStarCount = moonlightStarCount.toInt().clamp(0, 160);
        }
        final moonlightStarRate = settings['moonlightStarRate'];
        if (moonlightStarRate is num) {
          // 0 = 星星静止；3 约等于最快每一两秒闪一次。
          _moonlightStarRate = moonlightStarRate.toDouble().clamp(0.0, 3.0);
        }
        final moonlightMeteorCount = settings['moonlightMeteorCount'];
        if (moonlightMeteorCount is num) {
          _moonlightMeteorCount = moonlightMeteorCount.toInt().clamp(0, 8);
        }
        final moonlightMeteorRate = settings['moonlightMeteorRate'];
        if (moonlightMeteorRate is num) {
          _moonlightMeteorRate = moonlightMeteorRate.toInt().clamp(1, 4);
        }
        final columns = settings['columns'];
        if (columns is num) {
          _columns = columns.toInt().clamp(minColumns, maxColumns);
        }
        final albumColumns = settings['albumColumns'];
        if (albumColumns is num) {
          _albumColumns = albumColumns.toInt().clamp(
            minAlbumColumns,
            maxAlbumColumns,
          );
        }
        // 每张卡片各自的样式；未知样式名、已删除相册的 key 都忽略。
        final cardStyles = settings['albumCardStyles'];
        if (cardStyles is Map) {
          _cardStyles.clear();
          final valid = _validCardKeys;
          cardStyles.forEach((key, value) {
            final name = key.toString();
            if (!valid.contains(name)) return;
            final style = _cardStyleByName(value);
            if (style != null) _cardStyles[name] = style;
          });
        } else {
          // 旧版本只有一个全局样式键：没有新键时把它迁移到当前所有卡片上，
          // 之后每张卡片都能独立修改；写入新索引后旧键自然消失。
          final legacy = _cardStyleByName(settings['albumCardStyle']);
          if (legacy != null && legacy != AlbumCardStyle.classic) {
            for (final key in _validCardKeys) {
              _cardStyles[key] = legacy;
            }
          }
        }
        // 每张卡片的底部文字位置；缺键 / 未知值都按靠左处理。
        final cardTextAligns = settings['albumCardTextAligns'];
        if (cardTextAligns is Map) {
          final valid = _validCardKeys;
          cardTextAligns.forEach((key, value) {
            final name = key.toString();
            if (!valid.contains(name)) return;
            final align = _cardTextAlignByName(value);
            if (align != null && align != AlbumCardTextAlign.left) {
              _cardTextAligns[name] = align;
            }
          });
        }
        // 每张卡片的图片数量；缺键 / 越界值按上限处理。
        final cardPhotoCounts = settings['albumCardPhotoCounts'];
        if (cardPhotoCounts is Map) {
          final valid = _validCardKeys;
          cardPhotoCounts.forEach((key, value) {
            final name = key.toString();
            if (!valid.contains(name) || value is! num) return;
            final count = value.toInt().clamp(
              minAlbumCardPhotos,
              maxAlbumCardPhotos,
            );
            if (count != maxAlbumCardPhotos) {
              _cardPhotoCounts[name] = count;
            }
          });
        }
        // 收藏 / 未分类的自定义封面。只接受仍存在的项，并校验它确实还在
        // 对应分组里，避免相册变动后留下悬空封面。
        final cardCovers = settings['albumCardCoverItemIds'];
        if (cardCovers is Map) {
          _virtualCardCovers.clear();
          cardCovers.forEach((key, value) {
            final name = key.toString();
            if (!_isVirtualCardKey(name)) return;
            final itemId = value?.toString() ?? '';
            if (itemId.isEmpty) return;
            if (_isInVirtualGroup(name, itemId)) {
              _virtualCardCovers[name] = itemId;
            }
          });
        }
        // 收藏 / 未分类的集合内顺序。只接受虚拟 key 和当前仍存在的项，
        // 并去掉重复 id；成员变化后留下的悬空 id 在这里就被过滤掉。
        final virtualOrders = settings['virtualCardOrders'];
        if (virtualOrders is Map) {
          _virtualCardOrders.clear();
          virtualOrders.forEach((key, value) {
            final name = key.toString();
            if (!_isVirtualCardKey(name) || value is! List) return;
            final ids = <String>[];
            final seen = <String>{};
            for (final raw in value) {
              final id = raw?.toString() ?? '';
              if (id.isEmpty || !seen.add(id)) continue;
              if (!_isInVirtualGroup(name, id)) continue;
              ids.add(id);
            }
            if (ids.isNotEmpty) _virtualCardOrders[name] = ids;
          });
        }
        final detailColumns = settings['detailColumns'];
        if (detailColumns is num) {
          _detailColumns = detailColumns.toInt().clamp(minColumns, maxColumns);
        }
        final trashColumns = settings['trashColumns'];
        if (trashColumns is num) {
          _trashColumns = trashColumns.toInt().clamp(
            minColumns,
            maxTrashColumns,
          );
        }
        // 默认值为 true 的项不能用「== true」读，否则缺键会被改成 false
        _moveInsert = settings['moveInsert'] as bool? ?? _moveInsert;
        _flatView = settings['flatView'] as bool? ?? _flatView;
        // 旧索引没有这些键：保持默认显示，升级后界面不变。
        _showKindBar = settings['showKindBar'] as bool? ?? _showKindBar;
        _showAlbumBar = settings['showAlbumBar'] as bool? ?? _showAlbumBar;
        _aiCardVisible = settings['aiCardVisible'] as bool? ?? _aiCardVisible;
        // 相册找相似的规则：旧索引缺键时保留默认值。
        final similarThreshold = settings['albumSimilarThreshold'];
        if (similarThreshold is num) {
          _albumSimilarThreshold = similarThreshold.toDouble().clamp(
            minAlbumSimilarThreshold,
            maxAlbumSimilarThreshold,
          );
        }
        final similarGroupSize = settings['albumSimilarGroupSize'];
        if (similarGroupSize is num) {
          _albumSimilarGroupSize = similarGroupSize.toInt().clamp(
            minAlbumSimilarGroupSize,
            maxAlbumSimilarGroupSize,
          );
        }
        final similarQueryLimit = settings['albumSimilarQueryLimit'];
        if (similarQueryLimit is num) {
          _albumSimilarQueryLimit = similarQueryLimit.toInt().clamp(
            minAlbumSimilarQueryLimit,
            maxAlbumSimilarQueryLimit,
          );
        }
        // 智能整理的阈值：旧索引缺键时保留默认 0.86。
        final organizeThreshold = settings['smartOrganizeThreshold'];
        if (organizeThreshold is num) {
          _smartOrganizeThreshold = organizeThreshold.toDouble().clamp(
            minSmartOrganizeThreshold,
            maxSmartOrganizeThreshold,
          );
        }
        // 旧索引里的 masonryEnabled 已废弃：瀑布流现在由列数自动推导，
        // 读到该键也不再恢复开关。
        final systemColumns = settings['systemColumns'];
        if (systemColumns is num) {
          _systemColumns = systemColumns.toInt().clamp(
            minSystemColumns,
            maxSystemColumns,
          );
        }
        final cardOrder = settings['cardOrder'];
        if (cardOrder is List) {
          // 整体替换而不是追加；里面失效的相册 key 交给 orderedCardKeys 过滤
          _cardOrder
            ..clear()
            ..addAll(cardOrder.map((key) => key.toString()));
        }
      }
      final storedTrash = map['trash'];
      _trash.clear();
      if (storedTrash is List) {
        for (final raw in storedTrash) {
          if (raw is! Map) continue;
          try {
            _trash.add(TrashEntry.fromJson(raw.cast<String, dynamic>()));
          } catch (error) {
            debugPrint('跳过损坏的回收站记录: $error');
          }
        }
      }
      // 读完先自愈（补文件大小、清失效 id），再交给上层通知界面
      await _cleanupIndex();
      // 旧版本的背景只引用媒体条目；升级后在这里补一份独立副本，
      // 之后删除原图也不会把背景退回到主题底色。
      if (await _ensureBackgroundCopies()) await _persist();
    } catch (error) {
      debugPrint('读取相册索引失败: $error');
      // 索引彻底读不出来（升级不兼容 / 文件损坏）：备份后再按 media/ 重建，
      // 避免界面在异常数据上反复重建失败。
      await _backupBrokenIndex();
      await _rebuildIndexFromDisk();
    }
  }

  /// 把损坏的索引改名留档，避免下次启动继续读坏数据。
  ///
  /// 文件名带毫秒时间戳：反复损坏时不会互相覆盖，也方便用户反馈问题时取证。
  /// rename 失败只打日志——原文件还在原地，下次启动仍会再走一遍重建。
  Future<void> _backupBrokenIndex() async {
    final file = _indexFile;
    if (file == null) return;
    try {
      if (!await file.exists()) return;
      final stamp = DateTime.now().millisecondsSinceEpoch;
      await file.rename('$_rootPath/index.broken-$stamp.json');
    } catch (error) {
      debugPrint('备份损坏索引失败: $error');
    }
  }

  /// 按 media/ 目录里的文件重建索引（相册与回收站会清空，但媒体文件不丢）。
  ///
  /// 只能靠扩展名判断类型，拍摄时间拿不到就用文件修改时间；新生成的 id 与
  /// 原来的对不上，所以相册归属、收藏、项目束都会丢——这是最后兜底手段。
  Future<void> _rebuildIndexFromDisk() async {
    _items.clear();
    _albums.clear();
    _trash.clear();
    final folder = _mediaDirectory;
    if (folder == null) return;
    try {
      if (!await folder.exists()) {
        // 连 media/ 都没有：写一份空索引，下次启动有个确定的起点
        await _persist();
        return;
      }
      final files = <File>[];
      await for (final entity in folder.list()) {
        if (entity is File) files.add(entity);
      }
      // 文件名前缀是导入时的微秒时间戳，按路径倒序≈按导入时间从新到旧
      files.sort((a, b) => b.path.compareTo(a.path));
      for (final file in files) {
        final name = file.uri.pathSegments.isEmpty
            ? ''
            : file.uri.pathSegments.last;
        if (name.isEmpty) continue;
        try {
          final stat = await file.stat();
          final video = _looksLikeVideo(name);
          _items.add(
            MediaItem(
              id: _generateId(),
              fileName: name,
              relativePath: 'media/$name',
              kind: video ? MediaKind.video : MediaKind.image,
              sizeBytes: stat.size,
              createdAt: stat.modified,
              addedAt: stat.modified,
              mimeType: video ? 'video/mp4' : 'image/jpeg',
            ),
          );
        } catch (error) {
          debugPrint('重建索引时跳过 $name: $error');
        }
      }
      _sortItems();
      await _persist();
    } catch (error) {
      debugPrint('重建索引失败: $error');
    }
  }

  /// 删除已经不存在的文件、修复相册里失效的 ID、补全文件大小。
  ///
  /// 每次 load 都会跑一遍：索引可能被外部改动（用户用文件管理器删了文件、
  /// 换机恢复时漏拷），与其让界面显示打不开的图，不如在这里静默修掉。
  ///
  /// 有改动才写盘；判定依据是局部变量 changed，不逐项调 _persist。
  Future<void> _cleanupIndex() async {
    final missing = <MediaItem>[];
    var changed = false;
    for (var i = 0; i < _items.length; i++) {
      final item = _items[i];
      // 项目束没有独立文件，只看内部图片是否还在（下面统一处理）
      if (item.isBundle) {
        final alive = item.bundleItemIds.where(
          (id) => _items.any((other) => other.id == id),
        );
        if (alive.isEmpty) {
          missing.add(item);
          changed = true;
        } else if (alive.length != item.bundleItemIds.length) {
          _items[i] = item.copyWith(
            bundleItemIds: alive.toList(growable: false),
            sizeBytes: _items
                .where((other) => alive.contains(other.id))
                .fold<int>(0, (sum, other) => sum + other.sizeBytes),
          );
          changed = true;
        }
        continue;
      }
      final file = fileOf(item);
      if (!await file.exists()) {
        missing.add(item);
        continue;
      }
      if (item.sizeBytes <= 0) {
        try {
          final length = await file.length();
          _items[i] = item.copyWith(sizeBytes: length);
          changed = true;
        } catch (_) {
          // 忽略
        }
      }
    }
    if (missing.isNotEmpty) {
      _items.removeWhere(missing.contains);
      changed = true;
    }
    // 孤儿：所属项目束已经没了，就把内部图片放回「图片」页
    final bundleIds = _items
        .where((item) => item.isBundle)
        .map((item) => item.id)
        .toSet();
    for (var i = 0; i < _items.length; i++) {
      final parent = _items[i].bundleId;
      if (parent != null && !bundleIds.contains(parent)) {
        _items[i] = _items[i].copyWith(bundleId: null);
        changed = true;
      }
    }
    // 子项反向链接：以项目束的 bundleItemIds 为准补齐 / 修正。
    // 旧版本再次打包（吸收项目束）后，被吸收的子图可能还指向已经删除的
    // 旧束；只按 bundleId 判断的筛选与编辑另存都会失准。
    final indexById = <String, int>{
      for (var i = 0; i < _items.length; i++) _items[i].id: i,
    };
    for (final bundle in _items) {
      if (!bundle.isBundle) continue;
      for (final childId in bundle.bundleItemIds) {
        final index = indexById[childId];
        if (index == null) continue;
        final child = _items[index];
        if (child.isBundle || child.bundleId == bundle.id) continue;
        _items[index] = child.copyWith(bundleId: bundle.id);
        changed = true;
      }
    }
    // 相册里的重复条目（如「项目束 + 内部图片」被加两次）每次加载都清一遍
    for (final album in _albums) {
      if (album.itemIds.length == album.itemIds.toSet().length) continue;
      final deduped = <String>[];
      final seen = <String>{};
      for (final id in album.itemIds) {
        if (seen.add(id)) deduped.add(id);
      }
      album.itemIds
        ..clear()
        ..addAll(deduped);
      changed = true;
    }
    if (changed) {
      for (final album in _albums) {
        album.itemIds.removeWhere((id) => !_items.any((item) => item.id == id));
        final cover = album.coverItemId;
        if (cover != null && !album.itemIds.contains(cover)) {
          album.coverItemId = null;
        }
      }
    }
    // 收藏 / 未分类的自定义封面：条目被删除、取消收藏或加入相册后都会失效，
    // 这里一并清掉，卡片会退回「最新一项」的默认封面。
    for (final key in _virtualCardCovers.keys.toList(growable: false)) {
      if (!_isInVirtualGroup(key, _virtualCardCovers[key]!)) {
        _virtualCardCovers.remove(key);
        changed = true;
      }
    }
    // 集合内顺序同样要随成员变化收敛：取消收藏、加入相册、删除条目后，
    // 旧 id 不应继续占着顺序表。
    for (final entry in _virtualCardOrders.entries.toList(growable: false)) {
      final before = entry.value.length;
      entry.value.removeWhere((id) => !_isInVirtualGroup(entry.key, id));
      if (entry.value.length != before) changed = true;
    }
    // 回收站里文件已被外部删掉的条目直接清掉
    final staleTrash = <TrashEntry>[];
    for (final entry in _trash) {
      if (!await fileOf(entry.item).exists()) staleTrash.add(entry);
    }
    if (staleTrash.isNotEmpty) {
      _trash.removeWhere(staleTrash.contains);
      changed = true;
    }
    _sortItems();
    if (changed) await _persist();
  }

  // ---- 索引落盘的合并与串行化 ----
  //
  // 设置页滑杆会按帧调用 setter（一次拖动可达 60 次/秒）。旧实现每次调用
  // 都整份写 index.json，会同时带来两个问题：
  // 1. 多个 `_writeJsonAtomic` 并发操作同一个 `.tmp`：写临时文件 → 删旧
  //    文件 → rename 这三步互相穿插时，可能把 index.json 删掉或留下损坏
  //    内容；
  // 2. fsync 整份索引的耗时远超一帧预算，连续拖动时写盘任务越积越多。
  //
  // 现在把落盘合并成一条串行流水线：调用方只登记「有未落盘的变更」，真正
  // 写盘时再取那一刻的最新快照。同一时间最多一个写在跑；写的过程中新来的
  // 请求合并成一次补写，并在两次写之间限速。

  /// 连续两轮写盘之间的最小间隔。
  ///
  /// 把拖动滑杆时 60 次/秒的调用压到约 6 次/秒；松手后最多等这么久就会
  /// 落盘。离散操作（收藏、开关）的首轮写入不受影响，仍然立即开始。
  static const Duration _persistCoalesceWindow = Duration(milliseconds: 160);

  /// 是否有尚未写入磁盘的变更。
  bool _persistDirty = false;

  /// 串行写盘任务是否正在运行（含等待限速窗口的时间）。
  bool _persistPumping = false;

  /// 等待「自己这次变更已落盘」的调用方共用的完成器。
  Completer<bool>? _persistCompleter;

  /// 上一轮写盘结束的时刻；用单调时钟，避免系统时间跳变。
  Duration? _persistLastWriteAt;

  /// 单调时钟，只用于给合并写限速。
  final Stopwatch _persistClock = Stopwatch()..start();

  /// 已完成的写盘次数；只用于测试「高频调用被合并」。
  @visibleForTesting
  int debugIndexWriteCount = 0;

  /// 把整份状态写回 index.json（高频调用会被合并，见上方字段说明）。
  ///
  /// 每次全量重写而不做增量：数据量不大，全量写足够快，换来「磁盘内容永远
  /// 等于一份完整快照」，不用维护增量日志的一致性。
  ///
  /// 原子性：先写 `<索引>.tmp`（flush: true 保证内容真的落到磁盘），再删旧
  /// 文件、rename 替换。先删是因为部分平台不允许 rename 覆盖已存在的文件。
  ///
  /// 返回值语义：调用时只登记脏标记，真正的写盘在串行流水线里取最新快照；
  /// 返回的 Future 完成时，调用前的内存状态一定已经写进磁盘。同一轮里的
  /// 所有调用共享同一个 Future，所以 60 次滑杆变化只需要 1~2 次磁盘写。
  ///
  /// 失败语义：只 debugPrint、不抛出——内存里的修改已经生效，不该因为一次
  /// 磁盘错误把当前操作（可能正在动画/拖拽）打断。返回是否写成功；
  /// 跨目录合并据此决定能不能删除内部副本。
  Future<bool> _persist() {
    if (_indexFile == null) return Future<bool>.value(false);
    _persistDirty = true;
    final completer = _persistCompleter ??= Completer<bool>();
    if (!_persistPumping) {
      _persistPumping = true;
      // microtask 而不是直接调用：先把「正在写」标记立起来，再让循环
      // 有机会同步跑完（否则标记会在 finally 里被清空后又被覆盖）。
      scheduleMicrotask(_runPersistPump);
    }
    return completer.future;
  }

  /// 串行写盘循环：最多一个写在跑；写的过程中新来的变更合并成一次补写。
  ///
  /// 循环退出与完成器回调之间没有 await，因此晚到的 [_persist] 调用
  /// 不会接到一个已经结束的 Completer 上，而是登记进下一轮。
  Future<void> _runPersistPump() async {
    var ok = true;
    try {
      while (_persistDirty) {
        final last = _persistLastWriteAt;
        if (last != null) {
          final wait = _persistCoalesceWindow - (_persistClock.elapsed - last);
          if (wait > Duration.zero) await Future<void>.delayed(wait);
        }
        // 在「取快照」这一刻清脏标记：限速等待期间到达的变更会包含在本次
        // 快照里，不必再补写一轮；写盘 await 期间到达的变更仍会把标记置回
        // true，循环随之补写。
        _persistDirty = false;
        final file = _indexFile;
        if (file == null) {
          ok = false;
          continue;
        }
        ok = await _writeJsonAtomic(file, _encodeIndex());
        debugIndexWriteCount += 1;
        _persistLastWriteAt = _persistClock.elapsed;
      }
    } catch (error, stack) {
      // _writeJsonAtomic 自己会吞掉磁盘错误；走到这里说明快照构建本身出错
      // （例如某条记录序列化失败）。同样只记录不抛出，界面继续可用。
      ok = false;
      debugPrint('构建索引快照失败: $error\n$stack');
    } finally {
      _persistPumping = false;
      final completer = _persistCompleter;
      _persistCompleter = null;
      completer?.complete(ok);
    }
  }

  /// 把当前内存状态拼成待写入的 JSON 文档。
  ///
  /// 放在写盘循环里调用（而不是 [_persist] 调用时）：合并期间状态可能又变
  /// 了，这里取到的永远是最新快照，不会把中间态写到磁盘上。
  Map<String, dynamic> _encodeIndex() {
    return <String, dynamic>{
      // 索引格式版本；目前只写不读，留给将来做迁移判断
      'version': 2,
      'settings': <String, dynamic>{
        'theme': _themeMode.name,
        'language': _language.name,
        'glassEnabled': _glassEnabled,
        'moonlightThemeEnabled': _moonlightThemeEnabled,
        'moonlightGlowEnabled': _moonlightGlowEnabled,
        // 未设置背景时不写这个键，保持索引紧凑。
        if (_backgroundSetting != null)
          'backgroundImage': _backgroundSetting!.toJson(),
        if (_favoritesBackground != null)
          'favoritesBackgroundImage': _favoritesBackground!.toJson(),
        if (_unfiledBackground != null)
          'unfiledBackgroundImage': _unfiledBackground!.toJson(),
        'albumBackgroundImages': <String, dynamic>{
          for (final entry in _albumBackgrounds.entries)
            entry.key: entry.value.toJson(),
        },
        'snowEnabled': _snowEnabled,
        'snow2Palette': _snow2Palette,
        'stormEnabled': _stormEnabled,
        'stormDensity': _stormDensity,
        'stormWind': _stormWind,
        'stormRate': _stormRate,
        'moonlightStarCount': _moonlightStarCount,
        'moonlightStarRate': _moonlightStarRate,
        'moonlightMeteorCount': _moonlightMeteorCount,
        'moonlightMeteorRate': _moonlightMeteorRate,
        'snowDensity': _snowDensity,
        'snowSpeed': _snowSpeed,
        'snowCrystalSpeed': _snowCrystalSpeed,
        'columns': _columns,
        'moveInsert': _moveInsert,
        'flatView': _flatView,
        'showKindBar': _showKindBar,
        'showAlbumBar': _showAlbumBar,
        'aiCardVisible': _aiCardVisible,
        'albumSimilarThreshold': _albumSimilarThreshold,
        'albumSimilarGroupSize': _albumSimilarGroupSize,
        'albumSimilarQueryLimit': _albumSimilarQueryLimit,
        'smartOrganizeThreshold': _smartOrganizeThreshold,
        'albumColumns': _albumColumns,
        // 每张卡片的样式：只写有覆盖的卡片，未设置的沿用默认样式。
        'albumCardStyles': <String, String>{
          for (final entry in _cardStyles.entries) entry.key: entry.value.name,
        },
        // 每张卡片的文字位置：靠左是默认值，不写进索引。
        'albumCardTextAligns': <String, String>{
          for (final entry in _cardTextAligns.entries)
            entry.key: entry.value.name,
        },
        // 每张卡片的图片数量：上限 13 是默认值，不写进索引。
        'albumCardPhotoCounts': <String, int>{
          for (final entry in _cardPhotoCounts.entries) entry.key: entry.value,
        },
        // 收藏 / 未分类的自定义封面；真实相册的封面在 Album 记录里。
        'albumCardCoverItemIds': <String, String>{
          for (final entry in _virtualCardCovers.entries)
            entry.key: entry.value,
        },
        // 收藏 / 未分类的集合内顺序；只有用户拖过的虚拟分组才会写进索引。
        'virtualCardOrders': <String, List<String>>{
          for (final entry in _virtualCardOrders.entries)
            if (entry.value.isNotEmpty) entry.key: entry.value,
        },
        'detailColumns': _detailColumns,
        'trashColumns': _trashColumns,
        'systemColumns': _systemColumns,
        'cardOrder': _cardOrder,
      },
      'albums': _albums.map((album) => album.toJson()).toList(),
      'items': _items.map((item) => item.toJson()).toList(),
      'trash': _trash.map((entry) => entry.toJson()).toList(),
    };
  }

  /// 把记录里的相对路径拼成绝对路径。
  ///
  /// 必须用当前的 _rootPath 现拼：索引里只存相对路径，因为存储位置可能在
  /// 私有目录与公共目录之间迁移，写死绝对路径会全部失效。
  File fileOf(MediaItem item) => File('$_rootPath/${item.relativePath}');

  /// 排序规则：先按「拍摄日期」倒序；同一天内按手动排序位次（sortIndex）升序，
  /// 位次相同（都没拖过）时仍按时间倒序 —— 这样拖动排序只在同一天内生效，
  /// 日期分组始终如实反映拍摄时间。
  /// 把日期压成 yyyymmdd 整数：直接比大小就是比日期，省掉时区/时分秒干扰
  static int _dayKey(DateTime time) =>
      time.year * 10000 + time.month * 100 + time.day;

  /// 三级比较：日期倒序 → 手动位次升序 → 时间倒序。
  ///
  /// 最后一级是兜底：同一天、同一 sortIndex（都没拖过）时也要有确定顺序，
  /// 否则列表在不同次排序后可能抖动。
  static int _compareItems(MediaItem a, MediaItem b) {
    final byDay = _dayKey(b.createdAt).compareTo(_dayKey(a.createdAt));
    if (byDay != 0) return byDay;
    final byIndex = a.sortIndex.compareTo(b.sortIndex);
    if (byIndex != 0) return byIndex;
    return b.createdAt.compareTo(a.createdAt);
  }

  /// 原地排序 _items。
  ///
  /// 内存里的顺序就是持久化顺序，所以改完顺序直接整份写盘即可，不用额外
  /// 记录 order 字段。
  void _sortItems() {
    _items.sort(_compareItems);
  }

  /// 返回排好序的副本，不改入参（getter 里常用，因为内部列表不能外泄）
  List<MediaItem> _sorted(List<MediaItem> input) =>
      List<MediaItem>.of(input)..sort(_compareItems);

  /// 给收藏 / 未分类套上各自的集合内顺序。
  ///
  /// 日期仍是第一优先级：同一天内按保存的顺序排，保存顺序里没有的新项
  /// 排在当天已排序项之后。这样跨天拖动不会打乱日期分组，收藏 / 未分类
  /// 的排序也不会再写回全局 sortIndex、影响时间线。
  List<MediaItem> _withVirtualOrder(List<MediaItem> base, String cardKey) {
    final saved = _virtualCardOrders[cardKey];
    if (saved == null || saved.isEmpty) return base;
    final rank = <String, int>{
      for (var i = 0; i < saved.length; i++) saved[i]: i,
    };
    final result = <MediaItem>[];
    var index = 0;
    while (index < base.length) {
      final day = _dayKey(base[index].createdAt);
      var end = index + 1;
      while (end < base.length && _dayKey(base[end].createdAt) == day) {
        end++;
      }
      final ranked = <MediaItem>[];
      final unranked = <MediaItem>[];
      for (final item in base.sublist(index, end)) {
        if (rank.containsKey(item.id)) {
          ranked.add(item);
        } else {
          unranked.add(item);
        }
      }
      ranked.sort((a, b) => rank[a.id]!.compareTo(rank[b.id]!));
      result
        ..addAll(ranked)
        ..addAll(unranked);
      index = end;
    }
    return result;
  }

  /// 手动排序：按传入顺序写入 sortIndex（只影响同一天内的先后）。
  /// 时间线页的拖动排序走这里；收藏 / 未分类改用各自独立的
  /// settings.virtualCardOrders，见 [reorderCollection]。
  ///
  /// 位次直接写成 0..n-1，跨天的拖动不会生效（日期优先级更高），这是刻意的：
  /// 日期分组必须如实反映拍摄时间。没有实际变化时不通知也不写盘。
  Future<void> applyManualOrder(List<String> orderedIds) async {
    // 少于两项没有「顺序」可言，直接跳过能省掉一次整份写盘
    if (orderedIds.length < 2) return;
    final indexById = <String, int>{};
    for (var i = 0; i < orderedIds.length; i++) {
      indexById[orderedIds[i]] = i;
    }
    var changed = false;
    for (var i = 0; i < _items.length; i++) {
      final next = indexById[_items[i].id];
      if (next == null || next == _items[i].sortIndex) continue;
      _items[i] = _items[i].copyWith(sortIndex: next);
      changed = true;
    }
    if (!changed) return;
    _sortItems();
    notifyListeners();
    await _persist();
  }

  /// 拖动排序的统一入口：真实相册写 Album.itemIds，虚拟分组写各自的
  /// settings.virtualCardOrders。两套顺序都不会互相影响。
  Future<void> reorderCollection(
    CollectionRef collection,
    List<String> orderedIds,
  ) async {
    switch (collection.kind) {
      case CollectionKind.album:
        final albumId = collection.albumId;
        if (albumId == null) return;
        await setAlbumItemOrder(albumId, orderedIds);
      case CollectionKind.favorites:
      case CollectionKind.unfiled:
        await _setVirtualCardOrder(collection.cardKey, orderedIds);
    }
  }

  /// 把网格回调的可见顺序合并进虚拟分组已有的完整顺序。
  ///
  /// [orderedIds] 是当前筛选后网格里的完整顺序：拖动本身只允许发生在
  /// 同一天内，所以按天分组后替换可见项占据的槽位即可；被筛选隐藏的项
  /// 保持原位，不会因为一次拖动被挤到别处。只有顺序真的变了才写盘。
  Future<void> _setVirtualCardOrder(
    String cardKey,
    List<String> orderedIds,
  ) async {
    if (!_isVirtualCardKey(cardKey) || orderedIds.isEmpty) return;
    final base = cardKey == favoritesCardKey ? favoriteItems : unfiledItems;
    if (base.length < 2) return;
    final canonical = _withVirtualOrder(base, cardKey);
    final byId = <String, MediaItem>{for (final item in base) item.id: item};
    final visibleByDay = <int, List<String>>{};
    for (final id in orderedIds) {
      final item = byId[id];
      if (item == null) continue;
      (visibleByDay[_dayKey(item.createdAt)] ??= <String>[]).add(id);
    }
    if (visibleByDay.isEmpty) return;

    // canonical 是按日期倒序排好的；这里按天拆开，后面只改被拖过的天。
    final days = <int>[];
    final idsByDay = <int, List<String>>{};
    for (final item in canonical) {
      final day = _dayKey(item.createdAt);
      final list = idsByDay[day];
      if (list == null) {
        days.add(day);
        idsByDay[day] = <String>[item.id];
      } else {
        list.add(item.id);
      }
    }

    var changed = false;
    for (final entry in visibleByDay.entries) {
      final current = idsByDay[entry.key];
      if (current == null) continue;
      final visible = entry.value;
      final visibleSet = visible.toSet();
      final positions = <int>[];
      for (var i = 0; i < current.length; i++) {
        if (visibleSet.contains(current[i])) positions.add(i);
      }
      // visible 里出现不在 canonical 的 id（理论上不会）时整组放弃，
      // 避免部分替换后同一天出现重复项。
      if (positions.length != visible.length) continue;
      for (var i = 0; i < positions.length; i++) {
        final position = positions[i];
        if (current[position] != visible[i]) changed = true;
        current[position] = visible[i];
      }
    }
    if (!changed) return;

    final next = <String>[for (final day in days) ...idsByDay[day]!];
    if (listEquals(next, _virtualCardOrders[cardKey])) return;
    _virtualCardOrders[cardKey] = next;
    notifyListeners();
    await _persist();
  }

  // ---------------------------------------------------------------- 设置
  //
  // 下面这批 setter 是同一个套路，改动时请保持一致：
  //   值没变就直接 return（省掉一次通知 + 整份写盘）→ 改内存 →
  //   notifyListeners（界面立即响应）→ await _persist()（落盘）。
  // 浮点参数的 0.001 阈值是给滑杆用的：拖动时回调会给出大量肉眼不可见的
  // 微差，不设阈值会让每个回调都触发一次整份写盘。

  /// 切换浅色/深色/跟随系统；会触发整棵树重建，由 app.dart 消费。
  Future<void> setThemeModeSetting(ThemeModeSetting mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    await _persist();
  }

  /// 切换界面语言；app.dart 监听后重建文案作用域与 MaterialApp.locale。
  Future<void> setLanguage(AppLanguage value) async {
    if (_language == value) return;
    _language = value;
    notifyListeners();
    await _persist();
  }

  /// 是否启用液体玻璃外观（与明暗模式、氛围效果互不冲突）。
  bool get glassEnabled => _glassEnabled;

  /// 开关液体玻璃外观；只改主题与玻璃材质，不动氛围层。
  Future<void> setGlassEnabled(bool value) async {
    if (_glassEnabled == value) return;
    _glassEnabled = value;
    notifyListeners();
    await _persist();
  }

  /// 全局背景图片配置；null 表示未设置。
  BackgroundSetting? get backgroundSetting => _backgroundSetting;

  /// 指定相册的背景图片配置；未单独设置时返回 null（不继承全局背景）。
  BackgroundSetting? albumBackgroundSetting(String albumId) =>
      _albumBackgrounds[albumId];

  /// 收藏页的背景图片配置；未单独设置时为 null。
  BackgroundSetting? get favoritesBackgroundSetting => _favoritesBackground;

  /// 「未分类」内页的背景图片配置；未单独设置时为 null。
  BackgroundSetting? get unfiledBackgroundSetting => _unfiledBackground;

  /// 背景配置对应的图片文件。
  ///
  /// 优先返回设置背景时复制出来的独立副本：原图被删除、移入回收站或
  /// 改名为其它文件都不会影响背景。旧配置没有副本时回退到原条目；
  /// 条目已经不存在则返回 null，由渲染层退回主题底色。
  File? backgroundFile(BackgroundSetting? setting) {
    if (setting == null) return null;
    final fileName = setting.fileName;
    if (fileName != null && fileName.isNotEmpty) {
      final copy = File('$_rootPath/$fileName');
      if (copy.existsSync()) return copy;
    }
    final item = itemById(setting.itemId);
    if (item == null || item.isBundle || item.isVideo) return null;
    return fileOf(item);
  }

  /// 把原图复制一份到 backgrounds/，返回相对根目录的路径。
  ///
  /// 每份背景配置都拿自己的副本，互相不共享：清除某一份背景时直接删掉
  /// 对应副本即可，不会影响其它页面或相册的背景。
  Future<String?> _copyBackgroundFile(MediaItem item) async {
    final folder = _backgroundDirectory;
    if (folder == null) return null;
    try {
      final source = fileOf(item);
      if (!await source.exists()) return null;
      final safeName = sanitizeFileName(item.fileName);
      // 微秒时间戳 + 随机串前缀：不同背景、同名图片不会互相覆盖
      final name = '${_generateId()}_$safeName';
      final target = File('${folder.path}/$name');
      await source.copy(target.path);
      return 'backgrounds/$name';
    } catch (error) {
      debugPrint('复制背景图片失败: $error');
      return null;
    }
  }

  /// 删除某份背景配置的独立副本；旧配置没有副本时什么都不做。
  Future<void> _deleteBackgroundCopy(BackgroundSetting? setting) async {
    final fileName = setting?.fileName;
    if (fileName == null || fileName.isEmpty) return;
    try {
      final file = File('$_rootPath/$fileName');
      if (await file.exists()) await file.delete();
    } catch (error) {
      debugPrint('删除背景副本失败: $error');
    }
  }

  /// 为一份新写入的背景配置准备独立副本。
  ///
  /// 同一张原图只调整位置时沿用旧副本，避免每次保存都复制一遍；换成另
  /// 一张图才复制新文件。原图不存在时返回 null，调用方按未设置处理。
  Future<BackgroundSetting?> _prepareBackgroundSetting(
    BackgroundSetting setting,
    BackgroundSetting? previous,
  ) async {
    if (previous != null && previous.itemId == setting.itemId) {
      final fileName = previous.fileName;
      if (fileName != null && fileName.isNotEmpty) {
        if (await File('$_rootPath/$fileName').exists()) {
          return setting.copyWith(fileName: fileName);
        }
      }
    }
    final item = itemById(setting.itemId);
    if (item == null || item.isBundle || item.isVideo) return null;
    final fileName = await _copyBackgroundFile(item);
    return setting.copyWith(fileName: fileName);
  }

  /// 启动时给旧版背景补一份独立副本；副本已存在的跳过。
  ///
  /// 返回 true 表示索引有更新（新写了 fileName），由 _readIndex 落盘。
  Future<bool> _ensureBackgroundCopies() async {
    var changed = false;

    Future<BackgroundSetting?> ensure(BackgroundSetting? setting) async {
      if (setting == null) return null;
      final fileName = setting.fileName;
      if (fileName != null && fileName.isNotEmpty) {
        if (await File('$_rootPath/$fileName').exists()) return setting;
      }
      final item = itemById(setting.itemId);
      if (item == null || item.isBundle || item.isVideo) return setting;
      final copy = await _copyBackgroundFile(item);
      if (copy == null) return setting;
      changed = true;
      return setting.copyWith(fileName: copy);
    }

    _backgroundSetting = await ensure(_backgroundSetting);
    _favoritesBackground = await ensure(_favoritesBackground);
    _unfiledBackground = await ensure(_unfiledBackground);
    for (final key in _albumBackgrounds.keys.toList(growable: false)) {
      final updated = await ensure(_albumBackgrounds[key]);
      if (updated != null) _albumBackgrounds[key] = updated;
    }
    return changed;
  }

  /// 设置 / 清除全局背景图片（null 表示清除）。
  Future<void> setBackgroundSetting(BackgroundSetting? setting) async {
    final previous = _backgroundSetting;
    if (setting == null) {
      if (previous == null) return;
      _backgroundSetting = null;
      notifyListeners();
      await _persist();
      await _deleteBackgroundCopy(previous);
      return;
    }
    final prepared = await _prepareBackgroundSetting(setting, previous);
    if (prepared == null || prepared.sameAs(previous)) return;
    _backgroundSetting = prepared;
    notifyListeners();
    await _persist();
    if (previous != null && previous.fileName != prepared.fileName) {
      await _deleteBackgroundCopy(previous);
    }
  }

  /// 设置 / 清除某个相册的独立背景图片（null 表示清除）。
  ///
  /// 相册不存在时直接忽略；只写入真实存在的图片 id，避免悬空配置。
  Future<void> setAlbumBackgroundSetting(
    String albumId,
    BackgroundSetting? setting,
  ) async {
    if (albumById(albumId) == null) return;
    final previous = _albumBackgrounds[albumId];
    if (setting == null) {
      if (_albumBackgrounds.remove(albumId) == null) return;
      notifyListeners();
      await _persist();
      await _deleteBackgroundCopy(previous);
      return;
    }
    final prepared = await _prepareBackgroundSetting(setting, previous);
    if (prepared == null || prepared.sameAs(previous)) return;
    _albumBackgrounds[albumId] = prepared;
    notifyListeners();
    await _persist();
    if (previous != null && previous.fileName != prepared.fileName) {
      await _deleteBackgroundCopy(previous);
    }
  }

  /// 设置 / 清除收藏页的独立背景图片（null 表示清除）。
  Future<void> setFavoritesBackgroundSetting(BackgroundSetting? setting) async {
    final previous = _favoritesBackground;
    if (setting == null) {
      if (previous == null) return;
      _favoritesBackground = null;
      notifyListeners();
      await _persist();
      await _deleteBackgroundCopy(previous);
      return;
    }
    final prepared = await _prepareBackgroundSetting(setting, previous);
    if (prepared == null || prepared.sameAs(previous)) return;
    _favoritesBackground = prepared;
    notifyListeners();
    await _persist();
    if (previous != null && previous.fileName != prepared.fileName) {
      await _deleteBackgroundCopy(previous);
    }
  }

  /// 设置 / 清除「未分类」内页的独立背景图片（null 表示清除）。
  Future<void> setUnfiledBackgroundSetting(BackgroundSetting? setting) async {
    final previous = _unfiledBackground;
    if (setting == null) {
      if (previous == null) return;
      _unfiledBackground = null;
      notifyListeners();
      await _persist();
      await _deleteBackgroundCopy(previous);
      return;
    }
    final prepared = await _prepareBackgroundSetting(setting, previous);
    if (prepared == null || prepared.sameAs(previous)) return;
    _unfiledBackground = prepared;
    notifyListeners();
    await _persist();
    if (previous != null && previous.fileName != prepared.fileName) {
      await _deleteBackgroundCopy(previous);
    }
  }

  /// 设置 / 清除任意一张卡片的背景图片（真实相册或收藏 / 未分类）。
  ///
  /// 相册页长按菜单与相册内页「更多」共用这一个入口，调用方不用再按
  /// 卡片类型分派不同的 setter。
  Future<void> setCardBackgroundSetting(
    String cardKey,
    BackgroundSetting? setting,
  ) async {
    final album = albumById(cardKey);
    if (album != null) {
      await setAlbumBackgroundSetting(album.id, setting);
      return;
    }
    if (cardKey == favoritesCardKey) {
      await setFavoritesBackgroundSetting(setting);
    } else if (cardKey == unfiledCardKey) {
      await setUnfiledBackgroundSetting(setting);
    }
  }

  /// 设置 / 清除任意一张卡片的封面（真实相册或收藏 / 未分类）。
  ///
  /// [itemId] 为空表示恢复默认封面（该分组里最新的一项）。真实相册要求
  /// 封面项在相册内；收藏 / 未分类也要求封面项仍属于对应分组，防止写入
  /// 悬空引用。未变化时不通知也不写盘。
  Future<void> setCardCover(String cardKey, String? itemId) async {
    final album = albumById(cardKey);
    if (album != null) {
      await setAlbumCover(album.id, itemId);
      return;
    }
    if (!_isVirtualCardKey(cardKey)) return;
    if (itemId != null && !_isInVirtualGroup(cardKey, itemId)) return;
    if (_virtualCardCovers[cardKey] == itemId) return;
    if (itemId == null) {
      _virtualCardCovers.remove(cardKey);
    } else {
      _virtualCardCovers[cardKey] = itemId;
    }
    notifyListeners();
    await _persist();
  }

  /// 是否启用月光主题（银蓝色板 + 月光星空夜景）。
  bool get moonlightThemeEnabled => _moonlightThemeEnabled;

  /// 开关月光主题：色板与夜景一起切换，与雪 / 玻璃互不读取开关。
  Future<void> setMoonlightThemeEnabled(bool value) async {
    if (_moonlightThemeEnabled == value) return;
    _moonlightThemeEnabled = value;
    notifyListeners();
    await _persist();
  }

  /// 月光主题是否绘制三层月晕。
  bool get moonlightGlowEnabled => _moonlightGlowEnabled;

  /// 开关「月光」本体：只影响月晕，星空与流星不受影响。
  Future<void> setMoonlightGlowEnabled(bool value) async {
    if (_moonlightGlowEnabled == value) return;
    _moonlightGlowEnabled = value;
    notifyListeners();
    await _persist();
  }

  /// 是否开启飘雪
  bool get snowEnabled => _snowEnabled;

  /// 开关飘雪氛围；只动氛围层，不影响基础主题
  Future<void> setSnowEnabled(bool value) async {
    if (_snowEnabled == value) return;
    _snowEnabled = value;
    notifyListeners();
    await _persist();
  }

  /// 雪主题是否使用雪 2.0 的冰川青色板
  bool get snow2Palette => _snow2Palette;

  /// 切换雪的色板：true = 冰川青（雪 2.0），false = 原雪冰蓝。
  Future<void> setSnow2Palette(bool value) async {
    if (_snow2Palette == value) return;
    _snow2Palette = value;
    notifyListeners();
    await _persist();
  }

  /// 是否开启雷雨氛围（天幕 / 雨幕 / 闪电）
  bool get stormEnabled => _stormEnabled;

  /// 雷雨雨量 0.2~0.5；上限压到 0.5 是因为再大雨幕会糊住整页内容
  double get stormDensity => _stormDensity;

  /// 雷雨风力 0~2（雨的角度与下落速度）
  double get stormWind => _stormWind;

  /// 自动闪电频率 0~2；0 表示不自动落雷（设置里仍可手动召唤）
  double get stormRate => _stormRate;

  /// 开关雷雨氛围（天幕 / 雨幕 / 闪电三件套）
  Future<void> setStormEnabled(bool value) async {
    if (_stormEnabled == value) return;
    _stormEnabled = value;
    notifyListeners();
    await _persist();
  }

  /// 雷雨雨量 0.2~0.5；下限不为 0，理由见 _readIndex 里的同一处 clamp
  Future<void> setStormDensity(double value) async {
    final next = value.clamp(0.2, 0.5);
    if ((next - _stormDensity).abs() < 0.001) return;
    _stormDensity = next;
    notifyListeners();
    await _persist();
  }

  /// 雷雨风力 0~2；0 = 雨垂直落下、不产生横向位移
  Future<void> setStormWind(double value) async {
    final next = value.clamp(0.0, 2.0);
    if ((next - _stormWind).abs() < 0.001) return;
    _stormWind = next;
    notifyListeners();
    await _persist();
  }

  /// 自动落雷频率 0~2；0 = 不自动打雷（设置里仍可手动召唤一次）
  Future<void> setStormRate(double value) async {
    final next = value.clamp(0.0, 2.0);
    if ((next - _stormRate).abs() < 0.001) return;
    _stormRate = next;
    notifyListeners();
    await _persist();
  }

  /// 月光主题的星点数量 0~160
  int get moonlightStarCount => _moonlightStarCount;

  /// 月光主题的星光闪烁倍率 0~3；0 = 星星完全静止
  double get moonlightStarRate => _moonlightStarRate;

  /// 月光主题的流星数量 0~8
  int get moonlightMeteorCount => _moonlightMeteorCount;

  /// 月光主题的流星频率 1~4（每个 60 秒循环重复几次）
  int get moonlightMeteorRate => _moonlightMeteorRate;

  /// 星点数量 0~160；0 时不再绘制星点。
  Future<void> setMoonlightStarCount(int value) async {
    final next = value.clamp(0, 160);
    if (_moonlightStarCount == next) return;
    _moonlightStarCount = next;
    notifyListeners();
    await _persist();
  }

  /// 星光闪烁倍率 0~3；实际周期会取整，保证 60 秒循环点连续。
  Future<void> setMoonlightStarRate(double value) async {
    final next = value.clamp(0.0, 3.0);
    if ((next - _moonlightStarRate).abs() < 0.001) return;
    _moonlightStarRate = next;
    notifyListeners();
    await _persist();
  }

  /// 星光流星数量 0~8；0 = 不画流星。
  Future<void> setMoonlightMeteorCount(int value) async {
    final next = value.clamp(0, 8);
    if (_moonlightMeteorCount == next) return;
    _moonlightMeteorCount = next;
    notifyListeners();
    await _persist();
  }

  /// 流星频率 1~4：整数才能保证 60 秒循环点连续。
  Future<void> setMoonlightMeteorRate(int value) async {
    final next = value.clamp(1, 4);
    if (_moonlightMeteorRate == next) return;
    _moonlightMeteorRate = next;
    notifyListeners();
    await _persist();
  }

  /// 雪量：0.2（小雪）~ 3.0（更密的暴雪）
  double get snowDensity => _snowDensity;

  /// 雪量 0.2~3.0：0.2 是小雪、3.0 是更密的暴雪。
  ///
  /// 上限从 2.0 放宽，配合可叠加的冰晶层，才能调出更密的画面。
  Future<void> setSnowDensity(double value) async {
    final next = value.clamp(0.2, 3.0);
    if ((next - _snowDensity).abs() < 0.001) return;
    _snowDensity = next;
    notifyListeners();
    await _persist();
  }

  /// 圆粒雪的下落速度倍率 0.2~2.0
  double get snowSpeed => _snowSpeed;

  /// 六角冰晶的下落速度倍率 0.2~4.0
  double get snowCrystalSpeed => _snowCrystalSpeed;

  /// 圆粒雪速 0.2~2.0：只影响圆粒雪层，不改变雪量。
  Future<void> setSnowSpeed(double value) async {
    final next = value.clamp(0.2, 2.0);
    if ((next - _snowSpeed).abs() < 0.001) return;
    _snowSpeed = next;
    notifyListeners();
    await _persist();
  }

  /// 六角冰晶速度 0.2~4.0：与圆粒雪分开调节。
  Future<void> setSnowCrystalSpeed(double value) async {
    final next = value.clamp(0.2, 4.0);
    if ((next - _snowCrystalSpeed).abs() < 0.001) return;
    _snowCrystalSpeed = next;
    notifyListeners();
    await _persist();
  }

  /// 切换「按日期分开 / 连续平铺」
  Future<void> setFlatView(bool flat) async {
    if (_flatView == flat) return;
    _flatView = flat;
    notifyListeners();
    await _persist();
  }

  /// 设置相册找相似的聚类阈值；越界值 clamp 到 0.60~0.95
  Future<void> setAlbumSimilarThreshold(double value) async {
    final next = value.clamp(
      minAlbumSimilarThreshold,
      maxAlbumSimilarThreshold,
    );
    if ((next - _albumSimilarThreshold).abs() < 0.001) return;
    _albumSimilarThreshold = next;
    notifyListeners();
    await _persist();
  }

  /// 设置相册找相似的分组最少张数；越界值 clamp 到 2~10
  Future<void> setAlbumSimilarGroupSize(int value) async {
    final next = value.clamp(
      minAlbumSimilarGroupSize,
      maxAlbumSimilarGroupSize,
    );
    if (_albumSimilarGroupSize == next) return;
    _albumSimilarGroupSize = next;
    notifyListeners();
    await _persist();
  }

  /// 设置相册找相似最多参与检索的相册项目数；越界值 clamp 到 4~64
  Future<void> setAlbumSimilarQueryLimit(int value) async {
    final next = value.clamp(
      minAlbumSimilarQueryLimit,
      maxAlbumSimilarQueryLimit,
    );
    if (_albumSimilarQueryLimit == next) return;
    _albumSimilarQueryLimit = next;
    notifyListeners();
    await _persist();
  }

  /// 设置智能整理的聚类阈值；越界值 clamp 到 0.60~0.95
  Future<void> setSmartOrganizeThreshold(double value) async {
    final next = value.clamp(
      minSmartOrganizeThreshold,
      maxSmartOrganizeThreshold,
    );
    if ((next - _smartOrganizeThreshold).abs() < 0.001) return;
    _smartOrganizeThreshold = next;
    notifyListeners();
    await _persist();
  }

  /// 显示 / 隐藏筛选栏里的类型胶囊行
  Future<void> setShowKindBar(bool show) async {
    if (_showKindBar == show) return;
    _showKindBar = show;
    notifyListeners();
    await _persist();
  }

  /// 显示 / 隐藏筛选栏里的相册胶囊行
  Future<void> setShowAlbumBar(bool show) async {
    if (_showAlbumBar == show) return;
    _showAlbumBar = show;
    notifyListeners();
    await _persist();
  }

  /// 展开 / 收起相册页顶部的 AI 功能卡
  Future<void> setAiCardVisible(bool visible) async {
    if (_aiCardVisible == visible) return;
    _aiCardVisible = visible;
    notifyListeners();
    await _persist();
  }

  /// 拖动结束后是「插入到落点」还是「与落点交换」
  Future<void> setMoveInsert(bool insert) async {
    if (_moveInsert == insert) return;
    _moveInsert = insert;
    notifyListeners();
    await _persist();
  }

  /// 设置时间线列数；越界值会被 clamp 到 minColumns~maxColumns
  Future<void> setColumns(int columns) async {
    final next = columns.clamp(minColumns, maxColumns);
    if (_columns == next) return;
    _columns = next;
    notifyListeners();
    await _persist();
  }

  /// 相册页要展示的卡片 key 列表：包含「收藏」「未分类」与所有相册，
  /// 按用户拖拽保存的顺序返回；新出现的相册追加在相册区末尾。
  ///
  /// 已删除相册的 key、以及当前不该出现的「未分类」都在这里被过滤掉，所以
  /// 调用方拿到的列表永远可以直接渲染。
  List<String> orderedCardKeys({required bool hasUnfiled}) {
    // 当前真实存在、且这次要展示的 key 集合
    final valid = <String>{
      favoritesCardKey,
      if (hasUnfiled) unfiledCardKey,
      ..._albums.map((album) => album.id),
    };
    final result = <String>[
      for (final key in _cardOrder)
        if (valid.contains(key)) key,
    ];
    // 补位顺序：收藏 → 相册（_albums 里新建的在前）→ 未分类
    final defaults = <String>[
      favoritesCardKey,
      ..._albums.map((album) => album.id),
      if (hasUnfiled) unfiledCardKey,
    ];
    for (final key in defaults) {
      if (!result.contains(key)) result.add(key);
    }
    return result;
  }

  /// 交换两张卡片的位置：只动这一对，其它卡片原地不动。
  /// 直接写入相册卡片的完整顺序（拖拽移动结束后调用）。
  ///
  /// 传入顺序即最终顺序：不认识的 key 丢弃，缺的 key 按 orderedCardKeys
  /// 补在末尾；跟当前顺序完全一样时不通知也不写盘。
  Future<void> setCardOrder(List<String> keys) async {
    final valid = <String>{
      favoritesCardKey,
      unfiledCardKey,
      for (final album in _albums) album.id,
    };
    final next = <String>[
      for (final key in keys)
        if (valid.contains(key)) key,
    ];
    for (final key in orderedCardKeys(
      hasUnfiled: next.contains(unfiledCardKey),
    )) {
      if (!next.contains(key)) next.add(key);
    }
    if (listEquals(next, _cardOrder)) return;
    _cardOrder
      ..clear()
      ..addAll(next);
    notifyListeners();
    await _persist();
  }

  /// 设置相册页卡片列数（clamp 到 minAlbumColumns~maxAlbumColumns）
  Future<void> setAlbumColumns(int columns) async {
    final next = columns.clamp(minAlbumColumns, maxAlbumColumns);
    if (_albumColumns == next) return;
    _albumColumns = next;
    notifyListeners();
    await _persist();
  }

  /// 设置某张相册卡片的样式；只影响这一张卡片，不动其它卡片。
  ///
  /// 默认样式不存覆盖项，索引里只留下真正偏离默认的卡片。
  Future<void> setAlbumCardStyleFor(
    String cardKey,
    AlbumCardStyle style,
  ) async {
    if (cardStyleFor(cardKey) == style) return;
    if (style == AlbumCardStyle.classic) {
      _cardStyles.remove(cardKey);
    } else {
      _cardStyles[cardKey] = style;
    }
    notifyListeners();
    await _persist();
  }

  /// 设置某张相册卡片底部文字的位置；只影响这一张卡片。
  ///
  /// 靠左是默认值，不写覆盖项；索引只留下真正偏离默认的卡片。
  Future<void> setAlbumCardTextAlignFor(
    String cardKey,
    AlbumCardTextAlign align,
  ) async {
    if (cardTextAlignFor(cardKey) == align) return;
    if (align == AlbumCardTextAlign.left) {
      _cardTextAligns.remove(cardKey);
    } else {
      _cardTextAligns[cardKey] = align;
    }
    notifyListeners();
    await _persist();
  }

  /// 设置某张卡片照片样式可用的图片数量（含封面）；只影响这一张卡片。
  ///
  /// 数量 clamp 到 [minAlbumCardPhotos]..[maxAlbumCardPhotos]；上限是
  /// 默认值，不写覆盖项。
  Future<void> setAlbumCardPhotoCountFor(String cardKey, int count) async {
    final next = count.clamp(minAlbumCardPhotos, maxAlbumCardPhotos);
    if (cardPhotoCountFor(cardKey) == next) return;
    if (next == maxAlbumCardPhotos) {
      _cardPhotoCounts.remove(cardKey);
    } else {
      _cardPhotoCounts[cardKey] = next;
    }
    notifyListeners();
    await _persist();
  }

  /// 设置相册详情页列数（clamp 到 minColumns~maxColumns）
  Future<void> setDetailColumns(int columns) async {
    final next = columns.clamp(minColumns, maxColumns);
    if (_detailColumns == next) return;
    _detailColumns = next;
    notifyListeners();
    await _persist();
  }

  /// 设置最近删除页列数（clamp 到 minColumns~maxTrashColumns）
  Future<void> setTrashColumns(int columns) async {
    final next = columns.clamp(minColumns, maxTrashColumns);
    if (_trashColumns == next) return;
    _trashColumns = next;
    notifyListeners();
    await _persist();
  }

  /// 设置系统相册导入面板列数（clamp 到 minSystemColumns~maxSystemColumns）
  Future<void> setSystemColumns(int columns) async {
    final next = columns.clamp(minSystemColumns, maxSystemColumns);
    if (_systemColumns == next) return;
    _systemColumns = next;
    notifyListeners();
    await _persist();
  }

  // ---------------------------------------------------------------- 相册

  /// 新建相册，重名时自动加「(2)」。
  ///
  /// 空名用「新相册」兜底；序号从 (2) 开始试，直到不重名。会立即落盘并返回
  /// 新建的相册对象（调用方拿 id 继续加图或跳转）。
  Future<Album> createAlbum(String rawName) async {
    var name = rawName.trim();
    if (name.isEmpty) name = AppStrings.current.dataNewAlbumName;
    var candidate = name;
    var index = 2;
    while (_albums.any((album) => album.name == candidate)) {
      candidate = '$name ($index)';
      index++;
    }
    final album = Album(
      id: _generateId(),
      name: candidate,
      createdAt: DateTime.now(),
    );
    // 插到最前：新相册排在相册区开头，也决定 cardOrder 的补位顺序
    _albums.insert(0, album);
    notifyListeners();
    await _persist();
    return album;
  }

  /// 重命名相册；只改名字，成员与封面不动。
  ///
  /// 空名或与原名相同直接返回。这里不查重（与 createAlbum 的去重策略不同）：
  /// 改名以用户输入为准，重名也允许。
  Future<void> renameAlbum(String albumId, String rawName) async {
    final album = albumById(albumId);
    if (album == null) return;
    final name = rawName.trim();
    if (name.isEmpty || name == album.name) return;
    album.name = name;
    notifyListeners();
    await _persist();
  }

  /// 卡片照片样式要用的照片：封面排最前，再按相册顺序补齐。
  ///
  /// [limit] 是这张卡片允许使用的图片数量（含封面），默认取上限 13；
  /// 调用方传 `cardPhotoCountFor(album.id)`。只遍历到 limit 张就提前结束，
  /// 大相册不会为了一张小卡片白建整份列表。
  ///
  /// 返回 null 项的情况不存在：空相册直接返回空列表，由卡片画占位图。
  List<MediaItem> albumCardPhotos(
    Album album, {
    int limit = maxAlbumCardPhotos,
    Map<String, MediaItem>? byId,
  }) {
    // 用仓库里的当前相册而不是调用方可能过期的快照：与 itemsOfAlbum 的
    // 「相册不存在就返回空」语义一致。
    final current = albumById(album.id);
    if (current == null) return const <MediaItem>[];
    // 相册页 / 相册选择器会为每张卡片各调一次；先建一次 id 表能避免
    // 每个相册都重扫一遍全库（itemsOfAlbum 内部每次都会建一次）。
    final lookup = byId ?? itemLookup();
    final inside = <MediaItem>[];
    for (final id in current.itemIds) {
      final item = lookup[id];
      if (item != null && item.bundleId == null) inside.add(item);
    }
    if (inside.isEmpty) return const <MediaItem>[];
    final target = limit.clamp(minAlbumCardPhotos, maxAlbumCardPhotos);
    MediaItem? cover;
    final wanted = album.coverItemId;
    if (wanted != null) {
      for (final item in inside) {
        if (item.id == wanted) {
          cover = item;
          break;
        }
      }
    }
    final front = cover ?? inside.first;
    final photos = <MediaItem>[front];
    for (final item in inside) {
      if (photos.length >= target) break;
      if (item.id != front.id) photos.add(item);
    }
    return photos;
  }

  /// 设置/清除相册封面（[itemId] 为空表示恢复默认：用相册里最新的一项）
  ///
  /// itemId 不在相册里就直接忽略：防止外部传错 id 把封面写成悬空引用。
  Future<void> setAlbumCover(String albumId, String? itemId) async {
    final album = albumById(albumId);
    if (album == null) return;
    if (itemId != null && !album.itemIds.contains(itemId)) return;
    if (album.coverItemId == itemId) return;
    album.coverItemId = itemId;
    notifyListeners();
    await _persist();
  }

  /// 删除相册（只删相册本身，媒体文件仍保留在「照片」里）
  ///
  /// 不动 items、不删文件；卡片顺序里残留的这个 key 由 orderedCardKeys
  /// 过滤掉，不用在这里清理。
  Future<void> deleteAlbum(String albumId) async {
    _albums.removeWhere((album) => album.id == albumId);
    // 样式 / 文字位置 / 图片数量按相册 id 存，删相册时一并清掉，
    // 避免以后读到悬空配置
    _cardStyles.remove(albumId);
    _cardTextAligns.remove(albumId);
    _cardPhotoCounts.remove(albumId);
    // 相册内背景图跟着相册一起清掉（连同独立副本），避免留下悬空配置
    final removedBackground = _albumBackgrounds.remove(albumId);
    notifyListeners();
    await _persist();
    await _deleteBackgroundCopy(removedBackground);
  }

  /// 把媒体加入相册（新的排在前面，自动去重）
  ///
  /// 项目束会连同内部图片一起加入；已在相册里的跳过。返回值是实际新增的
  /// 条数（可能为 0，此时不通知也不写盘）。
  Future<int> addToAlbum(String albumId, Iterable<String> itemIds) async {
    final album = albumById(albumId);
    if (album == null) return 0;
    final byId = itemLookup();
    // 相册现有 id 先摊成集合：批量操作时逐项 contains 是
    // O(候选 × 相册大小)，大相册里一次加入几百项会明显变慢。
    final existing = album.itemIds.toSet();
    final ordered = <String>[];
    for (final id in _expandBundleIds(itemIds, byId: byId)) {
      if (!byId.containsKey(id)) continue;
      if (!existing.add(id)) continue;
      ordered.add(id);
    }
    // 整批插到最前，并保持传入的先后顺序
    album.itemIds.insertAll(0, ordered);
    if (ordered.isNotEmpty) {
      notifyListeners();
      await _persist();
    }
    return ordered.length;
  }

  /// 把内容追加到多个相册：只增不减，原有归属全部保留。
  ///
  /// 与 [setItemAlbums] 相对：这里不做减法。项目束同样展开到内部图片；
  /// 返回值是实际新增的关联条数，为 0 时不通知也不写盘。
  Future<int> addToAlbums(
    Iterable<String> itemIds,
    Iterable<String> albumIds,
  ) async {
    final targets = <Album>[];
    final seenAlbums = <String>{};
    for (final id in albumIds) {
      if (!seenAlbums.add(id)) continue;
      final album = albumById(id);
      if (album != null) targets.add(album);
    }
    // 过滤掉已经不存在的 id：往相册里加悬空 id 会让详情页出现空白项。
    final byId = itemLookup();
    final expanded = <String>{
      for (final id in _expandBundleIds(itemIds, byId: byId))
        if (byId.containsKey(id)) id,
    };
    if (expanded.isEmpty || targets.isEmpty) return 0;
    var changed = 0;
    for (final album in targets) {
      // 每个目标相册各建一次集合：候选 id 逐个 contains 会让
      // 「加入大相册」退化到 O(候选 × 相册大小)。
      final existing = album.itemIds.toSet();
      final additions = <String>[
        for (final id in expanded)
          if (existing.add(id)) id,
      ];
      album.itemIds.insertAll(0, additions);
      changed += additions.length;
    }
    if (changed > 0) {
      notifyListeners();
      await _persist();
    }
    return changed;
  }

  /// 把项目束展开成「它自己 + 内部图片」的 id 列表（一层，不做递归）。
  ///
  /// 收藏项目束 = 连内部图片一起收藏；把项目束加进相册 = 连内部图片一起进相册；
  /// 反过来移出/取消收藏也一样，避免出现「束在收藏里、图不在」的不一致状态。
  List<String> _expandBundleIds(
    Iterable<String> ids, {
    Map<String, MediaItem>? byId,
  }) {
    final result = <String>[];
    final seen = <String>{};
    // 有调用方已经建好 id 表时直接复用；否则按需建一次。全选几千项时，
    // 逐项 itemById 是 O(展开项 × 全库项)，这里降到 O(全库 + 展开项)。
    var lookup = byId;
    MediaItem? find(String id) {
      lookup ??= itemLookup();
      return lookup![id];
    }

    for (final id in ids) {
      if (!seen.add(id)) continue;
      result.add(id);
      final item = find(id);
      if (item == null || !item.isBundle) continue;
      for (final childId in item.bundleItemIds) {
        if (find(childId) == null) continue;
        if (seen.add(childId)) result.add(childId);
      }
    }
    return result;
  }

  /// 把媒体移出相册（不删除文件）
  ///
  /// 同样会展开项目束；移除后数量没变就不通知也不写盘。
  Future<void> removeFromAlbum(String albumId, Iterable<String> itemIds) async {
    final album = albumById(albumId);
    if (album == null) return;
    final set = _expandBundleIds(itemIds).toSet();
    final before = album.itemIds.length;
    album.itemIds.removeWhere(set.contains);
    if (album.itemIds.length != before) {
      notifyListeners();
      await _persist();
    }
  }

  /// 把内容的相册归属整体替换为 [albumIds]（多选面板确认时使用）。
  ///
  /// 语义是「最终归属 = 勾选集」：勾选的相册里补上，未勾选的相册里移除；
  /// [albumIds] 为空就把内容移出所有相册，它会出现在「未分类」里。
  /// 项目束连同内部图片一起处理，与 [addToAlbum] 的展开口径一致。
  /// 不存在的相册 id 直接忽略。返回值是实际增加 / 删除的关联条数：
  /// 为 0 表示归属没有变化，此时不通知也不写盘。
  Future<int> setItemAlbums(
    Iterable<String> itemIds,
    Iterable<String> albumIds,
  ) async {
    final targets = <Album>[];
    final seenAlbums = <String>{};
    for (final id in albumIds) {
      if (!seenAlbums.add(id)) continue;
      final album = albumById(id);
      if (album != null) targets.add(album);
    }
    // 过滤掉已经不存在的 id：往相册里加悬空 id 会让详情页出现空白项。
    // Set 保留传入顺序，插入相册时仍按用户选择的先后排。
    final byId = itemLookup();
    final expanded = <String>{
      for (final id in _expandBundleIds(itemIds, byId: byId))
        if (byId.containsKey(id)) id,
    };
    if (expanded.isEmpty) return 0;
    final wanted = <String>{for (final album in targets) album.id};

    var changed = 0;
    // 先做减法：不在勾选集里的相册一律摘掉这些 id。
    for (final album in _albums) {
      if (wanted.contains(album.id)) continue;
      final before = album.itemIds.length;
      album.itemIds.removeWhere(expanded.contains);
      changed += before - album.itemIds.length;
    }
    // 再做加法：按传入顺序把还不在相册里的 id 插到最前。
    for (final album in targets) {
      final existing = album.itemIds.toSet();
      final additions = <String>[
        for (final id in expanded)
          if (existing.add(id)) id,
      ];
      album.itemIds.insertAll(0, additions);
      changed += additions.length;
    }
    if (changed > 0) {
      notifyListeners();
      await _persist();
    }
    return changed;
  }

  /// 交换相册内两项的位置（拖拽排序）：只动这一对，其余顺序不变
  /// 按给定顺序重排相册内这些项的相对位置（其余项位置不变）。
  ///
  /// 实现上只替换这些 id 原本占的位置，其它项原地不动；orderedIds 里混进
  /// 相册外的 id 时整体放弃（长度校验不通过），避免错位覆盖别人的位置。
  Future<void> setAlbumItemOrder(
    String albumId,
    List<String> orderedIds,
  ) async {
    final album = albumById(albumId);
    if (album == null || orderedIds.isEmpty) return;
    final positions = <int>[];
    for (var i = 0; i < album.itemIds.length; i++) {
      if (orderedIds.contains(album.itemIds[i])) positions.add(i);
    }
    if (positions.length != orderedIds.length) return;
    for (var i = 0; i < positions.length; i++) {
      album.itemIds[positions[i]] = orderedIds[i];
    }
    notifyListeners();
    await _persist();
  }

  /// 收藏的媒体，按拍摄时间倒序
  ///
  /// 不按顶层过滤：束内图片若带 favorite 也会列出来。
  List<MediaItem> get favoriteItems =>
      _sorted(_items.where((item) => item.favorite).toList());

  /// 切换收藏状态（批量）。
  ///
  /// 方向只看用户实际点选的那几项：只要有一项还没收藏就整体设为收藏，
  /// 全都已收藏则整体取消。项目束会连同内部图片一起改，避免「束在收藏里、
  /// 图不在」的不一致。会落盘。
  Future<void> toggleFavorite(Iterable<String> itemIds) async {
    // 一次建表：解析选中项、展开项目束、按 id 定位下标都复用这张表。
    final byId = itemLookup();
    final picked = <MediaItem>[];
    for (final id in itemIds) {
      final item = byId[id];
      if (item != null) picked.add(item);
    }
    if (picked.isEmpty) return;
    // 是否要「收藏」只看用户点的那几项；随后把项目束的内部图片一起同步
    final makeFavorite = !picked.every((item) => item.favorite);
    final expanded = _expandBundleIds(
      picked.map((item) => item.id),
      byId: byId,
    );
    // 下面只替换元素、不增删，下标表一次建好即可。逐项 indexWhere 在
    // 全选几千项时是 O(选中项 × 全库项)，会让一次批量收藏明显卡顿。
    final indexById = <String, int>{
      for (var i = 0; i < _items.length; i++) _items[i].id: i,
    };
    for (final id in expanded) {
      final index = indexById[id];
      if (index != null) {
        _items[index] = _items[index].copyWith(favorite: makeFavorite);
      }
    }
    notifyListeners();
    await _persist();
  }

  // ---------------------------------------------------------------- 导入

  /// 把系统相册里的媒体复制进应用。
  ///
  /// [albumIds] 不为空时，导入成功的每一项都会加入这些相册（可多选）；
  /// 为空表示只留在时间线里（归入未分类）。
  /// [deleteFromSystem] 为 true 时，导入成功的项会请求从系统相册删除。
  ///
  /// 逐项串行处理：复制本身是 IO 密集操作，并发只会互相抢带宽，进度也不好
  /// 报。判重靠 originId + kind，重复导入只会被跳过，不会产生副本；单项失败
  /// 不影响其它项，失败时会删掉可能写了一半的目标文件。
  /// [onProgress] 在每项开始前回调一次，全部结束后再补一次 100%。
  ///
  /// [bundleId] 指定目标项目束时，本次导入的图片会并入该束；视频仍按普通
  /// 资源导入到时间线。束在导入过程中消失时，新图片留在时间线，不会丢失。
  Future<ImportOutcome> importSystemAssets(
    List<SystemAsset> assets, {
    Iterable<String> albumIds = const <String>[],
    bool deleteFromSystem = false,
    String? bundleId,
    ValueChanged<ImportProgress>? onProgress,
  }) async {
    final folder = _mediaDirectory;
    if (folder == null || assets.isEmpty) {
      // 没有待导入项就不算失败；目录还没准备好（load 未完成）算 1 次失败，
      // 让调用方有东西可提示、可以重试
      return ImportOutcome(failed: assets.isEmpty ? 0 : 1);
    }
    // 先把目标相册解析成实体：导入循环里不用再反复按 id 查找，
    // 不存在的相册 id 直接忽略，不会让整批导入失败。
    final targetAlbums = <Album>[];
    for (final id in albumIds.toSet()) {
      final album = albumById(id);
      if (album != null) targetAlbums.add(album);
    }
    var imported = 0;
    var skipped = 0;
    var failed = 0;
    final importedSources = <SystemAsset>[];
    // 导入进项目束的图片 id：视频不能进束，导入结束时只把这些并进去。
    final bundleImageIds = <String>[];
    // 判重看「系统 id + 类型」：同一 id 的图片与视频是两条不同记录。
    // 先摊平成集合再逐项查：循环里每次 _items.any 是 O(全库项)，导入
    // 几百上千张时整体会退化成 O(批次 × 全库)，越到后面越慢。
    final knownOrigins = <(int, MediaKind)>{};
    for (final item in _items) {
      final originId = item.originId;
      if (originId != null) knownOrigins.add((originId, item.kind));
    }

    // 先通知一次：界面立刻切到「导入中」，不用等第一项完成
    notifyListeners();

    for (var i = 0; i < assets.length; i++) {
      final asset = assets[i];
      onProgress?.call(
        ImportProgress(done: i, total: assets.length, currentName: asset.name),
      );
      final originKey = (asset.id, asset.kind);
      if (knownOrigins.contains(originKey)) {
        skipped++;
        continue;
      }

      final prettyName = _prettyName(asset);
      final safeName = sanitizeFileName(prettyName);
      // 时间戳前缀：同名文件不会互相覆盖，目录列表也天然按导入时间排序
      final unique = '${DateTime.now().microsecondsSinceEpoch}_$safeName';
      final destPath = '${folder.path}/$unique';
      try {
        final copied = await _native.copyAsset(
          id: asset.id,
          kind: asset.kind,
          destPath: destPath,
        );
        final file = File(destPath);
        if (!await file.exists()) {
          failed++;
          continue;
        }
        // 原生通道偶尔给不出字节数，用文件真实长度兜底
        var size = copied > 0 ? copied : await file.length();
        var durationMs = asset.durationMs;
        var width = asset.width;
        var height = asset.height;
        var mimeType = asset.mimeType;
        if (asset.kind == MediaKind.video) {
          final meta = await _native.metadata(destPath);
          durationMs = (meta['durationMs'] as num?)?.toInt() ?? durationMs;
          width = (meta['width'] as num?)?.toInt() ?? width;
          height = (meta['height'] as num?)?.toInt() ?? height;
          final metaMime = meta['mimeType']?.toString();
          if (metaMime != null && metaMime.isNotEmpty) mimeType = metaMime;
          // 顺手用系统相册已有的缩略图把封面存好：之后在网格里首帧就能显示，
          // 不用等 MediaMetadataRetriever 现抽帧（刚导入一堆视频时最明显）。
          try {
            await _native.seedVideoPoster(sourceId: asset.id, path: destPath);
          } catch (error) {
            debugPrint('预置视频封面失败 ${asset.name}: $error');
          }
        }
        final item = MediaItem(
          id: _generateId(),
          fileName: prettyName,
          relativePath: 'media/$unique',
          kind: asset.kind,
          sizeBytes: size,
          createdAt: asset.capturedAt,
          addedAt: DateTime.now(),
          durationMs: durationMs,
          width: width,
          height: height,
          mimeType: mimeType,
          originId: asset.id,
        );
        _items.add(item);
        // 只有真正写进索引才记入判重集合：复制失败的同名资源下一次
        // 仍应重新尝试，而不是在批次内被当成「已导入」跳过。
        knownOrigins.add(originKey);
        importedSources.add(asset);
        imported++;
        if (bundleId != null && asset.kind == MediaKind.image) {
          bundleImageIds.add(item.id);
        }
        // 多选目标相册时逐个人账；空集即只留在时间线（未分类）
        for (final album in targetAlbums) {
          album.itemIds.insert(0, item.id);
        }
      } catch (error) {
        debugPrint('导入失败 ${asset.name}: $error');
        failed++;
        try {
          final leftover = File(destPath);
          if (await leftover.exists()) await leftover.delete();
        } catch (_) {
          // 忽略清理失败
        }
      }
    }

    // 循环里只报到「第 i 项开始」，最后补一次 100% 进度条才能走满
    onProgress?.call(ImportProgress(done: assets.length, total: assets.length));

    var removedFromSystem = 0;
    // 批量删一次而不是逐项删：系统确认弹窗只出现一次
    if (deleteFromSystem && importedSources.isNotEmpty) {
      try {
        final ok = await _native.deleteSystemMedia(
          ids: importedSources.map((asset) => asset.id).toList(),
          kinds: importedSources.map((asset) => asset.kind).toList(),
        );
        if (ok) removedFromSystem = importedSources.length;
      } catch (error) {
        debugPrint('从系统相册删除失败: $error');
      }
    }

    // 指定了项目束就把新导入的图片并进去：与手动「添加图片」共用计数、
    // 收藏与相册归属规则；束中途消失时 _mergeIntoBundle 返回错误，
    // 图片已经作为普通条目留在时间线。
    if (bundleId != null && bundleImageIds.isNotEmpty) {
      _mergeIntoBundle(bundleId, bundleImageIds);
    }
    _sortItems();
    notifyListeners();
    // 全跳过或全失败时索引没变，不必写盘
    if (imported > 0) await _persist();
    // 新导入的图片还没有预生成缩略图：排队补一轮，避免第一次滚到它们
    // 时现场解码原图。失败只打日志，不影响导入结果。
    if (imported > 0) unawaited(prewarmGridThumbnails());
    return ImportOutcome(
      imported: imported,
      skipped: skipped,
      failed: failed,
      removedFromSystem: removedFromSystem,
    );
  }

  /// 给系统资源起名：原名可用就用原名，否则按拍摄时间拼一个。
  ///
  /// 系统相册偶尔给空字符串或 '.'（部分机型、云同步项），这时按
  /// IMG_/VID_ + yyyyMMdd_HHmmss 的惯例命名；扩展名只是占位，真实类型以
  /// kind / mimeType 为准。
  String _prettyName(SystemAsset asset) {
    final raw = asset.name.trim();
    if (raw.isNotEmpty && raw != '.') return raw;
    final t = asset.capturedAt;
    String two(int value) => value.toString().padLeft(2, '0');
    final stamp =
        '${t.year}${two(t.month)}${two(t.day)}_'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}';
    final ext = asset.isVideo ? 'mp4' : 'jpg';
    return '${asset.isVideo ? 'VID' : 'IMG'}_$stamp.$ext';
  }

  // ---------------------------------------------------------------- 删除 / 导出

  /// 删除应用内媒体：文件先移到「最近删除」，30 天后自动清理。
  ///
  /// [alsoFromSystem] 为 true 时，同时请求删除来源的系统相册文件
  /// （需要系统确认）。
  /// 返回从系统相册删除成功的数量。
  Future<int> deleteItems(
    Iterable<String> itemIds, {
    bool alsoFromSystem = false,
  }) async {
    // 一次建表解析目标：全选删除时逐项 itemById 与 List.contains 分别是
    // O(选中项 × 全库项) 和 O(选中项²)，几千项会在通知前后明显卡住主线程。
    final byId = itemLookup();
    final targets = <MediaItem>[];
    final doomedIds = <String>{};
    for (final id in itemIds) {
      // 项目束整体进最近删除：内部图片不单独进回收站，恢复时还是完整的一个束
      // 重复 id 只处理一次（也兼容调用方传入重复项）
      if (!doomedIds.add(id)) continue;
      final item = byId[id];
      if (item != null) targets.add(item);
    }
    if (targets.isEmpty) return 0;

    // 先通知：被删项立刻从网格消失，不用等文件 IO 结束
    notifyListeners();

    // 删除前先记下每项所在的相册：回收站恢复时要把它们放回去。
    // 按相册扫一遍全部归属关系即可；逐项遍历相册再 contains 是
    // O(选中项 × 相册总大小)，全选删除时这一项占大头。
    final memberships = <String, Set<String>>{};
    for (final album in _albums) {
      for (final id in album.itemIds) {
        if (!doomedIds.contains(id)) continue;
        (memberships[id] ??= <String>{}).add(album.id);
      }
    }

    final systemIds = <int>[];
    final systemKinds = <MediaKind>[];
    final now = DateTime.now();
    for (final item in targets) {
      var moved = item;
      try {
        // 项目束没有独立文件：用异常跳出这段移动逻辑，落到下面共用的入库流程
        if (item.isBundle) throw StateError('bundle');
        final file = fileOf(item);
        if (await file.exists()) {
          // 加 id 前缀：不同时间可能存在同名文件，沿用原名会互相覆盖
          final trashName = '${item.id}_${item.fileName}';
          final target = File('${_trashDirectory!.path}/$trashName');
          await file.rename(target.path);
          moved = item.copyWith(relativePath: 'trash/$trashName');
        }
      } catch (error) {
        debugPrint('移入最近删除失败 ${item.relativePath}: $error');
      }
      _trash.add(
        TrashEntry(
          item: moved,
          deletedAt: now,
          albumIds:
              memberships[item.id]?.toList(growable: false) ?? const <String>[],
        ),
      );
      if (alsoFromSystem && item.originId != null) {
        systemIds.add(item.originId!);
        systemKinds.add(item.kind);
      }
    }

    // 统一从索引与各相册摘除：逐项 List.remove 每次都要搬移后续元素，
    // 全选删除几千项时会对同一个大列表反复做线性搬运。
    _items.removeWhere((item) => doomedIds.contains(item.id));
    for (final album in _albums) {
      album.itemIds.removeWhere(doomedIds.contains);
    }

    // 被删掉的图片如果属于某个项目束，就把它们从束里摘掉；束空了就一起消失。
    // 先把剩余项摊平成表，避免每个束的每个子项再线性扫一遍全库。
    final remainingById = itemLookup();
    final emptiedBundles = <String>{
      for (final id in itemIds)
        if (remainingById[id]?.isBundle ?? false) id,
    };
    for (var i = 0; i < _items.length; i++) {
      final bundle = _items[i];
      if (!bundle.isBundle) continue;
      final remaining = <String>[
        for (final childId in bundle.bundleItemIds)
          if (remainingById.containsKey(childId)) childId,
      ];
      if (remaining.length == bundle.bundleItemIds.length) continue;
      if (remaining.isEmpty) {
        emptiedBundles.add(bundle.id);
      } else {
        _items[i] = bundle.copyWith(bundleItemIds: remaining);
      }
    }
    if (emptiedBundles.isNotEmpty) {
      _items.removeWhere(
        (item) => item.isBundle && emptiedBundles.contains(item.id),
      );
    }

    // 过期清理不通知也不落盘，由本方法末尾统一处理
    await _purgeExpiredTrash();

    var removedFromSystem = 0;
    if (systemIds.isNotEmpty) {
      try {
        final ok = await _native.deleteSystemMedia(
          ids: systemIds,
          kinds: systemKinds,
        );
        if (ok) removedFromSystem = systemIds.length;
      } catch (error) {
        debugPrint('从系统相册删除失败: $error');
      }
    }

    notifyListeners();
    await _persist();
    return removedFromSystem;
  }

  // ------------------------------------------------------------ 最近删除

  /// 从最近删除里恢复（文件回到 media/，不自动回到原相册）
  ///
  /// 实际实现会把条目放回删除时记录的原相册（相册若已删除则跳过）。文件名
  /// 用记录里的原名，去掉回收站时加的 id 前缀；单个失败只跳过，返回恢复成功
  /// 的条数。
  Future<int> restoreTrash(Iterable<String> ids) async {
    final wanted = ids.toSet();
    final entries = _trash.where((e) => wanted.contains(e.item.id)).toList();
    if (entries.isEmpty) return 0;
    notifyListeners();
    var restored = 0;
    for (final entry in entries) {
      var item = entry.item;
      try {
        final file = fileOf(entry.item);
        if (await file.exists()) {
          // 用原文件名写回 media/：回收站里的名字多了 id 前缀
          final target = File('${_mediaDirectory!.path}/${item.fileName}');
          await file.rename(target.path);
          item = item.copyWith(relativePath: 'media/${item.fileName}');
        }
        _items.add(item);
        // 放回删除前所在的相册
        for (final albumId in entry.albumIds) {
          final album = albumById(albumId);
          if (album == null) continue;
          if (!album.itemIds.contains(item.id)) album.itemIds.add(item.id);
        }
        _trash.remove(entry);
        restored++;
      } catch (error) {
        debugPrint('恢复失败 ${entry.item.fileName}: $error');
      }
    }
    _sortItems();
    notifyListeners();
    await _persist();
    return restored;
  }

  /// 彻底删除（不可恢复）

  /// 彻底删除一个回收站条目；项目束要连带内部图片的文件
  ///
  /// 文件删不掉（被占用、权限问题）只打日志，不阻塞删除流程；从回收站里
  /// 移除条目由调用方负责。本方法不通知也不写盘。
  Future<void> _purgeTrashEntry(TrashEntry entry) async {
    final item = entry.item;
    if (item.isBundle) {
      for (final childId in item.bundleItemIds) {
        final child = _items.any((it) => it.id == childId)
            ? _items.firstWhere((it) => it.id == childId)
            : null;
        if (child == null) continue;
        try {
          final file = fileOf(child);
          if (await file.exists()) await file.delete();
        } catch (error) {
          debugPrint('彻底删除失败 ${child.fileName}: $error');
        }
        _items.removeWhere((it) => it.id == child.id);
        for (final album in _albums) {
          album.itemIds.remove(child.id);
        }
      }
      return;
    }
    try {
      final file = fileOf(item);
      if (await file.exists()) await file.delete();
    } catch (error) {
      debugPrint('彻底删除失败 ${item.fileName}: $error');
    }
  }

  /// 彻底删除指定条目（不可恢复）；返回处理的条数。
  Future<int> purgeTrash(Iterable<String> ids) async {
    final wanted = ids.toSet();
    final entries = _trash.where((e) => wanted.contains(e.item.id)).toList();
    if (entries.isEmpty) return 0;
    for (final entry in entries) {
      await _purgeTrashEntry(entry);
      _trash.remove(entry);
    }
    notifyListeners();
    await _persist();
    return entries.length;
  }

  /// 清空回收站；返回清掉的条数。
  Future<int> emptyTrash() async {
    final count = _trash.length;
    if (count == 0) return 0;
    // 用副本遍历：清除过程会改动 _items / _albums 等集合
    for (final entry in List<TrashEntry>.of(_trash)) {
      await _purgeTrashEntry(entry);
    }
    _trash.clear();
    notifyListeners();
    await _persist();
    return count;
  }

  /// 清理超过 30 天的条目（启动、删除、恢复时都会调用）
  ///
  /// 过期判定用 TrashEntry.expired（30 天阈值定义在 model 里）。本方法不通知
  /// 也不写盘，由调用方负责：load 末尾统一通知，deleteItems 末尾统一落盘。
  Future<void> _purgeExpiredTrash() async {
    final expired = _trash.where((entry) => entry.expired).toList();
    if (expired.isEmpty) return;
    for (final entry in expired) {
      try {
        final file = fileOf(entry.item);
        if (await file.exists()) await file.delete();
      } catch (_) {
        // 忽略
      }
      _trash.remove(entry);
    }
    debugPrint('已自动清理 ${expired.length} 个超过 30 天的最近删除条目');
  }

  // ------------------------------------------------------------ 编辑保存

  /// 保存图片编辑结果。
  ///
  /// * [overwrite] 为 true：替换原记录的文件与尺寸，id 不变，所以收藏、
  ///   相册、项目束内部引用都继续有效；原文件会被删除，不可撤销。
  /// * [overwrite] 为 false：新文件以「原名_编辑」加入资料库，原记录不动。
  ///   原图在项目束里时，新图插在原图后面并留在同一个项目束中，收藏 /
  ///   相册归属跟随项目束；否则新条目安静地待在「未分类」里。
  ///
  /// 覆盖时把文件写到新的时间戳文件名而不是原地覆盖：所有图片缓存都以
  /// 路径为 key，换路径能让缩略图、查看器、瀑布流一次性拿到新内容，不必
  /// 到处清缓存（清不全就会出现「文件换了、界面还是旧图」）。
  Future<MediaEditOutcome> saveEditedImage({
    required MediaItem source,
    required Uint8List bytes,
    required String extension,
    required int width,
    required int height,
    required bool overwrite,
  }) async {
    final folder = _mediaDirectory;
    if (folder == null) {
      return MediaEditOutcome.failure(
        AppStrings.current.dataEditorStorageNotReady,
      );
    }
    if (bytes.isEmpty) {
      return MediaEditOutcome.failure(AppStrings.current.dataEditorImageEmpty);
    }
    final current = itemById(source.id);
    if (current == null || current.isBundle || current.isVideo) {
      return MediaEditOutcome.failure(AppStrings.current.dataImageMissing);
    }

    // 只接受编辑器实际支持的两种格式；扩展名与 MIME 必须一致，
    // 否则导出到系统相册时会被按错误类型处理。
    final ext = extension.toLowerCase() == 'png' ? 'png' : 'jpg';
    final mime = ext == 'png' ? 'image/png' : 'image/jpeg';
    final displayName = sanitizeFileName(
      _editedDisplayName(current.fileName, ext, overwrite: overwrite),
    );
    final unique = '${DateTime.now().microsecondsSinceEpoch}_$displayName';
    final relativePath = 'media/$unique';
    final dest = File('${folder.path}/$unique');
    try {
      await dest.writeAsBytes(bytes, flush: true);
    } catch (error) {
      debugPrint('写入编辑后的图片失败: $error');
      return MediaEditOutcome.failure(
        AppStrings.current.dataEditorImageSaveFailed,
      );
    }

    if (!overwrite) {
      // 原图属于项目束时，另存的新图也要留在束里：紧挨原图插入，
      // 并把束的收藏 / 相册归属同步给它（与 _expandBundleIds 的口径一致）。
      // 父束以 bundleItemIds 为准查找，兼容旧数据里指向已删除旧束的链接。
      final parentBundle = parentBundleOf(current.id);
      if (parentBundle != null && current.bundleId != parentBundle.id) {
        final currentIndex = _items.indexWhere(
          (entry) => entry.id == current.id,
        );
        if (currentIndex >= 0) {
          _items[currentIndex] = _items[currentIndex].copyWith(
            bundleId: parentBundle.id,
          );
        }
      }
      final item = MediaItem(
        id: _generateId(),
        fileName: displayName,
        relativePath: relativePath,
        kind: MediaKind.image,
        sizeBytes: bytes.length,
        createdAt: current.createdAt,
        addedAt: DateTime.now(),
        width: width,
        height: height,
        mimeType: mime,
        favorite: parentBundle?.favorite ?? false,
        bundleId: parentBundle?.id,
      );
      _items.add(item);
      if (parentBundle != null) {
        final ids = List<String>.of(parentBundle.bundleItemIds);
        final at = ids.indexOf(current.id);
        ids.insert(at >= 0 ? at + 1 : ids.length, item.id);
        final bundleIndex = _items.indexWhere(
          (entry) => entry.id == parentBundle.id,
        );
        if (bundleIndex >= 0) {
          _items[bundleIndex] = parentBundle.copyWith(
            bundleItemIds: ids,
            fileName: AppStrings.current.dataBundleName(ids.length),
          );
          // 束大小按新子项重算，避免顶栏 / 统计页继续显示旧值。
          _refreshBundleSizesForChild(item.id);
        }
        // 项目束进相册时子图一起进；新加的子图不能缺席，否则相册里
        // 会出现「束里多了一张、相册少一张」。
        for (final album in _albums) {
          if (!album.itemIds.contains(parentBundle.id)) continue;
          // 2000 上限与 unbundle 的防御性处理保持一致
          if (album.itemIds.length >= 2000) continue;
          if (!album.itemIds.contains(item.id)) {
            album.itemIds.insert(0, item.id);
          }
        }
      }
      _sortItems();
      notifyListeners();
      await _persist();
      return MediaEditOutcome(item: item);
    }

    final updated = current.copyWith(
      fileName: displayName,
      relativePath: relativePath,
      sizeBytes: bytes.length,
      width: width,
      height: height,
      durationMs: 0,
      mimeType: mime,
    );
    final index = _items.indexWhere((item) => item.id == current.id);
    if (index < 0) {
      // 极少见：写入期间条目被别处删掉。清掉刚写的文件，别留孤儿。
      await _tryDeleteFile(dest);
      return MediaEditOutcome.failure(AppStrings.current.dataImageMissing);
    }
    _items[index] = updated;
    await _tryDeleteFile(fileOf(current));
    // 项目束的 sizeBytes 是创建时求和的结果；换了文件要重新算，
    // 否则顶栏和统计页会继续显示旧大小。
    _refreshBundleSizesForChild(updated.id);
    notifyListeners();
    await _persist();
    return MediaEditOutcome(item: updated);
  }

  /// 保存视频编辑结果（裁切 + 时间剪裁后的临时文件）。
  ///
  /// 原生侧只负责把临时文件导出来，落库仍走这里：统一生成唯一文件名、
  /// 读回真实尺寸/时长，并按 [overwrite] 决定替换还是新增。
  Future<MediaEditOutcome> saveEditedVideo({
    required MediaItem source,
    required File editedFile,
    required bool overwrite,
  }) async {
    final folder = _mediaDirectory;
    if (folder == null) {
      return MediaEditOutcome.failure(
        AppStrings.current.dataEditorStorageNotReady,
      );
    }
    final current = itemById(source.id);
    if (current == null || !current.isVideo) {
      return MediaEditOutcome.failure(AppStrings.current.dataVideoMissing);
    }
    if (!await editedFile.exists() || await editedFile.length() <= 0) {
      return MediaEditOutcome.failure(AppStrings.current.dataEditorVideoEmpty);
    }

    // 以输出文件的实际元数据为准：Media3 可能按编码器要求微调裁切后的
    // 宽高（对齐到偶数等），不能直接用编辑页算出来的值。
    final meta = await _native.metadata(editedFile.path);
    final durationMs =
        (meta['durationMs'] as num?)?.toInt() ?? current.durationMs;
    final width = (meta['width'] as num?)?.toInt() ?? current.width;
    final height = (meta['height'] as num?)?.toInt() ?? current.height;
    final metaMime = meta['mimeType']?.toString() ?? '';
    final mime = metaMime.startsWith('video/') ? metaMime : 'video/mp4';
    final ext = _videoExtensionForMime(mime);
    final displayName = sanitizeFileName(
      _editedDisplayName(current.fileName, ext, overwrite: overwrite),
    );
    final unique = '${DateTime.now().microsecondsSinceEpoch}_$displayName';
    final relativePath = 'media/$unique';
    final dest = File('${folder.path}/$unique');
    try {
      await _adoptEditedFile(editedFile, dest);
    } catch (error) {
      debugPrint('保存编辑后的视频失败: $error');
      return MediaEditOutcome.failure(
        AppStrings.current.dataEditorVideoSaveFailed,
      );
    }

    final sizeBytes = await dest.length();
    if (!overwrite) {
      final item = MediaItem(
        id: _generateId(),
        fileName: displayName,
        relativePath: relativePath,
        kind: MediaKind.video,
        sizeBytes: sizeBytes,
        createdAt: current.createdAt,
        addedAt: DateTime.now(),
        durationMs: durationMs,
        width: width,
        height: height,
        mimeType: mime,
      );
      _items.add(item);
      _sortItems();
      notifyListeners();
      await _persist();
      return MediaEditOutcome(item: item);
    }

    final updated = current.copyWith(
      fileName: displayName,
      relativePath: relativePath,
      sizeBytes: sizeBytes,
      width: width,
      height: height,
      durationMs: durationMs,
      mimeType: mime,
    );
    final index = _items.indexWhere((item) => item.id == current.id);
    if (index < 0) {
      await _tryDeleteFile(dest);
      return MediaEditOutcome.failure(AppStrings.current.dataVideoMissing);
    }
    _items[index] = updated;
    await _tryDeleteFile(fileOf(current));
    notifyListeners();
    await _persist();
    return MediaEditOutcome(item: updated);
  }

  /// 「原名 + 新扩展名」的展示名；另存时加「_编辑」后缀。
  ///
  /// 只替换最后一个扩展名：文件名里带多个点（如 `IMG.2024.jpg`）时，
  /// 前面的点属于名字本身，不能一起砍掉。
  String _editedDisplayName(
    String fileName,
    String extension, {
    required bool overwrite,
  }) {
    final dot = fileName.lastIndexOf('.');
    var base = dot > 0 ? fileName.substring(0, dot) : fileName;
    if (base.trim().isEmpty) base = AppStrings.current.dataMediaFallbackName;
    return overwrite
        ? '$base.$extension'
        : '$base${AppStrings.current.dataEditedSuffix}.$extension';
  }

  /// 把临时文件搬进 media 目录：优先 rename，跨文件系统时退回 copy + 删除。
  Future<void> _adoptEditedFile(File source, File dest) async {
    try {
      await source.rename(dest.path);
    } on FileSystemException {
      await source.copy(dest.path);
      await _tryDeleteFile(source);
    }
  }

  /// 删除文件但不上报失败：旧文件删不掉只会多占一点空间，
  /// 不该因此把已经成功的编辑保存判为失败。
  Future<void> _tryDeleteFile(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (error) {
      debugPrint('删除旧媒体文件失败 ${file.path}: $error');
    }
  }

  /// 项目束的 sizeBytes 在创建时求和；子图被编辑替换后要按新尺寸重算。
  void _refreshBundleSizesForChild(String childId) {
    final byId = itemLookup();
    for (var i = 0; i < _items.length; i++) {
      final bundle = _items[i];
      if (!bundle.isBundle || !bundle.bundleItemIds.contains(childId)) continue;
      var total = 0;
      for (final id in bundle.bundleItemIds) {
        final child = byId[id];
        if (child != null) total += child.sizeBytes;
      }
      if (total != bundle.sizeBytes) {
        _items[i] = bundle.copyWith(sizeBytes: total);
      }
    }
  }

  /// 编辑后的视频统一是 MP4；这里仍然按 MIME 映射，给以后换封装留余地。
  String _videoExtensionForMime(String mime) {
    final lower = mime.toLowerCase();
    if (lower.contains('webm')) return 'webm';
    if (lower.contains('quicktime')) return 'mov';
    return 'mp4';
  }

  // ------------------------------------------------------------ 项目束

  /// 找出包含 [itemId] 的项目束；不是束内图片时返回 null。
  ///
  /// 以束的 `bundleItemIds` 为准：先看子项自己的 `bundleId`（必须指向一个
  /// 真实存在的束，且该束确实列着它），再扫描所有束兜底。旧版本把项目束
  /// 再次打包时，被吸收的子图可能还指向已经删掉的旧束，单看 `bundleId`
  /// 会把「编辑后另存」误判成束外保存。
  MediaItem? parentBundleOf(String itemId) {
    final linkedId = itemById(itemId)?.bundleId;
    if (linkedId != null) {
      final linked = itemById(linkedId);
      if (linked != null &&
          linked.isBundle &&
          linked.bundleItemIds.contains(itemId)) {
        return linked;
      }
    }
    for (final item in _items) {
      if (item.isBundle && item.bundleItemIds.contains(itemId)) return item;
    }
    return null;
  }

  /// 项目束里的图片（按阅读顺序）
  ///
  /// 顺序即 bundleItemIds 的顺序（用户可拖动调整）；已不存在的 id 直接跳过，
  /// 所以返回值可能比 bundleItemIds 短。
  List<MediaItem> bundleChildren(MediaItem bundle) {
    if (!bundle.isBundle || bundle.bundleItemIds.isEmpty) {
      return const <MediaItem>[];
    }
    // 束内可能有几十上百张；逐项 itemById 是 O(张数 × 全库项)，
    // 一次建表后按 id 取，已删除的子图自然被跳过。
    final byId = itemLookup();
    return <MediaItem>[for (final id in bundle.bundleItemIds) ?byId[id]];
  }

  /// 项目束的封面（第一张图），用于缩略图
  MediaItem? bundleCover(MediaItem bundle) {
    if (!bundle.isBundle) return null;
    // 封面正常就是束内第一张，命中立刻返回；不必像 bundleChildren
    // 那样把整束都解析一遍（它在网格里是每张束卡片 build 时都会调的）。
    for (final id in bundle.bundleItemIds) {
      final child = itemById(id);
      if (child != null) return child;
    }
    return null;
  }

  /// 把选中的图片打包成一个项目束；返回错误提示，成功返回 null。
  ///
  /// 只接受图片：视频与「已经是项目束」的条目都会被拒绝（用户要求提示）。
  ///
  /// 补充（按当前实现）：视频仍会被拒绝并返回中文提示；「已经是项目束」的
  /// 条目则被摊平——图片并进新束、原束删除，所以不会出现「束套束」。
  Future<String?> createBundle(Iterable<String> itemIds) async {
    final ids = <String>[];
    final seenIds = <String>{};
    for (final id in itemIds) {
      // 去重：同一张图被多次点选时只算一次
      if (seenIds.add(id)) ids.add(id);
    }
    if (ids.isEmpty) return AppStrings.current.dataBundleNeedImages;
    // 全选打包几千张时，逐项 itemById / List.contains 都会退化成二次方；
    // 先建一次 id 表与选中集合，下面按 id 判定即可。
    final byId = itemLookup();
    final selected = <MediaItem>[];
    final selectedIds = <String>{};
    // 选中的项目束会被摊平：它的图片直接并进新束，原束消失
    var absorbedBundles = 0;
    for (final id in ids) {
      final item = byId[id];
      if (item == null) return AppStrings.current.dataBundleItemMissing;
      if (item.isVideo) return AppStrings.current.dataBundleVideoUnsupported;
      if (item.isBundle) {
        absorbedBundles++;
        for (final childId in item.bundleItemIds) {
          final child = byId[childId];
          if (child == null) continue;
          if (selectedIds.add(child.id)) selected.add(child);
        }
        continue;
      }
      if (selectedIds.add(item.id)) selected.add(item);
    }
    if (selected.isEmpty) return AppStrings.current.dataBundleNeedImages;

    final bundleId = _generateId();
    var totalBytes = 0;
    var earliest = selected.first.createdAt;
    var allFavorite = true;
    // 先把每个相册的成员摊成集合：求交集时逐张调 isInAlbum 会先线性找
    // 相册、再线性 contains，选中项多时是 O(子图 × 相册 × 相册大小)。
    final albumMembers = <String, Set<String>>{
      for (final album in _albums) album.id: album.itemIds.toSet(),
    };
    // 先取全部相册 id，再跟每张子图求交集：最后只剩「所有子图都在」的相册
    final sharedAlbums = <String>{...albumMembers.keys};
    for (final child in selected) {
      totalBytes += child.sizeBytes;
      // 束的时间取最早一张：它在时间线里的位置应该紧挨着这组图片
      if (child.createdAt.isBefore(earliest)) earliest = child.createdAt;
      // 只有全部子图都收藏，束才显示为收藏
      if (!child.favorite) allFavorite = false;
      sharedAlbums.retainWhere(
        (albumId) => albumMembers[albumId]?.contains(child.id) ?? false,
      );
    }

    final bundle = MediaItem(
      id: bundleId,
      fileName: AppStrings.current.dataBundleName(selected.length),
      relativePath: '',
      kind: MediaKind.bundle,
      sizeBytes: totalBytes,
      createdAt: earliest,
      addedAt: DateTime.now(),
      favorite: allFavorite,
      bundleItemIds: <String>[for (final child in selected) child.id],
    );

    // 以 selected（含被吸收项目束的内部图片）为准写入反向链接：
    // 旧实现只处理顶层选中的 id，被吸收子图仍指向已删除的旧束，
    // 之后在束里编辑并「另存」会被当成束外保存。
    for (var i = 0; i < _items.length; i++) {
      final child = _items[i];
      if (!selectedIds.contains(child.id)) continue;
      // 收藏状态上移到束，子项清零，避免同一张图被算两次
      _items[i] = child.copyWith(bundleId: bundleId, favorite: false);
    }
    for (final album in _albums) {
      // 相册里把子图换成束：先撤子图，必要时再把束插进去
      album.itemIds.removeWhere(seenIds.contains);
      // 封面原本是子图的话改指向束，避免封面悬空
      if (album.coverItemId != null && seenIds.contains(album.coverItemId)) {
        album.coverItemId = bundleId;
      }
    }
    if (absorbedBundles > 0) {
      // byId 里还留着被吸收的旧束对象（移除在下面才做），直接按 id 判断。
      final absorbedIds = <String>{
        for (final id in ids)
          if (byId[id]?.isBundle ?? false) id,
      };
      _items.removeWhere((item) => absorbedIds.contains(item.id));
      for (final album in _albums) {
        album.itemIds.removeWhere(absorbedIds.contains);
      }
    }
    _items.add(bundle);
    // 如果这些图片原本都在同一个相册里，项目束也跟着进去
    if (sharedAlbums.length == 1) {
      final album = albumById(sharedAlbums.first);
      if (album != null && !album.itemIds.contains(bundleId)) {
        album.itemIds.insert(0, bundleId);
      }
    }
    _sortItems();
    notifyListeners();
    await _persist();
    return null;
  }

  /// 拆开项目束：内部图片回到时间线，项目束本身消失
  /// 调整项目束内部的图片顺序（长按缩略图拖动后调用）
  ///
  /// 不认识的 id 丢弃，缺的按原顺序补到末尾；顺序没变则不写盘。
  Future<void> setBundleOrder(String bundleId, List<String> orderedIds) async {
    final index = _items.indexWhere((item) => item.id == bundleId);
    if (index < 0) return;
    final bundle = _items[index];
    if (!bundle.isBundle) return;
    final existing = bundle.bundleItemIds.toSet();
    final cleaned = <String>[
      for (final id in orderedIds)
        if (existing.contains(id)) id,
    ];
    for (final id in bundle.bundleItemIds) {
      if (!cleaned.contains(id)) cleaned.add(id);
    }
    if (listEquals(cleaned, bundle.bundleItemIds)) return;
    _items[index] = bundle.copyWith(bundleItemIds: cleaned);
    notifyListeners();
    await _persist();
  }

  /// 把已有图片加进项目束；返回错误提示，成功返回 null。
  ///
  /// 只接受图片：视频返回「不能打包」提示；项目束、已属于其他束的子图与
  /// 不存在的 id 直接跳过（挑选入口已经过滤掉它们）。新子图从相册里摘掉、
  /// 封面指向它们时改指项目束，并把束补进这些相册——与 [createBundle]
  /// 的归属口径一致。
  /// 收藏按「全部子图都收藏才算束收藏」重算，新子图的收藏状态上移给束。
  Future<String?> addToBundle(String bundleId, Iterable<String> itemIds) async {
    final error = _mergeIntoBundle(bundleId, itemIds);
    if (error != null) return error;
    _sortItems();
    notifyListeners();
    await _persist();
    return null;
  }

  /// [addToBundle] 的同步实现：只改内存，不通知也不落盘。
  ///
  /// 导入系统资源时也走这里，让「导入进束」与「手动添加进束」共用同一套
  /// 计数、收藏与相册归属规则；导入循环结束后由调用方统一通知 / 写盘。
  String? _mergeIntoBundle(String bundleId, Iterable<String> itemIds) {
    final index = _items.indexWhere((item) => item.id == bundleId);
    if (index < 0 || !_items[index].isBundle) {
      return AppStrings.current.dataBundleBundleMissing;
    }
    final bundle = _items[index];
    final existing = bundle.bundleItemIds.toSet();
    final byId = itemLookup();
    final added = <MediaItem>[];
    final addedIds = <String>{};
    for (final id in itemIds) {
      // 已在束里或本批次重复的 id 不重复计入
      if (existing.contains(id) || !addedIds.add(id)) continue;
      final item = byId[id];
      if (item == null) continue;
      if (item.isVideo) return AppStrings.current.dataBundleVideoUnsupported;
      // 项目束不嵌套；已经属于其他束的子图也不能再并进来，
      // 否则同一张图会被两个束同时引用。挑选入口已过滤，这里防御性跳过。
      if (item.isBundle || item.bundleId != null) continue;
      added.add(item);
    }
    if (added.isEmpty) return AppStrings.current.dataBundleNeedImages;

    // 新子图原本在相册里的，把成员关系换成项目束；封面指向子图时一并改指。
    for (final album in _albums) {
      if (!album.itemIds.any(addedIds.contains)) continue;
      album.itemIds.removeWhere(addedIds.contains);
      if (album.coverItemId != null && addedIds.contains(album.coverItemId)) {
        album.coverItemId = bundleId;
      }
      if (!album.itemIds.contains(bundleId)) {
        album.itemIds.insert(0, bundleId);
      }
    }

    // 收藏语义不变：只有全部子图都收藏，束才显示为收藏。
    final allFavorite =
        bundle.favorite && added.every((item) => item.favorite);
    // 子图自身的收藏上移到束，避免同一张图被算两次（与 createBundle 一致）。
    for (var i = 0; i < _items.length; i++) {
      final item = _items[i];
      if (!addedIds.contains(item.id)) continue;
      _items[i] = item.copyWith(bundleId: bundleId, favorite: false);
    }

    final nextIds = <String>[
      ...bundle.bundleItemIds,
      for (final item in added) item.id,
    ];
    final totalBytes = bundle.sizeBytes +
        added.fold<int>(0, (sum, item) => sum + item.sizeBytes);
    final bundleIndex = _items.indexWhere((item) => item.id == bundleId);
    if (bundleIndex >= 0) {
      _items[bundleIndex] = bundle.copyWith(
        bundleItemIds: nextIds,
        fileName: AppStrings.current.dataBundleName(nextIds.length),
        sizeBytes: totalBytes,
        favorite: allFavorite,
      );
    }
    return null;
  }

  /// 把多张图片移出项目束；返回实际移出的张数。
  ///
  /// 与逐张调用 [removeFromBundle] 相比只通知 / 写盘一次，多选移出时不会
  /// 因为每张都落盘而卡顿。移空时项目束一起消失，相册引用与封面同步清理。
  Future<int> removeFromBundleMany(
    String bundleId,
    Iterable<String> childIds,
  ) async {
    final index = _items.indexWhere((item) => item.id == bundleId);
    if (index < 0 || !_items[index].isBundle) return 0;
    final bundle = _items[index];
    final wanted = childIds.toSet();
    final removedIds = <String>[
      for (final id in bundle.bundleItemIds)
        if (wanted.contains(id)) id,
    ];
    if (removedIds.isEmpty) return 0;
    final removedSet = removedIds.toSet();
    final remaining = <String>[
      for (final id in bundle.bundleItemIds)
        if (!removedSet.contains(id)) id,
    ];
    // 子图回到时间线：收藏状态从束下放，与单张移出同一口径。
    for (var i = 0; i < _items.length; i++) {
      final item = _items[i];
      if (!removedSet.contains(item.id) || item.bundleId != bundleId) continue;
      _items[i] = item.copyWith(
        bundleId: null,
        favorite: bundle.favorite || item.favorite,
      );
    }
    if (remaining.isEmpty) {
      _items.removeWhere((item) => item.id == bundleId);
      for (final album in _albums) {
        album.itemIds.remove(bundleId);
        if (album.coverItemId == bundleId) album.coverItemId = null;
      }
    } else {
      final bundleIndex = _items.indexWhere((item) => item.id == bundleId);
      if (bundleIndex >= 0) {
        final byId = itemLookup();
        _items[bundleIndex] = bundle.copyWith(
          bundleItemIds: remaining,
          fileName: AppStrings.current.dataBundleName(remaining.length),
          sizeBytes: remaining.fold<int>(
            0,
            (sum, id) => sum + (byId[id]?.sizeBytes ?? 0),
          ),
        );
      }
    }
    _sortItems();
    notifyListeners();
    await _persist();
    return removedIds.length;
  }

  /// 把一张图片移出项目束：图片回到「图片」页，项目束保留。
  ///
  /// * 子项清空 [MediaItem.bundleId]，时间线会重新显示它；
  /// * 收藏状态从束下放（与 [unbundle] 口径一致），相册归属保持原样；
  /// * 移出最后一张时项目束一起消失，相册里指向它的引用与封面一起清掉。
  ///
  /// 返回 null 表示成功，否则是给用户看的错误文案。
  Future<String?> removeFromBundle(String bundleId, String childId) async {
    final bundle = itemById(bundleId);
    if (bundle == null || !bundle.isBundle) {
      return AppStrings.current.dataBundleBundleMissing;
    }
    if (!bundle.bundleItemIds.contains(childId)) {
      return AppStrings.current.dataBundleChildMissing;
    }
    final child = itemById(childId);
    if (child == null) return AppStrings.current.dataImageMissing;

    final remaining = <String>[
      for (final id in bundle.bundleItemIds)
        if (id != childId) id,
    ];
    if (remaining.isEmpty) {
      _items.removeWhere((item) => item.id == bundleId);
      for (final album in _albums) {
        album.itemIds.remove(bundleId);
        if (album.coverItemId == bundleId) album.coverItemId = null;
      }
    } else {
      final index = _items.indexWhere((item) => item.id == bundleId);
      if (index >= 0) {
        _items[index] = bundle.copyWith(
          bundleItemIds: remaining,
          fileName: AppStrings.current.dataBundleName(remaining.length),
          sizeBytes: _items
              .where((item) => remaining.contains(item.id))
              .fold<int>(0, (sum, item) => sum + item.sizeBytes),
        );
      }
    }
    final childIndex = _items.indexWhere((item) => item.id == childId);
    if (childIndex >= 0) {
      _items[childIndex] = _items[childIndex].copyWith(
        bundleId: null,
        favorite: bundle.favorite || _items[childIndex].favorite,
      );
    }
    _sortItems();
    notifyListeners();
    await _persist();
    return null;
  }

  /// 拆开项目束：内部图片回到时间线，束记录删除（文件不动）。
  ///
  /// 收藏状态从束下放到子项；相册里把束换回子项（只补还没有的，避免重复），
  /// 封面指向束时改指第一张子图。会落盘。
  Future<void> unbundle(String bundleId) async {
    final bundle = itemById(bundleId);
    if (bundle == null || !bundle.isBundle) return;
    final childIds = <String>{...bundle.bundleItemIds};
    for (var i = 0; i < _items.length; i++) {
      final child = _items[i];
      if (child.bundleId != bundleId) continue;
      _items[i] = child.copyWith(
        bundleId: null,
        favorite: bundle.favorite || child.favorite,
      );
    }
    for (final album in _albums) {
      final hadBundle = album.itemIds.remove(bundleId);
      // 2000 是防御性上限：相册 id 列表异常膨胀时不再追加，避免列表渲染卡死
      if (hadBundle && childIds.isNotEmpty && album.itemIds.length < 2000) {
        // 只补还没有的内部图片：收藏/加入相册时它们可能已经同步进来了，
        // 直接 addAll 会导致相册里出现重复条目。
        final existing = album.itemIds.toSet();
        for (final childId in childIds) {
          if (existing.add(childId)) album.itemIds.add(childId);
        }
      }
      // 顺手清掉历史遗留的重复条目
      if (album.itemIds.length != album.itemIds.toSet().length) {
        final deduped = <String>[];
        final seen = <String>{};
        for (final id in album.itemIds) {
          if (seen.add(id)) deduped.add(id);
        }
        album.itemIds
          ..clear()
          ..addAll(deduped);
      }
      if (album.coverItemId == bundleId) {
        album.coverItemId = childIds.isEmpty ? null : childIds.first;
      }
    }
    _items.removeWhere((item) => item.id == bundleId);
    _sortItems();
    notifyListeners();
    await _persist();
  }

  /// 导出到系统相册，返回成功数量
  /// 把条目展开成「真正有文件的图片/视频」：项目束会展开成内部所有图片
  ///
  /// 非项目束原样返回；束内已不存在的 id 自动跳过。
  List<MediaItem> _expandForExport(
    MediaItem item,
    Map<String, MediaItem> byId,
  ) {
    if (!item.isBundle) return <MediaItem>[item];
    return <MediaItem>[for (final id in item.bundleItemIds) ?byId[id]];
  }

  /// 导出到系统相册，返回成功数量。
  ///
  /// 项目束展开成内部所有图片逐个导出；文件不存在或单张失败只跳过，不中断
  /// 其余项。不会改动本地库。
  Future<int> exportToGallery(Iterable<String> itemIds) async {
    var count = 0;
    // 先把 id 展开成真正带文件的条目：项目束在这一步被摊平。
    // 一次建表，批量导出（含多个项目束）不会逐项扫全库。
    final byId = itemLookup();
    final expanded = <MediaItem>[
      for (final id in itemIds)
        if (byId[id] case final item?) ..._expandForExport(item, byId),
    ];
    for (final item in expanded) {
      final file = fileOf(item);
      if (!await file.exists()) continue;
      try {
        await _native.exportToGallery(
          path: file.path,
          mimeType: item.effectiveMimeType,
          displayName: item.fileName,
        );
        count++;
      } catch (error) {
        debugPrint('导出失败 ${item.fileName}: $error');
      }
    }
    return count;
  }

  /// 相册占用空间；[albumId] 传 null 表示「未分类」。
  ///
  /// 项目束按记录里的 sizeBytes 累加（它已等于子图之和），不重复计算；
  /// 只统计仍存在的条目。
  int bytesOfAlbum(String? albumId) =>
      itemsOfAlbum(albumId).fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// 每个相册的占用空间，一次扫完。
  ///
  /// 统计页每行都要一个字节数；逐行调 [bytesOfAlbum] 会为每个相册重建
  /// 一次 id 表，相册多时是 O(相册数 × 全库项)。这里只建一次表，再按
  /// 各相册的归属关系累加，总体 O(全库 + 全部归属)。
  Map<String, int> albumBytes() {
    final byId = itemLookup();
    return <String, int>{
      for (final album in _albums)
        album.id: album.itemIds.fold<int>(0, (sum, id) {
          final item = byId[id];
          // 与 itemsOfAlbum 同口径：束内图片不重复计，悬空 id 跳过。
          if (item == null || item.bundleId != null) return sum;
          return sum + item.sizeBytes;
        }),
    };
  }

  // ------------------------------------------------------------ 开发者测试

  /// 生成一批演示图片，方便在没有系统相册权限或空数据时测试界面。
  ///
  /// 只生成图片，不创建相册：相册排版交给用户自己的相册或后续手动创建。
  /// 可重复执行：先清掉旧演示内容（id 带 `devseed_` 前缀）再重建，
  /// 不会碰用户自己的媒体与相册。图片在运行时用 Canvas 生成，不占 assets。
  Future<DemoSeedOutcome> seedDemoContent() async {
    final folder = _mediaDirectory;
    if (folder == null || _rootPath.isEmpty) {
      return DemoSeedOutcome(
        error: AppStrings.current.dataDeveloperStorageNotReady,
      );
    }

    // 先全部生成到内存里：任何一张失败都不动现有数据。
    final rendered =
        <({List<int> bytes, int width, int height, String fileName})>[];
    try {
      for (var i = 0; i < _demoImageSpecs.length; i++) {
        final spec = _demoImageSpecs[i];
        final png = await renderDemoPngBytes(
          index: i,
          width: spec.$1,
          height: spec.$2,
        );
        rendered.add((
          bytes: png.bytes,
          width: png.width,
          height: png.height,
          fileName: '$_demoFilePrefix${(i + 1).toString().padLeft(2, '0')}.png',
        ));
      }
    } catch (error, stack) {
      debugPrint('生成演示图片失败: $error\n$stack');
      return DemoSeedOutcome(
        error: AppStrings.current.dataDeveloperSeedFailed(error),
      );
    }

    // 从这一步开始改内存与磁盘：先去掉旧种子，再写新文件。
    await _removeDemoContent();
    final now = DateTime.now();
    final stamp = now.microsecondsSinceEpoch;
    final items = <MediaItem>[];
    for (var i = 0; i < rendered.length; i++) {
      final image = rendered[i];
      // 微秒时间戳前缀：同名文件不会互相覆盖，目录也按写入顺序排列。
      final unique = '${stamp + i}_${image.fileName}';
      try {
        final file = File('${folder.path}/$unique');
        await file.writeAsBytes(image.bytes, flush: true);
        final item = MediaItem(
          id: '$_demoItemPrefix${i + 1}',
          fileName: image.fileName,
          relativePath: 'media/$unique',
          kind: MediaKind.image,
          sizeBytes: image.bytes.length,
          // 每 3 张往前挪一天，时间线能出现多个日期分组。
          createdAt: now.subtract(Duration(days: i ~/ 3, hours: (i % 3) * 3)),
          addedAt: now,
          width: image.width,
          height: image.height,
          mimeType: 'image/png',
          favorite: i % 4 == 0,
        );
        _items.add(item);
        items.add(item);
      } catch (error) {
        debugPrint('写入演示图片失败 ${image.fileName}: $error');
      }
    }
    if (items.isEmpty) {
      notifyListeners();
      await _persist();
      return DemoSeedOutcome(
        error: AppStrings.current.dataDeveloperSeedWriteFailed,
      );
    }

    _sortItems();
    notifyListeners();
    await _persist();
    return DemoSeedOutcome(items: items.length);
  }

  /// 清除全部演示内容；只删 id 带演示前缀的条目和文件。
  ///
  /// 返回删除的记录数 + 相册数，便于界面提示。
  Future<int> removeDemoContent() async {
    final removed = await _removeDemoContent();
    if (removed == 0) return 0;
    _sortItems();
    notifyListeners();
    await _persist();
    return removed;
  }

  /// 真正的清理逻辑：被生成流程复用，本身不通知也不写盘。
  ///
  /// 先收敛所有相册里的演示 id（用户可能把演示图片加进了自己的相册），
  /// 再删演示相册及其卡片样式，避免留下悬空成员或悬空配置。
  Future<int> _removeDemoContent() async {
    final doomed = _items
        .where((item) => item.id.startsWith(_demoItemPrefix))
        .toList();
    final doomedIds = doomed.map((item) => item.id).toSet();
    for (final item in doomed) {
      _items.remove(item);
      try {
        final file = fileOf(item);
        if (await file.exists()) await file.delete();
      } catch (error) {
        debugPrint('删除演示文件失败 ${item.fileName}: $error');
      }
    }
    for (final album in _albums) {
      album.itemIds.removeWhere(doomedIds.contains);
    }
    final albumCount = _albums
        .where((album) => album.id.startsWith(_demoAlbumPrefix))
        .length;
    _albums.removeWhere((album) => album.id.startsWith(_demoAlbumPrefix));
    _cardStyles.removeWhere((key, _) => key.startsWith(_demoAlbumPrefix));
    _cardTextAligns.removeWhere((key, _) => key.startsWith(_demoAlbumPrefix));
    _cardPhotoCounts.removeWhere((key, _) => key.startsWith(_demoAlbumPrefix));
    // 用户可能拖过卡片顺序；顺手清掉演示相册留下的排位 key。
    _cardOrder.removeWhere((key) => key.startsWith(_demoAlbumPrefix));
    return doomed.length + albumCount;
  }

  /// 演示图片尺寸：横图 / 竖图 / 方图 / 极端长宽比混用，共 24 张，
  /// 覆盖瀑布流和所有卡片样式。
  static const List<(int, int)> _demoImageSpecs = <(int, int)>[
    (900, 1200),
    (1200, 900),
    (1000, 1000),
    (900, 1400),
    (1400, 900),
    (1000, 1000),
    (1200, 800),
    (800, 1200),
    (1100, 1100),
    (900, 1500),
    (1500, 900),
    (1000, 1200),
    (1200, 1600),
    (1600, 1200),
    (1000, 700),
    (700, 1000),
    (1300, 1000),
    (1000, 1300),
    (800, 800),
    (1000, 1600),
    (1600, 1000),
    (1100, 800),
    (800, 1100),
    (1200, 1000),
  ];

  /// 后台预生成网格缩略图：图片小文件 + 视频封面。
  ///
  /// 网格滚动时如果现场解码原图 / 抽视频帧，每滚过一屏都会有一批解码
  /// 尖峰；这里在启动后、导入完成后把缺的缩略图补到 `cache/thumbs/`，
  /// 格子之后直接加载几十 KB 的小文件。
  ///
  /// 串行执行，同一时刻只跑一轮；运行期间再被调用只记一个标记，结束后
  /// 补跑一轮（导入流程用得到）。失败只打日志，不影响任何业务状态。
  /// 非 Android 平台直接返回：没有原生缩略图能力，网格继续走原图解码。
  Future<void> prewarmGridThumbnails() {
    if (!NativeGallery.isSupported) return Future<void>.value();
    final running = _thumbnailPrewarm;
    if (running != null) {
      _thumbnailPrewarmQueued = true;
      return running;
    }
    final future = _runGridThumbnailPrewarm().whenComplete(() {
      _thumbnailPrewarm = null;
      if (_thumbnailPrewarmQueued) {
        _thumbnailPrewarmQueued = false;
        unawaited(prewarmGridThumbnails());
      }
    });
    _thumbnailPrewarm = future;
    return future;
  }

  /// 预生成的一轮实际工作：先图片、后视频，按可见列表顺序处理。
  Future<void> _runGridThumbnailPrewarm() async {
    try {
      final imagePaths = <String>[];
      final videoPaths = <String>[];
      // 项目束是复合条目，网格只用第一张子图当封面；束内其余图片不出现在
      // 网格里，等查看器真正用到时再按需生成，不占预生成的时间与磁盘。
      final seen = <String>{};
      for (final item in _items) {
        final MediaItem? target;
        if (item.isBundle) {
          target = bundleCover(item);
        } else if (item.bundleId != null) {
          continue;
        } else {
          target = item;
        }
        if (target == null || target.isBundle) continue;
        final path = fileOf(target).path;
        if (!seen.add('${target.isVideo ? 'v' : 'i'}:$path')) continue;
        if (target.isVideo) {
          videoPaths.add(path);
        } else {
          imagePaths.add(path);
        }
      }

      // 图片数量最多、单张最快，先铺网格主体；分批调用原生批量接口，
      // 原生侧在线程池里逐张解码，批次之间 Flutter 事件循环可以正常处理
      // 滚动与手势。
      //
      // LRU 按插入顺序淘汰：预生成从新到旧，最早写入的新图反而最先被
      // 挤掉，而它们正是时间线顶部最先看到的。这里顺手记下最新的一批，
      // 最后再按「旧 → 新」重写一遍，把顶部留在缓存里。
      final recentThumbs = <String, String>{};
      const chunkSize = 24;
      for (var start = 0; start < imagePaths.length; start += chunkSize) {
        final end = min(start + chunkSize, imagePaths.length);
        final missing = <String>[
          for (var i = start; i < end; i++)
            if (thumbnails.cachedImageThumb(imagePaths[i]) == null)
              imagePaths[i],
        ];
        if (missing.isEmpty) continue;
        await thumbnails.prewarmImages(
          missing,
          pixels: ThumbnailCache.gridImagePixels,
        );
        // 批量方法会把成功结果写进缓存；读回来是为了最后重排 LRU。
        for (final path in missing) {
          final thumb = thumbnails.cachedImageThumb(path);
          if (thumb == null) continue;
          if (recentThumbs.length < thumbnails.maxResolvedEntries) {
            recentThumbs[path] = thumb;
          }
        }
      }

      // 视频封面抽帧比图片解码贵一个数量级，放在最后；数量通常也少得多。
      for (final path in videoPaths) {
        if (thumbnails.cachedVideoFrame(
              path,
              pixels: ThumbnailCache.gridVideoPixels,
            ) !=
            null) {
          continue;
        }
        await thumbnails.videoFrame(
          path,
          pixels: ThumbnailCache.gridVideoPixels,
        );
      }

      // 最新的一批按「旧 → 新」重新入队，时间线顶部滚回来时同步命中；
      // 更旧的条目仍会命中磁盘文件，只是要多走一次平台通道。
      for (final entry in recentThumbs.entries.toList().reversed) {
        thumbnails.recordImageThumb(entry.key, entry.value);
      }
    } catch (error) {
      debugPrint('预生成网格缩略图失败: $error');
    }
  }

  /// 清空缩略图缓存：内存两级缓存 + 磁盘上的 thumbs/ 目录。
  ///
  /// 只删缓存，不动媒体文件；目录删不掉只打日志（缓存丢了会自动重建）。
  Future<void> clearThumbnailCache() async {
    thumbnails.clear();
    if (_cachePath.isEmpty) return;
    try {
      // thumbs/ 是原生侧生成缩略图的落盘位置，整目录删掉最省事
      final dir = Directory('$_cachePath/thumbs');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (error) {
      debugPrint('清理缩略图缓存失败: $error');
    }
  }

  /// 重新读取当前根目录的索引（外部改动过文件、设置页「重新扫描相册」）。
  ///
  /// 不重新探测权限、也不在内部 / 公共目录之间合并：存储切换统一由
  /// refreshStorageAccess / syncStorageAccess 负责。列表由 _readIndex
  /// 在解析完 JSON 后同步替换，界面只会看到旧值直接变成新值。
  Future<void> reload() async {
    await _readIndex();
    await _purgeExpiredTrash();
    notifyListeners();
    // 重新扫描可能带进新的媒体文件，顺带补齐它们的网格缩略图。
    unawaited(prewarmGridThumbnails());
  }
}

/// 一次从磁盘读出的资料库快照，用于内部 / 公共目录之间的合并。
///
/// 只带需要跨根目录搬运的内容：媒体、相册、回收站与相册卡片样式。
/// 主题 / 背景等设置留在各自的索引里，切到哪个目录就用哪份设置。
class _LibrarySnapshot {
  const _LibrarySnapshot({
    required this.rootPath,
    required this.items,
    required this.albums,
    required this.trash,
    required this.cardStyles,
    required this.cardTextAligns,
    required this.cardPhotoCounts,
  });

  /// 快照来源根目录，复制文件时用它拼绝对路径。
  final String rootPath;

  final List<MediaItem> items;
  final List<Album> albums;
  final List<TrashEntry> trash;
  final Map<String, AlbumCardStyle> cardStyles;
  final Map<String, AlbumCardTextAlign> cardTextAligns;
  final Map<String, int> cardPhotoCounts;
}

/// 相册卡片展示样式（每张卡片独立，持久化在 settings.albumCardStyles）
///
/// 除默认样式外，其余样式都由 `utils/album_card_layout.dart` 算出每张
/// 照片的位置 / 大小 / 角度：每张卡片的图片数量可调（最多 13 张），
/// 照片可以摆到卡片任何位置。
enum AlbumCardStyle {
  /// 默认：圆角封面 + 左对齐标题
  classic('默认'),

  /// 层叠：所有照片错落叠成一摞，按住时向外散开
  stacked('层叠'),

  /// 扇形：照片以底边中点为轴摊开，像手里的一把折扇
  fan('扇形'),

  /// 散落：照片撒满整张卡片，每张角度都不同
  scatter('散落'),

  /// 拼贴：照片铺成一张略带错位的拼贴墙，按住时收拢成网格
  collage('拼贴'),

  /// 胶片：横向画幅排成一条斜穿卡片的深色胶片
  film('胶片'),

  /// 环形：照片围成一圈，按住时整圈旋转并向外扩
  carousel('环形'),

  /// 阶梯堆：主图居中，照片只码在主图对角线下方，按住时台阶抽长
  staircase('阶梯堆'),

  /// 螺旋：照片沿螺旋从中心向外绕，按住时旋开
  spiral('螺旋'),

  /// 立方：三张照片组成等距立方体，按住时展开成平面网格
  cube('立方'),

  /// 瀑布：不等高的瀑布墙，按住时收拢成整齐网格
  waterfall('瀑布'),

  /// 手风琴：照片交替折成一条手风琴，按住时拉直展开
  accordion('手风琴'),

  /// 焦点网格：大封面居中，周围一圈小图；按住时焦点收向封面
  focusGrid('焦点网格'),

  /// 黑胶：封面是黑胶唱片，其它照片是专辑封套
  vinyl('黑胶'),

  /// 邮票：照片排成一版邮票，按住时微微掀起
  stamp('邮票'),

  /// 文件夹：照片像文件一样层层叠放，按住时封面向下滑出、背后的照片向上抽出。
  /// 枚举名保留 windowsFolder，兼容旧版本已保存的卡片样式。
  windowsFolder('文件夹');

  const AlbumCardStyle(this.label);

  /// 菜单里显示的中文名；持久化用的是枚举的 name。
  ///
  /// 保持原样供测试与按字面量取用的地方使用；界面展示请改用
  /// [localizedLabel]，中文下两者完全一致。
  final String label;

  /// 当前语言下的菜单展示名；数据层没有 BuildContext，走 AppStrings.current。
  String get localizedLabel {
    final strings = AppStrings.current;
    return switch (this) {
      AlbumCardStyle.classic => strings.dataCardStyleClassic,
      AlbumCardStyle.stacked => strings.dataCardStyleStacked,
      AlbumCardStyle.fan => strings.dataCardStyleFan,
      AlbumCardStyle.scatter => strings.dataCardStyleScatter,
      AlbumCardStyle.collage => strings.dataCardStyleCollage,
      AlbumCardStyle.film => strings.dataCardStyleFilm,
      AlbumCardStyle.carousel => strings.dataCardStyleCarousel,
      AlbumCardStyle.staircase => strings.dataCardStyleStaircase,
      AlbumCardStyle.spiral => strings.dataCardStyleSpiral,
      AlbumCardStyle.cube => strings.dataCardStyleCube,
      AlbumCardStyle.waterfall => strings.dataCardStyleWaterfall,
      AlbumCardStyle.accordion => strings.dataCardStyleAccordion,
      AlbumCardStyle.focusGrid => strings.dataCardStyleFocusGrid,
      AlbumCardStyle.vinyl => strings.dataCardStyleVinyl,
      AlbumCardStyle.stamp => strings.dataCardStyleStamp,
      AlbumCardStyle.windowsFolder => strings.dataCardStyleWindowsFolder,
    };
  }
}

/// 把索引里的样式名解析成枚举；未知 / 非字符串一律返回 null。
AlbumCardStyle? _cardStyleByName(Object? value) {
  if (value is! String) return null;
  for (final style in AlbumCardStyle.values) {
    if (style.name == value) return style;
  }
  return null;
}

/// 相册卡片底部文字的位置（每张卡片独立，持久化在 settings.albumCardTextAligns）
enum AlbumCardTextAlign {
  /// 靠左：默认，和标题原来的位置一致
  left('靠左'),

  /// 居中：标题与数量/体积都居中
  center('居中'),

  /// 靠右：标题与数量/体积都靠右
  right('靠右');

  const AlbumCardTextAlign(this.label);

  /// 菜单里显示的中文名；持久化用的是枚举的 name。
  ///
  /// 保持原样供测试与按字面量取用的地方使用；界面展示请改用
  /// [localizedLabel]，中文下两者完全一致。
  final String label;

  /// 当前语言下的菜单展示名；数据层没有 BuildContext，走 AppStrings.current。
  String get localizedLabel {
    final strings = AppStrings.current;
    return switch (this) {
      AlbumCardTextAlign.left => strings.dataCardTextAlignLeft,
      AlbumCardTextAlign.center => strings.dataCardTextAlignCenter,
      AlbumCardTextAlign.right => strings.dataCardTextAlignRight,
    };
  }
}

/// 把索引里的文字位置名解析成枚举；未知 / 非字符串一律返回 null。
AlbumCardTextAlign? _cardTextAlignByName(Object? value) {
  if (value is! String) return null;
  for (final align in AlbumCardTextAlign.values) {
    if (align.name == value) return align;
  }
  return null;
}

/// 主题模式（与 Flutter 的 ThemeMode 一一对应，避免 model 层依赖 material）
enum ThemeModeSetting {
  /// 跟随系统的深浅色（默认）
  system('跟随系统'),

  /// 强制浅色
  light('浅色'),

  /// 强制深色
  dark('深色');

  const ThemeModeSetting(this.label);

  /// 设置页里显示的中文名；只影响展示，持久化用的是枚举的 name
  final String label;
}

/// 按扩展名猜一下是不是视频（重建索引、外来文件兜底时用）
///
/// 正常导入的条目都有 mimeType，只有重建索引或外部文件才需要靠扩展名兜底；
/// 认不出来就按图片处理。
bool _looksLikeVideo(String fileName) {
  // 常见容器格式；写死在这里而不是问系统，避免每次判断都走平台通道
  const videoExtensions = <String>[
    '.mp4',
    '.mov',
    '.m4v',
    '.mkv',
    '.webm',
    '.3gp',
    '.avi',
    '.ts',
  ];
  final lower = fileName.toLowerCase();
  return videoExtensions.any(lower.endsWith);
}

/// 生成全局唯一的条目 id：微秒时间戳（36 进制）+ 随机后缀。
///
/// 不用 UUID 是为了短且大致按时间有序；同一微秒内多次调用也能靠随机部分
/// 区分。只保证「极大概率不重复」，不做数据库级别的唯一性校验。
String _generateId() {
  final now = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final random = Random().nextInt(0x7fffffff).toRadixString(36);
  return '$now$random';
}
