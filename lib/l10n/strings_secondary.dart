// 关于 / 鸣谢 / 开发者 / 日志 / 统计 / 回收站 / 彩蛋页与背景编辑器的文案。
//
// 覆盖：about_page、credits_page、developer_page、log_viewer_page、
// stats_page、trash_page、easter_egg_page、widgets/background_editor、main.dart
// 的错误兜底页。
//
// 命名：所有成员统一加 secondary 前缀，避免与其它扩展定义同名 getter 后
// 在页面里产生调用歧义；跨页面复用的几句（日志未初始化、无可复制内容等）
// 也放在这里，不再拆第四个文件。
import 'app_strings.dart';
import 'strings_common.dart';

/// 次级页面域文案。
extension SecondaryStrings on AppStrings {
  // ---- 跨页面复用 ----
  /// 路径 / 文件尚未初始化时的短占位。
  String get secondaryLogNotInitialized => isZh ? '尚未初始化' : 'Not initialized';

  /// 日志文件本身尚未初始化。
  String get secondaryLogFileNotInitialized =>
      isZh ? '日志文件尚未初始化' : 'Log file not initialized';

  /// 读取日志失败；[error] 原样拼进去，便于用户把异常发给开发者。
  String secondaryLogReadFailed(Object error) =>
      isZh ? '读取日志失败：$error' : 'Failed to read log: $error';

  /// 剪贴板操作用：没有可复制的内容。
  String get secondaryNoCopyContent => isZh ? '没有可复制的内容' : 'Nothing to copy';

  /// 复制日志路径成功。
  String get secondaryLogPathCopied => isZh ? '日志路径已复制' : 'Log path copied';

  // ---- 关于页 ----
  String secondaryAboutVersion(String version) =>
      isZh ? '版本 $version' : 'Version $version';
  String get secondaryAboutLocalOnly => isZh
      ? '照片、视频、相册与索引只保存在本机,没有云空间'
      : 'Photos, videos, albums and the index stay on this device; there is '
            'no cloud storage';
  String get secondaryAboutNetwork => isZh
      ? '联网只发生在主动下载 AI 模型（Hugging Face / hf-mirror）或打开外部链接时：'
            '前者由应用下载模型，后者交给系统浏览器。模型与结果只在本地运行与储存'
      : 'Network access only happens when downloading AI models '
            '(Hugging Face / hf-mirror) or opening external links: the app '
            'downloads models, and links open in the system browser. Models and '
            'results run and stay only on this device';
  String get secondaryAboutGithubOnly => isZh
      ? '本应用与源码只在Github发布,请警惕其他来源'
      : 'The app and its source code are published only on GitHub; beware of '
            'other sources';
  String get secondaryAboutMit => isZh
      ? '本应用为开源项目,遵循 MIT 许可证'
      : 'This app is open source under the MIT License';
  String get secondaryAboutPositioning => isZh
      ? '本软件定位是注重UI的隐私化相册,仅做最低级别的隐私保护'
      : 'This is a UI-focused private album that provides only a basic level '
            'of privacy protection';
  String get secondaryAboutDisclaimer => isZh
      ? '本软件按"原样"提供，作者不对使用本软件造成的任何损失和伤害承担责任'
      : 'This software is provided "as is"; the author is not liable for any '
            'loss or damage caused by using it';
  String get secondaryAboutCreditsSection =>
      isZh ? '鸣谢与许可' : 'Credits and licenses';
  String get secondaryAboutGithubEntryTitle =>
      isZh ? 'GitHub 仓库' : 'GitHub repository';
  String get secondaryAboutGithubEntrySubtitle =>
      isZh ? '源码与发布版本' : 'Source code and releases';
  String get secondaryAboutCreditsEntryTitle =>
      isZh ? '鸣谢、声明与开源许可' : 'Credits, notices and open-source licenses';
  String get secondaryAboutCreditsEntrySubtitle => isZh
      ? '第三方组件、AI 模型、厂商条款与完整许可证'
      : 'Third-party components, AI models, vendor terms and full licenses';

