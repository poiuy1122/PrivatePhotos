// 背景图片编辑器：选图 → 拖动 / 捏合调整取景 → 保存 / 清除。
//
// 入口有两处：设置页「背景图片」一行（写全局配置），以及相册内页「更多」
// 菜单（写当前相册的独立配置）。编辑器本身不写仓库，只通过
// [showBackgroundEditor] 返回结果，由调用方决定写到哪份配置里。
//
// 取舍：选图与调位置放在同一页的两种状态里，而不是先弹选图再弹调整页：
// 用户换图后能立刻看到构图，少一次页面跳转；位置换算用 cover 的实际溢出
// 尺寸，手指拖动与画面移动是 1:1；双指捏合以两指中点为锚点放大 1~3 倍。
// 页面底色跟随主题（玻璃主题下透明，露出极光），顶 / 底栏不再铺渐变，
// 文字与图标直接浮在照片或主题底色上。
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_common.dart';
import '../l10n/strings_secondary.dart';
import '../models/background_setting.dart';
import '../models/media_item.dart';
import '../services/gallery_repository.dart';
import 'background_image.dart';
import 'media_thumbnail.dart';

/// 背景编辑结果：取消 / 清除 / 保存一份新配置。
@immutable
class BackgroundEditResult {
  const BackgroundEditResult._({
    required this.cancelled,
    this.cleared = false,
    this.setting,
  });

  /// 关闭页面或返回上一级，不做任何修改。
  const BackgroundEditResult.cancelled() : this._(cancelled: true);

  /// 清除背景（恢复主题底色）。
  const BackgroundEditResult.cleared()
    : this._(cancelled: false, cleared: true);

  /// 保存选中的图片与位置。
  const BackgroundEditResult.saved(BackgroundSetting setting)
    : this._(cancelled: false, setting: setting);

  final bool cancelled;
  final bool cleared;
  final BackgroundSetting? setting;
}

/// 打开背景编辑器；返回结果统一转为非空值，调用方只判一种取消。
Future<BackgroundEditResult> showBackgroundEditor(
  BuildContext context, {
  required String title,
  BackgroundSetting? initial,
}) async {
  final result = await Navigator.of(context).push<BackgroundEditResult>(
    MaterialPageRoute<BackgroundEditResult>(
      // 全屏弹层形态：右上角「保存」，左上角关闭，和其它编辑页一致
      fullscreenDialog: true,
      builder: (_) => BackgroundEditorPage(title: title, initial: initial),
    ),
  );
  return result ?? const BackgroundEditResult.cancelled();
}

/// 全屏背景编辑页：主题底色上预览整屏壁纸，拖动改位置、捏合放大。
class BackgroundEditorPage extends StatefulWidget {
  const BackgroundEditorPage({super.key, required this.title, this.initial});

  /// 标题：设置页进入叫「背景图片」，相册内进入叫相册名。
  final String title;

  /// 当前配置；为空或指向的图片已被删除时直接从选图开始。
  final BackgroundSetting? initial;

  @override
  State<BackgroundEditorPage> createState() => _BackgroundEditorPageState();
}

class _BackgroundEditorPageState extends State<BackgroundEditorPage> {
  /// 当前选中的媒体 id；null 表示还没选。
  String? _itemId;

  /// 归一化位置，与 [BackgroundSetting] 一致。
  double _alignX = 0;
  double _alignY = 0;

  /// 放大倍数 1~3，与 [BackgroundSetting.scale] 一致。
  double _scale = 1;

  // ---------- 捏合 / 拖动锚点 ----------
  //
  // 手势开始时记下「当前缩放 + 基准 cover 尺寸 + 手指下对应的图片位置」，
  // 之后每次更新都让同一个图片位置继续跟着手指走：单指拖动因此是 1:1 跟手，
  // 双指捏合则以两指中点为锚点缩放。指针数量变化（捏合中抬起一根手指）时
  // 重新取锚点，避免焦点跳变把画面甩出去。

  /// 本次锚点的缩放倍数。
  double _gestureBaseScale = 1;

  /// 1 倍 cover 后的图片显示宽度 / 高度（逻辑像素）。
  double _gestureBaseWidth = 0;
  double _gestureBaseHeight = 0;

  /// 锚点时手指焦点下方对应的图片归一化坐标（0~1）。
  double _gestureFocusX = 0.5;
  double _gestureFocusY = 0.5;

