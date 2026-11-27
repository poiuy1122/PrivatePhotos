// 图片 / 视频编辑器与编辑结果提示的文案。
//
// 覆盖：pages/editor/*、widgets/editor/*、utils/image_edit.dart 里会显示到
// 界面的错误文案。
import 'app_strings.dart';

/// 编辑器域文案。
extension EditorStrings on AppStrings {
  // ---- 图片编辑页 ----
  String get editorImageTitle => isZh ? '编辑图片' : 'Edit photo';
  String get editorImageLoading => isZh ? '正在载入图片…' : 'Loading photo…';
  String get editorImageSaving => isZh ? '正在保存…' : 'Saving…';
  String get editorImageMissing => isZh
      ? '图片文件不存在，可能已经被移走'
      : 'Photo file is missing; it may have been moved';
  String get editorImageEmpty => isZh ? '图片文件是空的' : 'The photo file is empty';
  String get editorImageOpenFailed =>
      isZh ? '无法打开这张图片' : 'Unable to open this photo';
  String editorImageReadFailed(Object error) =>
      isZh ? '读取图片失败：$error' : 'Failed to read photo: $error';
  String get editorPreviewRefreshFailed =>
      isZh ? '更新预览失败' : 'Failed to update preview';
  String editorPreviewRefreshFailedWith(Object error) =>
      isZh ? '更新预览失败：$error' : 'Failed to update preview: $error';
  String get editorImageExportFailed =>
      isZh ? '导出图片失败' : 'Failed to export photo';
  String get editorImageSaveFailed => isZh ? '保存失败' : 'Failed to save';
  String editorImageSaveFailedWith(Object error) =>
      isZh ? '保存失败：$error' : 'Failed to save: $error';

  // ---- 图片编辑结果（查看器轻提示） ----
  String get editorImageSavedOverwriteBundle =>
      isZh ? '已替换项目束里的这张图片' : 'Replaced this photo in the bundle';
  String get editorImageSavedOverwriteOriginal =>
      isZh ? '已覆盖原图片' : 'Original photo overwritten';
  String get editorImageSavedCopyBundle =>
      isZh ? '已另存为项目束内的新图片' : 'Saved as a new photo in the bundle';
  String get editorImageSavedCopy => isZh ? '已另存为新图片' : 'Saved as a new photo';

  // ---- 图片编辑工具 ----
  String get editorRotate => isZh ? '旋转' : 'Rotate';
  String get editorFlipHorizontal => isZh ? '水平翻转' : 'Flip horizontal';
  String get editorFlipVertical => isZh ? '垂直翻转' : 'Flip vertical';
  String get editorReset => isZh ? '重置' : 'Reset';

  // ---- 视频编辑页 ----
  String get editorVideoTitle => isZh ? '编辑视频' : 'Edit video';
  String get editorVideoLoading => isZh ? '正在载入视频…' : 'Loading video…';
  String get editorVideoExporting => isZh
      ? '正在导出视频…\n时长较长时需要一点时间'
      : 'Exporting video…\nLonger clips may take a while';
  String get editorVideoUnsupportedPlatform =>
      isZh ? '视频编辑目前仅支持 Android' : 'Video editing is currently Android-only';
  String get editorVideoMissing => isZh
      ? '视频文件不存在，可能已经被移走'
      : 'Video file is missing; it may have been moved';
  String get editorVideoPlayFailed =>
      isZh ? '无法播放这个视频' : 'Unable to play this video';
  String get editorVideoSaveFailed => isZh ? '保存视频失败' : 'Failed to save video';
  String get editorVideoUnsupported =>
      isZh ? '当前平台不支持视频编辑' : 'Video editing is not supported on this platform';
  String editorVideoExportFailed(Object error) =>
      isZh ? '视频导出失败：$error' : 'Video export failed: $error';
  String get editorVideoSavedOverwrite =>
      isZh ? '已覆盖原视频' : 'Original video overwritten';
  String get editorVideoSavedCopy => isZh ? '已另存为新视频' : 'Saved as a new video';
  String get editorVideoCropHint => isZh
      ? '拖动白框裁切画面，拖动滑杆截取片段'
      : 'Drag the white frame to crop, drag the sliders to trim';
  String editorTrimKeep(String start, String end) =>
      isZh ? '保留 $start – $end' : 'Keep $start – $end';
  String editorTrimTotal(String duration) =>
      isZh ? '共 $duration' : 'Total $duration';

