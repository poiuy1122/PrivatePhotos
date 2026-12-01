// 系统相册的底部弹出层入口：在弹层里浏览系统相册，选中后直接走导入流程。
//
// 由图片页 / 相册内页的「从系统相册导入」入口调用 showSystemGallerySheet，
// 内部复用整页的 SystemGalleryPage（embedded = true）。
//
// 取舍：用弹层而不是整页跳转，导入上下文不丢、体感更轻；enableDrag 关掉
// 是因为页面内有双指捏合缩放，下滑手势会误触把弹层拖走。
import 'package:material_ui/material_ui.dart';

import '../pages/system_gallery_page.dart';

/// 以底部弹出层的方式浏览系统相册，选中后直接导入。
///
/// 相比整页导航，弹出层更轻，导入完成后自动关闭。
///
/// [presetAlbumId] 指定打开时定位的系统相册；为 null 时停在全部照片。
/// [targetBundleId] 指定导入目标项目束：选完后直接导入并加入该束，
/// 不再弹「选相册」选项。
Future<void> showSystemGallerySheet(
  BuildContext context, {
  String? presetAlbumId,
  String? targetBundleId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    // 允许弹层超过默认的半屏高度（下面固定占 94%）
    isScrollControlled: true,
    // 弹层本身不跟随下滑手势：双指捏合时不会被顺手拖走/关掉，
    // 关闭统一走右上角的收起按钮。
    enableDrag: false,
    // 避开刘海与底部手势条
    useSafeArea: true,
    // 透明底：圆角由内部容器自己画，系统底板不露方角
    backgroundColor: Colors.transparent,
    // 45% 遮罩：看得清背后页面，又分得清前后层
    barrierColor: Colors.black.withValues(alpha: 0.45),
    builder: (sheetContext) {
      final scheme = Theme.of(sheetContext).colorScheme;
      return FractionallySizedBox(
        // 占 94% 屏高：顶部留一条缝，仍看得出是盖在页面上的弹层
        heightFactor: 0.94,
        child: Container(
          decoration: BoxDecoration(
            // 与内部页面同底色，接缝处不出现色差
            color: scheme.surface,
            // 顶部 26 圆角：接近 Material 大弹层的观感
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          // 裁掉圆角外的内容，内部页面滚动时不越界
          clipBehavior: Clip.antiAlias,
          child: SystemGalleryPage(
            // embedded：不画自己的 AppBar/返回键，交给弹层外壳
            embedded: true,
            // 透传入口指定的相册 / 项目束
            presetAlbumId: presetAlbumId,
            targetBundleId: targetBundleId,
            // 内部请求关闭时关掉这个弹层，而不是整个页面栈
            onRequestClose: () => Navigator.of(sheetContext).maybePop(),
          ),
        ),
      );
    },
  );
}
