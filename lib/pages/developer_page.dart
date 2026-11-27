// 开发者测试页：异常日志入口、动画暂停、崩溃演练与演示数据。
//
// 入口在设置页「关于」分组里，直接点击「开发者测试」即可进入，不再隐藏。
// 页面只做「读诊断信息 / 改会话级开关 / 调仓库的演示数据接口」，不直接
// 碰文件系统与索引内部字段。
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_common.dart';
import '../l10n/strings_secondary.dart';
import '../services/gallery_repository.dart';
import '../utils/app_state.dart';
import '../utils/formatters.dart';
import '../utils/ui_error_log.dart';
import '../widgets/snack.dart';
import 'log_viewer_page.dart';

/// 开发者测试页。
class DeveloperPage extends StatefulWidget {
  const DeveloperPage({super.key});

  @override
  State<DeveloperPage> createState() => _DeveloperPageState();
}

class _DeveloperPageState extends State<DeveloperPage> {
  /// 日志读取状态：加载中 / 存在 / 字节数 / 最后更新时间。
  bool _logLoading = true;
  bool _logExists = false;
  int _logBytes = 0;
  DateTime? _logModified;

  /// 读取日志元信息失败时的异常；完整内容交给 [LogViewerPage]。
  ///
  /// 只存异常对象而不是拼好的文案：文案在 build 里按当前语言生成，
  /// initState 触发的读取也能在语言切换后跟着更新。
  Object? _logError;

  /// 日志路径尚未初始化（main.dart 还没设置 [uiErrorLogFile]）。
  bool _logNotInitialized = false;

  /// 生成 / 清除种子数据时上锁，避免连点造成并发写盘。
  bool _busy = false;

  /// 是否让崩溃演练区域抛出异常；置 true 后该区域会被 ErrorWidget 替换。
  bool _crashProbe = false;

  @override
  void initState() {
    super.initState();
    _loadLog();
  }

  /// 重新读取 ui-error.log 的元信息；路径由 main.dart 初始化后放在全局变量里。
  ///
  /// 这里只取大小与更新时间，不读正文：日志可能很大，完整内容由
  /// [LogViewerPage] 按需载入。
  Future<void> _loadLog() async {
    final file = uiErrorLogFile;
    if (file == null) {
      if (!mounted) return;
      setState(() {
        _logLoading = false;
        _logExists = false;
        _logBytes = 0;
        _logModified = null;
        _logNotInitialized = true;
        _logError = null;
      });
      return;
    }
    setState(() => _logLoading = true);
    try {
      final exists = await file.exists();
      var bytes = 0;
      DateTime? modified;
      if (exists) {
        bytes = await file.length();
        modified = await file.lastModified();
      }
      if (!mounted) return;
      setState(() {
        _logLoading = false;
        _logExists = exists;
        _logBytes = bytes;
        _logModified = modified;
        _logNotInitialized = false;
        _logError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _logLoading = false;
        _logNotInitialized = false;
        _logError = error;
      });
    }
  }

