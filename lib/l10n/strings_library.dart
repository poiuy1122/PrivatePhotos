// 图片页 / 搜索页与公共筛选组件的文案。
//
// 覆盖：timeline_page、gallery_search_page、gallery_search_box、filter_bar、
// view_filter_menu、media_grid、media_thumbnail、sliding_nav、
// day_header_select_all、page_chrome。
import 'app_strings.dart';

/// 图片库 / 搜索域文案。
extension LibraryStrings on AppStrings {
  // ---- 搜索框 ----
  String get librarySearchHint => isZh ? '搜索照片、视频' : 'Search photos and videos';
  String get librarySearchHintAi =>
      isZh ? '描述画面，也可搜文件名' : 'Describe the scene or filename';

  // ---- 图片页标题与统计 ----
  String get libraryNoContent => isZh ? '还没有内容' : 'No content yet';
  String libraryTimelineSummary(int items, int photos, int videos) {
    if (isZh) return '$items 项 · $photos 张图片 · $videos 个视频';
    final itemText = items == 1 ? '1 item' : '$items items';
    final photoText = photos == 1 ? '1 photo' : '$photos photos';
    final videoText = videos == 1 ? '1 video' : '$videos videos';
    return '$itemText · $photoText · $videoText';
  }

  String libraryFilteredCount(int count) {
    if (isZh) return '筛选后 $count 项';
    return count == 1
        ? '1 item after filtering'
        : '$count items after filtering';
  }

  // ---- 筛选栏 / 视图面板 ----
  String get libraryAscending => isZh ? '正序' : 'Ascending';
  String get libraryDescending => isZh ? '倒序' : 'Descending';
  String get libraryFlatView => isZh ? '平铺' : 'Flat';
  String get libraryTimelineView => isZh ? '时间' : 'By date';

  String get libraryViewFilterMenuLabel => isZh ? '视图与筛选' : 'View and filters';
  String get libraryViewMenuRow => isZh ? '视图' : 'View';
  String get libraryFilterMenuRow => isZh ? '筛选' : 'Filter';
  String get libraryAscendingOldestFirst => isZh ? '正序（最早在前）' : 'Oldest first';
  String get libraryDescendingNewestFirst => isZh ? '倒序（最新在前）' : 'Newest first';
  String get libraryFlatViewContinuous => isZh ? '连续平铺' : 'Continuous flat';
  String get libraryGroupByDate => isZh ? '按日期分开' : 'Group by date';
  String get libraryShowKindBar => isZh ? '显示类型胶囊栏' : 'Show type bar';
  String get libraryShowAlbumBar => isZh ? '显示相册胶囊栏' : 'Show album bar';
  String get libraryImagesOnly => isZh ? '只看图片' : 'Photos only';
  String get libraryVideosOnly => isZh ? '只看视频' : 'Videos only';

  /// 相册胶囊上的「全部 / 收藏 / 未分类 + 数量」。
  String libraryAllFilter(int count) => isZh ? '全部 $count' : 'All $count';
  String libraryFavoritesFilter(int count) =>
      isZh ? '收藏 $count' : 'Favorites $count';
  String libraryUnfiledFilter(int count) =>
      isZh ? '未分类 $count' : 'Uncategorized $count';

  // ---- 日期表头 / 缩略图角标 ----
  String get librarySelectAll => isZh ? '全选' : 'Select all';
  String get libraryDeselectAll => isZh ? '取消全选' : 'Deselect all';
  String get libraryEmptyBundle => isZh ? '空项目束' : 'Empty bundle';
  String get libraryVideoBadge => isZh ? '视频' : 'Video';
  String libraryBundleCount(int count) {
    if (isZh) return '$count 张';
    return count == 1 ? '1 item' : '$count items';
  }

