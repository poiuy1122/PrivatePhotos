// 模型来源恢复的回归测试。
//
// 背景：目录模型优先从 hf-mirror.com 镜像下载，但恢复 / 切换时曾固定用
// 官方 Hugging Face 地址激活。插件按来源 URL 判断是否同一份安装，镜像
// 记录会被当成另一份文件重新下载；国内网络下失败后表现为「未选择」且
// 切换永远失败。这里锁定来源选择规则：必须复用真实安装来源。
import 'package:flutter_test/flutter_test.dart';
import 'package:untitledflutterprogram/services/ai/embedding_gemma_service.dart';

void main() {
  const official =
      'https://huggingface.co/litert-community/embeddinggemma-2-740m-litert-lm/'
      'resolve/24d962e906c7c332c6428e71c9676855024569e2/'
      'embeddinggemma-2-740m.litertlm';
  const mirror =
      'https://hf-mirror.com/litert-community/embeddinggemma-2-740m-litert-lm/'
      'resolve/24d962e906c7c332c6428e71c9676855024569e2/'
      'embeddinggemma-2-740m.litertlm';

  test('镜像地址只替换域名，路径与修订号保持不变', () {
    expect(embeddingMirrorUrl(official), mirror);
    // 非 Hugging Face 地址原样返回，避免误改自定义来源。
    expect(
      embeddingMirrorUrl('https://example.com/models/a.litertlm'),
      'https://example.com/models/a.litertlm',
    );
  });

  test('激活来源优先用本机记录，没有记录时回退镜像', () {
    // 自己记录过的来源最可信：镜像安装必须继续用镜像地址激活。
    expect(
      resolveEmbeddingActivationSource(
        officialUrl: official,
        storedSource: mirror,
      ),
      mirror,
    );
    // 没有记录时按应用默认下载策略回退镜像，而不是官方地址。
    expect(resolveEmbeddingActivationSource(officialUrl: official), mirror);
    // 空字符串按「没有记录」处理，不能被当成有效来源。
    expect(
      resolveEmbeddingActivationSource(officialUrl: official, storedSource: ''),
      mirror,
    );
  });
}
