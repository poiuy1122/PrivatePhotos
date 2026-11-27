// 浏览顺序工具：仓库统一按「日期倒序 + 同日手动位次」排好，
// 页面需要正序时在这里换一份，不改仓库里的持久化顺序。
import '../models/media_item.dart';

/// 返回按浏览方向排列的列表。
///
/// [ascending] 为 false 时直接返回原列表（仓库已按倒序排好），避免多余复制；
/// true 时按「天」升序重排，同一天内保持传入顺序（仍是手动排序位次），
/// 这样正序不会把用户在同一天里调好的先后顺序倒过来。
///
/// 调用方只读返回的列表；返回原列表时也不要原地修改。
List<MediaItem> mediaInBrowseOrder(
  List<MediaItem> items, {
  required bool ascending,
}) {
  if (!ascending) return items;

  final byDay = <DateTime, List<MediaItem>>{};
  for (final item in items) {
    final time = item.createdAt;
    // 与 GalleryRepository._dayKey 同一口径：只按年月日分组
    final day = DateTime(time.year, time.month, time.day);
    (byDay[day] ??= <MediaItem>[]).add(item);
  }
  final days = byDay.keys.toList()..sort();
  return <MediaItem>[for (final day in days) ...byDay[day]!];
}
