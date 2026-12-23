<div align="center">
  <img src="assets/icon/app_icon.png" width="112" height="112" alt="LiteJM" />
  <h1>LiteJM</h1>
  <p>轻量级、纯客户端无服务端的第三方 JM 漫画阅读器</p>
  <p>
    <a href="https://litejm.top"><img src="https://img.shields.io/badge/Website-litejm.top-E05A47" alt="Website" /></a>
    <a href="https://github.com/user33885/litejm/releases/latest"><img src="https://img.shields.io/github/v/release/user33885/litejm?color=E05A47&label=Release" alt="Release" /></a>
    <img src="https://img.shields.io/badge/Flutter-3.50+-02569B?logo=flutter&logoColor=white" alt="Flutter" />
    <img src="https://img.shields.io/badge/Dart-3.14+-0175C2?logo=dart&logoColor=white" alt="Dart" />
    <img src="https://img.shields.io/badge/Platform-Android%20%7C%20Windows%20%7C%20iOS%20%7C%20HarmonyOS%20NEXT-2EA44F" alt="Platform" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue" alt="License: MIT" /></a>
  </p>
</div>

---

## 简介

**LiteJM** 基于 Flutter / Dart 构建，采用纯客户端无服务端架构，设备端直连官方移动接口。提供克制清晰的界面排版、零重编码 GPU 实时拼图渲染、国内直连多节点加速、应用内更新与热配置同步，以及手机与桌面端自适应布局。

## 核心特性

- **发现与榜单**：推荐专题、最新更新、连载更新、每周必看、随机推荐、多维分类排行与标签索引，列表与详情页支持本地快照秒开与后台静默刷新。
- **搜索与直达**：热搜词、本地搜索历史、排序/时间筛选，支持纯数字、`JMxxxxxx` 编号或链接直达漫画详情。
- **零重编码拼图阅读器**：优先单请求 `/comic_read`（自动兜底 `/chapter` + `/chapter_view_template`），使用 GPU Canvas (`canvas.drawImageRect`) 直接切片还原；支持条漫滚动与单页翻页、双指/双击缩放、点击翻页热区、键盘快捷键、详情页前 3 页抢跑预热、阅读器向后预加载与预解码纹理池。
- **书架与离线缓存**：本地精确断点续读（记录话数与页码）、官方云端收藏夹与分组管理、章节离线缓存。
- **账号与互动**：可选登录、每日签到、作品点赞、评论浏览与回复/发表。
- **直连加速与蜂窝优化网络层**：
  - 默认启用 **Cloudflare 优选直连**：内置覆盖 8 个 `/16` Anycast 网段的实测可用节点，按真实 TLS + HTTP 200 响应优选并保留跨网段备份与完整 SNI 校验，支持设置页开关、手动重测及热配置远程下发候选 IP。
  - 默认启用 **双栈加密 DNS (DoH A + AAAA)**（内置阿里 DNS / 腾讯 DNS / Cloudflare / 系统默认）与 **Happy Eyeballs 并发建连**（280ms 交错并发 + 单节点 2.4s 超时防卡死），显著改善蜂窝流量与 IPv4/IPv6 混合网络加载速度。
  - **Wi-Fi / 蜂窝网络自动感知**：纯 Dart 监听网络切换，切网自动重置连接池与 DoH 缓存、独立隔离 Wi-Fi 与蜂窝线路评分档案，并在蜂窝网络下将图床并发自动调节为 4 路降低丢包。
  - **冷启动 Top-3 并发握手** + **对冲竞速（图片 1.5s / API 2.0s）** + **节点健康度持久化**：卡顿时自动向跨 IP 池备用节点抢跑并取消慢请求（非幂等 POST 严格单发），后台静默刷新 `newsvr-2025.txt`。
  - **代理与反代支持**：支持手动配置 HTTP / SOCKS5 代理（含远程域名解析与一键连接测试）、Windows 系统代理自动识别，以及可选自定义图床反代前缀。
- **应用内更新与热配置**：在「我的 → 更新」中支持启动自动检查开关、手动检查更新、更新公告弹窗、SHA-256 完整性校验、Android / Windows 原地覆盖升级（保留全部本地数据与登录状态），以及远程热配置与资源同步。
- **自适应界面与隐私保护**：窄屏底部导航与宽屏侧边导航无缝切换，内置深色/浅色主题与封面隐私模糊开关（默认关闭，顶栏可随时切换）。

## 下载安装

