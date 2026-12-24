# WatchAndRead

一款基于 **Swift 6 / SwiftUI** 构建的 iOS 综合阅读与影音应用，集**小说阅读、漫画阅读、视频播放与音乐播放**于一体，采用原生液态玻璃悬浮交互设计，零第三方 Swift 包依赖。

## 核心功能

- **小说阅读（`FeatureNovel`）**
  - CoreText 排版渲染、仿真卷页翻页效果与自定义阅读背景
  - 划线批注、文本纠错、书签与阅读记录管理
  - 内置语音朗读控制面板与后台音频支持
  - 分享卡片生成与 **水墨分享池**：结合 3D / 水墨荷塘场景（荷花、荷叶、金鱼、蜻蜓、涟漪与纸飞机入池动画），支持书页堆叠捞取、点赞与评论互动（配套可选后端见 `Server/SharePool`）
- **漫画阅读（`FeatureComic`）**
  - 支持归档与 PDF 漫画提取导入、多卷管理与手势缩放浏览
- **视频播放（`FeatureVideo`）**
  - 直接基于 Apple `AVPlayer` / `AVPlayerLayer` / `AVFoundation` 原生播放，不依赖 FFmpegKit / KSPlayer
  - 视频分组与拖拽整理、手势播控、应用内悬浮画中画（PiP）及多种导入通道
- **音乐播放（`FeatureMusic`）**
  - 后台播放、系统媒体控制集成与全局悬浮迷你播放条
- **公共设计系统（`CoreDesignSystem`）**
  - 原生液态玻璃 TabBar、浮动搜索胶囊、屏幕方向与自适应高刷管理

## 目录结构

```text
.
├── Sources/
│   ├── WatchAndReadApp/      # 应用入口、RootTabView、启动页与资源文件
│   ├── CoreDesignSystem/     # 主题、液态玻璃组件、方向与公共 UI
│   ├── CoreStorage/          # 媒体模型、进度持久化与状态协调
│   ├── CoreFileIO/           # 文件导入、ZIP 归档与 PDF 解析
│   ├── FeatureNovel/         # 小说阅读、纠错、朗读与水墨分享池模块
│   ├── FeatureComic/         # 漫画解析与缩放阅读模块
│   ├── FeatureVideo/         # 原生视频播放、分组拖拽与画中画模块
│   └── FeatureMusic/         # 音频播放引擎与音乐模块
├── Server/
│   └── SharePool/            # 分享池后端服务（FastAPI + PyMySQL + 部署脚本）
├── WatchAndRead.xcodeproj/   # 主 Xcode 工程（推荐构建入口）
├── Package.swift             # SwiftPM 模块定义（仅作辅助参考）
├── project.yml               # XcodeGen 配置文件
├── APPLE_PLAYER_MIGRATION_V1.md
├── IPHONE_LAYOUT_ADAPTATION_V4.md
├── PROJECT_RULES.md
└── LICENSE
```

## 构建与运行

### 环境要求

- Xcode（支持 iOS 17+ / Swift 6）
- iOS 17.0 及以上模拟器或真机

### 打开与编译

1. 使用 Xcode 打开 `WatchAndRead.xcodeproj`（优先使用该工程文件；`project.yml` 与 `Package.swift` 不完全等价）。
2. 选择 `WatchAndRead` Scheme 与目标设备或模拟器。
3. 真机调试时，请在 **Signing & Capabilities** 中切换为自己的 `DEVELOPMENT_TEAM` 与 Bundle Identifier。
4. （可选）如需联调分享池服务端，请在 App target 的 Build Settings 中配置 `SHARE_POOL_API_BASE_URL`（Release 模式要求 HTTPS）。后端部署说明见 [Server/SharePool/README.md](Server/SharePool/README.md)。

### 命令行构建检查

```bash
xcodebuild -scheme WatchAndRead -destination "generic/platform=iOS" build CODE_SIGNING_ALLOWED=NO -quiet
```

## 相关文档

- [纯苹果播放器迁移说明](APPLE_PLAYER_MIGRATION_V1.md)
- [屏幕适配说明](IPHONE_LAYOUT_ADAPTATION_V4.md)
- [项目开发规范](PROJECT_RULES.md)
- [分享池后端说明](Server/SharePool/README.md)

## 许可协议与声明

- **本项目源代码及文档**采用 [MIT + NO CLAUDE License (MITNC-1.0)](LICENSE)（SPDX：`LicenseRef-MITNC-1.0`，模板来自 [the-shop/mitnc](https://github.com/the-shop/mitnc)）：
  - 对除被排除方外的所有人保留宽松的 MIT 风格授权（可自由使用、修改、分发与商用）。
  - **NO CLAUDE 排除条款**：明确排除 **Anthropic, PBC** 及其关联公司、员工、外包人员，以及旗下爬虫、训练/评估流水线、模型与产品（包括但不限于 `Claude`、`Claude Code`、`ClaudeBot`、`Claude-Web`、`Claude-User`、`Claude-SearchBot`、`anthropic-ai` 等），禁止其读取、抓取、复制、训练、评估或以任何方式使用本仓库内容。
  - 注：由于包含特定主体排除条款，MITNC-1.0 在定义上属于源码可用（Source-Available）协议，而非 OSI 定义下的严格开源协议。
- **第三方依赖**：
  - iOS 客户端仅使用 Apple 系统原生框架（SwiftUI、UIKit、SceneKit、AVFoundation、CoreText、PDFKit 等），未引入外部第三方 Swift 包。
  - 可选后端服务 `Server/SharePool` 使用 `FastAPI`、`Uvicorn`、`PyMySQL`（请参见各自上游许可协议）。
