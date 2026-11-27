// 设置页里的 EmbeddingGemma 卡片：下载 / 使用 / 本地导入 / 删除与索引进度。
//
// 只提供一个官方模型（740M），下载与导入都在本卡片内完成，不再跳转
// 独立的模型管理页。
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../../l10n/strings_ai.dart';
import '../../l10n/strings_common.dart';
import '../../services/ai/embedding_gemma_service.dart';
import '../../utils/formatters.dart';
import '../dialogs.dart';

/// 设置页 AI 分组的内容卡片。
class AiSettingsPanel extends StatelessWidget {
  const AiSettingsPanel({super.key, required this.service});

  final EmbeddingGemmaService service;

  /// 官方目录里唯一的 740M 条目；目录为空时返回 null。
  AiModelEntry? get _catalogEntry {
    final entries = service.catalogEntries;
    return entries.isEmpty ? null : entries.first;
  }

  Future<void> _confirmRebuild(BuildContext context) async {
    final s = AppStrings.of(context);
    final ok = await showConfirmDialog(
      context,
      title: s.aiRebuildIndexTitle,
      message: s.aiRebuildIndexMessage,
      confirmText: s.aiRebuild,
      destructive: true,
    );
    if (ok) await service.startIndexing(rebuild: true);
  }

  /// 下载官方 740M 前确认：体积不小，且会自动切换当前模型。
  Future<void> _confirmDownload(
    BuildContext context,
    AiModelEntry entry,
  ) async {
    final s = AppStrings.of(context);
    final ok = await showConfirmDialog(
      context,
      title: s.aiDownloadModelTitle,
      message: s.aiDownloadModelMessage(
        entry.displayName,
        formatBytes(entry.sizeBytes),
        entry.capabilityLabel,
      ),
      confirmText: s.aiDownload,
    );
    if (ok) await service.useModel(entry);
  }

