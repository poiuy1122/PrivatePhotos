// 页面读取 AI 服务的统一入口。
//
// 设置页 / 相册页在测试里会被单独 pump，没有根 Provider；这两个辅助函数
// 在找不到服务时返回 null，让 AI 区块直接隐藏，而不是抛
// ProviderNotFoundException 把整页测试打断。
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'embedding_gemma_service.dart';

/// 订阅式读取：服务状态变化（下载进度、索引进度）会触发调用方重建。
EmbeddingGemmaService? maybeWatchAi(BuildContext context) {
  try {
    return context.watch<EmbeddingGemmaService>();
  } on ProviderNotFoundException {
    return null;
  }
}

/// 一次性读取：只关心当前实例，不订阅。
EmbeddingGemmaService? maybeReadAi(BuildContext context) {
  try {
    return context.read<EmbeddingGemmaService>();
  } on ProviderNotFoundException {
    return null;
  }
}
