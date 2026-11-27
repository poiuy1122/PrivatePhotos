// 统计页：只读展示应用内总占用、图片/视频/项目束/收藏/相册计数、相册分布
// 与项目束统计。
// 数据全部取自 GalleryRepository 的派生 getter（totalBytes、imageCount…），
// 页面不持有状态、也不落盘，仓库 notify 后重建即可，所以是 StatelessWidget。
// 与设置页的分工：设置页只管「存在哪、怎么维护」，这里回答「用了多少」。
// 相册 / 项目束的分布条都按「本行数量 / 同组最大值」归一化，只做相对比较，
// 不是容量占比。点相册行进入 album_detail_page.dart，统一用 CollectionRef
// 指定集合；点项目束行进入查看器，只在项目束之间翻页。
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_common.dart';
import '../l10n/strings_secondary.dart';
import '../models/collection_ref.dart';
import '../models/media_item.dart';
import '../services/gallery_repository.dart';
import '../utils/formatters.dart';
import '../utils/viewer_transition.dart';
import 'album_detail_page.dart';
import 'viewer_page.dart';

/// 存储与统计
///
/// 纯展示页：所有数字都从仓库现算，不缓存也不持久化。
class StatsPage extends StatelessWidget {
  const StatsPage({super.key});

  /// 每次 build 现算，页面本身没有生命周期开销。
  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    // watch：导入、删除、切换存储位置都会让这些数字立刻更新。
    final repo = context.watch<GalleryRepository>();
    final scheme = Theme.of(context).colorScheme;
    // items 只含顶层项，项目束内部的图片不会重复计数。
    final items = repo.items;
    final albums = repo.albums;
    // 未分类在下面三处出现（空态、行、条宽）再加上占用空间；派生一次
    // 复用。此前每次都调 repo.unfiledItems，等于一次 build 把全库过滤
    // 并排序四遍。
    final unfiled = repo.unfiledItems;
    final unfiledBytes = unfiled.fold<int>(
      0,
      (sum, item) => sum + item.sizeBytes,
    );
    // 相册占用一次算完：逐行调 bytesOfAlbum 会为每个相册重建 id 表。
    final bytesByAlbum = repo.albumBytes();
    // 项目束也按顶层项取；每束的张数用它自己的 bundleItemIds，
    // 与顶部「N 张图片」把束算作一张的口径分开说明。
    final bundles = <MediaItem>[
      for (final item in items)
        if (item.isBundle) item,
    ];
    final bundledImageCount = bundles.fold<int>(
      0,
      (sum, bundle) => sum + bundle.bundleCount,
    );
    // 归一化基准从 1 起步：相册 / 项目束全空时不会除零。
    final maxCount = albums.fold<int>(
      1,
      (value, album) => album.count > value ? album.count : value,
    );
    final maxBundleCount = bundles.fold<int>(
      1,
      (value, bundle) =>
          bundle.bundleCount > value ? bundle.bundleCount : value,
    );

