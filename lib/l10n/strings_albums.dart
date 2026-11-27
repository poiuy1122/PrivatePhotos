// 相册页、相册内页与通用对话框的文案。
//
// 覆盖：albums_page、album_detail_page、dialogs、cover_picker、empty_view。
// 命名统一加 album 前缀；通用动作（取消 / 确定 / 删除 / 完成）直接复用
// strings_common.dart 里的成员，不在这里重复定义。
import 'app_strings.dart';
import 'strings_data.dart';

/// 相册域文案。
extension AlbumStrings on AppStrings {
  // ---- 相册页：标题 / 数量 / 新建 ----
  /// 相册实体已不存在时详情页使用的中性标题。
  String get albumFallbackTitle => isZh ? '相册' : 'Album';

  String albumCount(int count) {
    if (isZh) return '$count 个相册';
    return count == 1 ? '1 album' : '$count albums';
  }

  String get albumCreateTitle => isZh ? '新建相册' : 'New album';
  String get albumNameHint =>
      isZh ? '例如：旅行、家人、工作' : 'e.g. Travel, Family, Work';
  String get albumCreateConfirm => isZh ? '添加' : 'Add';
  String albumCreated(String name) =>
      isZh ? '已创建相册「$name」' : 'Created album "$name"';

  // ---- 相册页：重命名 / 删除 ----
  String get albumRenameTitle => isZh ? '重命名相册' : 'Rename album';
  String albumRenamed(String name) =>
      isZh ? '相册已重命名为「$name」' : 'Album renamed to "$name"';
  String get albumDeleteTitle => isZh ? '删除相册' : 'Delete album';

  /// 相册卡片菜单里删除时说明「只删相册、不删文件」。
  String get albumDeleteKeepsItems => isZh
      ? '相册里的照片和视频会保留在「照片」中'
      : 'Photos and videos in this album stay in Photos';

  /// 相册页删除确认：提示里面的内容数量与去向。
  String albumDeleteConfirmMessage(String name, int count) {
    if (isZh) {
      return '确定删除「$name」？相册里的 $count 项照片和视频仍会保留在「照片」中。';
    }
    final items = count == 1 ? '1 photo or video' : '$count photos and videos';
    return 'Delete "$name"? Its $items will remain in Photos.';
  }

  /// 相册内页删除相册本身时的确认正文。
  String albumDeleteOnlyMessage(String name) {
    if (isZh) {
      return '只删除「$name」这个相册，里面的照片和视频会保留在「照片」中。';
    }
    return 'Only the album "$name" will be deleted; its photos and videos will '
        'stay in Photos.';
  }

  String albumDeletedSnack(String name) =>
      isZh ? '已删除相册「$name」' : 'Deleted album "$name"';

  // ---- 相册页：排序 / 布局 ----
  String get albumReorderTitle => isZh ? '拖动调整相册顺序' : 'Drag to reorder albums';
  String get albumReorderHint => isZh
      ? '按住相册拖到目标位置即可调整顺序，松手自动保存'
      : 'Press and drag an album to its new position; release to save';

  /// 相册内页排序态标题：条目按天分组，只调整同一天内的顺序。
  String get albumDetailReorderTitle => isZh ? '拖动调整顺序' : 'Drag to reorder';
  String get albumMoveHint => isZh
      ? '按住缩略图拖到同一天内的目标位置即可调整顺序'
      : 'Press and drag thumbnails to reorder within the same day';

  /// 给相册名套上书名号 / 引号，拼接背景标题与提示时用。
  String albumQuotedName(String name) => isZh ? '「$name」' : '"$name"';

  // ---- 相册页：卡片菜单 ----
  String get albumChangeCover => isZh ? '更改封面' : 'Change cover';
  String get albumDefaultCover => isZh ? '默认封面' : 'Default cover';
  String get albumCoverCustom => isZh ? '已自定义封面' : 'Custom cover';
  String get albumCoverAuto =>
      isZh ? '当前使用最新一项作为封面' : 'Using the newest item as cover';
  String get albumBackgroundTheme => isZh ? '使用主题底色' : 'Using theme background';
  String get albumBackgroundSet => isZh ? '已设置背景图片' : 'Background image set';
  String get albumCardOnly => isZh ? '只影响这张卡片' : 'Only affects this card';
  String get albumEmptyCollection => isZh ? '这里还没有内容' : 'Nothing here yet';

  // ---- 背景编辑：标题与提示 ----
  /// [title] 是已经拼好的展示名（相册名带引号，或「收藏 / 未分类」）。
  String albumBackgroundEditorTitle(String title) =>
      isZh ? '$title背景' : '$title background';
  String albumBackgroundCleared(String title) =>
      isZh ? '已清除$title的背景图片' : 'Background image of $title cleared';
  String albumBackgroundUpdated(String title) =>
      isZh ? '$title的背景图片已更新' : 'Background image of $title updated';

  // ---- 封面选择弹层 ----
  String albumCoverPickerSubtitle(String albumTitle, int count) {
    if (isZh) return '「$albumTitle」共 $count 项，点一张设为封面';
    final items = count == 1 ? '1 item' : '$count items';
    return 'Tap a photo to set the cover for "$albumTitle" ($items)';
  }

