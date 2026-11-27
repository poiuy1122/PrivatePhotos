// 图片编辑管线的单元测试：预览、裁切、旋转、翻转与错误兜底。
//
// 用 4×2 的小图 + 已知颜色断言「哪个像素去了哪里」，比只比尺寸更能发现
// 旋转方向 / 翻转接反这类问题；导出统一用 PNG，避免 JPEG 色度抽样让
// 颜色断言变模糊。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:untitledflutterprogram/utils/image_edit.dart';

/// 生成 4×2 测试图：
/// 上排 红 绿 蓝 黄
/// 下排 白 黑 品红 青
img.Image _sourceImage() {
  final image = img.Image(width: 4, height: 2, numChannels: 4);
  image
    ..setPixelRgb(0, 0, 255, 0, 0)
    ..setPixelRgb(1, 0, 0, 255, 0)
    ..setPixelRgb(2, 0, 0, 0, 255)
    ..setPixelRgb(3, 0, 255, 255, 0)
    ..setPixelRgb(0, 1, 255, 255, 255)
    ..setPixelRgb(1, 1, 0, 0, 0)
    ..setPixelRgb(2, 1, 255, 0, 255)
    ..setPixelRgb(3, 1, 0, 255, 255);
  return image;
}

Uint8List _sourceBytes() => img.encodePng(_sourceImage());

/// 取导出结果并解码；断言 ok，失败时把错误文案带进测试输出。
img.Image _decodeResult(Map<String, Object?> result) {
  expect(result['ok'], isTrue, reason: '${result['error']}');
  final decoded = img.decodeImage(result['bytes'] as Uint8List);
  expect(decoded, isNotNull);
  return decoded!;
}

void main() {
  group('buildImagePreview', () {
    test('返回转正后的尺寸与 PNG 预览', () {
      final result = buildImagePreview(<String, Object?>{
        'bytes': _sourceBytes(),
        'maxSide': 100,
      });
      expect(result['ok'], isTrue);
      expect(result['width'], 4);
      expect(result['height'], 2);
      expect(result['previewWidth'], 4);
      expect(result['previewHeight'], 2);
      expect((result['bytes'] as Uint8List), isNotEmpty);
    });

    test('大图按最长边等比缩小', () {
      final big = img.Image(width: 400, height: 200, numChannels: 4);
      final result = buildImagePreview(<String, Object?>{
        'bytes': img.encodePng(big),
        'maxSide': 100,
      });
      expect(result['ok'], isTrue);
      expect(result['width'], 400);
      expect(result['height'], 200);
      expect(result['previewWidth'], 100);
      expect(result['previewHeight'], 50);
    });

    test('损坏 / 不支持的数据返回 error 而不是抛异常', () {
      final result = buildImagePreview(<String, Object?>{
        'bytes': Uint8List.fromList(<int>[1, 2, 3, 4]),
      });
      expect(result['ok'], isFalse);
      expect(result['error'], isNotEmpty);
    });
  });

  group('transformImagePreview', () {
    test('顺时针旋转 90° 只换宽高，不裁内容', () {
      final preview = buildImagePreview(<String, Object?>{
        'bytes': _sourceBytes(),
        'maxSide': 100,
      });
      final result = transformImagePreview(<String, Object?>{
        'bytes': preview['bytes'],
        'quarterTurns': 1,
        'flipH': false,
        'flipV': false,
      });
      expect(result['ok'], isTrue);
      expect(result['previewWidth'], 2);
      expect(result['previewHeight'], 4);
    });
  });

  group('exportEditedImage', () {
    test('不裁切时保持原尺寸与像素', () {
      final result = exportEditedImage(<String, Object?>{
        'bytes': _sourceBytes(),
        'left': 0.0,
        'top': 0.0,
        'width': 1.0,
        'height': 1.0,
        'format': 'png',
      });
      final out = _decodeResult(result);
      expect(out.width, 4);
      expect(out.height, 2);
      expect(out.getPixel(0, 0).r, 255);
      expect(out.getPixel(0, 0).g, 0);
    });

    test('裁右半边得到 2×2，内容对应原图右半', () {
      final result = exportEditedImage(<String, Object?>{
        'bytes': _sourceBytes(),
        'left': 0.5,
        'top': 0.0,
        'width': 0.5,
        'height': 1.0,
        'format': 'png',
      });
      final out = _decodeResult(result);
      expect(out.width, 2);
      expect(out.height, 2);
      // 原图 (2,0) 蓝 → 输出 (0,0)
      expect(out.getPixel(0, 0).b, 255);
      expect(out.getPixel(0, 0).r, 0);
      // 原图 (3,0) 黄 → 输出 (1,0)
      expect(out.getPixel(1, 0).r, 255);
      expect(out.getPixel(1, 0).g, 255);
    });

    test('顺时针 90° 后红像素从左上到右上', () {
      final result = exportEditedImage(<String, Object?>{
        'bytes': _sourceBytes(),
        'quarterTurns': 1,
        'left': 0.0,
        'top': 0.0,
        'width': 1.0,
        'height': 1.0,
        'format': 'png',
      });
      final out = _decodeResult(result);
      expect(out.width, 2);
      expect(out.height, 4);
      // 2×4 的右上角应当是原图左上角的红
      final pixel = out.getPixel(1, 0);
      expect(pixel.r, 255);
      expect(pixel.g, 0);
      expect(pixel.b, 0);
    });

    test('水平翻转把红像素从左上移到右上', () {
      final result = exportEditedImage(<String, Object?>{
        'bytes': _sourceBytes(),
        'flipH': true,
        'left': 0.0,
        'top': 0.0,
        'width': 1.0,
        'height': 1.0,
        'format': 'png',
      });
      final out = _decodeResult(result);
      final pixel = out.getPixel(3, 0);
      expect(pixel.r, 255);
      expect(pixel.g, 0);
    });

    test('垂直翻转把红像素从左下移到左上', () {
      final result = exportEditedImage(<String, Object?>{
        'bytes': _sourceBytes(),
        'flipV': true,
        'left': 0.0,
        'top': 0.0,
        'width': 1.0,
        'height': 1.0,
        'format': 'png',
      });
      final out = _decodeResult(result);
      final pixel = out.getPixel(0, 1);
      expect(pixel.r, 255);
      expect(pixel.g, 0);
    });

    test('裁切框越界会被夹回图片内', () {
      final result = exportEditedImage(<String, Object?>{
        'bytes': _sourceBytes(),
        'left': 0.8,
        'top': 0.0,
        'width': 0.8,
        'height': 1.0,
        'format': 'png',
      });
      final out = _decodeResult(result);
      expect(out.width, greaterThan(0));
      expect(out.height, 2);
    });

    test('JPEG 输出也带上正确尺寸', () {
      final result = exportEditedImage(<String, Object?>{
        'bytes': _sourceBytes(),
        'left': 0.0,
        'top': 0.0,
        'width': 1.0,
        'height': 1.0,
        'format': 'jpg',
      });
      final out = _decodeResult(result);
      expect(out.width, 4);
      expect(out.height, 2);
    });
  });
}
