// 应用根组件：把「数据层 → 主题 → 页面 → 氛围层」串起来的那一层。
//
// 位置：lib/main.dart 构造好 GalleryRepository 后 runApp(MyApp)，
// 这里往下挂 MaterialApp 与 lib/pages/home_shell.dart。
// 关键取舍：主题只切 ColorScheme、不额外包 Theme，由 MaterialApp 重建
// 主题树，切页不丢 Navigator 状态；氛围层放在 builder 里，全局只有一份
// 动画实例，切页不重启 Ticker；设置值一次性透传，氛围层不自己读 Provider，
// 否则每层都要监听仓库，重绘范围和依赖关系都会变糊。
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'l10n/app_language.dart';
import 'l10n/app_strings.dart';
import 'pages/home_shell.dart';
import 'services/ai/embedding_gemma_service.dart';
import 'services/gallery_repository.dart';
import 'services/native_gallery.dart';
import 'theme/app_theme.dart';
import 'theme/glass/glass_motion.dart';
import 'theme/glass/liquid_backdrop.dart';
import 'theme/no_tooltip_localizations.dart';
import 'utils/app_state.dart';
import 'widgets/theme_atmosphere.dart';

/// MaterialApp 真正依赖的仓库字段快照。
///
/// 用记录类型而不是包一层 Consumer 订阅整份仓库：仓库还会为媒体增删、
/// 收藏、相册整理、AI 索引进度等高频变化发通知，这些都不影响主题。
/// 记录自带逐字段相等判断，Selector 只在下面这些值真的变化时重建。
///
/// [systemLanguageCode] 也放进记录：语言设置为「跟随系统」时，系统语言
/// 变化不会经过仓库通知，靠这个字段在重建时检测到差异并重新解析文案。
typedef _Appearance = ({
  bool glass,
  bool snow,
  bool snow2Palette,
  bool moonlight,
  bool storm,
  ThemeModeSetting themeMode,
  AppLanguage language,
  String systemLanguageCode,
});

/// 应用根组件：主题、雪层、全局状态注入都在这里。
///
/// 除生命周期监听外不保存业务状态：所有数据都在 [GalleryRepository] 里，
/// 这里只做「把仓库的变化翻译成整棵树的重建」。监听生命周期是为了在用户
/// 去系统设置授权 / 撤销「所有文件访问」后回到应用时，自动在公共目录与
/// 内部目录之间切换（见 [GalleryRepository.syncStorageAccess]）。
class MyApp extends StatefulWidget {
  const MyApp({super.key, required this.repository});

