import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/widgets/sliding_nav.dart';

/// 取底部导航里唯一那个滑块的位置 / 尺寸。拖拽时它每帧更新，
/// 平时则由 AnimatedPositioned 走 320ms 的普通切页补间。
AnimatedPositioned _slider(WidgetTester tester) {
  return tester.widget<AnimatedPositioned>(
    find.descendant(
      of: find.byType(SlidingNavBar),
      matching: find.byType(AnimatedPositioned),
    ),
  );
}

/// 一次大跨度 pump 只产生一帧，而弹簧按帧积分并限制最大步长；
/// 想验证「停手后尾巴追上」就必须像真机一样逐帧推进。
Future<void> _pumpFrames(
  WidgetTester tester,
  Duration duration, {
  Duration frame = const Duration(milliseconds: 16),
}) async {
  var remaining = duration;
  while (remaining > Duration.zero) {
    final step = remaining > frame ? frame : remaining;
    await tester.pump(step);
    remaining -= step;
  }
}

void main() {
  testWidgets('长按当前图标进入毛虫拖拽，松手按最近图标落页', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    var index = 0;
    final selections = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return Align(
                alignment: Alignment.bottomCenter,
                child: SlidingNavBar(
                  index: index,
                  onSelected: (next) {
                    selections.add(next);
                    setState(() => index = next);
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    final icons = find.byType(Icon);
    final start = tester.getCenter(icons.at(0));
    final other = tester.getCenter(icons.at(1));
    // 400 宽居中、胶囊 220 宽：页签中心分别在 145 / 255。
    expect(start.dx, closeTo(145, 0.5));
    expect(other.dx, closeTo(255, 0.5));

    final gesture = await tester.startGesture(start);
    // 300ms 是长按门槛；到 310ms 时识别器开始缩，200ms 后缩到位。
    await tester.pump(const Duration(milliseconds: 310));
    await tester.pump(const Duration(milliseconds: 200));

    var slider = _slider(tester);
    expect(slider.width, closeTo(44, 0.5));
    expect(slider.height, closeTo(30, 0.5));
    expect(index, 0);

    // 快速甩向另一个图标：头端先到，尾端被拉在后面，身体变长变扁。
    await gesture.moveTo(Offset(other.dx + 20, start.dy));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    slider = _slider(tester);
    expect(slider.width, greaterThan(50));
    expect(slider.height, lessThan(30));

    // 手指停住，尾端在弹簧作用下慢慢追上，恢复缩小后的基准尺寸。
    await _pumpFrames(tester, const Duration(milliseconds: 320));
    slider = _slider(tester);
    expect(slider.width, closeTo(44, 1));

    // 松手：身体中心离第二个图标更近，应该进入相册页并把滑块落过去。
    await gesture.up();
    await tester.pump();
    expect(index, 1);
    expect(selections, [1]);

    await tester.pumpAndSettle();
    slider = _slider(tester);
    expect(slider.width, 58);
    expect(slider.height, 38);
    expect(slider.left, 134.5);
    expect(slider.top, 8);
  });

  testWidgets('按住另一个图标不会触发拖拽，抬起仍按普通点击切页', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    var index = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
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
    final gesture = await tester.startGesture(tester.getCenter(icons.at(1)));
    await tester.pump(const Duration(milliseconds: 520));

    // 非当前页签没有进入长按拖拽：滑块保持正常尺寸，页面也还没切。
    var slider = _slider(tester);
    expect(slider.width, 58);
    expect(slider.height, 38);
    expect(index, 0);

    // 松开后只是一个按久了的普通点击，照常切到第二个页签。
    await gesture.up();
    await tester.pump();
    expect(index, 1);
    await tester.pumpAndSettle();
    slider = _slider(tester);
    expect(slider.width, 58);
    expect(slider.left, 134.5);
  });

  testWidgets('拖拽被系统取消时回到当前页，不误切页', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    var index = 0;
    final selections = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return Align(
                alignment: Alignment.bottomCenter,
                child: SlidingNavBar(
                  index: index,
                  onSelected: (next) {
                    selections.add(next);
                    setState(() => index = next);
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    final icons = find.byType(Icon);
    final start = tester.getCenter(icons.at(0));
    final other = tester.getCenter(icons.at(1));
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 310));
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.moveTo(Offset(other.dx + 20, start.dy));
    await tester.pump(const Duration(milliseconds: 300));

    await gesture.cancel();
    await tester.pumpAndSettle();

    expect(index, 0);
    expect(selections, isEmpty);
    final slider = _slider(tester);
    expect(slider.width, 58);
    expect(slider.height, 38);
    expect(slider.left, 25.5);
  });
}
