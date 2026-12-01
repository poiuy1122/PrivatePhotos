// ScrollRail 的命中测试：隐藏态不接收手势，出现后才可拖动。
//
// 页面里滑动条浮在列表右缘：若隐藏时仍收手势，手指在右缘正常滑动会被
// 当成拖滑块，列表直接跳位置。这里用「左侧列表 + 右缘滑动条」的布局，
// 验证隐藏时不响应、可见时能拖动。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:privatephotos/widgets/scroll_rail.dart';

void main() {
  Widget harness(ScrollController controller) {
    return MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 300,
              child: ListView.builder(
                controller: controller,
                itemCount: 200,
                itemBuilder: (context, index) =>
                    const SizedBox(height: 50, child: Card()),
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              child: ScrollRail(controller: controller, labelAt: (_) => 'L'),
            ),
          ],
        ),
      ),
    );
  }

  /// 滑动条内部各层 AnimatedOpacity 的最大目标透明度：
  /// 0 表示整体隐藏，1 表示滑块已出现。
  double railOpacity(WidgetTester tester) {
    final layers = tester.widgetList<AnimatedOpacity>(
      find.descendant(
        of: find.byType(ScrollRail),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    return layers
        .map((layer) => layer.opacity)
        .reduce((a, b) => a > b ? a : b);
  }

  testWidgets('隐藏时右缘拖动不触发滑动条', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(harness(controller));
    await tester.pump();
    expect(controller.offset, 0);
    expect(railOpacity(tester), 0);

    // 按在滑动条的 26px 命中区中心往下拖：隐藏态应整层忽略手势，
    // 列表位置保持不变。
    final center = tester.getCenter(find.byType(ScrollRail));
    await tester.dragFrom(center, const Offset(0, 120));
    await tester.pump();

    expect(controller.offset, 0);
    expect(railOpacity(tester), 0);
  });

  testWidgets('出现后的滑动条可以拖动定位', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(harness(controller));
    await tester.pump();

    // 程序滚动列表会唤出滑动条（与真实页面里的滚动一致）
    controller.jumpTo(1000);
    await tester.pump();
    expect(railOpacity(tester), 1);

    final before = controller.offset;
    final center = tester.getCenter(find.byType(ScrollRail));
    await tester.dragFrom(center, const Offset(0, 100));
    await tester.pump();

    expect(controller.offset, greaterThan(before));

    // 冲掉拖动结束后 1.2 秒的淡出计时器，避免测试结束时仍有挂起 Timer。
    await tester.pump(const Duration(milliseconds: 1300));
  });
}
