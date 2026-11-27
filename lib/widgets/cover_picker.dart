// 相册封面选择弹层：在相册内的项目里点一张设为封面，或恢复默认封面。
//
// 由相册详情页的「更改封面」入口调用 showCoverPickerSheet，返回 CoverPick
// 让调用方写回相册数据。
//
// 取舍：点图即生效并立即关闭，不再要「确定」二次确认，少一次点击；
// 网格高度按行数自适应，避免只有一两行时底部留大片空白。
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../models/media_item.dart';
import 'media_thumbnail.dart';

/// 「更改封面」的结果：取消 / 选中某一项 / 恢复默认封面
@immutable
class CoverPick {
  /// 私有统一构造：两个命名构造都转到它，字段组合因此只有两种
  const CoverPick._({required this.cancelled, this.itemId});

  /// 用户取消（下滑、点遮罩或点「取消」）：调用方什么都不用写
  const CoverPick.cancelled() : this._(cancelled: true);

  /// [itemId] 为空表示恢复默认封面（相册里最新的一项）
  const CoverPick.use({String? itemId})
    : this._(cancelled: false, itemId: itemId);

  /// 是否取消；为 true 时 [itemId] 一定为 null
  final bool cancelled;

  /// 选中的封面项 id；null 表示恢复默认封面
  final String? itemId;
}

/// 从相册内挑选封面：点一张图立即生效，也可以选「默认封面」
Future<CoverPick> showCoverPickerSheet(
  BuildContext context, {
  required String albumTitle,
  required List<MediaItem> items,
  String? currentItemId,
}) async {
  final picked = await showModalBottomSheet<CoverPick>(
    context: context,
    // 允许弹层超过半屏，网格行数多时才不会被压得太矮
    isScrollControlled: true,
    // 避让刘海和手势条，底部按钮不会被系统区域挡住
    useSafeArea: true,
    // 系统拖拽手柄：暗示这个弹层可以下滑关闭
    showDragHandle: true,
    builder: (sheetContext) => _CoverPickerSheet(
      albumTitle: albumTitle,
      items: items,
      currentItemId: currentItemId,
    ),
  );
  // 下滑或点遮罩关闭时结果为 null，统一转成「取消」，调用方只需判一种
  return picked ?? const CoverPick.cancelled();
}

/// 弹层内容：标题、说明行、图片网格，以及「默认封面 / 取消」按钮
class _CoverPickerSheet extends StatelessWidget {
  const _CoverPickerSheet({
    required this.albumTitle,
    required this.items,
    this.currentItemId,
  });

  /// 相册名，只用来说明细行，不参与逻辑
  final String albumTitle;

  /// 相册内全部项目，顺序即网格里的展示顺序
  final List<MediaItem> items;

  /// 当前封面项 id；用来给那一张画选中描边
  final String? currentItemId;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    // 网格高度按行数自适应，只有一行时不留下大片空白
    // 4 列：一屏能看到足够多候选，缩略图又不会小到看不清
    const columns = 4;
    // 6px 间距：排得紧凑，相邻两张又不至于粘在一起
    const gap = 6.0;
    // 36 是左右各 18 的内边距（与下面 Padding 对应），先扣掉再均分
    final cell = (size.width - 36 - gap * (columns - 1)) / columns;
    // 最多 6 行，剩下靠网格自身滚动；至少 1 行保证空相册也有高度
    final rows = (items.length / columns).ceil().clamp(1, 6);
    // 80 是最小高度（约一行半）；46% 屏高封顶，给标题和底部按钮留位置
    final gridHeight = (rows * cell + (rows - 1) * gap).clamp(
      80.0,
      size.height * 0.46,
    );
    return SafeArea(
      top: false,
      child: Padding(
        // 左右 18：与上面算 cell 时扣掉的 36 一致；底部 12 给按钮留呼吸
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.albumChangeCover,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            // 标题与说明行本就同属一个信息块，4px 足够分行
            const SizedBox(height: 4),
            Text(
              s.albumCoverPickerSubtitle(albumTitle, items.length),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            // 说明文字与网格之间拉 12px，两块的层次更清楚
            const SizedBox(height: 12),
            SizedBox(
              height: gridHeight,
              child: GridView.builder(
                // 底部留 4px：最后一行贴边时圆角不被裁掉
                padding: const EdgeInsets.only(bottom: 4),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: gap,
                  mainAxisSpacing: gap,
                ),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  // 与当前封面同一项：用来画描边，让用户知道现在用的是哪张
                  final active = item.id == currentItemId;
                  return GestureDetector(
                    // 点图即选中并关闭，省掉「确定」这一步
                    onTap: () =>
                        Navigator.of(context)
                            .pop(CoverPick.use(itemId: item.id)),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        MediaThumbnail(
                          item: item,
                          // 10px 圆角与选中描边的圆角保持一致
                          radius: 10,
                          showBadge: false,
                        ),
                        if (active)
                          Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: scheme.primary,
                                  // 2.5px 描边够醒目，又不会盖住缩略图太多
                                  width: 2.5,
                                ),
                                // 18% 主色叠加：选中项整体亮一档，不用另加遮罩
                                color: scheme.primary.withValues(alpha: 0.18),
                              ),
                              child: Align(
                                alignment: Alignment.topRight,
                                child: Padding(
                                  // 4px 内边距，勾不贴着圆角
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(
                                    Icons.check_circle_rounded,
                                    // 18px：在缩略图上看得见，又不抢画面
                                    size: 18,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    // itemId 传 null 即恢复默认封面（相册里最新的一项）
                    onPressed: () =>
                        Navigator.of(context).pop(const CoverPick.use()),
                    // 18px 图标与文案行高匹配，按钮不会被图标撑高
                    icon: const Icon(Icons.restart_alt_rounded, size: 18),
                    label: Text(s.albumDefaultCover),
                  ),
                ),
                // 10px 间隔：取消按钮不贴着主按钮，避免误点
                const SizedBox(width: 10),
                TextButton(
                  onPressed: () =>
                      Navigator.of(context).pop(const CoverPick.cancelled()),
                  child: Text(s.cancel),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