  // ---- 编辑 / 排序入口 ----
  String get libraryReorderTitle => isZh ? '拖动调整顺序' : 'Drag to reorder';
  String get libraryReorderAction => isZh ? '调整顺序' : 'Reorder';
  String get libraryBatchSelect => isZh ? '批量选择' : 'Select multiple';
  String get libraryReorderHint => isZh
      ? '拖动缩略图调整顺序（只在同一天内生效），完成后点右上角「完成」'
      : 'Drag thumbnails to reorder within a day, then tap Done at the top right';
  String get libraryStorageStats => isZh ? '存储与统计' : 'Storage & stats';

  // ---- 空态 ----
  String get libraryAlbumEmpty => isZh ? '相册还是空的' : 'Your library is empty';
  String get libraryNoFilteredContent =>
      isZh ? '没有符合筛选的内容' : 'Nothing matches these filters';
  String get libraryNoSearchResults => isZh ? '没有找到相关内容' : 'No results found';
  String get libraryImportFromSystem =>
      isZh ? '从系统相册导入' : 'Import from gallery';
  String get libraryViewSettings => isZh ? '查看设置' : 'Open settings';
  String get libraryClearFilters => isZh ? '清除筛选' : 'Clear filters';
  String get libraryClearKeyword => isZh ? '清除关键词' : 'Clear search';

  // ---- 批量动作 ----
  String get libraryToggleFavoriteAction =>
      isZh ? '收藏 / 取消收藏' : 'Favorite / Unfavorite';
  String get libraryAddToAlbum => isZh ? '添加到相册' : 'Add to album';
  String get libraryPackBundle => isZh ? '打包成项目束' : 'Pack into bundle';
  String get libraryUnpackBundle => isZh ? '拆开项目束' : 'Unpack bundle';
  String get libraryExportToGallery => isZh ? '导出到系统相册' : 'Export to gallery';

  // ---- 操作提示 ----
  String get libraryFavorited => isZh ? '已收藏' : 'Added to favorites';
  String get libraryUnfavorited => isZh ? '已取消收藏' : 'Removed from favorites';
  String libraryAddedToAlbums(int count) {
    if (isZh) return '已追加到 $count 个相册，原有归属保留';
    return count == 1
        ? 'Added to 1 album; existing memberships kept'
        : 'Added to $count albums; existing memberships kept';
  }

  String get libraryRemovedFromAllAlbums => isZh
      ? '已移出所有相册，内容进入「未分类」'
      : 'Removed from all albums; moved to Uncategorized';
  String libraryAlbumMembershipUpdated(int count) {
    if (isZh) return '已更新相册归属（共 $count 个相册）';
    return count == 1
        ? 'Album membership updated (1 album)'
        : 'Album membership updated ($count albums)';
  }

  String libraryExportedToGallery(int count) {
    if (isZh) {
      return '已导出 $count 项到系统相册（Pictures·Movies/PrivatePhotos）';
    }
    return count == 1
        ? 'Exported 1 item to Pictures·Movies/PrivatePhotos'
        : 'Exported $count items to Pictures·Movies/PrivatePhotos';
  }

  String get libraryExportFailed =>
      isZh ? '导出失败，请检查系统相册权限' : 'Export failed; check gallery permissions';

  // ---- 搜索页 ----
  String get libraryAiNotReady =>
      isZh ? 'AI 模型还没准备好' : 'The AI model is not ready yet';
  String get libraryAiFailed => isZh
      ? 'AI 语义检索失败，当前只显示文件名匹配'
      : 'AI search failed; showing filename matches only';
  String get libraryAiSearching => isZh ? '正在语义检索…' : 'Searching by meaning…';
  String get librarySearchEmptyImport => isZh
      ? '先导入照片和视频，再回来搜索。'
      : 'Import photos and videos, then come back to search.';
  String get librarySearchEmptyAiHint => isZh
      ? '换个关键词试试，或切换相册 / 类型范围。'
      : 'Try another keyword, or change the album / type scope.';
  String get librarySearchEmptyKeyword => isZh
      ? '换个关键词试试；也可以点搜索框里的 AI 图标开启语义搜索。'
      : 'Try another keyword, or tap the AI icon in the search box to search '
            'by meaning.';
  String get librarySearchEmptyFilter =>
      isZh ? '换个相册或类型再试试。' : 'Try another album or type.';
}