推荐直接访问官网 **[https://litejm.top](https://litejm.top)**（走国内优选边缘节点加速，自动匹配设备与最新版本号），或前往 [GitHub Releases](https://github.com/user33885/litejm/releases/latest) 下载：

- **Android**：推荐下载 `LiteJM-v*-android-arm64.apk`（体积更小，正式签名），或 `LiteJM-v*-android.apk`（全架构通用包）直接安装
- **Windows (x64)**：下载 `LiteJM-v*-windows-x64-setup.exe`（安装版）或 `LiteJM-v*-windows-x64-portable.zip`（解压即用）
- **iOS**：下载 `LiteJM-v*-ios-unsigned.ipa`（无签名包），可通过 TrollStore 直接安装，或使用 AltStore / SideStore / Sideloadly / 自有证书重签名安装
- **HarmonyOS NEXT**：下载 `LiteJM-v*-ohos-unsigned.hap`（无签名 ARM64 包），开启开发者模式后使用 DevEco Studio 或签名工具签名安装

## 平台支持

| 平台 | 状态 | 交付形式 / 说明 |
| --- | --- | --- |
| **Android** | 已支持 | 正式签名 Release APK（arm64 / 通用），内置 DoH、SOCKS5 与应用内更新安装 |
| **Windows (x64)** | 已支持 | 便携版 ZIP 与安装包 EXE，自动适配系统代理，支持应用内更新重启 |
| **iOS** | 已支持 | 无签名 ARM64 Release IPA（`com.litejm.litejm`），支持 TrollStore 与主流自签工具 |
| **HarmonyOS NEXT** | 已支持 | 无签名 ARM64 Release HAP（`com.litejm.litejm`），基于 OpenHarmony Flutter 3.50 构建 |
| **Web（本地预览）** | 已支持 | 通过内置本地预览桥接服务在浏览器直接调试 |

## 目录结构

```text
litejm/
├── assets/                     # 应用图标 (icon/) 与交流群二维码 (images/)
├── lib/
│   ├── app/                    # 主题、Riverpod 状态管理、GoRouter 路由
│   ├── core/
│   │   ├── crypto/             # MD5 签名、AES-256-ECB 加解密、拼图切片算法
│   │   ├── models/             # 容错 JSON 数据模型
│   │   ├── network/            # CF Anycast 优选、双栈 DoH、Happy Eyeballs、网络感知、SOCKS5、对冲调度
│   │   ├── storage/            # 本地偏好、SWR 快照与跨端图片/章节缓存
│   │   ├── update/             # 版本检查、SHA-256 校验、热配置/热资源与平台安装器
│   │   ├── utils/              # 跨端外链打开工具 (Android / iOS / Windows / Web)
│   │   └── widgets/            # 自适应主框架、封面加载器、预解码池与 GPU 拼图画布
│   └── features/               # discover / category / search / detail / reader / shelf / account / settings / update
├── ota/                        # 更新清单示例配置 (manifest.json)
├── packaging/windows/          # Windows Inno Setup 安装包配置
├── test/                       # 协议、网络加速、更新引擎与多视口响应式测试
├── tool/                       # Web 本地预览代理服务
├── website/                    # LiteJM 官网静态源码 (https://litejm.top)
└── .github/workflows/          # GitHub Actions 自动化测试与 Android / Windows / iOS / 鸿蒙四端打包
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

仓库内置 [.github/workflows/build.yml](.github/workflows/build.yml)，可在 GitHub Actions 手动触发 `Build Release Artifacts`，或推送 `v*` 标签自动完成静态分析、单元测试、四端打包（Android APK、Windows x64 安装包/便携版、iOS 无签名 IPA、HarmonyOS NEXT 无签名 HAP）与 `SHA256SUMS.txt` 发布。

## 路线图

- [x] iOS 无签名 IPA 自动构建与发布
- [x] HarmonyOS NEXT (`ohos`) 适配与无签名 HAP 自动构建
- [ ] 多章节批量离线队列与本地导出
- [ ] 移动端阅读方向锁定与音量键翻页

## 交流反馈

- 应用内进入「我的 → 加入群聊」即可扫码加入交流群，「我的 → 开源地址」可直达或复制仓库链接，亦可在 [GitHub Issues](https://github.com/user33885/litejm/issues) 提交问题与建议。

## 免责声明

本项目仅用于跨平台客户端架构学习与个人阅读体验研究，不托管、存储或分发任何漫画媒体资源，所有网络数据均由用户终端直接请求第三方接口。请遵守所在地区的相关法律法规。

## 许可证

本项目基于 [MIT License](LICENSE) 开源。