  // ---- 鸣谢与许可页 ----
  String get secondaryCreditsTitle => isZh ? '鸣谢与许可' : 'Credits and licenses';
  String secondaryCreditsLegalese(String copyright) => isZh
      ? '$copyright\n第三方组件按各自许可证分发。'
      : '$copyright\nThird-party components are distributed under their '
            'respective licenses.';
  String get secondaryCreditsIntro => isZh
      ? '本应用使用了以下开源软件与第三方组件，感谢所有作者与维护者。'
            '本页是摘要，完整许可文本请从页面底部打开；来源链接可点击'
            '跳转浏览器，长按可复制地址。'
      : 'This app uses the following open-source software and third-party '
            'components. Thanks to all authors and maintainers. This page is a '
            'summary; open the full license texts at the bottom. Tap a source '
            'link to open it in a browser, or long-press to copy its address.';
  String get secondaryCreditsSectionCredits => isZh ? '鸣谢' : 'Credits';
  String get secondaryCreditsSectionNotices => isZh ? '声明' : 'Notices';
  String get secondaryCreditsSectionLicenses => isZh ? '许可' : 'Licenses';
  String get secondaryCreditsGroupFramework =>
      isZh ? '框架与运行时' : 'Framework and runtime';
  String get secondaryCreditsGroupDartPackages =>
      isZh ? 'Dart 第三方包' : 'Dart packages';
  String get secondaryCreditsGroupAi =>
      isZh ? 'AI 组件与模型' : 'AI components and models';
  String get secondaryCreditsGroupAndroid =>
      isZh ? 'Android 系统组件' : 'Android system components';
  String get secondaryCreditsTransitiveDeps => isZh
      ? 'http / intl / connectivity_plus 等传递依赖'
      : 'http / intl / connectivity_plus and transitive dependencies';
  String get secondaryCreditsEmbeddingGemma =>
      isZh ? 'EmbeddingGemma 2（740M）' : 'EmbeddingGemma 2 (740M)';
  String get secondaryCreditsGemmaPolicyLicense =>
      isZh ? '使用政策（部署需遵守）' : 'Usage policy (deployment must comply)';
  String get secondaryCreditsMedia3 => isZh
      ? 'AndroidX / Kotlin / Media3（ExoPlayer）'
      : 'AndroidX / Kotlin / Media3 (ExoPlayer)';
  String get secondaryCreditsMplNote => isZh
      ? 'MPL-2.0 只作用于 dbus 与 nm 自身的文件；本应用未修改这些包。'
            '完整逐包清单与文本见底部「查看完整开源许可」。'
      : 'MPL-2.0 applies only to files in dbus and nm themselves; this app does '
            'not modify those packages. See "View full open-source licenses" at '
            'the bottom for the complete package list and texts.';
  String get secondaryCreditsAndroidNote => isZh
      ? '这些库的许可证与 NOTICE 由 Gradle 合并进 APK；'
            '请勿移除 APK 内的 META-INF 声明文件。'
      : 'Licenses and NOTICE files for these libraries are merged into the APK '
            'by Gradle; do not remove the META-INF notice files from the APK.';
  String get secondaryCreditsNoticeGoogle => isZh
      ? '本应用与 Google 及其关联公司无隶属、赞助或背书关系。'
      : 'This app is not affiliated with, sponsored by or endorsed by Google '
            'or its affiliates.';
  String get secondaryCreditsNoticeTrademarks => isZh
      ? 'Gemma、EmbeddingGemma 等名称与商标归各自所有者；'
            '本应用仅在说明兼容性时使用这些名称。'
      : 'Names and trademarks such as Gemma and EmbeddingGemma belong to their '
            'respective owners; this app uses them only to describe '
            'compatibility.';
  String get secondaryCreditsNoticeModel => isZh
      ? 'EmbeddingGemma 2 模型权重由 Hugging Face 上的 '
            'litert-community 仓库提供，按 Apache-2.0 许可使用；'
            '模型卡还要求部署遵守 Gemma Prohibited Use Policy'
            '（链接见上方「AI 组件与模型」）。'
            '模型在本机运行，输出不代表本应用观点，准确性不作保证。'
      : 'EmbeddingGemma 2 model weights are provided by the litert-community '
            'repository on Hugging Face and used under the Apache-2.0 license; '
            'the model card also requires deployments to follow the Gemma '
            'Prohibited Use Policy (link under "AI components and models" '
            'above). The model runs on this device; its output does not '
            'represent the views of this app, and accuracy is not guaranteed.';
  String get secondaryCreditsNoticeOwnership => isZh
      ? '第三方组件的许可不改变本应用自身代码的版权；'
            '本应用代码的版权归「PrivatePhotos」所有。'
      : 'Third-party licenses do not change the copyright of this app\'s own '
            'code, which belongs to PrivatePhotos.';
  String get secondaryCreditsNoticeSummary => isZh
      ? '本页是摘要，不构成法律意见；以完整许可文本和组件随附条款为准。'
      : 'This page is a summary and not legal advice; the full license texts '
            'and the terms shipped with each component prevail.';
  String get secondaryCreditsLicensesIntro => isZh
      ? 'Flutter 会汇总应用内 Dart / Flutter 包的 LICENSE 与 '
            'NOTICES（包括插件随包的 LiteRT NOTICE）。'
            '点击下方按钮查看完整文本。'
      : 'Flutter collects the LICENSE and NOTICES files of the Dart / Flutter '
            'packages in the app, including the LiteRT NOTICE bundled with the '
            'plugin. Tap the button below to view the full texts.';
  String get secondaryCreditsViewFullLicenses =>
      isZh ? '查看完整开源许可' : 'View full open-source licenses';
  String get secondaryCreditsLinkOpenFailed =>
      isZh ? '没有可以打开这个链接的应用' : 'No app is available to open this link';
  String get secondaryCreditsLinkCopied => isZh ? '链接已复制' : 'Link copied';

