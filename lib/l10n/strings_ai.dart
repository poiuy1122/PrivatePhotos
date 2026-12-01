// AI 页面、AI 小部件与 AI 服务状态的文案。
//
// 覆盖：ai_album_similar_page、ai_organize_page、ai_similar_page、
// ai_search_page、widgets/ai/*、services/ai/embedding_gemma_service.dart
// 里会显示到界面的状态文案。
import 'app_strings.dart';
import 'strings_common.dart';

/// AI 域文案。
extension AiStrings on AppStrings {
  // ---- 页面 / 功能名 ----
  String get aiAlbumSimilarTitle => isZh ? '相册相似' : 'Album matches';
  String get aiSmartOrganizeTitle => isZh ? '智能整理' : 'Smart organize';
  String get aiFindSimilarTitle => isZh ? '搜寻相似' : 'Find similar';
  String get aiSemanticSearch => isZh ? '语义搜图' : 'Semantic search';
  String get aiTextSearchTitle => isZh ? '以文搜图' : 'Text search';
  String get aiTextSearchHint => isZh ? '描述你想找的画面' : 'Describe the scene';
  String get aiTextSearchEmptyTitle => isZh ? '没有找到相关画面' : 'No matching scenes';
  String get aiTextSearchEmptyMessage => isZh
      ? '换个说法再试试，或等索引进度跑完。'
      : 'Try different wording, or wait for indexing to finish.';

  // ---- 筛选 ----
  String aiAllFilter(int count) => isZh ? '全部 $count' : 'All $count';
  String aiFavoritesFilter(int count) =>
      isZh ? '收藏 $count' : 'Favorites $count';
  String aiUnfiledFilter(int count) =>
      isZh ? '未分类 $count' : 'Uncategorized $count';

  // ---- 模型状态（功能卡 / 设置面板共用） ----
  String get aiStatusPreparing => isZh ? '准备中' : 'Preparing';
  String aiStatusDownloading(int percent) =>
      isZh ? '下载 $percent%' : 'Downloading $percent%';
  String get aiStatusInstalling => isZh ? '安装中' : 'Installing';
  String get aiStatusError => isZh ? '出错' : 'Error';
  String get aiStatusUnavailable => isZh ? '不可用' : 'Unavailable';
  String get aiStatusNotDownloaded => isZh ? '未下载' : 'Not downloaded';
  String get aiStatusIndexing => isZh ? '索引中' : 'Indexing';
  String get aiStatusReady => isZh ? '就绪' : 'Ready';
  String get aiStatusInitializing => isZh ? '初始化' : 'Initializing';
  String get aiStatusNotSelected => isZh ? '未选择' : 'Not selected';
  String get aiStatusDownloadingShort => isZh ? '下载中' : 'Downloading';
  String aiVectorCount(int count) {
    if (isZh) return '$count 条向量';
    return count == 1 ? '1 vector' : '$count vectors';
  }

  /// 索引进度：完成数 / 总数，以及服务当前阶段（阶段可能为空）。
  String aiIndexingProgress(int done, int total, String stage) {
    final suffix = stage.isEmpty ? '' : ' · $stage';
    return isZh ? '索引中 $done/$total$suffix' : 'Indexing $done/$total$suffix';
  }

  String get aiModelError => isZh ? '模型出错' : 'Model error';
  String get aiModelNotReady => isZh ? '模型还没准备好' : 'The model isn\'t ready yet';
  String get aiHideAiFeatures => isZh ? '隐藏 AI 功能' : 'Hide AI features';
  String get aiShowAiFeatures => isZh ? '显示 AI 功能' : 'Show AI features';

  // ---- 相册相似：一级页 ----
  String get aiNoAlbumsYet => isZh ? '还没有相册' : 'No albums yet';
  String get aiAlbumHasNoContent => isZh ? '相册里还没有内容' : 'This album is empty';
  String get aiAlbumSimilarNoAlbumsMessage => isZh
      ? '先在相册页新建一个相册，再来搜寻相似照片。'
      : 'Create an album first, then look for similar photos.';
  String get aiAlbumSimilarEmptyAlbumMessage =>
      isZh ? '先往相册里添加一些照片或视频。' : 'Add some photos or videos to an album first.';
  String get aiAlbumSimilarIntro => isZh
      ? '默认从「未分类」里找相似：左侧是相册封面，右侧预览相似图片；'
            '点进相册查看完整分组。'
      : 'By default, matches come from Uncategorized: album cover on the left, '
            'similar previews on the right. Open an album for the full groups.';
  String aiAlbumNameWithCount(String name, int count) =>
      '$name · ${itemCount(count)}';
  String get aiNoSimilarYet => isZh ? '暂无相似' : 'No matches';
  String get aiModelNotReadyHint => isZh
      ? 'AI 模型还没准备好：先在设置里启用并等待索引完成。'
      : 'The AI model isn\'t ready: enable it in Settings and wait for '
            'indexing to finish.';
  String aiAlbumSimilarSearchFailed(Object error) =>
      isZh ? '相册相似检索失败：$error' : 'Album similarity search failed: $error';

