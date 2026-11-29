// 外部链接的统一打开方式：交给系统浏览器，不在应用内嵌 WebView。
//
// 关于页的 GitHub 入口与鸣谢页的来源链接共用这一份；测试通过
// 页面参数注入假实现，避免依赖平台通道。
import 'package:url_launcher/url_launcher.dart';

/// 打开外部链接的实现。
typedef LinkOpener = Future<bool> Function(Uri uri);

/// 默认的链接打开方式：外部浏览器（或系统里注册的默认处理程序）。
Future<bool> openInExternalBrowser(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);
