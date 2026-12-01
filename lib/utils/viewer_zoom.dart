// 查看器双击缩放的共用几何。
//
// 图片舞台、项目束（竖向流 / 横向单张）都用同一套倍率与锚点公式，
// 双击落在哪里就放大哪里，再次双击回到 1 倍。
import 'package:material_ui/material_ui.dart';

/// 双击放大的目标倍率；已有放大（>1）时双击恢复原始比例。
const double kDoubleTapZoomScale = 2.5;

/// 是否已经处于放大状态。
///
/// 1.01 的余量用来容掉捏合手势留下的浮点误差，避免双击后回到 1 倍
/// 却因为 1.0000001 又被判成「已放大」。
bool isViewerZoomed(Matrix4 matrix) => matrix.getMaxScaleOnAxis() > 1.01;

/// 构造「以 [focalPoint] 为锚点放大 [scale] 倍」的矩阵。
///
/// 推导：锚点 p 在变换后要保持不动，即 s·p + t = p，所以平移量
/// t = -(s-1)·p。级联顺序 translate → scale 得到 T·S，作用在 p 上
/// 正好还原。
Matrix4 doubleTapZoomMatrix(
  Offset focalPoint, {
  double scale = kDoubleTapZoomScale,
}) {
  return Matrix4.identity()
    ..translateByDouble(
      -focalPoint.dx * (scale - 1),
      -focalPoint.dy * (scale - 1),
      0,
      1,
    )
    ..scaleByDouble(scale, scale, 1, 1);
}
