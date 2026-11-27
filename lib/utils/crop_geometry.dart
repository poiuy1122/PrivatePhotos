// 裁切框几何：把「手指拖了多少」换算成新的裁切框，全部是纯函数。
//
// 位置：图片编辑页 / 视频编辑页共用，裁切框的拖拽、缩放、比例锁定都在
// 这里算；页面只负责把结果画出来。测试见 test/crop_geometry_test.dart。
//
// 约定：
// * [crop]、[bounds]、[delta] 用同一套坐标（编辑页里是屏幕逻辑像素）；
// * [aspectRatio] 是目标像素宽高比（宽 / 高）；锁定后裁切框始终保持这个比例；
// * 所有结果都被夹在 [bounds] 内，并尽量保证不小于最小边长。
//
// 取舍：不做「旋转角不为 90° 的裁切框」——图片编辑器只做 90° 旋转，
// 预览与导出都会先把像素转正，因此裁切框始终是轴对齐矩形，数学上简单、
// 也更容易在导出时无损映射回原图。

import 'dart:math' as math;
import 'dart:ui';

/// 裁切框上可以拖动的位置。
///
/// 四个角、四条边和框内部；`move` 表示整框平移。
enum CropHandle {
  topLeft,
  top,
  topRight,
  right,
  bottomRight,
  bottom,
  bottomLeft,
  left,
  move;

  /// 这个位置是否在拖左边缘（决定哪条边跟着手指走）
  bool get movesLeft => this == topLeft || this == left || this == bottomLeft;

  /// 这个位置是否在拖右边缘
  bool get movesRight =>
      this == topRight || this == right || this == bottomRight;

  /// 这个位置是否在拖上边缘
  bool get movesTop => this == topLeft || this == top || this == topRight;

  /// 这个位置是否在拖下边缘
  bool get movesBottom =>
      this == bottomLeft || this == bottom || this == bottomRight;

  /// 是否是四个角（角在锁定比例时按对角线缩放）
  bool get isCorner =>
      this == topLeft ||
      this == topRight ||
      this == bottomLeft ||
      this == bottomRight;
}

/// 点中裁切框的哪个部位；点在框外返回 null。
///
/// 角优先于边：裁切框很小时角和边会重叠，先判角才能把角拖出去。
/// [radius] 是命中半径，默认 28：比视觉上的把手大一圈，方便手指按住。
CropHandle? hitTestCrop(Rect crop, Offset point, {double radius = 28}) {
  // 角：按到角点的直线距离判定，允许稍微超出框外。
  final corners = <(CropHandle, Offset)>[
    (CropHandle.topLeft, crop.topLeft),
    (CropHandle.topRight, crop.topRight),
    (CropHandle.bottomLeft, crop.bottomLeft),
    (CropHandle.bottomRight, crop.bottomRight),
  ];
  for (final (handle, corner) in corners) {
    if ((point - corner).distance <= radius) return handle;
  }

  // 边：手指落在边的中段（y 在框内、离边不超过 radius）也算命中。
  // 用「到边的距离」而不是只判中点，否则长边的中间很大一片都抓不住。
  final withinX =
      point.dx >= crop.left - radius && point.dx <= crop.right + radius;
  final withinY =
      point.dy >= crop.top - radius && point.dy <= crop.bottom + radius;
  if (withinX && (point.dy - crop.top).abs() <= radius) return CropHandle.top;
  if (withinX && (point.dy - crop.bottom).abs() <= radius) {
    return CropHandle.bottom;
  }
  if (withinY && (point.dx - crop.left).abs() <= radius) return CropHandle.left;
  if (withinY && (point.dx - crop.right).abs() <= radius) {
    return CropHandle.right;
  }

  // 框内部：平移。
  if (crop.contains(point)) return CropHandle.move;
  return null;
}

/// 在 [bounds] 里取一个尽量大、符合 [aspectRatio] 的矩形。
///
/// [aspectRatio] 为 null / 非正时直接返回整个 [bounds]（自由裁切）。
/// [center] 用于「切换比例时尽量留在原来的视野中心」；默认用 bounds 中心。
Rect centeredCropRect(Rect bounds, double? aspectRatio, {Offset? center}) {
  if (bounds.isEmpty) return bounds;
  if (aspectRatio == null || aspectRatio <= 0) return bounds;

  var width = bounds.width;
  var height = width / aspectRatio;
  if (height > bounds.height) {
    height = bounds.height;
    width = height * aspectRatio;
  }

  final focal = center ?? bounds.center;
  var left = focal.dx - width / 2;
  var top = focal.dy - height / 2;
  // 中心贴边时矩形会被推出 bounds，平移回可见范围。
  left = _safeClamp(left, bounds.left, bounds.right - width);
  top = _safeClamp(top, bounds.top, bounds.bottom - height);
  return Rect.fromLTWH(left, top, width, height);
}

