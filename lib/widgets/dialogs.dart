// 通用弹层集合：确认框、文本输入框、相册选择底部弹窗、相册长按菜单。
// 位置在 widgets 层，被各页面直接调用；本身不持有业务状态，需要列表时
// 从 GalleryRepository 现取，关闭后不保留任何引用。
// 设计取舍：一律「返回结果值」而不是「接收回调」——showDialog /
// showModalBottomSheet 返回的 Future 就是结果，调用方 await 后自己走后续
// 流程。这样页面里的异步逻辑保持线性可读，也避免弹窗退场动画期间回调里
// 再去 setState 已销毁的页面。

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/background_setting.dart';
import '../models/media_item.dart';
import '../services/gallery_repository.dart';
import '../utils/album_card_layout.dart';
import 'background_thumbnail.dart';
import 'media_thumbnail.dart';
import 'snack.dart';
import 'stamp_clipper.dart';

/// 相机胶卷式的确认框
///
/// 返回 true 表示确认；取消、返回键、点遮罩关闭都折算成 false（这些路径下
/// showDialog 返回 null，这里统一兜底，调用方不必再判空）。
///
/// [destructive] 只影响确认按钮的配色，不改文案也不改行为；是否真的不可撤销
/// 由调用方保证。
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String? cancelText,
  String? confirmText,
  bool destructive = false,
}) async {
  // 主题在 await 之前取一次：对话框内部只负责 pop，配色统一用调用方页面的
  // colorScheme，深浅色主题下按钮颜色才与页面一致。
  final scheme = Theme.of(context).colorScheme;
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final s = AppStrings.of(dialogContext);
      return AlertDialog(
        title: Text(title),
        // 行高 1.5：确认文案常有多行（如「删除后无法恢复」），默认行距偏挤。
        content: Text(message, style: const TextStyle(height: 1.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(cancelText ?? s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                  )
                : null,
            child: Text(confirmText ?? s.confirm),
          ),
        ],
      );
    },
  );
  // 点遮罩/返回键关闭时 result 为 null，统一当成「取消」。
  return result ?? false;
}

/// 文本输入对话框（新建 / 重命名相册）
///
/// 返回用户输入的非空文本（已 trim）；取消或返回键关闭时返回 null。
///
/// [maxLength] 同时充当截断保护与提示：输入框会硬性挡住超长输入，
/// 默认 24 字对相册名这类短文本足够，也不会把列表标题撑成两三行。
Future<String?> showTextInputDialog(
  BuildContext context, {
  required String title,
  String? initialValue,
  String hint = '',
  String? confirmText,
  int maxLength = 24,
}) {
  return showDialog<String>(
    context: context,
    builder: (dialogContext) {
      final s = AppStrings.of(dialogContext);
      return _TextInputDialog(
        title: title,
        initialValue: initialValue,
        hint: hint,
        confirmText: confirmText ?? s.confirm,
        maxLength: maxLength,
      );
    },
  );
}

/// 由 State 持有并释放 TextEditingController，避免对话框退场动画期间
/// 重建已销毁的控制器。
class _TextInputDialog extends StatefulWidget {
  const _TextInputDialog({
    required this.title,
    required this.initialValue,
    required this.hint,
    required this.confirmText,
    required this.maxLength,
  });

  final String title;
  final String? initialValue;
  final String hint;
  final String confirmText;
  final int maxLength;

  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  // late final：延迟到首次读取时才创建，保证整个 State 生命周期里只有一个
  // 控制器；初值只在创建那一刻取一次，之后由 TextField 自己维护内容。
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue ?? '',
  );

  @override
  void dispose() {
    // 与类注释对应：控制器跟着 State 一起销毁。对话框退场动画期间界面仍会
    // 重建，若把控制器交给外部管理，很容易被提前 dispose。
    _controller.dispose();
    super.dispose();
  }

  /// 提交：去掉首尾空白后回传。
  ///
  /// 空白串直接 return（不关弹窗）。确认按钮此时本来也是禁用的，两处都挡
  /// 一次，是因为 onSubmitted（键盘回车）不经过按钮的禁用状态。
  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    // 每次输入都用 setState 重建一次，目的只是刷新确认按钮的可用状态；
    // 这里不缓存输入值，直接读控制器的当前内容。
    final text = _controller.text.trim();
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        // 弹窗一出现就聚焦并弹键盘，常见流程是「打开→打字→回车」。
        autofocus: true,
        maxLength: widget.maxLength,
        // 回车即提交，省一次点击（与按钮走同一个 _submit）。
        textInputAction: TextInputAction.done,
        // counterText 置空：隐藏右下角的「3/24」计数器，maxLength 只作
        // 硬性截断，不占弹窗高度。
        decoration: InputDecoration(hintText: widget.hint, counterText: ''),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppStrings.of(context).cancel),
        ),
        FilledButton(
          onPressed: text.isEmpty ? null : _submit,
          child: Text(widget.confirmText),
        ),
      ],
    );
  }
}

