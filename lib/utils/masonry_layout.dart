// 瀑布流格子的宽高比计算：应用内网格与系统相册导入面板共用。
//
// 位置：只做纯计算，不碰 Widget / 文件。导入时已经把这些像素尺寸写进
// MediaItem / SystemAsset，布局阶段直接换算成格子高度，不需要等图片解码。
//
// 取舍：比例夹在 2/3~3/2。长截图与全景图若按原始比例排，会出现一条极长
// 或极扁的格子，把整列撑开；夹住之后仍能看出横竖差异，版面不会失控。
// 视频强制正方形：原生元数据里的 VIDEO_WIDTH/HEIGHT 是编码尺寸，不包含
// 旋转信息，竖拍视频会被当成横图，按它排版会和封面方向相反。

/// 瀑布流允许的最小宽高比（宽 / 高）：竖图最高约为格宽 1.5 倍。
const double masonryMinAspectRatio = 2 / 3;

/// 瀑布流允许的最大宽高比（宽 / 高）：横图最扁约为格宽 2/3。
const double masonryMaxAspectRatio = 3 / 2;

/// 返回瀑布流格子的宽高比（宽 / 高）。
///
/// [forceSquare] 用于视频：编码尺寸不保证与显示方向一致，统一按正方形
/// 处理，避免竖拍视频在瀑布流里变成横条。取不到尺寸的老数据同样退回 1。
double masonryAspectRatio({
  required int width,
  required int height,
  bool forceSquare = false,
}) {
  if (forceSquare || width <= 0 || height <= 0) return 1;
  return (width / height)
      .clamp(masonryMinAspectRatio, masonryMaxAspectRatio)
      .toDouble();
}

/// 列数低于 4 时自动使用瀑布流（2 / 3 列），4 列及以上使用正方形网格。
///
/// 瀑布流不再是独立开关：设置里删掉了它，页面只按当前列数推导。这样
/// 双指捏合跨过 3 → 4 时布局会自动切换，不需要额外的模式入口。
bool masonryEnabledForColumns(int columns) => columns < 4;

/// 一屏瀑布流的纯布局结果：每一格的列、纵坐标与总高度。
///
/// 只做计算，不碰 Widget：`MediaGridView` 的自定义 SliverGrid 委托与
/// 「改列数后保持视口顶部项」的滚动修正共用同一份数据，布局与锚点换算
/// 才不会各算一套。
class MasonryTileLayout {
  const MasonryTileLayout({
    required this.tileExtent,
    required this.mainAxisOffsets,
    required this.mainAxisExtents,
    required this.crossAxisOffsets,
    required this.totalExtent,
    required this.maxExtent,
  });

  /// 单格宽度（逻辑像素，已扣掉列间距）。
  final double tileExtent;

  /// 每一格的顶部相对网格起点的距离。
  final List<double> mainAxisOffsets;

  /// 每一格的高度。
  final List<double> mainAxisExtents;

  /// 每一格左侧相对网格起点的距离。
  final List<double> crossAxisOffsets;

  /// 网格总高度（最后一个格子底边；不含尾部间距）。
  final double totalExtent;

  /// 最高的单格高度，用来把「找第一个可见格」的搜索范围收窄。
  final double maxExtent;

  int get length => mainAxisOffsets.length;
}

/// 计算瀑布流每一格的位置。
///
/// 规则与常见瀑布流一致：按条目顺序，每个条目放进当前最矮的一列
/// （同高时选最左边的列），因此纵向偏移随下标单调不减——这一点是它能
/// 直接喂给 Flutter 的 `SliverGridLayout` 的前提。
MasonryTileLayout computeMasonryTileLayout({
  required List<double> aspectRatios,
  required int columns,
  required double crossAxisExtent,
  required double spacing,
}) {
  final count = aspectRatios.length;
  final columnCount = columns.clamp(1, 32);
  final usable = crossAxisExtent - spacing * (columnCount - 1);
  final tileExtent = usable > 0 ? usable / columnCount : 0.0;
  final offsets = List<double>.filled(count, 0);
  final extents = List<double>.filled(count, 0);
  final crossOffsets = List<double>.filled(count, 0);
  final columnHeights = List<double>.filled(columnCount, 0);
  var maxExtent = 0.0;

  for (var i = 0; i < count; i++) {
    // 选当前最矮的列；用严格小于保证同高时取下标最小的列。
    var column = 0;
    for (var c = 1; c < columnCount; c++) {
      if (columnHeights[c] < columnHeights[column]) column = c;
    }
    final aspect = aspectRatios[i];
    final extent = tileExtent / (aspect > 0 ? aspect : 1);
    offsets[i] = columnHeights[column];
    extents[i] = extent;
    crossOffsets[i] = column * (tileExtent + spacing);
    columnHeights[column] += extent + spacing;
    if (extent > maxExtent) maxExtent = extent;
  }

  var tallest = 0.0;
  for (final height in columnHeights) {
    if (height > tallest) tallest = height;
  }
  return MasonryTileLayout(
    tileExtent: tileExtent,
    mainAxisOffsets: offsets,
    mainAxisExtents: extents,
    crossAxisOffsets: crossOffsets,
    // 每列末尾都多算了一个间距，总高度要扣掉最后一个。
    totalExtent: count == 0
        ? 0
        : (tallest - spacing).clamp(0.0, double.infinity),
    maxExtent: maxExtent,
  );
}
