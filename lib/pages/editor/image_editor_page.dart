// 图片编辑页：裁切 + 90° 旋转 + 水平/垂直翻转。
//
// 入口：查看器顶栏的编辑按钮（项目束会传入当前正在看的那张图片）。
// 保存：完成后可选「覆盖原文件」或「另存为新图片」。
//
// 数据流：
//   原图字节 → compute(buildImagePreview) → 转正后的 PNG 预览（最长边 1600）
//   旋转 / 翻转 → compute(transformImagePreview)，每次都从 base 重算
//   完成 → compute(exportEditedImage) 按原分辨率重新解码、变换、裁切、编码
// 预览用缩小图是为了转旋钮响应快；导出始终回到原图字节，不会把预览的
// 画质损失带进最终文件。
//
// 旋转/翻转的状态用「顺时针 90° 次数 + 水平翻转 + 垂直翻转」这一组规范
// 参数表示，导出与预览走同一个变换顺序（旋转 → 水平翻转 → 垂直翻转）。
// 旋转按钮会按 Fh/Fv 与旋转的交换关系更新这组参数，见 _rotateClockwise。
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/media_item.dart';
import '../../services/gallery_repository.dart';
import '../../utils/crop_geometry.dart';
import '../../utils/image_edit.dart';
import '../../widgets/editor/crop_overlay.dart';
import '../../widgets/snack.dart';
import 'editor_common.dart';

/// 单张图片的编辑页。
///
/// [item] 是要编辑的图片（项目束里从查看器传入的是当前子图）；
/// [insideBundle] 只影响保存弹层的文案——覆盖会替换束里的这张。
class ImageEditorPage extends StatefulWidget {
  const ImageEditorPage({
    super.key,
    required this.item,
    this.insideBundle = false,
  });

  final MediaItem item;
  final bool insideBundle;

  @override
  State<ImageEditorPage> createState() => _ImageEditorPageState();
}

class _ImageEditorPageState extends State<ImageEditorPage> {
  /// 原图字节；导出时重新解码它，而不是复用预览
  Uint8List? _sourceBytes;

  /// 已按 EXIF 转正的预览 PNG（未旋转、未翻转）
  Uint8List? _basePreview;

  /// 当前变换后的预览 PNG
  Uint8List? _displayPreview;

  /// 预览图尺寸；用来算显示矩形和归一化裁切框的比例
  int _previewWidth = 1;
  int _previewHeight = 1;

  /// base 预览（未旋转、未翻转）的尺寸；重置时直接回到这一份，不用再算
  int _baseWidth = 1;
  int _baseHeight = 1;

  /// 规范变换参数
  int _quarterTurns = 0;
  bool _flipH = false;
  bool _flipV = false;

  /// 当前比例预设下标（见 kEditorAspectPresets）
  int _ratioIndex = 0;

  /// 归一化裁切框（相对当前变换后的整张图，0..1）
  Rect _crop = const Rect.fromLTWH(0, 0, 1, 1);

  bool _loading = true;
  bool _transforming = false;
  bool _saving = false;

  /// 正在走关闭流程：拦住重复的 X / 返回，避免弹两层确认框或连续 pop
  /// 两次把下面的查看器也一起关掉。
  bool _closing = false;
  String? _error;

  /// 预览重建的序号：快速连点旋转时只接受最后一次的结果
  int _previewToken = 0;