  /// 打开完整日志查看器；返回时刷新元信息（用户可能在查看器里清空了日志）。
  Future<void> _openLogViewer() async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const LogViewerPage()));
    if (!mounted) return;
    await _loadLog();
  }

  /// 统一执行耗时操作：上锁 → 跑任务 → 弹出结果 → 解锁。
  ///
  /// 文案在第一个 await 前取好，任务返回前即使页面被弹出也能继续用。
  Future<void> _runBusy(Future<String> Function(AppStrings s) task) async {
    final s = AppStrings.of(context);
    if (_busy) return;
    setState(() => _busy = true);
    var message = s.secondaryDeveloperOperationIncomplete;
    try {
      message = await task(s);
    } catch (error) {
      message = s.operationFailed(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    showGallerySnack(context, message);
  }

  /// 生成演示内容：仓库会先清理旧种子，再写 24 张图
  Future<void> _seedDemoContent() {
    final repo = context.read<GalleryRepository>();
    return _runBusy((s) async {
      final outcome = await repo.seedDemoContent();
      if (!outcome.ok) return s.secondaryDeveloperSeedFailed(outcome.error!);
      return s.secondaryDeveloperSeedDone(outcome.items);
    });
  }

  /// 清除演示内容；只删 devseed_ 前缀的条目
  Future<void> _clearDemoContent() {
    final repo = context.read<GalleryRepository>();
    return _runBusy((s) async {
      final removed = await repo.removeDemoContent();
      return removed == 0
          ? s.secondaryDeveloperDemoNothingToClear
          : s.secondaryDeveloperDemoCleared(removed);
    });
  }

  /// 让 [_CrashProbe] 在下一帧抛出构建异常，并自动刷新一次日志。
  void _triggerCrash() {
    setState(() => _crashProbe = true);
    // 异常发生在这一帧的 build 阶段；等本帧结束再读日志，
    // 否则可能读到写入前的旧内容。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadLog();
    });
  }

  /// 复制一段文本；空内容不覆盖剪贴板，只提示。
  Future<void> _copy(String? text, String doneText) async {
    final s = AppStrings.of(context);
    if (text == null || text.isEmpty) {
      showGallerySnack(context, s.secondaryNoCopyContent);
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showGallerySnack(context, doneText);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final scheme = Theme.of(context).colorScheme;
    final repo = context.watch<GalleryRepository>();
    final logPath = uiErrorLogFile?.path ?? s.secondaryLogNotInitialized;
    final lastError = lastUiErrorText;

    return Scaffold(
      appBar: AppBar(title: Text(s.developerTools)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
        children: [
          _Notice(text: s.secondaryDeveloperNotice),
          const SizedBox(height: 16),
          _SectionTitle(s.secondaryDeveloperSectionDiagnostics),
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.secondaryDeveloperLogTitle,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        logPath,
                        maxLines: 2,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.5,
                          fontFamily: 'monospace',
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,

                      icon: const Icon(Icons.copy_rounded, size: 17),
                      onPressed: () => _copy(logPath, s.secondaryLogPathCopied),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  _logStatus(s),
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (_logError != null || _logNotInitialized) ...[
                  const SizedBox(height: 8),
                  Text(
                    _logError != null
                        ? s.secondaryLogReadFailed(_logError!)
                        : s.secondaryLogFileNotInitialized,
                    style: TextStyle(fontSize: 11.5, color: scheme.error),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: _openLogViewer,
                      icon: const Icon(Icons.receipt_long_rounded, size: 17),
                      label: Text(s.secondaryDeveloperOpenLogViewer),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          _copy(lastError, s.secondaryDeveloperLastErrorCopied),
                      icon: const Icon(Icons.bug_report_outlined, size: 17),
                      label: Text(s.secondaryDeveloperCopyLastError),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: _loadLog,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                    ),
                  ],
                ),
                const Divider(height: 22),
                Text(
                  s.secondaryDeveloperLastErrorTitle,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                if (lastError == null)
                  Text(
                    s.secondaryDeveloperNoLastError,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                else
                  SelectableText(
                    _errorPreview(lastError, s),
                    maxLines: 10,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.5,
                      fontFamily: 'monospace',
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          _SectionTitle(s.secondaryDeveloperSectionAnimation),
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: kAtmospherePaused,
                  builder: (context, paused, _) => SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    secondary: Icon(
                      paused
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_outline_rounded,
                      color: scheme.primary,
                    ),
                    title: Text(
                      s.secondaryDeveloperPauseAnimations,
                      style: const TextStyle(fontSize: 13.5),
                    ),
                    subtitle: Text(
                      paused
                          ? s.secondaryDeveloperPausedSubtitle
                          : s.secondaryDeveloperUnpausedSubtitle,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    value: paused,
                    onChanged: (value) => kAtmospherePaused.value = value,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  s.secondaryDeveloperPauseNote,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          _SectionTitle(s.secondaryDeveloperSectionCrash),
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.secondaryDeveloperCrashIntro,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(minHeight: 96),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: 0.7),
                    ),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: _CrashProbe(crash: _crashProbe),
                ),
                const SizedBox(height: 8),
                // Wrap 而不是 Row：英文按钮文案更长，窄屏上换成两行而不是溢出。
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _crashProbe ? null : _triggerCrash,
                      icon: const Icon(Icons.warning_amber_rounded, size: 18),
                      label: Text(s.secondaryDeveloperTriggerCrash),
                    ),
                    OutlinedButton.icon(
                      onPressed: _crashProbe
                          ? () => setState(() => _crashProbe = false)
                          : null,
                      icon: const Icon(Icons.restart_alt_rounded, size: 18),
                      label: Text(s.secondaryDeveloperRecover),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  s.secondaryDeveloperCrashHint,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          _SectionTitle(s.secondaryDeveloperSectionDemo),
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  // 旧版本的种子会建相册；还剩着的话也一并显示出来。
                  repo.demoAlbumCount > 0
                      ? s.secondaryDeveloperDemoCurrentWithAlbums(
                          repo.demoItemCount,
                          repo.demoAlbumCount,
                        )
                      : s.secondaryDeveloperDemoCurrent(repo.demoItemCount),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  s.secondaryDeveloperDemoIntro,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                // Wrap 而不是 Row：英文按钮文案更长，窄屏上换成两行而不是溢出。
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : _seedDemoContent,
                      icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                      label: Text(s.secondaryDeveloperSeedDemo),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          _busy ||
                              (repo.demoItemCount == 0 &&
                                  repo.demoAlbumCount == 0)
                          ? null
                          : _clearDemoContent,
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: Text(s.secondaryDeveloperClearDemo),
                    ),
                  ],
                ),
                if (_busy) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(minHeight: 2),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 文件状态摘要；完整内容交给日志查看器。
  String _logStatus(AppStrings s) {
    if (_logLoading) return s.loading;
    if (!_logExists) return s.secondaryDeveloperLogStatusEmpty;
    final modified = _logModified == null
        ? ''
        : s.secondaryDeveloperLogUpdated(formatLogTimestamp(_logModified!));
    return s.secondaryDeveloperLogStatus(formatBytes(_logBytes), modified);
  }
}

/// 崩溃演练区域：开关为 true 时在 build 里抛异常。
///
/// 只让它自己抛，父级 Scaffold 仍保留；ErrorWidget 会替换这一小块，
/// 点上方「恢复」后 setState 重建回正常内容。
class _CrashProbe extends StatelessWidget {
  const _CrashProbe({required this.crash});

  final bool crash;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    if (crash) {
      throw StateError(s.secondaryDeveloperCrashProbeError);
    }
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(Icons.health_and_safety_outlined, color: scheme.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            s.secondaryDeveloperCrashProbeOk,
            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// 顶部提示条。
class _Notice extends StatelessWidget {
  const _Notice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.construction_rounded,
            size: 18,
            color: scheme.onErrorContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: scheme.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 分组标题，与设置页保持同一套视觉语言。
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 圆角底卡。
class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest
            .withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

/// 异常预览：保留开头的异常摘要，再附上堆栈末尾。
///
/// 只截末尾会把最关键的异常名与 message 截掉（堆栈通常比 message 长
/// 得多），排查时第一眼反而看不到原因。
String _errorPreview(String text, AppStrings s) {
  const maxChars = 1600;
  if (text.length <= maxChars) return text;
  final split = text.indexOf('\n\n');
  final head = split > 0 ? text.substring(0, split) : text.substring(0, 300);
  final tail = text.substring(text.length - 1000);
  return '$head\n\n${s.secondaryDeveloperErrorPreviewOmitted}\n\n$tail';
}