/// 相册多选结果
///
/// 多选面板没有「点一项就关闭」的出口：已有相册的勾选和现场新建的相册
/// 都在点「确定」时一起结算。点遮罩 / 返回键关闭时 [cancelled] 为 true，
/// 调用方什么都不用做。
///
/// [albumIds] 为空且没有取消，表示「不放入任何相册」——内容会进入
/// 「未分类」。这也是「都不选进未分类」在数据层上的表达。
class AlbumMultiPick {
  const AlbumMultiPick._({
    required this.albumIds,
    this.cancelled = false,
    this.addOnly = false,
  });

  /// 勾选的相册 id；可能包含本次新创建、已落库的相册
  final Set<String> albumIds;

  /// 用户取消：下滑、点遮罩或返回键关闭
  final bool cancelled;

  /// 写入方式：false = 交集（勾选集替换归属），true = 并集（只追加，
  /// 原有归属全部保留）
  final bool addOnly;

  /// 取消（调用方不写任何数据）
  const AlbumMultiPick.cancelled()
    : this._(albumIds: const <String>{}, cancelled: true);

  /// 正常结算：把勾选集与写入方式一起交给调用方
  AlbumMultiPick.result(Set<String> albumIds, {bool addOnly = false})
    : this._(albumIds: albumIds, addOnly: addOnly);
}

/// 相册多选底部弹窗
///
/// 勾选多个相册后点「确定」返回勾选集；一个都不勾直接确定，等价于
/// 「不放入任何相册」，内容会出现在「未分类」里。
///
/// [initialSelectedIds] 用作预勾选（调用方通常传选中项共同所在的相册）；
/// [unionSelectedIds] 不为 null 时底栏显示「交集 / 并集」写入方式切换：
/// 交集 = 勾选集替换归属（默认），并集 = 只追加、不移除原有归属。并集独有
/// （并集 − 交集）的相册带一个蓝色对钩提示，但不算勾选，点一下才参与写入；
/// 切到并集方式时交集相册整行隐藏（只增不减下它们无需处理）。
/// [excludeAlbumId] 用于「移动到其他相册」：把当前所在相册从候选里摘掉；
/// [suggestedNewAlbumName] 是点「新建相册…」时输入框的默认名
/// （例如智能整理的「相似照片 M月d日」）。
Future<AlbumMultiPick> showAlbumMultiPickerSheet(
  BuildContext context, {
  String? title,
  Set<String> initialSelectedIds = const <String>{},
  Set<String>? unionSelectedIds,
  String? excludeAlbumId,
  String? suggestedNewAlbumName,
}) async {
  // 默认标题按当前语言取：调用方不传 title 时才用到
  final resolvedTitle = title ?? AppStrings.of(context).albumPickerTitle;
  final result = await showModalBottomSheet<AlbumMultiPick>(
    context: context,
    // 允许高度随内容增长：相册多时整列展示，而不是固定半屏再内部滚动。
    isScrollControlled: true,
    builder: (_) => _MultiAlbumPickerSheet(
      title: resolvedTitle,
      initialSelectedIds: initialSelectedIds,
      unionSelectedIds: unionSelectedIds,
      excludeAlbumId: excludeAlbumId,
      suggestedNewAlbumName: suggestedNewAlbumName,
    ),
  );
  // 用户直接下滑/点遮罩关闭时没有结果值，按「取消」处理。
  return result ?? const AlbumMultiPick.cancelled();
}

/// 多选面板里一个「待创建」的相册。
///
/// 名字先记在本地，点「确定」时才真正 createAlbum：用户中途取消，
/// 不会在库里留下一个空相册。
class _PendingAlbum {
  _PendingAlbum(this.name);

  final String name;
  bool selected = true;
}

/// 相册多选弹窗的内容。
class _MultiAlbumPickerSheet extends StatefulWidget {
  const _MultiAlbumPickerSheet({
    required this.title,
    required this.initialSelectedIds,
    this.unionSelectedIds,
    this.excludeAlbumId,
    this.suggestedNewAlbumName,
  });

  final String title;
  final Set<String> initialSelectedIds;

  /// 并集集合（任一内容所在的相册）；null 表示不显示「交集 / 并集」
  /// 切换（导入到相册等场景）
  final Set<String>? unionSelectedIds;

  /// 「移动到其他相册」时把当前相册从可选列表里去掉
  final String? excludeAlbumId;
  final String? suggestedNewAlbumName;

  @override
  State<_MultiAlbumPickerSheet> createState() => _MultiAlbumPickerSheetState();
}

class _MultiAlbumPickerSheetState extends State<_MultiAlbumPickerSheet> {
  /// 交集集合：所有选中内容共同所在的相册（打开时的预勾选）
  late final Set<String> _intersection;

  /// 并集集合：任一选中内容所在的相册；null = 不显示写入方式切换
  late final Set<String>? _union;

  /// 当前勾选的相册 id（只关心当前仍存在的相册）
  late final Set<String> _selected;

  /// 写入方式：false = 交集（替换归属，默认），true = 并集（只增不减）
  bool _addOnly = false;

  /// 本次现场新建、尚未落库的相册
  final List<_PendingAlbum> _pending = <_PendingAlbum>[];