  // ---- 相册相似：二级页 ----
  String aiAlbumSearching(String name) =>
      isZh ? '「$name」· 正在检索' : '“$name” · Searching';
  String aiAlbumResultSummary(
    String name,
    String scope,
    int groups,
    String threshold,
  ) {
    final groupText = isZh
        ? '$groups 组'
        : (groups == 1 ? '1 group' : '$groups groups');
    return isZh
        ? '「$name」· $scope · $groupText · 阈值 $threshold'
        : '“$name” · $scope · $groupText · threshold $threshold';
  }

  String get aiScopeGlobal => isZh ? '全局' : 'All';
  String get aiScopeWholeLibrary => isZh ? '全库' : 'All';
  String get aiGlobalScope => isZh ? '全局分类' : 'Global scope';
  String get aiSwitchBackToUncategorized =>
      isZh ? '切回「未分类」' : 'Switch back to Uncategorized';
  String get aiNoSimilarGroups =>
      isZh ? '没有找到成组的相似照片' : 'No similar photo groups found';
  String get aiAlbumEmptySearchMessage => isZh
      ? '先往这个相册里加几张照片，再来搜寻相似。'
      : 'Add a few photos to this album, then search for similar ones.';
  String get aiAlbumSimilarEmptyHint => isZh
      ? '试试降低「相似阈值」或每组最少张数，或用标题栏的地球图标切换到全局范围。'
      : 'Try lowering the similarity threshold or minimum group size, or tap '
            'the globe in the title bar to search the whole library.';
  String aiWillAddToAlbum(String name) =>
      isZh ? '将加入「$name」' : 'Will add to “$name”';
  String get aiAddToAlbum => isZh ? '添加到相册' : 'Add to album';
  String aiAddedToAlbum(int count, String name) =>
      isZh ? '已添加 $count 项到「$name」' : 'Added ${itemCount(count)} to “$name”';
  String aiAlreadyInAlbum(String name) =>
      isZh ? '这些照片已经在「$name」里了' : 'These photos are already in “$name”';

  // ---- 相册相似：规则弹层 ----
  String get aiSimilarRulesTitle => isZh ? '相似规则' : 'Similarity rules';
  String get aiSimilarRulesIntro => isZh
      ? '混合检索：先用相册中心向量预筛候选，再按相册内每一项的最大相似度重排。'
            '规则会保存，下次进入沿用。'
      : 'Hybrid search: prefilter candidates with the album center vector, '
            'then rerank by each album item\'s best similarity. Rules are '
            'saved for next time.';
  String get aiSimilarityThreshold => isZh ? '相似阈值' : 'Similarity threshold';
  String get aiSimilarityThresholdHint => isZh
      ? '越高越严格；低于阈值的照片不会分到同一组。'
      : 'Higher is stricter; photos below the threshold are not grouped '
            'together.';
  String get aiMinGroupSize => isZh ? '每组最少张数' : 'Min photos per group';
  String aiGroupSizeValue(int count) =>
      isZh ? '$count 张' : (count == 1 ? '1 photo' : '$count photos');
  String get aiMinGroupSizeHint =>
      isZh ? '相似照片不足这个数量时不会显示成组。' : 'Groups smaller than this are hidden.';
  String get aiQueryLimitLabel =>
      isZh ? '最多参与检索的相册项目数' : 'Max album items used for search';
  String get aiQueryLimitHint => isZh
      ? '相册很大时等距抽样，避免逐项重排过慢。'
      : 'Large albums are sampled evenly to keep reranking fast.';

