// EmbeddingGemma 2（740M Omnimodal）的模型生命周期与语义索引。
//
// 分工：
//  - 模型下载 / 本地导入 / 删除 / 启用状态在这里统一管理；
//  - 真正的推理交给 flutter_edge_ai_litertlm（LiteRT-LM 的 .litertlm）；
//  - 向量与增量索引交给 EmbeddingIndex，存独立目录，不写进 index.json。
//
// 平台：只支持 Android。其它平台初始化后直接进入 unsupported，调用方
// （设置页 / 相册页卡片）据此隐藏或提示，不会触发任何原生库加载。
//
// 索引策略：图片 / 项目束封面走视觉塔；视频抽 3 帧 + 首段音轨；文本查询
// 走 retrievalQuery。所有向量截断到 256 维并 L2 归一化，检索用点积。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_strings.dart';
import '../../l10n/strings_ai.dart';
import '../../models/media_item.dart';
import '../gallery_repository.dart';
import '../native_gallery.dart';
import 'ai_index_foreground_service.dart';
import 'embedding_index.dart';

/// 模型当前处于哪个阶段。
enum AiModelStatus {
  /// 非 Android，功能不可用
  unsupported,

  /// 正在恢复插件 / 检查已安装模型
  initializing,

  /// 没有模型文件
  notInstalled,

  /// 正在下载（[EmbeddingGemmaService.downloadProgress] 有值）
  downloading,

  /// 本地导入后正在安装
  installing,

  /// 模型可用
  ready,

  /// 下载 / 加载 / 导入失败
  error,
}

/// 一个可下载 / 已安装的模型条目。
///
/// 目录变体与本地导入的模型共用这一种表示：
/// - 目录条目带 [variant]，下载与激活都走插件目录；
/// - 本地条目带 [customPath]，激活时走 `modelFromFile`。
@immutable
class AiModelEntry {
  const AiModelEntry({
    required this.id,
    required this.filename,
    required this.displayName,
    required this.familyLabel,
    required this.sizeBytes,
    required this.supportsImage,
    required this.supportsAudio,
    this.variant,
    this.customPath,
    this.installed = false,
  });

  /// 稳定标识（目录变体 id 或 `custom-…`），索引目录按它区分。
  final String id;

  /// 插件侧的安装文件名：`isModelInstalled` / `uninstallModel` 用它。
  final String filename;

  /// 完整名称，用于当前模型、确认对话框等；列表行用 [variantLabel]。
  /// 例如「EmbeddingGemma 2 · 740M · 通用版 · CPU」。
  final String displayName;

  /// 系列说明，例如「EmbeddingGemma 2 · 740M」。
  final String familyLabel;

  final int sizeBytes;

  /// 是否能嵌图片 / 视频帧。本应用只列出带视觉塔的模型。
  final bool supportsImage;

  /// 是否能嵌音频；没有音频塔的模型会跳过视频音轨。
  final bool supportsAudio;

  /// 目录变体；本地导入的条目为 null。
  final LiteRtEmbedderVariant? variant;

  /// 本地导入副本的路径；仅自定义条目有值。
  final String? customPath;

  /// 当前是否已装进插件（每次刷新安装列表后更新）。
  final bool installed;

  bool get isCustom => variant == null;

  String get capabilityLabel {
    final strings = AppStrings.current;
    return switch ((supportsImage, supportsAudio)) {
      (true, true) => strings.aiCapabilityTextImageAudio,
      (true, false) => strings.aiCapabilityTextImage,
      (false, true) => strings.aiCapabilityTextAudio,
      (false, false) => strings.aiCapabilityTextOnly,
    };
  }

  /// 分组列表里的短标题：组标题已经写了系列名，行内只保留变体部分，
  /// 例如「EmbeddingGemma 2 · 740M · 通用版 · CPU」→
  /// 「通用版 · CPU」，避免在窄屏上被省略号截断。
  String get variantLabel {
    final prefix = '$familyLabel · ';
    return displayName.startsWith(prefix)
        ? displayName.substring(prefix.length)
        : displayName;
  }

  AiModelEntry copyWith({bool? installed}) => AiModelEntry(
    id: id,
    filename: filename,
    displayName: displayName,
    familyLabel: familyLabel,
    sizeBytes: sizeBytes,
    supportsImage: supportsImage,
    supportsAudio: supportsAudio,
    variant: variant,
    customPath: customPath,
    installed: installed ?? this.installed,
  );
}

/// 索引完成后的一条相似内容分组。
///
/// 智能整理按不同向量来源会得到图片 / 项目束、视频音频、视频画面三类
/// 分组；相册找相似仍只用图片向量，共用这一个数据类。
class AiPhotoCluster {
  const AiPhotoCluster(this.items, {this.scores = const <String, double>{}});

  final List<MediaItem> items;

  /// 组内每一项与组中心的余弦相似度（媒体 id → 分数）。
  ///
  /// 分组页把同一份映射交给缩略图左下角，显示与「找相似」一致的
  /// 两位小数；没有分数的条目只显示缩略图。
  final Map<String, double> scores;
}

/// 目录模型首选的国内镜像地址。
@visibleForTesting
String embeddingMirrorUrl(String officialUrl) =>
    officialUrl.replaceFirst('https://huggingface.co', 'https://hf-mirror.com');

/// 激活已安装目录模型时应传给插件的来源 URL。
///
/// 插件按「来源 URL 完全一致」判断是不是同一份安装；镜像安装的模型
/// 必须继续用镜像地址激活，否则会被当成另一份文件重新下载。
/// 优先级：本机记录的来源 → 镜像地址。
@visibleForTesting
String resolveEmbeddingActivationSource({
  required String officialUrl,
  String? storedSource,
}) {
  if (storedSource != null && storedSource.isNotEmpty) return storedSource;
  return embeddingMirrorUrl(officialUrl);
}

/// EmbeddingGemma 2 的模型与索引服务。
///
/// 生命周期归 Provider；页面只读 getter 和调用方法，不直接碰插件。
class EmbeddingGemmaService extends ChangeNotifier {
  EmbeddingGemmaService(
    this.repository, {
    this.native = const NativeGallery(),
    this.indexForeground = const AiIndexForegroundService(),
  });

  static const String _kEnabled = 'ai.embeddinggemma.enabled';
  static const String _kActiveFilename = 'ai.embeddinggemma.activeFilename';
  static const String _kCustomModels = 'ai.embeddinggemma.customModels';

  /// 目录模型的实际安装来源（文件名 → 下载 URL）。
  ///
  /// 插件的 install() 只在来源 URL 完全一致时才跳过下载：镜像安装的
  /// 记录是 hf-mirror.com，恢复 / 切换时若改成官方地址，会被当成另一
  /// 份安装重新完整下载（国内网络下通常直接失败）。所以来源必须原样
  /// 记住，恢复时按原来源重新激活。
  static const String _kModelSources = 'ai.embeddinggemma.modelSources';

  /// 设置页只提供一个系列。纯文本模型（270M / 300M / Gecko）无法索引
  /// 照片和视频，与本应用的核心功能冲突，因此不列入可下载清单。
  static const List<LiteRtEmbedderModel> _catalogFamilies =
      <LiteRtEmbedderModel>[LiteRtEmbedders.embeddinggemma2_740m];

  /// 只支持 Android：模型原生库与 Universal Embedder 都按 Android 验证过。
  static bool get platformSupported => !kIsWeb && Platform.isAndroid;

  final GalleryRepository repository;
  final NativeGallery native;

  /// Android 前台服务封装：索引期间保活并显示进度通知。
  final AiIndexForegroundService indexForeground;

  SharedPreferences? _prefs;
  EmbeddingIndex? _index;
  EmbeddingModel? _embedder;
  bool _disposed = false;
  bool _initialized = false;
  bool _initializing = false;

