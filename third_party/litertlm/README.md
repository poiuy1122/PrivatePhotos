# LiteRT-LM Android 原生库

`flutter_edge_ai_litertlm` 的构建钩子默认从 GitHub Releases 下载
`litertlm-android_arm64.tar.gz`。当前网络访问 github.com 会超时，因此这个
15MB 的归档随仓库一起跟踪；构建前用下面的命令解压到 pub 缓存：

```bash
dart run tool/setup_litertlm_android.dart
```

脚本只在 `native/litert_lm/prebuilt/android_arm64/libLiteRtLm.so` 不存在时
执行；`flutter pub cache repair`、换机器或升级该依赖后需要重新跑一次。

如果归档缺失（例如历史被重建、本机清理或升级依赖），按下面的版本/地址下载归档放到本目录，再执行脚本：

- 归档版本：`native-v0.19.1-c`
- 来源：`https://github.com/DenisovAV/flutter_edge_ai/releases/download/native-v0.19.1-c/litertlm-android_arm64.tar.gz`
- 镜像：`https://ghfast.top/<上面的 URL>`
- SHA-256：`b96972aa2fcab97572cdcf7b76e6f4d36412886220b133c85d54a7bc99d61169`
