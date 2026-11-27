// 通用筛选条：可选的相册横向胶囊行 + 类型 / 排序 / 视图胶囊行。
//
// 类型行固定五颗等宽胶囊：全部、图片、视频、正序/倒序、时间/平铺；
// 后两颗只在页面传了对应回调时出现。图片页传入全部相册（含「未分类」）
// 显示两行；相册内部页传空相册列表，或把 showKind 置 false，只保留一行。
//
// 取舍：用自绘 _ChipPill 而不是 FilterChip，是为了统一选中态的描边、
// 勾选图标与 160ms 底色过渡，避免 Material 默认样式与整体界面不搭。
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../theme/glass/glass_tokens.dart';

/// 筛选项：key 参与逻辑比较，label 直接显示
class FilterOption {
  /// [key] 会原样回传给回调，[label] 只用于展示
  const FilterOption(this.key, this.label);

  /// 业务标识（如 'all' / 'image' / 'video' / 相册 id）
  final String key;

  /// 显示文案
  final String label;
}

/// 通用筛选条：相册筛选（可选）+ 类型 / 排序 / 视图胶囊行。
///
/// 图片页给 `albumOptions` 传全部相册（含「未分类」），相册内部页传空列表，
/// 这样就只显示胶囊行。
class MediaFilterBar extends StatelessWidget {
  const MediaFilterBar({
    super.key,
    this.albumOptions = const <FilterOption>[],
    this.albumKey = 'all',
    this.onAlbumSelected,
    required this.kindKey,
    required this.onKindSelected,
    this.padding = const EdgeInsets.fromLTRB(14, 0, 14, 6),
    this.showKind = true,
    this.showAlbums = true,
    this.ascending = false,
    this.onOrderSelected,
    this.flatView = false,
    this.onFlatSelected,
  });

  /// 相册选项；空列表时整行不渲染（相册内部页靠这个隐藏）
  final List<FilterOption> albumOptions;

  /// false 时只显示类型行（标题栏「视图」面板的相册胶囊栏开关）
  final bool showAlbums;

  /// 当前选中的相册 key，默认 'all'
  final String albumKey;

  /// 点了相册胶囊后的回调；为 null 时点击没有反应
  final ValueChanged<String>? onAlbumSelected;

  /// 当前选中的类型 key（'all' / 'image' / 'video'）
  final String kindKey;

  /// 类型切换回调，必填
  final ValueChanged<String> onKindSelected;

  /// 整条的外边距；默认左右 14、底部 6，与下方网格对齐
  final EdgeInsets padding;

  /// false 时只显示相册行（类型改由标题栏的「筛选」面板提供）
  final bool showKind;

  /// 是否按拍摄时间正序（最早在前）；false = 倒序（最新在前）。
  ///
  /// 只决定「正序 / 倒序」胶囊的文案，真正的列表顺序由调用方处理。
  final bool ascending;

  /// 点击「正序 / 倒序」胶囊时回调切换后的值；null 时不显示这颗胶囊
  final ValueChanged<bool>? onOrderSelected;

  /// 是否连续平铺（不按日期分组）；false = 按日期分组（显示「时间」）。
  ///
  /// 只决定「时间 / 平铺」胶囊的文案，真正的视图切换由调用方处理。
  final bool flatView;

  /// 点击「时间 / 平铺」胶囊时回调切换后的值；null 时不显示这颗胶囊
  final ValueChanged<bool>? onFlatSelected;

  /// 类型行的固定三个选项，顺序即展示顺序
  static List<FilterOption> kindOptions(AppStrings s) => <FilterOption>[
    FilterOption('all', s.all),
    FilterOption('image', s.photos),
    FilterOption('video', s.videos),
  ];