  bool _enabled = false;
  AiModelStatus _status = AiModelStatus.initializing;
  int _downloadProgress = 0;
  String? _error;
  CancelToken? _downloadCancel;

  /// 插件里当前已安装的文件名集合，`isModelInstalled` 的批量快照。
  final Set<String> _installedFiles = <String>{};

  /// 本地导入的模型，按安装文件名索引；目录条目由目录即时生成。
  final Map<String, AiModelEntry> _customEntries = <String, AiModelEntry>{};

  /// 目录模型的实际下载来源；激活时原样交回插件，见 [_kModelSources]。
  final Map<String, String> _modelSources = <String, String>{};

  /// 当前激活的安装文件名；null 表示没有可用模型。
  String? _activeFilename;

  /// 当前索引目录对应的模型 key。
  String? _activeIndexKey;

  bool _indexing = false;
  bool _pauseRequested = false;
  int _indexDone = 0;
  int _indexTotal = 0;
  String _indexStage = '';
  Timer? _indexDebounce;
  int? _lastItemCount;
  bool _repoListenerAttached = false;
  bool _restartRequested = false;

  /// 前台服务是否已启动：只有真正有活可干才启动，避免每次打开应用都
  /// 闪一条通知。
  bool _indexForegroundActive = false;

  /// 通知刷新节流：记录上一次推送给原生服务的时间。
  DateTime? _lastIndexNotificationAt;

  /// 本次索引真正处理的媒体数，用于完成通知的正文。
  int _indexProcessedThisRun = 0;

  bool get enabled => _enabled;

  AiModelStatus get status => _status;

  bool get isSupported => platformSupported;

  bool get isReady => _status == AiModelStatus.ready;

  bool get isBusy =>
      _status == AiModelStatus.initializing ||
      _status == AiModelStatus.downloading ||
      _status == AiModelStatus.installing;

  int get downloadProgress => _downloadProgress;

  String? get error => _error;

  /// 当前激活的模型条目；没有模型时为 null。
  AiModelEntry? get activeModel {
    final filename = _activeFilename;
    if (filename == null) return null;
    return _entryForFilename(filename);
  }

  /// 目录里的全部 Android 可用变体（含已安装与未安装）。
  List<AiModelEntry> get catalogEntries => <AiModelEntry>[
    for (final family in _catalogFamilies)
      for (final variant in family.variants)
        if (_offeredOnAndroid(variant)) _entryForVariant(variant, family),
  ];

  /// 本地导入的模型条目。
  List<AiModelEntry> get customEntries {
    final list = <AiModelEntry>[
      for (final entry in _customEntries.values) _localizedCustomEntry(entry),
    ];
    list.sort((a, b) => a.displayName.compareTo(b.displayName));
    return list;
  }

  /// 本地条目的名称按当前语言重建：服务在语言作用域之外创建，
  /// 缓存里的 displayName 可能是启动时的语言。
  AiModelEntry _localizedCustomEntry(AiModelEntry entry) {
    final strings = AppStrings.current;
    return AiModelEntry(
      id: entry.id,
      filename: entry.filename,
      displayName: strings.aiLocalImportDisplayName(
        _customDisplaySuffix(entry.filename),
      ),
      familyLabel: strings.aiLocalImport,
      sizeBytes: entry.sizeBytes,
      supportsImage: entry.supportsImage,
      supportsAudio: entry.supportsAudio,
      customPath: entry.customPath,
      installed: _installedFiles.contains(entry.filename),
    );
  }

  /// 已安装的模型（目录 + 本地），供「使用 / 删除」列表。
  List<AiModelEntry> get installedEntries => <AiModelEntry>[
    for (final entry in catalogEntries)
      if (entry.installed) entry,
    for (final entry in customEntries)
      if (entry.installed) entry,
  ];

  AiModelEntry? _entryForFilename(String filename) {
    final custom = _customEntries[filename];
    if (custom != null) {
      return _localizedCustomEntry(custom);
    }
    for (final entry in catalogEntries) {
      if (entry.filename == filename) return entry;
    }
    return null;
  }

  /// 只提供通用版模型；按 SoC 编译的 NPU 变体与当前版本不兼容，
  /// 目录里一律不展示。
  static bool _offeredOnAndroid(LiteRtEmbedderVariant variant) =>
      variant.npuTarget == null;

  AiModelEntry _entryForVariant(
    LiteRtEmbedderVariant variant,
    LiteRtEmbedderModel family,
  ) {
    final familyLabel = switch (family.id) {
      'embeddinggemma-2-740m' => 'EmbeddingGemma 2 · 740M',
      _ => family.displayName,
    };
    final variantLabel = AppStrings.current.aiVariantGenericCpu;
    return AiModelEntry(
      id: variant.id,
      filename: variant.model.installFilename,
      displayName: '$familyLabel · $variantLabel',
      familyLabel: familyLabel,
      sizeBytes: variant.model.sizeBytes,
      supportsImage: variant.modalities.contains(EmbeddingModality.image),
      supportsAudio: variant.modalities.contains(EmbeddingModality.audio),
      variant: variant,
      installed: _installedFiles.contains(variant.model.installFilename),
    );
  }

  bool get indexing => _indexing;

  bool get indexPaused => _pauseRequested && !_indexing;

  int get indexDone => _indexDone;

  int get indexTotal => _indexTotal;

  String get indexStage => _indexStage;

  int get indexedRecords => _index?.length ?? 0;

  double get indexFraction =>
      _indexTotal <= 0 ? 0 : (_indexDone / _indexTotal).clamp(0.0, 1.0);

  /// 仓库里的媒体数量变化（导入 / 删除）后，防抖补一次增量索引。
  ///
  /// 只比较数量：索引最关心新增与删除；改名、收藏、列数变化不会触发。
  void _onRepositoryChanged() {
    if (!_enabled || _status != AiModelStatus.ready || _disposed) return;
    final count = repository.itemCount;
    if (_lastItemCount == count) return;
    _lastItemCount = count;
    _indexDebounce?.cancel();
    _indexDebounce = Timer(const Duration(seconds: 4), () {
      if (!_disposed && _enabled && _status == AiModelStatus.ready) {
        unawaited(startIndexing());
      }
    });
  }

  void _attachRepositoryListener() {
    _lastItemCount = repository.itemCount;
    if (_repoListenerAttached) return;
    _repoListenerAttached = true;
    repository.addListener(_onRepositoryChanged);
  }

  /// 初始化插件、读取偏好、恢复已安装模型和索引。
  Future<void> initialize() async {
    if (_initialized || _initializing || _disposed) return;
    _initializing = true;
    try {
      _prefs = await SharedPreferences.getInstance();
      _enabled = _prefs?.getBool(_kEnabled) ?? false;
      await _loadCustomEntries();
      _loadModelSources();
    } catch (error) {
      // 测试 / 某些嵌入式环境没有 SharedPreferences 插件：仍允许本页
      // 临时使用，只是开关不跨重启保存。
      debugPrint('EmbeddingGemma prefs unavailable: $error');
    }

    if (!platformSupported) {
      _status = AiModelStatus.unsupported;
      _initialized = true;
      _initializing = false;
      _notify();
      return;
    }

    _status = AiModelStatus.initializing;
    _notify();
    try {
      await FlutterEdgeAi.initialize(
        embeddingBackends: const [LiteRtEmbeddingBackend()],
      );
      await _refreshInstalled();
      await _restoreActiveEntry();
      // 恢复失败时 _activateEntry 已经把状态置为 error；不要在这里
      // 覆写成「未下载 / 未选择」，否则用户只看到未选择、看不到原因。
      if (_activeFilename == null && _status != AiModelStatus.error) {
        _status = AiModelStatus.notInstalled;
      }
    } catch (error, stack) {
      debugPrint('EmbeddingGemma initialize failed: $error\n$stack');
      _status = AiModelStatus.error;
      _error = AppStrings.current.aiInitFailed(error);
    } finally {
      _initialized = true;
      _initializing = false;
      _notify();
    }

    if (_enabled && _status == AiModelStatus.ready) {
      unawaited(startIndexing());
    }
  }

