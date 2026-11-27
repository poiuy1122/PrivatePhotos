// 图片编辑的纯计算管线：解码 → 摆正 EXIF 方向 → 旋转/翻转 → 裁切 → 编码。
//
// 位置：由 lib/pages/editor/image_editor_page.dart 通过 `compute` 在后台
// isolate 调用，主线程只拿字节与尺寸；测试可直接调用三个公开函数。
//
// 为什么用 package:image 而不是原生 Bitmap：
// * 纯 Dart 在 Android / Windows 上行为一致，测试不用起模拟器；
// * 裁切、旋转、编码都能在一个 isolate 里完成，主线程不掉帧。
// 代价是 HEIC 等格式不支持：解码失败时返回 error，页面提示换格式，
// 不会悄悄生成一张黑图。
//
// 参数都用 Map 传：`compute` 只能传可跨 isolate 的简单值，Uint8List 可以，
// package:image 的 Image 对象不行。函数返回的 Map 里一定带 `ok`。

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../l10n/l10n.dart';

/// 预览图最长边；再大只会让旋转/翻转时多花内存，屏幕上根本看不出差别。
const int kImagePreviewMaxSide = 1600;

/// 取本次管线调用的文案。
///
/// 页面通过 `args['isZh']` 把界面语言传进 isolate；未传时（测试直接调用）
/// 回退到全局当前语言，默认中文。
AppStrings _strings(Map<String, Object?> args) {
  final isZh = args['isZh'];
  if (isZh is bool) return isZh ? const AppStrings.zh() : const AppStrings.en();
  return AppStrings.current;
}

/// 生成编辑器的初始预览（已按 EXIF 方向转正）。
///
/// 输入：`bytes`（原图字节）、`maxSide`（可选，默认 [kImagePreviewMaxSide]）、
/// `isZh`（可选，决定错误文案的语言）。
/// 输出：`ok`、`bytes`（PNG）、`width` / `height`（转正后原图尺寸）、
/// `previewWidth` / `previewHeight`。
Map<String, Object?> buildImagePreview(Map<String, Object?> args) {
  final s = _strings(args);
  try {
    final source = (args['bytes'] as Uint8List?) ?? Uint8List(0);
    var image = img.decodeImage(source);
    if (image == null) return _error(s.editorImageDecodeUnsupported);

    // EXIF 方向先烘焙进像素：预览和最终导出都基于同一份「视觉正确」的图像，
    // 不会出现预览是竖的、导出变成横的。
    image = _bakeIfNeeded(image);
    final fullWidth = image.width;
    final fullHeight = image.height;
    final maxSide = (args['maxSide'] as num?)?.toInt() ?? kImagePreviewMaxSide;

    final longest = math.max(fullWidth, fullHeight);
    if (longest > maxSide && longest > 0) {
      final scale = maxSide / longest;
      final width = math.max(1, (fullWidth * scale).round());
      final height = math.max(1, (fullHeight * scale).round());
      image = img.copyResize(
        image,
        width: width,
        height: height,
        interpolation: img.Interpolation.average,
      );
    }

    return <String, Object?>{
      'ok': true,
      'bytes': img.encodePng(image, level: 3),
      'width': fullWidth,
      'height': fullHeight,
      'previewWidth': image.width,
      'previewHeight': image.height,
    };
  } catch (error) {
    return _error(s.editorImageProcessFailed(error));
  }
}

/// 把已经转正的预览图再按「旋转角度 + 翻转」重新生成一份。
///
/// 每次都从 base（未旋转的 PNG 预览）重算，而不是在上一张结果上继续
/// 叠加：PNG 虽然无损，但多次旋转会让「当前角度/翻转状态」越滚越难对账，
/// 从 base 重算能保证预览永远等于导出时的变换顺序。
///
/// 输入：`bytes`（base 预览 PNG）、`quarterTurns`（0..3，顺时针 90° 的次数）、
/// `flipH`、`flipV`、`isZh`（可选，决定错误文案的语言）。
Map<String, Object?> transformImagePreview(Map<String, Object?> args) {
  final s = _strings(args);
  try {
    final source = (args['bytes'] as Uint8List?) ?? Uint8List(0);
    var image = img.decodeImage(source);
    if (image == null) return _error(s.editorPreviewCorrupted);
    image = _applyTransform(
      image,
      quarterTurns: (args['quarterTurns'] as num?)?.toInt() ?? 0,
      flipH: args['flipH'] == true,
      flipV: args['flipV'] == true,
    );
    return <String, Object?>{
      'ok': true,
      'bytes': img.encodePng(image, level: 3),
      'previewWidth': image.width,
      'previewHeight': image.height,
    };
  } catch (error) {
    return _error(s.editorTransformFailed(error));
  }
}