  @override
  Widget build(BuildContext context) {
    // 空列表 = 不显示相册行；相册内部页就传空列表走这个分支。
    // showAlbums 是标题栏「视图」面板里的用户开关，两者都成立才显示。
    final hasAlbum = showAlbums && albumOptions.isNotEmpty;
    // 两行都被关掉时整块让位：收起后不再留内边距。
    if (!hasAlbum && !showKind) return const SizedBox.shrink();
    final s = AppStrings.of(context);
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasAlbum) ...[
            SizedBox(
              // 38 够放下约 32 高的胶囊，上下各留 3px 缓冲
              height: 38,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: albumOptions.length,
                // 胶囊之间 8px：分得开，又不会一行只露出两三个
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final option = albumOptions[index];
                  final selected = option.key == albumKey;
                  return _ChipPill(
                    label: option.label,
                    selected: selected,
                    onTap: () => onAlbumSelected?.call(option.key),
                  );
                },
              ),
            ),
            // 两行只隔 4px，保持整块紧凑
            const SizedBox(height: 4),
          ],
          if (showKind)
            Row(
              // 五颗胶囊平分整行；间距 6 在窄屏上也能放下两颗汉字
              spacing: 6,
              children: [
                for (final option in kindOptions(s))
                  Expanded(
                    child: _ChipPill(
                      label: option.label,
                      selected: option.key == kindKey,
                      dense: true,
                      onTap: () => onKindSelected(option.key),
                    ),
                  ),
                // 排序与视图是状态胶囊：文案显示当前状态，点击切到另一半。
                // 没有回调就不显示，方便只想用类型筛选的调用方。
                if (onOrderSelected != null)
                  Expanded(
                    child: _ChipPill(
                      label: ascending
                          ? s.libraryAscending
                          : s.libraryDescending,
                      selected: true,
                      showCheck: false,
                      dense: true,
                      onTap: () => onOrderSelected!(!ascending),
                    ),
                  ),
                if (onFlatSelected != null)
                  Expanded(
                    child: _ChipPill(
                      label: flatView
                          ? s.libraryFlatView
                          : s.libraryTimelineView,
                      selected: true,
                      showCheck: false,
                      dense: true,
                      onTap: () => onFlatSelected!(!flatView),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// 自绘胶囊：选中时主色底 + 描边 + 勾，未选中时中性底
class _ChipPill extends StatelessWidget {
  const _ChipPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.showCheck = true,
    this.dense = false,
  });

  /// 显示文案
  final String label;

  /// 是否选中，决定配色与勾是否出现
  final bool selected;

  /// 点击回调；真正的「选中」由父层改 key 后重建来完成
  final VoidCallback onTap;

  /// 选中时是否显示左侧勾。排序 / 视图这颗「常亮」的状态胶囊不画勾，
  /// 否则一行里会出现两个勾，看起来像同时选中了两项筛选。
  final bool showCheck;

  /// 紧凑模式：水平内边距收窄，并在空间不足时整体等比缩小。
  /// 五颗胶囊等分一行时使用，避免窄屏或大字号下文字溢出。
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 玻璃主题下胶囊借一点玻璃底色与高光描边；尺寸太小，不用真模糊。
    final tokens = GlassTokens.maybeOf(context);
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (selected && showCheck) ...[
          // 15px 勾比文字略小，不会把胶囊顶高
          Icon(Icons.check_rounded, size: 15, color: scheme.primary),
          // 勾与文字之间 4px
          const SizedBox(width: 4),
        ],
        Text(
          label,
          style: TextStyle(
            // 13px：比正文小一档，一行能放下更多胶囊
            fontSize: 13,
            // 1.1 行高让胶囊更贴文字，不必再加垂直内边距
            height: 1.1,
            // 选中加粗半档，不只靠颜色区分
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        // 160ms：底色和描边一起过渡，点下去有回应又不拖沓
        duration: const Duration(milliseconds: 160),
        // 水平 14、垂直 7：配 13px 字约 32px 高，正好放进 38 的行；
        // 等分模式收窄到 6，把宽度让给文字
        padding: EdgeInsets.symmetric(horizontal: dense ? 6 : 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              // 14% 主色足够区分选中，又不会压过文字；玻璃下提到 22%，
              // 才能从半透明白底上浮出来。
              ? scheme.primary.withValues(alpha: tokens == null ? 0.14 : 0.22)
              // 60% 中性底：深色模式下也不至于是一块死灰
              : tokens?.tint ??
                    scheme.surfaceContainerHighest.withValues(alpha: 0.6),
          // 20 = 高度一半，标准胶囊形
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                // 55% 主色描边：选中态更清晰
                ? scheme.primary.withValues(alpha: 0.55)
                // 未选中用透明描边占位，切换时尺寸不跳；玻璃下给一圈
                // 淡淡的高光，胶囊才像一片薄玻璃。
                : tokens?.rimLight.withValues(alpha: 0.35) ??
                      Colors.transparent,
          ),
        ),
        // 等分模式在窄屏 / 大字号下整体缩放，保证五颗胶囊不溢出。
        // heightFactor: 1 让 Center 贴住内容高度，否则会在宽松高度约束下
        // 撑满整行，胶囊被拉成一条长条。
        child: dense
            ? Center(
                heightFactor: 1,
                child: FittedBox(fit: BoxFit.scaleDown, child: content),
              )
            : content,
      ),
    );
  }
}