  // ---- 保存方式弹层 ----
  String get editorSaveSheetTitle => isZh ? '保存编辑' : 'Save edits';
  String get editorOverwriteBundleTitle =>
      isZh ? '覆盖项目束中的这张' : 'Overwrite this item in the bundle';
  String get editorOverwriteVideoTitle =>
      isZh ? '覆盖原视频' : 'Overwrite original video';
  String get editorOverwriteImageTitle =>
      isZh ? '覆盖原图片' : 'Overwrite original photo';
  String get editorOverwriteBundleSubtitle => isZh
      ? '替换束里的这一张，顺序不变；原图内容无法恢复'
      : 'Replaces this item in the bundle; order stays the same. The original '
            'cannot be recovered';
  String get editorOverwriteSubtitle => isZh
      ? '直接替换原文件，无法撤销'
      : 'Replaces the original file; this cannot be undone';
  String get editorSaveAsNewVideoTitle => isZh ? '另存为新视频' : 'Save as new video';
  String get editorSaveAsNewImageTitle => isZh ? '另存为新图片' : 'Save as new photo';
  String get editorSaveAsNewVideoSubtitle => isZh
      ? '保留原视频；新视频加入资料库'
      : 'Keeps the original; adds the new video to your library';
  String get editorSaveAsNewImageBundleSubtitle => isZh
      ? '保留原图；新图片加入当前项目束'
      : 'Keeps the original; adds the new photo to this bundle';
  String get editorSaveAsNewImageSubtitle => isZh
      ? '保留原图；新图片加入资料库（未分类）'
      : 'Keeps the original; adds the new photo to your library (uncategorized)';

  // ---- 覆盖 / 放弃确认 ----
  String get editorOverwriteConfirmTitle =>
      isZh ? '覆盖原文件？' : 'Overwrite the original file?';
  String get editorOverwriteConfirmBundleMessage => isZh
      ? '编辑后的内容会替换项目束里的这张图片，项目束顺序不变。原图无法恢复。'
      : 'The edited result will replace this photo in the bundle. Bundle order '
            'stays the same. The original cannot be recovered.';
  String get editorOverwriteConfirmVideoMessage => isZh
      ? '编辑后的内容会直接替换原视频，原文件无法恢复。'
      : 'The edited result will replace the original video. The original file '
            'cannot be recovered.';
  String get editorOverwriteConfirmImageMessage => isZh
      ? '编辑后的内容会直接替换原图片，原文件无法恢复。'
      : 'The edited result will replace the original photo. The original file '
            'cannot be recovered.';
  String get editorOverwriteAction => isZh ? '覆盖' : 'Overwrite';
  String get editorDiscardTitle => isZh ? '放弃编辑？' : 'Discard edits?';
  String get editorDiscardMessage => isZh
      ? '当前修改还没有保存，退出后会丢失。'
      : 'Your changes are not saved and will be lost if you leave.';
  String get editorDiscardAction => isZh ? '放弃' : 'Discard';

  // ---- 图片编辑管线（utils/image_edit.dart） ----
  String get editorImageDecodeUnsupported => isZh
      ? '无法解码这张图片（可能是 HEIC 等不支持的格式）'
      : 'Unable to decode this photo (the format, such as HEIC, may be '
            'unsupported)';
  String editorImageProcessFailed(Object error) =>
      isZh ? '图片处理失败：$error' : 'Image processing failed: $error';
  String get editorPreviewCorrupted => isZh
      ? '预览图已损坏，请重新进入编辑'
      : 'The preview is corrupted; please reopen the editor';
  String editorTransformFailed(Object error) =>
      isZh ? '预览更新失败：$error' : 'Failed to update preview: $error';
  String get editorCropInvalid => isZh ? '裁切范围无效' : 'Invalid crop area';
  String editorExportFailed(Object error) =>
      isZh ? '图片导出失败：$error' : 'Image export failed: $error';
}
