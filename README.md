# DMusic Mobile

<p align="center">
  <img src="https://img.shields.io/badge/Release-v1.2.35-blue?logo=android" alt="Release">
  <img src="https://img.shields.io/badge/Flutter-3.44%2B-02569B?logo=flutter" alt="Flutter">
  <img src="https://img.shields.io/badge/Dart-3.12.2%2B-0175C2?logo=dart" alt="Dart">
  <img src="https://img.shields.io/badge/Platform-Android%208.0%2B-green?logo=android" alt="Platform">
  <img src="https://img.shields.io/badge/Architecture-ARM64%20(arm64--v8a)-teal" alt="Architecture">
  <img src="https://img.shields.io/badge/License-GPL--3.0-blue?logo=gnu" alt="License">
</p>

DMusic Mobile 是一款基于 Flutter 的 Android 音乐聚合试听、无损下载与本地格式转换应用。支持多源聚合检索、同名版本折叠、同步滚动歌词、自建歌单拖拽排序、按歌手一键归类、独立听歌报告与年度报告、音频格式转换工作台、4x2 黑胶桌面小组件、后台播放以及系统媒体控制。

当前版本：**1.2.35**（versionCode 52），仅提供 **ARM64** 安装包。

## 界面预览

<p align="center">
  <img src="screenshots/01_discover.jpg" width="23%" alt="搜索发现" />
  <img src="screenshots/02_player.jpg" width="23%" alt="播放器与歌词" />
  <img src="screenshots/03_report.jpg" width="23%" alt="年度听歌报告" />
  <img src="screenshots/04_converter.jpg" width="23%" alt="音频格式转换" />
</p>

## 下载与安装

安装包通过 GitHub Releases 发布，不放入源码仓库：

- Releases：<https://github.com/qjngbac/dmusic/releases>
- 文件名：`dmusic-v1.2.35.apk`
- 适用架构：`arm64-v8a`（Android 8.0 及以上）
- 安装包体积：约 `46 MB`（含内置 FFmpeg 音频转码引擎）

```bash
adb install -r dmusic-v1.2.35.apk
```

同一签名版本可直接覆盖安装并保留本地数据；从其他签名版本切换时需要先卸载。

## 核心特性

- **多源聚合检索**：并行检索多个公开音源，自动去重并优先选择可用音质，支持数据源开关与多条件组合筛选。
- **同名异版折叠**：原版、Live、伴奏、翻唱等版本聚合展示，支持单独试听、首选版本记忆与下载。
- **同步滚动歌词**：音源自带歌词、本地 LRC 与联网检索三级匹配，支持点击歌词跳转、自定义字号与双语翻译对齐。
- **本地曲库与下载**：本地 JSON 原子持久化管理歌曲、自建歌单、收藏、历史与下载记录，支持并发数控制、断点续传、下载同步保存 `.lrc` 歌词、音频完整性检测与 JSON 备份恢复。
- **歌单管理与歌手归类**：长按拖拽排序、置顶、规则排序、歌单顺序连播，以及按歌手一键归类歌单与撤销。
- **听歌报告与年度报告**：支持今天 / 本周 / 本月 / 累计听歌统计、每日趋势、排行与重听分析，以及 8 页翻页式年度报告（独立 BGM 试听、无白边海报分享与年度歌单生成）。
- **播放控制与音效**：支持 0.5x–3.0x 刻度尺无级调速、自定义睡眠定时、10 段均衡器与本地 ReplayGain 音量平衡。
- **音频格式转换工作台**：内置 FFmpeg 转码引擎，主页面负责快捷预设与编码参数（MP3 / FLAC / WAV / AAC / M4A、码率、采样率），独立「转码设置」管理自定义输出目录、文件命名模板、同名冲突处理、元数据保留、`.lrc` 同步复制与源文件保留策略。
- **分区设置中心**：首页「应用设置」（试听/下载/歌词偏好与版本信息）、我的歌单「音乐库设置」（本地曲库维护与备份）与格式转换「转码设置」各司其职。
- **后台播放与 4x2 桌面小组件**：基于 `audio_service` 与 MediaSession 驱动通知栏、锁屏、蓝牙及黑胶桌面小组件同步控制。

## 技术栈