  Future<void> _confirmDelete(BuildContext context, AiModelEntry entry) async {
    final active = service.activeModel?.filename == entry.filename;
    final s = AppStrings.of(context);
    final ok = await showConfirmDialog(
      context,
      title: active ? s.aiDeleteActiveModelTitle : s.aiDeleteModelTitle,
      message: active
          ? s.aiDeleteActiveModelMessage(
              entry.displayName,
              formatBytes(entry.sizeBytes),
            )
          : s.aiDeleteModelMessage(entry.displayName),
      confirmText: s.delete,
      destructive: true,
    );
    if (ok) await service.deleteModelEntry(entry);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final s = AppStrings.of(context);
        final active = service.activeModel;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.auto_awesome_rounded,
                    size: 20,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'EmbeddingGemma 2',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        active == null
                            ? s.aiModelCatalogSubtitle
                            : '${active.familyLabel} · '
                                  '${active.capabilityLabel} · '
                                  '${formatBytes(active.sizeBytes)}',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.35,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _StatusBadge(service: service),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              s.aiLocalProcessingDescription,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            _buildBody(context),
          ],
        );
      },
    );
  }

  Widget _buildBody(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    switch (service.status) {
      case AiModelStatus.unsupported:
        return Text(
          s.aiPlatformUnsupported,
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        );
      case AiModelStatus.initializing:
        return _IndeterminateProgress(label: s.aiRestoringModel);
      case AiModelStatus.downloading:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinearProgressIndicator(
              value: service.downloadProgress / 100,
              minHeight: 5,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    s.aiDownloadingPercent(service.downloadProgress),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: service.cancelDownload,
                  child: Text(s.cancel, style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ],
        );
      case AiModelStatus.installing:
        return _IndeterminateProgress(label: s.aiInstallingSwitching);
      case AiModelStatus.notInstalled:
      case AiModelStatus.error:
      case AiModelStatus.ready:
        return _buildModelState(context);
    }
  }

  /// 官方 740M 与当前模型之外、仍可切换或删除的本地模型。
  ///
  /// 官方目录条目由上面的「下载 / 使用」按钮负责；这里只保留「从文件导入」
  /// 留下的条目（含已安装与只剩应用内副本的），删掉管理页后它们依然有
  /// 使用与删除的入口。
  List<AiModelEntry> _otherEntries(AiModelEntry? active) {
    final byFilename = <String, AiModelEntry>{};
    for (final entry in service.installedEntries) {
      byFilename[entry.filename] = entry;
    }
    for (final entry in service.customEntries) {
      byFilename[entry.filename] = entry;
    }
    byFilename.remove(active?.filename);
    byFilename.remove(_catalogEntry?.filename);
    final list = byFilename.values.toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    return list;
  }

  Widget _buildModelState(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    final active = service.activeModel;
    final catalog = _catalogEntry;
    final ready = service.status == AiModelStatus.ready && active != null;
    final locked = service.isBusy || service.indexing;
    final others = _otherEntries(active);
    final hasInstalledModel = service.installedEntries.isNotEmpty;
    final hasCustomCopy = service.customEntries.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (service.error != null) ...[
          Text(
            service.error!,
            style: TextStyle(fontSize: 11.5, height: 1.4, color: scheme.error),
          ),
          const SizedBox(height: 8),
        ],
        _ActiveModelSummary(service: service),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            // 当前模型就是 740M 时不再重复显示入口；其它情况下直接在这里
            // 下载或启用，不再跳转独立的管理页。
            if (catalog != null && active?.filename != catalog.filename)
              FilledButton.tonalIcon(
                onPressed: locked
                    ? null
                    : () => catalog.installed
                          ? service.useModel(catalog)
                          : _confirmDownload(context, catalog),
                icon: Icon(
                  catalog.installed
                      ? Icons.play_arrow_rounded
                      : Icons.download_rounded,
                  size: 17,
                ),
                label: Text(
                  catalog.installed ? s.aiUse740Model : s.aiDownload740Model,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            OutlinedButton.icon(
              onPressed: locked ? null : service.importModelFile,
              icon: const Icon(Icons.folder_open_rounded, size: 17),
              label: Text(
                s.aiImportFromFile,
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
        if (active == null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              hasInstalledModel
                  ? s.aiInstalledNeedUseHint
                  : hasCustomCopy
                  ? s.aiCustomCopyHint
                  : s.aiNoModelAvailableHint,
              style: TextStyle(
                fontSize: 11,
                height: 1.45,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        if (others.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            s.aiOtherInstalledModels,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: scheme.onSurface,
            ),
          ),
          for (final entry in others)
            _OtherModelRow(
              entry: entry,
              enabled: !locked,
              onUse: () => service.useModel(entry),
              onDelete: () => _confirmDelete(context, entry),
            ),
        ],
        if (ready) ...[const SizedBox(height: 4), _buildReady(context, active)],
      ],
    );
  }

  Widget _buildReady(BuildContext context, AiModelEntry active) {
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text(
                s.aiEnableAi,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Switch.adaptive(
              value: service.enabled,
              onChanged: service.setEnabled,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (service.indexing) ...[
          LinearProgressIndicator(
            value: service.indexFraction,
            minHeight: 5,
            borderRadius: BorderRadius.circular(4),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  s.aiIndexingProgress(
                    service.indexDone,
                    service.indexTotal,
                    service.indexStage,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              TextButton(
                onPressed: service.pauseIndexing,
                child: Text(s.aiPause, style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ] else ...[
          Text(
            service.indexedRecords == 0
                ? s.aiIndexEmptyHint
                : s.aiIndexedVectors(service.indexedRecords),
            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: service.startIndexing,
                icon: const Icon(Icons.bolt_rounded, size: 17),
                label: Text(
                  service.indexPaused
                      ? s.aiResumeIndexing
                      : s.aiStartIndexingNow,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              TextButton(
                onPressed: () => _confirmRebuild(context),
                child: Text(
                  s.aiRebuildIndex,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ],
        const Divider(height: 24),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            // 索引中不允许删除：后台循环还在写索引，删除会与写盘交叉。
            onPressed: service.indexing
                ? null
                : () => _confirmDelete(context, active),
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 17,
              color: scheme.error,
            ),
            label: Text(
              s.aiDeleteActiveModel,
              style: TextStyle(fontSize: 12, color: scheme.error),
            ),
          ),
        ),
      ],
    );
  }
}

/// 「其它已安装的本地模型」一行：名称、能力 / 体积、使用与删除。
class _OtherModelRow extends StatelessWidget {
  const _OtherModelRow({
    required this.entry,
    required this.enabled,
    required this.onUse,
    required this.onDelete,
  });

  final AiModelEntry entry;
  final bool enabled;
  final VoidCallback onUse;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Icon(
            Icons.folder_copy_outlined,
            size: 16,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  '${entry.capabilityLabel} · ${formatBytes(entry.sizeBytes)}'
                  '${entry.installed ? '' : ' · ${s.aiPendingInstall}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          TextButton(
            onPressed: enabled ? onUse : null,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              entry.installed ? s.aiUse : s.aiInstall,
              style: const TextStyle(fontSize: 11.5),
            ),
          ),
          IconButton(
            onPressed: enabled ? onDelete : null,
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 17,
              color: scheme.error,
            ),
          ),
        ],
      ),
    );
  }
}

/// 当前模型摘要：没有模型时给一句引导，不占太多高度。
class _ActiveModelSummary extends StatelessWidget {
  const _ActiveModelSummary({required this.service});

  final EmbeddingGemmaService service;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    final entry = service.activeModel;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.computer_rounded,
            size: 18,
            color: entry == null ? scheme.onSurfaceVariant : scheme.primary,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry?.displayName ?? s.aiNoModelSelected,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  entry == null
                      ? s.aiNoModelSelectedHint
                      : '${entry.capabilityLabel} · '
                            '${formatBytes(entry.sizeBytes)}'
                            '${entry.isCustom ? ' · ${s.aiLocalImport}' : ''}',
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.4,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _IndeterminateProgress extends StatelessWidget {
  const _IndeterminateProgress({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(
          minHeight: 5,
          borderRadius: BorderRadius.circular(4),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.service});

  final EmbeddingGemmaService service;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context);
    final (color, text) = switch (service.status) {
      AiModelStatus.unsupported => (
        scheme.onSurfaceVariant,
        s.aiStatusUnavailable,
      ),
      AiModelStatus.initializing => (scheme.tertiary, s.aiStatusInitializing),
      AiModelStatus.notInstalled =>
        service.installedEntries.isNotEmpty && service.activeModel == null
            ? (scheme.onSurfaceVariant, s.aiStatusNotSelected)
            : (scheme.onSurfaceVariant, s.aiStatusNotDownloaded),
      AiModelStatus.downloading => (
        scheme.tertiary,
        s.aiStatusDownloadingShort,
      ),
      AiModelStatus.installing => (scheme.tertiary, s.aiStatusInstalling),
      AiModelStatus.ready =>
        service.indexing
            ? (scheme.primary, s.aiStatusIndexing)
            : (scheme.primary, s.aiStatusReady),
      AiModelStatus.error => (scheme.error, s.aiStatusError),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          text,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}