  // ---- 相册内页：空状态 ----
  String get albumEmptyContent => isZh ? '还没有内容' : 'No content yet';
  String get albumEmptyCollectionAddHint =>
      isZh ? '这里还没有内容，先添加几项吧' : 'Nothing here yet. Add a few items first.';
  String get albumEmptyFavorites => isZh ? '还没有收藏' : 'No favorites yet';
  String get albumEmptyAllSorted =>
      isZh ? '所有内容都已分类' : 'Everything is categorized';
  String albumEmptyNamed(String title) =>
      isZh ? '相册「$title」还是空的' : 'Album "$title" is still empty';
  String get albumEmptyFiltered =>
      isZh ? '没有符合筛选的内容' : 'No items match this filter';

  // ---- 相册内页：添加内容 ----
  String get albumAddContent => isZh ? '添加内容' : 'Add content';
  String get albumAddFromSystem => isZh ? '从系统相册导入' : 'Import from gallery';
  String get albumAddFromPhotos => isZh ? '从照片中添加' : 'Add from photos';
  String albumNamedTitle(String name) => isZh ? '相册「$name」' : 'Album "$name"';
  String get albumPickFromAppSubtitleEmpty => isZh
      ? '应用里的内容都已经在这个相册里了'
      : 'Everything in the app is already in this album';
  String albumPickFromAppSubtitle(int count) {
    if (isZh) return '共 $count 项可选，按时间线排列';
    final items = count == 1 ? '1 item' : '$count items';
    return '$items available, sorted by time';
  }

  String get albumSelectAll => isZh ? '全选' : 'Select all';
  String get albumDeselectAll => isZh ? '取消全选' : 'Deselect all';
  String get albumPickFromAppEmpty => isZh ? '没有可添加的内容' : 'Nothing to add';
  String get albumPickBrushHint => isZh
      ? '按住滑动可勾选起点到终点，轻点可逐个选中'
      : 'Press and drag to select a range; tap to select items one by one';
  String get albumAddToAlbum => isZh ? '加入相册' : 'Add to album';
  String albumAddedToAlbumSnack(int count) {
    if (isZh) return '已加入 $count 项';
    return 'Added $count ${count == 1 ? 'item' : 'items'}';
  }

  // ---- 相册内页：批量操作 ----
  String get albumMoveToOtherAlbum =>
      isZh ? '移动到其他相册' : 'Move to another album';
  String albumMoveAddedSnack(int items, int albums) {
    if (isZh) return '已把 $items 项追加到 $albums 个相册，原有归属保留';
    final itemText = items == 1 ? '1 item' : '$items items';
    final albumText = albums == 1 ? '1 album' : '$albums albums';
    return 'Added $itemText to $albumText; existing albums kept';
  }

  String get albumMoveUnfiledSnack => isZh
      ? '已移出所有相册，内容进入「未分类」'
      : 'Removed from all albums; items moved to Uncategorized';
  String albumMovedSnack(int items, int albums) {
    if (isZh) return '已把 $items 项移动到 $albums 个相册';
    final itemText = items == 1 ? '1 item' : '$items items';
    final albumText = albums == 1 ? '1 album' : '$albums albums';
    return 'Moved $itemText to $albumText';
  }

  String albumRemovedSnack(int count) {
    if (isZh) return '已从相册移除 $count 项，文件仍保留在「照片」中';
    final items = count == 1 ? '1 item' : '$count items';
    return 'Removed $items from the album; files remain in Photos';
  }

  String albumExportedSnack(int count) {
    if (isZh) return '已导出 $count 项到系统相册「PrivatePhotos」';
    final items = count == 1 ? '1 item' : '$count items';
    return 'Exported $items to the system album "PrivatePhotos"';
  }

  String albumFavoriteUpdatedSnack(int count) {
    if (isZh) return '已更新 $count 项的收藏状态';
    final items = count == 1 ? '1 item' : '$count items';
    return 'Updated favorite status for $items';
  }

  String albumDeleteItemsTitle(int count) {
    if (isZh) return '删除 $count 项';
    return count == 1 ? 'Delete 1 item' : 'Delete $count items';
  }

  String get albumDeleteItemsMessage => isZh
      ? '删除后会先移入「最近删除」，30 天内可以恢复。'
      : 'Items will be moved to Recently deleted and can be restored within '
            '30 days.';
  String albumDeleteItemsInAlbumMessage(String albumName) {
    if (isZh) {
      return '将从「$albumName」和全局照片中移除，删除后会先移入「最近删除」，'
          '30 天内可以恢复。';
    }
    return 'Items will be removed from "$albumName" and the main library, then '
        'moved to Recently deleted where they can be restored within 30 days.';
  }

  String albumDeletedItemsSnack(int count) {
    if (isZh) return '已删除 $count 项';
    return 'Deleted $count ${count == 1 ? 'item' : 'items'}';
  }

