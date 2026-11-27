// 语言设置：解析规则、索引持久化、以及设置页里的切换流程。
//
// 覆盖三件事：
// 1. AppStrings.resolve 的约定——跟随系统只识别英文，其他语言回落中文；
//    显式选择优先级高于系统语言。
// 2. `language` 键写入 index.json，重新构造仓库后仍能恢复；老索引缺键时
//    默认跟随系统。
// 3. 设置页语言行 → 底部弹层 → 选 English 后整页文案立刻变英文，再切回
//    中文也立即生效；不需要重启应用。
//
// 这个测试自带一个最小 AppStringsScope，而不是 pump MyApp：MyApp 还会
// 初始化 AI 服务与主壳层，和语言逻辑无关；作用域的接法与 app.dart 一致。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:untitledflutterprogram/l10n/l10n.dart';
import 'package:untitledflutterprogram/pages/settings_page.dart';
import 'package:untitledflutterprogram/services/gallery_repository.dart';
import 'package:untitledflutterprogram/theme/no_tooltip_localizations.dart';

/// 只改内存语言的仓库替身。
///
/// testWidgets 的 FakeAsync 里，真实 setLanguage → _persist 的磁盘 I/O
/// 永远不会完成，点击语言项后页面会卡在 await。持久化由上面的真实仓库
/// 用例覆盖；这个替身只负责「改值 + 通知」，让 UI 流程能在 pump 里推进。
class _LanguageRepository extends GalleryRepository {
  _LanguageRepository({required super.baseDirectory});

  AppLanguage _testLanguage = AppLanguage.zh;

  @override
  AppLanguage get language => _testLanguage;

  @override
  Future<void> setLanguage(AppLanguage value) async {
    if (_testLanguage == value) return;
    _testLanguage = value;
    notifyListeners();
  }
}

/// 打开全部氛围参数，让英文滑杆标签也参与布局检查。
class _ExpandedLanguageRepository extends _LanguageRepository {
  _ExpandedLanguageRepository({required super.baseDirectory});

  @override
  bool get snowEnabled => true;

  @override
  bool get moonlightThemeEnabled => true;

  @override
  bool get stormEnabled => true;
}

/// 最小语言宿主：监听仓库 language 字段，重建 AppStringsScope 与 locale。
class _LanguageHarness extends StatelessWidget {
  const _LanguageHarness({required this.repository});

  final GalleryRepository repository;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<GalleryRepository>.value(
      value: repository,
      child: Selector<GalleryRepository, AppLanguage>(
        selector: (_, repo) => repo.language,
        builder: (context, language, _) {
          // 固定系统语言为英文，避免依赖运行测试的机器；
          // 「跟随系统」规则另有独立单元测试覆盖。
          final strings = AppStrings.resolve(language, const Locale('en'));
          // 与 app.dart 相同：数据层/错误兜底页通过 AppStrings.current
          // 取到当前语言。
          AppStrings.install(strings);
          return AppStringsScope(
            strings: strings,
            child: MaterialApp(
              locale: switch (language) {
                AppLanguage.system => null,
                AppLanguage.zh => const Locale('zh'),
                AppLanguage.en => const Locale('en'),
              },
              supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
              // 与 app.dart 一致：material_ui 的默认 MaterialLocalizations
              // 只支持 en，显式 zh 时必须用项目自己的「任意 locale」委托。
              localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                NoTooltipMaterialLocalizationsDelegate(),
                AnyLocaleCupertinoLocalizationsDelegate(),
                DefaultWidgetsLocalizations.delegate,
              ],
              home: const SettingsPage(),
            ),
          );
        },
      ),
    );
  }
}