  /// 上一次更新时的指针数量；用来识别「捏合中途抬手」并重新取锚点。
  int _gesturePointerCount = 0;

  /// true = 正在选图；false = 正在调位置。
  ///
  /// 已有图片时点「更换图片」会回到选图态，但保留旧图作为返回时的预览。
  bool _picking = false;

  /// 当前预览用的文件：可能是独立背景副本，也可能是原图。
  File? _previewFile;

  /// 当前图片的像素尺寸：把拖动距离换算成 alignment 需要它。
  Size? _imageSize;

  ImageStream? _stream;
  ImageStreamListener? _listener;

  /// 已经解析过尺寸的图片路径，避免 didChangeDependencies 重复订阅。
  String? _resolvedId;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _itemId = initial.itemId;
      _alignX = initial.alignmentX;
      _alignY = initial.alignmentY;
      _scale = initial.scale.clamp(
        BackgroundSetting.minScale,
        BackgroundSetting.maxScale,
      );
    }
    // 没有初始图片时直接进入选图态；有初始图片先按预览渲染，
    // didChangeDependencies 确认图片（或背景副本）仍存在后再决定要不要退回选图。
    _picking = initial == null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repo = context.read<GalleryRepository>();
    final itemId = _itemId;
    if (itemId == null) return;
    final item = repo.itemById(itemId);
    // 原图可能已经被删除，但设置背景时留下的副本还在；优先用副本预览，
    // 这样删掉原图后仍能打开编辑器调整构图。
    final initial = widget.initial;
    final copy = initial != null && initial.itemId == itemId
        ? repo.backgroundFile(initial)
        : null;
    final file = copy ?? (item == null ? null : repo.fileOf(item));
    if (file == null) {
      // 原图和副本都不在了：清掉引用，退回选图态，不让预览区空着
      _itemId = null;
      _picking = true;
      _previewFile = null;
      return;
    }
    _previewFile = file;
    // 索引里已有像素尺寸时先用它：手势不必等图片解码完成就能按正确比例
    // 换算；解码回调到达后再用实际尺寸覆盖。
    if (_imageSize == null &&
        item != null &&
        item.width > 0 &&
        item.height > 0) {
      _imageSize = Size(item.width.toDouble(), item.height.toDouble());
    }
    if (_resolvedId != file.path) _resolveFile(file, file.path);
  }

  @override
  void dispose() {
    _detachImage();
    super.dispose();
  }

  /// 订阅图片流拿原始像素尺寸；解码失败时不做事，预览区会显示占位。
  void _resolveFile(File file, String key) {
    _detachImage();
    final provider = FileImage(file);
    final stream = provider.resolve(createLocalImageConfiguration(context));
    final listener = ImageStreamListener(
      (info, _) {
        if (!mounted || _resolvedId != key) return;
        setState(() {
          _imageSize = Size(
            info.image.width.toDouble(),
            info.image.height.toDouble(),
          );
        });
      },
      onError: (error, stackTrace) {
        // 文件读不出来时保持 _imageSize 为 null，只影响拖动灵敏度
      },
    );
    stream.addListener(listener);
    _stream = stream;
    _listener = listener;
    _resolvedId = key;
  }

  void _detachImage() {
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) stream.removeListener(listener);
    _stream = null;
    _listener = null;
    _resolvedId = null;
  }

  /// 选中一张图：回到预览并把位置复位到居中。
  void _selectItem(MediaItem item) {
    final repo = context.read<GalleryRepository>();
    final file = repo.fileOf(item);
    setState(() {
      _itemId = item.id;
      _alignX = 0;
      _alignY = 0;
      // 换图回到 1 倍：上一张图的放大构图对新图没有参考意义。
      _scale = 1;
      // 优先用索引里的像素尺寸，手势不必等解码完成；之后解码回调会校正。
      _imageSize = item.width > 0 && item.height > 0
          ? Size(item.width.toDouble(), item.height.toDouble())
          : null;
      _previewFile = file;
      _picking = false;
    });
    _resolveFile(file, file.path);
  }

  /// 捏合 / 拖动开始：记录当前缩放、cover 尺寸与焦点下的图片坐标。
  void _onScaleStart(ScaleStartDetails details, Size box) {
    final image = _imageSize;
    _gesturePointerCount = details.pointerCount;
    if (image == null ||
        image.width <= 0 ||
        image.height <= 0 ||
        box.width <= 0 ||
        box.height <= 0) {
      _gestureBaseWidth = 0;
      _gestureBaseHeight = 0;
      return;
    }
    final cover = math.max(box.width / image.width, box.height / image.height);
    _gestureBaseWidth = image.width * cover;
    _gestureBaseHeight = image.height * cover;
    _gestureBaseScale = _scale;
    _captureFocus(details.localFocalPoint, box);
  }

  /// 把当前手指位置换算成图片上的归一化坐标，作为缩放 / 拖动的锚点。
  void _captureFocus(Offset focus, Size box) {
    final width = _gestureBaseWidth * _scale;
    final height = _gestureBaseHeight * _scale;
    final overflowX = width - box.width;
    final overflowY = height - box.height;
    _gestureFocusX = overflowX > 0.5
        ? ((focus.dx + (_alignX + 1) / 2 * overflowX) / width).clamp(0.0, 1.0)
        : (focus.dx / box.width).clamp(0.0, 1.0);
    _gestureFocusY = overflowY > 0.5
        ? ((focus.dy + (_alignY + 1) / 2 * overflowY) / height).clamp(0.0, 1.0)
        : (focus.dy / box.height).clamp(0.0, 1.0);
  }

  /// 捏合 / 拖动更新：缩放与位置一起解，让锚点始终停在手指下。
  ///
  /// 单指拖动就是 scale 不变、焦点移动，得出的位置换算与旧版 1:1 跟手
  /// 完全一致；双指捏合则以两指中点为锚点放大。
  void _onScaleUpdate(ScaleUpdateDetails details, Size box) {
    if (_gestureBaseWidth <= 0 || _gestureBaseHeight <= 0) return;
    // 手指数量变化时重新取锚点：系统会重置 scale，沿用旧锚点会瞬移。
    if (details.pointerCount != _gesturePointerCount) {
      _gesturePointerCount = details.pointerCount;
      _gestureBaseScale = _scale;
      _captureFocus(details.localFocalPoint, box);
      return;
    }
    final nextScale = (_gestureBaseScale * details.scale).clamp(
      BackgroundSetting.minScale,
      BackgroundSetting.maxScale,
    );
    final width = _gestureBaseWidth * nextScale;
    final height = _gestureBaseHeight * nextScale;
    final overflowX = width - box.width;
    final overflowY = height - box.height;
    final focal = details.localFocalPoint;
    setState(() {
      _scale = nextScale;
      // 图片上的锚点坐标 p、当前焦点 f 与 alignment a 的关系：
      // f = p * width - (a + 1) / 2 * overflow，由此解出 a。
      if (overflowX > 0.5) {
        _alignX = (2 * (_gestureFocusX * width - focal.dx) / overflowX - 1)
            .clamp(-1.0, 1.0);
      }
      if (overflowY > 0.5) {
        _alignY = (2 * (_gestureFocusY * height - focal.dy) / overflowY - 1)
            .clamp(-1.0, 1.0);
      }
    });
  }

  void _save() {
    final itemId = _itemId;
    if (itemId == null) return;
    Navigator.of(context).pop(
      BackgroundEditResult.saved(
        BackgroundSetting(
          itemId: itemId,
          alignmentX: _alignX,
          alignmentY: _alignY,
          scale: _scale,
        ),
      ),
    );
  }

  void _clear() {
    Navigator.of(context).pop(const BackgroundEditResult.cleared());
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.read<GalleryRepository>();
    final theme = Theme.of(context);
    final previewFile = _previewFile;
    final previewing = previewFile != null && !_picking;
    // 只有普通图片能当壁纸：视频没有静态画面，项目束没有独立文件。
    final images = <MediaItem>[
      for (final each in repo.items)
        if (!each.isVideo && !each.isBundle) each,
    ];

    return Scaffold(
      // 底色跟随当前主题，而不是固定纯黑：玻璃主题下 scaffoldBackgroundColor
      // 是透明，极光会从这里透出来；浅 / 深色主题各用各的页面底色。
      // 图片没铺满或还没选图时，露出的也是主题色而不是一块黑。
      backgroundColor: theme.scaffoldBackgroundColor,
      body: Stack(
        children: [
          Positioned.fill(
            child: previewing
                ? _buildPreview(previewFile)
                : _buildPicker(images),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _buildTopBar(previewing),
          ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: _buildBottomPanel(previewing, images.isEmpty),
          ),
        ],
      ),
    );
  }

  /// 整屏预览：与 PageBackdrop 相同的 cover + 位置 + 放大，手势即时更新。
  Widget _buildPreview(File file) {
    final s = AppStrings.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final scheme = Theme.of(context).colorScheme;
        // 与页面底图同口径解码，编辑时看到的分辨率就是实际使用的分辨率
        final ratio = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1;
        final cacheWidth = (constraints.maxWidth * ratio).round().clamp(
          480,
          2400,
        );
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 单指拖动调位置，双指捏合放大；两种手势共用同一套锚点换算。
          onScaleStart: (details) =>
              _onScaleStart(details, constraints.biggest),
          onScaleUpdate: (details) =>
              _onScaleUpdate(details, constraints.biggest),
          child: BackgroundImage(
            file: file,
            alignmentX: _alignX,
            alignmentY: _alignY,
            scale: _scale,
            cacheWidth: cacheWidth,
            errorBuilder: (context, error, stackTrace) => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.broken_image_outlined,
                    color: scheme.onSurfaceVariant,
                    size: 40,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    s.secondaryBackgroundReadFailed,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// 选图态：应用照片库的方形缩略图网格。
  Widget _buildPicker(List<MediaItem> images) {
    final s = AppStrings.of(context);
    if (images.isEmpty) {
      final scheme = Theme.of(context).colorScheme;
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.photo_library_outlined,
                size: 44,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(height: 14),
              Text(
                s.secondaryBackgroundNoPhotosTitle,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                s.secondaryBackgroundNoPhotosMessage,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 12.5,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return GridView.builder(
      // 上下留出标题栏与底部提示条的位置，第一行/最后一行不被压住
      padding: const EdgeInsets.fromLTRB(12, 100, 12, 112),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 6,
        mainAxisSpacing: 6,
      ),
      itemCount: images.length,
      itemBuilder: (context, index) {
        final item = images[index];
        final active = item.id == _itemId;
        return GestureDetector(
          onTap: () => _selectItem(item),
          child: Stack(
            fit: StackFit.expand,
            children: [
              MediaThumbnail(item: item, radius: 10, showBadge: false),
              if (active)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white, width: 2.5),
                      color: Colors.white.withValues(alpha: 0.12),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  /// 顶部栏：关闭 / 返回 + 标题 + 保存。
  ///
  /// 不铺任何底色：渐变会盖住照片上缘，图标与文字直接浮在画面上。
  Widget _buildTopBar(bool previewing) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      bottom: false,
      child: Row(
        children: [
          IconButton(
            icon: Icon(
              _picking && _itemId != null
                  ? Icons.arrow_back_rounded
                  : Icons.close_rounded,
              color: scheme.onSurface,
            ),
            onPressed: () {
              // 选图态是从已有背景点进来的：先退回预览，不丢当前配置
              if (_picking && _itemId != null) {
                setState(() => _picking = false);
                return;
              }
              Navigator.of(context).pop(const BackgroundEditResult.cancelled());
            },
          ),
          Expanded(
            child: Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            // 选图过程中没有可保存的位置，按钮置灰
            onPressed: previewing ? _save : null,
            child: Text(
              s.save,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  /// 底部条：选图时只提示，调位置时给「更换 / 清除」。
  ///
  /// 与顶部栏一致，不铺渐变底色，让照片一直铺到屏幕边缘。
  Widget _buildBottomPanel(bool previewing, bool noImages) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 8),
        child: previewing
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.secondaryBackgroundHint,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  // Wrap 而不是 Row：英文按钮文案更长，窄屏上换成两行而不是溢出。
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      TextButton.icon(
                        onPressed: () => setState(() => _picking = true),
                        icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                        label: Text(s.secondaryBackgroundChangeImage),
                      ),
                      TextButton.icon(
                        onPressed: _clear,
                        style: TextButton.styleFrom(
                          foregroundColor: scheme.onSurfaceVariant,
                        ),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                        ),
                        label: Text(s.secondaryBackgroundClear),
                      ),
                    ],
                  ),
                ],
              )
            : Text(
                noImages ? '' : s.secondaryBackgroundPickHint,
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              ),
      ),
    );
  }
}
