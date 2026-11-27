// 系统相册的两种「说明性」界面：部分授权提示条与权限申请页。
//
// 只被 lib/pages/system_gallery_page.dart 使用：未授权时整页显示
// SystemPermissionGate，仅部分授权时在列表上方插一条 PartialAccessBanner。
//
// 设计取舍：权限相关的文案集中写在这里而不是页面里，解释（只读、删除需
// 系统确认、Android 13 分图片/视频授权）跟着按钮一起改，不会各改一边。
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../../l10n/strings_system_gallery.dart';

/// 部分授权（Android 14+ 的「仅选择的照片」）时，列表顶部的提示条。
///
/// 不阻塞浏览：用户可以先看已授权的部分，再决定要不要重新选。
class PartialAccessBanner extends StatelessWidget {
  const PartialAccessBanner({super.key, required this.onRequest});

  /// 点「允许更多」：由页面重新发起系统授权（会弹系统选择器）
  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      // 左右 12 与下面的网格对齐；底部只留 2，让它贴着筛选条
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      // 右边 8：TextButton 自带内边距，这里再留多会显得空
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        // 0.08 极淡：只标记「这是一条提示」，不能盖过照片本身
        color: scheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              s.systemPartialAccessBanner,
              style: TextStyle(fontSize: 12, color: scheme.onSurface),
            ),
          ),
          TextButton(onPressed: onRequest, child: Text(s.systemAllowMore)),
        ],
      ),
    );
  }
}

/// 未授权 / 仅部分授权时的整页引导：图标 + 说明 + 申请按钮。
///
/// 做成整页而不是弹窗，因为系统相册页没有权限时没有别的内容可看。
class SystemPermissionGate extends StatelessWidget {
  const SystemPermissionGate({
    super.key,
    // true = 部分授权：标题与按钮文案换成「重新选择」
    required this.partial,
    required this.onRequest,
  });

  /// 是否只授权了部分照片；标题、说明与按钮文字随之不同
  final bool partial;

  /// 申请权限：由页面调用平台通道
  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        // 左右 32：说明文字每行别太长，否则眼睛换行容易串行
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              // 92 的圆 + 42 的图标：一个不占满屏、又能撑住说明页的视觉锚点
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                // 主色从 0.18 渐变到 0.06：只做柔和底，不抢标题
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    scheme.primary.withValues(alpha: 0.18),
                    scheme.primary.withValues(alpha: 0.06),
                  ],
                ),
              ),
              child: Icon(
                Icons.photo_library_rounded,
                size: 42,
                color: scheme.primary,
              ),
            ),
            // 22 的段间距比下面 10 大：让标题组成一组，正文单独一块
            const SizedBox(height: 22),
            Text(
              partial
                  ? s.systemPartialPermissionTitle
                  : s.systemPermissionRequiredTitle,
              // 19 号粗体：说明页只有这一处需要被一眼看到
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Text(
              s.systemPermissionGateBody,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                // 1.6 的行高：两段长说明，行距太密会读不下去
                height: 1.6,
                color: scheme.onSurfaceVariant,
              ),
            ),
            // 26：主按钮前留最大的一段空白，把它和说明文字分开
            const SizedBox(height: 26),
            FilledButton.icon(
              onPressed: onRequest,
              // 18 的图标与按钮文字同高，不抢按钮本身的视觉重量
              icon: const Icon(Icons.lock_open_rounded, size: 18),
              label: Text(
                partial ? s.systemReselectPhotos : s.systemAllowGalleryAccess,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              s.systemAndroid13Note,
              // 11 号小字：补充说明，放主按钮下面，不参与主视觉
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
