// 裁切框覆盖层：暗化框外、画九宫格与把手，并把手势换算成归一化裁切框。
//
// 位置：图片编辑页 / 视频编辑页共用。页面只保存归一化裁切框（0..1），
// 这里负责把它铺到图片实际显示区域 [imageRect] 上；尺寸变化、旋转屏幕
// 都不会丢失裁切比例。
//
// 交互取舍：
// * 用 GestureDetector 的 pan，而不是多指缩放——裁切框需要精确拖角，
//   双指缩放容易和系统手势打架；
// * 命中半径比视觉把手大，手指按住角附近就能拖，不必精确点在白线上；
// * 左上/右上/左下/右下四个角 + 四条边中段都可拖，中间区域整框平移。
import 'package:material_ui/material_ui.dart';

import '../../utils/crop_geometry.dart';

/// 裁切框覆盖层。
///
/// [crop] 是归一化矩形（相对整张图片，0..1）；[imageRect] 是图片在当前
/// 坐标系里的实际绘制区域；[targetAspect] 是锁定的像素宽高比（宽 / 高），
/// null 表示自由裁切。
class CropOverlay extends StatefulWidget {
  const CropOverlay({
    super.key,
    required this.crop,
    required this.imageRect,
    required this.targetAspect,
    required this.onChanged,
  });

  /// 当前裁切框（归一化，0..1）
  final Rect crop;

  /// 图片实际显示矩形，与覆盖层用同一套坐标
  final Rect imageRect;

  /// 锁定比例（宽 / 高）；null 表示自由
  final double? targetAspect;

  /// 用户拖动时回调新的归一化裁切框
  final ValueChanged<Rect> onChanged;

  @override
  State<CropOverlay> createState() => _CropOverlayState();
}

class _CropOverlayState extends State<CropOverlay> {
  /// 拖动过程中的实时裁切框；抬手后清空，交还给页面
  Rect? _liveCrop;

  /// 本次拖动抓到的部位
  CropHandle? _handle;

  /// 按下瞬间的裁切框。更新时用它 + 累计位移重算，
  /// 避免把每一帧的增量反复叠加到已经夹过的结果上产生漂移。
  Rect _startCrop = Rect.zero;

  /// 从按下到现在的累计位移（屏幕坐标）
  Offset _dragDelta = Offset.zero;

  bool get _dragging => _handle != null;

  /// 正在显示的裁切框：拖动中用本地值，否则用页面的值
  Rect get _effectiveCrop => _liveCrop ?? widget.crop;

  /// 归一化裁切框 → 屏幕矩形
  Rect get _screenCrop {
    final crop = _effectiveCrop;
    final rect = widget.imageRect;
    return Rect.fromLTRB(
      rect.left + crop.left * rect.width,
      rect.top + crop.top * rect.height,
      rect.left + crop.right * rect.width,
      rect.top + crop.bottom * rect.height,
    );
  }

  @override
  void didUpdateWidget(covariant CropOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 页面从外部改了裁切框（切比例、重置、旋转）：拖动中的手势继续用
    // 自己的实时值，否则直接跟随页面。
    if (!_dragging && oldWidget.crop != widget.crop) {
      _liveCrop = null;
    }
  }

  void _onPanStart(DragStartDetails details) {
    if (widget.imageRect.isEmpty) return;
    final handle = hitTestCrop(_screenCrop, details.localPosition, radius: 30);
    if (handle == null) return;
    setState(() {
      _handle = handle;
      _startCrop = _effectiveCrop;
      _dragDelta = Offset.zero;
      _liveCrop = _startCrop;
    });
  }

  void _onPanUpdate(DragUpdateDetails details) {
    final handle = _handle;
    final imageRect = widget.imageRect;
    if (handle == null || imageRect.isEmpty) return;

    _dragDelta += details.delta;
    // 屏幕位移换成「整张图的百分比」；这样页面不用知道当前图片多大，
    // 保存时也能直接按归一化矩形裁像素。
    final normalizedDelta = Offset(
      _dragDelta.dx / imageRect.width,
      _dragDelta.dy / imageRect.height,
    );
    const bounds = Rect.fromLTWH(0, 0, 1, 1);
    final normalizedAspect = widget.targetAspect == null
        ? null
        : widget.targetAspect! / (imageRect.width / imageRect.height);
    final next = resizeCropRect(
      crop: _startCrop,
      handle: handle,
      delta: normalizedDelta,
      bounds: bounds,
      aspectRatio: normalizedAspect,
      // 最小 44 逻辑像素：再小手指就捏不住了；换算成归一化尺寸随窗口变化。
      minWidth: 44 / imageRect.width,
      minHeight: 44 / imageRect.height,
    );
    setState(() => _liveCrop = next);
    widget.onChanged(next);
  }

