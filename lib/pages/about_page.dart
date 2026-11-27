// 关于页：应用身份、隐私说明与鸣谢入口。
//
// 位置：lib/pages/about_page.dart。
//
// 存储位置与容量统计在设置页 / 统计页，功能清单在 README；这里不再重复，
// 避免同一份信息要在多个页面同步维护。关于页只回答两个问题：数据去了
// 哪里（隐私），以及用了谁的成果（鸣谢与许可）。
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_common.dart';
import '../l10n/strings_secondary.dart';
import 'credits_page.dart';

/// 应用版本号。
///
/// 与 `pubspec.yaml` 的 version 对齐：Flutter 运行时读不到 pubspec，单独
/// 建一个常量比引入 package_info_plus 更轻（这个页面只显示一个字符串）。
const String kAppVersion = '1.0.0';

/// 关于「PrivatePhotos」：应用身份、隐私说明与许可入口。
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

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
