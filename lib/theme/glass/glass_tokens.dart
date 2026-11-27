// 液体玻璃主题的视觉令牌：颜色、模糊半径、描边与背景极光。
//
// 位置：lib/theme/glass/，由 lib/theme/app_theme.dart 的玻璃主题挂到
// ThemeData.extensions 上；所有玻璃组件通过 [GlassTokens.maybeOf] 判断
// 「当前是不是玻璃主题」并取参数。
//
// 取舍：用 ThemeExtension 而不是全局开关 + Provider。组件只依赖主题，
// 预览、测试里单独构造一份 ThemeData 也能完整生效；非玻璃主题返回 null，
// 玻璃组件自动退回普通面板，调用方不必到处写 if。
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

/// 一套玻璃外观参数。
///
/// 浅色与深色各一份，色调都偏冷：玻璃下面压着的是照片，任何偏暖的
/// 玻璃都会给照片蒙上黄绿，浅色尤其明显。
@immutable
class GlassTokens extends ThemeExtension<GlassTokens> {
  const GlassTokens({
    required this.dark,
    required this.blurSigma,
    required this.barBlurSigma,
    required this.refractStrength,
    required this.refractEdge,
    required this.refractChroma,
    required this.refractZoom,
    required this.tint,
    required this.navTint,
    required this.rimLight,
    required this.rimShade,
    required this.accent,
    required this.sheen,
    required this.backgroundTop,
    required this.backgroundBottom,
    required this.auroraA,
    required this.auroraB,
    required this.auroraC,
    required this.auroraGlow,
    required this.auroraOpacity,
  });

  /// 浅色玻璃：白色 tints + 冰蓝 / 淡紫极光。
  ///
  /// 筛选胶囊等小控件使用 tint；导航胶囊单独用 32% 的 navTint，要透出
  /// 背后照片和上方倒影，所以更清；再实就退化成普通半透明卡片了。
  factory GlassTokens.light() => const GlassTokens(
    dark: false,
    // 10：面板能糊掉照片细节，又不会把折射位移一起抹平。
    // 导航胶囊降到 3.5：它只有 54px 高，折射带铺不满；上方倒影
    // 也只有一小条可采，模糊一大就只剩一块磨砂白。
    blurSigma: 10,
    barBlurSigma: 3.5,
    // 折射：60 逻辑像素的透镜带、最大位移 20px（薄栏按 0.4 / 0.8
    // 缩到 24px / 16px）。取值来自模拟器截图对比：再大边缘会像果冻，
    // 再小就只剩一圈色散看不出弯曲。
    refractStrength: 20,
    refractEdge: 60,
    // 0.34：圆角处的色散轻微到像真实玻璃的彩边；再高会在胶囊两端
    // 出现明显的绿 / 紫块。
    refractChroma: 0.34,
    refractZoom: 0.008,
    tint: Color(0x8FFFFFFF),
    // 导航胶囊比 v55 更透：再实会把背景压成一片白，折射与上方倒影
    // 都看不见。背景模糊与滑块本身已经保证了图标可读性，所以这里
    // 可以再降一档。
    navTint: Color(0x52FFFFFF),
    rimLight: Color(0xE6FFFFFF),
    rimShade: Color(0x38506E9E),
    accent: Color(0x8C5AA9FF),
    sheen: Color(0x80FFFFFF),
    backgroundTop: Color(0xFFF8FBFF),
    backgroundBottom: Color(0xFFEDF0FF),
    auroraA: Color(0xFF7CC8FF),
    auroraB: Color(0xFFC3A8FF),
    auroraC: Color(0xFF8DEBDB),
    auroraGlow: Color(0xFFFFFFFF),
    // 0.62：比上一档提亮一截，浅色底上的蓝紫极光也能看出流动。
    auroraOpacity: 0.62,
  );

  /// 深色玻璃：近黑的蓝底 + 靛蓝 / 青绿极光。
  factory GlassTokens.dark() => const GlassTokens(
    dark: true,
    blurSigma: 12,
    barBlurSigma: 4,
    // 深色下玻璃边缘的受光更弱，折射稍强一点才看得出来。
    refractStrength: 22,
    refractEdge: 64,
    // 深色下色散压得更低：暗背景上的彩边比浅色更跳。
    refractChroma: 0.38,
    refractZoom: 0.008,
    tint: Color(0x8C0D1522),
    navTint: Color(0x520C131F),
    rimLight: Color(0x99FFFFFF),
    rimShade: Color(0x59000000),
    accent: Color(0x8C7FB6FF),
    sheen: Color(0x38FFFFFF),
    backgroundTop: Color(0xFF04060C),
    backgroundBottom: Color(0xFF0B0A1A),
    auroraA: Color(0xFF3F62FF),
    auroraB: Color(0xFF8B4DFF),
    auroraC: Color(0xFF009E9E),
    auroraGlow: Color(0xFF6D8FFF),
    // 深色下极光更收敛：19 寸屏幕亮度下，再亮就变成夜店灯球了。
    // 0.38 是配合呼吸振幅（亮度有起伏）后的上限，静态中心值仍低调。
    auroraOpacity: 0.38,
  );

