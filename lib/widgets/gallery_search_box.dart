// 搜索框三处共用的外观：相册页顶部入口、两页之间的 Hero 飞行占位、
// 搜索页标题栏里的输入框。
//
// 为什么必须共用：Hero 落位时会在一帧里从飞行占位换回真身。只要圆角、
// 底色、描边、图标尺寸或文字样式有一处不同，落地就会轻跳一下；把整套
// 尺寸与配色集中在这里，入口和飞行占位就能画得逐像素一致，输入框也
// 只在内部换成可编辑的文字。
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../theme/glass/glass_tokens.dart';

/// 搜索框高度。40 比 38 的筛选胶囊行略高 2px，搜索是这一屏的主入口。
const double gallerySearchBoxHeight = 40;

/// 圆角取高度一半：整颗是胶囊形。
const double gallerySearchBoxRadius = 20;

/// 左右内边距（描边另占 1px，三处内容缩进一致）。
const double gallerySearchBoxPadding = 12;

/// 放大镜图标尺寸。比筛选胶囊里的 13px 文字略大，又能和标题栏图标区分。
const double gallerySearchBoxIconSize = 19;

/// 图标与文字之间的间距。
const double gallerySearchBoxIconGap = 8;

/// 搜索框底色：玻璃主题借筛选胶囊的 tint，其它主题用半透明面板色。
Color gallerySearchBoxFill(BuildContext context) {
  final tokens = GlassTokens.maybeOf(context);
  if (tokens != null) return tokens.tint;
  final scheme = Theme.of(context).colorScheme;
  return scheme.surfaceContainerHighest.withValues(alpha: 0.6);
}

/// 玻璃主题下的一圈细描边；其它主题返回透明，但宽度仍保留，
/// 这样三处内部留白完全一致，切换主题时也不会横向挪动。
Color gallerySearchBoxRim(BuildContext context) {
  final tokens = GlassTokens.maybeOf(context);
  return tokens?.rimLight.withValues(alpha: 0.35) ?? Colors.transparent;
}

/// 搜索框本体。
///
/// [field] 为 null 时显示静态提示文字，用于相册页入口和飞行占位；
/// 搜索页把真正的 TextField 传进来，AI / 清除按钮通过 [trailing] 挂在
/// 文字右侧。静态提示与输入框内部的提示使用同一字号、字重与颜色，
/// Hero 换回真身时文字位置不会变。
class GallerySearchBox extends StatelessWidget {
  const GallerySearchBox({
    super.key,
    this.onTap,
    this.field,
    this.trailing,
    this.focused = false,
  });

  /// 整颗胶囊的点击回调：入口用它打开搜索页，输入框用它把焦点交给
  /// 输入框（点放大镜或空白处也能开始输入）。
  final VoidCallback? onTap;

  /// 可编辑的输入框；为 null 时显示当前语言的搜索提示。
  final Widget? field;

  /// 输入框右侧的按钮组（AI 开关 / 清除）。
  final Widget? trailing;

  /// 输入框是否聚焦：聚焦时把整颗胶囊描成主色，代替输入框自己的
  /// focusedBorder。描边只换颜色不换宽度，聚焦不会让内部文字挪位。
  final bool focused;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(gallerySearchBoxRadius);
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: gallerySearchBoxPadding),
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: focused ? scheme.primary : gallerySearchBoxRim(context),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.search_rounded,
            size: gallerySearchBoxIconSize,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: gallerySearchBoxIconGap),
          Expanded(
            child:
                field ??
                Text(
                  s.librarySearchHint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    // 13 / 500 与筛选胶囊同号，整页顶部的控件看起来是一组。
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
          ),
          ?trailing,
        ],
      ),
    );

    final pill = Material(
      // 底色放在 Material 上，InkWell 的水波纹才会显示在它上面。
      color: gallerySearchBoxFill(context),
      borderRadius: radius,
      child: onTap == null
          ? content
          : InkWell(onTap: onTap, borderRadius: radius, child: content),
    );

    // 固定高度让入口与输入框两端完全同高；Hero 飞行时若约束本就更紧，
    // 这里会顺从那边的尺寸，不会把飞行矩形顶出形。
    return SizedBox(height: gallerySearchBoxHeight, child: pill);
  }
}