- Flutter / Dart（Material 3）
- `audioplayers`：音频解码与播放
- `audio_service`：后台音频服务、MediaSession 与系统媒体控制
- `ffmpeg_kit_flutter_new_converter_gpl`：本地 FFmpeg 音频转码引擎（`arm64-v8a`）
- 本地 JSON 文件（`database_service.dart`）：曲库、歌单、应用设置与下载记录的原子持久化
- Kotlin：原生媒体会话观察、4x2 桌面小组件、音频焦点与 FlutterEngine 桥接
- 本地插件 `packages/dmusic_runtime_bridge`：在有界面与无界面引擎中安装原生桥接

## 编译与构建

### 环境要求

- Flutter SDK：`>= 3.44.0`（当前使用 3.44.9）
- Dart SDK：`>= 3.12.2`（与 `pubspec.yaml` 一致）
- Android SDK：compileSdk 36，最低运行 Android 8.0（API 24）
- JDK：17+
- 目标安装架构：`arm64-v8a`

### 本地运行

```bash
flutter pub get
flutter analyze
flutter run
```

### 构建 Release APK

仅构建 ARM64，避免全架构导致安装包体积明显增大：

```bash
flutter build apk --release --target-platform android-arm64
```

产物路径：`build/app/outputs/flutter-apk/app-release.apk`

如需使用正式 Release 签名，可在本地创建 `android/key.properties`（已被 `.gitignore` 忽略，不会提交到仓库）；未配置时会自动回退到 debug 签名以便直接编译。

### 运行测试

```bash
flutter test
```

## 项目结构

```text
lib/
├── models/                         # 歌曲、歌词、歌单、应用设置与筛选偏好
├── services/
│   ├── music_api.dart              # 多源聚合检索
│   ├── player_service.dart         # 播放、队列、断点与状态管理
│   ├── background_audio_handler.dart # audio_service 与 MediaSession 适配
│   ├── widget_service.dart         # 桌面小组件与原生通道桥接
│   ├── download_service.dart       # 下载、校验与断点续传
│   ├── playback_cache_service.dart # 预加载与缓存
│   ├── audio_converter_service.dart# FFmpeg 音频转码与导出
│   ├── listening_stats_service.dart# 听歌统计与年度报告聚合
│   └── database_service.dart       # 本地 JSON 持久化
├── views/                          # 发现、曲库、下载、转换、播放器、报告与设置界面
└── main.dart                       # 应用入口与主题

android/app/src/main/kotlin/com/dmusic/app/dmusic_app/
├── MainActivity.kt                 # 共享引擎的界面入口
├── DMusicApplication.kt            # 安装原生桥接插件工厂
├── DMusicEngineBridge.kt           # FlutterEngine 与原生通道
├── DMusicMediaSessionObserver.kt   # MediaSession 观察与小组件状态
├── DMusicAudioFocusManager.kt      # 音频焦点与耳机拔出
├── DMusicWidgetPlaybackState.kt    # 组件状态、租约与系统核验
├── WidgetPlaybackLease.kt          # 进程/会话/心跳有效期
└── DMusicAppWidgetProvider.kt      # 4x2 桌面小组件

packages/dmusic_runtime_bridge/      # 本地 Flutter 插件：引擎级原生桥接
```

## 数据与隐私

- 应用不需要账号，不包含广告 SDK 或统计 SDK。
- 歌曲、歌单、播放进度、下载记录和设置保存在本机；卸载应用会清除这些数据。
- 检索、试听、下载和歌词匹配会访问第三方公开网络接口，具体可用性取决于对应服务。
- 本项目不会上传用户的本地媒体文件。

## 已知限制

- 第三方音源可能失效、限流或变更接口，应用会在可用源之间尝试切换，但不能保证所有歌曲始终可播放。
- 部分定制 Android 系统对后台服务、任务清理和桌面组件的限制较严格，小组件复位时间可能受系统调度影响。
- 本项目为个人学习与技术交流项目，未针对所有机型与 ROM 做完整兼容性验证。

## 许可证

本项目基于 [GNU General Public License v3.0](LICENSE) 开源。

音乐、封面、歌词等内容的版权归原作者及对应平台所有。本项目仅供个人学习研究与技术交流，请勿用于商业用途或侵犯他人权益的场景。
