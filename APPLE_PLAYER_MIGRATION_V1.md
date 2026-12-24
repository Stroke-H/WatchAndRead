# 纯苹果播放器迁移 V1

日期：2026-10-16。改动标记：`APPLE-PLAYER-V1`。

## 目标与版本范围

将当前视频后端改为直接使用 Apple 的 AVPlayer、AVPlayerLayer 和 AVFoundation，不再通过 KSPlayer 封装，也不再使用 FFmpegKit 或其 Libav 系列库。

迁移前工作区已完成初始备份提交，本说明仅记录迁移后的实现状态；历史审查报告和本地快照不纳入版本控制。

## 已移除

- KSPlayer 的 coordinator、KSAVPlayer/KSMEPlayer、KSOptions、字幕模型及渲染宿主。
- FFmpegKit、Libavformat/Libavcodec/Libavutil/Libswscale 的导入和 C API 调用。
- FFmpeg 解码回退、软硬内核切换、全格式封面提取、FFmpeg 重封装。
- project.yml 和生成 Xcode 工程中的两项远程包依赖、强制 FFmpeg module map 编译选项，以及旧 Package.resolved。
- 视频 UI 中关于内置软解、SMB/FTP 客户端、RTMP/RTSP/SRT 播放和全格式兼容的正向能力宣传。

没有删除机器其他项目可能使用的 SDK 缓存；当前工程不再解析或链接它们。旧 Git 提交仍可用于回退，因此代码历史中仍能看到旧实现。

## 原生替换与保留

| 部分 | 当前实现 |
|---|---|
| 播放后端 | 一个 AVPlayer 维护当前 item，KVO/通知同步播放、缓冲、结束和失败状态 |
| 图层 | AVPlayerLayer 自动应用源轨道变换，避免自行重复旋转；活动槽位独占挂载 |
| 布局与联动 | 保留全屏、小说/漫画顶部嵌入、应用内浮窗、选集和原有布局参数；渲染视图销毁不负责停止播放 |
| 音乐互斥 | 继续使用 CoreStorage 中共同播放权和遥控路由；就绪、seek 和旧任务回调均受播放权/代数约束 |
| 系统事件 | 视频响应音频中断开始及旧音频设备断开，暂停并更新按钮状态 |
| 媒体探测 | AVAsset 异步读取尺寸、preferredTransform、nominalFrameRate、编码、可获取的色彩信息与音轨 |
| 帧率与画质 | 不配置固定 30fps 输出，也不在导入中增加转码；源帧率从轨道读取，真实播放表现需真机验证 |
| 封面 | AVAssetImageGenerator，应用 preferredTransform，限制缩略图尺寸，支持取消 |
| 音轨/内嵌字幕 | AVMediaSelectionGroup，覆盖系统可识别并允许选择的轨道；不承诺复杂 ASS/图形字幕兼容 |
| 外挂字幕 | 自有 SRT/WebVTT 文本解析和展示；不包含第三方字幕库，不支持 ASS 特效/图形字幕 |
| 导出 | AVAssetExportPresetPassthrough，仅系统可读且可导出为 MP4 的本地资源；失败不自动降至 1080p 有损转码，原文件不替换 |
| 遥测 | 网络码率/丢帧取自可用 accessLog；不再生成随机网速，系统未公开的实时渲染 FPS 明确标注未提供 |

为减少调用方改动，部分本地模型和界面类型暂保留 `Infuse…` 名称，它们是现有应用的数据/界面类型，不代表引入 Firecore Infuse SDK，也不再实现 FFmpeg 后端。

## 格式与导入变化

- 文件选择和 Wi-Fi 视频上传候选：MP4、MOV、M4V、3GP、3G2；扩展名不是编码兼容保证。
- 本地与相册导入先由 AVAsset 检查可播放性和视频轨道，不兼容时给出错误，不自动转换原片。
- 相册继续沿用原有 PhotoKit 原资源导出与 PhotosPicker current 回退的来源区分，本次没有改变其授权请求和导出表示策略。
- 视频流媒体/M3U 只接受 HTTP/HTTPS；视频 NAS 表单只提供 HTTP/WebDAV/Emby 文件直链类入口，实际是否可访问取决于服务器与认证。
- 旧库中的不兼容视频条目不批量删除，打开时显示原生不支持/加载失败提示。它们的源文件不会因为此次迁移被批量转换或删除。
- 其他模块的导入协议和资源文件保持现状。
- 应用内浮窗不等于离开 App 后的系统画中画；本次保留的是现有应用内嵌入/浮窗流程，没有新增系统 PiP 功能。

## 修改文件

1. `Sources/FeatureVideo/VideoPlayerEngine.swift`：原生播放状态、控制、轨道、字幕、播放权和清理。
2. `Sources/FeatureVideo/VideoSurfaceView.swift`：原生图层宿主与活动槽位。
3. `Sources/FeatureVideo/InfuseVideoDecodeEngine.swift`：保留数据模型，改为 Apple 元数据和封面服务，移除第三方管线。
4. `Sources/FeatureVideo/VideoTranscodeService.swift`：仅保留系统 passthrough 导出。
5. `Sources/FeatureVideo/VideoModule.swift`：入口、选择器、错误按钮和诊断文案；保留控件布局结构。
6. `Sources/FeatureVideo/InfuseImportChannels.swift`：视频格式/协议入口、上传格式限制、导入说明及扫描校验。
7. `Sources/CoreDesignSystem/DSTheme.swift`：新增文本字幕设计常量。
8. `Sources/CoreStorage/MediaModel.swift`：更新系统遥控路由注释，无模型格式迁移。
9. `Sources/WatchAndReadApp/WatchAndReadApp.swift`：外部打开原生视频预检。
10. `project.yml`、`WatchAndRead.xcodeproj/project.pbxproj`、删除旧锁定文件：去除 SDK 包及编译参数。
11. `README.md` 和本说明：更新当前播放器与历史报告的适用范围。

## 验证边界

- 执行完整 generic iOS Debug 编译，使用独立 DerivedData 目录，避免与用户 Xcode 共用 build.db。
- 编译通过且无迁移相关链接错误。
- 检查当前源码与工程不再引用 KSPlayer/FFmpegKit/Libav，检查最终链接命令和可执行文件是否残留相关库/符号。
- 没有新增或运行测试，没有进行真机/模拟器交互验收。编译通过不证明相册高帧率、HDR、电影模式、方向、字幕、切片/浮窗/音乐抢占等所有实际表现已经通过设备验收。
- 音乐引擎原有的 Swift 并发警告仍需单独处理，本次没有为迁移而修改音乐播放实现。

## 回退

需要回退时，应先保存之后新增的改动，再按本说明的文件范围成组恢复工程配置与播放器源码，避免只恢复一半造成无法编译。

这份说明仅确认上述两项播放器依赖的移除及替换范围，不等于整个 App 的素材、隐私或其他发布事项都已完成合规验收。
