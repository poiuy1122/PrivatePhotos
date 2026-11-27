// 项目束飞行卡的回归测试：
// 1. 落位动画结束时，副图矩形与 bundle_stage 竖向流的位置完全一致；
// 2. 起飞时副图完全藏在封面后（比封面高的副图也一样）；
// 3. 副图按 animation.value 正向展开：25% 只滑出一小截，75% 接近落位。
//    如果误把 pop 的 1 - value 用在两端，25% 就会几乎完全展开。
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/widgets/viewer/bundle_flight.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 1×1 透明 PNG：测试只关心布局，不需要真实像素。
  final pngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
  );

  late Directory directory;
  late File cover;
  late File one;
  late File two;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('bundle_flight_');
    File write(String name) =>
        File('${directory.path}/$name')..writeAsBytesSync(pngBytes);
    cover = write('cover.png');
    one = write('one.png');
    two = write('two.png');
  });

  tearDown(() {
    try {
      directory.deleteSync(recursive: true);
    } catch (_) {
      // Windows 上文件偶尔被图片解码线程占用，交给系统清理临时目录。
    }
  });

  // 落位后的封面矩形：400 宽、比例 0.75 的竖图 → 533.33 高。
  const coverHeight = 1600 / 3;

  Widget harness(Animation<double> animation) {
    return MaterialApp(
      home: Center(
        child: SizedBox(
          width: 400,
          height: coverHeight,
          child: BundleFlightShuttle(
            cover: cover,
            followers: <BundleFlightFollower>[
              BundleFlightFollower(file: one, height: 300),
              BundleFlightFollower(file: two, height: 200),
            ],
            screenWidth: 400,
            decodeWidth: 480,
            animation: animation,
          ),
        ),
      ),
    );
  }

  Rect followerRect(WidgetTester tester, int index) {
    return tester.getRect(
      find.byKey(ValueKey<String>('bundle-flight-follower-$index')),
    );
  }

  testWidgets('落位时副图与竖向流位置重合', (tester) async {
    final controller = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(milliseconds: 320),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(harness(controller));
    controller.value = 1;
    await tester.pump();

    final stage = tester.getRect(find.byType(BundleFlightShuttle));
    final first = followerRect(tester, 0);
    final second = followerRect(tester, 1);
    // 第一张紧接封面底部，第二张紧接第一张；x / 宽度与竖向流一致。
    expect(first.left, closeTo(stage.left, 0.01));
    expect(first.top, closeTo(stage.top + coverHeight, 0.01));
    expect(first.width, closeTo(400, 0.01));
    expect(first.height, closeTo(300, 0.01));
    expect(second.top, closeTo(first.bottom, 0.01));
    expect(second.height, closeTo(200, 0.01));
  });

  testWidgets('起飞时副图完全藏在封面后', (tester) async {
    final controller = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(milliseconds: 320),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(harness(controller));
    controller.value = 0;
    await tester.pump();

    final stage = tester.getRect(find.byType(BundleFlightShuttle));
    for (var i = 0; i < 2; i++) {
      final rect = followerRect(tester, i);
      // 整张都在封面矩形内，任何一边都不会先露出来。
      expect(rect.top, greaterThanOrEqualTo(stage.top - 0.01));
      expect(rect.bottom, closeTo(stage.bottom, 0.01));
    }
  });

  testWidgets('副图按 animation.value 正向展开', (tester) async {
    final controller = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(milliseconds: 320),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(harness(controller));

    // 25%：spread 约 0.38，第一张只滑出约 114px。
    controller.value = 0.25;
    await tester.pump();
    final stage = tester.getRect(find.byType(BundleFlightShuttle));
    final early = followerRect(tester, 0);
    expect(early.bottom, greaterThan(stage.bottom + 50));
    expect(early.bottom, lessThan(stage.bottom + 200));

    // 75%：spread 约 0.98，已经接近落位的 300px。
    controller.value = 0.75;
    await tester.pump();
    final late = followerRect(tester, 0);
    expect(late.bottom, greaterThan(stage.bottom + 250));
    expect(late.bottom, lessThan(stage.bottom + 310));
  });

  testWidgets('比封面高的副图起飞时也不会探出封面', (tester) async {
    final controller = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(milliseconds: 320),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 400,
            height: coverHeight,
            child: BundleFlightShuttle(
              cover: cover,
              followers: <BundleFlightFollower>[
                // 700 > 封面高 533：起始阶段必须压进封面里。
                BundleFlightFollower(file: one, height: 700),
              ],
              screenWidth: 400,
              decodeWidth: 480,
              animation: controller,
            ),
          ),
        ),
      ),
    );
    controller.value = 0;
    await tester.pump();

    final stage = tester.getRect(find.byType(BundleFlightShuttle));
    final hidden = followerRect(tester, 0);
    expect(hidden.top, greaterThanOrEqualTo(stage.top - 0.01));
    expect(hidden.bottom, closeTo(stage.bottom, 0.01));

    // 落位时恢复真实高度，紧接封面底部。
    controller.value = 1;
    await tester.pump();
    final landed = followerRect(tester, 0);
    expect(landed.top, closeTo(stage.top + coverHeight, 0.01));
    expect(landed.height, closeTo(700, 0.01));
  });
}
