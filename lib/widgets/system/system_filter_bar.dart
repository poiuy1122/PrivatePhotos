// 系统相册页顶部的筛选条：相册（bucket）横向芯片 + 类型芯片 + 未导入开关。
//
// 只被 lib/pages/system_gallery_page.dart 使用，回调把选择结果交回页面，
// 由页面重新拉取/过滤系统相册数据（本文件不持有任何状态）。
//
// 设计取舍：相册芯片用横向 ListView 而非 Wrap，相册多时只滚一行、不占
// 高度；数量为 0 时省略数字（见芯片组件），避免出现「相机 0」。
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../../l10n/strings_common.dart';
import '../../l10n/strings_system_gallery.dart';
import '../../models/media_item.dart';
import '../../models/system_asset.dart';

/// 相册芯片：圆角胶囊，选中时用主题色淡底 + 描边。
///
/// 显示「名称 数量」；数量为 0 时只显示名称，免得出现「相机 0」。
class _SystemFilterChip extends StatelessWidget {
  const _SystemFilterChip({
    // 相册名，由系统 MediaStore 的 bucketName 而来
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  /// 相册显示名
  final String label;

  /// 该相册下的媒体数量，用于拼在名称后面
  final int count;

  /// 是否当前选中的相册（「全部」也用同一套样式）
  final bool selected;

  /// 点击回调；选中态由父级决定，本组件不带状态
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      // 右侧 8 就是芯片间距（ListView 没有 separator，只能自己留）
      padding: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: AnimatedContainer(
          // 160ms：颜色/描边切换足够跟手，又不至于像闪烁
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? scheme.primary.withValues(alpha: 0.14)
                : scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: selected
                  ? scheme.primary.withValues(alpha: 0.55)
                  : Colors.transparent,
            ),
          ),
          child: Text(
            count > 0 ? '$label $count' : label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? scheme.primary : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

/// 系统相册顶部的筛选条：相册（bucket）芯片 + 类型芯片 + 「未导入」开关。
class SystemFilterBar extends StatelessWidget {
  const SystemFilterBar({
    super.key,
    required this.buckets,
    required this.bucketId,
    required this.filter,
    required this.onBucketSelected,
    required this.onKindSelected,
    this.onlyNew = false,
    this.onOnlyNewChanged,
    this.unimportedCount = 0,
  });

  /// 系统里的相册目录列表，用于横向芯片；顺序由页面给定
  final List<SystemBucket> buckets;

  /// 当前选中的相册 id；null = 全部
  final int? bucketId;

  /// 当前类型筛选；null = 全部
  final MediaKind? filter;

  /// 选择相册：null 表示「全部」
  final ValueChanged<int?> onBucketSelected;

  /// 选择类型：null 表示「全部」
  final ValueChanged<MediaKind?> onKindSelected;

  /// 「只看未导入」开关的状态
  final bool onlyNew;

  /// 开关回调；为 null 时整个开关不显示（页面在加载中会这样做）
  final ValueChanged<bool>? onOnlyNewChanged;

  /// 未导入的数量，作为开关标签的前缀；只在开关打开前有意义
  final int unimportedCount;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    // 「全部」没有对应的桶，数量就是各相册之和（桶之间互斥）
    final allCount = buckets.fold<int>(0, (sum, bucket) => sum + bucket.count);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          // 固定 44 高：横向列表内容高度由芯片决定，
          // 给个定值可避免芯片字体缩放时整条高度跳动
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            // 左右 12 与网格内容的缩进对齐，视觉上是一条竖线
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              _SystemFilterChip(
                label: s.all,
                count: allCount,
                selected: bucketId == null,
                onTap: () => onBucketSelected(null),
              ),
              for (final bucket in buckets)
                _SystemFilterChip(
                  label: bucket.name,
                  count: bucket.count,
                  selected: bucketId == bucket.bucketId,
                  onTap: () => onBucketSelected(bucket.bucketId),
                ),
            ],
          ),
        ),
        Padding(
          // 上 2 下 8：让类型行贴近相册芯片，又和下面的网格分开
          padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
          child: Row(
            children: [
              Text(
                s.systemFilterType,
                // 11.5 的弱化小字：只是行标签，不该和芯片抢注意力
                style: TextStyle(
                  fontSize: 11.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 8),
              // 「全部 / 图片 / 视频」来自同一个记录列表，
              // 用记录而不是写三段 if，新增类型时只改这一处
              for (final entry in <(String, MediaKind?)>[
                (s.all, null),
                (s.photos, MediaKind.image),
                (s.videos, MediaKind.video),
              ])
                Padding(
                  // 右 6：三个 ChoiceChip 的间隔，比相册芯片的 8 略紧
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(entry.$1),
                    selected: filter == entry.$2,
                    onSelected: (_) => onKindSelected(entry.$2),
                    // compact 密度：默认高度会把这一行撑得比标题还高
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              // Spacer 把「未导入」推到最右，与左侧类型筛选分开
              const Spacer(),
              if (onOnlyNewChanged != null)
                FilterChip(
                  label: Text(
                    // 有未导入项才报数字；为 0 时只写「未导入」，
                    // 避免出现「未导入 0」这种没有信息量的标签
                    unimportedCount > 0
                        ? s.systemUnimportedChip(unimportedCount)
                        : s.systemUnimported,
                  ),
                  selected: onlyNew,
                  onSelected: onOnlyNewChanged,
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
