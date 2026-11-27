// 彩蛋页：设置页最底部版本号连点 7 次进入。
//
// 页面不承载任何功能：屏幕正中有「彩蛋」两个字。AppBar 不设标题，
// 只留系统返回按钮。
//
// 实现取舍：
// - 用 extendBodyBehindAppBar 让 body 从屏幕最顶端铺到底部，Center 落在
//   整块屏幕的几何中心，而不是标题栏下方区域的中点。
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../l10n/strings_secondary.dart';

/// 彩蛋页：屏幕正中的「彩蛋」两个字。
class EasterEggPage extends StatelessWidget {
  const EasterEggPage({super.key});

  /// 「彩蛋」的字号与字距。
  static const double _titleFontSize = 36;
  static const double _titleLetterSpacing = 10;

  /// 末字后面也会占一份字距，居中时视觉重心因此左偏半个字距；
  /// 把文字右移这么多，让「字」本身对齐屏幕中线。
  static const double _titleOpticalShift = _titleLetterSpacing / 2;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Scaffold(
      // 标题栏透明且不占 body 的高度：body 从 y=0 铺满整屏。
      extendBodyBehindAppBar: true,
      appBar: AppBar(),
      body: Center(
        child: Transform.translate(
          // 补偿末字后那份字距，让墨迹重心落在屏幕中线。
          offset: const Offset(_titleOpticalShift, 0),
          child: Text(
            s.secondaryEasterEggTitle,
            style: const TextStyle(
              fontSize: _titleFontSize,
              fontWeight: FontWeight.w700,
              letterSpacing: _titleLetterSpacing,
            ),
          ),
        ),
      ),
    );
  }
}
