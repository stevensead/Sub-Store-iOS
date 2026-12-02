# Sub-Store Native iOS (`SubStoreNative`)

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](./LICENSE)
[![Platform: iOS 18.0+](https://img.shields.io/badge/iOS-18.0%2B-000000.svg)](#环境要求)
[![Swift: 6.0 Strict](https://img.shields.io/badge/Swift-6.0%20Strict%20Concurrency-F05138.svg)](#技术栈与架构)
[![Dependencies: Zero](https://img.shields.io/badge/Dependencies-0%20Third--Party-2EA44F.svg)](#技术栈与架构)

> [!IMPORTANT]
> **非官方社区客户端声明**：本项目（`SubStoreNative`）是由社区独立开发的 **Sub-Store 非官方原生 iOS 客户端**，并非 Sub-Store 官方出品，与上游项目无官方隶属或背书关系。项目采用纯 **SwiftUI / UIKit / Foundation** 实现，**零第三方依赖**，遵循 **Swift 6.0 严格并发（`complete`）**，支持 **iOS 18.0+**，并在 **iOS 26+** 自动启用原生 **Liquid Glass**（iOS 18–25 保持等价磨砂与发丝描边质感）。

---

## 核心功能特性

### 1. 多后端连接与 Magic Path
- **智能地址解析**：支持完整后端 URL、路径前缀与 Sub-Store Magic Path 实时预览与连通性探测。
- **Keychain 本地加密**：后端凭据与敏感路径均加密保存在系统 Keychain 中。
- **多后端无感切换**：顶部胶囊支持在多个自建后端间一键切换，自动隔离并刷新各业务状态。

### 2. 订阅与组合订阅管理
- **14 客户端官方彩色导出**：内置 Surge、Surge Mac、Stash、mihomo / Clash Meta、Egern、Surfboard、Loon、Shadowrocket、Quantumult X、sing-box、V2Ray、通用订阅、JSON、URI 等 14 种导出目标，一键复制订阅链接、切换二维码或查看导出原文，并支持含不支持协议、格式化 YAML、隐藏流量等参数开关。
- **流量进度卡片背景**：在订阅卡片上直观呈现已用流量、总流量、剩余天数与到期信息。
- **节点对比与详情洞察**：支持保留节点 / 已过滤节点分段对比、原名对照、GeoIP 网络信息与节点原始 JSON 查看。
- **14 种可视化处理器管线**：涵盖常用快捷配置芯片与 14 类节点操作处理器，支持可视化表单与 JSON 原文双模式无缝同步。

### 3. 文件与 Mihomo 配置管理
- 统一管理普通配置文件与 Mihomo 配置模板，支持远程 / 本地 / 组合 / 单条订阅等多来源联动。
- 内置**全屏语法高亮代码编辑器**与实时预览视图，支持代码格式化与快速编辑。

### 4. 分发中心（同步 · 分享 · 归档）
- **分享链接管理**：支持按有效期时长、精确到期时间或访问次数生成分享令牌，并提供多客户端分享导出与二维码。
- **云端同步（Artifact）**：可视化管理同步任务、Cron 调度表达式、目标平台与即时同步。
- **归档回收站**：删除资源后自动归档保留快照，支持 JSON 快照预览、全局 Toast 一键撤销与随时恢复。

### 5. 原生交互与细节打磨
- **全局 Tab 状态与流量缓存**：跨页签切换不重复拉取，流量状态按订阅细粒度缓存与按需刷新。
- **深浅双模式无闪烁切换**：支持跟随系统 / 浅色 / 深色模式，借助 `WindowCrossFade` 实现丝滑过渡。
- **多语言即时切换**：内置简体中文、English、Русский（俄语）三语支持，应用内即时生效。
- **完整适配**：支持 iPhone / iPad 布局、动态字体（Dynamic Type）、减弱动态效果及降低透明度无障碍选项。

---

## 隐私与安全声明

- **纯客户端直连**：所有网络请求仅直接发往用户自行配置和托管的 Sub-Store 后端实例，**没有任何中间代理服务器或中转服务**。
- **零埋点、零遥测、零第三方 SDK**：不收集用户行为、崩溃日志或设备标识，应用内置零第三方库并包含完整的 `PrivacyInfo.xcprivacy` 隐私清单。
- **系统级凭据保护**：后端地址、路径凭据等敏感信息仅存储于本机 Apple Keychain，不上传至任何外部服务器。

---

## 安装与源码构建

### 方式一：下载无签名 IPA 自签安装（推荐）

1. 前往本仓库 **GitHub Releases** 页面，下载对应版本的无签名安装包（例如 `SubStoreNative-v1.0.0-unsigned.ipa`），并按 Release Notes 中的 `SHA-256` 校验文件完整性。
2. 使用任意 iOS 自签工具将 `.ipa` 签名并安装至 **iOS 18.0+** 真机设备：
   - [AltStore](https://altstore.io/) / [SideStore](https://sidestore.io/)
   - [Sideloadly](https://sideloadly.io/)
   - [TrollStore](https://github.com/opa334/TrollStore)（如设备系统版本支持）

### 方式二：从源码编译运行

#### 环境要求
- macOS + **Xcode 26+**（含 iOS 26 SDK，最低部署目标 iOS 18.0）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.40+

#### 生成工程并真机运行

```bash
git clone https://github.com/stevensead/Sub-Store-iOS.git
cd Sub-Store-iOS

# 1. 生成 Xcode 工程
xcodegen generate

# 2. 使用 Xcode 打开工程
open SubStoreNative.xcodeproj
```

在 Xcode 的 `Signing & Capabilities` 中选择你自己的 Apple Developer Team（若遇到 Bundle Identifier 冲突，可将 `org.substore.SubStoreNative` 修改为个人唯一标识），连接真机即可编译运行。

#### 命令行构建与测试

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

---

## 技术栈与架构

```text
Sub-Store-iOS/
├── project.yml                  # XcodeGen 工程描述文件
├── Config/                      # Shared / Debug / Release xcconfig
├── Scripts/                     # lint / 冒烟 / 发布辅助脚本
├── SubStoreNative/
│   ├── App/                     # 应用入口、全局状态、偏好与根视图
│   ├── Core/
│   │   ├── DesignSystem/        # 原生设计系统与代码高亮编辑器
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

---

## 致谢与开源许可

本项目基于 **[GNU General Public License v3.0 (GPL-3.0)](./LICENSE)** 开源发布。完整的版权归属与第三方声明请参阅 **[NOTICE](./NOTICE)**。

### 上游项目致谢
- [**Sub-Store**](https://github.com/sub-store-org/Sub-Store)（AGPL-3.0）—— 强大的订阅管理与转换后端服务。
- [**Sub-Store-Front-End**](https://github.com/sub-store-org/Sub-Store-Front-End)（GPL-3.0）—— 官方 Web 前端，本项目复用了其中的多客户端导出目标彩色图标素材并保持 GPL-3.0 协议一致。

### 第三方商标与图标声明
本项目中涉及的 Surge、Stash、mihomo / Clash Meta、Clash、Egern、Surfboard、Loon、Shadowrocket、Quantumult X、sing-box、V2Ray 等第三方客户端名称、商标及图标版权均归其各自权利人所有，仅用于标识订阅导出格式，不代表与任何权利人存在官方合作或背书关系。
