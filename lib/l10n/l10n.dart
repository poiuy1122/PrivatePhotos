// 文案库的汇总导出：页面只 import 这一个文件。
//
// 新增一组页面文案时，在 lib/l10n/ 下建 strings_<area>.dart，然后在这里
// 补一行 export；不要让页面直接 import 某个分组文件，否则换语言后漏改
// import 很难发现。
export 'app_language.dart';
export 'app_strings.dart';
export 'strings_ai.dart';
export 'strings_albums.dart';
export 'strings_bundle.dart';
export 'strings_common.dart';
export 'strings_data.dart';
export 'strings_editor.dart';
export 'strings_library.dart';
export 'strings_secondary.dart';
export 'strings_settings.dart';
export 'strings_system_gallery.dart';
export 'strings_viewer.dart';
