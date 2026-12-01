// Android 前台服务：AI 索引在应用退到后台 / 锁屏时继续跑。
//
// 服务本身只负责「保活 + 通知」，推理仍在 Flutter 主隔离区执行，进度由
// 这里通过 MethodChannel 推给原生。索引真正有活要干时才启动，避免每次
// 启动应用都闪一下通知；从最近任务划掉应用时系统会停止服务，索引已按批
// 写盘，下次打开自动续跑。
//
// 非 Android、原生未注册、或系统不允许从后台启动前台服务时都静默降级：
// 索引本身不受影响，只是少了一层保活。
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// AI 索引前台服务的 Flutter 侧封装。
///
/// 方法调用全部吞掉异常：保活是锦上添花，不能反过来打断索引。
class AiIndexForegroundService {
  const AiIndexForegroundService();

  static const MethodChannel _channel = MethodChannel(
    'privatephotos/ai_index_foreground',
  );

  static bool get supported => !kIsWeb && Platform.isAndroid;

  /// 启动前台服务并显示进度通知。
  Future<void> start({
    required String channelName,
    required String doneChannelName,
    required String title,
    required String text,
    required int current,
    required int total,
  }) => _invoke('start', <String, Object?>{
    'channelName': channelName,
    'doneChannelName': doneChannelName,
    'title': title,
    'text': text,
    'current': current,
    'total': total,
  });

  /// 刷新进度通知。服务没在跑时是空操作。
  Future<void> update({
    required String title,
    required String text,
    required int current,
    required int total,
  }) => _invoke('update', <String, Object?>{
    'title': title,
    'text': text,
    'current': current,
    'total': total,
  });

  /// 停止前台服务；传了 [completedTitle] 时再留一条完成通知。
  Future<void> stop({
    String? doneChannelName,
    String? completedTitle,
    String? completedText,
  }) => _invoke('stop', <String, Object?>{
    'doneChannelName': doneChannelName,
    'completedTitle': completedTitle,
    'completedText': completedText,
  });

  Future<void> _invoke(String method, Map<String, Object?> arguments) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<bool>(method, arguments);
    } on MissingPluginException {
      // 测试环境或原生通道未注册：按无保活处理。
    } on PlatformException catch (error) {
      debugPrint('AI index foreground service $method failed: $error');
    }
  }
}
