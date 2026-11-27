// 相册页顶部的 EmbeddingGemma 功能卡：只在设置里开启后出现。
//
// 四个入口（语义搜图 / 搜寻相似 / 智能整理 / 相册相似）按 2×2 排布，
// 每格是图标 + 标题的按钮，点击直接进入对应功能；卡内同时展示索引进度，
// 用户不必回设置页确认模型是否还在跑。标题栏的 [AiFeatureToggle] 可以
// 整卡收起。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_strings.dart';
import '../../l10n/strings_ai.dart';
import '../../pages/ai_album_similar_page.dart';
import '../../pages/ai_organize_page.dart';
import '../../pages/ai_search_page.dart';
import '../../pages/ai_similar_page.dart';
import '../../services/ai/ai_provider.dart';
import '../../services/ai/embedding_gemma_service.dart';
import '../../services/gallery_repository.dart';
import '../glass_surface.dart';
import '../snack.dart';

/// AI 功能卡是否具备显示条件：服务已启用且模型已安装。
bool _aiCardAvailable(EmbeddingGemmaService? service) =>
    service != null &&
    service.isSupported &&
    service.enabled &&
    service.status != AiModelStatus.notInstalled;

/// 相册页顶部的 AI 功能入口卡。
class AiFeatureCard extends StatelessWidget {
  const AiFeatureCard({super.key, this.replica = false});

  /// 飞行副本模式：跳过「仓库里是否展开」「模型是否可用」的判断，只按
  /// 服务当前状态画卡片。收起 / 展开时页面在 Overlay 里重建一份同样的
  /// 视觉，副本才能飞过标题栏而不被布局裁掉。
  final bool replica;

