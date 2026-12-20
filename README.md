<div align="center">
  <img src="assets/icon/app_icon.png" width="112" height="112" alt="LiteJM" />
  <h1>LiteJM</h1>
  <p>轻量级、纯客户端无服务端的第三方 JM 漫画阅读器</p>
  <p>
    <a href="https://github.com/user33885/litejm/releases/latest"><img src="https://img.shields.io/github/v/release/user33885/litejm?color=E05A47&label=Release" alt="Release" /></a>
    <img src="https://img.shields.io/badge/Flutter-3.50+-02569B?logo=flutter&logoColor=white" alt="Flutter" />
    <img src="https://img.shields.io/badge/Dart-3.14+-0175C2?logo=dart&logoColor=white" alt="Dart" />
    <img src="https://img.shields.io/badge/Platform-Android%20%7C%20Windows%20%7C%20Web-2EA44F" alt="Platform" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue" alt="License: MIT" /></a>
  </p>
</div>

---

## 简介

**LiteJM** 基于 Flutter / Dart 构建，采用纯客户端无服务端架构，设备端直连官方移动接口。设计目标是克制、清晰的阅读体验、零重编码实时拼图渲染、自动容灾切线，以及手机与桌面端自适应排版。

## 核心特性

- **发现与榜单**：推荐专题、最新更新、连载更新、每周必看、随机推荐、多维分类排行与标签索引。
- **搜索与直达**：热搜词、本地搜索历史、排序/时间筛选，支持纯数字、`JMxxxxxx` 编号或链接直达漫画详情。
- **零重编码拼图阅读器**：优先单请求 `/comic_read`（自动兜底 `/chapter` + `/chapter_view_template`），使用 GPU Canvas (`canvas.drawImageRect`) 直接切片还原而无需重编码像素；支持条漫滚动与单页翻页、双指/双击缩放、点击翻页热区、键盘快捷键与后台预加载。
- **书架与离线缓存**：本地精确断点续读（记录话数与页码）、官方云端收藏夹与分组管理、章节离线缓存。
- **账号与互动**：可选登录、每日签到、作品点赞、评论浏览与回复/发表。
- **防失联网络层**：自动拉取官方最新 API 域名（`newsvr-2025.txt`）与动态图床（`/setting`），支持并发测速自动选优、故障节点自动降级、自定义域名管理，以及 Windows 系统代理自动识别与手动 HTTP 代理配置。
- **自适应界面与隐私保护**：窄屏底部导航与宽屏侧边导航无缝切换，内置深色/浅色主题与封面隐私模糊开关。

## 下载安装

前往 [GitHub Releases](https://github.com/user33885/litejm/releases/latest) 下载最新发行版：

- **Android**：下载 `LiteJM-v*-android.apk` 直接安装
- **Windows (x64)**：下载 `LiteJM-v*-windows-x64-setup.exe`（安装版）或 `LiteJM-v*-windows-x64-portable.zip`（解压即用）

## 平台支持

| 平台 | 状态 | 交付形式 / 说明 |
| --- | --- | --- |
| **Android** | 已支持 | Release APK（通用架构，内置自适应图标） |
| **Windows (x64)** | 已支持 | 便携版 ZIP 与安装包 EXE，自动适配系统代理 |
| **Web（本地预览）** | 已支持 | 通过内置本地预览桥接服务在浏览器直接调试 |
| **iOS** | 规划中 | 已预置 Runner 工程与全尺寸图标，后续补充签名与 IPA 打包 |
| **HarmonyOS NEXT** | 规划中 | 纯 Dart 协议与 UI 已解耦，待接入 OpenHarmony Flutter SIG 适配 |

## 目录结构

```text
litejm/
├── assets/icon/                # 源图标 PNG 与 Windows 多尺寸 ICO
├── lib/
│   ├── app/                    # 主题、Riverpod 状态管理、GoRouter 路由
│   ├── core/
│   │   ├── crypto/             # MD5 签名、AES-256-ECB 加解密、拼图切片算法
│   │   ├── models/             # 容错 JSON 数据模型
│   │   ├── network/            # 域名发现、并发测速、自动切线 HTTP/API 客户端
│   │   ├── storage/            # 本地偏好存储与跨端图片/章节缓存
│   │   └── widgets/            # 自适应主框架、封面加载器、GPU 拼图画布
│   └── features/               # discover / category / search / detail / reader / shelf / account / settings
├── packaging/windows/          # Windows Inno Setup 安装包配置
├── test/                       # 协议单元测试与多视口响应式组件测试
├── tool/                       # Web 本地预览代理服务
└── .github/workflows/          # GitHub Actions 自动化测试与 Android / Windows 打包
```

## 快速开始

### 环境要求

- Flutter `3.50+` / Dart `3.14+`
- Android 构建：Android SDK + JDK 17
- Windows 本地构建：Visual Studio 2022（Desktop development with C++）并开启 Windows 开发者模式（或直接使用 GitHub Actions 云端构建）

### 依赖安装与校验

```bash
flutter pub get
flutter analyze
flutter test
```

### 构建发布包

**Android APK：**

```bash
flutter build apk --release
# 产物：build/app/outputs/flutter-apk/app-release.apk
```

**Windows x64：**

```bash
flutter create --platforms=windows .
flutter build windows --release
# 产物：build/windows/x64/runner/Release/
```

**Web 本地预览：**

浏览器受 CORS 与受限请求头限制，本地桌面浏览器调试需使用自带回环预览服务（Android / Windows 原生包直接联网，不依赖此脚本）：

```bash
flutter build web --release
dart run tool/web_preview_server.dart --port=8788
# 访问 http://127.0.0.1:8788
```

### CI 自动构建

仓库内置 [.github/workflows/build.yml](.github/workflows/build.yml)，可在 GitHub Actions 手动触发 `Build Release Artifacts`，或推送 `v*` 标签自动完成测试、Android APK 与 Windows x64 安装包/便携版构建。

## 路线图

- [ ] iOS 签名构建与 IPA 打包
- [ ] HarmonyOS NEXT (`ohos`) 原生适配与 HAP 打包
- [ ] 多章节批量离线队列与本地导出
- [ ] 移动端阅读方向锁定与音量键翻页

## 免责声明

本项目仅用于跨平台客户端架构学习与个人阅读体验研究，不托管、存储或分发任何漫画媒体资源，所有网络数据均由用户终端直接请求第三方接口。请遵守所在地区的相关法律法规。

## 许可证

本项目基于 [MIT License](LICENSE) 开源。
