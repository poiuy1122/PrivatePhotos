import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/utils/pinch_columns.dart';

/// 双指间距从 100 捏到 50（两侧各收一半），按正常换算会想放大列数。
void _pinchIn(PinchColumnGesture gesture) {
  gesture.down(const PointerDownEvent(pointer: 1, position: Offset(100, 0)));
  gesture.down(const PointerDownEvent(pointer: 2, position: Offset(200, 0)));
  gesture.move(const PointerMoveEvent(pointer: 2, position: Offset(150, 0)));
}

void _lift(PinchColumnGesture gesture) {
  gesture.up(const PointerUpEvent(pointer: 2));
  gesture.up(const PointerUpEvent(pointer: 1));
}

void main() {
  testWidgets('编辑 / 移动模式下捏合上限锁在 6 列', (tester) async {
    var columns = 6;
    final applied = <int>[];
    final gesture = PinchColumnGesture(
      current: () => columns,
      apply: (value) {
        applied.add(value);
        columns = value;
      },
      min: 2,
      max: 16,
      // 页面在编辑 / 移动模式期间返回 6
      maxOverride: () => 6,
    );

    _pinchIn(gesture);
    // 换算结果被夹回 6，与当前列数相同，不会写入更大的值。
    expect(columns, 6);
    expect(applied, isEmpty);

    _lift(gesture);
    // 让捏合锁的 250ms 释放计时器跑完，避免影响后续测试。
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('未进入编辑 / 移动模式时仍按 2~16 列换算', (tester) async {
    var columns = 6;
    final applied = <int>[];
    final gesture = PinchColumnGesture(
      current: () => columns,
      apply: (value) {
        applied.add(value);
        columns = value;
      },
      min: 2,
      max: 16,
      maxOverride: () => 16,
    );

    _pinchIn(gesture);
    expect(columns, 16);
    expect(applied, <int>[16]);

    _lift(gesture);
    await tester.pump(const Duration(milliseconds: 300));
  });
}
