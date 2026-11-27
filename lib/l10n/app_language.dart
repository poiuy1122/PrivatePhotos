// 界面语言枚举：只做持久化与选择，不放任何展示文案。
//
// 位置：lib/services/gallery_repository.dart 负责读写索引里的 `language`
// 键，lib/app.dart 负责把它解析成 AppStrings 与 MaterialApp.locale。
// 展示名（中文 / English / 跟随系统）放在 AppStrings 里，避免数据层依赖
// 界面语言；枚举本身不 import Flutter，索引读写与纯逻辑测试都能直接用。

/// 界面语言设置。
///
/// [system] 是默认值，也是老索引缺键时的兜底：系统是英文时用英文，
/// 其他语言统一按中文显示（需求约定，不按系统语言自动扩语种）。
enum AppLanguage {
  /// 跟随系统语言（默认）
  system,

  /// 简体中文
  zh,

  /// 英语
  en;

  /// 从索引里的字符串还原；未知值 / 老索引缺键时回退跟随系统。
  ///
  /// 与 ThemeModeSetting 的读取方式保持一致：只认枚举的 name，
  /// 写错类型或出现将来删除的语种都不会让启动失败。
  static AppLanguage fromName(Object? value) {
    for (final language in values) {
      if (language.name == value) return language;
    }
    return AppLanguage.system;
  }
}
