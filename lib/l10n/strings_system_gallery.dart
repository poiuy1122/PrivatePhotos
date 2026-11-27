// 系统相册页、导入流程与系统相册小部件的文案。
//
// 覆盖：system_gallery_page、widgets/system/*、import_flow。
import 'app_strings.dart';
import 'strings_common.dart';

/// 系统相册与导入域文案。
extension SystemGalleryStrings on AppStrings {
  // ---- 页面标题 / 副标题 ----
  String get systemTitle => isZh ? '系统相册' : 'System gallery';
  String get systemImportSheetTitle =>
      isZh ? '从系统相册导入' : 'Import from system gallery';
  String get systemCurrentAlbum => isZh ? '当前相册' : 'This album';

  /// 副标题里「将导入到某个相册」的尾巴，前面带分隔符。
  String systemImportTarget(String albumName) =>
      isZh ? ' · 将导入到「$albumName」' : ' · Importing to "$albumName"';

  /// 副标题里的「范围 + 数量」：中文固定用「项」。
  String systemScopeCount(String scope, int count) =>
      isZh ? '$scope $count 项' : '$scope: ${itemCount(count)}';

  /// 副标题里按类型拆开的数量。
  String systemKindCount(String kind, int count) =>
      isZh ? '$kind $count 项' : '$kind: ${itemCount(count)}';

  /// 副标题里「未导入」的数量。
  String systemUnimportedItems(int count) {
    if (isZh) return '未导入 $count 项';
    return count == 1 ? '1 not imported' : '$count not imported';
  }

  String get systemUnsupportedSubtitle => isZh
      ? '当前平台不支持读取系统相册'
      : 'System gallery is not supported on this platform';
  String get systemPermissionSubtitle => isZh
      ? '需要授权才能读取照片和视频'
      : 'Permission is required to read photos and videos';

  // ---- 顶栏操作 ----
  String get systemSelectAllSemantics =>
      isZh ? '全选（长按反选）' : 'Select all (long-press to invert)';
  String get systemDeselectAllSemantics =>
      isZh ? '取消全选（长按反选）' : 'Deselect all (long-press to invert)';

  // ---- 空状态 / 错误 ----
  String get systemUnsupportedTitle =>
      isZh ? '系统相册读取仅支持 Android' : 'System gallery requires Android';
  String get systemUnsupportedMessage => isZh
      ? '当前平台无法访问系统 MediaStore。\n你依然可以在「照片」中管理已导入的内容。'
      : 'This platform cannot access the system MediaStore.\n'
            'You can still manage imported content in Photos.';
  String get systemReadFailedTitle => isZh ? '读取失败' : 'Failed to load';
  String get systemLoadFailed =>
      isZh ? '读取系统相册失败，请重试' : 'Failed to read the system gallery. Try again.';
  String get systemEmptyTitle => isZh ? '这里还没有内容' : 'Nothing here yet';
  String get systemEmptyNoMedia => isZh
      ? '系统相册里没有找到照片或视频'
      : 'No photos or videos found in the system gallery';
  String get systemEmptyFiltered =>
      isZh ? '当前筛选条件下没有内容' : 'No items match the current filters';
  String get systemPermissionDenied => isZh
      ? '未获得相册权限，可以在系统设置中开启后重试'
      : 'Gallery permission not granted. Enable it in system settings and try '
            'again.';

  // ---- 取消勾选已导入项时的确认 ----
  String systemDeselectedTitle(int count) {
    if (isZh) return '有 $count 项已导入的内容被取消勾选';
    return count == 1
        ? '1 imported item was deselected'
        : '$count imported items were deselected';
  }

  String get systemDeselectedBody => isZh
      ? '这些内容当初是从系统相册导入到应用里的。要顺手把应用内的副本移到「最近删除」吗？系统相册里的原文件不会动。'
      : 'These items were imported into the app from the system gallery. Do you '
            'also want to move the app copies to Recently deleted? The '
            'originals in the system gallery will not be touched.';
  String get systemKeepAndImport => isZh ? '保留并导入' : 'Keep and import';
  String get systemRemoveCopiesAndImport =>
      isZh ? '移除应用内副本后导入' : 'Remove app copies and import';

