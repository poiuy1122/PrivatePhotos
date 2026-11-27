// 页面底图：全屏背景图片 + 当前主题页面底色，垫在页面内容之下。
//
// 只有启用背景图的页面才包它：主界面由 HomeShell 统一铺一层（左右切页时
// 壁纸保持不动），设置页 / 最近删除页这类独立路由各自铺一层，相册内页则用
// 相册自己的配置。页面 Scaffold 必须设成透明，否则会把底图盖住。
//
// 分层顺序：底色 → 背景图 → 页面内容。主题的雪 / 雨 / 月光等氛围层由
// app.dart 挂在 Navigator 之上，天然叠在背景图上面；玻璃主题的面板也会
// 在背景图之上做模糊与染色，所以背景图能和各种主题效果同时生效。
//
// 没有设置背景图时只画一层 [Theme.scaffoldBackgroundColor]，与原来的
// Scaffold 底色完全等价（玻璃主题下是透明，露出全局极光）。
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/background_setting.dart';
import '../services/gallery_repository.dart';
import 'background_image.dart';

/// 页面底图：在 [child] 之下铺满背景图（如果有）。
///
/// 图片以 cover 为基准：任何屏幕比例都能铺满，多出的部分由
/// [BackgroundSetting] 里的位置决定显示哪一段，放大倍数再决定取景范围。
/// 图片被删除或解码失败时自动退回纯色底，不会在页面上留下报错块；
/// 露出的底色始终是当前主题的页面底色（玻璃主题下透明，极光透出），
/// 不会是一块固定的黑。
class PageBackdrop extends StatelessWidget {
  const PageBackdrop({super.key, required this.setting, required this.child});

  /// 当前页面要用的背景配置；null 表示只画主题底色。
  final BackgroundSetting? setting;

  /// 页面内容（通常是背景透明的 Scaffold）。
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final repo = context.read<GalleryRepository>();
    final file = repo.backgroundFile(setting);
    // 玻璃主题下是透明，极光会从下面透出来；其它主题就是页面的常规底色。
    final base = Theme.of(context).scaffoldBackgroundColor;
    final media = MediaQuery.maybeOf(context);
    // 按屏幕物理宽度解码：全屏壁纸需要足够清晰，又不能让两三千像素的
    // 原图整幅留在内存里。上限 2400 覆盖常见手机的高分屏。
    final cacheWidth =
        ((media?.size.width ?? 400) * (media?.devicePixelRatio ?? 1))
            .round()
            .clamp(480, 2400);
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: base),
        if (file != null)
          BackgroundImage(
            file: file,
            // cover + 归一化位置 + 放大倍数：与编辑页同一套坐标，所见即所得。
            alignmentX: setting!.alignmentX,
            alignmentY: setting!.alignmentY,
            scale: setting!.scale,
            cacheWidth: cacheWidth,
          ),
        child,
      ],
    );
  }
}