  /// 正在创建相册并结算：期间禁用按钮，避免重复提交
  bool _confirming = false;

  @override
  void initState() {
    super.initState();
    // 被排除的相册（当前所在相册）不允许出现在任何一份预勾选里
    final excluded = widget.excludeAlbumId;
    _intersection = <String>{...widget.initialSelectedIds};
    if (excluded != null) _intersection.remove(excluded);
    final union = widget.unionSelectedIds;
    _union = union == null ? null : (<String>{...union}..remove(excluded));
    // 打开时默认按交集预勾选；并集只用于蓝色提示，不自动勾选
    _selected = <String>{..._intersection};
  }

  /// 切换写入方式：只改结算语义，不动用户已经勾好的相册。
  ///
  /// 交集 = 勾选集替换归属；并集 = 只追加。并集下交集相册会在列表里隐藏，
  /// 它们留在 [_selected] 里但由 [_effectiveSelection] 排除，切回交集时
  /// 又能原样恢复。
  void _setAddOnly({required bool addOnly}) {
    if (_union == null || addOnly == _addOnly) return;
    setState(() => _addOnly = addOnly);
  }

  /// 实际会写入的勾选集：并集模式下隐藏的交集相册不参与（只增不减下
  /// 它们本来就不会有任何变化）。
  Set<String> get _effectiveSelection {
    if (!_addOnly) return _selected;
    return <String>{
      for (final id in _selected)
        if (!_intersection.contains(id)) id,
    };
  }

  /// 是否显示蓝色提示对钩：并集独有（交集覆盖并集）、且当前未被勾选。
  /// 蓝色只是「该相册包含部分选中内容」的提示，不算勾选。
  bool _isHinted(String albumId) =>
      !_selected.contains(albumId) &&
      !_intersection.contains(albumId) &&
      (_union?.contains(albumId) ?? false);

  /// 相册行的缩略图：自定义封面优先，否则相册内第一项；空相册返回 null
  /// （由 [_AlbumPickTile] 退回文件夹图标）。
  MediaItem? _albumCover(
    GalleryRepository repo,
    Album album,
    Map<String, MediaItem> byId,
  ) {
    final photos = repo.albumCardPhotos(album, limit: 1, byId: byId);
    return photos.isEmpty ? null : photos.first;
  }

  /// 输入名字，先挂到待创建列表并默认勾选；取消命名什么都不做。
  Future<void> _addPendingAlbum() async {
    final s = AppStrings.of(context);
    final name = await showTextInputDialog(
      context,
      title: s.albumCreateTitle,
      hint: s.albumNameHint,
      // 默认名只给第一个新相册：连着建第二个时不该沿用同一个名字
      initialValue: _pending.isEmpty ? widget.suggestedNewAlbumName : null,
      confirmText: s.albumCreateConfirm,
    );
    // 取消命名，或 await 期间本弹窗已被销毁：什么都不做。
    if (name == null || !mounted) return;
    setState(() => _pending.add(_PendingAlbum(name)));
  }

