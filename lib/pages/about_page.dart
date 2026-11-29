// 关于页：应用身份、隐私说明、源码仓库与鸣谢入口。
//
// 位置：lib/pages/about_page.dart。
//
// 存储位置与容量统计在设置页 / 统计页，功能清单在 README；这里不再重复，
// 避免同一份信息要在多个页面同步维护。关于页只回答两个问题：数据去了
// 哪里（隐私），以及源码与成果从哪里来（GitHub 仓库 / 鸣谢与许可）。
//
// GitHub 入口点击直接交给系统浏览器，不弹确认窗；长按复制仓库地址，
// 给没有默认浏览器的桌面环境留一条兜底。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_common.dart';
import '../l10n/strings_secondary.dart';
import '../utils/external_link.dart';
import '../widgets/snack.dart';
import 'credits_page.dart';

/// 应用版本号。
///
/// 与 `pubspec.yaml` 的 version 对齐：Flutter 运行时读不到 pubspec，单独
/// 建一个常量比引入 package_info_plus 更轻（这个页面只显示一个字符串）。
const String kAppVersion = '1.0.0';

/// 源码仓库地址：入口点击直接交给系统浏览器，长按复制同一份地址。
const String kGithubRepositoryUrl =
    'https://github.com/poiuy1122/PrivatePhotos';

/// 关于「PrivatePhotos」：应用身份、隐私说明与许可入口。
class AboutPage extends StatelessWidget {
  const AboutPage({super.key, this.linkOpener});

  /// 链接打开方式；为 null 时用系统浏览器。测试注入假实现。
  final LinkOpener? linkOpener;

  Future<void> _openGithub(BuildContext context) async {
    final s = AppStrings.of(context);
    // 先取通道：await 回来时页面可能已退出，浮层仍应能提示。
    final channel = GallerySnackChannel.of(context);
    var opened = false;
    try {
      opened = await (linkOpener ?? openInExternalBrowser)(
        Uri.parse(kGithubRepositoryUrl),
      );
    } on Object {
      // 没有浏览器或平台不支持：统一按「打不开」提示，不把异常抛给用户。
    }
    if (!opened) channel?.show(s.secondaryCreditsLinkOpenFailed);
  }

  Future<void> _copyGithub(BuildContext context) async {
    final s = AppStrings.of(context);
    final channel = GallerySnackChannel.of(context);
    await Clipboard.setData(const ClipboardData(text: kGithubRepositoryUrl));
    channel?.show(s.secondaryCreditsLinkCopied);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(s.about)),
      body: ListView(
        // 左右 18 与设置页一致；底部 32 给系统手势条留白。
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
        children: [
          _HeaderCard(scheme: scheme),
          const SizedBox(height: 18),
          _SectionTitle(s.about),
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Bullet(scheme: scheme, text: s.secondaryAboutLocalOnly),
                const SizedBox(height: 8),
                _Bullet(scheme: scheme, text: s.secondaryAboutNetwork),
                const SizedBox(height: 8),
                _Bullet(scheme: scheme, text: s.secondaryAboutGithubOnly),
                const SizedBox(height: 8),
                _Bullet(scheme: scheme, text: s.secondaryAboutMit),
                const SizedBox(height: 8),
                _Bullet(scheme: scheme, text: s.secondaryAboutPositioning),
                const SizedBox(height: 8),
                _Bullet(scheme: scheme, text: s.secondaryAboutDisclaimer),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _SectionTitle(s.secondaryAboutCreditsSection),
          _Card(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.code_rounded, color: scheme.primary),
              title: Text(
                s.secondaryAboutGithubEntryTitle,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                s.secondaryAboutGithubEntrySubtitle,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.45,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              trailing: Icon(
                Icons.open_in_new_rounded,
                color: scheme.onSurfaceVariant,
              ),
              // 点击直接交给系统浏览器；长按复制地址，桌面环境没有默认
              // 浏览器时仍能拿到链接。
              onTap: () => _openGithub(context),
              onLongPress: () => _copyGithub(context),
            ),
          ),
          const SizedBox(height: 10),
          _Card(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.balance_outlined, color: scheme.primary),
              title: Text(
                s.secondaryAboutCreditsEntryTitle,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                s.secondaryAboutCreditsEntrySubtitle,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.45,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              trailing: Icon(
                Icons.chevron_right_rounded,
                color: scheme.onSurfaceVariant,
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const CreditsPage(applicationVersion: kAppVersion),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 顶部身份卡：图标 + 名称 + 版本
class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.scheme});

  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primary, scheme.primary.withValues(alpha: 0.72)],
        ),
      ),
      child: Row(
        children: [
          // 图标铺满整个圆角方块，不再留白色内边距。
          Container(
            width: 62,
            height: 62,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Image.asset('assets/icons/app_icon.png', fit: BoxFit.cover),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'PrivatePhotos',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  s.secondaryAboutVersion(kAppVersion),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 卡片外壳：圆角 + 半透明容器色，和设置页的卡片保持同一套语言。
class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest
            .withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

/// 分组标题。
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 带圆点的段落文本。
class _Bullet extends StatelessWidget {
  const _Bullet({required this.scheme, required this.text});

  final ColorScheme scheme;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          // 圆点对齐第一行文字的中线。
          padding: const EdgeInsets.only(top: 5, right: 8),
          child: Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(
              color: scheme.primary,
              shape: BoxShape.circle,
            ),
          ),
        ),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.55,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