  // ---- 开发者测试页 ----
  String get secondaryDeveloperNotice => isZh
      ? '仅用于调试。演示数据只会操作 devseed_ 前缀的记录，'
            '「暂停动画」只在本次运行生效。'
      : 'For debugging only. Demo data only touches records with the devseed_ '
            'prefix, and "Pause animations" applies only to this run.';
  String get secondaryDeveloperSectionDiagnostics =>
      isZh ? '诊断' : 'Diagnostics';
  String get secondaryDeveloperSectionAnimation => isZh ? '动画' : 'Animation';
  String get secondaryDeveloperSectionCrash => isZh ? '崩溃测试' : 'Crash test';
  String get secondaryDeveloperSectionDemo => isZh ? '演示数据' : 'Demo data';
  String get secondaryDeveloperLogTitle => isZh ? '界面异常日志' : 'UI error log';
  String get secondaryDeveloperOpenLogViewer =>
      isZh ? '打开日志查看器' : 'Open log viewer';
  String get secondaryDeveloperCopyLastError =>
      isZh ? '复制最近错误' : 'Copy last error';
  String get secondaryDeveloperLastErrorCopied =>
      isZh ? '最近错误已复制' : 'Last error copied';
  String get secondaryDeveloperLastErrorTitle =>
      isZh ? '最近一次界面构建异常' : 'Most recent UI build error';
  String get secondaryDeveloperNoLastError => isZh
      ? '本次运行还没有捕获到界面构建异常。'
      : 'No UI build errors have been captured this run.';
  String get secondaryDeveloperPauseAnimations =>
      isZh ? '暂停氛围动画' : 'Pause atmosphere animations';
  String get secondaryDeveloperPausedSubtitle => isZh
      ? '雪 / 月光 / 雷雨 / 玻璃流光已冻结在当前位置'
      : 'Snow / moonlight / thunderstorm / glass shimmer are frozen in place';
  String get secondaryDeveloperUnpausedSubtitle =>
      isZh ? '冻结全部氛围动画' : 'Freeze all atmosphere animations';
  String get secondaryDeveloperPauseNote =>
      isZh ? '重启应用后自动恢复。' : 'Resumes automatically after an app restart.';
  String get secondaryDeveloperCrashIntro => isZh
      ? '让下方区域在 build 时抛异常，验证 ErrorWidget 兜底页、'
            '复制按钮与 ui-error.log 是否正常。'
      : 'Make the area below throw during build to verify the ErrorWidget '
            'fallback, copy button and ui-error.log.';
  String get secondaryDeveloperTriggerCrash =>
      isZh ? '触发构建异常' : 'Trigger build error';
  String get secondaryDeveloperRecover => isZh ? '恢复' : 'Recover';
  String get secondaryDeveloperCrashHint => isZh
      ? '异常摘要会出现在上方「最近错误」里，完整堆栈写入 ui-error.log，'
            '可点「打开日志查看器」逐条展开。'
      : 'The error summary appears under "Last error" above; the full stack goes '
            'to ui-error.log and can be expanded in the log viewer.';
  String secondaryDeveloperDemoCurrent(int images) => isZh
      ? '当前：$images 张演示图片'
      : 'Current: $images demo ${images == 1 ? 'photo' : 'photos'}';
  String secondaryDeveloperDemoCurrentWithAlbums(int images, int albums) => isZh
      ? '当前：$images 张演示图片 · $albums 个演示相册'
      : 'Current: $images demo ${images == 1 ? 'photo' : 'photos'} · '
            '$albums demo ${albums == 1 ? 'album' : 'albums'}';
  String get secondaryDeveloperDemoIntro => isZh
      ? '生成 24 张不同比例的渐变图，重复生成会先删掉旧的 '
            'devseed_ 数据，不会影响你自己的照片与相册。'
      : 'Creates 24 gradient images in different aspect ratios. Re-running '
            'removes the old devseed_ data first and never touches your own '
            'photos or albums.';
  String get secondaryDeveloperSeedDemo =>
      isZh ? '生成演示内容' : 'Generate demo content';
  String get secondaryDeveloperClearDemo =>
      isZh ? '清除演示内容' : 'Clear demo content';
  String secondaryDeveloperSeedDone(int count) => isZh
      ? '已生成 $count 张演示图片'
      : 'Created $count demo ${count == 1 ? 'photo' : 'photos'}';

