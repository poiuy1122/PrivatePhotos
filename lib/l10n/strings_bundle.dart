// 项目束视图页与「添加图片」弹层的文案。
//
// 覆盖：bundle_view_page、bundle_add_sheet。
import 'app_strings.dart';

/// 项目束视图页 / 添加弹层文案。
extension BundleStrings on AppStrings {
  /// 页面标题：项目束没有用户命名的标题，统一叫「项目束」。
  String get bundlePageTitle => isZh ? '项目束' : 'Bundle';

  /// 标题下的副标题：内部图片数。
  String bundlePageSummary(int count) {
    if (isZh) return '内部 $count 张图片';
    return count == 1 ? '1 photo inside' : '$count photos inside';
  }

  /// 排序菜单：正序 = 束内阅读顺序，倒序 = 反向排列。
  String get bundleOrderBundle => isZh ? '正序（束内顺序）' : 'Bundle order';
  String get bundleOrderReversed => isZh ? '倒序（反向）' : 'Reversed';
  String get bundleOrderTooltip => isZh ? '切换顺序' : 'Switch order';

  /// 拖动排序提示：项目束没有日期分组，整束都能自由换位。
  String get bundleReorderHint => isZh
      ? '拖动缩略图调整项目束内的图片顺序，完成后点右上角「完成」'
      : 'Drag thumbnails to reorder photos in the bundle, then tap Done';

  // ---- 添加图片 ----
  String get bundleAddContent => isZh ? '添加图片' : 'Add photos';
  String get bundleAddFromPhotos => isZh ? '从图片页添加' : 'Add from Photos';
  String get bundleAddToBundle => isZh ? '加入项目束' : 'Add to bundle';

  String bundleAddedSnack(int count) {
    if (isZh) return '已把 $count 张图片加入项目束';
    return count == 1
        ? 'Added 1 photo to the bundle'
        : 'Added $count photos to the bundle';
  }

  /// 从图片页挑选弹层的副标题：候选数 + 排列方式。
  String bundlePickSubtitle(int count) {
    if (isZh) return '共 $count 张可选，按时间线排列';
    return count == 1
        ? '1 photo available, sorted by time'
        : '$count photos available, sorted by time';
  }

  String get bundlePickEmpty => isZh ? '没有可添加的图片' : 'No photos to add';

  String get bundleEmptyMessage => isZh
      ? '从系统相册或图片页添加图片后，会显示在这里。'
      : 'Add photos from the system gallery or Photos to see them here.';

  // ---- 批量操作 ----
  String get bundleActionRemove => isZh ? '移出项目束' : 'Remove from bundle';

  String bundleRemovedSnack(int count) {
    if (isZh) return '已把 $count 张图片移出项目束';
    return count == 1
        ? 'Removed 1 photo from the bundle'
        : 'Removed $count photos from the bundle';
  }

  String get bundleRemovedAllSnack => isZh
      ? '已移出全部图片，项目束已消失'
      : 'All photos removed; the bundle is gone';
}
