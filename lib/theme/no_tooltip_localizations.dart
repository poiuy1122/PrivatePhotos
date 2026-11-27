// Material 内置控件的本地化屏蔽层：去掉自动生成的 tooltip 文案。
//
// 位置：lib/app.dart 的 MaterialApp 与语言切换测试共用。
//
// 关键取舍：material_ui 的 DefaultMaterialLocalizations 只支持 en；
// 显式把 MaterialApp.locale 设为 zh 时，没有任何委托能提供
// MaterialLocalizations，Scaffold / AppBar 取文案时会断言失败。这里的
// 委托对任意 locale 都返回同一份「tooltip 置空」的英文默认实现：
// 项目自己的文案全部走 AppStrings，Material 内置文案本来就不面向用户
// （日期选择器等未使用），只要能解析、不崩即可。
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoLocalizations, DefaultCupertinoLocalizations;
import 'package:flutter/foundation.dart' show SynchronousFuture, kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';

/// Material 自带按钮的 tooltip 文案置空后，读屏仍需要按钮名。
///
/// 返回键的图标由 Material 自动生成，并拿 tooltip 当 Android 读屏标签；
/// 这里换成带语义标签的等价图标，去掉提示框的同时不丢无障碍名称。
const ActionIconThemeData noTooltipActionIcons = ActionIconThemeData(
  backButtonIconBuilder: _buildBackButtonIcon,
  closeButtonIconBuilder: _buildCloseButtonIcon,
);

Widget _buildBackButtonIcon(BuildContext context) {
  final TargetPlatform platform = Theme.of(context).platform;
  final IconData icon =
      kIsWeb ||
          (platform != TargetPlatform.iOS && platform != TargetPlatform.macOS)
      ? Icons.arrow_back
      : Icons.arrow_back_ios_new_rounded;
  return Icon(icon, semanticLabel: AppStrings.of(context).back);
}

Widget _buildCloseButtonIcon(BuildContext context) =>
    Icon(Icons.close, semanticLabel: AppStrings.of(context).close);

/// 把 Material 内置的 tooltip 文案全部改成空串。
///
/// [Tooltip] 收到空消息时直接返回 child、不建浮层，所以返回键、⋮ 菜单、
/// 搜索框清除按钮等框架自动挂上的长按提示也会一起消失；其余文案继续
/// 沿用默认英文。项目自己的 tooltip 已在各组件里删掉，这里只兜内置的。
class NoTooltipMaterialLocalizations extends DefaultMaterialLocalizations {
  const NoTooltipMaterialLocalizations();

  @override
  String get openAppDrawerTooltip => '';
  @override
  String get backButtonTooltip => '';
  @override
  String get clearButtonTooltip => '';
  @override
  String get closeButtonTooltip => '';
  @override
  String get deleteButtonTooltip => '';
  @override
  String get moreButtonTooltip => '';
  @override
  String get nextMonthTooltip => '';
  @override
  String get previousMonthTooltip => '';
  @override
  String get nextPageTooltip => '';
  @override
  String get previousPageTooltip => '';
  @override
  String get firstPageTooltip => '';
  @override
  String get lastPageTooltip => '';
  @override
  String get showMenuTooltip => '';
}

/// 任意 locale 都返回 [NoTooltipMaterialLocalizations]。
///
/// isSupported 必须恒为 true：支持中文界面后，MaterialApp 会把 locale
/// 解析成 zh，若这里再按语言过滤，MaterialLocalizations 就会缺失。
class NoTooltipMaterialLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const NoTooltipMaterialLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      SynchronousFuture<MaterialLocalizations>(
        const NoTooltipMaterialLocalizations(),
      );

  @override
  bool shouldReload(NoTooltipMaterialLocalizationsDelegate old) => false;
}

/// 任意 locale 都返回英文 [DefaultCupertinoLocalizations]。
///
/// MaterialApp 会自动追加自己的 Cupertino 委托，但 cupertino_ui 的默认
/// 委托只支持 en；一旦 locale 解析成 zh，WidgetsApp 会报
/// 「CupertinoLocalizations delegate that supports zh was not found」。
/// 项目没有直接使用 Cupertino 控件，这里只要保证本地化能解析、不报警告；
/// 与 Material 的 no-tooltip 委托同一思路。
class AnyLocaleCupertinoLocalizationsDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const AnyLocaleCupertinoLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<CupertinoLocalizations> load(Locale locale) =>
      SynchronousFuture<CupertinoLocalizations>(
        const DefaultCupertinoLocalizations(),
      );

  @override
  bool shouldReload(AnyLocaleCupertinoLocalizationsDelegate old) => false;
}
