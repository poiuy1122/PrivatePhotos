// 看图页与批量选择条 / 操作的文案。
//
// 覆盖：viewer_page、widgets/viewer/*、selection_app_bar、delete_selection、
// bulk_actions。
//
// 中文文案保持改造前的逐字写法（测试与既有截图都按中文断言）；英文按自然
// 语序重写，数量类文案在 isZh 分支之外再按单复数切换。
import 'app_strings.dart';

/// 看图与选择域文案。
extension ViewerStrings on AppStrings {
  // ---- 查看器通用状态 ----
  String get viewerContentsDeleted => isZh ? '内容已被删除' : 'Content deleted';

  /// 相似度角标；分数由调用方用 formatSimilarity 格式化后传入。
  String viewerSimilarity(String score) =>
      isZh ? '相似度 $score' : 'Similarity $score';

  // ---- 顶栏：类型与位置 ----
  String get viewerPhotoType => isZh ? '图片' : 'Photo';
  String get viewerVideoType => isZh ? '视频' : 'Video';

  /// 顶栏副标题里的项目束类型：中文报张数，英文按单复数切换。
  String viewerBundleLabel(int count) {
    if (isZh) return '项目束 · $count 张';
    return count == 1 ? 'Bundle · 1 photo' : 'Bundle · $count photos';
  }

  // ---- 顶栏菜单 ----
  String get viewerRestoreThis => isZh ? '恢复这一项' : 'Restore this item';
  String get viewerDetails => isZh ? '详细信息' : 'Details';
  String get viewerExportToGallery =>
      isZh ? '导出到系统相册' : 'Export to system gallery';
  String get viewerUnpackMenu => isZh ? '拆开项目束' : 'Unpack bundle';
  String get viewerRemoveFromBundleMenu =>
      isZh ? '将当前图片移出项目束' : 'Remove current photo from bundle';

  // ---- 详细信息面板 ----
  String get viewerInfoFileName => isZh ? '文件名' : 'File name';
  String get viewerInfoType => isZh ? '类型' : 'Type';
  String get viewerInfoSize => isZh ? '大小' : 'Size';
  String get viewerInfoResolution => isZh ? '分辨率' : 'Resolution';
  String get viewerInfoDuration => isZh ? '时长' : 'Duration';
  String get viewerInfoTakenAt => isZh ? '拍摄时间' : 'Taken';
  String get viewerInfoAddedAt => isZh ? '加入应用' : 'Added to app';
  String get viewerInfoOriginId => isZh ? '系统相册 ID' : 'System gallery ID';
  String get viewerInfoPath => isZh ? '存储路径' : 'Storage path';

  // ---- 导出 ----
  String get viewerExportFailed => isZh ? '导出失败' : 'Export failed';

  String viewerExportedToGallery(String folder) => isZh
      ? '已导出到系统相册：$folder/PrivatePhotos'
      : 'Exported to the system gallery: $folder/PrivatePhotos';

  String viewerBundleExportedToGallery(int count, String folder) {
    if (isZh) {
      return '已把项目束里的 $count 张图片导出到系统相册：$folder/PrivatePhotos';
    }
    final photos = count == 1 ? '1 photo' : '$count photos';
    return 'Exported $photos from the bundle to the system gallery: '
        '$folder/PrivatePhotos';
  }

  // ---- 解开项目束 ----
  String get viewerUnpackTitle => isZh ? '解开项目束' : 'Unpack bundle';
  String get viewerUnpackConfirm => isZh ? '解开' : 'Unpack';

  String viewerUnpackMessage(int count) {
    if (isZh) return '内部 $count 张图片会回到「图片」页，项目束本身消失。';
    return count == 1
        ? 'The 1 photo inside will return to Photos, and the bundle will '
              'disappear.'
        : 'The $count photos inside will return to Photos, and the bundle '
              'will disappear.';
  }

  String viewerUnpackedSnack(int count) {
    if (isZh) return '已解开项目束，$count 张图片回到「图片」页';
    return count == 1
        ? 'Bundle unpacked; 1 photo returned to Photos'
        : 'Bundle unpacked; $count photos returned to Photos';
  }

  // ---- 从项目束移出一张 ----
  String get viewerCannotRemovePhoto =>
      isZh ? '项目束里还没有可以移出的图片' : 'No photo in this bundle can be removed';

  String get viewerRemoveTitle => isZh ? '移出项目束' : 'Remove from bundle';
  String get viewerRemoveConfirm => isZh ? '移出' : 'Remove';

  String get viewerRemoveLastMessage => isZh
      ? '这是项目束里的最后一张图片，移出后项目束会消失，图片回到「图片」页。'
      : 'This is the last photo in the bundle. Removing it will delete the '
            'bundle; the photo returns to Photos.';

  String viewerRemoveMessage(String fileName) => isZh
      ? '「$fileName」会移出项目束，回到「图片」页；项目束与其余图片保留。'
      : '"$fileName" will be removed from the bundle and return to Photos; '
            'the bundle and its other photos stay.';

  String get viewerRemovedOne =>
      isZh ? '已把这张图片移出项目束' : 'Photo removed from the bundle';

  String get viewerRemovedLast =>
      isZh ? '已移出最后一张图片，项目束已消失' : 'Last photo removed; the bundle is gone';

  // ---- 删除 / 恢复 ----
  String get viewerDeleteTitle => isZh ? '删除这一项' : 'Delete this item';