  /// 失败原因来自数据层，中文原样透出；英文补一句来源说明。
  String secondaryDeveloperSeedFailed(String error) =>
      isZh ? error : 'Could not create demo content: $error';
  String get secondaryDeveloperDemoNothingToClear =>
      isZh ? '没有演示内容需要清除' : 'No demo content to clear';
  String secondaryDeveloperDemoCleared(int count) => isZh
      ? '已清除 $count 项演示内容'
      : 'Cleared $count demo ${count == 1 ? 'item' : 'items'}';
  String get secondaryDeveloperLogStatusEmpty => isZh
      ? '文件尚未生成（本次运行还没有写入异常）'
      : 'File not created yet (no errors written this run)';
  String secondaryDeveloperLogStatus(String size, String updated) => isZh
      ? '$size$updated · 每次启动追加一条分隔线'
      : '$size$updated · A separator is appended on each launch';
  String secondaryDeveloperLogUpdated(String time) =>
      isZh ? ' · 更新于 $time' : ' · Updated $time';
  String get secondaryDeveloperOperationIncomplete =>
      isZh ? '操作未完成' : 'Operation not completed';
  String get secondaryDeveloperCrashProbeError => isZh
      ? '开发者测试：手动触发的界面构建异常'
      : 'Developer tools: manually triggered UI build error';
  String get secondaryDeveloperCrashProbeOk => isZh
      ? '当前正常。点「触发构建异常」后，这块会被错误占位卡替换。'
      : 'All good. After tapping "Trigger build error", this area is replaced '
            'by the error placeholder.';
  String get secondaryDeveloperErrorPreviewOmitted =>
      isZh ? '…（堆栈中段省略）…' : '… (middle of stack omitted) …';