  /// 已由 lib/main.dart 构造并完成 load() 的仓库。
  ///
  /// 强调「已 load」：这里不做初始化，因为初始化失败会抛在 build 里，
  /// 那时已经没有降级余地了；加载与兜底逻辑全部留在 main.dart。
  final GalleryRepository repository;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 首帧之后再启动后台预生成：首屏仍按原图按需解码，不会和第一帧抢
    // 原生线程池；预生成完成后，后续滚到的格子直接读 cache/thumbs 里的
    // 小文件。失败只打日志，不影响任何页面。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(widget.repository.prewarmGridThumbnails());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    super.didChangeLocales(locales);
    // 跟随系统时，系统语言变化要立刻反映到界面。这里只触发重建，
    // 是否真的换了语言交给 Selector 里的 systemLanguageCode 判断。
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state != AppLifecycleState.resumed) return;
    // 从系统设置回来：重新探测「所有文件访问」。授权则把内部目录合并到
    // 公共目录，撤销则切回内部目录继续运行；失败只记录，不打断界面。
    widget.repository.syncStorageAccess().catchError((Object error) {
      debugPrint('同步存储权限失败: $error');
    });
  }

  @override
  Widget build(BuildContext context) {
    final repository = widget.repository;
    return MultiProvider(
      providers: [
        // .value 而不是 create：仓库的生命周期归 main.dart，Provider 不负责
        // dispose 它。否则热重载或 Provider 重建时会把仓库连同缓存一起丢掉。
        ChangeNotifierProvider<GalleryRepository>.value(value: repository),
        // 原生相册桥接是无状态服务（只调平台通道），用普通 Provider 即可，
        // 用 ChangeNotifier 反而会让它被误当成可监听对象。
        Provider<NativeGallery>.value(value: const NativeGallery()),
        // AI 服务在后台异步初始化（Android 上恢复模型 / 索引）；非 Android
        // 直接进入 unsupported，不触发任何原生库。
        ChangeNotifierProvider<EmbeddingGemmaService>(
          create: (_) => EmbeddingGemmaService(repository)..initialize(),
          lazy: false,
        ),
      ],
      // 只有「外观相关字段」变化时才重建 MaterialApp；媒体、相册、收藏、
      // AI 进度等通知都走各页面自己的 watch，不再连带重建整棵应用树。
      // MaterialApp 内部的 Navigator 会保留状态，所以切主题、开氛围不会
      // 把人踢回首页。
      child: Selector<GalleryRepository, _Appearance>(
        selector: (_, repo) => (
          glass: repo.glassEnabled,
          snow: repo.snowEnabled,
          snow2Palette: repo.snow2Palette,
          moonlight: repo.moonlightThemeEnabled,
          storm: repo.stormEnabled,
          themeMode: repo.themeModeSetting,
          language: repo.language,
          // 只在「跟随系统」时真正影响结果；显式中/英文时这个字段变化
          // 最多让 Selector 多跑一次 selector，不会重建 MaterialApp。
          systemLanguageCode:
              WidgetsBinding.instance.platformDispatcher.locale.languageCode,
        ),
        builder: (context, appearance, _) {
          // 基础模式（跟随系统 / 浅色 / 深色）三选一，互斥；
          // 雪 / 雷雨是「氛围效果」，月光主题是带独立夜景层的外观开关，
          // 三者都能同时开启。开雪时换成冰雪色板，于是「浅色 + 雪」是
          // 白天暴雪，「深色 + 雪」是夜晚暴雪；雪还可以单独切到雪 2.0
          // 的冰川青色板。液体玻璃是「材质」，优先级高于所有色板。
          // 色板优先级（高到低）：液体玻璃 > 雪（雪 2.0 配色）>
          // 月光主题 > 雪（原冰蓝配色）> 基础。
          // 优先级收在 AppTheme.resolve，这里只负责把开关递进去，
          // 避免歧义写法在明暗两处各维护一遍。
          final themes = AppTheme.resolve(
            glass: appearance.glass,
            snow: appearance.snow,
            snow2Palette: appearance.snow2Palette,
            moonlight: appearance.moonlight,
          );
          // 文案与 Material 的 locale 用同一份解析结果：显式选中文/英文时
          // 强制该语言；跟随系统时只区分英文/其他（与 AppStrings.resolve
          // 的约定一致）。supportedLocales 把中文放第一，未知系统语言按
          // 默认解析规则也回落到中文。
          final strings = AppStrings.resolve(
            appearance.language,
            WidgetsBinding.instance.platformDispatcher.locale,
          );
          // 拿不到 BuildContext 的地方（数据层错误、模型默认名、错误兜底页）
          // 通过 AppStrings.current 取当前语言；页面仍然走 of(context)。
          AppStrings.install(strings);
          final locale = switch (appearance.language) {
            AppLanguage.system => null,
            AppLanguage.zh => const Locale('zh'),
            AppLanguage.en => const Locale('en'),
          };
          // 作用域放在 MaterialApp 之上：Navigator 里的页面、对话框、
          // 底部弹层都能拿到；语言切换时整棵树依赖 AppStrings 的页面
          // 一起重建，不需要重启应用。
          return AppStringsScope(
            strings: strings,
            child: MaterialApp(
              title: 'PrivatePhotos',
              locale: locale,
              supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
              // 关掉右上角 DEBUG 角标：氛围层是满屏渐变，角标压在上面很扎眼。
              debugShowCheckedModeBanner: false,
              // 主题在 MaterialApp 上切换（而不是外面再包一层 Theme）：
              // MaterialApp 会自己重建主题相关的 InheritedWidget，页面状态不丢。
              // 月光 / 雷雨只叠加动画，不改配色。
              theme: themes.light.copyWith(
                actionIconTheme: noTooltipActionIcons,
              ),
              darkTheme: themes.dark.copyWith(
                actionIconTheme: noTooltipActionIcons,
              ),
              // 内置组件（返回键 / ⋮ 菜单等）的 tooltip 文案置空；
              // 项目自己挂的 tooltip 已在各页面删除。委托支持任意 locale，
              // 否则显式中文 locale 下 MaterialLocalizations 会解析失败。
              localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                NoTooltipMaterialLocalizationsDelegate(),
                AnyLocaleCupertinoLocalizationsDelegate(),
                DefaultWidgetsLocalizations.delegate,
              ],
              themeMode: switch (appearance.themeMode) {
                ThemeModeSetting.system => ThemeMode.system,
                ThemeModeSetting.light => ThemeMode.light,
                ThemeModeSetting.dark => ThemeMode.dark,
              },
              home: const HomeShell(),
              builder: (context, child) {
                // 放在 builder 里是因为这里能同时拿到 Theme（当前明暗）和
                // MediaQuery（系统设置），而且它包住 Navigator——氛围层才能
                // 盖住所有页面，包括路由切换动画中途。
                final isDark = Theme.of(context).brightness == Brightness.dark;
                // Navigator 本身；builder 理论上会给 null，兜一个空盒子，
                // 免得 Stack 里出现空位。
                Widget navigator = child ?? const SizedBox.shrink();
                // 玻璃主题：极光垫在 Navigator 下面（透明 Scaffold 才能透出来），
                // 氛围层仍然压在 Navigator 之上，雪花和雨丝不会落到页面背后。
                if (appearance.glass) {
                  navigator = Stack(
                    fit: StackFit.expand,
                    children: [
                      // 极光是纯静态构图：一层固定光晕，不随时间变化。
                      const LiquidBackdrop(),
                      Positioned.fill(child: navigator),
                    ],
                  );
                }
                // 氛围层作为 Navigator 的同级覆盖层叠在最上面。
                // 看图页打开时（kViewerAtmosphereSuppressed）隐藏全局这一份，
                // 由看图页把同一套效果画在照片 / 视频之下：粒子仍能在空白
                // 背景与半透明详情栏后看到，但不会盖住画面内容。
                // 参数统一从仓库读取，所以这里单独包一层 ListenableBuilder：
                // 拖氛围滑杆时只重建这层配置，MaterialApp 与页面不跟着重建。
                final anyAtmosphere =
                    appearance.snow || appearance.moonlight || appearance.storm;
                Widget overlay = ValueListenableBuilder<bool>(
                  valueListenable: kViewerAtmosphereSuppressed,
                  builder: (context, suppressed, _) => Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned.fill(child: navigator),
                      if (anyAtmosphere)
                        // Offstage 而不是直接移除：雪 / 月光 / 雷雨的相位
                        // 状态保留，退出看图页后不会从第一帧重新开始。
                        // 隐藏期间动画照常推进但不绘制，回到主页时相位连续。
                        Offstage(
                          offstage: suppressed,
                          child: ListenableBuilder(
                            listenable: repository,
                            builder: (context, _) => ThemeAtmosphere(
                              repository: repository,
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
                // 玻璃高光共享一条时间轴：放在最外层，所有页面与弹层里的
                // GlassSurface 都能拿到同一个相位。非玻璃主题不建 Ticker；
                // 系统开启「移除动画」时也不建，流光停在静态高光。
                if (appearance.glass) {
                  // 系统「移除动画」直接不建控制器；开发者暂停只是停住控制器，
                  // 恢复时玻璃流光从当前相位继续。
                  final motionEnabled = !MediaQuery.disableAnimationsOf(
                    context,
                  );
                  overlay = ValueListenableBuilder<bool>(
                    valueListenable: kAtmospherePaused,
                    builder: (context, paused, child) => GlassMotionScope(
                      enabled: motionEnabled,
                      paused: paused,
                      child: child!,
                    ),
                    child: overlay,
                  );
                }
                // 系统栏样式在这里兜底一次：每个页面都会经过 builder，
                // 没有 AppBar 的页面（如全屏看图）也不会出现图标看不清。
                return AnnotatedRegion<SystemUiOverlayStyle>(
                  value:
                      (isDark
                              ? SystemUiOverlayStyle.light
                              : SystemUiOverlayStyle.dark)
                          .copyWith(
                            statusBarColor: Colors.transparent,
                            systemNavigationBarColor: Colors.transparent,
                            systemNavigationBarIconBrightness: isDark
                                ? Brightness.light
                                : Brightness.dark,
                          ),
                  child: overlay,
                );
              },
            ),
          );
        },
      ),
    );
  }
}
