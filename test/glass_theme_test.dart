import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/theme/app_theme.dart';
import 'package:untitledflutterprogram/theme/glass/liquid_backdrop.dart';
import 'package:untitledflutterprogram/theme/glass/glass_motion.dart';
import 'package:untitledflutterprogram/theme/glass/glass_tokens.dart';
import 'package:untitledflutterprogram/widgets/glass_surface.dart';
import 'package:untitledflutterprogram/widgets/sliding_nav.dart';

void main() {
  test('玻璃主题沿用原主题的面板与功能图标颜色', () {
    final pairs = <({ThemeData glass, ThemeData base})>[
      (glass: AppTheme.glassLight(), base: AppTheme.light()),
      (glass: AppTheme.glassDark(), base: AppTheme.dark()),
    ];
    for (final pair in pairs) {
      // 玻璃主题仍然带着自己的冷色令牌，只是不再覆盖面板与图标颜色。
      expect(pair.glass.extension<GlassTokens>(), isNotNull);
      expect(
        pair.glass.appBarTheme.iconTheme?.color,
        pair.base.appBarTheme.iconTheme?.color,
      );
      expect(pair.glass.appBarTheme.iconTheme?.shadows, isNull);
      // 标题也只沿用原主题的文字效果：不再额外加同色光晕 / 阴影。
      expect(pair.glass.appBarTheme.titleTextStyle?.shadows, isNull);
      expect(pair.glass.cardTheme.color, pair.base.cardTheme.color);
      expect(
        pair.glass.chipTheme.backgroundColor,
        pair.base.chipTheme.backgroundColor,
      );
      expect(
        pair.glass.chipTheme.selectedColor,
        pair.base.chipTheme.selectedColor,
      );
      expect(
        pair.glass.inputDecorationTheme.fillColor,
        pair.base.inputDecorationTheme.fillColor,
      );
      expect(
        pair.glass.bottomSheetTheme.backgroundColor,
        pair.base.bottomSheetTheme.backgroundColor,
      );
      expect(
        pair.glass.dialogTheme.backgroundColor,
        pair.base.dialogTheme.backgroundColor,
      );
      expect(
        pair.glass.snackBarTheme.backgroundColor,
        pair.base.colorScheme.inverseSurface,
      );
      expect(pair.glass.popupMenuTheme.color, pair.base.colorScheme.surface);
    }
  });

  testWidgets('玻璃主题下普通面板使用半透明容器色', (tester) async {
    final theme = AppTheme.glassLight();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(
          body: Center(
            child: SizedBox(
              width: 260,
              height: 100,
              child: GlassSurface(child: SizedBox.expand()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final boxes = tester.widgetList<ColoredBox>(
      find.descendant(
        of: find.byType(GlassSurface),
        matching: find.byType(ColoredBox),
      ),
    );
    final base = theme.colorScheme.surfaceContainerHighest;
    final tint = base.withValues(alpha: base.a * GlassSurface.panelTintOpacity);
    // 极光要能从面板后透出来：底色不再是 100% 不透明。
    expect(tint.a, lessThan(1.0));
    expect(boxes.any((box) => box.color == tint), isTrue);
  });

  testWidgets('玻璃主题下传入 fallbackColor 的普通面板同样半透明', (tester) async {
    final theme = AppTheme.glassLight();
    final fallback = theme.colorScheme.surfaceContainerHigh;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 260,
              height: 100,
              child: GlassSurface(
                fallbackColor: fallback,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final boxes = tester.widgetList<ColoredBox>(
      find.descendant(
        of: find.byType(GlassSurface),
        matching: find.byType(ColoredBox),
      ),
    );
    final tint = fallback.withValues(
      alpha: fallback.a * GlassSurface.panelTintOpacity,
    );
    expect(tint.a, lessThan(1.0));
    expect(boxes.any((box) => box.color == tint), isTrue);
    // 不再模糊：普通面板仍只有配色与描线。
    expect(
      find.descendant(
        of: find.byType(GlassSurface),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
  });

  testWidgets('玻璃主题下导航图标的颜色渐变与玻璃胶囊都保留', (tester) async {
    var index = 0;
    late StateSetter setIndex;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.glassLight(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              setIndex = setState;
              return Align(
                alignment: Alignment.bottomCenter,
                child: SlidingNavBar(
                  index: index,
                  onSelected: (next) => setState(() => index = next),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    final icons = find.byType(Icon);
    expect(icons, findsNWidgets(2));
    final startFirst = tester.widget<Icon>(icons.at(0)).color;
    final startSecond = tester.widget<Icon>(icons.at(1)).color;

    // 导航栏本身仍是完整玻璃：半透明导航染色 + 上方镜像反射。
    // 阴影、中央棱镜透镜与静态受光已按需求移除，只剩模糊、折射、倒影、
    // 流光与渐变描边。
    final surface = tester.widget<GlassSurface>(find.byType(GlassSurface));
    expect(surface.tint, GlassTokens.light().navTint);
    expect(surface.mirrorAbove, isTrue);
    // 完整液态玻璃保留背景模糊滤镜；普通面板不会再有这一层。
    expect(
      find.descendant(
        of: find.byType(GlassSurface),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );

    setIndex(() => index = 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    // 两个图标都处在颜色渐变中：既不在起点也不在终点。
    final midFirst = tester.widget<Icon>(icons.at(0)).color;
    final midSecond = tester.widget<Icon>(icons.at(1)).color;
    expect(midFirst, isNot(startFirst));
    expect(midFirst, isNot(startSecond));
    expect(midSecond, isNot(startSecond));
    expect(midSecond, isNot(startFirst));

    // 图标颜色动画是 480ms：走到 340ms 时仍在中途，不会像 320ms 那样
    // 已经落定。
    final scheme = AppTheme.glassLight().colorScheme;
    await tester.pump(const Duration(milliseconds: 220));
    expect(
      tester.widget<Icon>(icons.at(0)).color,
      isNot(scheme.onSurfaceVariant),
    );
    expect(tester.widget<Icon>(icons.at(1)).color, isNot(Colors.white));

    // 补间走完后，选中图标停在默认主题的白色（浅色模式），另一个回到
    // 未选中色；玻璃主题不再使用主色。
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<Icon>(icons.at(0)).color, scheme.onSurfaceVariant);
    expect(tester.widget<Icon>(icons.at(1)).color, Colors.white);
  });

  testWidgets('玻璃深色主题导航图标同样使用默认主题的近黑色渐变', (tester) async {
    var index = 0;
    late StateSetter setIndex;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.glassDark(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              setIndex = setState;
              return Align(
                alignment: Alignment.bottomCenter,
                child: SlidingNavBar(
                  index: index,
                  onSelected: (next) => setState(() => index = next),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    const inkColor = Color(0xFF111318);
    final scheme = AppTheme.glassDark().colorScheme;
    final icons = find.byType(Icon);
    expect(tester.widget<Icon>(icons.at(0)).color, inkColor);
    expect(tester.widget<Icon>(icons.at(1)).color, scheme.onSurfaceVariant);

    setIndex(() => index = 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    // 中途两个图标都在渐变：既不是起点色也不是终点色。
    expect(tester.widget<Icon>(icons.at(0)).color, isNot(inkColor));
    expect(
      tester.widget<Icon>(icons.at(1)).color,
      isNot(scheme.onSurfaceVariant),
    );

    // 480ms 的图标动画：340ms 时仍在渐变，540ms 时才完全落定。
    await tester.pump(const Duration(milliseconds: 220));
    expect(
      tester.widget<Icon>(icons.at(0)).color,
      isNot(scheme.onSurfaceVariant),
    );
    expect(tester.widget<Icon>(icons.at(1)).color, isNot(inkColor));

    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<Icon>(icons.at(0)).color, scheme.onSurfaceVariant);
    expect(tester.widget<Icon>(icons.at(1)).color, inkColor);
  });

  test('玻璃令牌可在明暗之间插值', () {
    final light = GlassTokens.light();
    final dark = GlassTokens.dark();

    final middle = light.lerp(dark, 0.5);

    expect(middle.tint, isNot(light.tint));
    expect(middle.tint, isNot(dark.tint));
    expect(middle.blurSigma, (light.blurSigma + dark.blurSigma) / 2);
    expect(middle.dark, dark.dark);
    // 折射与导航染色也随主题插值，明暗各有一套参数。
    expect(
      middle.refractStrength,
      (light.refractStrength + dark.refractStrength) / 2,
    );
    expect(middle.navTint, isNot(light.navTint));
    expect(middle.navTint, isNot(dark.navTint));
  });

  testWidgets('极光背景静态出画；非玻璃主题下不绘制', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        themeAnimationDuration: Duration.zero,
        theme: AppTheme.glassLight(),
        home: const Scaffold(body: LiquidBackdrop()),
      ),
    );
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(LiquidBackdrop),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    // 静态构图不建计时器：多等几秒也不应有持续重绘或 pending Timer。
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MaterialApp(
        themeAnimationDuration: Duration.zero,
        theme: AppTheme.light(),
        home: const Scaffold(body: LiquidBackdrop()),
      ),
    );
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(LiquidBackdrop),
        matching: find.byType(CustomPaint),
      ),
      findsNothing,
    );
  });

  testWidgets('关闭动画时不创建共享 Ticker', (tester) async {
    Animation<double>? phase;
    await tester.pumpWidget(
      MaterialApp(
        home: GlassMotionScope(
          enabled: false,
          child: Builder(
            builder: (context) {
              phase = GlassMotion.maybeOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    expect(phase, isNull);
  });

  testWidgets('开启玻璃主题时创建共享流光相位', (tester) async {
    Animation<double>? phase;
    await tester.pumpWidget(
      MaterialApp(
        home: GlassMotionScope(
          enabled: true,
          child: Builder(
            builder: (context) {
              phase = GlassMotion.maybeOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    expect(phase, isNotNull);
    // 换成空树，释放 AnimationController，避免测试结束时 Ticker 仍挂着。
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('普通玻璃面板只保留配色与描线，不做模糊或折射', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.glassLight(),
        home: const Scaffold(
          body: Center(
            child: SizedBox(
              width: 260,
              height: 120,
              child: GlassSurface(child: Center(child: Text('玻璃'))),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    // 设置 / 统计页的普通面板只有底色与描边，不再建 BackdropFilter。
    expect(
      find.descendant(
        of: find.byType(GlassSurface),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    expect(find.text('玻璃'), findsOneWidget);
  });

  testWidgets('非玻璃主题下 GlassSurface 退回普通卡片', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(
          body: Center(
            child: SizedBox(
              width: 260,
              height: 120,
              child: GlassSurface(child: Center(child: Text('普通'))),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.text('普通'), findsOneWidget);
  });
}
