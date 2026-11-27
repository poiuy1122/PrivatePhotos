// 全局主题工厂：基础明暗 / 液体玻璃等
// Material 3 配色。
//
// 位置：lib/theme/app_theme.dart，只被 lib/app.dart 的 MaterialApp 引用；
// 氛围层（雪、月光、雷雨）不在这里，见 lib/theme/atmosphere/；玻璃的
// 视觉令牌与背景在 lib/theme/glass/。
// 设计取舍：所有配色都从一颗种子色用 ColorScheme.fromSeed 派生，不手写
// 每个控件色——调主色时整套界面自动协调；只手工指定「表面色」，让照片区
// 落在纯白/深灰上不偏色。雪 / 玻璃主题不是新的独立主题，而是基础主题的
// copyWith 覆盖：复用圆角、字体、组件形状，只换色板、卡片描边与材质。
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'glass/glass_tokens.dart';

/// 「PrivatePhotos」主题：暖调 + 圆角 + 轻阴影
///
/// 只提供静态工厂方法，不允许实例化（私有构造 + const）：主题是纯函数，
/// 没有状态，每次调用都生成一份新的 ThemeData 也不会出问题。
class AppTheme {
  const AppTheme._();

  /// 主色调种子：偏冷的靛蓝，既不像纯蓝那么「系统默认」，
  /// 又能让 Material 3 派生出的容器色保持中性，不抢照片的颜色。
  static const Color seed = Color(0xFF3D6BFF);

  /// 浅色底：接近纯白但略带灰（0xF7F8FA），照片的白色边框才不会「浮」。
  static const Color lightBackground = Color(0xFFF7F8FA);

  /// 深色底：比纯黑亮一档（0x0E1015），留出层次，暗部照片不至于糊死。
  static const Color darkBackground = Color(0xFF0E1015);

  /// 浅色主题。
  ///
  /// ThemeData 不可变，而且构造一次要跑 `ColorScheme.fromSeed` 的配色算法；
  /// 仓库每次 notify 都会重建 MaterialApp，如果这里每次现造，一次导入几百张
  /// 照片就是几百次重复配色。所以十套主题全部懒加载缓存，只建一次。
  static ThemeData light() => _lightBase;

  /// 深色主题。
  static ThemeData dark() => _darkBase;

  static final ThemeData _lightBase = _buildBase(Brightness.light);
  static final ThemeData _darkBase = _buildBase(Brightness.dark);

  // ---------- 第 4 种主题：雪 ----------

  /// 冰雪蓝（雪主题的主色）
  static const Color snowSeed = Color(0xFF6FC9FF);

  /// 夜晚暴雪：深空蓝底
  static const Color snowNightBackground = Color(0xFF070C16);

  /// 白天暴雪：冷白底
  static const Color snowDayBackground = Color(0xFFE8F1FA);

  /// 白天暴雪（浅色系统）
  static ThemeData snowLight() => _snowLightTheme;

  /// 夜晚暴雪（深色系统）
  static ThemeData snowDark() => _snowDarkTheme;

  static final ThemeData _snowLightTheme = _buildSnow(Brightness.light);
  static final ThemeData _snowDarkTheme = _buildSnow(Brightness.dark);

