// 裁切框几何的单元测试：比例、边界、最小尺寸与命中区域。
//
// 这些函数是编辑页唯一「可以静默算错」的地方：算错不会抛异常，只会让
// 导出时裁掉不该裁的内容。因此用纯函数 + 固定矩形把边界情况钉死。
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/utils/crop_geometry.dart';

void main() {
  group('hitTestCrop', () {
    const crop = Rect.fromLTWH(50, 50, 100, 100);

    test('角、边、内部与外部各自命中正确部位', () {
      expect(hitTestCrop(crop, const Offset(50, 50)), CropHandle.topLeft);
      expect(hitTestCrop(crop, const Offset(150, 50)), CropHandle.topRight);
      expect(hitTestCrop(crop, const Offset(50, 150)), CropHandle.bottomLeft);
      expect(hitTestCrop(crop, const Offset(150, 150)), CropHandle.bottomRight);
      expect(hitTestCrop(crop, const Offset(100, 50)), CropHandle.top);
      expect(hitTestCrop(crop, const Offset(100, 150)), CropHandle.bottom);
      expect(hitTestCrop(crop, const Offset(50, 100)), CropHandle.left);
      expect(hitTestCrop(crop, const Offset(150, 100)), CropHandle.right);
      expect(hitTestCrop(crop, const Offset(100, 100)), CropHandle.move);
      expect(hitTestCrop(crop, const Offset(300, 300)), isNull);
    });

    test('命中半径允许手指落在把手外侧一点', () {
      expect(
        hitTestCrop(crop, const Offset(32, 32), radius: 28),
        CropHandle.topLeft,
      );
      expect(
        hitTestCrop(crop, const Offset(20, 20), radius: 28),
        isNull,
      );
    });
  });

  group('centeredCropRect', () {
    const bounds = Rect.fromLTWH(0, 0, 200, 100);

    test('自由比例返回整块区域', () {
      expect(centeredCropRect(bounds, null), bounds);
    });

    test('1:1 在 2:1 的区域内取最大正方形并居中', () {
      final crop = centeredCropRect(bounds, 1);
      expect(crop.width, closeTo(100, 0.001));
      expect(crop.height, closeTo(100, 0.001));
      expect(crop.center, bounds.center);
    });

    test('2:1 铺满整个区域', () {
      expect(centeredCropRect(bounds, 2), bounds);
    });

    test('高瘦比例受高度限制并居中', () {
      final crop = centeredCropRect(bounds, 0.5);
      expect(crop.width, closeTo(50, 0.001));
      expect(crop.height, closeTo(100, 0.001));
      expect(crop.center, bounds.center);
    });

    test('偏心中心会被夹回边界内', () {
      final crop = centeredCropRect(
        bounds,
        1,
        center: const Offset(0, 0),
      );
      expect(crop.left, greaterThanOrEqualTo(bounds.left - 0.001));
      expect(crop.top, greaterThanOrEqualTo(bounds.top - 0.001));
      expect(crop.right, lessThanOrEqualTo(bounds.right + 0.001));
      expect(crop.bottom, lessThanOrEqualTo(bounds.bottom + 0.001));
      expect(crop.width, closeTo(crop.height, 0.001));
    });
  });

  group('moveCropRect', () {
    const bounds = Rect.fromLTWH(0, 0, 200, 200);
    const crop = Rect.fromLTWH(50, 50, 100, 100);

    test('在边界内平移', () {
      expect(
        moveCropRect(crop, const Offset(20, 10), bounds),
        const Rect.fromLTWH(70, 60, 100, 100),
      );
    });

    test('左上越界会被夹住', () {
      expect(
        moveCropRect(crop, const Offset(-100, -100), bounds),
        const Rect.fromLTWH(0, 0, 100, 100),
      );
    });

    test('右下越界会被夹住', () {
      expect(
        moveCropRect(crop, const Offset(100, 100), bounds),
        const Rect.fromLTWH(100, 100, 100, 100),
      );
    });
  });

  group('resizeCropRect - 自由比例', () {
    const bounds = Rect.fromLTWH(0, 0, 200, 200);
    const crop = Rect.fromLTWH(50, 50, 100, 100);

    test('拖右下角同时改变宽高', () {
      final next = resizeCropRect(
        crop: crop,
        handle: CropHandle.bottomRight,
        delta: const Offset(20, 30),
        bounds: bounds,
      );
      expect(next, const Rect.fromLTRB(50, 50, 170, 180));
    });

    test('拖左上角不会越过右下角', () {
      final next = resizeCropRect(
        crop: crop,
        handle: CropHandle.topLeft,
        delta: const Offset(1000, 1000),
        bounds: bounds,
        minWidth: 40,
        minHeight: 40,
      );
      expect(next.width, greaterThanOrEqualTo(40));
      expect(next.height, greaterThanOrEqualTo(40));
      expect(next.right, closeTo(150, 0.001));
      expect(next.bottom, closeTo(150, 0.001));
    });

    test('拖边只改一个方向', () {
      final next = resizeCropRect(
        crop: crop,
        handle: CropHandle.right,
        delta: const Offset(30, 20),
        bounds: bounds,
      );
      expect(next.top, crop.top);
      expect(next.bottom, crop.bottom);
      expect(next.right, closeTo(180, 0.001));
    });
  });

  group('resizeCropRect - 锁定比例', () {
    const bounds = Rect.fromLTWH(0, 0, 200, 200);
    const crop = Rect.fromLTWH(50, 50, 100, 100);

    test('拖右下角保持 2:1', () {
      final next = resizeCropRect(
        crop: crop,
        handle: CropHandle.bottomRight,
        delta: const Offset(20, 0),
        bounds: bounds,
        aspectRatio: 2,
      );
      expect(next.width / next.height, closeTo(2, 0.001));
      expect(next.left, closeTo(50, 0.001));
      expect(next.top, closeTo(50, 0.001));
      expect(next.width, closeTo(120, 0.001));
    });

    test('锁比例时拖角越界仍停在边界内', () {
      final next = resizeCropRect(
        crop: crop,
        handle: CropHandle.bottomRight,
        delta: const Offset(1000, 1000),
        bounds: bounds,
        aspectRatio: 2,
      );
      expect(next.width / next.height, closeTo(2, 0.001));
      expect(next.right, lessThanOrEqualTo(bounds.right + 0.001));
      expect(next.bottom, lessThanOrEqualTo(bounds.bottom + 0.001));
    });

    test('拖右边以对边为锚点，垂直居中扩张', () {
      final next = resizeCropRect(
        crop: crop,
        handle: CropHandle.right,
        delta: const Offset(20, 0),
        bounds: bounds,
        aspectRatio: 1,
      );
      expect(next.width, closeTo(120, 0.001));
      expect(next.height, closeTo(120, 0.001));
      expect(next.center.dy, closeTo(crop.center.dy, 0.001));
    });

    test('拖上边保持比例且不越界', () {
      final next = resizeCropRect(
        crop: crop,
        handle: CropHandle.top,
        delta: const Offset(0, -30),
        bounds: bounds,
        aspectRatio: 2,
      );
      expect(next.width / next.height, closeTo(2, 0.001));
      expect(next.top, greaterThanOrEqualTo(bounds.top - 0.001));
      expect(next.bottom, lessThanOrEqualTo(bounds.bottom + 0.001));
    });
  });

  group('isFullCrop', () {
    test('整图与带微小误差的整图都算未裁切', () {
      expect(isFullCrop(const Rect.fromLTWH(0, 0, 1, 1)), isTrue);
      expect(
        isFullCrop(const Rect.fromLTWH(0.0002, 0, 0.9997, 1)),
        isTrue,
      );
      expect(isFullCrop(const Rect.fromLTWH(0.1, 0, 0.9, 1)), isFalse);
    });
  });
}
