// 集合引用：把「真实相册 / 收藏 / 未分类」统一成同一种页面入参。
//
// 收藏与未分类不是 Album 实体，但它们在相册页、详情页、封面和背景设置里
// 都按 cardKey 参与同一套逻辑。这里只描述「指向哪个集合」，不持有数据：
// 具体内容仍由 GalleryRepository 按 kind 查询，避免把虚拟分组做成真相册。

/// 集合的种类。
enum CollectionKind {
  /// 真实相册，使用 [CollectionRef.albumId]。
  album,

  /// 跨相册的收藏，由 MediaItem.favorite 决定成员。
  favorites,

  /// 未归入任何相册的顶层内容，由相册归属的补集决定成员。
  unfiled,
}

/// 指向一个相册、收藏或未分类集合的值对象。
///
/// 相等性按 [kind] + [albumId] 比较，可以直接用作 Map 的 key。
class CollectionRef {
  /// 指向真实相册；[albumId] 必须非空。
  const CollectionRef.album(String this.albumId) : kind = CollectionKind.album;

  /// 指向「收藏」虚拟分组。
  const CollectionRef.favorites()
    : kind = CollectionKind.favorites,
      albumId = null;

  /// 指向「未分类」虚拟分组。
  const CollectionRef.unfiled() : kind = CollectionKind.unfiled, albumId = null;

  /// 收藏卡片的虚拟 key；与 GalleryRepository.favoritesCardKey 保持同一值。
  static const String favoritesCardKey = '__favorites__';

  /// 未分类卡片的虚拟 key；与 GalleryRepository.unfiledCardKey 保持同一值。
  static const String unfiledCardKey = '__unfiled__';

  /// 集合种类。
  final CollectionKind kind;

  /// 真实相册 id；收藏 / 未分类为 null。
  final String? albumId;

  /// 是否为真实相册。
  bool get isAlbum => kind == CollectionKind.album;

  /// 是否为「收藏」虚拟分组。
  bool get isFavorites => kind == CollectionKind.favorites;

  /// 是否为「未分类」虚拟分组。
  bool get isUnfiled => kind == CollectionKind.unfiled;

  /// 是否为没有 Album 实体的虚拟分组（收藏 / 未分类）。
  bool get isVirtual => !isAlbum;

  /// 卡片配置（封面、背景、样式、顺序）使用的稳定 key。
  ///
  /// 真实相册用相册 id；收藏 / 未分类用各自的虚拟 key。索引里保存的
  /// 封面、背景、卡片样式都按这个 key 读取，所以三种集合共用同一套配置。
  String get cardKey => switch (kind) {
    CollectionKind.album => albumId!,
    CollectionKind.favorites => favoritesCardKey,
    CollectionKind.unfiled => unfiledCardKey,
  };

  /// 把卡片 key 还原成集合引用；空 key 返回 null。
  ///
  /// 未知的非空 key 一律当作相册 id，是否真实存在由仓库查询时判断。
  static CollectionRef? fromCardKey(String key) {
    if (key.isEmpty) return null;
    if (key == favoritesCardKey) return const CollectionRef.favorites();
    if (key == unfiledCardKey) return const CollectionRef.unfiled();
    return CollectionRef.album(key);
  }

  @override
  bool operator ==(Object other) =>
      other is CollectionRef && other.kind == kind && other.albumId == albumId;

  @override
  int get hashCode => Object.hash(kind, albumId);

  @override
  String toString() => switch (kind) {
    CollectionKind.album => 'CollectionRef.album($albumId)',
    CollectionKind.favorites => 'CollectionRef.favorites()',
    CollectionKind.unfiled => 'CollectionRef.unfiled()',
  };
}