  void _open(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    // 不用 maybeWatchAi：索引进度每两条通知一次，订阅会把整页相册网格
    // 一起重建。这里只取实例，再用 ListenableBuilder 把重建范围限制在卡片内。
    final service = maybeReadAi(context);
    if (service == null || !service.isSupported) {
      return const SizedBox.shrink();
    }
    if (!replica) {
      // 标题栏的开关收起整张卡片；默认展开，状态由仓库持久化。
      final repo = context.watch<GalleryRepository>();
      if (!repo.aiCardVisible) return const SizedBox.shrink();
      // 服务不可用时整卡隐藏：没有可用的入口就不摆一张空卡
      if (!_aiCardAvailable(service)) return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) => _buildCard(context, service),
    );
  }

  Widget _buildCard(BuildContext context, EmbeddingGemmaService service) {
    if (!_aiCardAvailable(service)) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    final ready = service.isReady;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: GlassSurface(
        radius: 22,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  size: 19,
                  color: scheme.primary,
                ),
                const SizedBox(width: 7),
                // 标题与状态按 2:1 分享剩余宽度：大字号 / 窄屏时两边一起
                // 收缩并省略，而不是让右侧状态文字把整行顶出黄色溢出条。
                // spaceBetween 负责把状态贴右、标题贴左，正常字号下与原来
                // 的「标题占用剩余、状态贴右」观感一致。
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        flex: 2,
                        child: Text(
                          'EmbeddingGemma 2',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _Dot(
                              color: ready ? scheme.primary : scheme.tertiary,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                _statusText(service, s),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: ready
                                      ? scheme.primary
                                      : scheme.tertiary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (service.indexing) ...[
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: service.indexFraction,
                minHeight: 4,
                borderRadius: BorderRadius.circular(3),
              ),
              const SizedBox(height: 6),
              Text(
                s.aiIndexingProgress(
                  service.indexDone,
                  service.indexTotal,
                  service.indexStage,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
              ),
            ] else if (service.status == AiModelStatus.error) ...[
              const SizedBox(height: 8),
              Text(
                service.error ?? s.aiModelError,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.4,
                  color: scheme.error,
                ),
              ),
            ],
            const SizedBox(height: 11),
            Row(
              children: [
                Expanded(
                  child: _AiAction(
                    icon: Icons.search_rounded,
                    label: s.aiSemanticSearch,
                    enabled: ready,
                    onTap: () => _open(context, const AiSearchPage()),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _AiAction(
                    icon: Icons.compare_rounded,
                    label: s.aiFindSimilarTitle,
                    enabled: ready,
                    onTap: () => _open(context, const AiSimilarPage()),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _AiAction(
                    icon: Icons.auto_awesome_rounded,
                    label: s.aiSmartOrganizeTitle,
                    enabled: ready,
                    onTap: () => _open(context, const AiOrganizePage()),
                  ),
                ),
                const SizedBox(width: 8),
                // 相册相似固定列出全部相册，从「未分类 / 全局」里找与所选
                // 相册相似的照片。
                Expanded(
                  child: _AiAction(
                    icon: Icons.photo_album_outlined,
                    label: s.aiAlbumSimilarTitle,
                    enabled: ready,
                    onTap: () => _open(context, const AiAlbumSimilarPage()),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _statusText(EmbeddingGemmaService service, AppStrings s) {
    return switch (service.status) {
      AiModelStatus.initializing => s.aiStatusPreparing,
      AiModelStatus.downloading => s.aiStatusDownloading(
        service.downloadProgress,
      ),
      AiModelStatus.installing => s.aiStatusInstalling,
      AiModelStatus.error => s.aiStatusError,
      AiModelStatus.unsupported => s.aiStatusUnavailable,
      AiModelStatus.notInstalled => s.aiStatusNotDownloaded,
      AiModelStatus.ready =>
        service.indexing
            ? s.aiStatusIndexing
            : s.aiVectorCount(service.indexedRecords),
    };
  }
}

/// 相册页标题栏上的 AI 功能卡开关。
///
/// 只有 AI 服务和功能卡都具备显示条件时才出现（模型未安装 / AI 关闭时
/// 整张卡片本来就不显示，图标也没有意义）。点击写入仓库设置，卡片随之
/// 收起 / 展开；隐藏只影响这张卡，不停用索引，也不影响其它 AI 入口。
class AiFeatureToggle extends StatelessWidget {
  const AiFeatureToggle({super.key, this.onToggle, this.pulse});

  /// 自定义开关动作；null 时直接写仓库（组件被单独使用时的兜底）。
  /// 相册页传入自己的收起 / 展开动画入口。
  final VoidCallback? onToggle;

  /// 图标轻弹 + 微光：0→1→0 播放一次，页面在卡片到达 / 离开图标时触发。
  final Animation<double>? pulse;

  @override
  Widget build(BuildContext context) {
    final service = maybeReadAi(context);
    if (service == null || !service.isSupported) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        if (!_aiCardAvailable(service)) return const SizedBox.shrink();
        final repo = context.watch<GalleryRepository>();
        final visible = repo.aiCardVisible;
        return IconButton(
          icon: _buildIcon(context, visible),
          onPressed: () {
            final toggle = onToggle;
            if (toggle != null) {
              toggle();
            } else {
              repo.setAiCardVisible(!visible);
            }
          },
        );
      },
    );
  }

  /// 图标本体：可选的轻弹 + 主色光晕。
  Widget _buildIcon(BuildContext context, bool visible) {
    final s = AppStrings.of(context);
    final icon = Icon(
      visible ? Icons.auto_awesome_rounded : Icons.auto_awesome_outlined,
      semanticLabel: visible ? s.aiHideAiFeatures : s.aiShowAiFeatures,
    );
    final pulse = this.pulse;
    if (pulse == null) return icon;
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: pulse,
      builder: (context, _) {
        // sin 给出 0 → 1 → 0 的一次回弹：起止都完全复位，不会闪一下残留。
        final bump = math.sin(pulse.value * math.pi);
        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            // 光晕只存在几百毫秒：用扩散的圆形投影画，不额外占布局。
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.45 * bump),
                    blurRadius: 12 * bump,
                    spreadRadius: 2 * bump,
                  ),
                ],
              ),
            ),
            Transform.scale(scale: 1 + 0.18 * bump, child: icon),
          ],
        );
      },
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class _AiAction extends StatelessWidget {
  const _AiAction({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    final color = enabled ? scheme.primary : scheme.onSurfaceVariant;
    return Material(
      color: scheme.primary.withValues(alpha: enabled ? 0.10 : 0.04),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: enabled
            ? onTap
            : () => showGallerySnack(context, s.aiModelNotReady),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: scheme.primary.withValues(alpha: enabled ? 0.24 : 0.10),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // 图标底衬：比按钮底色略深一档，2×2 里每格都有清晰的视觉锚点
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(
                    alpha: enabled ? 0.14 : 0.06,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 16, color: color),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
