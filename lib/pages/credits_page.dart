// 鸣谢与许可页：第三方组件鸣谢、商标 / 隶属关系声明与完整开源许可入口。
//
// 来源：lib/pages/about_page.dart 的「鸣谢与许可」入口。
//
// 取舍：
// - 本页只做「分类摘要」；逐包清单与完整文本交给 Flutter 的
//   showLicensePage（会汇总各包的 LICENSE / NOTICES）。
// - 应用图标使用用户提供的素材，来源不在本页列出。
// - 来源链接点击后交给系统浏览器，长按复制原始地址；不内嵌 WebView，
//   避免在许可页里引入额外的网络栈与隐私面。
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_secondary.dart';
import '../widgets/snack.dart';

/// 「PrivatePhotos」的版权行；与关于页版本号分开，避免循环 import。
const String kAppCopyright = '© 2026 PrivatePhotos';

/// 打开来源链接的实现。
///
/// 生产环境走系统浏览器；测试注入假实现，避免依赖平台通道。
typedef LinkOpener = Future<bool> Function(Uri uri);

/// 默认的链接打开方式。
Future<bool> _openInExternalBrowser(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// 鸣谢、声明与许可。
class CreditsPage extends StatelessWidget {
  const CreditsPage({super.key, this.applicationVersion = '', this.linkOpener});

  final String applicationVersion;

  /// 链接打开方式；为 null 时用系统浏览器。
  final LinkOpener? linkOpener;

  void _openLicenses(BuildContext context) {
    final s = AppStrings.of(context);
    showLicensePage(
      context: context,
      applicationName: 'PrivatePhotos',
      applicationVersion: applicationVersion.isEmpty
          ? null
          : applicationVersion,
      applicationLegalese: s.secondaryCreditsLegalese(kAppCopyright),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    final openLink = linkOpener ?? _openInExternalBrowser;
    return Scaffold(
      appBar: AppBar(title: Text(s.secondaryCreditsTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
        children: [
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  kAppCopyright,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  s.secondaryCreditsIntro,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.55,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _SectionTitle(s.secondaryCreditsSectionCredits),
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _GroupTitle(s.secondaryCreditsGroupFramework),
                const _CreditRow(
                  name: 'Flutter / Dart',
                  license: 'BSD-3-Clause',
                ),
                const _CreditRow(name: 'Material Icons', license: 'Apache-2.0'),
                const _CreditRow(name: 'Cupertino Icons', license: 'MIT'),
                _SourceLinks(
                  onOpen: openLink,
                  links: const [
                    'https://flutter.dev',
                    'https://github.com/flutter/flutter/blob/master/LICENSE',
                  ],
                ),
                const Divider(height: 24),
                _GroupTitle(s.secondaryCreditsGroupDartPackages),
                const _CreditRow(name: 'provider', license: 'MIT'),
                const _CreditRow(name: 'video_player', license: 'BSD-3-Clause'),
                const _CreditRow(
                  name: 'path_provider',
                  license: 'BSD-3-Clause',
                ),
                const _CreditRow(
                  name: 'shared_preferences',
                  license: 'BSD-3-Clause',
                ),
                const _CreditRow(name: 'url_launcher', license: 'BSD-3-Clause'),
                const _CreditRow(name: 'uuid', license: 'MIT'),
                const _CreditRow(name: 'image', license: 'MIT'),
                const _CreditRow(name: 'cupertino_icons', license: 'MIT'),
                _CreditRow(
                  name: s.secondaryCreditsTransitiveDeps,
                  license: 'BSD-3-Clause',
                ),
                const _CreditRow(name: 'dbus / nm', license: 'MPL-2.0'),
                const SizedBox(height: 6),
                Text(
                  s.secondaryCreditsMplNote,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                _SourceLinks(
                  onOpen: openLink,
                  links: const [
                    'https://pub.dev/packages/provider',
                    'https://pub.dev/packages/video_player',
                    'https://pub.dev/packages/path_provider',
                    'https://pub.dev/packages/shared_preferences',
                    'https://pub.dev/packages/url_launcher',
                    'https://pub.dev/packages/uuid',
                    'https://pub.dev/packages/image',
                  ],
                ),
                const Divider(height: 24),
                _GroupTitle(s.secondaryCreditsGroupAi),
                const _CreditRow(name: 'flutter_edge_ai', license: 'MIT'),
                const _CreditRow(
                  name: 'flutter_edge_ai_litertlm',
                  license: 'MIT',
                ),
                const _CreditRow(
                  name: 'LiteRT / LiteRT-LM',
                  license: 'Apache-2.0',
                ),
                _CreditRow(
                  name: s.secondaryCreditsEmbeddingGemma,
                  license: 'Apache-2.0',
                ),
                _CreditRow(
                  name: 'Gemma Prohibited Use Policy',
                  license: s.secondaryCreditsGemmaPolicyLicense,
                ),
                _SourceLinks(
                  onOpen: openLink,
                  links: const [
                    'https://pub.dev/packages/flutter_edge_ai',
                    'https://pub.dev/packages/flutter_edge_ai_litertlm',
                    'https://github.com/google-ai-edge/LiteRT-LM',
                    'https://huggingface.co/litert-community/embeddinggemma-2-740m-litert-lm',
                    'https://ai.google.dev/gemma/prohibited_use_policy',
                  ],
                ),
                const Divider(height: 24),
                _GroupTitle(s.secondaryCreditsGroupAndroid),
                _CreditRow(
                  name: s.secondaryCreditsMedia3,
                  license: 'Apache-2.0',
                ),
                const SizedBox(height: 6),
                Text(
                  s.secondaryCreditsAndroidNote,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _SectionTitle(s.secondaryCreditsSectionNotices),
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Bullet(scheme: scheme, text: s.secondaryCreditsNoticeGoogle),
                const SizedBox(height: 8),
                _Bullet(
                  scheme: scheme,
                  text: s.secondaryCreditsNoticeTrademarks,
                ),
                const SizedBox(height: 8),
                _Bullet(scheme: scheme, text: s.secondaryCreditsNoticeModel),
                const SizedBox(height: 8),
                _Bullet(
                  scheme: scheme,
                  text: s.secondaryCreditsNoticeOwnership,
                ),
                const SizedBox(height: 8),
                _Bullet(scheme: scheme, text: s.secondaryCreditsNoticeSummary),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _SectionTitle(s.secondaryCreditsSectionLicenses),
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.secondaryCreditsLicensesIntro,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.55,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.tonalIcon(
                    onPressed: () => _openLicenses(context),
                    icon: const Icon(Icons.description_outlined, size: 18),
                    label: Text(s.secondaryCreditsViewFullLicenses),
                  ),
                ),
                const SizedBox(height: 12),
                _SourceLinks(
                  onOpen: openLink,
                  links: const [
                    'https://opensource.org/license/mit',
                    'https://opensource.org/license/bsd-3-clause',
                    'https://www.apache.org/licenses/LICENSE-2.0',
                    'https://www.mozilla.org/en-US/MPL/2.0/',
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 卡片外壳：与关于页保持同一套圆角与半透明底色。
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

/// 卡片内的组件分组标题。
class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// 一行组件：名称 + 许可类型。
class _CreditRow extends StatelessWidget {
  const _CreditRow({required this.name, required this.license});

  final String name;
  final String license;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              name,
              style: const TextStyle(fontSize: 11.5, height: 1.4),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            license,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.4,
              color: scheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

/// 可点击的来源链接块：每条链接单独一行，点击打开、长按复制。
class _SourceLinks extends StatelessWidget {
  const _SourceLinks({required this.links, required this.onOpen});

  final List<String> links;
  final LinkOpener onOpen;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final link in links)
            _SourceLink(uri: Uri.parse(link), onOpen: onOpen),
        ],
      ),
    );
  }
}

/// 单条来源链接。
///
/// 点击交给系统浏览器；长按复制原始地址（有些桌面环境没有默认浏览器，
/// 复制是可靠的兜底）。失败提示走根 Overlay，await 之后页面退出也能显示。
class _SourceLink extends StatelessWidget {
  const _SourceLink({required this.uri, required this.onOpen});

  final Uri uri;
  final LinkOpener onOpen;

  Future<void> _open(BuildContext context) async {
    final s = AppStrings.of(context);
    final channel = GallerySnackChannel.of(context);
    var opened = false;
    try {
      opened = await onOpen(uri);
    } on Object {
      // 没有浏览器或平台不支持：统一按「打不开」提示，不把底层异常抛给用户。
    }
    if (!opened) channel?.show(s.secondaryCreditsLinkOpenFailed);
  }

  Future<void> _copy(BuildContext context) async {
    final s = AppStrings.of(context);
    final channel = GallerySnackChannel.of(context);
    await Clipboard.setData(ClipboardData(text: uri.toString()));
    channel?.show(s.secondaryCreditsLinkCopied);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _open(context),
      onLongPress: () => _copy(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.link_rounded, size: 13, color: scheme.primary),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                uri.toString(),
                style: TextStyle(
                  fontSize: 10,
                  height: 1.5,
                  fontFamily: 'monospace',
                  color: scheme.primary,
                  decoration: TextDecoration.underline,
                  decorationColor: scheme.primary.withValues(alpha: 0.45),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                Icons.open_in_new_rounded,
                size: 12,
                color: scheme.primary.withValues(alpha: 0.8),
              ),
            ),
          ],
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