  /// 深色变体；只影响极光的呈现，不参与明暗判断。
  final bool dark;

  /// 普通玻璃面板的背景模糊半径（逻辑像素）
  final double blurSigma;

  /// 底部导航胶囊的模糊半径：面积小、内容移动快，需要稍强的糊化
  final double barBlurSigma;

  /// 折射最大采样位移（逻辑像素）
  final double refractStrength;

  /// 边缘透镜带宽度（逻辑像素）
  final double refractEdge;

  /// RGB 色散比例；0 表示不色散
  final double refractChroma;

  /// 中心轻微放大比例
  final double refractZoom;

  /// 筛选胶囊等小控件的半透明底色（半透明白 / 半透明深蓝）
  final Color tint;

  /// 底部导航胶囊底色：最实，因为图标与滑块都要清楚
  final Color navTint;

  /// 描边高光（左上）
  final Color rimLight;

  /// 描边暗部（右下）
  final Color rimShade;

  /// 主色描边：给玻璃边缘一点冷色折射感
  final Color accent;

  /// 流动高光带的颜色
  final Color sheen;

  /// 极光背景的上下底色
  final Color backgroundTop;
  final Color backgroundBottom;

  /// 三团极光与一团白色顶光
  final Color auroraA;
  final Color auroraB;
  final Color auroraC;
  final Color auroraGlow;

  /// 极光强度 0~1
  final double auroraOpacity;

  /// 当前主题的玻璃参数；非玻璃主题返回 null。
  static GlassTokens? maybeOf(BuildContext context) =>
      Theme.of(context).extension<GlassTokens>();

  @override
  GlassTokens copyWith({
    bool? dark,
    double? blurSigma,
    double? barBlurSigma,
    double? refractStrength,
    double? refractEdge,
    double? refractChroma,
    double? refractZoom,
    Color? tint,
    Color? navTint,
    Color? rimLight,
    Color? rimShade,
    Color? accent,
    Color? sheen,
    Color? backgroundTop,
    Color? backgroundBottom,
    Color? auroraA,
    Color? auroraB,
    Color? auroraC,
    Color? auroraGlow,
    double? auroraOpacity,
  }) {
    return GlassTokens(
      dark: dark ?? this.dark,
      blurSigma: blurSigma ?? this.blurSigma,
      barBlurSigma: barBlurSigma ?? this.barBlurSigma,
      refractStrength: refractStrength ?? this.refractStrength,
      refractEdge: refractEdge ?? this.refractEdge,
      refractChroma: refractChroma ?? this.refractChroma,
      refractZoom: refractZoom ?? this.refractZoom,
      tint: tint ?? this.tint,
      navTint: navTint ?? this.navTint,
      rimLight: rimLight ?? this.rimLight,
      rimShade: rimShade ?? this.rimShade,
      accent: accent ?? this.accent,
      sheen: sheen ?? this.sheen,
      backgroundTop: backgroundTop ?? this.backgroundTop,
      backgroundBottom: backgroundBottom ?? this.backgroundBottom,
      auroraA: auroraA ?? this.auroraA,
      auroraB: auroraB ?? this.auroraB,
      auroraC: auroraC ?? this.auroraC,
      auroraGlow: auroraGlow ?? this.auroraGlow,
      auroraOpacity: auroraOpacity ?? this.auroraOpacity,
    );
  }

  @override
  GlassTokens lerp(ThemeExtension<GlassTokens>? other, double t) {
    // 主题切换时 MaterialApp 会插值 200ms；这里同步插值，玻璃到普通
    // 主题的过渡才不会先闪一下纯白再变成目标色。
    if (other is! GlassTokens) return this;
    return GlassTokens(
      dark: t < 0.5 ? dark : other.dark,
      blurSigma: lerpDouble(blurSigma, other.blurSigma, t)!,
      barBlurSigma: lerpDouble(barBlurSigma, other.barBlurSigma, t)!,
      refractStrength: lerpDouble(refractStrength, other.refractStrength, t)!,
      refractEdge: lerpDouble(refractEdge, other.refractEdge, t)!,
      refractChroma: lerpDouble(refractChroma, other.refractChroma, t)!,
      refractZoom: lerpDouble(refractZoom, other.refractZoom, t)!,
      tint: Color.lerp(tint, other.tint, t)!,
      navTint: Color.lerp(navTint, other.navTint, t)!,
      rimLight: Color.lerp(rimLight, other.rimLight, t)!,
      rimShade: Color.lerp(rimShade, other.rimShade, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      sheen: Color.lerp(sheen, other.sheen, t)!,
      backgroundTop: Color.lerp(backgroundTop, other.backgroundTop, t)!,
      backgroundBottom: Color.lerp(
        backgroundBottom,
        other.backgroundBottom,
        t,
      )!,
      auroraA: Color.lerp(auroraA, other.auroraA, t)!,
      auroraB: Color.lerp(auroraB, other.auroraB, t)!,
      auroraC: Color.lerp(auroraC, other.auroraC, t)!,
      auroraGlow: Color.lerp(auroraGlow, other.auroraGlow, t)!,
      auroraOpacity: lerpDouble(auroraOpacity, other.auroraOpacity, t)!,
    );
  }
}
