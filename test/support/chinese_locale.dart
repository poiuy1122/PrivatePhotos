// 测试辅助：把模拟平台语言固定为中文。
//
// 语言默认跟随系统，而 flutter_test 的默认系统语言是 en_US；pump MyApp
// 的既有用例都断言中文首页/设置文案。产品行为本身没有改变：真实设备上
// 系统是英文就显示英文。只有需要「整棵 MyApp + 中文断言」的测试才调用
// 这里；直接 pump 单个页面的测试不需要，AppStrings.of 找不到作用域时
// 本来就回退中文。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 让当前 testWidgets 里的 MyApp 按中文渲染，结束后自动恢复。
void useChineseTestLocale(WidgetTester tester) {
  tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
  tester.platformDispatcher.localesTestValue = const <Locale>[
    Locale('zh', 'CN'),
  ];
  addTearDown(() {
    tester.platformDispatcher.clearLocaleTestValue();
    tester.platformDispatcher.clearLocalesTestValue();
  });
}