  /// 删除说明；与 delete_selection 的单项说明共用同一句中文。
  String get viewerDeleteMessage => isZh
      ? '删除后会先移入「最近删除」，30 天内可以恢复。'
      : 'It will be moved to Recently deleted and can be restored within '
            '30 days.';

  String viewerDeletedFromSystem(int removed) {
    // 中文保持改造前的固定「1 项」写法。
    if (isZh) return '已移入最近删除，并从系统相册移除 1 项';
    final items = removed == 1 ? '1 item' : '$removed items';
    return 'Moved to Recently deleted and removed $items from the system '
        'gallery';
  }

  String viewerDeletedBundle(int count) {
    if (isZh) return '已把项目束和内部 $count 张图片移入最近删除';
    return count == 1
        ? 'Moved the bundle and its 1 photo to Recently deleted'
        : 'Moved the bundle and its $count photos to Recently deleted';
  }

  String get viewerDeletedSnack => isZh
      ? '已移入最近删除，30 天内可恢复'
      : 'Moved to Recently deleted; restorable within 30 days';

  String get viewerRestored => isZh ? '已恢复这一项' : 'Item restored';
  String get viewerRestoreFailed => isZh ? '恢复失败' : 'Restore failed';

  // ---- 编辑与项目束信息 ----
  String get viewerCannotEdit =>
      isZh ? '项目束里还没有可以编辑的图片' : 'No photo in this bundle can be edited';

  String viewerBundleInfoPath(int count) {
    if (isZh) return '项目束 · 内部 $count 张图片（不占用额外空间）';
    return count == 1
        ? 'Bundle · 1 photo inside (no extra space used)'
        : 'Bundle · $count photos inside (no extra space used)';
  }

  // ---- 视频舞台 ----
  String get viewerVideoMissing => isZh ? '视频文件不存在' : 'Video file not found';
  String get viewerVideoPlaybackFailed =>
      isZh ? '无法播放该视频' : 'Unable to play this video';
  String get viewerSpeedBoost => isZh ? '2× 倍速播放中' : 'Playing at 2×';

  /// 项目束底部缩略图条的状态行；[index] 从 0 开始。
  String viewerBundleStripStatus(int total, int index) {
    if (isZh) {
      return '项目束 · $total 张 · 第 ${index + 1} 张（长按缩略图可调整顺序）';
    }
    final count = total == 1 ? '1 photo' : '$total photos';
    return 'Bundle · $count · ${index + 1} of $total (long-press to reorder)';
  }

  String get viewerBundleEmpty => isZh ? '项目束是空的' : 'This bundle is empty';

  // ---- 照片舞台 ----
  String get viewerPhotoOpenFailed =>
      isZh ? '无法打开这张图片' : 'Unable to open this photo';

  // ---- 批量选择条 ----
  String get viewerSelectAllHint =>
      isZh ? '全选（长按反选）' : 'Select all (long-press to invert)';
  String get viewerDeselectAllHint =>
      isZh ? '取消全选（长按反选）' : 'Deselect all (long-press to invert)';

  // ---- 批量删除 ----
  String viewerDeleteCount(int count) {
    if (isZh) return '删除 $count 项';
    return count == 1 ? 'Delete 1 item' : 'Delete $count items';
  }

  String viewerDeleteAlbumMessage(String albumName) => isZh
      ? '将从「$albumName」和照片时间线中移除，删除后会先移入「最近删除」，'
            '30 天内可以恢复。'
      : 'It will be removed from "$albumName" and the photo timeline, then '
            'moved to Recently deleted and can be restored within 30 days.';

  String viewerDeletedWithSystem(int count, int removed) {
    if (isZh) return '已删除 $count 项，并从系统相册移除 $removed 项';
    final items = count == 1 ? '1 item' : '$count items';
    final copies = removed == 1 ? '1 item' : '$removed items';
    return 'Deleted $items and removed $copies from the system gallery';
  }

  String viewerDeletedRecoverable(int count) {
    if (isZh) return '已删除 $count 项，可在「最近删除」找回 30 天';
    return count == 1
        ? '1 item deleted; recover it from Recently deleted within 30 days'
        : '$count items deleted; recover them from Recently deleted within '
              '30 days';
  }

  // ---- 批量打包 / 拆开项目束 ----
  String get viewerCannotPackEmpty =>
      isZh ? '先选中几张图片再打包' : 'Select some photos to pack first';

  String viewerPackedSnack(int count) {
    if (isZh) return '已打包成项目束：$count 张图片';
    return count == 1
        ? 'Packed into a bundle: 1 photo'
        : 'Packed into a bundle: $count photos';
  }

  String viewerUnpackedBundles(int bundles, int images) {
    if (isZh) {
      return bundles == 1
          ? '已拆开项目束，$images 张图片回到「图片」页'
                '（当前视图若有筛选，可能要先切到「全部」才看得到）'
          : '已拆开 $bundles 个项目束，$images 张图片回到「图片」页'
                '（当前视图若有筛选，可能要先切到「全部」才看得到）';
    }
    final bundlePart = bundles == 1
        ? 'Bundle unpacked'
        : '$bundles bundles unpacked';
    final imagePart = images == 1
        ? '1 photo returned to Photos'
        : '$images photos returned to Photos';
    final pronoun = images == 1 ? 'it' : 'them';
    return '$bundlePart: $imagePart (if a filter is active, switch to All '
        'to see $pronoun)';
  }
}