  /// 依赖就绪后只开始载入一次；语言切换触发的重建不重复读文件。
  bool _loadStarted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadStarted) return;
    _loadStarted = true;
    _load();
  }

  /// 读原图 → 后台生成转正后的预览。
  Future<void> _load() async {
    // 文案在 await 之前取好；之后的提示统一用本次载入时的语言。
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    try {
      final file = repo.fileOf(widget.item);
      if (!await file.exists()) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = s.editorImageMissing;
        });
        return;
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = s.editorImageEmpty;
        });
        return;
      }
      final result = await compute(buildImagePreview, <String, Object?>{
        'bytes': bytes,
        'maxSide': kImagePreviewMaxSide,
        'isZh': s.isZh,
      });
      if (!mounted) return;
      if (result['ok'] != true) {
        setState(() {
          _loading = false;
          _error = result['error']?.toString() ?? s.editorImageOpenFailed;
        });
        return;
      }
      final preview = result['bytes'] as Uint8List;
      final width = (result['previewWidth'] as num).toInt();
      final height = (result['previewHeight'] as num).toInt();
      setState(() {
        _sourceBytes = bytes;
        _basePreview = preview;
        _displayPreview = preview;
        _previewWidth = width <= 0 ? 1 : width;
        _previewHeight = height <= 0 ? 1 : height;
        _baseWidth = _previewWidth;
        _baseHeight = _previewHeight;
        _crop = const Rect.fromLTWH(0, 0, 1, 1);
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = s.editorImageReadFailed(error);
      });
    }
  }

  /// 当前整图的像素宽高比
  double get _imageAspect =>
      _previewHeight <= 0 ? 1 : _previewWidth / _previewHeight;

  /// 当前锁定的像素宽高比；自由裁切时为 null
  double? get _targetAspect =>
      kEditorAspectPresets[_ratioIndex].resolve(_imageAspect);

  /// 换到指定整图比例后，按当前预设求一个居中的裁切框。
  ///
  /// 归一化空间的宽高比 = 像素宽高比 ÷ 整图像素宽高比：因为归一化宽度
  /// 乘的是图宽、高度乘的是图高，两者抵消后才能得到真实的像素比例。
  Rect _cropForAspect(double imageAspect, {Offset? center}) {
    final ratio = kEditorAspectPresets[_ratioIndex].resolve(imageAspect);
    final normalizedAspect = ratio == null ? null : ratio / imageAspect;
    return centeredCropRect(
      const Rect.fromLTWH(0, 0, 1, 1),
      normalizedAspect,
      center: center,
    );
  }

  bool get _hasChanges =>
      _quarterTurns != 0 || _flipH || _flipV || !isFullCrop(_crop);

  /// 输出格式：源图带透明度可能的格式输出 PNG，其余统一 JPEG。
  ///
  /// WebP 在 package:image 里没有可靠的编码器，用 PNG 也能保住 alpha；
  /// 普通照片走 JPEG，体积远小于 PNG。
  String get _outputFormat {
    final ext = widget.item.extension.toLowerCase();
    final mime = widget.item.effectiveMimeType.toLowerCase();
    return (ext == 'png' ||
            ext == 'webp' ||
            mime == 'image/png' ||
            mime == 'image/webp')
        ? 'png'
        : 'jpg';
  }

  /// 从 base 预览重新生成当前变换下的预览。
  ///
  /// [rotateCrop] 用于旋转：自由裁切时把框也转 90°（同一条内容留在框内），
  /// 锁定比例时裁切框的像素比例会跟着方向翻转，改为按当前预设重新取最大框。
  /// 翻转不改变方向，裁切框由调用方镜像，内容才不会跳。
  /// 重置不经过这里：它直接回到 [_basePreview]，不需要再解码/编码一次。
  Future<void> _rebuildPreview({bool rotateCrop = false}) async {
    final base = _basePreview;
    if (base == null) return;
    final s = AppStrings.of(context);
    final token = ++_previewToken;
    setState(() => _transforming = true);
    Map<String, Object?> result;
    try {
      result = await compute(transformImagePreview, <String, Object?>{
        'bytes': base,
        'quarterTurns': _quarterTurns,
        'flipH': _flipH,
        'flipV': _flipV,
        'isZh': s.isZh,
      });
    } catch (error) {
      if (!mounted || token != _previewToken) return;
      setState(() => _transforming = false);
      showGallerySnack(context, s.editorPreviewRefreshFailedWith(error));
      return;
    }
    if (!mounted || token != _previewToken) return;
    if (result['ok'] != true) {
      setState(() => _transforming = false);
      showGallerySnack(
        context,
        result['error']?.toString() ?? s.editorPreviewRefreshFailed,
      );
      return;
    }
    final width = (result['previewWidth'] as num?)?.toInt() ?? _previewWidth;
    final height = (result['previewHeight'] as num?)?.toInt() ?? _previewHeight;
    setState(() {
      _displayPreview = result['bytes'] as Uint8List;
      _previewWidth = width <= 0 ? 1 : width;
      _previewHeight = height <= 0 ? 1 : height;
      if (rotateCrop) {
        if (_ratioIndex == 0) {
          // 顺时针转 90°：归一化点 (x, y) → (1 - y, x)，矩形四边同步变换。
          final old = _crop;
          _crop = Rect.fromLTRB(
            1 - old.bottom,
            old.left,
            1 - old.top,
            old.right,
          );
        } else {
          // 锁比例时，原来的 16:9 转完会变成 9:16；按预设重新框最大区域。
          _crop = _cropForAspect(_imageAspect);
        }
      }
      _transforming = false;
    });
  }

  /// 顺时针旋转 90°。
  ///
  /// 规范变换是「先旋转再翻转」；旋转按钮作用在「当前显示结果」上，
  /// 即 T' = R90 ∘ T。把 R90 穿过翻转算子会交换 Fh / Fv，所以这里
  /// 在角度 +1 的同时交换两个翻转开关。这样预览和导出始终一致。
  void _rotateClockwise() {
    if (_loading || _saving || _transforming) return;
    setState(() {
      _quarterTurns = (_quarterTurns + 1) % 4;
      final oldH = _flipH;
      _flipH = _flipV;
      _flipV = oldH;
    });
    _rebuildPreview(rotateCrop: true);
  }

  void _flipHorizontal() {
    if (_loading || _saving || _transforming) return;
    setState(() {
      _flipH = !_flipH;
      // 水平翻转后，同一块内容会跑到镜像位置；裁切框跟着镜像，
      // 用户看到的是「裁切框还框着原来那张脸」，而不是跳到另一边。
      _crop = Rect.fromLTRB(
        1 - _crop.right,
        _crop.top,
        1 - _crop.left,
        _crop.bottom,
      );
    });
    _rebuildPreview();
  }

  void _flipVertical() {
    if (_loading || _saving || _transforming) return;
    setState(() {
      _flipV = !_flipV;
      _crop = Rect.fromLTRB(
        _crop.left,
        1 - _crop.bottom,
        _crop.right,
        1 - _crop.top,
      );
    });
    _rebuildPreview();
  }

  void _selectRatio(int index) {
    if (_loading || _saving || _transforming) return;
    if (index == _ratioIndex) return;
    setState(() {
      _ratioIndex = index;
      // 自由：保留当前框，方便把刚才锁定的比例继续手动微调；
      // 其它预设：围绕当前中心取最大可用框。
      if (index != 0) {
        _crop = _cropForAspect(_imageAspect, center: _crop.center);
      }
    });
  }

  /// 一键重置：变换参数、比例与裁切框全部回到初始值。
  ///
  /// 不调用 [_rebuildPreview]：重置后的画面就是 base 预览本身，直接换回去
  /// 即可，省掉一次「解码预览 → 编码预览」的 isolate 往返。预览尺寸也
  /// 回到 base 的尺寸，否则旋转过的图会继续按旋转后的比例摆放裁切框。
  void _reset() {
    if (_loading || _saving || _transforming) return;
    if (!_hasChanges && _ratioIndex == 0) return;
    final base = _basePreview;
    if (base == null) return;
    setState(() {
      _quarterTurns = 0;
      _flipH = false;
      _flipV = false;
      _ratioIndex = 0;
      _crop = const Rect.fromLTWH(0, 0, 1, 1);
      _displayPreview = base;
      _previewWidth = _baseWidth;
      _previewHeight = _baseHeight;
    });
  }

  /// 完成：选保存方式 → 必要时二次确认 → 后台导出 → 写回仓库。
  Future<void> _save() async {
    if (_loading || _saving || _transforming || _error != null) return;
    // 没有任何改动就不生成新文件；直接返回，避免用户误以为保存了什么。
    if (!_hasChanges) {
      Navigator.of(context).pop();
      return;
    }
    final s = AppStrings.of(context);
    final mode = await showEditorSaveSheet(
      context,
      isVideo: false,
      insideBundle: widget.insideBundle,
    );
    if (mode == null || !mounted) return;
    if (mode == MediaEditSaveMode.overwrite) {
      final confirmed = await confirmEditorOverwrite(
        context,
        isVideo: false,
        insideBundle: widget.insideBundle,
      );
      if (!confirmed || !mounted) return;
    }

    final sourceBytes = _sourceBytes;
    if (sourceBytes == null) return;
    setState(() => _saving = true);
    try {
      final crop = _crop;
      final result = await compute(exportEditedImage, <String, Object?>{
        'bytes': sourceBytes,
        'quarterTurns': _quarterTurns,
        'flipH': _flipH,
        'flipV': _flipV,
        'left': crop.left,
        'top': crop.top,
        'width': crop.width,
        'height': crop.height,
        'format': _outputFormat,
        'quality': 92,
        'isZh': s.isZh,
      });
      if (!mounted) return;
      if (result['ok'] != true) {
        setState(() => _saving = false);
        showGallerySnack(
          context,
          result['error']?.toString() ?? s.editorImageExportFailed,
        );
        return;
      }
      final bytes = result['bytes'] as Uint8List;
      final width = (result['width'] as num?)?.toInt() ?? 0;
      final height = (result['height'] as num?)?.toInt() ?? 0;

      final repo = context.read<GalleryRepository>();
      final outcome = await repo.saveEditedImage(
        source: widget.item,
        bytes: bytes,
        extension: _outputFormat,
        width: width,
        height: height,
        overwrite: mode == MediaEditSaveMode.overwrite,
      );
      if (!mounted) return;
      if (!outcome.ok) {
        setState(() => _saving = false);
        showGallerySnack(context, outcome.error ?? s.editorImageSaveFailed);
        return;
      }
      final message = mode == MediaEditSaveMode.overwrite
          ? (widget.insideBundle
                ? s.editorImageSavedOverwriteBundle
                : s.editorImageSavedOverwriteOriginal)
          : widget.insideBundle
          ? s.editorImageSavedCopyBundle
          : s.editorImageSavedCopy;
      Navigator.of(context).pop(MediaEditorResult(message));
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showGallerySnack(context, s.editorImageSaveFailedWith(error));
    }
  }

  /// 关闭页面前确认：有修改就问一次，保存中则忽略。
  ///
  /// 确认放弃后必须用 [Navigator.pop] 而不是 [Navigator.maybePop]：有改动
  /// 时外层 [PopScope] 的 `canPop` 为 false，`maybePop` 会被同一个
  /// `onPopInvokedWithResult` 再拦一次，于是「取消 → 确认放弃 → 又被拦下」
  /// 无限循环，页面永远退不出去。`pop` 不再询问路由的弹出意愿，确认后直接关闭。
  Future<void> _handleClose() async {
    if (_saving || _closing) return;
    _closing = true;
    if (_hasChanges) {
      final discard = await confirmEditorDiscard(context);
      if (!discard || !mounted) {
        _closing = false;
        return;
      }
    }
    // 走到这里必然已确认过（或本来就没有改动）；关闭途中不再允许重复进入。
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final busy = _saving || _transforming;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // 编辑页始终黑底：状态栏图标固定用白色，不跟随应用主题。
      value: SystemUiOverlayStyle.light,
      child: PopScope<void>(
        // 没有改动时让系统返回直接关闭；有改动才拦下来问一次。
        // 恒为 false 会让「确认放弃」后仍需自己 pop，多一条出错路径。
        canPop: !_hasChanges && !_saving,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) _handleClose();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: Stack(
              children: [
                Column(
                  children: [
                    EditorTopBar(
                      title: s.editorImageTitle,
                      onClose: _handleClose,
                      onDone:
                          _loading ||
                              _error != null ||
                              busy ||
                              _displayPreview == null
                          ? null
                          : _save,
                    ),
                    Expanded(child: _buildViewport(s)),
                    _buildBottomBar(s),
                  ],
                ),
                if (_saving)
                  Positioned.fill(
                    child: Stack(
                      children: [
                        const ModalBarrier(
                          dismissible: false,
                          color: Colors.black54,
                        ),
                        Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(
                                width: 34,
                                height: 34,
                                child: CircularProgressIndicator(
                                  strokeWidth: 3,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                s.editorImageSaving,
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 中间预览区：图片按 contain 放进可用空间，裁切框覆盖在图片上。
  Widget _buildViewport(AppStrings s) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Colors.white70,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              s.editorImageLoading,
              style: const TextStyle(color: Colors.white54),
            ),
          ],
        ),
      );
    }
    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.broken_image_outlined,
                color: Colors.white38,
                size: 44,
              ),
              const SizedBox(height: 12),
              Text(
                error,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, height: 1.5),
              ),
              const SizedBox(height: 16),
              TextButton(
                // 同上：PopScope 会拦下 maybePop，这里必须直接 pop。
                onPressed: () => Navigator.of(context).pop(),
                child: Text(s.back),
              ),
            ],
          ),
        ),
      );
    }
    final preview = _displayPreview;
    if (preview == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final fitted = applyBoxFit(
            BoxFit.contain,
            Size(_previewWidth.toDouble(), _previewHeight.toDouble()),
            constraints.biggest,
          );
          final imageSize = fitted.destination;
          final imageRect = Rect.fromLTWH(
            (constraints.maxWidth - imageSize.width) / 2,
            (constraints.maxHeight - imageSize.height) / 2,
            imageSize.width,
            imageSize.height,
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fromRect(
                rect: imageRect,
                child: Image.memory(
                  preview,
                  fit: BoxFit.fill,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.medium,
                ),
              ),
              CropOverlay(
                crop: _crop,
                imageRect: imageRect,
                targetAspect: _targetAspect,
                onChanged: (next) => setState(() => _crop = next),
              ),
              if (_transforming)
                Positioned(
                  right: 16,
                  top: 16,
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// 底部工具条：比例预设 + 旋转/翻转/重置。
  Widget _buildBottomBar(AppStrings s) {
    final enabled = !_loading && !_saving && !_transforming && _error == null;
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF111111),
        border: Border(top: BorderSide(color: Colors.white12)),
      ),
      padding: const EdgeInsets.only(top: 10, bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectPresetBar(
            selectedIndex: _ratioIndex,
            onSelected: enabled ? _selectRatio : (_) {},
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              _EditorAction(
                icon: Icons.rotate_right_rounded,
                label: s.editorRotate,
                onTap: enabled ? _rotateClockwise : null,
              ),
              _EditorAction(
                icon: Icons.flip_rounded,
                label: s.editorFlipHorizontal,
                onTap: enabled ? _flipHorizontal : null,
              ),
              _EditorAction(
                icon: Icons.flip_rounded,
                iconQuarterTurns: 1,
                label: s.editorFlipVertical,
                onTap: enabled ? _flipVertical : null,
              ),
              _EditorAction(
                icon: Icons.restart_alt_rounded,
                label: s.editorReset,
                onTap: enabled ? _reset : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 底栏上的一个图标 + 小字动作。
class _EditorAction extends StatelessWidget {
  const _EditorAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconQuarterTurns = 0,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  /// 把图标本身再旋转 90° 的次数（垂直翻转复用水平翻转图标）
  final int iconQuarterTurns;

  @override
  Widget build(BuildContext context) {
    final color = onTap == null ? Colors.white24 : Colors.white;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RotatedBox(
                quarterTurns: iconQuarterTurns,
                child: Icon(icon, size: 22, color: color),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: onTap == null ? Colors.white24 : Colors.white60,
                  fontSize: 10.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