  // ---- 智能整理 ----
  String get aiOrganizeTabMedia => isZh ? '图片和项目束' : 'Photos & bundles';
  String get aiOrganizeTabAudio => isZh ? '视频的音频' : 'Video audio';
  String get aiOrganizeTabFrames => isZh ? '视频的画面' : 'Video frames';
  String get aiOrganizeNounMedia => isZh ? '图片或项目束' : 'photos or bundles';
  String get aiOrganizeNounAudio => isZh ? '视频音频' : 'video audio';
  String get aiOrganizeNounFrames => isZh ? '视频画面' : 'video frames';
  String aiOrganizeFailed(Object error) =>
      isZh ? '整理失败：$error' : 'Organize failed: $error';
  String get aiSimilarPhotos => isZh ? '相似照片' : 'Similar photos';
  String get aiOrganizing => isZh ? '正在整理…' : 'Organizing…';
  String aiOrganizeSummary(String scope, int groups, String threshold) {
    final groupText = isZh
        ? '$groups 组'
        : (groups == 1 ? '1 group' : '$groups groups');
    return isZh
        ? '$scope · $groupText · 阈值 $threshold'
        : '$scope · $groupText · threshold $threshold';
  }

  String get aiModelNoAudioTitle =>
      isZh ? '当前模型不支持音频' : 'This model has no audio support';
  String get aiModelNoAudioMessage => isZh
      ? '换用带音频能力的 740M 模型后，才能整理视频的音频。'
      : 'Switch to the 740M model with audio support to organize video audio.';
  String get aiGlobalScopeEmptyTitle =>
      isZh ? '全库还没有内容' : 'The whole library is empty';
  String get aiUncategorizedEmptyTitle =>
      isZh ? '未分类里没有内容' : 'Nothing in Uncategorized';
  String get aiGlobalScopeEmptyMessage => isZh
      ? '先导入一些内容，等索引进度跑完再来试试。'
      : 'Import some content, then come back once indexing finishes.';
  String get aiUncategorizedEmptyMessage => isZh
      ? '所有内容都已在相册里；新导入的内容会先出现在这里。'
      : 'Everything is already in albums; new imports appear here first.';
  String aiNoSimilarEnough(bool global, String noun) => isZh
      ? '${global ? '全库' : '未分类'}里还没有足够相似的$noun'
      : 'Not enough similar $noun '
            '${global ? 'in the library' : 'in Uncategorized'}';
  String get aiNoSimilarEnoughMessage => isZh
      ? '多导入一些同类内容，或降低「整理规则」里的阈值、等索引进度跑完再来试试。'
      : 'Import more similar content, lower the threshold in Organize rules, '
            'or wait for indexing to finish.';
  String get aiOrganizeRulesTitle => isZh ? '整理规则' : 'Organize rules';
  String get aiOrganizeRulesIntro => isZh
      ? '阈值越高越严格：相似度达到阈值的项目才会分到同一组。'
            '每组至少 2 项，单个项目不展示。设置会保存，下次进入沿用。'
      : 'Higher thresholds are stricter: items must meet the threshold to '
            'share a group. Groups need at least 2 items; single items are '
            'hidden. Settings are saved for next time.';
  String get aiClusterThreshold => isZh ? '聚类阈值' : 'Clustering threshold';
  String get aiClusterThresholdHint => isZh
      ? '越高越严格；两个及以上项目相似度达到阈值时才会成组。'
      : 'Higher is stricter; a group needs two or more items above the '
            'threshold.';

  // ---- 找相似 / 以文搜图 ----
  String get aiReselect => isZh ? '重新选择' : 'Choose again';
  String aiSearchFailed(Object error) =>
      isZh ? '检索失败：$error' : 'Search failed: $error';
  String get aiSimilarPickPrompt => isZh
      ? '选择一张照片或视频，查找画面 / 声音最接近的内容'
      : 'Pick a photo or video to find the closest visuals or audio';
  String aiSimilarToFile(String name) =>
      isZh ? '与「$name」相似' : 'Similar to “$name”';
  String get aiLibraryEmptyTitle => isZh ? '相册还是空的' : 'Your library is empty';
  String get aiNoMatchingContent =>
      isZh ? '没有符合筛选的内容' : 'Nothing matches these filters';
  String get aiSimilarImportFirstMessage => isZh
      ? '先导入照片和视频，再来搜寻相似。'
      : 'Import photos and videos first, then search for similar ones.';
  String get aiTryOtherFilters =>
      isZh ? '换个相册或类型再试试。' : 'Try a different album or type.';
  String get aiSearching => isZh ? '正在检索…' : 'Searching…';
  String get aiResultsGoneTitle =>
      isZh ? '结果已不在库里' : 'Results are no longer in the library';
  String get aiResultsGoneSimilarMessage =>
      isZh ? '可以点「重新选择」换一张照片再找。' : 'Tap “Choose again” to try another photo.';
  String get aiNoSimilarContent =>
      isZh ? '没有找到相似内容' : 'No similar content found';
  String get aiNoSimilarContentMessage => isZh
      ? '可以换一张更清晰、主体更明确的照片再试。'
      : 'Try a sharper photo with a clearer subject.';
  String get aiTextSearchBrowseEmptyMessage => isZh
      ? '先把照片和视频导入进来，再用一句话搜索。'
      : 'Import photos and videos first, then search with a sentence.';
  String get aiResultsGoneTextSearchMessage => isZh
      ? '内容可能已被删除；换个说法重新搜索。'
      : 'The content may have been deleted; try a different search.';
  String get aiSearchResultsAlbum => isZh ? '搜图结果' : 'Search results';

