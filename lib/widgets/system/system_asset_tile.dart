// 系统相册网格里的单个媒体格子：缩略图 + 视频时长 + 选中态。
//
// 由 lib/pages/system_gallery_page.dart 的 SliverGrid 创建，点击/长按都
// 走同一个 onTap（页面里是「切换勾选」），本组件不持有选中状态。
//
// 设计取舍：选中态与时间线/相册内保持一致——缩到 0.92 + 右上角勾选圈，
// 不再叠蓝色描边或色块；角标字号随 scale 缩放，让 3 列和 8 列时角标的
// 视觉大小接近。
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../models/system_asset.dart';
import '../../utils/formatters.dart';
import '../media_thumbnail.dart';

/// 系统相册网格的一个格子。
///
/// 点击与长按都触发 [onTap]（页面里是「切换勾选」），长按额外给一次触感
/// 反馈：这一页常驻编辑模式，长按只是照顾习惯长按的用户。
class SystemAssetTile extends StatelessWidget {
  const SystemAssetTile({
    super.key,
    // 系统 MediaStore 里的一条记录，缩略图由 SystemThumbnail 负责
    required this.asset,
    required this.selected,
    required this.onTap,
    this.scale = 1.0,
  });

  /// 要显示的资产
  final SystemAsset asset;

  /// 是否已勾选；选中态由缩略图缩小与右上角圆圈表达
  final bool selected;

  /// 点击/长按：交给页面切换勾选
  final VoidCallback onTap;

  /// 角标与文字的缩放系数：列数越多格子越小，角标要跟着缩。
  /// 页面按 (3 / columns).clamp(0.55, 1.0) 传入，所以最大为 1.0。
  final double scale;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      // 长按也给勾选 + 触感：常驻编辑模式下，用户不必分辨点/长按
      onLongPress: () {
        HapticFeedback.mediumImpact();
        onTap();
      },
      child: AnimatedScale(
        // 选中缩到 0.92：与时间线 / 相册内 / 收藏 / 最近删除的格子一致，
        // 不再用蓝色描边区分，扫一眼就能看出哪些已勾选。
        scale: selected ? 0.92 : 1,
        // 140ms 与 MediaGridView 的格子动画同速，跨页面观感统一
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        child: Stack(
          fit: StackFit.expand,
          children: [
            SystemThumbnail(asset: asset, radius: 0, showBadge: false),
            // durationMs 为 0 表示系统没给出时长，此时不画角标，
            // 免得所有视频都显示「00:00」。
            if (asset.isVideo && asset.durationMs > 0)
              Positioned(
                left: 5,
                bottom: 5,
                child: Container(
                  // 内边距与字号都乘 scale：格子小的时候角标一起变小
                  padding: EdgeInsets.symmetric(
                    horizontal: 5 * scale,
                    vertical: 2 * scale,
                  ),
                  decoration: BoxDecoration(
                    // 0.55 的半透明黑：压在任何缩略图上都能读清白字
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(6 * scale),
                  ),
                  child: Text(
                    formatDuration(asset.durationMs),
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 9.5 * scale,
                    ),
                  ),
                ),
              ),
            Positioned(
              top: 5,
              right: 5,
              // 与时间线编辑态的勾选圈同款：未选是半透明深色空心圆，
              // 选中填主色并换成白色对号
              child: AnimatedContainer(
                // 120ms：勾选是高频操作，动画再长会显得拖沓
                duration: const Duration(milliseconds: 120),
                width: 21,
                height: 21,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? scheme.primary
                      : Colors.black.withValues(alpha: 0.18),
                  border: Border.all(
                    // 90% 白描边，把圆圈从缩略图里「抠」出来
                    color: Colors.white.withValues(alpha: 0.9),
                    width: 1.4,
                  ),
                ),
                child: selected
                    ? const Icon(
                        Icons.check_rounded,
                        size: 14,
                        color: Colors.white,
                      )
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
