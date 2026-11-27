import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/pages/log_viewer_page.dart';
import 'package:untitledflutterprogram/utils/ui_error_log.dart';

void main() {
  test('ui-error.log 按时间戳解析为会话与异常，堆栈内空行保留', () {
    final text = <String>[
      '2026-11-22 10:00:00.000 --- 应用启动 2026-11-22 10:00:00.000 ---',
      '',
      '2026-11-22 10:01:02.123456 StateError: first line',
      'second line',
      '',
      'stack frame 1',
      'stack frame 2',
      '',
      '2026-11-22 10:02:00.500 --- 应用启动 2026-11-22 10:02:00.500 ---',
      '',
      '2026-11-22 10:03:00.000 RangeError: oops',
      '',
    ].join('\n');

    final entries = parseUiErrorLog(text);
    expect(entries.length, 4);

    expect(entries[0].kind, UiLogKind.session);
    expect(entries[0].timestamp, DateTime(2026, 11, 22, 10));
    expect(entries[0].body, contains('--- 应用启动'));

    expect(entries[1].kind, UiLogKind.error);
    expect(entries[1].timestamp, DateTime(2026, 11, 22, 10, 1, 2, 123, 456));
    expect(
      entries[1].body,
      'StateError: first line\n'
      'second line\n'
      '\n'
      'stack frame 1\n'
      'stack frame 2',
    );
    expect(entries[1].summary, 'StateError: first line');
    // 原始段落保留时间戳前缀，复制单条时不丢时间。
    expect(entries[1].raw, startsWith('2026-11-22 10:01:02.123456 '));

    final sessions = groupUiLogSessions(entries);
    expect(sessions.length, 2);
    expect(sessions.first.errors.single.body, contains('StateError'));
    expect(sessions.last.errors.single.body, contains('RangeError'));
  });

  test('日志开头没有时间戳时不会丢内容，单独成组', () {
    final entries = parseUiErrorLog(
      'top-level garbage\n'
      '2026-11-22 10:00:00.000 --- 应用启动 2026-11-22 10:00:00.000 ---\n',
    );
    expect(entries.length, 2);
    expect(entries.first.kind, UiLogKind.error);
    expect(entries.first.timestamp, isNull);
    expect(entries.first.body, 'top-level garbage');

    final sessions = groupUiLogSessions(entries);
    expect(sessions.length, 2);
    expect(sessions.first.header, isNull);
    expect(sessions.last.header, isNotNull);
  });

  test('clearUiErrorLog 清空文件并返回释放的字节数', () async {
    final directory = await Directory.systemTemp.createTemp('log_clear_');
    final file = File('${directory.path}/ui-error.log');
    await file.writeAsString('2026-11-22 10:00:00.000 boom\n\n');
    final previous = uiErrorLogFile;
    uiErrorLogFile = file;
    addTearDown(() async {
      uiErrorLogFile = previous;
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    final freed = await clearUiErrorLog();
    expect(freed, greaterThan(0));
    expect(await file.length(), 0);
    expect(await clearUiErrorLog(), 0);
  });

  testWidgets('日志查看器按会话展示、可搜索并展开堆栈', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(900, 1800);
    addTearDown(tester.view.reset);

    // testWidgets 默认跑在 fake-async 区里，真实文件 IO 必须放进 runAsync，
    // 否则创建临时文件这一步就会一直等不到回调。
    late Directory directory;
    late File file;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('log_viewer_');
      file = File('${directory.path}/ui-error.log');
      await file.writeAsString(
        <String>[
          '2026-11-22 10:00:00.000 --- 应用启动 2026-11-22 10:00:00.000 ---',
          '',
          '2026-11-22 10:01:00.000 StateError: first failure',
          'stack alpha',
          '',
          '2026-11-22 10:02:00.000 --- 应用启动 2026-11-22 10:02:00.000 ---',
          '',
          '2026-11-22 10:03:00.000 RangeError: second failure',
          'stack beta',
          '',
        ].join('\n'),
      );
    });

    final previous = uiErrorLogFile;
    uiErrorLogFile = file;
    addTearDown(() async {
      uiErrorLogFile = previous;
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    // 先让页面挂上去，再用 runAsync 放行 initState 里的真实文件 IO。
    // 页面依次 await 了 exists / length / lastModified / readAsString，
    // 每次真实 IO 完成后都要 pump 一次，让 fake-async 区里的 continuation
    // 继续跑；所以这里交替「放行真实时间」和「pump」。
    await tester.pumpWidget(const MaterialApp(home: LogViewerPage()));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (find.text('第 1 次启动').evaluate().isNotEmpty) break;
    }

    // 两个会话都在，且最新会话排在上面。
    expect(find.text('第 1 次启动'), findsOneWidget);
    expect(find.text('第 2 次启动'), findsOneWidget);
    final firstY = tester.getTopLeft(find.text('第 1 次启动')).dy;
    final secondY = tester.getTopLeft(find.text('第 2 次启动')).dy;
    expect(secondY, lessThan(firstY));

    expect(find.textContaining('StateError'), findsOneWidget);
    expect(find.textContaining('RangeError'), findsOneWidget);

    // 搜索只留下命中的异常。
    await tester.enterText(find.byType(TextField), 'first failure');
    await tester.pump();
    expect(find.textContaining('StateError'), findsOneWidget);
    expect(find.textContaining('RangeError'), findsNothing);
    expect(find.text('显示 1 / 2 条异常'), findsOneWidget);

    // 点预览展开完整正文，出现复制按钮。
    await tester.tap(find.textContaining('StateError'));
    await tester.pump();
    expect(find.text('复制此条'), findsOneWidget);
    expect(find.textContaining('stack alpha'), findsOneWidget);

    // 卸载页面，避免残留状态影响后续测试。
    await tester.pumpWidget(const SizedBox());
  });
}