  // ---- 相册内页：选择操作标签 ----
  String get albumActionRemoveFromAlbum =>
      isZh ? '从此相册中移除' : 'Remove from this album';
  String get albumActionFavorite => isZh ? '收藏' : 'Favorite';
  String get albumActionUnfavorite => isZh ? '取消收藏' : 'Unfavorite';
  String get albumActionBundle => isZh ? '打包成项目束' : 'Bundle into set';
  String get albumActionUnbundle => isZh ? '拆开项目束' : 'Unbundle set';
  String get albumActionExport => isZh ? '导出到系统相册' : 'Export to gallery';

  // ---- 相册内页：编辑菜单 ----
  String get albumSortAction => isZh ? '调整顺序' : 'Reorder';
  String get albumBulkSelect => isZh ? '批量选择' : 'Select multiple';

  // ---- 相册多选弹窗 ----
  String get albumPickerTitle => isZh ? '选择相册' : 'Choose albums';
  String get albumMultiSelect => isZh ? '可多选' : 'Multi-select';
  String get albumPickerReplaceDescription => isZh
      ? '勾选的相册会成为这些内容的最终归属；一个都不勾则移入「未分类」。'
      : 'Checked albums become the final home for these items; with none '
            'checked, they move to Uncategorized.';
  String get albumPickerAddOnlyDescription => isZh
      ? '并集只增不减：勾选的相册会追加给这些内容，原有归属全部保留；'
            '共同所在的相册已自动隐藏。蓝色对钩表示该相册只包含部分选中内容。'
      : 'Union only adds: checked albums are added while all existing albums '
            'stay; albums shared by every item are hidden. A blue check means '
            'the album contains only some of the selected items.';
  String get albumPickerIntersectDescription => isZh
      ? '交集替换归属：勾选的相册成为最终归属，未勾选的相册会被移出；'
            '蓝色对钩表示该相册只包含部分选中内容。'
      : 'Intersection replaces albums: checked albums become the final home '
            'and unchecked albums are removed. A blue check means the album '
            'contains only some of the selected items.';
  String get albumPendingSubtitle =>
      isZh ? '新建相册 · 确认后创建' : 'New album · created on confirm';
  String get albumCreateNew => isZh ? '新建相册…' : 'New album…';
  String get albumCreateNewSubtitle =>
      isZh ? '创建一个新相册并勾选' : 'Create a new album and check it';
  String get albumUnionTooltip =>
      isZh ? '交集替换归属，并集只追加' : 'Intersection replaces albums; union only adds';
  String get albumIntersection => isZh ? '交集' : 'Intersection';
  String get albumUnion => isZh ? '并集' : 'Union';
  String get albumCreateFailed =>
      isZh ? '创建相册失败，请重试' : 'Failed to create album. Try again.';

  // ---- 卡片长按菜单 ----
  // 样式名 / 文字位置名的中英文由 strings_data.dart 提供（数据层的枚举
  // 也需要这些名字）；这里用当前上下文实例转发，页面仍然只依赖 AlbumStrings。
  String get albumCardStyleTitle => isZh ? '卡片样式' : 'Card style';

  /// 按枚举的持久化 name 取样式展示名。
  String albumCardStyleLabel(String styleName) => switch (styleName) {
    'classic' => dataCardStyleClassic,
    'stacked' => dataCardStyleStacked,
    'fan' => dataCardStyleFan,
    'scatter' => dataCardStyleScatter,
    'collage' => dataCardStyleCollage,
    'film' => dataCardStyleFilm,
    'carousel' => dataCardStyleCarousel,
    'staircase' => dataCardStyleStaircase,
    'spiral' => dataCardStyleSpiral,
    'cube' => dataCardStyleCube,
    'waterfall' => dataCardStyleWaterfall,
    'accordion' => dataCardStyleAccordion,
    'focusGrid' => dataCardStyleFocusGrid,
    'vinyl' => dataCardStyleVinyl,
    'stamp' => dataCardStyleStamp,
    'windowsFolder' => dataCardStyleWindowsFolder,
    _ => styleName,
  };

  String get albumPhotoCountTitle => isZh ? '图片数量' : 'Photo count';
  String albumPhotoCountNote(int max) => isZh
      ? '照片样式 · 含封面 · 最多 $max 张'
      : 'Photo styles · includes cover · up to $max photos';
  String albumPhotoCountValue(int value) {
    if (isZh) return '$value 张';
    return value == 1 ? '1 photo' : '$value photos';
  }

  String get albumTextPositionTitle => isZh ? '文字位置' : 'Text position';
  String get albumBottomText => isZh ? '底部文字' : 'Bottom text';

  /// 按枚举的持久化 name 取底部文字位置展示名。
  String albumCardTextAlignLabel(String alignName) => switch (alignName) {
    'left' => dataCardTextAlignLeft,
    'center' => dataCardTextAlignCenter,
    'right' => dataCardTextAlignRight,
    _ => alignName,
  };

  String get albumStyleScrollHint =>
      isZh ? '上下拖动查看其余样式' : 'Drag up or down to see more styles';
}
