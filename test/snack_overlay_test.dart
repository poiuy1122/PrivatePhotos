// 覆盖式轻提示：连续两条同屏出现，不排队；各自按自己的时长消失。
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/widgets/snack.dart';

Widget _app() {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton(
                onPressed: () => showGallerySnack(
                  context,
                  '短提示',
                  duration: const Duration(milliseconds: 800),
                ),
                child: const Text('短'),
              ),
              FilledButton(
                onPressed: () => showGallerySnack(
                  context,
                  '长提示',
                  duration: const Duration(seconds: 3),
                ),
                child: const Text('长'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 叠满用的入口：5 条按钮各自弹一条长提示，方便观察溢出行为。
Widget _overflowApp() {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 1; i <= 5; i++)
                FilledButton(
                  onPressed: () => showGallerySnack(
                    context,
                    '提示$i',
                    duration: const Duration(seconds: 10),
                  ),
                  child: Text('弹$i'),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 取某条提示卡片当前的不透明度（AnimatedOpacity 的 FadeTransition）。
double _opacityOf(WidgetTester tester, String message) {
  final fade = tester.widget<FadeTransition>(
    find
        .ancestor(of: find.text(message), matching: find.byType(FadeTransition))
        .first,
  );
  return fade.opacity.value;
}

/// 一条先到期、三条长提示；用于验证退场中的提示不占名额。
Widget _timedApp() {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton(
                onPressed: () => showGallerySnack(
                  context,
                  '先到提示',
                  duration: const Duration(milliseconds: 800),
                ),
                child: const Text('先到'),
              ),
              for (var i = 2; i <= 4; i++)
                FilledButton(
                  onPressed: () => showGallerySnack(
                    context,
                    '后到$i',
                    duration: const Duration(seconds: 10),
                  ),
                  child: Text('弹$i'),
                ),
              FilledButton(
                onPressed: () => showGallerySnack(
                  context,
                  '新提示',
                  duration: const Duration(seconds: 10),
                ),
                child: const Text('新'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('连续两条轻提示同屏显示，不排队', (tester) async {
    await tester.pumpWidget(_app());
    await tester.tap(find.text('短'));
    await tester.pump();
    await tester.tap(find.text('长'));
    await tester.pump();
    // 等出场与重新排层的隐式动画走完再量位置。
    await tester.pump(const Duration(milliseconds: 300));

    // 新提示出现时旧提示还留在屏幕上（覆盖式），而不是等旧的播完。
    expect(find.text('短提示'), findsOneWidget);
    expect(find.text('长提示'), findsOneWidget);
    // 旧提示向上错开一层，只从新提示后面露出边缘。
    expect(
      tester.getCenter(find.text('短提示')).dy,
      lessThan(tester.getCenter(find.text('长提示')).dy),
    );

    // 走完计时器与退场动画，避免测试结束时留下挂起的 Timer。
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('每条提示独立计时：先到期的先消失', (tester) async {
    await tester.pumpWidget(_app());
    await tester.tap(find.text('短'));
    await tester.pump();
    await tester.tap(find.text('长'));
    await tester.pump();

    // 短的 800ms 到期，退场动画 220ms；长的 3s 还没到。
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('短提示'), findsNothing);
    expect(find.text('长提示'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('长提示'), findsNothing);
  });

  testWidgets('一条到期移除后，剩余提示留在原位、不闪回入场状态', (tester) async {
    await tester.pumpWidget(_app());
    await tester.tap(find.text('短'));
    await tester.pump();
    await tester.tap(find.text('长'));
    await tester.pump();
    // 走完入场与重排动画；此时短的 800ms 计时还没到。
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 240));

    final settledY = tester.getCenter(find.text('长提示')).dy;
    expect(_opacityOf(tester, '长提示'), 1.0);

    // 逐帧走过短的到期（800ms）、退场（220ms）与移除：长提示全程
    // 保持在同一位置、不透明度 1。此前 Stack 直接子节点没有 key，
    // 短的从列表头部移除后，长的被当作另一张卡重建，会瞬间掉到
    // 入场前的透明下移状态，再花 220ms 浮回原位。
    for (var frame = 0; frame < 80; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('长提示'), findsOneWidget);
      expect(
        tester.getCenter(find.text('长提示')).dy,
        moreOrLessEquals(settledY, epsilon: 0.01),
      );
      expect(_opacityOf(tester, '长提示'), 1.0);
    }
    expect(find.text('短提示'), findsNothing);

    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
  });

  testWidgets('叠满 4 条后再来一条：最旧一条上飘淡出，不瞬间消失', (tester) async {
    await tester.pumpWidget(_overflowApp());
    for (var i = 1; i <= 4; i++) {
      await tester.tap(find.text('弹$i'));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 300));

    final oldestY = tester.getCenter(find.text('提示1')).dy;

    await tester.tap(find.text('弹5'));
    await tester.pump();

    // 溢出不是把最旧一条从树里直接删掉：它从原位开始淡出、上飘。
    expect(find.text('提示1'), findsOneWidget);
    expect(find.text('提示5'), findsOneWidget);
    expect(tester.getCenter(find.text('提示1')).dy, closeTo(oldestY, 0.5));
    expect(_opacityOf(tester, '提示1'), 1.0);

    // 上飘期间位置变小（向上），同时淡出。
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.getCenter(find.text('提示1')).dy, lessThan(oldestY));
    expect(_opacityOf(tester, '提示1'), lessThan(1.0));

    // 退场动画结束后才移除，屏幕上保持 4 条。
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('提示1'), findsNothing);
    expect(find.text('提示2'), findsOneWidget);
    expect(find.text('提示3'), findsOneWidget);
    expect(find.text('提示4'), findsOneWidget);
    expect(find.text('提示5'), findsOneWidget);

    // 最旧一条从列表头部移除后，其余卡片只是整体前移一位；State 必须
    // 跟着条目走（Stack 的直接子节点带 key），不能在这里闪回「未显示」
    // 的透明下移状态再重新入场。
    final settled = <String, double>{
      for (final message in ['提示2', '提示3', '提示4'])
        message: tester.getCenter(find.text(message)).dy,
    };
    for (final message in settled.keys) {
      expect(_opacityOf(tester, message), 1.0);
    }
    await tester.pump(const Duration(milliseconds: 200));
    for (final message in settled.keys) {
      expect(
        tester.getCenter(find.text(message)).dy,
        moreOrLessEquals(settled[message]!, epsilon: 0.01),
      );
      expect(_opacityOf(tester, message), 1.0);
    }
    expect(_opacityOf(tester, '提示5'), 1.0);

    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
  });

  testWidgets('退场中的提示不占叠层名额', (tester) async {
    await tester.pumpWidget(_timedApp());
    await tester.tap(find.text('先到'));
    await tester.pump();
    for (var i = 2; i <= 4; i++) {
      await tester.tap(find.text('弹$i'));
      await tester.pump();
    }
    // 让最后一条的入场动画真正开始并走完（pump() 本身不推进假时钟，
    // 所有点击都发生在 0ms，最后一条的入场动画要等下一帧才启动）。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    await tester.pump(const Duration(milliseconds: 660));

    // 先到提示的 800ms 计时器已到，正在退场（退场动画 220ms）。
    await tester.tap(find.text('新'));
    await tester.pump();

    // 新提示只占还在计时的那 3 个名额：正在淡出的先到提示不会被
    // 立刻删掉，而是继续走完自己的退场动画。
    expect(find.text('先到提示'), findsOneWidget);
    expect(find.text('新提示'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('先到提示'), findsNothing);
    expect(find.text('后到2'), findsOneWidget);
    expect(find.text('后到3'), findsOneWidget);
    expect(find.text('后到4'), findsOneWidget);
    expect(find.text('新提示'), findsOneWidget);
    // 先到提示被移除时同样不能让后面几条闪回入场状态。
    for (final message in ['后到2', '后到3', '后到4']) {
      expect(_opacityOf(tester, message), 1.0);
    }

    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
  });
}