  // ---- 异常日志查看器 ----
  String get secondaryLogViewerTitle => isZh ? '异常日志' : 'Error log';
  String get secondaryLogCopyAll => isZh ? '复制完整日志' : 'Copy full log';
  String get secondaryLogCopyPath => isZh ? '复制日志路径' : 'Copy log path';
  String get secondaryLogClear => isZh ? '清空日志' : 'Clear log';
  String get secondaryLogAlreadyEmpty =>
      isZh ? '还没有可复制的日志' : 'There is no log to copy yet';
  String get secondaryLogFullCopied => isZh ? '完整日志已复制' : 'Full log copied';
  String get secondaryLogClearDialogTitle =>
      isZh ? '清空异常日志？' : 'Clear the error log?';
  String get secondaryLogClearDialogBody => isZh
      ? '将删除 ui-error.log 里的全部历史记录。本次运行最近一次异常仍保留在'
            '开发者页，之后的新异常会继续写入。此操作无法撤销。'
      : 'This deletes all history in ui-error.log. The most recent error from '
            'this run remains on the developer page, and new errors will '
            'continue to be written. This cannot be undone.';
  String get secondaryLogWasEmpty =>
      isZh ? '日志本来就是空的' : 'The log was already empty';
  String secondaryLogCleared(String size) =>
      isZh ? '已清空日志（$size）' : 'Log cleared ($size)';
  String secondaryLogClearFailed(Object error) =>
      isZh ? '清空失败：$error' : 'Failed to clear log: $error';
  String get secondaryLogUnreadable => isZh ? '无法读取日志' : 'Unable to read log';
  String get secondaryLogNoneTitle => isZh ? '还没有异常日志' : 'No error log yet';
  String get secondaryLogNoneMessage => isZh
      ? '本次运行还没有捕获到界面构建异常。日志文件生成后会出现在这里。'
      : 'No UI build errors have been captured this run. The log will appear '
            'here once the file is created.';
  String get secondaryLogEmptyTitle => isZh ? '日志为空' : 'Log is empty';
  String get secondaryLogEmptyMessage =>
      isZh ? '文件存在，但还没有写入任何记录。' : 'The file exists but has no entries yet.';
  String get secondaryLogNoMatchTitle =>
      isZh ? '没有匹配的记录' : 'No matching entries';
  String get secondaryLogNoMatchFiltered =>
      isZh ? '当前筛选下没有异常记录。' : 'No errors match the current filter.';
  String get secondaryLogNoMatchSearch => isZh
      ? '换个关键词，或点「全部」查看所有记录。'
      : 'Try another keyword, or tap "All" to see every entry.';
  String get secondaryLogClearFilter => isZh ? '清除筛选' : 'Clear filters';
  String get secondaryLogTruncatedNote => isZh
      ? '日志超过 4 MB，仅载入末尾部分；「复制完整日志」仍会读取全部内容。'
      : 'The log exceeds 4 MB, so only the end is loaded. "Copy full log" still '
            'reads the entire file.';
  String get secondaryLogSearchHint =>
      isZh ? '搜索异常、堆栈或时间…' : 'Search errors, stacks or times…';
  String get secondaryLogFilterErrors => isZh ? '仅异常' : 'Errors only';
  String secondaryLogUpdated(String time) =>
      isZh ? '更新于 $time' : 'Updated $time';
  String secondaryLogErrorCount(int count) => isZh
      ? '$count 条异常'
      : count == 1
      ? '1 error'
      : '$count errors';
  String secondaryLogSessionCount(int count) => isZh
      ? '$count 次启动'
      : count == 1
      ? '1 launch'
      : '$count launches';
  String secondaryLogTotalErrors(int count) => isZh
      ? '共 $count 条异常'
      : count == 1
      ? '1 error total'
      : '$count errors total';
  String secondaryLogVisibleErrors(int visible, int total) =>
      isZh ? '显示 $visible / $total 条异常' : 'Showing $visible / $total errors';
  String get secondaryLogSessionPreamble => isZh ? '日志开头' : 'Start of log';
  String get secondaryLogSessionLaunch => isZh ? '应用启动' : 'App launch';
  String secondaryLogSessionNumbered(int number) =>
      isZh ? '第 $number 次启动' : 'Launch $number';
  String get secondaryLogSessionNoErrors => isZh ? '无异常' : 'No errors';
  String secondaryLogSessionMatched(int matched, int total) =>
      isZh ? '$matched / $total 条' : '$matched / $total';
  String get secondaryLogBuildError => isZh ? '构建异常' : 'Build error';
  String get secondaryLogTimeUnknown => isZh ? '时间未知' : 'Time unknown';
  String get secondaryLogCopyEntry => isZh ? '复制此条' : 'Copy this entry';
  String get secondaryLogEntryCopied => isZh ? '这条异常已复制' : 'Entry copied';