/// 平移裁切框：整框跟着位移走，但不许露出 [bounds]。
Rect moveCropRect(Rect crop, Offset delta, Rect bounds) {
  if (crop.isEmpty || bounds.isEmpty) return crop;
  final maxDx = bounds.width - crop.width;
  final maxDy = bounds.height - crop.height;
  final dx = _safeClamp(
    delta.dx,
    -crop.left + bounds.left,
    maxDx + bounds.left - crop.left,
  );
  final dy = _safeClamp(
    delta.dy,
    -crop.top + bounds.top,
    maxDy + bounds.top - crop.top,
  );
  return crop.shift(Offset(dx, dy));
}

/// 按拖动的把手调整裁切框。
///
/// * [handle] 为 [CropHandle.move] 时只平移；
/// * [aspectRatio] 非空时始终保持比例，角按对角线缩放、边以对边/中心为锚点；
/// * [minWidth] / [minHeight] 是屏幕上的最小边长（默认 48dp），防止缩成一条线；
/// * 结果保证落在 [bounds] 内。
Rect resizeCropRect({
  required Rect crop,
  required CropHandle handle,
  required Offset delta,
  required Rect bounds,
  double? aspectRatio,
  double minWidth = 48,
  double minHeight = 48,
}) {
  if (crop.isEmpty || bounds.isEmpty) return crop;
  if (handle == CropHandle.move) return moveCropRect(crop, delta, bounds);
  if (aspectRatio == null || aspectRatio <= 0) {
    return _resizeFree(crop, handle, delta, bounds, minWidth, minHeight);
  }
  return _resizeLocked(
    crop: crop,
    handle: handle,
    delta: delta,
    bounds: bounds,
    aspect: aspectRatio,
    minWidth: minWidth,
    minHeight: minHeight,
  );
}

/// 自由比例：只动被拖到的那条边，其余边不动。
Rect _resizeFree(
  Rect crop,
  CropHandle handle,
  Offset delta,
  Rect bounds,
  double minWidth,
  double minHeight,
) {
  var left = crop.left;
  var top = crop.top;
  var right = crop.right;
  var bottom = crop.bottom;

  final maxWidth = bounds.width;
  final maxHeight = bounds.height;
  final minW = math.min(minWidth, maxWidth);
  final minH = math.min(minHeight, maxHeight);

  if (handle.movesLeft) {
    left = _safeClamp(left + delta.dx, bounds.left, right - minW);
  }
  if (handle.movesRight) {
    right = _safeClamp(right + delta.dx, left + minW, bounds.right);
  }
  if (handle.movesTop) {
    top = _safeClamp(top + delta.dy, bounds.top, bottom - minH);
  }
  if (handle.movesBottom) {
    bottom = _safeClamp(bottom + delta.dy, top + minH, bounds.bottom);
  }

  return _clampToBounds(Rect.fromLTRB(left, top, right, bottom), bounds);
}

