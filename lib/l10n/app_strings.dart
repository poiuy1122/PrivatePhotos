// 界面文案的唯一入口：AppStrings.of(context) 取当前语言下的文案。
//
// 位置：lib/app.dart 在 MaterialApp 之上包一层 [AppStringsScope]，语言变化时
// 重建作用域，所有通过 of(context) 取文案的页面跟着重建。
//
// 关键取舍：
// 1. 不用 flutter_localizations / gen-l10n：只有中英两种语言，自建一个
//    `isZh` 开关 + 扩展方法就够用；文案按页面拆在 strings_*.dart 里，
//    不引入代码生成，也不改构建配置。
// 2. 取不到作用域时回退中文：既有 50 个测试文件都直接 pump 页面并断言
//    中文文案，没有 AppStringsScope；回退中文让它们继续有效，不需要给
//    每个测试补包装。线上所有页面都在 MyApp 之下，不会走到回退分支。
import 'package:flutter/widgets.dart';

import 'app_language.dart';

/// 当前语言下的全部界面文案。
///
/// 两种语言各一个常量实例；具体文案由各个 `strings_*.dart` 里的扩展提供，
/// 扩展统一用 [isZh] 在中文/英文之间选择。新增语言时只需增加一个实例
/// 并在 [resolve] 里分支，不需要动页面的取用方式。
class AppStrings {
  const AppStrings.zh() : isZh = true;

  const AppStrings.en() : isZh = false;

  /// true 表示简体中文，false 表示英语。
  ///
  /// 公开给同库的扩展使用；页面不应直接读它，避免把语言判断散回页面。
  final bool isZh;

  /// 当前生效的文案实例。
  ///
  /// 只给拿不到 BuildContext 的地方用：数据层抛出的用户可见错误、模型里的
  /// 默认名称、ErrorWidget 兜底页等。默认中文，保证未启动 MyApp 的测试与
  /// 工具脚本行为不变；MyApp 每次重建时用 [install] 同步。
  static AppStrings _current = const AppStrings.zh();

  static AppStrings get current => _current;

  /// 由 lib/app.dart 在解析出实际语言后调用；页面不要调用。
  static void install(AppStrings strings) {
    _current = strings;
  }

  /// 取当前上下文的文案；没有 [AppStringsScope] 时回退中文。
  ///
  /// 只应在 build / didChangeDependencies 和用户回调里调用；initState 里
  /// 还没有可依赖的祖先，交给 build 取即可。
  static AppStrings of(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<AppStringsScope>()
            ?.strings ??
        const AppStrings.zh();
  }

  /// 把「设置里的语言 + 系统语言」解析成实际文案实例。
  ///
  /// 跟随系统时只区分英文/其他：系统是英文就显示英文，其余语言显示中文；
  /// 与 MaterialApp 的 supportedLocales 首项为中文保持一致。
  static AppStrings resolve(AppLanguage setting, Locale systemLocale) {
    return switch (setting) {
      AppLanguage.zh => const AppStrings.zh(),
      AppLanguage.en => const AppStrings.en(),
      AppLanguage.system =>
        systemLocale.languageCode == 'en'
            ? const AppStrings.en()
            : const AppStrings.zh(),
    };
  }
}

/// 把 [AppStrings] 挂到整棵页面树上的作用域。
///
/// 放在 MaterialApp 之上而不是某个页面里：路由、对话框、底部弹层都在
/// Navigator 之下，跟随系统语言切换时能一起重建。
class AppStringsScope extends InheritedWidget {
  const AppStringsScope({
    super.key,
    required this.strings,
    required super.child,
  });

  final AppStrings strings;

  @override
  bool updateShouldNotify(AppStringsScope oldWidget) =>
      strings.isZh != oldWidget.strings.isZh;
}

/// 页面里的简写：`context.strings` 等价于 `AppStrings.of(context)`。
extension AppStringsContext on BuildContext {
  AppStrings get strings => AppStrings.of(this);
}