  void _endPan() {
    if (!_dragging && _liveCrop == null) return;
    setState(() {
      _handle = null;
      _liveCrop = null;
      _dragDelta = Offset.zero;
    });
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: _onPanStart,
      onPanUpdate: _onPanUpdate,
      onPanEnd: (_) => _endPan(),
      onPanCancel: _endPan,
      child: CustomPaint(
        painter: _CropPainter(crop: _screenCrop),
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// 画暗化层、白色边框、九宫格与把手。
class _CropPainter extends CustomPainter {
  const _CropPainter({required this.crop});

  /// 裁切框（屏幕坐标）
  final Rect crop;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || crop.isEmpty) return;
    final rect = Offset.zero & size;
    final cropRect = crop.intersect(rect);
    if (cropRect.isEmpty) return;

    // 框外暗化：画一块铺满、挖掉裁切框的路径。
    // 用 evenOdd 而不是画四条矩形，四个角上不会重叠出更深的色块。
    final scrim = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect)
      ..addRect(cropRect);
    canvas.drawPath(
      scrim,
      Paint()..color = Colors.black.withValues(alpha: 0.58),
    );

    // 边框先画一层黑底，再画白线：亮色照片上也能看清边界。
    final shadow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..color = Colors.black.withValues(alpha: 0.45);
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = Colors.white;
    canvas.drawRect(cropRect, shadow);
    canvas.drawRect(cropRect, border);

    // 三分线：帮助判断构图，不喧宾夺主。
    final grid = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.white.withValues(alpha: 0.55);
    for (var i = 1; i <= 2; i++) {
      final x = cropRect.left + cropRect.width * i / 3;
      final y = cropRect.top + cropRect.height * i / 3;
      canvas.drawLine(
        Offset(x, cropRect.top),
        Offset(x, cropRect.bottom),
        grid,
      );
      canvas.drawLine(
        Offset(cropRect.left, y),
        Offset(cropRect.right, y),
        grid,
      );
    }

    // 把手：四个角画 L 形，四边中点画短条。先黑后白，保证对比度。
    final handleShadow = Paint()
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..color = Colors.black.withValues(alpha: 0.4);
    final handlePaint = Paint()
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round
      ..color = Colors.white;
    // 角的臂长随框缩小，但不少于 12、不超过 20。
    final arm = (cropRect.shortestSide * 0.16).clamp(12.0, 20.0);

    void line(Offset a, Offset b) {
      canvas.drawLine(a, b, handleShadow);
      canvas.drawLine(a, b, handlePaint);
    }

    // 左上
    line(cropRect.topLeft, cropRect.topLeft + Offset(arm, 0));
    line(cropRect.topLeft, cropRect.topLeft + Offset(0, arm));
    // 右上
    line(cropRect.topRight, cropRect.topRight + Offset(-arm, 0));
    line(cropRect.topRight, cropRect.topRight + Offset(0, arm));
    // 左下
    line(cropRect.bottomLeft, cropRect.bottomLeft + Offset(arm, 0));
    line(cropRect.bottomLeft, cropRect.bottomLeft + Offset(0, -arm));
    // 右下
    line(cropRect.bottomRight, cropRect.bottomRight + Offset(-arm, 0));
    line(cropRect.bottomRight, cropRect.bottomRight + Offset(0, -arm));

    // 边中点：短条方向沿边，方便一眼看出「这里也能拖」。
    final edgeArm = (cropRect.shortestSide * 0.10).clamp(7.0, 12.0);
    final topMid = Offset(cropRect.center.dx, cropRect.top);
    final bottomMid = Offset(cropRect.center.dx, cropRect.bottom);
    final leftMid = Offset(cropRect.left, cropRect.center.dy);
    final rightMid = Offset(cropRect.right, cropRect.center.dy);
    line(topMid + Offset(-edgeArm, 0), topMid + Offset(edgeArm, 0));
    line(bottomMid + Offset(-edgeArm, 0), bottomMid + Offset(edgeArm, 0));
    line(leftMid + Offset(0, -edgeArm), leftMid + Offset(0, edgeArm));
    line(rightMid + Offset(0, -edgeArm), rightMid + Offset(0, edgeArm));
  }

  @override
  bool shouldRepaint(covariant _CropPainter oldDelegate) {
    return oldDelegate.crop != crop;
  }
}