  String systemCopiesTrashed(int count) {
    if (isZh) return '已把 $count 项应用内副本移到「最近删除」';
    return count == 1
        ? 'Moved 1 app copy to Recently deleted'
        : 'Moved $count app copies to Recently deleted';
  }

  // ---- 权限说明 ----
  String get systemPartialAccessBanner => isZh
      ? '系统只允许访问部分照片，列表可能不完整。'
      : 'Only some photos are accessible; the list may be incomplete.';
  String get systemAllowMore => isZh ? '允许更多' : 'Allow more';
  String get systemPartialPermissionTitle =>
      isZh ? '仅授权了部分照片' : 'Only some photos allowed';
  String get systemPermissionRequiredTitle =>
      isZh ? '需要相册权限' : 'Gallery permission needed';
  String get systemPermissionGateBody => isZh
      ? '授予相册权限后，「PrivatePhotos」可以读取系统相册里的照片和视频，'
            '再把选中的内容复制到本应用中。\n\n'
            '应用只会在你主动操作时读取；删除系统相册中的文件也需要你在系统弹窗里确认。'
      : 'After you grant gallery access, PrivatePhotos can read photos and '
            'videos from the system gallery and copy the items you select into '
            'the app.\n\n'
            'The app only reads when you take action, and deleting files from '
            'the system gallery still requires your confirmation in the system '
            'dialog.';
  String get systemReselectPhotos =>
      isZh ? '重新选择可访问的照片' : 'Choose accessible photos';
  String get systemAllowGalleryAccess =>
      isZh ? '允许访问相册' : 'Allow gallery access';
  String get systemAndroid13Note => isZh
      ? 'Android 13 及以上会分别请求「图片」和「视频」权限。'
      : 'Android 13 and later request photo and video permissions separately.';

  // ---- 筛选条 ----
  String get systemFilterType => isZh ? '类型' : 'Type';
  String get systemUnimported => isZh ? '未导入' : 'Not imported';
  String systemUnimportedChip(int count) =>
      isZh ? '未导入 $count' : '$count not imported';

  // ---- 多选操作条 ----
  String systemSelectedCount(int count) {
    if (isZh) return '已选 $count 项';
    return count == 1 ? '1 selected' : '$count selected';
  }

  String get systemPickDone => isZh ? '选好了' : 'Done';
  String get systemImportToApp => isZh ? '导入到应用' : 'Import to app';

  // ---- 导入选项弹层 ----
  String get systemImportToAlbum => isZh ? '导入到相册' : 'Import to album';

  /// 已选相册名的拼接：中文用顿号，英文用逗号加空格。
  String systemAlbumNameList(List<String> names) =>
      names.join(isZh ? '、' : ', ');

  String get systemNoAlbumSelected =>
      isZh ? '不放入相册（归入未分类）' : 'No album (goes to Uncategorized)';

  /// 「导入 N 项」：标题与按钮共用。
  String systemImportCount(int count) =>
      isZh ? '导入 $count 项' : 'Import ${itemCount(count)}';

  String get systemImportDescription => isZh
      ? '照片和视频会复制到应用自己的目录，之后即使系统相册里删掉也能继续查看。'
      : "Photos and videos are copied into the app's own folder, so they stay "
            'viewable even if removed from the system gallery.';
  String get systemTargetAlbum =>
      isZh ? '目标相册（可多选）' : 'Target albums (multiple)';
  String get systemDeleteFromSystemTitle => isZh
      ? '导入后从系统相册删除原文件'
      : 'Delete originals from the system gallery after import';
  String get systemDeleteFromSystemSubtitle => isZh
      ? '系统会弹出确认框，确认后系统相册里的这些项目会被移除'
      : 'A system confirmation will appear; confirmed items are removed from '
            'the system gallery';

  /// 勾了删除却一项都没删掉时的补充说明（前置换行，接在摘要后面）。
  String get systemDeleteNotRemovedNote => isZh
      ? '\n已导入，但系统相册未删除（可能取消了系统确认）'
      : '\nImported, but not deleted from the system gallery (the system '
            'confirmation may have been cancelled)';

  // ---- 导入进度 ----
  String get systemImportingTitle => isZh ? '正在导入' : 'Importing';
  String get systemPreparing => isZh ? '准备中…' : 'Preparing…';
  String systemProcessingFile(String name) =>
      isZh ? '正在处理 $name' : 'Processing $name';
}