    return Scaffold(
      appBar: AppBar(
        // 标题栏保持全透明，滚动内容从栏下穿过
        title: Text(s.secondaryStatsTitle),
      ),
      body: ListView(
        // 左右 18 与设置页一致；底部 32 给系统手势条留白。
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
        children: [
          // 顶部主色渐变卡：用一个大数字回答「总共占了多少」。
          Container(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  scheme.primary,
                  // 右下角把主色调淡到 72%，渐变才有方向感而不死板。
                  scheme.primary.withValues(alpha: 0.72),
                ],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.secondaryStatsTotalUsageLabel,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.82),
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  formatBytes(repo.totalBytes),
                  // 30 号是整页最大的字，作为唯一的视觉焦点。
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  // 胶囊自动换行：窄屏也不会互相挤压。
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _StatPill(
                      icon: Icons.photo_outlined,
                      label: s.secondaryStatsImages(repo.imageCount),
                    ),
                    _StatPill(
                      icon: Icons.videocam_outlined,
                      label: s.secondaryStatsVideos(repo.videoCount),
                    ),
                    _StatPill(
                      icon: Icons.auto_stories_outlined,
                      label: s.secondaryStatsBundles(repo.bundleCount),
                    ),
                    _StatPill(
                      icon: Icons.favorite_border_rounded,
                      label: s.secondaryStatsFavorites(repo.favoriteCount),
                    ),
                    _StatPill(
                      icon: Icons.photo_album_outlined,
                      label: s.secondaryStatsAlbums(albums.length),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          // 「共 N 项」按顶层项算：项目束算一项，内部图片不另计。
          _SectionTitle(
            title: s.secondaryStatsAlbumDistribution,
            trailing: s.secondaryStatsAlbumDistributionTotal(items.length),
          ),
          // 相册和未分类都空时，才值得显示这句引导。
          if (albums.isEmpty && unfiled.isEmpty)
            _EmptyHint(text: s.secondaryStatsEmptyGallery)
          else ...[
            // 每行一个相册：名称、项数/占用、按最大相册归一化的条宽。
            for (final album in albums)
              _StatRow(
                title: album.name,
                trailing: s.secondaryStatsAlbumRow(
                  album.count,
                  formatBytes(bytesByAlbum[album.id] ?? 0),
                ),
                fraction: album.count / maxCount,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) => AlbumDetailPage(
                      collection: CollectionRef.album(album.id),
                    ),
                  ),
                ),
              ),
            // 未分类不是真相册，用虚拟集合引用查询与跳转。
            if (unfiled.isNotEmpty)
              _StatRow(
                title: s.uncategorized,
                trailing: s.secondaryStatsAlbumRow(
                  unfiled.length,
                  formatBytes(unfiledBytes),
                ),
                fraction: unfiled.length / maxCount,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) => const AlbumDetailPage(
                      collection: CollectionRef.unfiled(),
                    ),
                  ),
                ),
              ),
          ],
          const SizedBox(height: 24),
          // 项目束单独成组：顶部「N 张图片」把每束算一张，这里展开成实际张数。
          _SectionTitle(
            title: s.secondaryStatsBundleSection,
            trailing: bundles.isEmpty
                ? null
                : s.secondaryStatsBundleSummary(
                    bundles.length,
                    bundledImageCount,
                  ),
          ),
          if (bundles.isEmpty)
            _EmptyHint(text: s.secondaryStatsNoBundles)
          else
            for (var index = 0; index < bundles.length; index++)
              _StatRow(
                title: s.secondaryStatsBundleRowTitle(
                  bundles[index].bundleCount,
                ),
                // createdAt 是内部最早一张的拍摄时间，用来区分同名行。
                subtitle: s.secondaryStatsBundleEarliest(
                  formatDay(bundles[index].createdAt, strings: s),
                ),
                trailing: formatBytes(bundles[index].sizeBytes),
                fraction: bundles[index].bundleCount / maxBundleCount,
                onTap: () => _openBundle(context, bundles, index),
              ),
        ],
      ),
    );
  }

  /// 点项目束行：打开查看器并停留在这个束上。
  ///
  /// ids 只放全部项目束，不混入普通图片和视频：这个入口的语境是「看项目束」，
  /// 左右滑就是在束与束之间切换，与时间线里混排翻页互不干扰。
  void _openBundle(BuildContext context, List<MediaItem> bundles, int index) {
    Navigator.of(context).push(
      mediaViewerRoute<void>(
        (context) => MediaViewerPage(
          ids: <String>[for (final bundle in bundles) bundle.id],
          initialIndex: index,
        ),
      ),
    );
  }
}

/// 渐变卡里的白色小胶囊：图标 + 一句计数。
///
/// 底色用白色 18% 的透明层，压在任意主色上都够亮，不需要按主题取色。
class _StatPill extends StatelessWidget {
  const _StatPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// 分组标题：左侧标题，右侧可选的灰色摘要（例如「共 N 项」）。
class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 4, 2, 10),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 12),
          if (trailing != null)
            // Expanded + 右对齐：摘要文案变长（例如项目束汇总）时优先
            // 省略号截断，而不是把整行撑出屏幕。
            Expanded(
              child: Text(
                trailing!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontSize: 11.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            )
          else
            const Spacer(),
        ],
      ),
    );
  }
}

/// 分布列表的一行：标题、可选的说明、右侧摘要，以及归一化的条宽。
///
/// 相册行与项目束行共用这套排版；[fraction] 由调用方算好（本行数量 /
/// 同组最大值），这里只负责画。点按行为也由调用方决定：相册进详情，
/// 项目束进查看器。
class _StatRow extends StatelessWidget {
  const _StatRow({
    required this.title,
    this.subtitle,
    required this.trailing,
    required this.fraction,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final String trailing;
  final double fraction;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      // 只有项目束行需要第二行：同名束用最早一张的日期区分。
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  trailing,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                // 防御性 clamp：进度值必须在 0~1，越界会触发断言。
                value: fraction.clamp(0.0, 1.0),
                // 5 是细条：这里表达的是相对多少，不需要抢视觉。
                minHeight: 5,
                backgroundColor: scheme.surfaceContainerHighest,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 空态提示：比 EmptyView 更轻，只占一行文字，不打断阅读。
class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