  // ---- 统计页 ----
  String get secondaryStatsTitle => isZh ? '存储与统计' : 'Storage and stats';
  String get secondaryStatsTotalUsageLabel =>
      isZh ? '应用内共占用' : 'Total app usage';
  String secondaryStatsImages(int count) => isZh
      ? '$count 张图片'
      : count == 1
      ? '1 photo'
      : '$count photos';
  String secondaryStatsVideos(int count) => isZh
      ? '$count 个视频'
      : count == 1
      ? '1 video'
      : '$count videos';
  String secondaryStatsBundles(int count) => isZh
      ? '$count 个项目束'
      : count == 1
      ? '1 bundle'
      : '$count bundles';
  String secondaryStatsFavorites(int count) => isZh
      ? '$count 个收藏'
      : count == 1
      ? '1 favorite'
      : '$count favorites';
  String secondaryStatsAlbums(int count) => isZh
      ? '$count 个相册'
      : count == 1
      ? '1 album'
      : '$count albums';
  String get secondaryStatsAlbumDistribution =>
      isZh ? '相册分布' : 'Album distribution';
  String secondaryStatsAlbumDistributionTotal(int count) =>
      isZh ? '共 $count 项' : '${itemCount(count)} total';
  String get secondaryStatsEmptyGallery => isZh
      ? '还没有内容，先去导入一些照片和视频吧。'
      : 'Nothing here yet. Import some photos and videos first.';
  String secondaryStatsAlbumRow(int count, String size) =>
      isZh ? '$count 项 · $size' : '${itemCount(count)} · $size';
  String get secondaryStatsBundleSection => isZh ? '项目束统计' : 'Bundle stats';
  String secondaryStatsBundleSummary(int bundles, int images) => isZh
      ? '共 $bundles 个 · 内含 $images 张图片'
      : '${bundles == 1 ? '1 bundle' : '$bundles bundles'} · '
            '${images == 1 ? '1 photo' : '$images photos'} inside';
  String get secondaryStatsNoBundles => isZh
      ? '还没有项目束。选中多张图片打包后会显示在这里。'
      : 'No bundles yet. Select multiple photos and bundle them to see them '
            'here.';
  String secondaryStatsBundleRowTitle(int count) => isZh
      ? '项目束 · $count 张'
      : 'Bundle · $count ${count == 1 ? 'photo' : 'photos'}';
  String secondaryStatsBundleEarliest(String date) =>
      isZh ? '最早一张 · $date' : 'Earliest · $date';