/// 锁定比例：先确定一个方向的尺寸，另一个方向按比例推出来。
///
/// 角：以对角为锚点，按手指移动更大的那个轴决定新尺寸，再受 bounds、
/// 最小尺寸与比例三者共同限制。
/// 边：以对边为锚点，另一个方向以原中心对称扩张。
Rect _resizeLocked({
  required Rect crop,
  required CropHandle handle,
  required Offset delta,
  required Rect bounds,
  required double aspect,
  required double minWidth,
  required double minHeight,
}) {
  final maxWidthAll = bounds.width;
  final maxHeightAll = bounds.height;
  final minW = math.min(minWidth, maxWidthAll);
  final minH = math.min(minHeight, maxHeightAll);

  if (handle.isCorner) {
    final anchor = switch (handle) {
      CropHandle.topLeft => crop.bottomRight,
      CropHandle.topRight => crop.bottomLeft,
      CropHandle.bottomLeft => crop.topRight,
      _ => crop.topLeft,
    };
    final dragged = switch (handle) {
      CropHandle.topLeft => crop.topLeft,
      CropHandle.topRight => crop.topRight,
      CropHandle.bottomLeft => crop.bottomLeft,
      _ => crop.bottomRight,
    };
    final pointer = dragged + delta;
    final maxWidth = anchor.dx > dragged.dx
        ? anchor.dx - bounds.left
        : bounds.right - anchor.dx;
    final maxHeight = anchor.dy > dragged.dy
        ? anchor.dy - bounds.top
        : bounds.bottom - anchor.dy;

    // 手指主要沿哪个轴移动，就以哪个轴为准；否则斜拖时会「拽不动」。
    final desiredWidth = delta.dx.abs() >= delta.dy.abs()
        ? (pointer.dx - anchor.dx).abs()
        : (pointer.dy - anchor.dy).abs() * aspect;
    final width = _fitAspectWidth(
      desiredWidth,
      aspect: aspect,
      minWidth: minW,
      minHeight: minH,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
    final height = width / aspect;
    final left = anchor.dx > dragged.dx ? anchor.dx - width : anchor.dx;
    final top = anchor.dy > dragged.dy ? anchor.dy - height : anchor.dy;
    return _clampToBounds(Rect.fromLTWH(left, top, width, height), bounds);
  }

  if (handle == CropHandle.left || handle == CropHandle.right) {
    final anchorX = handle == CropHandle.left ? crop.right : crop.left;
    // 边的中点决定另一个轴的中心，扩张时上下对称。
    final centerY = crop.center.dy;
    final maxHeight =
        2.0 * math.min(centerY - bounds.top, bounds.bottom - centerY);
    final maxWidth = handle == CropHandle.left
        ? anchorX - bounds.left
        : bounds.right - anchorX;
    final draggedX = handle == CropHandle.left ? crop.left : crop.right;
    final width = _fitAspectWidth(
      (draggedX + delta.dx - anchorX).abs(),
      aspect: aspect,
      minWidth: minW,
      minHeight: minH,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
    final height = width / aspect;
    final left = handle == CropHandle.left ? anchorX - width : anchorX;
    return _clampToBounds(
      Rect.fromLTWH(left, centerY - height / 2, width, height),
      bounds,
    );
  }

  // 上 / 下边：左右对称扩张，锚点是对边。
  final anchorY = handle == CropHandle.top ? crop.bottom : crop.top;
  final centerX = crop.center.dx;
  final maxWidth =
      2.0 * math.min(centerX - bounds.left, bounds.right - centerX);
  final maxHeight = handle == CropHandle.top
      ? anchorY - bounds.top
      : bounds.bottom - anchorY;
  final draggedY = handle == CropHandle.top ? crop.top : crop.bottom;
  final desiredHeight = (draggedY + delta.dy - anchorY).abs();
  final width = _fitAspectWidth(
    desiredHeight * aspect,
    aspect: aspect,
    minWidth: minW,
    minHeight: minH,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
  );
  final height = width / aspect;
  final top = handle == CropHandle.top ? anchorY - height : anchorY;
  return _clampToBounds(
    Rect.fromLTWH(centerX - width / 2, top, width, height),
    bounds,
  );
}

/// 在「比例、最小尺寸、可用空间」三重限制下求宽度。
///
/// 可用空间本身比最小尺寸还小时，优先保证不出界：宁可小于 min，也不能
/// 让裁切框越出图片（否则导出时会出现黑边）。
double _fitAspectWidth(
  double desiredWidth, {
  required double aspect,
  required double minWidth,
  required double minHeight,
  required double maxWidth,
  required double maxHeight,
}) {
  final limit = math.min(maxWidth, maxHeight * aspect);
  if (limit <= 0) return 0;
  var width = desiredWidth;
  if (!width.isFinite || width > limit) width = limit;
  final minAllowed = math.min(limit, math.max(minWidth, minHeight * aspect));
  if (width < minAllowed) width = minAllowed;
  return width;
}

/// 把矩形夹回 bounds：先平移，再把越界的右/下边缩回来。
Rect _clampToBounds(Rect rect, Rect bounds) {
  var left = _safeClamp(rect.left, bounds.left, bounds.right);
  var top = _safeClamp(rect.top, bounds.top, bounds.bottom);
  var right = _safeClamp(rect.right, left, bounds.right);
  var bottom = _safeClamp(rect.bottom, top, bounds.bottom);
  // 右/下边先夹到 left/top，可能出现零宽；上一行已保证 right >= left。
  if (right < left) right = left;
  if (bottom < top) bottom = top;
  left = _safeClamp(left, bounds.left, bounds.right);
  top = _safeClamp(top, bounds.top, bounds.bottom);
  return Rect.fromLTRB(left, top, right, bottom);
}

/// clamp 的兜底版本：下界大于上界时返回下界，避免 Rect/数值断言崩溃。
double _safeClamp(double value, double lower, double upper) {
  if (upper < lower) return lower;
  return value.clamp(lower, upper);
}

/// 裁切框是否等于整张图（用于判断「有没有真的裁」）。
bool isFullCrop(Rect crop, {double tolerance = 0.001}) {
  return (crop.left - 0).abs() <= tolerance &&
      (crop.top - 0).abs() <= tolerance &&
      (crop.right - 1).abs() <= tolerance &&
      (crop.bottom - 1).abs() <= tolerance;
}