  /// 雪主题：在基础主题上换成冰蓝色板 + 霜面卡片。
  ///
  /// 这是原雪主题与雪 2.0 合并后的唯一雪色板；飘雪动画不在这里
  /// （见 `lib/theme/atmosphere/snow_layer.dart` 与 `snow2_layer.dart`），
  /// 主题只负责“冰”的静态观感：冷色背景、霜面卡片、冷色描边。
  static ThemeData _buildSnow(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    // 先拿基础主题，再只覆盖「雪」相关的几项：圆角、字号、组件形状全都
    // 沿用基础主题，雪主题才不会和另外两套越长越不像。
    final base = _build(brightness);
    final scheme = ColorScheme.fromSeed(
      seedColor: snowSeed,
      brightness: brightness,
      // 表面色手工指定：极淡的冷蓝（0xF6FAFF），而不是种子派生出的灰紫。
      surface: isDark ? const Color(0xFF111A2E) : const Color(0xFFF6FAFF),
    );
    // 霜面描边：深色用亮冰蓝、浅色用灰蓝，alpha 0x33（20%）只为勾出轮廓。
    final borderColor = isDark
        ? const Color(0x3378C8FF)
        : const Color(0x336F9BC9);
    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: isDark ? snowNightBackground : snowDayBackground,
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        // 卡片底色比背景亮一档（深色 0x131E33 / 浅色 0xF9FCFF）：
        // 雪天光线平，靠这点色差分层，比加阴影更像「霜面」。
        color: isDark ? const Color(0xFF131E33) : const Color(0xFFF9FCFF),
        shape: RoundedRectangleBorder(
          // 22 比基础主题的 20 稍圆一点，配合描边显得更「软」。
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: borderColor),
        ),
      ),
      // 只改 AppBar 的文字/图标颜色：雪主题的 surface 变冷蓝后，
      // 默认的 onSurface 仍是中性灰，会和背景脱节。
      appBarTheme: base.appBarTheme.copyWith(
        titleTextStyle: base.appBarTheme.titleTextStyle?.copyWith(
          color: scheme.onSurface,
        ),
        iconTheme: IconThemeData(color: scheme.onSurface),
      ),
    );
  }

  // ---------- 雪 2.0 配色（合并雪主题的可选色板） ----------

  /// 雪 2.0 的种子色：冰川青绿，比原雪主题的天蓝多一分极光感。
  static const Color snow2Seed = Color(0xFF58D6C8);

  /// 雪 2.0 的夜晚底色：极夜青黑，比原雪主题的深空蓝更冷、更绿。
  static const Color snow2NightBackground = Color(0xFF040B0C);

  /// 雪 2.0 的白天底色：霜白偏薄荷。
  static const Color snow2DayBackground = Color(0xFFEAF7F4);

  /// 雪 2.0 的表面色：深色取冰川夜、浅色取霜白。
  static const Color snow2DarkSurface = Color(0xFF081416);
  static const Color snow2LightSurface = Color(0xFFF6FCFA);

  /// 雪 2.0 的白天（浅色系统）。
  static ThemeData snow2Light() => _snow2LightTheme;

  /// 雪 2.0 的夜晚（深色系统）。
  static ThemeData snow2Dark() => _snow2DarkTheme;

  static final ThemeData _snow2LightTheme = _buildSnow2(Brightness.light);
  static final ThemeData _snow2DarkTheme = _buildSnow2(Brightness.dark);

  /// 雪 2.0 的可选色板：冰川青 + 霜面卡片。
  ///
  /// 它不是独立主题：由雪设置里的「雪 2.0 配色」开关选择，开启后替换
  /// 原雪的冰蓝色板；粒子、雪量与两层速度都不受影响。
  static ThemeData _buildSnow2(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    // 沿用基础主题的圆角、字号与组件形状，只覆盖「冰川」相关的颜色，
    // 保证它和另外几套主题仍属于同一个视觉家族。
    final base = _build(brightness);
    final scheme = ColorScheme.fromSeed(
      seedColor: snow2Seed,
      brightness: brightness,
      // 表面色手工指定：种子派生出的表面会偏绿紫，照片墙需要中性冷底。
      surface: isDark ? snow2DarkSurface : snow2LightSurface,
    );
    // 冰晶描边：深色用亮冰川青、浅色用灰青，20% 透明度只勾轮廓。
    final borderColor = isDark
        ? const Color(0x3358D6C8)
        : const Color(0x335A8F87);
    // 弹层底色：极夜青 / 霜白，避免从冰川画面里跳出中性灰。
    final sheetColor = isDark
        ? const Color(0xFF0A181A)
        : const Color(0xFFFAFEFD);
    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: isDark
          ? snow2NightBackground
          : snow2DayBackground,
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        // 卡片比冰川夜亮一档（深色 0x0C1D1F），靠冷青色差分层。
        color: isDark ? const Color(0xFF0C1D1F) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: borderColor),
        ),
      ),
      // surface 变青后，AppBar 默认的中性 onSurface 会和背景脱节。
      appBarTheme: base.appBarTheme.copyWith(
        titleTextStyle: base.appBarTheme.titleTextStyle?.copyWith(
          color: scheme.onSurface,
        ),
        iconTheme: IconThemeData(color: scheme.onSurface),
      ),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
        backgroundColor: sheetColor,
        modalBackgroundColor: sheetColor,
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: base.dialogTheme.copyWith(
        backgroundColor: isDark ? const Color(0xFF0C1D1F) : Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
    );
  }

  // ---------- 月光主题 ----------

  /// 月光主题的种子色：偏银的冷蓝，像月色落在深蓝夜空上。
  ///
  /// 比雪主题的 [snowSeed] 更灰、更沉，避免两套冷色看起来像双胞胎。
  static const Color moonlightSeed = Color(0xFF8CA9E0);

  /// 月夜（深色系统）的底色：近黑深蓝，比基础深色更冷、更沉。
  static const Color moonlightNightBackground = Color(0xFF05070D);

  /// 月白（浅色系统）的底色：带一点蓝的雾白。
  static const Color moonlightDayBackground = Color(0xFFF2F5FA);

  /// 月光主题的表面色：深色取午夜蓝、浅色取冷白。
  ///
  /// 手工指定是因为种子派生出的表面会偏紫；照片墙要保持中性冷底，
  /// 不能把照片本身染成蓝色。
  static const Color moonlightDarkSurface = Color(0xFF0A0F19);
  static const Color moonlightLightSurface = Color(0xFFF8FAFE);

  /// 月白（浅色系统）。
  static ThemeData moonlightLight() => _moonlightLightTheme;

  /// 月夜（深色系统）。
  static ThemeData moonlightDark() => _moonlightDarkTheme;

  static final ThemeData _moonlightLightTheme = _buildMoonlight(
    Brightness.light,
  );
  static final ThemeData _moonlightDarkTheme = _buildMoonlight(Brightness.dark);

  /// 月光主题：银蓝色板 + 带描边的卡片。
  ///
  /// 只换配色与卡片/弹层材质；夜景层在
  /// `lib/theme/atmosphere/moonlight_layer.dart`，与色板独立开关。
  static ThemeData _buildMoonlight(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    // 和雪 / 玻璃主题一样先拿基础主题，只覆盖月光相关的几项，圆角、
    // 字号与组件形状全部沿用，避免几套主题越长越不像。
    final base = _build(brightness);
    final scheme = ColorScheme.fromSeed(
      seedColor: moonlightSeed,
      brightness: brightness,
      surface: isDark ? moonlightDarkSurface : moonlightLightSurface,
    );
    // 月晕描边：深色用冷银蓝、浅色用灰蓝，20% 透明度只为勾出轮廓。
    final borderColor = isDark
        ? const Color(0x338CA9E0)
        : const Color(0x336F86AC);
    // 弹层底色：午夜蓝 / 冷白。不覆盖的话会从月夜里跳出两块中性灰。
    final sheetColor = isDark
        ? const Color(0xFF0E1522)
        : const Color(0xFFFBFDFF);
    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: isDark
          ? moonlightNightBackground
          : moonlightDayBackground,
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        // 卡片比夜空亮一档（深色 0x101724）：月光很平，靠这点冷色差
        // 分层，比加阴影更像夜色。
        color: isDark ? const Color(0xFF101724) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: borderColor),
        ),
      ),
      // surface 变冷后，AppBar 默认的中性 onSurface 会和背景脱节。
      appBarTheme: base.appBarTheme.copyWith(
        titleTextStyle: base.appBarTheme.titleTextStyle?.copyWith(
          color: scheme.onSurface,
        ),
        iconTheme: IconThemeData(color: scheme.onSurface),
      ),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
        backgroundColor: sheetColor,
        modalBackgroundColor: sheetColor,
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: base.dialogTheme.copyWith(
        backgroundColor: isDark ? const Color(0xFF101724) : Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
    );
  }

  // ---------- 第 5 套外观：液体玻璃 ----------

  /// 玻璃主题的种子色：比基础主题更偏青蓝，模拟有色玻璃的冷调。
  static const Color glassSeed = Color(0xFF3E8DFF);

  /// 玻璃主题的表面色：浅色偏冷白、深色偏近黑蓝；页面底色实际由
  /// LiquidBackdrop 的极光绘制，这里只给控件派生色一个落点。
  static const Color glassLightSurface = Color(0xFFF3F8FF);
  static const Color glassDarkSurface = Color(0xFF0B1220);

  /// 浅色液体玻璃（白天 / 浅色系统）。
  static ThemeData glassLight() => _glassLightTheme;

  /// 深色液体玻璃（夜晚 / 深色系统）。
  static ThemeData glassDark() => _glassDarkTheme;

  static final ThemeData _glassLightTheme = _buildGlass(Brightness.light);
  static final ThemeData _glassDarkTheme = _buildGlass(Brightness.dark);

  /// 玻璃主题：在基础主题上换冷色板 + 玻璃令牌。
  ///
  /// 页面底色设成透明：真正的底色是 lib/theme/glass/liquid_backdrop.dart
  /// 画的极光，垫在 Navigator 下面。普通面板改用半透明容器色 + 玻璃描边
  /// （不模糊），完整的液态玻璃材质集中保留在底部导航上。
  static ThemeData _buildGlass(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final base = _build(brightness);
    final scheme = ColorScheme.fromSeed(
      seedColor: glassSeed,
      brightness: brightness,
      surface: isDark ? glassDarkSurface : glassLightSurface,
    );
    final tokens = isDark ? GlassTokens.dark() : GlassTokens.light();
    // 面板描边：浅色下更亮（0.45），深色下收一点（0.26），
    // 否则白边在暗色照片上会像一道划痕。
    final borderColor = tokens.rimLight.withValues(alpha: isDark ? 0.26 : 0.45);

    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: Colors.transparent,
      extensions: <ThemeExtension<dynamic>>[tokens],
      // 功能图标与标题文字保持原主题的样式：不再给 AppBar 图标染色，也不给
      // 标题加光晕 / 阴影；标题颜色仍取玻璃色板的 onSurface。底部导航的
      // 图标颜色由 SlidingNavBar 自己控制，不受这里影响。
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        // 玻璃主题的标题栏也保持全透明（与普通主题一致）：不再盖模糊底，
        // 也不让系统在滚动时叠一层着色，照片可以清清楚楚地从栏下穿过。
        scrolledUnderElevation: 0,
        titleTextStyle: base.appBarTheme.titleTextStyle?.copyWith(
          color: scheme.onSurface,
        ),
      ),
      cardTheme: base.cardTheme.copyWith(
        // 卡片主题仍用原主题底色；设置 / 统计页的半透明面板由
        // GlassSurface 单独负责。
        color: base.cardTheme.color,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: borderColor, width: 0.8),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        // 胶囊筛选沿用原主题配色，只保留玻璃描边。
        side: BorderSide(color: borderColor, width: 0.8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      ),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        // 输入框填充沿用原主题，只保留玻璃描边。
        fillColor: base.inputDecorationTheme.fillColor,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: borderColor, width: 0.8),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: borderColor, width: 0.8),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      snackBarTheme: base.snackBarTheme.copyWith(
        // 提示条颜色沿用原主题，只保留玻璃描边。
        backgroundColor: base.colorScheme.inverseSurface,
        contentTextStyle: TextStyle(color: base.colorScheme.onInverseSurface),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: borderColor, width: 0.8),
        ),
      ),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
        surfaceTintColor: Colors.transparent,
        // 28 比基础主题的 26 更圆一点，和玻璃面板的圆角语言一致。
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          side: BorderSide(color: borderColor, width: 0.8),
        ),
      ),
      dialogTheme: base.dialogTheme.copyWith(
        // 弹层底色跟随原主题，保持不透明；只保留玻璃描边。
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(color: borderColor, width: 0.8),
        ),
      ),
      popupMenuTheme: base.popupMenuTheme.copyWith(
        // 弹出菜单同样用原主题的表面色，而不是玻璃染色。
        color: base.colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: borderColor, width: 0.8),
        ),
      ),
      dividerTheme: base.dividerTheme.copyWith(
        // 玻璃页面里分隔线再淡一档，避免和描边抢线条。
        color: scheme.outlineVariant.withValues(alpha: 0.28),
      ),
    );
  }

  /// 当前外观开关组合对应的（浅色, 深色）主题对。
  ///
  /// 优先级从高到低：液体玻璃 > 雪（雪 2.0 配色）> 月光主题 >
  /// 雪（原冰蓝配色）> 基础。把这条优先级收在这里，`lib/app.dart`
  /// 就不必维护两串一模一样的三元表达式。
  static ({ThemeData light, ThemeData dark}) resolve({
    required bool glass,
    required bool snow,
    required bool snow2Palette,
    required bool moonlight,
  }) {
    if (glass) return (light: glassLight(), dark: glassDark());
    if (snow && snow2Palette) {
      return (light: snow2Light(), dark: snow2Dark());
    }
    if (moonlight) {
      return (light: moonlightLight(), dark: moonlightDark());
    }
    if (snow) return (light: snowLight(), dark: snowDark());
    return (light: light(), dark: dark());
  }

  /// 取缓存的基础主题；变体主题都以它为底再 copyWith。
  static ThemeData _build(Brightness brightness) =>
      brightness == Brightness.dark ? _darkBase : _lightBase;

  /// 基础主题：浅色 / 深色共用同一套结构，只按 [brightness] 换颜色。
  static ThemeData _buildBase(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
      // 表面色手工指定：照片墙要中性底，种子派生出的表面会偏蓝紫，
      // 让照片看着「发冷」。
      surface: isDark ? const Color(0xFF15181F) : Colors.white,
    );
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
    );

    return base.copyWith(
      scaffoldBackgroundColor: isDark ? darkBackground : lightBackground,
      // M3 的粒子水波：比默认水波更轻，长按相册格子时不刺眼、也更快消失。
      splashFactory: InkSparkle.splashFactory,
      appBarTheme: AppBarTheme(
        // 全透明：让氛围层（雪 / 月光）透到标题栏后面，做沉浸式。
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        // 内容滚到 AppBar 下方时也不加深：否则会和氛围层的雾叠成脏边。
        scrolledUnderElevation: 0,
        centerTitle: false,
        // 状态栏 / 导航栏也透明，图标亮度跟随深浅色，保证在照片上也看得清。
        systemOverlayStyle:
            (isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                .copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                  systemNavigationBarIconBrightness: isDark
                      ? Brightness.light
                      : Brightness.dark,
                ),
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          // -0.2 的负字距：中文大标题收紧一点更精神，松开会显得散。
          letterSpacing: -0.2,
          color: scheme.onSurface,
        ),
        iconTheme: IconThemeData(color: scheme.onSurface),
      ),
      cardTheme: CardThemeData(
        // elevation 0 + 圆角 20：靠留白与底色分层而不是阴影，
        // 滚动时也不会在卡片间闪出灰色投影。
        elevation: 0,
        color: isDark ? const Color(0xFF191D25) : Colors.white,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      chipTheme: base.chipTheme.copyWith(
        side: BorderSide.none,
        // 未选中用 55% 的容器色，选中用 14% 的主色：靠色相区分而不是描边。
        backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        selectedColor: scheme.primary.withValues(alpha: 0.14),
        labelStyle: base.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
        ),
        // 圆角 30 约等于胶囊：筛选标签看起来像可点的药丸。
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          // 水平 22 / 垂直 14：手指点得准，又不至于把按钮撑成一条横幅。
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          // 文字按钮圆角比实心按钮小（12）：视觉重量更轻。
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        // 输入框平时是一块浅底色块（45% 容器色），聚焦才浮出主色描边。
        fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 16,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          // 1.5px 主色：比默认 2px 细，聚焦提示足够但不跳。
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        // floating：提示浮在内容之上，不占满整行，也不顶起底部导航。
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isDark ? const Color(0xFF171B22) : Colors.white,
        surfaceTintColor: Colors.transparent,
        // 只有顶部两个角圆（26）：从底部升起的面板像一张抽出来的卡片。
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: isDark ? const Color(0xFF191D25) : Colors.white,
        surfaceTintColor: Colors.transparent,
        // 对话框四角都圆 26，和底部面板保持同一套圆角语言。
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        // 弹出菜单 16：比对话框小一号，符合它的层级。
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      dividerTheme: DividerThemeData(
        // 0.6px + 40% 透明：分隔线看得见但不成为一条硬边。
        color: scheme.outlineVariant.withValues(alpha: 0.4),
        thickness: 0.6,
      ),
    );
  }
}