  // ---- 最近删除页 ----
  String secondaryTrashRestored(int count) =>
      isZh ? '已恢复 $count 项' : 'Restored ${itemCount(count)}';
  String get secondaryTrashRestoreLabel => isZh ? '恢复' : 'Restore';
  String get secondaryTrashPurgeLabel => isZh ? '彻底删除' : 'Delete permanently';
  String secondaryTrashPurgeMessage(int count) => isZh
      ? '这 $count 项会从设备上彻底移除，之后无法恢复。'
      : count == 1
      ? 'This item will be permanently removed from the device and cannot be '
            'recovered.'
      : 'These $count items will be permanently removed from the device and '
            'cannot be recovered.';
  String secondaryTrashPurged(int count) =>
      isZh ? '已彻底删除 $count 项' : 'Permanently deleted ${itemCount(count)}';
  String get secondaryTrashEmptyDialogTitle =>
      isZh ? '清空最近删除' : 'Empty recently deleted';
  String get secondaryTrashEmptyDialogMessage => isZh
      ? '最近删除里的内容会被全部彻底删除，无法恢复。'
      : 'Everything in recently deleted will be permanently deleted and cannot '
            'be recovered.';
  String secondaryTrashEmptied(int count) =>
      isZh ? '已清空 $count 项' : 'Emptied ${itemCount(count)}';
  String get secondaryTrashEmptySubtitle =>
      isZh ? '还没有被删除的内容' : 'Nothing has been deleted';
  String secondaryTrashSubtitle(int count, String size) =>
      isZh ? '$count 项 · $size' : '${itemCount(count)} · $size';
  String get secondaryTrashRetentionNote => isZh
      ? '超过 30 天会自动永久删除，按住缩略图即可批量恢复或彻底删除'
      : 'Items are permanently deleted after 30 days. Long-press a thumbnail '
            'to restore or delete in bulk.';
  String get secondaryTrashEmptyViewTitle =>
      isZh ? '最近删除是空的' : 'Recently deleted is empty';
  String get secondaryTrashEmptyViewMessage => isZh
      ? '删除的照片和视频会先放在这里，30 天内都可以恢复。'
      : 'Deleted photos and videos appear here and can be restored within '
            '30 days.';
  String secondaryTrashDaysLeft(int days) => isZh
      ? '剩 $days 天'
      : days == 1
      ? '1 day left'
      : '$days days left';

  // ---- 彩蛋页 ----
  String get secondaryEasterEggTitle => isZh ? '彩蛋' : 'Easter egg';

  // ---- 背景编辑器 ----
  String get secondaryBackgroundReadFailed =>
      isZh ? '图片读取失败' : 'Could not load image';
  String get secondaryBackgroundNoPhotosTitle =>
      isZh ? '还没有可用的照片' : 'No photos available';
  String get secondaryBackgroundNoPhotosMessage => isZh
      ? '先到「图片」页从系统相册导入照片，再回来设置背景。'
      : 'Import photos from the system gallery on the Photos page, then come '
            'back to set a background.';
  String get secondaryBackgroundHint => isZh
      ? '拖动调整位置 · 双指捏合放大（最高 3×）'
      : 'Drag to reposition · Pinch to zoom (up to 3×)';
  String get secondaryBackgroundChangeImage => isZh ? '更换图片' : 'Change image';
  String get secondaryBackgroundClear => isZh ? '清除背景' : 'Clear background';
  String get secondaryBackgroundPickHint =>
      isZh ? '点选一张照片作为背景' : 'Tap a photo to use as the background';

  // ---- 错误兜底页（main.dart） ----
  String get secondaryBrokenTitle =>
      isZh ? '这一页没能显示出来' : 'This section could not be displayed';
  String get secondaryBrokenUnknownError => isZh ? '未知错误' : 'Unknown error';
  String get secondaryBrokenHint => isZh
      ? '返回上一页重试即可，详细信息已写入 ui-error.log'
      : 'Go back and try again. Details have been written to ui-error.log';
  String get secondaryBrokenCopy => isZh ? '复制错误信息' : 'Copy error details';
}