void main() {
  // 全局 current 是进程级的；每个用例结束后复位，避免影响同文件后续用例。
  tearDown(() => AppStrings.install(const AppStrings.zh()));

  test('跟随系统只把英文当英文，其他语言回落到中文', () {
    expect(
      AppStrings.resolve(AppLanguage.system, const Locale('en', 'US')).isZh,
      isFalse,
    );
    expect(
      AppStrings.resolve(AppLanguage.system, const Locale('zh', 'CN')).isZh,
      isTrue,
    );
    expect(
      AppStrings.resolve(AppLanguage.system, const Locale('ja')).isZh,
      isTrue,
    );
    // 显式选择永远优先于系统语言。
    expect(
      AppStrings.resolve(AppLanguage.en, const Locale('zh')).isZh,
      isFalse,
    );
    expect(AppStrings.resolve(AppLanguage.zh, const Locale('en')).isZh, isTrue);
  });

  test('语言写入索引，重启后恢复；老索引缺键时跟随系统', () async {
    final directory = await Directory.systemTemp.createTemp('language_repo_');
    addTearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    final repository = GalleryRepository(baseDirectory: directory);
    await repository.load();
    // 新仓库没有 language 键：默认跟随系统。
    expect(repository.language, AppLanguage.system);

    await repository.setLanguage(AppLanguage.en);
    expect(repository.language, AppLanguage.en);

    // 重新构造仓库模拟冷启动：值应从 index.json 读回来。
    final reopened = GalleryRepository(baseDirectory: directory);
    await reopened.load();
    expect(reopened.language, AppLanguage.en);
  });

  testWidgets('设置页可在中文和 English 之间即时切换', (tester) async {
    final directory = Directory.systemTemp.createTempSync('language_ui_');
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });

    // 刻意不 load：本用例只验证语言行与文案切换，不需要索引数据；
    // 也避免在 FakeAsync 里等磁盘 I/O。持久化由上面的真实仓库用例覆盖。
    final repository = _LanguageRepository(baseDirectory: directory);
    await tester.pumpWidget(_LanguageHarness(repository: repository));
    await tester.pump();

    // 起始为中文：标题、新分组和语言行都在。
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('通用'), findsOneWidget);
    expect(find.text('语言'), findsOneWidget);

    // 打开弹层，三档选项齐全。这里用固定时长的 pump 而不是
    // pumpAndSettle：弹层 / 轻提示里任何持续动画都不会让用例挂住。
    await tester.tap(find.text('语言'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('跟随系统'), findsWidgets); // 选项 + 可能的行副标题
    // 「跟随系统」下方预览的是系统语言（测试固定英文），不是当前设置
    // 的中文；再加上 English 选项本身，共两处。这里能抓住「预览跟错
    // 当前设置」的回归。
    expect(find.text('English'), findsNWidgets(2));

    // 选 English：弹层关闭，整页文案立即变英文。
    // 「English」现在同时出现在系统预览与选项里，点最后一个（选项行）。
    await tester.tap(find.text('English').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(repository.language, AppLanguage.en);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Base mode'), findsOneWidget);
    // 切换成功会弹一条 4 秒的轻提示；推进到它消失，避免结束时留下定时器。
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 300));

    // 再切回中文：同样立即生效。
    await tester.tap(find.text('Language'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Chinese (中文)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(repository.language, AppLanguage.zh);
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('外观'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('英文设置在 360dp 窄屏下不溢出', (tester) async {
    // 常见窄屏逻辑宽度 360dp；高度调大让所有分组一次布局完。
    tester.view.physicalSize = const Size(360, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final directory = Directory.systemTemp.createTempSync('language_narrow_');
    addTearDown(() {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    });

    final repository = _ExpandedLanguageRepository(baseDirectory: directory);
    await repository.setLanguage(AppLanguage.en);

    await tester.pumpWidget(_LanguageHarness(repository: repository));
    await tester.pump();

    // 英文标签比中文长：分段按钮、滑杆标签列（Crystal speed）与
    // 雷雨按钮一起参与布局；任何 RenderFlex 溢出都会被 takeException 抓到。
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Crystal speed'), findsOneWidget);
    expect(find.text('Thunderstorm'), findsOneWidget);
    expect(find.text('Summon lightning'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
