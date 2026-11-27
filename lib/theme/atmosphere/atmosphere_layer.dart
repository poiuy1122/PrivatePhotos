// 氛围层总入口：把月光主题的夜景、冷雾、飘雪（圆粒 + 六角冰晶）
// 与雷雨组合成一个 Stack。
//
// 位置：lib/theme/atmosphere/，由 lib/widgets/theme_atmosphere.dart 按
// 仓库设置组装；全局那一份在 lib/app.dart 的 MaterialApp.builder 里盖在
// Navigator 之上，所以每页都共享同一套氛围，不会切页时闪一下。
// 为什么全局只此一份：动画实例只此一份，切换页面不重建、不重启 Ticker。
// 全屏看图时全局那份隐藏，看图页把同一套层画在照片 / 视频之下，粒子就
// 不会盖住画面内容（见 lib/pages/viewer_page.dart）。
// 性能取舍：全开时最重，所以每一层都可以单独开关；全部关掉时直接返回
// child，连 Stack 都不建。月光主题的星与流星都有自己的 Ticker，星不闪
// 且流星数量为 0 时会停；雪主题固定同时播放圆粒雪与六角冰晶两种粒子，
// 共用雪量，圆粒 / 冰晶的速度可以分别调节。
import 'package:material_ui/material_ui.dart';

import 'moonlight_layer.dart';
import 'snow2_layer.dart';
import 'snow_layer.dart';
import 'storm_layer.dart';

/// 氛围层总入口：月光主题夜景 + 冷雾 + 飘雪 + 雷雨，可以同时开着。
///
/// 层序（从下往上）：
/// 1. 页面内容（看图页里改为整页底色：效果在照片 / 视频之下）
/// 2. 月光主题：三层月晕、星空与可调流星
/// 3. 上下冷雾（让标题栏有结霜感，也让雪片有纵深）
/// 4. 飘雪：圆粒雪与六角冰晶两层同时绘制，共用雪量、分开调速
/// 5. 雷雨（静态天幕、闪电、雨幕、闪光压在最上层，雷雨天的存在感最强）
///
/// 本身是 StatelessWidget：不持有任何动画状态，时间轴和 Ticker 都在各子层
/// 内部，这里只负责「谁开谁关、谁在上面」。
class AtmosphereOverlay extends StatelessWidget {
  const AtmosphereOverlay({
    super.key,
    required this.child,
    required this.snow,
    required this.density,
    required this.dark,
    this.snowSpeed = 1.0,
    this.snowCrystalSpeed = 1.0,
    this.moonlight = false,
    this.moonlightGlow = true,
    this.moonlightStarCount = 96,
    this.moonlightStarRate = 1.0,
    this.moonlightMeteorCount = 2,
    this.moonlightMeteorRate = 1,
    this.storm = false,
    this.stormDensity = 1.0,
    this.stormWind = 1.0,
    this.stormRate = 1.0,
    this.paused = false,
  });

  /// 被氛围层包住的页面内容（通常是 Navigator）。
  final Widget child;

  /// 飘雪开关。
  final bool snow;

  /// 月光主题开关：开启时叠加夜景层，色板由 AppTheme 负责。
  final bool moonlight;

  /// 月光主题里的「月光」本体（三层月晕）开关。
  final bool moonlightGlow;

  final bool storm;

  /// 飘雪雪量，同时驱动圆粒雪与六角冰晶层。
  final double density;

  /// 圆粒雪的下落速度倍率 0.2~2.0。
  final double snowSpeed;

  /// 六角冰晶的下落速度倍率 0.2~4.0。
  final double snowCrystalSpeed;

  /// 月光主题的星点数量、闪烁倍率、流星数量与频率，见 [MoonlightLayer]。
  final int moonlightStarCount;
  final double moonlightStarRate;
  final int moonlightMeteorCount;
  final int moonlightMeteorRate;

  /// 雷雨的雨量 / 风力 / 落雷频率，见 [StormLayer]。
  final double stormDensity;
  final double stormWind;
  final double stormRate;

  /// 当前是否深色主题：决定各层的配色与混合方式。
  final bool dark;

  /// 开发者测试的全局暂停：各层保留当前相位，不再推进 Ticker。
  final bool paused;

  @override
  Widget build(BuildContext context) {
    // 一个效果都没开时走最快的路径：不包 Stack、不建任何氛围层。
    if (!snow && !moonlight && !storm) return child;
    return Stack(
      // expand：让每一层都撑满整个屏幕，而不是按子组件尺寸收缩。
      fit: StackFit.expand,
      children: [
        child,
        if (moonlight)
          Positioned.fill(
            child: MoonlightLayer(
              dark: dark,
              glow: moonlightGlow,
              starCount: moonlightStarCount,
              starRate: moonlightStarRate,
              meteorCount: moonlightMeteorCount,
              meteorRate: moonlightMeteorRate,
              paused: paused,
            ),
          ),
        if (snow || moonlight)
          Positioned.fill(
            // 冷雾：上下各一条渐变压暗/提亮，让标题栏有结霜感，
            // 也给雪片和月光一个「空气」层。雪、月光都不开时不必画。
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      // 顶部：深色下极淡的冷白，浅色下更明显的淡蓝（0.20）。
                      (dark ? Colors.white : const Color(0xFF9CC4EA))
                          .withValues(alpha: dark ? 0.08 : 0.20),
                      Colors.transparent,
                      Colors.transparent,
                      // 底部：深色压成藏蓝 0.24，浅色用浅蓝 0.16。
                      (dark ? const Color(0xFF0A1A2E) : const Color(0xFFBFD8F0))
                          .withValues(alpha: dark ? 0.24 : 0.16),
                    ],
                    // 0.22~0.78 之间完全透明：中间的内容区不能被雾盖住。
                    stops: const <double>[0, 0.22, 0.78, 1],
                  ),
                ),
              ),
            ),
          ),
        // 两种雪景固定同时存在：先画圆粒雪，再叠六角冰晶（冰晶更醒目）。
        // 圆粒与冰晶的速度各自独立，雪量两层共用。
        if (snow) ...[
          Positioned.fill(
            child: SnowLayer(
              density: density,
              dark: dark,
              speed: snowSpeed,
              paused: paused,
            ),
          ),
          Positioned.fill(
            child: Snow2Layer(
              density: density,
              dark: dark,
              speed: snowCrystalSpeed,
              paused: paused,
            ),
          ),
        ],
        // 雷雨放最后 = 画在最上层：闪电与雨幕要能盖住雪和月亮，才像雷雨天。
        if (storm)
          Positioned.fill(
            child: StormLayer(
              density: stormDensity,
              wind: stormWind,
              strikeRate: stormRate,
              dark: dark,
              paused: paused,
            ),
          ),
      ],
    );
  }
}
