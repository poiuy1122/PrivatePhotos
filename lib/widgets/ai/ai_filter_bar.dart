// AI 页面共用的筛选状态与胶囊栏：相册 / 类型 / 排序 / 平铺。
//
// 图片页的两行胶囊在 AI 页面里同样适用：相册行控制「在哪一组媒体里找」，
// 功能行控制类型与浏览视图。语义检索时，相册与类型同时收窄检索范围；
// 排序与平铺只影响未搜索时的浏览网格，命中结果始终按相似度排序。
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../../l10n/strings_ai.dart';
import '../../models/media_item.dart';
import '../../services/gallery_repository.dart';
import '../../utils/media_order.dart';
import '../filter_bar.dart';

/// 最近改动的是哪一维；页面据此决定「重搜」还是「回到浏览视图」。
enum AiFilterField { album, kind, order, flatView }

/// AI 页面共用的筛选状态。
///
/// 页面持有一个实例并监听它的通知；胶囊栏只是它的只读视图。这样筛选值、
/// 浏览列表、检索范围只有一份来源，搜索逻辑不需要再从控件里回读状态。
class AiFilterController extends ChangeNotifier {
  AiFilterController(this.repo, {String initialKind = 'all'})
    : _kindKey = initialKind;

  /// 仓库只读：相册、收藏、未分类与列数都从这里现取。
  final GalleryRepository repo;

  String _albumKey = 'all';
  String _kindKey;
  bool _ascending = false;

  /// 平铺的本地覆盖：null 时跟随仓库，和图片页的临时视角同一套规则。
  bool? _flatViewOverride;
  AiFilterField? _lastChanged;

  String get albumKey => _albumKey;
  String get kindKey => _kindKey;
  bool get ascending => _ascending;

  /// 当前是否连续平铺（不按日期分组）。
  bool get flatView => _flatViewOverride ?? repo.flatView;

  /// 最近一次改动；页面在监听回调里读取，用来区分胶囊的语义。
  AiFilterField? get lastChanged => _lastChanged;

  void setAlbum(String key) {
    if (key == _albumKey) return;
    _albumKey = key;
    _lastChanged = AiFilterField.album;
    notifyListeners();
  }

  void setKind(String key) {
    if (key == _kindKey) return;
    _kindKey = key;
    _lastChanged = AiFilterField.kind;
    notifyListeners();
  }

  void setAscending(bool value) {
    if (value == _ascending) return;
    _ascending = value;
    _lastChanged = AiFilterField.order;
    notifyListeners();
  }

  void setFlatView(bool value) {
    if (value == flatView) return;
    _flatViewOverride = value;
    _lastChanged = AiFilterField.flatView;
    notifyListeners();
  }

  /// 相册胶囊选项；文案里直接带数量，与图片页保持同一套写法。
  List<FilterOption> albumOptions(AppStrings strings) => <FilterOption>[
    FilterOption('all', strings.aiAllFilter(repo.itemCount)),
    FilterOption('favorites', strings.aiFavoritesFilter(repo.favoriteCount)),
    for (final album in repo.albums)
      FilterOption(album.id, '${album.name} ${album.count}'),
    FilterOption('unfiled', strings.aiUnfiledFilter(repo.unfiledCount)),
  ];

  /// 当前相册 + 类型筛选后的全量媒体（未排序）。
  List<MediaItem> get scopedItems {
    var list = switch (_albumKey) {
      'all' => repo.items,
      'favorites' => repo.favoriteItems,
      'unfiled' => repo.unfiledItems,
      _ => repo.itemsOfAlbum(_albumKey),
    };
    if (_kindKey != 'all') {
      list = list
          .where((item) => item.kind.matchesFilter(_kindKey))
          .toList(growable: false);
    }
    return list;
  }

  /// 浏览视图用的列表：相册 / 类型过滤后再按当前排序方向排好。
  List<MediaItem> get browseItems =>
      mediaInBrowseOrder(scopedItems, ascending: _ascending);

  /// 把任意列表（例如找相似的命中）按当前相册 / 类型范围过滤。
  ///
  /// 两个维度都是「全部」时直接返回原列表，避免每次都建一份全库 id 集合。
  List<MediaItem> filterScoped(List<MediaItem> items) {
    if (_albumKey == 'all' && _kindKey == 'all') return items;
    final allowed = <String>{for (final item in scopedItems) item.id};
    return <MediaItem>[
      for (final item in items)
        if (allowed.contains(item.id)) item,
    ];
  }

  /// 调用 service.searchByText 时使用的范围；全库时返回 null。
  ///
  /// 只选相册或只选类型时也返回具体 id 集合，保证「相册胶囊限定检索范围」
  /// 与「类型胶囊只检索对应类型」同时在索引层生效，而不是命中后再截断。
  Set<String>? get searchScopeItemIds {
    if (_albumKey == 'all' && _kindKey == 'all') return null;
    return <String>{for (final item in scopedItems) item.id};
  }
}

/// AI 页面顶部的相册 + 功能胶囊栏。
///
/// 直接复用图片页的 [MediaFilterBar]；是否显示相册行 / 功能行仍由设置里的
/// 两个开关控制，避免 AI 页与图片页出现不同的可配置性。
class AiFilterBar extends StatelessWidget {
  const AiFilterBar({
    super.key,
    required this.controller,
    this.padding = const EdgeInsets.fromLTRB(14, 2, 14, 6),
  });

  final AiFilterController controller;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return MediaFilterBar(
      albumOptions: controller.albumOptions(s),
      albumKey: controller.albumKey,
      onAlbumSelected: controller.setAlbum,
      kindKey: controller.kindKey,
      onKindSelected: controller.setKind,
      showKind: controller.repo.showKindBar,
      showAlbums: controller.repo.showAlbumBar,
      ascending: controller.ascending,
      onOrderSelected: controller.setAscending,
      flatView: controller.flatView,
      onFlatSelected: controller.setFlatView,
      padding: padding,
    );
  }
}