  // ---- AI 编辑态（批量选择） ----
  String get aiFileToAlbum => isZh ? '归入相册' : 'Add to album';
  String get aiToggleFavorite => isZh ? '收藏 / 取消收藏' : 'Favorite / Unfavorite';
  String get aiPackIntoBundle => isZh ? '打包成项目束' : 'Pack into bundle';
  String get aiUnpackBundle => isZh ? '拆开项目束' : 'Unpack bundle';
  String get aiExportToGallery => isZh ? '导出到系统相册' : 'Export to system gallery';
  String aiFiledAppendMessage(int items, int albums) => isZh
      ? '已把 $items 张照片追加到 $albums 个相册，原有归属保留'
      : 'Appended $items photos to $albums albums; existing albums kept';
  String get aiRemovedFromAllAlbums => isZh
      ? '已移出所有相册，照片进入「未分类」'
      : 'Removed from all albums; photos moved to Uncategorized';
  String aiFiledMessage(int items, int albums) => isZh
      ? '已把 $items 张照片归入 $albums 个相册'
      : 'Filed $items photos into $albums albums';
  String aiFavoriteUpdated(int count) =>
      isZh ? '已更新 $count 项的收藏状态' : 'Updated favorites for ${itemCount(count)}';
  String aiExportedToGallery(int count) => isZh
      ? '已导出 $count 项到系统相册「PrivatePhotos」'
      : 'Exported ${itemCount(count)} to the system gallery “PrivatePhotos”';
  String get aiExportFailed => isZh
      ? '导出失败，请检查系统相册权限'
      : 'Export failed; check system gallery permissions';
  String aiAlbumDefaultName(String prefix, DateTime date) => isZh
      ? '$prefix ${date.month}月${date.day}日'
      : '$prefix ${date.month}/${date.day}';

  // ---- 浏览网格 / 分组卡片 ----
  String aiSimilarityScore(String score) =>
      isZh ? '相似度 $score' : 'Similarity $score';
  String aiSimilarPhotosCount(int count) {
    if (isZh) return '相似照片 · $count 张';
    return count == 1
        ? 'Similar photos · 1 photo'
        : 'Similar photos · $count photos';
  }

  // ---- AI 设置面板：确认对话框 ----
  String get aiRebuildIndexTitle => isZh ? '重新建立索引？' : 'Rebuild the index?';
  String get aiRebuildIndexMessage => isZh
      ? '会清空当前模型的向量并从头索引全部媒体，耗时较长。已下载的模型不会被删除。'
      : 'This clears the current model\'s vectors and reindexes all media from '
            'scratch; it can take a while. Downloaded models are kept.';
  String get aiRebuild => isZh ? '重建' : 'Rebuild';
  String get aiDownloadModelTitle =>
      isZh ? '下载 740M 模型？' : 'Download the 740M model?';
  String aiDownloadModelMessage(String name, String size, String capability) =>
      isZh
      ? '$name\n\n$size · $capability\n\n'
            '下载后会自动切换到这个模型，并为它单独建立索引。建议在 Wi-Fi 下进行。'
      : '$name\n\n$size · $capability\n\n'
            'It will become the active model and get its own index. '
            'Wi-Fi is recommended.';
  String get aiDownload => isZh ? '下载' : 'Download';
  String get aiDeleteActiveModelTitle =>
      isZh ? '删除当前模型？' : 'Delete the active model?';
  String get aiDeleteModelTitle => isZh ? '删除这个模型？' : 'Delete this model?';
  String aiDeleteActiveModelMessage(String name, String size) => isZh
      ? '将删除「$name」（约 $size）和它自己的向量索引，AI 功能会关闭。'
            '之后可以重新下载或导入模型。'
      : 'Deletes “$name” (about $size) and its vector index; AI features will '
            'turn off. You can download or import a model again later.';
  String aiDeleteModelMessage(String name) => isZh
      ? '将删除「$name」与它自己的向量索引；当前使用的模型不受影响。'
      : 'Deletes “$name” and its vector index; the active model is unaffected.';

