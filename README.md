# PrivatePhotos

[English](README.en.md) | **简体中文**

本地的 Android 相册应用：没有云服务,唯一的网络要求仅在主动下载 AI 模型时使用.

## 预览

| 时间线 | 相册与本地 AI |
| :---: | :---: |
| <img src="docs/screenshots/timeline.jpg" width="320" alt="时间线"> | <img src="docs/screenshots/albums.jpg" width="320" alt="相册与本地 AI"> |

## 定位

注重ui的隐私相册,保密仅仅只是不被系统相册读到,与系统相册分离;没有强大的编辑功能(完全可以被系统相册代替),仅拥有裁切功能.

## 特点

- **本地 AI** — 基于 `flutter_edge_ai` + LiteRT-LM 的设备端 Gemma 嵌入，提供自然语言搜索、相似照片、智能整理并归入相册；推理在设备本地完成.请根据你的机型性能谨慎选择ai功能.
- **外观** — Material 3 + 液体玻璃；多套主题可叠加（雪、月光、流星、雷雨）

## 须知
- ai功能仅在arm64包里,其他包不支持.
- 该项目开发过程中使用了AI.
- 该项目为开源项目,应用按"原样"提供,如果在使用过程中造成了任何损失和伤害作者不承担任何责任.

## 下载

目前仅支持Android,可以在release中选择对应包下载安装.

## 其他

- 欢迎各位提issue.
- 本项目为业余时间开发,如有意者可以fork仓库去制作自己的项目,但需要遵守MIT协议.

## 技术栈

| 模块 | 实现 |
| --- | --- |
| 框架 | Flutter stable（Dart SDK ≥ 3.13.4）、Material 3、provider |
| 原生桥 | Kotlin `MediaStoreHelper` + `MethodChannel("gallery/native")` |
| AI | `flutter_edge_ai` / `flutter_edge_ai_litertlm` |
| 媒体 | `video_player`、`image`（isolate 内重编码）、Media3 Transformer（视频剪裁） |
| 主题 | GLSL 片元着色器（Impeller）、共享 Ticker |
| 存储 | `index.json` + `shared_preferences` |

## 环境要求

- Flutter stable（Dart SDK ≥ 3.13.4；开发环境 Flutter 3.50.0）
- Android SDK：minSdk 30（Android 11+），JDK 17
- 内置 LiteRT-LM 原生库为 **android_arm64**

## 快速开始

```bash
# 1. 下载 Dart 依赖.
flutter pub get

# 2. 把仓库内置的 LiteRT-LM 安卓原生库安装到插件缓存（避免构建时访问 GitHub被墙）
#    如不使用可以忽略掉.
dart run tool/setup_litertlm_android.dart

# 3. 运行或打包
flutter run                  # 或 flutter build apk --release
```

1和2两条命令写入的是不同的缓存，不能互相替代.

## 目录结构

```
lib/
  main.dart / app.dart   入口与 Provider 树
  pages/                 页面：时间线、相册、查看器、编辑、AI、设置、统计…
  services/              相册仓储、系统相册桥接、AI 嵌入与索引
  theme/                 色板、液体玻璃、氛围层（雪 / 月光 / 流星 / 雷雨）
  widgets/               网格、标题栏、批量操作、AI 组件
  l10n/                  中 / 英文案
  utils/                 布局、排序、手势、图片编辑等工具
android/                 Kotlin 原生侧（MediaStore）
shaders/                 GLSL 片元着色器
third_party/litertlm/    LiteRT-LM 原生库归档与说明
tool/                    构建辅助脚本
test/                    单元 / 组件 / 集成测试
```

## 许可

[MIT](LICENSE)

第三方依赖与素材许可见应用内鸣谢页.
