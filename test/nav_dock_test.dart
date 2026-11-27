import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/widgets/sliding_nav.dart';

void main() {
  testWidgets('宽屏停靠左下，转回窄屏滑回中间并带轻微回弹', (tester) async {
    // 宽屏判定读 MediaQuery，所以改 view 的物理尺寸而不是 setSurfaceSize：
    // 后者只改布局面，MediaQuery.size 仍停在默认的 800 × 600。
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SlidingNavBar(index: 0, onSelected: (_) {})),
      ),
    );
    await tester.pump();

    final icons = find.byType(Icon);
    expect(icons, findsNWidgets(2));
    final dock = find.descendant(
      of: find.byType(SlidingNavBar),
      matching: find.byType(AnimatedAlign),
    );

    // 800 × 600 是宽屏：目标停靠左下角。胶囊宽 220，左边距 24，
    // 第一个页签图标中心 = 24 + 220 / 4 = 79。
    expect(tester.widget<AnimatedAlign>(dock).alignment, Alignment.centerLeft);
    expect(tester.getCenter(icons.at(0)).dx, closeTo(79, 0.5));

    // 窗口变成 400 × 800：目标回到居中，并且是一段动画而不是瞬移。
    tester.view.physicalSize = const Size(400, 800);
    await tester.pump();
    expect(tester.widget<AnimatedAlign>(dock).alignment, Alignment.center);
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.getCenter(icons.at(0)).dx, lessThan(110));

    // 400 宽居中时图标中心 = (400 - 220) / 2 + 55 = 145。逐帧采样，
    // 确认落点前轻微越过终点再弹回（回弹幅度约 3%，约 2px）。
    var maxX = 0.0;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      maxX = math.max(maxX, tester.getCenter(icons.at(0)).dx);
    }
    final finalX = tester.getCenter(icons.at(0)).dx;
    expect(finalX, closeTo(145, 0.5));
    expect(maxX, greaterThan(finalX + 0.5));

    // 再转回 800 × 600：应该从中间滑向左下，并越过落点一点点再弹回。
    tester.view.physicalSize = const Size(800, 600);
    await tester.pump();
    expect(tester.widget<AnimatedAlign>(dock).alignment, Alignment.centerLeft);
    var minX = double.infinity;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      minX = math.min(minX, tester.getCenter(icons.at(0)).dx);
    }
    final dockedX = tester.getCenter(icons.at(0)).dx;
    expect(dockedX, closeTo(79, 0.5));
    expect(minX, lessThan(dockedX - 0.5));
  });
}