  // ---- AI 设置面板：正文 ----
  String get aiModelCatalogSubtitle =>
      isZh ? '740M · 通用版 · 仅 Android' : '740M · Standard · Android only';
  String get aiLocalProcessingDescription => isZh
      ? '全部计算在本机完成：以文搜图、以图搜寻相似、视频关键帧与音轨语义、'
            '相似照片整理、相册相似。照片和视频不会上传。'
      : 'Everything runs on this device: text search, visual similarity, '
            'video frame and audio semantics, photo organizing and album '
            'similarity. Photos and videos are never uploaded.';
  String get aiPlatformUnsupported => isZh
      ? '当前平台不支持；EmbeddingGemma 只在 Android 上运行。'
      : 'This platform isn\'t supported; EmbeddingGemma runs on Android only.';
  String get aiRestoringModel => isZh ? '正在恢复模型…' : 'Restoring the model…';
  String aiDownloadingPercent(int percent) =>
      isZh ? '下载中 $percent%' : 'Downloading $percent%';
  String get aiInstallingSwitching =>
      isZh ? '正在安装 / 切换模型…' : 'Installing / switching model…';
  String get aiEnableAi => isZh ? '启用 AI 功能' : 'Enable AI features';
  String get aiPause => isZh ? '暂停' : 'Pause';
  String get aiIndexEmptyHint => isZh
      ? '这个模型的索引还是空的；开启功能后会自动在后台建立。'
      : 'This model has no index yet; it will be built in the background '
            'after you enable AI features.';
  String aiIndexedVectors(int count) => isZh
      ? '当前模型已索引 $count 条向量'
      : 'Active model: ${aiVectorCount(count)} indexed';
  String get aiResumeIndexing => isZh ? '继续索引' : 'Resume indexing';
  String get aiStartIndexingNow => isZh ? '立即建立索引' : 'Build index now';
  String get aiRebuildIndex => isZh ? '重建索引' : 'Rebuild index';
  String get aiDeleteActiveModel => isZh ? '删除当前模型' : 'Delete active model';
  String get aiPendingInstall => isZh ? '待安装' : 'Not installed';
  String get aiUse => isZh ? '使用' : 'Use';
  String get aiInstall => isZh ? '安装' : 'Install';
  String get aiNoModelSelected => isZh ? '尚未选择模型' : 'No model selected';
  String get aiNoModelSelectedHint => isZh
      ? '下载或导入一个模型后，AI 功能才会出现。'
      : 'Download or import a model to enable AI features.';
  String get aiLocalImport => isZh ? '本地导入' : 'Local import';
  String aiLocalImportDisplayName(String suffix) =>
      isZh ? '本地导入 · $suffix' : 'Local import · $suffix';
  String get aiOtherInstalledModels =>
      isZh ? '其它已安装的本地模型' : 'Other installed local models';
  String get aiInstalledNeedUseHint => isZh
      ? '已安装的模型需要点「使用」才会开启 AI 功能。'
      : 'Tap “Use” on an installed model to enable AI features.';
  String get aiCustomCopyHint => isZh
      ? '本地导入的模型副本还在，点「安装」可以重新装回插件。'
      : 'The imported model copy is still here; tap “Install” to register it '
            'again.';
  String get aiNoModelAvailableHint => isZh
      ? '还没有可用的模型。下载 740M（文本 · 图片 · 音频）通用版，'
            '或用本地文件导入。'
      : 'No model available yet. Download the 740M (text · image · audio) '
            'standard model, or import a local file.';
  String get aiUse740Model => isZh ? '使用 740M 模型' : 'Use 740M model';
  String get aiDownload740Model => isZh ? '下载 740M 模型' : 'Download 740M model';
  String get aiImportFromFile => isZh ? '从文件导入' : 'Import from file';

