// 数据层文案：仓库 / 模型抛给界面的错误、轻提示摘要与默认名称。
//
// 这些代码大多拿不到 BuildContext（GalleryRepository、媒体模型、原生通道、
// 日志解析都在页面树之外），统一通过 AppStrings.current 取当前语言；默认
// 中文，保证未启动 MyApp 的测试与工具脚本行为不变。
//
// 扩展名 DataStrings；所有成员统一加 data 前缀，避免与页面文案里同名的
// getter 冲突（l10n.dart 会把所有扩展一起导出）。
import 'app_strings.dart';

/// 数据层与模型使用的文案。
extension DataStrings on AppStrings {
  // ---- 导入摘要 ----
  String dataImportImported(int count) =>
      isZh ? '已导入 $count 项' : '$count imported';

  String dataImportSkipped(int count) => isZh
      ? '跳过重复 $count 项'
      : (count == 1 ? '1 duplicate skipped' : '$count duplicates skipped');

  String dataImportFailed(int count) =>
      isZh ? '失败 $count 项' : (count == 1 ? '1 failed' : '$count failed');

  String dataImportRemovedFromSystem(int count) =>
      isZh ? '已从系统相册删除 $count 项' : '$count removed from system gallery';

  String get dataImportEmpty => isZh ? '没有可导入的内容' : 'Nothing to import';

  /// 摘要分句的连接符：中文用全角逗号，英文用逗号加空格。
  String get dataImportSeparator => isZh ? '，' : ', ';

  // ---- 演示数据摘要 ----
  String dataDemoSeedSummary(int count) => isZh
      ? '已生成 $count 张演示图片'
      : (count == 1
            ? 'Generated 1 demo photo'
            : 'Generated $count demo photos');

  // ---- 默认名称 ----
  String get dataNewAlbumName => isZh ? '新相册' : 'New album';

  String get dataUntitledName => isZh ? '未命名' : 'Untitled';

  String get dataDefaultAlbumName => isZh ? '相册' : 'Album';

  String get dataDefaultSystemAlbumName => isZh ? '系统相册' : 'System album';

  /// 编辑器另存时原文件名清洗后为空时的兜底名。
  String get dataMediaFallbackName => isZh ? '媒体' : 'Media';

  /// 图片 / 视频另存文件名里的「编辑」后缀（含下划线）。
  String get dataEditedSuffix => isZh ? '_编辑' : '_edited';

  /// 项目束的默认展示名；内部图片数随打包 / 移出变化。
  String dataBundleName(int count) {
    if (isZh) return '项目束 · $count 张';
    return count == 1 ? 'Bundle · 1 photo' : 'Bundle · $count photos';
  }

  // ---- 媒体类型标签 ----
  String get dataKindImage => isZh ? '图片' : 'Photo';

  String get dataKindVideo => isZh ? '视频' : 'Video';

  String get dataKindBundle => isZh ? '项目束' : 'Bundle';

  // ---- 相册卡片样式 ----
  String get dataCardStyleClassic => isZh ? '默认' : 'Default';
  String get dataCardStyleStacked => isZh ? '层叠' : 'Stacked';
  String get dataCardStyleFan => isZh ? '扇形' : 'Fan';
  String get dataCardStyleScatter => isZh ? '散落' : 'Scatter';
  String get dataCardStyleCollage => isZh ? '拼贴' : 'Collage';
  String get dataCardStyleFilm => isZh ? '胶片' : 'Film';
  String get dataCardStyleCarousel => isZh ? '环形' : 'Ring';
  String get dataCardStyleStaircase => isZh ? '阶梯堆' : 'Staircase';
  String get dataCardStyleSpiral => isZh ? '螺旋' : 'Spiral';
  String get dataCardStyleCube => isZh ? '立方' : 'Cube';
  String get dataCardStyleWaterfall => isZh ? '瀑布' : 'Waterfall';
  String get dataCardStyleAccordion => isZh ? '手风琴' : 'Accordion';
  String get dataCardStyleFocusGrid => isZh ? '焦点网格' : 'Focus grid';
  String get dataCardStyleVinyl => isZh ? '黑胶' : 'Vinyl';
  String get dataCardStyleStamp => isZh ? '邮票' : 'Stamp';
  String get dataCardStyleWindowsFolder => isZh ? '文件夹' : 'Folder';

