// 进程入口：初始化存储、装好错误兜底，然后把 MyApp 交给 Flutter 跑起来。
//
// 位置：最外层，先于 lib/app.dart 的 MyApp 和 Provider 树。
// 关键取舍：仓储初始化放在 runApp 之前并包 try/catch，失败要能降级进
// 主界面，否则异常冒到 Zone 外、runApp 不执行，用户会一直卡在启动图；
// 错误日志同步写盘（writeAsStringSync），异常之后进程可能立刻被杀，异步
// 写有丢日志的风险；兜底用 ErrorWidget.builder，它只替换出错的那个部件，
// 页面其余部分照常可用，不会把整个应用拦成白屏。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'l10n/app_strings.dart';
import 'l10n/strings_secondary.dart';
import 'services/gallery_repository.dart';
import 'utils/ui_error_log.dart';

/// 启动流程：装错误兜底 → 建仓库并加载（失败降级）→ runApp。
///
/// 是 `async` 因为要 `await repository.load()`。注意
/// WidgetsFlutterBinding.ensureInitialized() 必须在这一步之前调用，
/// 否则后面任何插件 / 平台通道都用不了。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 某个部件构建失败时，默认会画一块纯色（release 下就是一块灰），用户既看不到原因也点不动。
  // 换成可读的兜底页：直接把异常摘要显示出来，能截图/复制给开发者，并且只占它自己的位置。
  ErrorWidget.builder = (details) {
    // 异常摘要 + 堆栈拼成一段：设置页可以直接整段复制给开发者。
    final text = '${details.exceptionAsString()}\n\n${details.stack ?? ''}';
    lastUiErrorText = text;
    debugPrint('界面构建失败: ${details.exception}');
    // 同步落盘：即使紧接着进程被杀，这条记录也已经写到文件里。
    appendUiErrorLog(text);
    // 只显示 exceptionAsString（不带堆栈）：占位页空间小，堆栈留给日志。
    return _BrokenPlaceholder(errorText: details.exceptionAsString());
  };

  // 首次安装、或者用户拒绝了「所有文件访问」时，公共目录可能完全不可写：
  // 之前这里直接 await 会让异常冒到 Zone 外，runApp 永远不执行 → 卡在启动图。
  GalleryRepository repository;
  try {
    repository = GalleryRepository();
    await repository.load();
  } catch (error, stack) {
    debugPrint('启动加载失败，改用应用私有临时目录：$error\n$stack');
    // 系统临时目录几乎总可写；缺点是可能被系统清理，但至少能先进主界面。
    final fallback = await Directory.systemTemp.createTemp('album_fallback_');
    repository = GalleryRepository(baseDirectory: fallback);
    // 这一句没有再兜：连临时目录都失败说明确实没有可用存储，此时
    // 让它抛出去比显示一个功能全坏的界面更诚实。
    await repository.load();
  }
  // 日志跟着仓库根目录走：和照片缓存同一处，用户导出诊断信息时好找。
  uiErrorLogFile = File('${repository.rootPath}/ui-error.log');
  // 每次启动写一条分隔线，方便在日志里把不同会话切开。
  appendUiErrorLog('--- 应用启动 ${DateTime.now()} ---');
  // 到这里仓库一定可用且已加载，MyApp 里不再做任何初始化。
  runApp(MyApp(repository: repository));
}

/// 部件构建失败时的兜底占位页。
///
/// 替换 Flutter 默认的纯色块（release 下是一整块灰）：至少告诉用户
/// 「这一页坏了」，并给出可复制的错误摘要。
///
/// 刻意不依赖 [Theme] / [MediaQuery]：出错时主题树本身可能就是坏的，
/// 所以颜色、字号全部写死，只用最基础的 Container + Column。
class _BrokenPlaceholder extends StatelessWidget {
  const _BrokenPlaceholder({this.errorText});

  /// 异常摘要，可能为 null（异常没有 message 时），UI 里据此决定是否
  /// 显示「复制错误信息」按钮。
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    // 兜底页不能依赖 AppStringsScope（出错时祖先树本身可能已经不可用），
    // 用 MyApp 安装的当前语言实例。
    final s = AppStrings.current;
    return Container(
      // 写死的浅灰底：不依赖主题色，深色模式下也能读（宁可突兀也别看不见）。
      color: const Color(0xFFF3F4F7),
      alignment: Alignment.center,
      // 24 的内边距：窄屏上异常文本也能离边远一点，方便长按/截图。
      padding: const EdgeInsets.all(24),
      // min：只占出错部件的位置，不要把整页撑开。
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.broken_image_outlined,
            size: 40,
            color: Color(0xFF6B7280),
          ),
          // 12 / 8 / 6 三段间距：图标 → 标题 → 详情 → 提示，逐级收紧。
          const SizedBox(height: 12),
          Text(
            s.secondaryBrokenTitle,
            // 15 + w700：比正文略重，一眼能看出这是错误提示。
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Color(0xFF111827),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            errorText ?? s.secondaryBrokenUnknownError,
            textAlign: TextAlign.center,
            // 只留 4 行 + 省略号：再长会把占位页撑出屏幕。
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            // 等宽 + 11.5 号：异常名、路径、行号更容易对齐着读。
            style: const TextStyle(
              fontSize: 11.5,
              height: 1.5,
              color: Color(0xFF9CA3AF),
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: 6),
          Text(
            s.secondaryBrokenHint,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11.5,
              height: 1.5,
              color: Color(0xFF6B7280),
            ),
          ),
          // 没有异常文本时不显示复制按钮：否则点了只是复制一个空串。
          if (errorText != null) ...[
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: errorText!));
              },
              // 15 号图标 + 12 号字：按钮比正文还轻，不抢错误信息本身。
              icon: const Icon(Icons.copy_rounded, size: 15),
              label: Text(
                s.secondaryBrokenCopy,
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