  // ---- AI 服务：能力名与错误 ----
  String get aiCapabilityTextImageAudio =>
      isZh ? '文本 · 图片 · 音频' : 'Text · Image · Audio';
  String get aiCapabilityTextImage => isZh ? '文本 · 图片' : 'Text · Image';
  String get aiCapabilityTextAudio => isZh ? '文本 · 音频' : 'Text · Audio';
  String get aiCapabilityTextOnly => isZh ? '仅文本' : 'Text only';
  String get aiVariantGenericCpu => isZh ? '通用版 · CPU' : 'Standard · CPU';
  String aiInitFailed(Object error) =>
      isZh ? '初始化失败：$error' : 'Initialization failed: $error';
  String get aiIndexingSwitchModel => isZh
      ? '索引进行中，请先暂停再切换模型。'
      : 'Indexing is running; pause it before switching models.';
  String get aiLocalModelNotInstalled => isZh
      ? '本地模型文件未安装，请重新导入。'
      : 'The local model file isn\'t installed; import it again.';
  String get aiDownloadCancelled => isZh ? '下载已取消' : 'Download cancelled';
  String aiDownloadFailed(Object error) =>
      isZh ? '下载失败：$error' : 'Download failed: $error';
  String aiSwitchModelFailedReverted(Object error) => isZh
      ? '切换模型失败：$error（已回到原模型）'
      : 'Failed to switch models: $error (reverted to the previous model)';
  String aiSwitchModelFailed(Object error) =>
      isZh ? '切换模型失败：$error' : 'Failed to switch models: $error';
  String aiModelLoadFailed(Object error) =>
      isZh ? '模型加载失败：$error' : 'Failed to load the model: $error';
  String get aiLocalModelMissing => isZh
      ? '本地模型文件已不存在，请重新导入'
      : 'The local model file no longer exists; import it again';
  String get aiIndexingImportModel => isZh
      ? '索引进行中，请先暂停再导入模型。'
      : 'Indexing is running; pause it before importing a model.';
  String get aiPickValidModelFile => isZh
      ? '请选择完整的 .litertlm 模型文件（至少 100MB）'
      : 'Choose a complete .litertlm model file (at least 100 MB)';
  String get aiModelNotUsable => isZh
      ? '这不是可用的模型：需要完整且带视觉编码器的 .litertlm。'
            '纯文本模型无法索引照片和视频，因此不支持。'
      : 'This model can\'t be used: a complete .litertlm with a vision encoder '
            'is required. Text-only models can\'t index photos or videos.';
  String get aiNpuModelUnsupported => isZh
      ? '当前版本只支持通用版 .litertlm；'
            '这个文件是为特定硬件编译的专用版本，无法在本版本运行。'
      : 'This version supports standard .litertlm files only; this file was '
            'built for specific hardware and can\'t run here.';
  String get aiIndexStagePreparing => isZh ? '准备索引…' : 'Preparing index…';
  String get aiIndexStageLoadingModel => isZh ? '加载模型…' : 'Loading model…';
  String aiIndexStageIndexingFile(String fileName) =>
      isZh ? '索引 $fileName' : 'Indexing $fileName';
  String get aiIndexStagePaused => isZh ? '已暂停' : 'Paused';
  String get aiIndexStageCompleted => isZh ? '索引完成' : 'Indexing complete';
  String get aiIndexStageFailed => isZh ? '索引失败' : 'Indexing failed';
  String get aiIndexStagePausing => isZh ? '正在暂停…' : 'Pausing…';
  String aiIndexFailed(Object error) =>
      isZh ? '索引失败：$error' : 'Indexing failed: $error';

  // ---- 索引通知（Android 前台服务） ----
  String get aiIndexNotificationChannel => isZh ? 'AI 索引' : 'AI indexing';
  String get aiIndexNotificationDoneChannel =>
      isZh ? 'AI 索引完成' : 'AI indexing complete';
  String get aiIndexNotificationTitle =>
      isZh ? 'AI 索引进行中' : 'AI indexing in progress';
  String aiIndexNotificationProgress(int done, int total) =>
      isZh ? '已处理 $done/$total' : 'Processed $done/$total';
  String get aiIndexNotificationDoneTitle =>
      isZh ? 'AI 索引已完成' : 'AI indexing complete';
  String aiIndexNotificationDoneBody(int processed) => isZh
      ? '本次处理了 $processed 项媒体，点击查看。'
      : 'Processed ${itemCount(processed)} this time. Tap to open.';
}
