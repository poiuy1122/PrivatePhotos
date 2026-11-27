import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/pages/easter_egg_page.dart';

void main() {
  testWidgets('彩蛋页只有「彩蛋」两个字，没有任何装饰', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: EasterEggPage()));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('彩蛋'), findsOneWidget);
    // 页面只保留文字，不再有多余的 Text；曾经的小球 key 也不存在了。
    expect(find.byType(Text), findsOneWidget);
    expect(find.byKey(const Key('easter_egg_ball_blue')), findsNothing);
    expect(find.byKey(const Key('easter_egg_ball_golden')), findsNothing);
  });

  testWidgets('「彩蛋」在整块屏幕的几何中心', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: EasterEggPage()));
    await tester.pump(const Duration(milliseconds: 100));

    // 标题栏不占 body 高度：文字中心对齐整块屏幕（而不是标题栏下方）。
    final screen = tester.getSize(find.byType(Scaffold));
    final center = tester.getCenter(find.text('彩蛋'));
    // 水平 +5 是末字字距的视觉补偿，见 EasterEggPage 里的说明。
    expect(center.dx, moreOrLessEquals(screen.width / 2 + 5, epsilon: 0.5));
    expect(center.dy, moreOrLessEquals(screen.height / 2, epsilon: 0.5));
  });

  testWidgets('彩蛋页可以返回上一页', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const EasterEggPage()),
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    // 按固定时长推帧，让路由进场 / 退场动画走完。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(EasterEggPage), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pump();
    // 退场动画结束后，Navigator 还要再推一帧才会把旧页面从树上摘掉；
    // 这里给足 600ms，不依赖具体平台转场的时长。
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.byType(EasterEggPage), findsNothing);
    expect(find.text('打开'), findsOneWidget);
  });
}
