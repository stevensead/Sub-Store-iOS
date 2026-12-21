<div align="center" style="text-align: center;">

<img src="./assets/icon.png" alt="Sub-Store for iOS" width="88">

# Sub-Store for iOS

原生 SwiftUI + UIKit 打造的 Sub-Store 社区 iOS 客户端，零第三方依赖，极简轻快，精致顺手。

[![Release v1.0.11](https://img.shields.io/badge/Release-v1.0.11-007AFF?style=flat-square)](https://github.com/stevensead/Sub-Store-iOS/releases/tag/v1.0.11)
[![Platform iOS 18.0+](https://img.shields.io/badge/iOS-18.0%2B-18181B?style=flat-square)](#download)
[![Swift 6.0](https://img.shields.io/badge/Swift-6.0%20Strict-F05138?style=flat-square)](#build)
[![Zero Dependencies](https://img.shields.io/badge/Dependencies-0%20Third--Party-2EA44F?style=flat-square)](#build)
[![License GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-2563EB?style=flat-square)](./LICENSE)

[下载安装](#download) · [界面预览](#preview) · [功能特性](#features) · [源码构建](#build) · [隐私与声明](#privacy)

<div align="center" style="text-align: center; margin: 16px 0 8px 0;">
  <img src="./assets/preview.png" alt="Sub-Store for iOS 界面预览" width="96%">
</div>

</div>

> [!IMPORTANT]
> **非官方社区客户端声明**：本项目（`SubStoreNative`）是由社区独立开发的 **Sub-Store 非官方原生 iOS 客户端**，并非 Sub-Store 官方出品，与上游项目无官方隶属或背书关系。项目采用纯 **SwiftUI / UIKit / Foundation** 实现，**零第三方依赖**，遵循 **Swift 6.0 严格并发（`complete`）**，支持 **iOS 18.0+**，并在 **iOS 26+** 自动启用原生 **Liquid Glass**（iOS 18–25 保持等价磨砂与发丝描边质感）。

<div id="preview"></div>

## 界面预览

覆盖订阅管理、14 客户端导出、文件代码预览、分发同步与主题个性化等核心高频场景，全界面原生适配深浅双色与 iOS 26+ Liquid Glass 质感：

| 订阅与组合管理 | 14 客户端导出与分发 |
| :---: | :---: |
| [![订阅与组合管理](./assets/screen-subs.png)](./assets/screen-subs.png)<br><sub>深浅双模式、流量配额洞察与原生 Liquid Glass 底栏</sub> | [![14 客户端导出与分发](./assets/screen-export.png)](./assets/screen-export.png)<br><sub>内置 14 种官方彩色导出目标、二维码与公开分享令牌管理</sub> |

| 文件工作台与语法高亮 | 多主题与桌面图标定制 |
| :---: | :---: |
| [![文件工作台与语法高亮](./assets/screen-files.png)](./assets/screen-files.png)<br><sub>统一管理普通文件与 Mihomo 配置，内置全屏代码高亮预览</sub> | [![多主题与桌面图标定制](./assets/screen-settings.png)](./assets/screen-settings.png)<br><sub>15 套双色主题配色、流光渐变画布与 12 款可切换应用图标</sub> |

<div id="features"></div>

## 功能特性

- **多后端连接与 Magic Path**：支持完整后端 URL、路径前缀与 Sub-Store Magic Path 实时预览与连通性探测；凭据与敏感路径均加密存储在系统 Apple Keychain 中，顶部胶囊支持多后端无感切换并自动隔离刷新业务状态。
- **订阅与组合订阅管理**：
  - **14 客户端官方彩色导出**：内置 Surge、Surge Mac、Stash、mihomo / Clash Meta、Egern、Surfboard、Loon、Shadowrocket、Quantumult X、sing-box、V2Ray、通用订阅、JSON、URI 等 14 种导出目标，一键复制订阅链接、切换二维码或查看导出原文，支持含不支持协议、格式化 YAML、不查询流量等参数开关。
  - **流量进度卡片背景**：在订阅卡片上直观呈现已用流量、总流量、剩余天数与套餐到期信息，支持在「卡片进度背景 / 配额环 + 摘要 / 仅文字 / 隐藏」之间自由切换。
  - **节点对比与可视化处理器管线**：支持保留节点 / 已过滤节点分段对比、原名对照、GeoIP 网络洞察与原始 JSON 查看；内置常用快捷配置与 14 类节点操作处理器，表单与 JSON 原文无缝双向同步。
- **文件与 Mihomo 配置工作台**：统一管理普通配置文件与 Mihomo 配置模板，支持远程 / 本地 / 组合 / 单条订阅等多来源联动；内置全屏语法高亮代码编辑器与实时预览，支持搜索定位、YAML / JSON / JavaScript 识别与快速格式化。
- **分发中心（分享 · 同步 · 归档）**：
  - **公开分享链接管理**：支持按有效期时长、精确到期时间、长期有效或访问次数生成分享令牌，并提供多客户端分享导出与二维码。
  - **云端同步（Artifact）**：可视化管理 Gist / 云端同步产物、Cron 定时表达式、目标平台与即时触发同步。
  - **归档回收站**：删除资源自动归档保留 JSON 快照，支持快照预览、全局 Toast 一键撤销与随时恢复。
- **精致原生体验与个性化外观**：
  - 内置 **15 套双色主题配色**、**3 档画布背景**（纯色默认 / 静谧渐变 / 缓流渐变）、**3 档卡片材质**（纯色实底 / 轻度磨砂 / 液态玻璃）与 **12 款可切换桌面应用图标**。
  - 支持全局 Tab 状态与细粒度流量缓存、深浅双模式无闪烁过渡（`WindowCrossFade`）、**简体中文 / English / Русский** 三语应用内即时切换，以及完整的 iPhone / iPad、Dynamic Type、减弱动态效果与降低透明度无障碍适配。

<div id="download"></div>

## 下载与安装

### 下载无签名 IPA（推荐）

前往 [GitHub Releases](https://github.com/stevensead/Sub-Store-iOS/releases/tag/v1.0.11) 下载最新无签名安装包与校验和文件：

| 版本 | 产物文件 | 说明 |
| :---: | --- | --- |
| **v1.0.11** | [`SubStoreNative-v1.0.11-unsigned.ipa`](https://github.com/stevensead/Sub-Store-iOS/releases/download/v1.0.11/SubStoreNative-v1.0.11-unsigned.ipa) | 无签名 iOS 安装包（支持 iOS 18.0+，iOS 26+ 原生 Liquid Glass） |
| **v1.0.11** | [`checksums.txt`](https://github.com/stevensead/Sub-Store-iOS/releases/download/v1.0.11/checksums.txt) | SHA-256 完整性校验清单 |

### 自签与侧载安装说明

1. 下载 `SubStoreNative-v1.0.11-unsigned.ipa` 与 `checksums.txt`，通过 `shasum -a 256` 校验文件完整性。
2. 使用任意 iOS 自签或侧载工具将 `.ipa` 签名并安装至 **iOS 18.0+** 真机设备：
   - [AltStore](https://altstore.io/) / [SideStore](https://sidestore.io/)
   - [Sideloadly](https://sideloadly.io/)
   - [TrollStore](https://github.com/opa334/TrollStore)（若设备系统版本支持）

<div id="build"></div>

## 从源码构建

### 环境要求

- macOS + **Xcode 26+**（含 iOS 26 SDK，最低部署目标 iOS 18.0）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.40+

### 生成工程并真机运行

```bash
git clone https://github.com/stevensead/Sub-Store-iOS.git
cd Sub-Store-iOS

# 1. 生成 Xcode 工程
xcodegen generate

# 2. 使用 Xcode 打开工程
open SubStoreNative.xcodeproj
```

在 Xcode 的 `Signing & Capabilities` 中选择你自己的 Apple Developer Team（若遇到 Bundle Identifier 冲突，可将 `org.substore.SubStoreNative` 修改为个人唯一标识），连接真机即可编译运行。

### 命令行构建与测试

```bash
# Debug 构建（Swift 6.0 严格并发 + 警告即错误）
xcodebuild -project SubStoreNative.xcodeproj \
  -scheme SubStoreNative \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  build

# 运行全量单元测试（严格零警告）
xcodebuild -project SubStoreNative.xcodeproj \
  -scheme SubStoreNative \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  SWIFT_TREAT_WARNINGS_AS_ERRORS=YES \
  -only-testing:SubStoreNativeTests \
  test
```

### 技术栈与目录结构

```text
Sub-Store-iOS/
├── project.yml                  # XcodeGen 工程描述文件
├── assets/                      # README 应用图标与真机界面预览资源
├── Config/                      # Shared / Debug / Release xcconfig
├── Scripts/                     # lint / 冒烟 / 发布辅助脚本
├── SubStoreNative/
│   ├── App/                     # 应用入口、全局状态、偏好与根视图
│   ├── Core/
│   │   ├── DesignSystem/        # 原生设计系统、主题材质与代码高亮编辑器
│   │   ├── Navigation/          # 深链与路由协调
│   │   ├── Networking/          # URLSession API 客户端与脱敏日志
│   │   ├── Persistence/         # 后端配置与本地状态持久化
│   │   ├── Security/            # Keychain 凭据存储
│   │   └── Transfer/            # JSON 定义导入导出
│   ├── Domain/                  # 领域模型与 API Services
│   ├── Features/                # 连接、订阅、文件、同步、分享、归档、设置
│   └── Resources/               # Assets、彩色客户端图标、Info.plist、本地化与隐私清单
├── SubStoreNativeTests/         # 单元测试
├── SubStoreNativeUITests/       # UI 自动化测试
├── LICENSE                      # GNU GPL v3.0 协议全文
└── NOTICE                       # 上游致谢与第三方商标归属声明
```

<div id="privacy"></div>

## 隐私与安全

- **纯客户端直连**：所有网络请求仅直接发往用户自行配置和托管的 Sub-Store 后端实例，**没有任何中间代理服务器或中转服务**。
- **零埋点、零遥测、零第三方 SDK**：不收集用户行为、崩溃日志或设备标识，应用内置零第三方库并包含完整的 `PrivacyInfo.xcprivacy` 隐私清单。
- **系统级凭据保护**：后端地址、路径凭据等敏感信息仅存储于本机 Apple Keychain，不上传至任何外部服务器。

## 致谢与开源许可

本项目基于 **[GNU General Public License v3.0 (GPL-3.0)](./LICENSE)** 开源发布。完整的版权归属与第三方声明请参阅 **[NOTICE](./NOTICE)**。

### 上游项目致谢

- [**Sub-Store**](https://github.com/sub-store-org/Sub-Store)（AGPL-3.0）—— 强大的订阅管理与转换后端服务。
- [**Sub-Store-Front-End**](https://github.com/sub-store-org/Sub-Store-Front-End)（GPL-3.0）—— 官方 Web 前端，本项目复用了其中的多客户端导出目标彩色图标素材并保持 GPL-3.0 协议一致。

### 第三方商标与图标声明

本项目中涉及的 Surge、Stash、mihomo / Clash Meta、Clash、Egern、Surfboard、Loon、Shadowrocket、Quantumult X、sing-box、V2Ray 等第三方客户端名称、商标及图标版权均归其各自权利人所有，仅用于标识订阅导出格式，不代表与任何权利人存在官方合作或背书关系。