  // ---- 相册卡片文字位置 ----
  String get dataCardTextAlignLeft => isZh ? '靠左' : 'Left';
  String get dataCardTextAlignCenter => isZh ? '居中' : 'Center';
  String get dataCardTextAlignRight => isZh ? '靠右' : 'Right';

  // ---- 图片 / 视频编辑保存 ----
  String get dataEditorStorageNotReady =>
      isZh ? '存储目录还没准备好，请稍后再试' : 'Storage is not ready yet; try again later';

  String get dataEditorImageEmpty =>
      isZh ? '编辑后的图片是空的' : 'The edited image is empty';

  /// 图片 / 项目束里引用的条目已经不存在时的统一提示。
  String get dataImageMissing =>
      isZh ? '这张图片已经不在资料库里了' : 'This photo is no longer in the library';

  String get dataEditorImageSaveFailed => isZh
      ? '保存图片失败，请检查存储空间'
      : 'Failed to save the image; check available storage';

  String get dataVideoMissing =>
      isZh ? '这个视频已经不在资料库里了' : 'This video is no longer in the library';

  String get dataEditorVideoEmpty =>
      isZh ? '编辑后的视频文件不存在或为空' : 'The edited video file is missing or empty';

  String get dataEditorVideoSaveFailed => isZh
      ? '保存视频失败，请检查存储空间'
      : 'Failed to save the video; check available storage';

  // ---- 项目束操作 ----
  String get dataBundleNeedImages =>
      isZh ? '先选中几张图片再打包' : 'Select some photos to bundle first';

  String get dataBundleItemMissing => isZh
      ? '有内容已经不在库里了'
      : 'Some of the selected items are no longer in the library';

  String get dataBundleVideoUnsupported =>
      isZh ? '视频不能打包成项目束' : 'Videos cannot be bundled';

  String get dataBundleBundleMissing =>
      isZh ? '项目束已经不在库里了' : 'This bundle is no longer in the library';

  String get dataBundleChildMissing =>
      isZh ? '这张图片不在项目束里' : 'This photo is not in the bundle';

  // ---- 开发者页演示数据 ----
  String get dataDeveloperStorageNotReady =>
      isZh ? '存储目录尚未就绪，请稍后重试' : 'Storage is not ready yet; please retry later';

  String dataDeveloperSeedFailed(Object error) =>
      isZh ? '生成演示图片失败：$error' : 'Failed to generate demo photos: $error';

  String get dataDeveloperSeedWriteFailed => isZh
      ? '演示图片写入失败，请检查存储空间'
      : 'Failed to write demo photos; check available storage';

  // ---- 原生通道 / 演示图片 ----
  String get dataNativeVideoEditAndroidOnly => isZh
      ? '视频编辑目前仅支持 Android'
      : 'Video editing is currently supported on Android only';

  String get dataNativeExportUnsupported => isZh
      ? '当前平台不支持导出到系统相册'
      : 'This platform does not support exporting to the system gallery';

  String get dataNativeExportNoResult =>
      isZh ? '系统相册未返回写入结果' : 'The system gallery did not return a write result';

  String get dataDemoImageEncodeFailed =>
      isZh ? '演示图片编码失败' : 'Failed to encode the demo image';

  // ---- 日志查看器 ----
  String get dataLogEmptyEntry => isZh ? '（空记录）' : '(empty entry)';

  String get dataLogSession => isZh ? '启动' : 'Launch';

  String get dataLogError => isZh ? '异常' : 'Error';
}