  /// 结算：先把勾选的「待创建」相册真正建出来，再带着完整勾选集关闭。
  Future<void> _confirm() async {
    if (_confirming) return;
    setState(() => _confirming = true);
    final repo = context.read<GalleryRepository>();
    final s = AppStrings.of(context);
    // 只保留仍然存在的相册 id：期间别处可能删掉了某个相册
    final ids = <String>{
      for (final id in _effectiveSelection)
        if (repo.albumById(id) != null) id,
    };
    try {
      for (final pending in _pending) {
        if (!pending.selected) continue;
        final album = await repo.createAlbum(pending.name);
        ids.add(album.id);
      }
    } catch (error) {
      debugPrint('创建相册失败: $error');
      if (!mounted) return;
      setState(() => _confirming = false);
      showGallerySnack(context, s.albumCreateFailed);
      return;
    }
    // createAlbum 是异步的，回来时弹窗未必还活着，用 Navigator 前再查一次。
    if (!mounted) return;
    Navigator.of(context).pop(AlbumMultiPick.result(ids, addOnly: _addOnly));
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    // watch：订阅仓库通知，相册计数（「N 项」）或列表变化时列表自动刷新。
    final repo = context.watch<GalleryRepository>();
    final scheme = Theme.of(context).colorScheme;
    final albums = <Album>[
      for (final album in repo.albums)
        if (album.id != widget.excludeAlbumId &&
            // 并集只增不减：共同所在的相册不会有任何变化，整行隐藏
            !(_addOnly && _intersection.contains(album.id)))
          album,
    ];
    // 列表里每行的缩略图都要取一次封面；id 表建一次，别让每个相册
    // 都把全库扫一遍。
    final byId = albums.isEmpty
        ? const <String, MediaItem>{}
        : repo.itemLookup();
    // 并集模式下隐藏的交集相册不算勾选；一个可写入的相册都没有时禁用确定。
    final hasWritableSelection =
        _effectiveSelection.isNotEmpty ||
        _pending.any((pending) => pending.selected);
    final canConfirm = !_confirming && (!_addOnly || hasWritableSelection);
    // 结算中（正在创建新相册）禁止下滑 / 返回键关闭：否则相册已经落库、
    // 归属却没写回去，会留下一个空相册。
    return PopScope(
      canPop: !_confirming,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    s.albumMultiSelect,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      // 写入语义必须在弹层里讲清楚：交集没勾的会被移出，
                      // 并集只追加；蓝色对钩只是提示，不算勾选。
                      _union == null
                          ? s.albumPickerReplaceDescription
                          : _addOnly
                          ? s.albumPickerAddOnlyDescription
                          : s.albumPickerIntersectDescription,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Flexible 而不是固定高度：内容少时弹窗自动收缩（mainAxisSize
            // 为 min），内容多时最多撑到屏幕可用高度，再由 ListView 滚动。
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final album in albums)
                    _AlbumPickTile(
                      icon: Icons.folder_rounded,
                      // 有内容的相册直接用封面当缩略图；空相册退回文件夹图标
                      cover: _albumCover(repo, album, byId),
                      title: album.name,
                      subtitle: s.itemCount(album.count),
                      selected: _selected.contains(album.id),
                      // 并集独有且未勾选：蓝色对钩提示，点一下才参与写入
                      hinted: _isHinted(album.id),
                      onTap: () => setState(() {
                        if (!_selected.remove(album.id)) {
                          _selected.add(album.id);
                        }
                      }),
                    ),
                  for (final pending in _pending)
                    _AlbumPickTile(
                      icon: Icons.create_new_folder_outlined,
                      title: pending.name,
                      subtitle: s.albumPendingSubtitle,
                      selected: pending.selected,
                      onTap: () =>
                          setState(() => pending.selected = !pending.selected),
                    ),
                  _AlbumPickTile(
                    icon: Icons.add_rounded,
                    title: s.albumCreateNew,
                    subtitle: s.albumCreateNewSubtitle,
                    selected: false,
                    onTap: _confirming ? null : _addPendingAlbum,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: [
                  // 交集 / 并集是写入方式：交集替换归属，并集只追加。
                  // 没传并集集合时不显示。
                  if (_union != null)
                    Semantics(
                      tooltip: s.albumUnionTooltip,
                      child: SegmentedButton<bool>(
                        segments: <ButtonSegment<bool>>[
                          ButtonSegment<bool>(
                            value: false,
                            label: Text(s.albumIntersection),
                          ),
                          ButtonSegment<bool>(
                            value: true,
                            label: Text(s.albumUnion),
                          ),
                        ],
                        selected: <bool>{_addOnly},
                        // 两个选项都直接显示文字，不需要额外的选中图标
                        showSelectedIcon: false,
                        // 底栏空间有限：字号、内边距和点击区都比默认小一档
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(
                            EdgeInsets.symmetric(horizontal: 10),
                          ),
                          textStyle: WidgetStatePropertyAll<TextStyle>(
                            TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        onSelectionChanged: _confirming
                            ? null
                            : (selection) =>
                                  _setAddOnly(addOnly: selection.first),
                      ),
                    ),
                  const Spacer(),
                  TextButton(
                    onPressed: _confirming
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: Text(s.cancel),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    // 并集模式下没有任何可追加的相册时禁用，避免空提交
                    onPressed: canConfirm ? _confirm : null,
                    child: _confirming
                        // 18dp 小转圈：和按钮文字高度接近，切换时不跳
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(s.confirm),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 相册多选列表里的一行（缩略图/图标 + 名称 + 计数/说明 + 选中标记）。
///
/// 纯展示组件：点击行为由 [onTap] 决定（切换勾选、进入新建流程等），
/// 因此这里不关心「点击后做什么」，只表达当前是否勾选。
class _AlbumPickTile extends StatelessWidget {
  const _AlbumPickTile({
    required this.icon,
    this.cover,
    required this.title,
    required this.subtitle,
    required this.selected,
    this.hinted = false,
    required this.onTap,
  });

  /// [cover] 为空时显示的图标（空相册、待创建相册等）
  final IconData icon;

  /// 相册封面：有图时显示缩略图，替代左侧图标
  final MediaItem? cover;
  final String title;
  final String subtitle;
  final bool selected;

  /// 并集独有、尚未勾选：右侧画一个蓝色对钩提示（不计入写入）
  final bool hinted;

  /// 点击回调；传 null 时该行不可点（ListTile 会自行忽略点击）。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cover = this.cover;
    return Padding(
      // 行间 2dp：ListTile 自带内边距已经够大，再加会把弹窗拉得很长。
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: ListTile(
        onTap: onTap,
        // 16 圆角与底部弹层的整体风格（大圆角）保持一致。
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        selected: selected,
        // 8% 的主色底：选中只靠一层极淡的染色 + 右侧勾，避免抢视觉。
        selectedTileColor: scheme.primary.withValues(alpha: 0.08),
        leading: SizedBox(
          // 40dp 方块 + 12 圆角：和列表左图标区的常规尺寸对齐。
          width: 40,
          height: 40,
          child: cover == null
              ? Container(
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, size: 21, color: scheme.primary),
                )
              // 缩略图不带角标：40dp 里放时长/张数会盖住画面本身
              : MediaThumbnail(item: cover, radius: 12, showBadge: false),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle),
        trailing: selected
            // 已勾选：实心圆对钩，和行底色一起表达“会写入”
            ? Icon(Icons.check_circle_rounded, color: scheme.primary)
            // 并集提示：只有对钩、没有圆底，和“已勾选”明确区分
            : hinted
            ? Icon(
                Icons.check_rounded,
                color: scheme.primary.withValues(alpha: 0.7),
              )
            : null,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      ),
    );
  }
}

/// 相册卡片长按菜单的返回值：普通动作、卡片样式、文字位置或图片数量。
///
/// [action]、[style]、[textAlign]、[photoCount] 最多只有一个非空。
/// 这些值放在这里而不是用字符串，调用方不用解析 'style:heart' 这类拼接值。
class AlbumMenuResult {
  const AlbumMenuResult._(
    this.action,
    this.style,
    this.textAlign,
    this.photoCount,
  );

  const AlbumMenuResult.action(String action)
    : this._(action, null, null, null);

  const AlbumMenuResult.style(AlbumCardStyle style)
    : this._(null, style, null, null);

  const AlbumMenuResult.textAlign(AlbumCardTextAlign textAlign)
    : this._(null, null, textAlign, null);

  const AlbumMenuResult.photoCount(int photoCount)
    : this._(null, null, null, photoCount);

  /// 'cover' / 'background' / 'rename' / 'delete'
  final String? action;

  /// 选中的卡片样式；只作用于当前这张卡片
  final AlbumCardStyle? style;

  /// 选中的底部文字位置；只作用于当前这张卡片
  final AlbumCardTextAlign? textAlign;

  /// 选中的图片数量（含封面）；只作用于当前这张卡片
  final int? photoCount;
}

/// 相册卡片长按菜单
///
/// 每张卡片都有样式、图片数量、文字位置、更改封面与背景；真实相册再额外
/// 给出重命名 / 删除。收藏 / 未分类没有相册实体，传 [album] 为 null 即可，
/// 封面与背景都落在仓库为虚拟分组单独保存的那份配置上。
///
/// 样式与文字位置直接写明了「只影响这张卡片」：选完即关，调用方只更新
/// 这一张卡片；点遮罩关闭时返回 null。图片数量在滑杆松开时生效并关闭。
Future<AlbumMenuResult?> showAlbumActionsSheet(
  BuildContext context, {
  required String title,
  required int count,
  Album? album,
  AlbumCardStyle currentStyle = AlbumCardStyle.classic,
  AlbumCardTextAlign currentTextAlign = AlbumCardTextAlign.left,
  int currentPhotoCount = GalleryRepository.maxAlbumCardPhotos,
  String? coverSubtitle,
  String? backgroundSubtitle,
  BackgroundSetting? currentBackground,
}) async {
  final result = await showModalBottomSheet<AlbumMenuResult>(
    context: context,
    // 样式从 4 种扩到 16 种，菜单比原来长不少：允许超过默认 9/16 高度，
    // 小屏上仍能完整展示，必要时由内部滚动兜底。
    isScrollControlled: true,
    builder: (sheetContext) {
      final s = AppStrings.of(sheetContext);
      final scheme = Theme.of(sheetContext).colorScheme;
      return SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(sheetContext).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Text(
                      s.itemCount(count),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              // 样式是每张卡片自己的偏好：从哪张卡片的菜单打开，就只改哪一张
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          s.albumCardStyleTitle,
                          style: Theme.of(sheetContext).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const Spacer(),
                        Text(
                          s.albumCardOnly,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    // 16 种样式：只露出两行，剩余的靠上下拖动。
                    // 样式区自己滚动，下面的图片数量 / 文字位置不会被
                    // 五六行样式推得太远。
                    _AlbumStyleGrid(
                      currentStyle: currentStyle,
                      onSelected: (style) =>
                          Navigator.of(sheetContext)
                              .pop(AlbumMenuResult.style(style)),
                    ),
                  ],
                ),
              ),
              // 图片数量：只对照片样式生效，含封面；松开滑杆即保存并关闭
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Row(
                  children: [
                    Text(
                      s.albumPhotoCountTitle,
                      style: Theme.of(sheetContext).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        s.albumPhotoCountNote(
                          GalleryRepository.maxAlbumCardPhotos,
                        ),
                        textAlign: TextAlign.end,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: _AlbumPhotoCountSlider(
                  initial: currentPhotoCount,
                  onChanged: (value) =>
                      Navigator.of(sheetContext)
                          .pop(AlbumMenuResult.photoCount(value)),
                ),
              ),
              // 文字位置和样式一样是单卡偏好：标题与数量/体积一起对齐
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Row(
                  children: [
                    Text(
                      s.albumTextPositionTitle,
                      style: Theme.of(sheetContext).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    Text(
                      s.albumBottomText,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<AlbumCardTextAlign>(
                    segments: <ButtonSegment<AlbumCardTextAlign>>[
                      for (final align in AlbumCardTextAlign.values)
                        ButtonSegment<AlbumCardTextAlign>(
                          value: align,
                          label: Text(s.albumCardTextAlignLabel(align.name)),
                        ),
                    ],
                    selected: <AlbumCardTextAlign>{currentTextAlign},
                    // 三个选项都直接显示文字，不需要额外的选中图标
                    showSelectedIcon: false,
                    onSelectionChanged: (selection) {
                      Navigator.of(sheetContext)
                          .pop(AlbumMenuResult.textAlign(selection.first));
                    },
                  ),
                ),
              ),
              const Divider(height: 18, indent: 20, endIndent: 20),
              // 封面与背景对三种卡片都适用；收藏 / 未分类的配置由仓库
              // 单独保存，不改动里面任何一张照片。
              ListTile(
                leading: const Icon(Icons.image_outlined),
                title: Text(s.albumChangeCover),
                // 副标题说明当前封面来源，用户不用点进去就知道会改什么。
                subtitle: Text(
                  coverSubtitle ??
                      (album == null || album.coverItemId == null
                          ? s.albumCoverAuto
                          : s.albumCoverCustom),
                ),
                onTap: () =>
                    Navigator.of(sheetContext)
                        .pop(const AlbumMenuResult.action('cover')),
              ),
              ListTile(
                leading: const Icon(Icons.wallpaper_rounded),
                title: Text(s.backgroundImage),
                subtitle: Text(backgroundSubtitle ?? s.albumCardOnly),
                // 已选背景的小缩略图：和设置页、更多菜单保持同一视觉语言
                trailing: currentBackground == null
                    ? null
                    : BackgroundThumbnail(setting: currentBackground, size: 40),
                onTap: () =>
                    Navigator.of(sheetContext)
                        .pop(const AlbumMenuResult.action('background')),
              ),
              // 重命名 / 删除只对真实相册开放
              if (album != null) ...[
                ListTile(
                  leading: const Icon(Icons.drive_file_rename_outline_rounded),
                  title: Text(s.albumRenameTitle),
                  onTap: () =>
                      Navigator.of(sheetContext)
                          .pop(const AlbumMenuResult.action('rename')),
                ),
                ListTile(
                  // 删除项整体染成错误色（图标 + 文字），是这一列里唯一的危险操作，
                  // 用颜色在扫视时就能区分开。
                  leading: Icon(
                    Icons.delete_outline_rounded,
                    color: scheme.error,
                  ),
                  title: Text(
                    s.albumDeleteTitle,
                    style: TextStyle(color: scheme.error),
                  ),
                  // 明确「只删相册不删照片」，否则用户不敢点。
                  subtitle: Text(s.albumDeleteKeepsItems),
                  onTap: () =>
                      Navigator.of(sheetContext)
                          .pop(const AlbumMenuResult.action('delete')),
                ),
              ],
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
    },
  );
  return result;
}

/// 图片数量滑杆：1~13 张（含封面）。
///
/// 拖动时只改这里的本地值，让数值标签跟着走；松手后才把最终值交给
/// 菜单。值没变就不回调，避免轻点一下就把菜单关掉。上限来自仓库常量，
/// 和数据结构里的 clamp 保持同一份定义。
class _AlbumPhotoCountSlider extends StatefulWidget {
  const _AlbumPhotoCountSlider({
    required this.initial,
    required this.onChanged,
  });

  /// 菜单打开时的图片数量
  final int initial;

  /// 松手且值发生变化时回调最终数量
  final ValueChanged<int> onChanged;

  @override
  State<_AlbumPhotoCountSlider> createState() => _AlbumPhotoCountSliderState();
}

class _AlbumPhotoCountSliderState extends State<_AlbumPhotoCountSlider> {
  late int _value = widget.initial.clamp(
    GalleryRepository.minAlbumCardPhotos,
    GalleryRepository.maxAlbumCardPhotos,
  );

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Slider(
            value: _value.toDouble(),
            min: GalleryRepository.minAlbumCardPhotos.toDouble(),
            max: GalleryRepository.maxAlbumCardPhotos.toDouble(),
            // 1 / 2 / … / 12 一档一张
            divisions:
                GalleryRepository.maxAlbumCardPhotos -
                GalleryRepository.minAlbumCardPhotos,
            label: s.albumPhotoCountValue(_value),
            onChanged: (value) => setState(() => _value = value.round()),
            onChangeEnd: (value) {
              final next = value.round();
              if (next == widget.initial) return;
              widget.onChanged(next);
            },
          ),
        ),
        SizedBox(
          // 定宽避免 1 张 / 13 张 位数变化时轨道左右抖；
          // 英语 "13 photos" 比中文更长，留到 64 以免溢出
          width: 64,
          child: Text(
            s.albumPhotoCountValue(_value),
            textAlign: TextAlign.end,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// 样式选择网格：固定 4 列，只露出两行；上下拖动看其余样式。
///
/// 打开菜单时按当前选中的样式把列表滚到对应的两行，选中的是最后一行的
/// 样式也能立刻看到。视口高度固定，下面的图片数量 / 文字位置不会被
/// 五行样式推得太远。
class _AlbumStyleGrid extends StatefulWidget {
  const _AlbumStyleGrid({required this.currentStyle, required this.onSelected});

  final AlbumCardStyle currentStyle;
  final ValueChanged<AlbumCardStyle> onSelected;

  @override
  State<_AlbumStyleGrid> createState() => _AlbumStyleGridState();
}

class _AlbumStyleGridState extends State<_AlbumStyleGrid> {
  static const int _columns = 4;
  static const int _visibleRows = 2;
  static const double _spacing = 8;
  static const double _tileHeight = 78;
  static const double _viewportHeight =
      _visibleRows * _tileHeight + (_visibleRows - 1) * _spacing;

  late final ScrollController _controller = ScrollController(
    initialScrollOffset: _initialOffset(),
  );

  /// 选中的样式在第几行，就把那一行所在的「两行一页」滚到视口里。
  double _initialOffset() {
    final styles = AlbumCardStyle.values;
    final rows = (styles.length / _columns).ceil();
    final contentHeight = rows * _tileHeight + (rows - 1) * _spacing;
    final maxScroll = math.max(0.0, contentHeight - _viewportHeight);
    final index = styles.indexOf(widget.currentStyle);
    final row = index < 0 ? 0 : index ~/ _columns;
    final topRow = (row ~/ _visibleRows) * _visibleRows;
    return (topRow * (_tileHeight + _spacing)).clamp(0.0, maxScroll).toDouble();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final styles = AlbumCardStyle.values;
    final needsScroll = styles.length > _columns * _visibleRows;
    return Column(
      children: [
        SizedBox(
          height: _viewportHeight,
          child: Scrollbar(
            controller: _controller,
            // 常显一条细滚动条，暗示这里还有两行之外的样式
            thumbVisibility: true,
            thickness: 2.5,
            radius: const Radius.circular(4),
            child: SingleChildScrollView(
              key: const ValueKey<String>('album_style_scroll'),
              controller: _controller,
              physics: const BouncingScrollPhysics(),
              // 给滚动条留出位置，最后一列不会被压住
              padding: const EdgeInsets.only(right: 6),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final itemWidth =
                      (constraints.maxWidth - _spacing * (_columns - 1)) /
                      _columns;
                  return Wrap(
                    spacing: _spacing,
                    runSpacing: _spacing,
                    children: [
                      for (final style in styles)
                        SizedBox(
                          width: itemWidth,
                          height: _tileHeight,
                          child: _AlbumStyleChoice(
                            style: style,
                            selected: style == widget.currentStyle,
                            onTap: () => widget.onSelected(style),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        if (needsScroll) ...[
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.unfold_more_rounded,
                size: 15,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Text(
                AppStrings.of(context).albumStyleScrollHint,
                style: TextStyle(
                  fontSize: 11.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// 菜单里的一格样式：上方是缩略示意，下方是名称；选中时描主题色。
class _AlbumStyleChoice extends StatelessWidget {
  const _AlbumStyleChoice({
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final AlbumCardStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
          decoration: BoxDecoration(
            color: selected ? scheme.primary.withValues(alpha: 0.08) : null,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? scheme.primary
                  : scheme.outlineVariant.withValues(alpha: 0.55),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 40,
                width: 56,
                child: Center(
                  child: _AlbumStylePreview(
                    style: style,
                    tint: selected ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 5),
              Text(
                s.albumCardStyleLabel(style.name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.2,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 样式选项的缩略示意：直接调用相册卡片的排版函数，把真实摆法
/// 按比例缩到一个 34px 的小方框里；预览和网格里的卡片永远同步。
///
/// 画框用白色，深色主题下也保持一致；不加载真实照片，只用色块。
class _AlbumStylePreview extends StatelessWidget {
  const _AlbumStylePreview({required this.style, required this.tint});

  final AlbumCardStyle style;
  final Color tint;

  /// 预览方框边长；比外层 40 高略小，给旋转出来的角留余量。
  static const double _side = 36;

  /// 这些样式的封面会盖住大部分底卡；预览时把封面缩到 0.78，
  /// 层数 / 扇面 / 环形才看得见（真实卡片的尺寸不受影响）。
  static const Set<AlbumCardStyle> _shrinkCoverStyles = <AlbumCardStyle>{
    AlbumCardStyle.stacked,
    AlbumCardStyle.fan,
    AlbumCardStyle.scatter,
    AlbumCardStyle.carousel,
  };

  /// 这些样式的辨识点在「静止形态」，预览用静止摆法：
  /// 立方是立方体、瀑布是错落高度、阶梯是主图居中、照片全在右下方的对角线。
  static const Set<AlbumCardStyle> _restPreviewStyles = <AlbumCardStyle>{
    AlbumCardStyle.staircase,
    AlbumCardStyle.spiral,
    AlbumCardStyle.cube,
    AlbumCardStyle.waterfall,
    AlbumCardStyle.accordion,
    AlbumCardStyle.focusGrid,
    AlbumCardStyle.vinyl,
    AlbumCardStyle.stamp,
    AlbumCardStyle.windowsFolder,
  };

  @override
  Widget build(BuildContext context) {
    // 默认样式不是照片排版，单独画「封面 + 两行字」的小图标。
    if (style == AlbumCardStyle.classic) return _buildClassic();

    // 固定 5 张照片（封面 + 4 张底片），能同时看出层数、角度和方向；
    // seed 固定，预览不会每次弹出菜单都换一种摆法。
    final prints = albumCardPrints(
      style,
      backPhotoCount: 4,
      seed: albumCardSeed('album-style-preview'),
    );
    return SizedBox(
      width: 52,
      height: 40,
      child: Center(
        child: SizedBox.square(
          dimension: _side,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final print in prints)
                // 展开的样式看清层数；其余用静止摆法保留身份。
                _previewLayer(print),
            ],
          ),
        ),
      ),
    );
  }

  /// 预览里的一层照片：按样式选择静止 / 展开摆法，并应用斜切。
  Widget _previewLayer(AlbumCardPrint print) {
    final useRest = _restPreviewStyles.contains(style);
    final center = useRest ? print.center : print.pressedCenter;
    final baseWidth = useRest ? print.width : print.pressedWidth;
    final baseHeight = useRest ? print.height : print.pressedHeight;
    final turns = useRest ? print.turns : print.pressedTurns;
    final skewX = useRest ? print.skewX : print.pressedSkewX;
    final skewY = useRest ? print.skewY : print.pressedSkewY;
    final shrink = print.isCover && _shrinkCoverStyles.contains(style)
        ? 0.78
        : 1.0;
    final width = baseWidth * _side * shrink;
    final height = baseHeight * _side * shrink;
    final shear = Matrix4.identity()
      ..setEntry(0, 1, skewX)
      ..setEntry(1, 0, skewY);
    return Positioned(
      left: center.dx * _side - width / 2,
      top: center.dy * _side - height / 2,
      width: width,
      height: height,
      child: Transform.rotate(
        angle: turns * math.pi * 2,
        child: Transform(
          alignment: Alignment.center,
          transform: shear,
          child: _previewPrint(
            tint: tint,
            film: print.film,
            polaroid: print.polaroid,
            vinyl: print.vinyl,
            stamp: print.stamp,
            back: !print.isCover,
            alpha: print.isCover ? 0.84 : 0.38 + 0.09 * (print.photoIndex % 4),
          ),
        ),
      ),
    );
  }

  /// 默认样式：一张封面 + 两行文字，和网格里的主视觉一致。
  Widget _buildClassic() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 30,
          height: 20,
          decoration: BoxDecoration(
            color: tint.withValues(alpha: 0.32),
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(height: 2.5),
        Container(
          width: 20,
          height: 2.5,
          decoration: BoxDecoration(
            color: tint.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(1),
          ),
        ),
        const SizedBox(height: 2),
        Container(
          width: 14,
          height: 2,
          decoration: BoxDecoration(
            color: tint.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(1),
          ),
        ),
      ],
    );
  }

  /// 一张迷你照片：白框 / 深色胶片框 + 内侧色块，铺满父级给的空间。
  Widget _previewPrint({
    required Color tint,
    required bool film,
    required bool polaroid,
    required bool vinyl,
    required bool stamp,
    required bool back,
    required double alpha,
  }) {
    if (vinyl) {
      return Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xFF151515),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.16),
            width: 0.7,
          ),
        ),
        child: Center(
          child: FractionallySizedBox(
            widthFactor: 0.54,
            heightFactor: 0.54,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: tint.withValues(alpha: alpha),
                border: Border.all(color: const Color(0xFFE6D6AE), width: 0.6),
              ),
            ),
          ),
        ),
      );
    }
    if (stamp) {
      return PhysicalShape(
        clipper: const StampClipper(notch: 1.1, spacing: 3.0, radius: 0.8),
        color: Colors.white,
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.24),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(1.3),
          child: SizedBox.expand(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: tint.withValues(alpha: alpha),
                borderRadius: BorderRadius.circular(0.6),
              ),
            ),
          ),
        ),
      );
    }
    final frame = film ? const Color(0xFF17181A) : Colors.white;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 小方框里的相框也要收住圆角和内边距，否则瀑布的窄条、
        // 立方体的顶面会缩成小胶囊。
        final shortest = constraints.biggest.shortestSide;
        final pad = math.min(2.0, shortest * 0.12);
        final bottom = polaroid ? math.min(4.5, shortest * 0.25) : pad;
        final radius = math.min(4.0, shortest * 0.18);
        return Container(
          padding: EdgeInsets.fromLTRB(pad, pad, pad, bottom),
          decoration: BoxDecoration(
            color: frame,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: Colors.black.withValues(alpha: film ? 0.20 : 0.06),
              width: 0.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: back ? 0.08 : 0.14),
                blurRadius: 2,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          child: SizedBox.expand(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: tint.withValues(alpha: alpha),
                borderRadius: BorderRadius.circular(
                  math.min(film ? 1.0 : 2.0, shortest * 0.08),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
