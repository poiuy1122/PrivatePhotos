// 照片舞台：查看器里单张图片的显示层（双指/双击缩放 + 拖动 + 单击切显隐）。
//
// 由 lib/pages/viewer_page.dart 的 PageView 按条目创建；图片文件通过
// GalleryRepository.fileOf 定位，这里只做展示，不改动任何数据。
//
// 设计取舍：不用 GestureDetector 的缩放回调，而是在外层 Listener 里用
// PinchTracker 直接数手指——这样第二根手指一落下就能置位全局
// kPinchLock，把外层 PageView 的翻页立刻掐掉，缩放永远优先于翻页。
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/media_item.dart';
import '../../services/gallery_repository.dart';
import '../../utils/app_state.dart';
import '../../utils/pinch.dart';
import '../../utils/viewer_zoom.dart';
import 'viewer_chrome.dart';
import 'viewer_image.dart';

/// 单张图片的舞台：InteractiveViewer 负责缩放/平移，外层接原始指针。
///
/// 只负责「把文件显示出来」；收藏、删除、导出等操作都在顶栏
/// [ViewerTopBar] 里，由 viewer_page 处理。
class PhotoStage extends StatefulWidget {
  const PhotoStage({
    super.key,
    // 要显示的那条媒体记录（图片）
    required this.item,
    required this.onToggleChrome,
  });

  /// 当前条目；换页时由父级 PageView 重建，这里不缓存文件
  final MediaItem item;

  /// 单击画面：切换顶部/底部控制条的显示
  final VoidCallback onToggleChrome;

  @override
  State<PhotoStage> createState() => _PhotoStageState();
}

/// 照片舞台的状态：持有一个缩放矩阵控制器与双指跟踪器。
class _PhotoStageState extends State<PhotoStage> {
  /// 缩放/平移矩阵，交给 InteractiveViewer 复用；随 State 一起重建
  final TransformationController _transform = TransformationController();

  /// 原始指针级的双指计数（见 utils/pinch.dart），只用来判定「现在是不是
  /// 双指」；真正的缩放计算仍由 InteractiveViewer 完成
  final PinchTracker _pinch = PinchTracker();

  /// 双指手势一旦开始，要等所有手指都抬起才解锁：
  /// 松开一根手指后另一根继续拖动，也不会被当成翻页/滚动，避免两种操作联动。
  bool _pinchEngaged = false;

  /// 双击落点（相对舞台左上角）：放大后要保持这个点不动。
  Offset _doubleTapPosition = Offset.zero;

  /// 双击落点以第二下按下的位置为准；此时还没抬手，之后的放大不会偏。
  void _onDoubleTapDown(TapDownDetails details) {
    _doubleTapPosition = details.localPosition;
  }

  /// 双击切换放大：已放大就恢复原始比例，否则以落点为锚点放大。
  void _onDoubleTap() {
    if (isViewerZoomed(_transform.value)) {
      _transform.value = Matrix4.identity();
      return;
    }
    _transform.value = doubleTapZoomMatrix(_doubleTapPosition);
  }

  /// 所有手指都抬起后释放全局双指锁。
  ///
  /// 必须等全部抬起：只剩一根手指时 InteractiveViewer 还在平移，
  /// 此时若解锁，外层 PageView 会立刻把这次拖动当成翻页。
  void _releasePinch() {
    if (_pinch.pointerCount > 0) return; // 还有手指在屏幕上
    if (!_pinchEngaged) return;
    _pinchEngaged = false;
    releasePinchLock();
  }

  @override
  void dispose() {
    // TransformationController 是 ChangeNotifier，随 State 一起释放，
    // 免得 InteractiveViewer 已销毁、监听还挂着
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final repo = context.read<GalleryRepository>();
    final file = repo.fileOf(widget.item);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // 按「逻辑宽 × dpr」解码，避免原始大图整张进内存：
    // 上限 3200 防止长截图/超广角照片把 decoded bitmap 撑爆（OOM），
    // 下限 600 保证小窗或分屏时也不至于糊。
    final width = (MediaQuery.sizeOf(context).width * dpr).clamp(600, 3200);

    // 用 Listener 而不是 GestureDetector 接指针：要在手势竞技场之前
    // 数手指，第二根落下时立刻上锁，抢在 PageView 识别横滑之前。
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        _pinch.down(event);
        if (_pinch.active) {
          _pinchEngaged = true;
          holdPinchLock();
        }
      },
      onPointerUp: (event) {
        _pinch.up(event.pointer);
        _releasePinch();
      },
      onPointerCancel: (event) {
        _pinch.up(event.pointer);
        _releasePinch();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // 单击落到这里切换控制条；双指缩放由 InteractiveViewer 自己消费。
        // 同时注册双击后，单击会等双击窗口结束才触发（缓冲），双击只做
        // 放大、不会先闪一下信息栏。
        onTap: widget.onToggleChrome,
        onDoubleTapDown: _onDoubleTapDown,
        onDoubleTap: _onDoubleTap,
        child: InteractiveViewer(
          transformationController: _transform,
          // 1 倍就是“适应屏幕”，不允许缩得比屏幕还小；
          // 6 倍是看清细节与保持拖动精度的折中
          minScale: 1,
          maxScale: 6,
          // ViewerImage 先用网格缓存的小图垫底、再淡入大图：
          // 第一次打开大图时不用盯着黑屏等解码。
          child: ViewerImage(
            file: file,
            width: width.round(),
            fit: BoxFit.contain,
            errorBuilder: (context, error, stack) =>
                StageError(message: s.viewerPhotoOpenFailed),
          ),
        ),
      ),
    );
  }
}