/// 按编辑参数输出最终图片。
///
/// 输入：`bytes`（原图字节）、`quarterTurns`、`flipH`、`flipV`、
/// 归一化裁切框 `left` / `top` / `width` / `height`（相对转正后的整张图，
/// 0..1）、`format`（png / jpg）、`quality`（JPEG 质量，默认 92）、
/// `isZh`（可选，决定错误文案的语言）。
/// 输出：`ok`、`bytes`、`width`、`height`。
Map<String, Object?> exportEditedImage(Map<String, Object?> args) {
  final s = _strings(args);
  try {
    final source = (args['bytes'] as Uint8List?) ?? Uint8List(0);
    var image = img.decodeImage(source);
    if (image == null) return _error(s.editorImageDecodeUnsupported);
    image = _bakeIfNeeded(image);
    image = _applyTransform(
      image,
      quarterTurns: (args['quarterTurns'] as num?)?.toInt() ?? 0,
      flipH: args['flipH'] == true,
      flipV: args['flipV'] == true,
    );

    final crop = _cropPixels(
      image,
      left: (args['left'] as num?)?.toDouble() ?? 0,
      top: (args['top'] as num?)?.toDouble() ?? 0,
      width: (args['width'] as num?)?.toDouble() ?? 1,
      height: (args['height'] as num?)?.toDouble() ?? 1,
    );
    if (crop == null) return _error(s.editorCropInvalid);
    if (!_isFullPixelCrop(crop, image.width, image.height)) {
      image = img.copyCrop(
        image,
        x: crop.x,
        y: crop.y,
        width: crop.width,
        height: crop.height,
      );
    }

    final format = (args['format'] as String?)?.toLowerCase() ?? 'jpg';
    final quality = ((args['quality'] as num?)?.toInt() ?? 92).clamp(40, 100);
    final bytes = format == 'png'
        ? img.encodePng(image)
        : img.encodeJpg(image, quality: quality);
    return <String, Object?>{
      'ok': true,
      'bytes': bytes,
      'width': image.width,
      'height': image.height,
    };
  } catch (error) {
    return _error(s.editorExportFailed(error));
  }
}

/// 只在 EXIF 真的带方向时烘焙。
///
/// `bakeOrientation` 即使方向是 1 也会复制一份整图；大照片在编辑管线里
/// 已经要复制几次，能省一次就省一次。方向为 1 / 没有方向时直接返回原图。
img.Image _bakeIfNeeded(img.Image image) {
  final orientation = image.exif.imageIfd.orientation;
  if (!image.exif.imageIfd.hasOrientation ||
      orientation == null ||
      orientation == 1) {
    return image;
  }
  return img.bakeOrientation(image);
}

/// 统一变换顺序：先顺时针旋转，再水平翻转，最后垂直翻转。
///
/// 页面里的旋转按钮会把「旋转后的翻转状态」换算到这套顺序上（见
/// image_editor_page 的 _rotateClockwise），所以预览与导出永远一致。
img.Image _applyTransform(
  img.Image image, {
  required int quarterTurns,
  required bool flipH,
  required bool flipV,
}) {
  var result = image;
  final turns = ((quarterTurns % 4) + 4) % 4;
  if (turns != 0) {
    // package:image 的正角度是顺时针；90° 的整数倍只搬像素，不插值。
    result = img.copyRotate(result, angle: 90.0 * turns);
  }
  if (flipH) result = img.flipHorizontal(result);
  if (flipV) result = img.flipVertical(result);
  return result;
}

/// 归一化裁切框 → 像素矩形（右/下用 ceil，避免少切一条边）。
///
/// 返回 null 表示裁切框完全落在图片外或尺寸为 0。
({int x, int y, int width, int height})? _cropPixels(
  img.Image image, {
  required double left,
  required double top,
  required double width,
  required double height,
}) {
  final l = left.clamp(0.0, 1.0);
  final t = top.clamp(0.0, 1.0);
  final r = (left + width).clamp(0.0, 1.0);
  final b = (top + height).clamp(0.0, 1.0);
  if (r <= l || b <= t) return null;

  final x = (l * image.width).floor().clamp(0, image.width - 1);
  final y = (t * image.height).floor().clamp(0, image.height - 1);
  final right = (r * image.width).ceil().clamp(x + 1, image.width);
  final bottom = (b * image.height).ceil().clamp(y + 1, image.height);
  return (x: x, y: y, width: right - x, height: bottom - y);
}

bool _isFullPixelCrop(
  ({int x, int y, int width, int height}) crop,
  int imageWidth,
  int imageHeight,
) {
  return crop.x == 0 &&
      crop.y == 0 &&
      crop.width == imageWidth &&
      crop.height == imageHeight;
}

Map<String, Object?> _error(String message) => <String, Object?>{
  'ok': false,
  'error': message,
};