  /// 恢复上次使用的模型。
  Future<void> _restoreActiveEntry() async {
    final filename = _prefs?.getString(_kActiveFilename);
    if (filename == null || !_installedFiles.contains(filename)) return;
    final entry = _entryForFilename(filename);
    if (entry == null) return;
    await _activateEntry(entry, showInstalling: false, autoIndex: false);
  }

  Future<void> _loadCustomEntries() async {
    final raw = _prefs?.getString(_kCustomModels);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final item in decoded) {
        if (item is! Map) continue;
        final entry = _customEntryFromJson(item.cast<String, Object?>());
        if (entry != null) _customEntries[entry.filename] = entry;
      }
    } catch (error) {
      debugPrint('EmbeddingGemma custom models parse failed: $error');
    }
  }

  Future<void> _saveCustomEntries() async {
    final list = <Map<String, Object?>>[
      for (final entry in _customEntries.values)
        <String, Object?>{
          'id': entry.id,
          'filename': entry.filename,
          'displayName': entry.displayName,
          'sizeBytes': entry.sizeBytes,
          'supportsImage': entry.supportsImage,
          'supportsAudio': entry.supportsAudio,
          'customPath': entry.customPath,
        },
    ];
    await _prefs?.setString(_kCustomModels, jsonEncode(list));
  }

  /// 读取上次记录的各目录模型安装来源；解析失败按没有记录处理。
  void _loadModelSources() {
    final raw = _prefs?.getString(_kModelSources);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      decoded.forEach((key, value) {
        if (key is String && value is String && value.isNotEmpty) {
          _modelSources[key] = value;
        }
      });
    } catch (error) {
      debugPrint('EmbeddingGemma model sources parse failed: $error');
    }
  }

  Future<void> _rememberModelSource(String filename, String url) async {
    if (_modelSources[filename] == url) return;
    _modelSources[filename] = url;
    await _prefs?.setString(_kModelSources, jsonEncode(_modelSources));
  }

  /// 激活已安装目录模型时使用的来源，并顺手补齐本机来源表。
  Future<String> _activationSourceFor(
    AiModelEntry entry,
    LiteRtEmbedderVariant variant,
  ) async {
    final source = resolveEmbeddingActivationSource(
      officialUrl: variant.model.url,
      storedSource: _modelSources[entry.filename],
    );
    if (_modelSources[entry.filename] != source) {
      await _rememberModelSource(entry.filename, source);
    }
    return source;
  }

  /// 用原安装来源重新激活目录模型。
  ///
  /// 来源一致时插件的 install() 只做激活、不会联网；只有文件缺失或
  /// 大小不符时才会真正重新下载。官方来源继续走 fromCatalog，保持目录
  /// 变体的校验与规格一致。
  Future<void> _installCatalogEntry(
    AiModelEntry entry,
    LiteRtEmbedderVariant variant,
  ) async {
    final source = await _activationSourceFor(entry, variant);
    final builder = FlutterEdgeAi.installEmbedder();
    if (source == variant.model.url) {
      await builder.fromCatalog(variant).install();
      return;
    }
    await builder
        .modelFromNetwork(
          source,
          filename: entry.filename,
          expectedSize: variant.model.sizeBytes,
        )
        .install();
  }

  AiModelEntry? _customEntryFromJson(Map<String, Object?> json) {
    final id = json['id'];
    final filename = json['filename'];
    final displayName = json['displayName'];
    if (id is! String || filename is! String || displayName is! String) {
      return null;
    }
    final strings = AppStrings.current;
    return AiModelEntry(
      id: id,
      filename: filename,
      // 名称由文件名的时间戳推出，按当前语言重建，旧记录也能跟着切换。
      displayName: strings.aiLocalImportDisplayName(
        _customDisplaySuffix(filename),
      ),
      familyLabel: strings.aiLocalImport,
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      supportsImage: json['supportsImage'] == true,
      supportsAudio: json['supportsAudio'] == true,
      customPath: json['customPath'] as String?,
      installed: _installedFiles.contains(filename),
    );
  }

  AiModelEntry _customEntry({
    required String id,
    required String filename,
    required String path,
    required int size,
    required LiteRtLmBundleInfo info,
    required bool installed,
  }) {
    final strings = AppStrings.current;
    return AiModelEntry(
      id: id,
      filename: filename,
      displayName: strings.aiLocalImportDisplayName(
        _customDisplaySuffix(filename),
      ),
      familyLabel: strings.aiLocalImport,
      sizeBytes: size,
      supportsImage: info.visionEncoder != null,
      supportsAudio: _hasAudioEncoder(info),
      customPath: path,
      installed: installed,
    );
  }

  static String _customDisplaySuffix(String filename) {
    final base = filename.replaceFirst(RegExp(r'\.litertlm$'), '');
    final match = RegExp(r'custom-(\d+)').firstMatch(base);
    if (match != null) {
      final time = DateTime.fromMillisecondsSinceEpoch(
        int.tryParse(match.group(1)!) ?? 0,
      );
      String two(int value) => value.toString().padLeft(2, '0');
      return '${two(time.month)}-${two(time.day)} '
          '${two(time.hour)}:${two(time.minute)}';
    }
    return base;
  }

  static bool _hasAudioEncoder(LiteRtLmBundleInfo info) {
    if (info.audioEncoder != null) return true;
    return info.sections.any(
      (section) =>
          section.modelType?.startsWith('tf_lite_audio_encoder') ?? false,
    );
  }

  Future<LiteRtLmBundleInfo?> _readBundle(String path) async {
    try {
      return await readLiteRtLmBundleInfo(path);
    } catch (error) {
      debugPrint('EmbeddingGemma bundle read failed: $error');
      return null;
    }
  }

  /// 读取插件里已安装的文件名；在每次安装 / 删除后调用。
  Future<void> _refreshInstalled() async {
    try {
      final names = await FlutterEdgeAi.listInstalledModels();
      _installedFiles
        ..clear()
        ..addAll(names);
    } catch (error) {
      debugPrint('EmbeddingGemma list models failed: $error');
    }
  }

  Future<void> _persistActive(AiModelEntry entry) async {
    await _prefs?.setString(_kActiveFilename, entry.filename);
  }

  /// 索引目录 key：一份模型文件共用一个索引。
  ///
  /// 文件名里带目录的修订号（或本地导入的时间戳），所以目录升级换了权重
  /// 也不会误用旧向量；FNV 哈希只是为了把长文件名压短且保持稳定。
  String _indexKeyFor(AiModelEntry entry) =>
      _indexKey(entry.id, entry.filename);

  static String _indexKey(String id, String filename) {
    final base = id.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    final trimmed = base.length > 60 ? base.substring(0, 60) : base;
    return '$trimmed-${_stableHash(filename)}';
  }

  static String _stableHash(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  /// 开关：关闭时停止后台索引，但保留已建好的索引。
  Future<void> setEnabled(bool value) async {
    if (value && _status != AiModelStatus.ready) return;
    if (_enabled == value) return;
    _enabled = value;
    if (!value) _pauseRequested = true;
    await _prefs?.setBool(_kEnabled, value);
    _notify();
    if (value) unawaited(startIndexing());
  }

  /// 下载（若尚未安装）并切换为当前模型。
  ///
  /// 已经装过的目录变体只做激活，不会重新下载；本地导入的条目从应用内
  /// 副本重新注册。索引按模型分开保存，切回来不用重建。
  Future<void> useModel(AiModelEntry entry) async {
    if (!platformSupported || isBusy) return;
    if (_indexing) {
      _error = AppStrings.current.aiIndexingSwitchModel;
      _notify();
      return;
    }
    if (!_initialized) await initialize();
    if (!platformSupported || isBusy) return;
    if (entry.installed || entry.isCustom) {
      await _activateEntry(entry);
      return;
    }
    final variant = entry.variant;
    if (variant == null) {
      _error = AppStrings.current.aiLocalModelNotInstalled;
      _status = AiModelStatus.error;
      _notify();
      return;
    }
    await _downloadAndActivate(entry, variant);
  }

  Future<void> _downloadAndActivate(
    AiModelEntry entry,
    LiteRtEmbedderVariant variant,
  ) async {
    final previous = activeModel;
    _status = AiModelStatus.downloading;
    _downloadProgress = 0;
    _error = null;
    final cancel = CancelToken();
    _downloadCancel = cancel;
    _notify();

    final strings = AppStrings.current;
    var installed = false;
    // 实际成功的下载来源：恢复 / 切换时必须原样复用，见 [_kModelSources]。
    String? installedSource;
    try {
      // 国内网络优先镜像；两者都固定到同一 Hugging Face 提交，
      // expectedSize 仍会校验文件大小。
      installedSource = await _installFromMirror(variant, cancel);
      installed = true;
    } on DownloadCancelledException {
      _error = strings.aiDownloadCancelled;
    } catch (mirrorError) {
      try {
        installedSource = await _installFromNetwork(variant, cancel);
        installed = true;
      } on DownloadCancelledException {
        _error = strings.aiDownloadCancelled;
      } catch (officialError) {
        _error = strings.aiDownloadFailed(officialError);
        debugPrint(
          'EmbeddingGemma mirror failed, official HF used: $mirrorError',
        );
      }
    } finally {
      _downloadCancel = null;
    }

    if (!installed) {
      await _recoverAfterFailedInstall(previous);
      return;
    }

    await _refreshInstalled();
    if (installedSource != null) {
      await _rememberModelSource(entry.filename, installedSource);
    }
    _activeFilename = entry.filename;
    await _persistActive(entry);
    _status = AiModelStatus.ready;
    _downloadProgress = 100;
    _error = null;
    await _switchIndexTo(entry);
    _attachRepositoryListener();
    _notify();
    if (_enabled) unawaited(startIndexing());
  }

  /// 下载 / 激活失败时尽量回到原模型，别把已经能用的 AI 功能一起停掉。
  Future<void> _recoverAfterFailedInstall(AiModelEntry? previous) async {
    if (previous != null) {
      final restored = await _activateEntry(
        previous,
        showInstalling: false,
        autoIndex: false,
        persist: false,
        notifyFailure: false,
      );
      if (restored) {
        _status = AiModelStatus.ready;
        _notify();
        return;
      }
    }
    _status = installedEntries.isEmpty
        ? AiModelStatus.notInstalled
        : AiModelStatus.error;
    _notify();
  }

  /// 激活一个已安装的模型，或在失败时把错误交回界面。
  Future<bool> _activateEntry(
    AiModelEntry entry, {
    bool showInstalling = true,
    bool autoIndex = true,
    bool persist = true,
    bool notifyFailure = true,
  }) async {
    final previous = activeModel;
    if (showInstalling) {
      _status = AiModelStatus.installing;
      _error = null;
      _notify();
    }
    try {
      await _closeActiveEmbedder();
      if (entry.variant case final variant?) {
        // 安装过的目录模型按原来源激活：镜像来源不能换成官方地址，
        // 否则插件会认为来源不同而重新下载整个模型。
        await _installCatalogEntry(entry, variant);
      } else {
        final path = await _customSourceFor(entry);
        await FlutterEdgeAi.installEmbedder()
            .modelFromFile(path, filename: entry.filename)
            .install();
      }
      _activeFilename = entry.filename;
      if (persist) await _persistActive(entry);
      await _refreshInstalled();
      _status = AiModelStatus.ready;
      _downloadProgress = 100;
      _error = null;
      await _switchIndexTo(entry);
      _attachRepositoryListener();
      _notify();
      if (autoIndex && _enabled) unawaited(startIndexing());
      return true;
    } catch (error) {
      debugPrint('EmbeddingGemma activate failed: $error');
      // 切换失败时尽量回到原模型（文件损坏、内存不足等错误很常见），
      // 不要因为一次切换把原本能用的 AI 功能也停掉。
      if (previous != null && previous.filename != entry.filename) {
        final restored = await _activateEntry(
          previous,
          showInstalling: false,
          autoIndex: false,
          persist: false,
          notifyFailure: false,
        );
        if (restored) {
          _status = AiModelStatus.ready;
          _error = AppStrings.current.aiSwitchModelFailedReverted(error);
          _notify();
          return false;
        }
      }
      if (notifyFailure) {
        _status = installedEntries.isEmpty
            ? AiModelStatus.notInstalled
            : AiModelStatus.error;
        // 启动恢复（showInstalling=false）失败不是用户点了切换，
        // 提示要写成「加载失败」，避免误导。
        final strings = AppStrings.current;
        _error = showInstalling
            ? strings.aiSwitchModelFailed(error)
            : strings.aiModelLoadFailed(error);
        _notify();
      }
      return false;
    }
  }

  /// 本地条目激活时的源文件：优先应用内副本，旧记录退回插件存的文件。
  Future<String> _customSourceFor(AiModelEntry entry) async {
    final path = entry.customPath;
    if (path != null && await File(path).exists()) return path;
    if (entry.installed) {
      final installed = await FlutterEdgeAi.getModelPath(entry.filename);
      if (await File(installed).exists()) return installed;
    }
    throw StateError(AppStrings.current.aiLocalModelMissing);
  }

  /// 切到该条目对应的索引目录；同一模型不会重复加载。
  Future<void> _switchIndexTo(AiModelEntry entry) async {
    final key = _indexKeyFor(entry);
    if (_activeIndexKey == key && _index != null) return;
    _index = null;
    _activeIndexKey = key;
    _indexDone = 0;
    _indexTotal = 0;
    _indexStage = '';
    await _prepareIndex();
  }

  /// 取消正在进行的下载。
  void cancelDownload() {
    _downloadCancel?.cancel('用户取消');
  }

  /// 打开系统文件选择器，导入本地 `.litertlm`。
  ///
  /// 只要求带视觉编码器（应用靠它索引照片 / 视频帧）；音频编码器可有可无，
  /// 没有时视频音轨会被跳过。文本专用模型会在这里被拒绝。
  Future<void> importModelFile() async {
    if (!platformSupported || isBusy) return;
    if (_indexing) {
      _error = AppStrings.current.aiIndexingImportModel;
      _notify();
      return;
    }
    if (!_initialized) await initialize();
    if (!platformSupported || isBusy) return;

    final dir = await _aiDirectory();
    final modelsDir = Directory('${dir.path}/models');
    await modelsDir.create(recursive: true);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final filename = 'custom-$stamp.litertlm';
    final dest = '${modelsDir.path}/$filename';
    final picked = await native.pickModelFile(destPath: dest);
    if (picked == null || picked.isEmpty) return;
    final file = File(picked);
    if (!await file.exists() ||
        !picked.toLowerCase().endsWith('.litertlm') ||
        await file.length() < 100 * 1024 * 1024) {
      if (await file.exists()) await file.delete();
      _error = AppStrings.current.aiPickValidModelFile;
      _status = activeModel == null
          ? AiModelStatus.notInstalled
          : AiModelStatus.ready;
      _notify();
      return;
    }

    final info = await _readBundle(picked);
    if (info == null || !info.isComplete || info.visionEncoder == null) {
      if (await file.exists()) await file.delete();
      _error = AppStrings.current.aiModelNotUsable;
      _status = activeModel == null
          ? AiModelStatus.notInstalled
          : AiModelStatus.ready;
      _notify();
      return;
    }

    // 当前版本只带通用 CPU 推理；按 SoC 编译的 NPU 专用模型加载不了，
    // 直接在导入时拒绝，避免装进去才发现。
    if (info.npuTarget != null) {
      if (await file.exists()) await file.delete();
      _error = AppStrings.current.aiNpuModelUnsupported;
      _status = activeModel == null
          ? AiModelStatus.notInstalled
          : AiModelStatus.ready;
      _notify();
      return;
    }

    final entry = _customEntry(
      id: 'custom-$stamp',
      filename: filename,
      path: picked,
      size: await file.length(),
      info: info,
      installed: false,
    );
    _customEntries[filename] = entry;
    await _saveCustomEntries();
    await _activateEntry(entry);
  }

  /// 删除一个模型：文件、插件记录与它自己的索引。
  ///
  /// 删除当前模型会关闭 AI 功能；其它已安装模型不受影响，可在列表里再选。
  Future<void> deleteModelEntry(AiModelEntry entry) async {
    if (!platformSupported) return;
    final isActive = entry.filename == _activeFilename;
    // 索引进行中先让 UI 禁用删除；这里再兜一层，避免删除与索引写盘交叉。
    if (isActive && _indexing) return;
    _downloadCancel?.cancel('删除模型');

    if (isActive) {
      _enabled = false;
      _pauseRequested = true;
      await _prefs?.setBool(_kEnabled, false);
      await _closeActiveEmbedder();
      _embedder = null;
      _activeFilename = null;
      _activeIndexKey = null;
      await _prefs?.remove(_kActiveFilename);
      _index = null;
      _indexDone = 0;
      _indexTotal = 0;
      _indexStage = '';
    }

    try {
      await FlutterEdgeAi.uninstallModel(entry.filename);
    } catch (error) {
      debugPrint('EmbeddingGemma uninstall model failed: $error');
    }
    if (entry.isCustom) {
      final path = entry.customPath;
      if (path != null) {
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
      _customEntries.remove(entry.filename);
      await _saveCustomEntries();
    }
    // 模型删掉后来源记录也失效；留着会让下次安装误判成同一份文件。
    if (_modelSources.remove(entry.filename) != null) {
      await _prefs?.setString(_kModelSources, jsonEncode(_modelSources));
    }
    await _deleteIndexFor(entry);
    await _refreshInstalled();

    if (isActive) {
      _status = AiModelStatus.notInstalled;
      _error = null;
      // 模型权重缓存由 LiteRT 写在应用 cache 下；删到没有模型时一并清掉，
      // 避免“删了还占空间”。还有其它模型时保留，切换回来不用重下。
      if (installedEntries.isEmpty) await _clearModelCaches();
      _notify();
      return;
    }
    // 删的是非当前模型：重新解析当前条目，保持状态不变。
    _notify();
  }

  Future<void> _deleteIndexFor(AiModelEntry entry) async {
    try {
      final root = await _aiDirectory();
      final dir = Directory('${root.path}/indexes/${_indexKeyFor(entry)}');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (error) {
      debugPrint('EmbeddingGemma delete index failed: $error');
    }
  }

  Future<void> _clearModelCaches() async {
    try {
      final cache = await getApplicationCacheDirectory();
      final aiCache = Directory('${cache.path}/flutter_edge_ai');
      if (await aiCache.exists()) await aiCache.delete(recursive: true);
      final temp = await getTemporaryDirectory();
      final audioCache = Directory('${temp.path}/embeddinggemma_audio');
      if (await audioCache.exists()) {
        await audioCache.delete(recursive: true);
      }
    } catch (error) {
      debugPrint('EmbeddingGemma cache cleanup failed: $error');
    }
  }

  /// 开始 / 继续索引；[rebuild] 为 true 时先清空旧索引。
  ///
  /// 自动索引和设置页「立即建立索引」都走这里；暂停后再调用即续跑。
  Future<void> startIndexing({bool rebuild = false}) async {
    if (!platformSupported || _status != AiModelStatus.ready || _disposed) {
      return;
    }
    if (_indexing) {
      // 索引中又来了新内容：等这一轮结束再补一轮，避免漏掉。
      _restartRequested = true;
      return;
    }
    _indexing = true;
    _pauseRequested = false;
    _indexDone = 0;
    _indexTotal = 0;
    _indexProcessedThisRun = 0;
    var completed = false;
    final strings = AppStrings.current;
    _indexStage = strings.aiIndexStagePreparing;
    _notify();

    EmbeddingIndex? index;
    try {
      index = await _prepareIndex();
      if (rebuild) await index.clear();
      final items = <MediaItem>[
        for (final item in repository.items)
          if (_indexable(item)) item,
      ];
      index.retainItems(<String>{for (final item in items) item.id});
      _indexTotal = items.length;
      _notify();

      // 全库都新鲜时不启前台服务：否则每次打开应用（自动索引）都会
      // 闪一下通知。有待索引内容时在加载模型前启动，这样退到后台加载
      // 模型也受保护。
      final pending = rebuild
          ? items.isNotEmpty
          : await _hasPendingIndexWork(items, index);
      if (pending && !_pauseRequested && !_disposed) {
        await _startIndexForeground();
      }

      _indexStage = strings.aiIndexStageLoadingModel;
      _notify();
      await _ensureEmbedder();

      var processed = 0;
      for (final item in items) {
        if (_pauseRequested || _disposed) break;
        final file = _sourceFile(item);
        if (file == null) {
          _indexDone++;
          _maybeUpdateIndexForeground();
          continue;
        }
        int modified;
        try {
          modified = (await file.lastModified()).millisecondsSinceEpoch;
        } catch (_) {
          _indexDone++;
          _maybeUpdateIndexForeground();
          continue;
        }
        if (!rebuild && index.isFresh(item.id, modified)) {
          _indexDone++;
          _maybeNotifyProgress();
          _maybeUpdateIndexForeground();
          continue;
        }

        _indexStage = strings.aiIndexStageIndexingFile(item.fileName);
        _notify();
        try {
          final records = await _recordsForItem(item, file, modified);
          if (records.isEmpty) {
            index.removeItem(item.id);
          } else {
            index.replaceItem(item.id, records);
          }
        } catch (error) {
          debugPrint('index ${item.id} failed: $error');
          // 保留旧记录：单条失败不把已有向量删掉。
        }
        _indexDone++;
        processed++;
        _indexProcessedThisRun = processed;
        if (processed % 50 == 0) await index.save();
        if (processed % 8 == 0) {
          await Future<void>.delayed(Duration.zero);
        }
        _maybeNotifyProgress();
        _maybeUpdateIndexForeground();
      }

      await index.save();
      if (_pauseRequested || _disposed) {
        _indexStage = strings.aiIndexStagePaused;
      } else {
        // 极端情况下预扫描后文件又被改回新鲜状态，这一轮可能一条都没嵌；
        // 没干活就别发「已完成」通知。
        completed = _indexProcessedThisRun > 0;
        _indexStage = strings.aiIndexStageCompleted;
      }
    } catch (error, stack) {
      debugPrint('EmbeddingGemma index failed: $error\n$stack');
      _indexStage = strings.aiIndexStageFailed;
      _error = strings.aiIndexFailed(error);
    } finally {
      _indexing = false;
      // 暂停 / 失败 / 被销毁都只停服务；正常跑完才留完成通知。补跑下一轮
      // 时也不提醒，避免「刚说完成又继续跑」。
      unawaited(
        _stopIndexForeground(
          completed: completed && !_restartRequested && !_disposed,
        ),
      );
      _notify();
      if (_restartRequested) {
        _restartRequested = false;
        if (!_disposed && _enabled && !_pauseRequested) {
          unawaited(startIndexing());
        }
      }
    }
  }

  /// 请求暂停；当前这一条索引完成后停下。
  void pauseIndexing() {
    if (!_indexing) return;
    _pauseRequested = true;
    _indexStage = AppStrings.current.aiIndexStagePausing;
    _notify();
  }

  /// 快速判断这一轮是否有真正要嵌入的内容。
  ///
  /// 只扫描到第一个待索引项就返回；全库新鲜时会把所有文件时间戳看一遍，
  /// 但主循环本来也要做同样的 stat，不会多出完整一轮 I/O。
  Future<bool> _hasPendingIndexWork(
    List<MediaItem> items,
    EmbeddingIndex index,
  ) async {
    for (final item in items) {
      final file = _sourceFile(item);
      if (file == null) continue;
      int modified;
      try {
        modified = (await file.lastModified()).millisecondsSinceEpoch;
      } catch (_) {
        continue;
      }
      if (!index.isFresh(item.id, modified)) return true;
    }
    return false;
  }

  /// 启动 Android 前台服务：退到后台 / 锁屏后索引继续跑。
  Future<void> _startIndexForeground() async {
    if (_indexForegroundActive) return;
    _indexForegroundActive = true;
    _lastIndexNotificationAt = null;
    final strings = AppStrings.current;
    await indexForeground.start(
      channelName: strings.aiIndexNotificationChannel,
      doneChannelName: strings.aiIndexNotificationDoneChannel,
      title: strings.aiIndexNotificationTitle,
      text: strings.aiIndexNotificationProgress(_indexDone, _indexTotal),
      current: _indexDone,
      total: _indexTotal,
    );
  }

  /// 刷新进度通知；最多每秒推一次，避免高频跨平台调用。
  void _maybeUpdateIndexForeground() {
    if (!_indexForegroundActive) return;
    final now = DateTime.now();
    final last = _lastIndexNotificationAt;
    if (last != null && now.difference(last) < const Duration(seconds: 1)) {
      return;
    }
    _lastIndexNotificationAt = now;
    final strings = AppStrings.current;
    unawaited(
      indexForeground.update(
        title: strings.aiIndexNotificationTitle,
        text: strings.aiIndexNotificationProgress(_indexDone, _indexTotal),
        current: _indexDone,
        total: _indexTotal,
      ),
    );
  }

  Future<void> _stopIndexForeground({bool completed = false}) async {
    if (!_indexForegroundActive) return;
    _indexForegroundActive = false;
    _lastIndexNotificationAt = null;
    final strings = AppStrings.current;
    await indexForeground.stop(
      doneChannelName: strings.aiIndexNotificationDoneChannel,
      completedTitle: completed ? strings.aiIndexNotificationDoneTitle : null,
      completedText: completed
          ? strings.aiIndexNotificationDoneBody(_indexProcessedThisRun)
          : null,
    );
  }

  /// 文本 → 命中（媒体 id + 分数）。图片 / 视频帧 / 音轨都参与检索。
  ///
  /// 分数是该媒体所有向量（多帧 / 音轨）里的最高余弦相似度，结果已按
  /// 分数从高到低排好。需要显示相似度的入口用这个；只要媒体列表时
  /// 用 [searchByText]。
  Future<List<AiSearchHit>> searchByTextHits(
    String query, {
    Set<AiVectorKind>? kinds,
    Set<String>? scopeItemIds,
    int limit = 60,
  }) async {
    final text = query.trim();
    if (text.isEmpty || _status != AiModelStatus.ready) {
      return const <AiSearchHit>[];
    }
    final index = await _prepareIndex();
    if (index.length == 0) return const <AiSearchHit>[];
    final vector = await _embed(
      EmbeddingInput.text(text),
      taskType: TaskType.retrievalQuery,
    );
    return index.search(
      vector,
      kinds: kinds,
      itemIds: scopeItemIds,
      limit: limit,
    );
  }

  /// 文本 → 媒体；不需要分数的调用方沿用这个入口。
  Future<List<MediaItem>> searchByText(
    String query, {
    Set<AiVectorKind>? kinds,
    Set<String>? scopeItemIds,
    int limit = 60,
  }) async => _resolve(
    await searchByTextHits(
      query,
      kinds: kinds,
      scopeItemIds: scopeItemIds,
      limit: limit,
    ),
  );

  /// 以某条媒体为查询找相似，返回带分数的命中；没有现成向量时现场补算。
  ///
  /// 分数是 L2 归一化向量的点积（即余弦相似度，理论区间 -1~1），
  /// 由调用方决定如何展示（「找相似」结果在缩略图左下角显示 0.00~1.00）。
  Future<List<AiSearchHit>> findSimilarHits(
    MediaItem item, {
    int limit = 60,
  }) async {
    if (_status != AiModelStatus.ready) return <AiSearchHit>[];
    final index = await _prepareIndex();
    var vector = index.vectorForItem(item.id);
    if (vector == null) {
      final file = _sourceFile(item);
      if (file == null) return <AiSearchHit>[];
      final modified = (await file.lastModified()).millisecondsSinceEpoch;
      final records = await _recordsForItem(item, file, modified);
      if (records.isNotEmpty) {
        index.replaceItem(item.id, records);
        await index.save();
        vector = records.first.vector;
        _notify();
      }
    }
    if (vector == null) return <AiSearchHit>[];
    return index.search(vector, excludeItemId: item.id, limit: limit);
  }

  /// 以某条媒体为查询找相似；只要媒体、不要分数时用这个。
  Future<List<MediaItem>> findSimilar(MediaItem item, {int limit = 60}) async =>
      _resolve(await findSimilarHits(item, limit: limit));

  /// 以一组媒体（典型是相册里的全部项目）为查询找相似候选。
  ///
  /// 混合检索，兼顾速度和召回：
  /// 1. 从查询项里取最多 [queryLimit] 条代表向量（多了等距抽样），
  ///    求平均并归一化成中心向量；
  /// 2. 用中心向量在 [scopeItemIds] 内预筛 [prefilterLimit] 条候选；
  /// 3. 对每条候选计算它与所有查询向量的**最大**余弦相似度并重排。
  ///
  /// 候选只保留图片向量（与智能整理的「相似照片」口径一致；项目束用
  /// 封面参与）。[excludeItemIds] 用于排除相册自身成员。返回按分数从高
  /// 到低排序，分数是「与相册内任意一项最相似」的余弦相似度。
  Future<List<AiSearchHit>> findSimilarToItemsHits(
    Iterable<String> queryItemIds, {
    Set<String>? scopeItemIds,
    Set<String> excludeItemIds = const <String>{},
    int queryLimit = 24,
    int prefilterLimit = 400,
    int limit = 200,
  }) async {
    if (_status != AiModelStatus.ready) return const <AiSearchHit>[];
    final index = await _prepareIndex();
    if (index.length == 0) return const <AiSearchHit>[];

    // 一次扫描取全库代表向量：查询项和候选都复用这份 map。
    final vectors = index.representativeVectors();
    // 查询向量：按 id 去重，只保留已有向量的项。
    final queryIds = <String>[];
    final seen = <String>{};
    for (final id in queryItemIds) {
      if (!seen.add(id)) continue;
      if (vectors.containsKey(id)) queryIds.add(id);
    }
    if (queryIds.isEmpty) return const <AiSearchHit>[];
    final maxQueries = queryLimit < 1 ? 1 : queryLimit;
    final queryVectors = <Float32List>[];
    if (queryIds.length <= maxQueries) {
      for (final id in queryIds) {
        final vector = vectors[id];
        if (vector != null) queryVectors.add(vector);
      }
    } else {
      // 等距抽样：首尾都能取到，不会只偏向相册前几张。
      final last = queryIds.length - 1;
      for (var i = 0; i < maxQueries; i++) {
        final at = maxQueries == 1 ? 0 : (i * last / (maxQueries - 1)).round();
        final vector = vectors[queryIds[at]];
        if (vector != null) queryVectors.add(vector);
      }
    }
    if (queryVectors.isEmpty) return const <AiSearchHit>[];

    // 中心向量：先把查询向量求和，再归一化。
    final centroid = Float32List(EmbeddingIndex.dimension);
    for (final vector in queryVectors) {
      final length = math.min(vector.length, centroid.length);
      for (var i = 0; i < length; i++) {
        centroid[i] += vector[i];
      }
    }
    _normalizeInPlace(centroid);

    // 预筛：中心向量可能把内容多样的相册「平均糊掉」，所以候选池放宽，
    // 再由逐项最大相似度重排把真正接近某一张的结果拉回来。
    final prefiltered = index.search(
      centroid,
      kinds: const <AiVectorKind>{AiVectorKind.image},
      itemIds: scopeItemIds,
      excludeItemIds: excludeItemIds,
      limit: prefilterLimit,
    );
    if (prefiltered.isEmpty) return const <AiSearchHit>[];

    final reranked = <AiSearchHit>[];
    for (final hit in prefiltered) {
      final candidate = vectors[hit.itemId];
      if (candidate == null) continue;
      var best = -1.0;
      for (final query in queryVectors) {
        final score = _dot(candidate, query);
        if (score > best) best = score;
      }
      // 明显不相似的候选不必送进聚类，负分直接丢掉。
      if (best > 0) reranked.add(AiSearchHit(hit.itemId, best));
    }
    reranked.sort((a, b) => b.score.compareTo(a.score));
    return reranked.length > limit ? reranked.sublist(0, limit) : reranked;
  }

  /// 按向量相似度做一次贪心聚类，返回至少有 [minSize] 项的分组。
  ///
  /// [kind] 决定这次整理哪类向量：
  /// - [AiVectorKind.image]：图片与项目束封面（相册找相似也走这个默认值）；
  /// - [AiVectorKind.audio]：视频音轨；
  /// - [AiVectorKind.videoFrame]：视频关键帧。
  ///
  /// 智能整理的三个平分筛选各走一种口径，互斥展示。
  ///
  /// [itemIds] 限定参与聚类的媒体范围；智能整理默认只整理「未分类」，
  /// 传入那一组的 id 即可。为 null 时使用全库，保持旧行为。
  ///
  /// 视频一项可能有多帧，聚类在向量层面进行；同一组内按媒体 id 去重
  /// （取与组中心的最大相似度），不同组之间允许同一项重复出现。
  Future<List<AiPhotoCluster>> buildClusters({
    double threshold = 0.86,
    int minSize = 3,
    Set<String>? itemIds,
    AiVectorKind kind = AiVectorKind.image,
  }) async {
    if (_status != AiModelStatus.ready) return const <AiPhotoCluster>[];
    final index = await _prepareIndex();
    // 一条记录 = 一个向量；视频同一项可能贡献多帧，聚类在向量层面进行。
    final vectors = <(String, Float32List)>[];
    for (final record in index.records) {
      if (record.kind != kind) continue;
      // 范围外（例如已归入相册）的向量不参与聚类，也不会被拉进组里。
      if (itemIds != null && !itemIds.contains(record.itemId)) continue;
      vectors.add((record.itemId, record.vector));
    }
    if (vectors.isEmpty) return const <AiPhotoCluster>[];

    final centroids = <Float32List>[];
    final buckets = <List<(String, Float32List)>>[];
    for (final entry in vectors) {
      var bestIndex = -1;
      var bestScore = -1.0;
      for (var i = 0; i < centroids.length; i++) {
        final score = _dot(entry.$2, centroids[i]);
        if (score > bestScore) {
          bestScore = score;
          bestIndex = i;
        }
      }
      if (bestIndex >= 0 && bestScore >= threshold) {
        buckets[bestIndex].add(entry);
        // 用新成员更新质心，再归一化。
        final centroid = centroids[bestIndex];
        final count = buckets[bestIndex].length;
        for (var i = 0; i < centroid.length; i++) {
          centroid[i] = (centroid[i] * (count - 1) + entry.$2[i]) / count;
        }
        _normalizeInPlace(centroid);
      } else {
        final centroid = Float32List.fromList(entry.$2);
        centroids.add(centroid);
        buckets.add(<(String, Float32List)>[entry]);
      }
    }

    final clusters = <AiPhotoCluster>[];
    for (final bucket in buckets) {
      // 组内相似度的基准是「组中心」：把成员向量取平均再归一化，
      // 每项与该中心的点积就是 0~1 的展示分数。与检索结果不同，
      // 这里没有查询向量，用组中心才能反映「离这一组有多近」。
      final centroid = Float32List(EmbeddingIndex.dimension);
      for (final entry in bucket) {
        final vector = entry.$2;
        final length = math.min(vector.length, centroid.length);
        for (var i = 0; i < length; i++) {
          centroid[i] += vector[i];
        }
      }
      _normalizeInPlace(centroid);

      // 同一媒体在同一组里可能有多帧：取与组中心的最大相似度。
      final scores = <String, double>{};
      for (final entry in bucket) {
        final id = entry.$1;
        final score = _dot(entry.$2, centroid);
        final previous = scores[id];
        if (previous == null || score > previous) scores[id] = score;
      }
      if (scores.length < minSize) continue;

      // 组内按相似度从高到低排：最像的一对 / 几张排在最前。
      final orderedIds = scores.keys.toList(growable: false)
        ..sort((a, b) => scores[b]!.compareTo(scores[a]!));
      final items = <MediaItem>[];
      final liveScores = <String, double>{};
      for (final id in orderedIds) {
        final item = repository.itemById(id);
        if (item == null) continue;
        items.add(item);
        liveScores[id] = scores[id]!;
      }
      if (items.length < minSize) continue;
      clusters.add(AiPhotoCluster(items, scores: liveScores));
    }
    clusters.sort((a, b) => b.items.length.compareTo(a.items.length));
    return clusters;
  }

  /// 从官方目录安装；返回插件记录里实际使用的来源 URL。
  Future<String> _installFromNetwork(
    LiteRtEmbedderVariant variant,
    CancelToken cancel,
  ) async {
    await _closeActiveEmbedder();
    await _removeInstalledModelRecord(variant);
    await FlutterEdgeAi.installEmbedder()
        .fromCatalog(variant)
        .withCancelToken(cancel)
        .withProgress(_onDownloadProgress)
        .install();
    return variant.model.url;
  }

  /// 从国内镜像安装；返回镜像来源 URL，下次启动按它原样激活。
  Future<String> _installFromMirror(
    LiteRtEmbedderVariant variant,
    CancelToken cancel,
  ) async {
    final artifact = variant.model;
    final mirrorUrl = embeddingMirrorUrl(artifact.url);
    await _closeActiveEmbedder();
    await _removeInstalledModelRecord(variant);
    await FlutterEdgeAi.installEmbedder()
        .modelFromNetwork(
          mirrorUrl,
          filename: artifact.installFilename,
          expectedSize: artifact.sizeBytes,
        )
        .withCancelToken(cancel)
        .withProgress(_onDownloadProgress)
        .install();
    return mirrorUrl;
  }

  /// 清掉上次中断 / 换源留下的安装记录，避免新下载因同名文件被拒。
  Future<void> _removeInstalledModelRecord(
    LiteRtEmbedderVariant variant,
  ) async {
    try {
      await FlutterEdgeAi.uninstallModel(variant.model.installFilename);
    } catch (error) {
      debugPrint('EmbeddingGemma remove stale record failed: $error');
    }
  }

  void _onDownloadProgress(int progress) {
    _downloadProgress = progress;
    _notify();
  }

  /// 关闭当前加载的嵌入模型，但保留模型文件与安装记录。
  ///
  /// 不能用 `FlutterEdgeAi.uninstallEmbedder()`：它会删掉当前模型的所有
  /// 文件。多模型共存要求切换后还能切回来，所以这里只释放内存与原生句柄，
  /// 文件交给「删除模型」显式清理。
  Future<void> _closeActiveEmbedder() async {
    final embedder = _embedder;
    _embedder = null;
    if (embedder == null || embedder.isClosed) return;
    try {
      await embedder.close();
    } catch (error) {
      debugPrint('EmbeddingGemma close embedder failed: $error');
    }
  }

  Future<EmbeddingModel> _ensureEmbedder() async {
    final current = _embedder;
    if (current != null && !current.isClosed) return current;
    final entry = activeModel;
    final model = await FlutterEdgeAi.getActiveEmbedder(
      preferredBackend: PreferredBackend.cpu,
      supportImage: entry?.supportsImage ?? true,
      supportAudio: entry?.supportsAudio ?? true,
    );
    _embedder = model;
    return model;
  }

  Future<Float32List> _embed(
    EmbeddingInput input, {
    required TaskType taskType,
  }) async {
    final model = await _ensureEmbedder();
    final values = await model.embed(input, taskType: taskType);
    return _truncateAndNormalize(values);
  }

  Future<List<AiVectorRecord>> _recordsForItem(
    MediaItem item,
    File file,
    int modified,
  ) async {
    if (item.isVideo) return _videoRecords(item, file, modified);
    // 只带文本塔的模型不应出现在这里（导入时已拒绝），兜底返回空。
    if (activeModel?.supportsImage == false) return const <AiVectorRecord>[];
    final imageBytes = await _prepareImage(file);
    final vector = await _embed(
      EmbeddingInput.image(imageBytes),
      taskType: TaskType.none,
    );
    return <AiVectorRecord>[
      AiVectorRecord(
        id: item.id,
        itemId: item.id,
        kind: AiVectorKind.image,
        vector: vector,
        updatedAtMs: modified,
      ),
    ];
  }

  Future<List<AiVectorRecord>> _videoRecords(
    MediaItem item,
    File file,
    int modified,
  ) async {
    final records = <AiVectorRecord>[];
    var durationMs = item.durationMs;
    if (durationMs <= 0) {
      final meta = await native.metadata(file.path);
      durationMs = (meta['durationMs'] as num?)?.toInt() ?? 0;
    }
    final times = durationMs > 0
        ? <int>[
            (durationMs * 0.2).round(),
            (durationMs * 0.5).round(),
            (durationMs * 0.8).round(),
          ]
        : <int>[0];
    for (final timeMs in times) {
      if (_pauseRequested || _disposed) break;
      try {
        final path = await native.videoThumbnail(
          path: file.path,
          timeMs: timeMs,
          pixels: 512,
        );
        if (path == null || path.isEmpty) continue;
        final frameFile = File(path);
        if (!await frameFile.exists()) continue;
        final bytes = await _prepareImage(frameFile);
        final vector = await _embed(
          EmbeddingInput.image(bytes),
          taskType: TaskType.none,
        );
        records.add(
          AiVectorRecord(
            id: '${item.id}#f$timeMs',
            itemId: item.id,
            kind: AiVectorKind.videoFrame,
            vector: vector,
            updatedAtMs: modified,
            frameMs: timeMs,
          ),
        );
      } catch (error) {
        // 单帧失败不拖累其它帧：损坏帧 / 不支持的图片格式都跳过。
        debugPrint('video frame ${item.id}@$timeMs failed: $error');
      }
    }

    // 没有音频塔的模型跳过音轨，视频只保留关键帧向量。
    final supportsAudio = activeModel?.supportsAudio ?? true;
    if (!_pauseRequested && !_disposed && supportsAudio) {
      final cache = await getTemporaryDirectory();
      final dest = File('${cache.path}/embeddinggemma_audio/${item.id}.m4a');
      final audioPath = await native.extractAudio(
        path: file.path,
        destPath: dest.path,
        // 30 秒约在 1024 token 的音频上限内，避免整段长视频超限。
        maxDurationMs: 30000,
      );
      if (audioPath != null && audioPath.isNotEmpty) {
        final audioFile = File(audioPath);
        if (await audioFile.exists()) {
          try {
            final bytes = await audioFile.readAsBytes();
            if (bytes.isNotEmpty) {
              final vector = await _embed(
                EmbeddingInput.audio(bytes),
                taskType: TaskType.none,
              );
              records.add(
                AiVectorRecord(
                  id: '${item.id}#a',
                  itemId: item.id,
                  kind: AiVectorKind.audio,
                  vector: vector,
                  updatedAtMs: modified,
                ),
              );
            }
          } catch (error) {
            // 音轨编码不被模型支持 / 超长：保留已拿到的画面向量。
            debugPrint('video audio ${item.id} failed: $error');
          } finally {
            if (await audioFile.exists()) await audioFile.delete();
          }
        }
      }
    }
    return records;
  }

  /// 把图片压到 1024px 宽再交给视觉塔；HEIC 等 Flutter 解不了的格式
  /// 退回原始字节，由模型侧自己判断。
  Future<Uint8List> _prepareImage(File file) async {
    final raw = await file.readAsBytes();
    try {
      final codec = await ui.instantiateImageCodec(raw, targetWidth: 1024);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      frame.image.dispose();
      codec.dispose();
      if (data != null) return data.buffer.asUint8List();
    } catch (_) {
      // 交给模型；不支持的格式会在 embed 时给出明确异常。
    }
    return raw;
  }

  bool _indexable(MediaItem item) =>
      item.kind == MediaKind.image ||
      item.kind == MediaKind.video ||
      item.kind == MediaKind.bundle;

  File? _sourceFile(MediaItem item) {
    if (item.isBundle) {
      final cover = repository.bundleCover(item);
      if (cover == null) return null;
      final file = repository.fileOf(cover);
      return file.existsSync() ? file : null;
    }
    final file = repository.fileOf(item);
    return file.existsSync() ? file : null;
  }

  Future<EmbeddingIndex> _prepareIndex() async {
    final existing = _index;
    if (existing != null) return existing;
    final entry = activeModel;
    final key = entry == null ? 'unused' : _indexKeyFor(entry);
    _activeIndexKey = key;
    final dir = await _aiDirectory();
    final index = EmbeddingIndex(Directory('${dir.path}/indexes/$key'));
    await index.load();
    _index = index;
    return index;
  }

  Future<Directory> _aiDirectory() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/embeddinggemma');
    await dir.create(recursive: true);
    return dir;
  }

  List<MediaItem> _resolve(List<AiSearchHit> hits) {
    final items = <MediaItem>[];
    for (final hit in hits) {
      final item = repository.itemById(hit.itemId);
      if (item != null) items.add(item);
    }
    return items;
  }

  Float32List _truncateAndNormalize(List<double> values) {
    final length = math.min(values.length, EmbeddingIndex.dimension);
    final vector = Float32List(EmbeddingIndex.dimension);
    for (var i = 0; i < length; i++) {
      vector[i] = values[i];
    }
    _normalizeInPlace(vector);
    return vector;
  }

  static void _normalizeInPlace(Float32List vector) {
    var sum = 0.0;
    for (final value in vector) {
      sum += value * value;
    }
    final norm = math.sqrt(sum);
    if (norm <= 1e-9) return;
    for (var i = 0; i < vector.length; i++) {
      vector[i] /= norm;
    }
  }

  static double _dot(Float32List a, Float32List b) {
    var sum = 0.0;
    final length = a.length < b.length ? a.length : b.length;
    for (var i = 0; i < length; i++) {
      sum += a[i] * b[i];
    }
    return sum;
  }

  void _maybeNotifyProgress() {
    // 每两条刷新一次界面：索引本身很慢，逐条 setState 没有意义。
    if (_indexDone.isOdd) _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _pauseRequested = true;
    unawaited(_stopIndexForeground());
    _indexDebounce?.cancel();
    if (_repoListenerAttached) {
      repository.removeListener(_onRepositoryChanged);
      _repoListenerAttached = false;
    }
    _downloadCancel?.cancel('disposed');
    final embedder = _embedder;
    _embedder = null;
    if (embedder != null && !embedder.isClosed) {
      unawaited(embedder.close());
    }
    super.dispose();
  }
}
