import SwiftUI
import UniformTypeIdentifiers
import PhotosUI
import Photos
import Network
import CoreDesignSystem
import CoreStorage
import CoreFileIO
import AVFoundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Infuse 视频导入途径枚举 (用于「导入须知」弹窗与菜单联动)
public enum InfuseImportChannelAction: String, CaseIterable, Identifiable, Sendable {
    case localFiles = "从「文件」或 iCloud 导入"
    case photoLibrary = "从系统「相册」导入"
    case wifiBrowserUpload = "Wi-Fi 浏览器无线传片"
    case networkShareNAS = "挂载 SMB / WebDAV / FTP"
    case streamURLOrM3U = "流媒体直链 / M3U 播放列表"
    case scanSharedFolder = "扫描 Finder / 数据线共享与外部传入"
    
    public var id: String { rawValue }
}

// MARK: - 相册视频零内存峰值原片直出模型 (Transferable + PHAssetResource 原生高帧率直提)
public struct InfusePhotoVideoFile: Transferable, Sendable {
    public let fileURL: URL
    
    public static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.fileURL)
        } importing: { received in
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PickedPhotosVideos", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let baseName = received.file.deletingPathExtension().lastPathComponent
            let destURL = tempDir.appendingPathComponent("\(baseName)_\(UUID().uuidString.prefix(5)).\(ext)")
            if FileManager.default.fileExists(atPath: destURL.path) {
                try? FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: received.file, to: destURL)
            return Self(fileURL: destURL)
        }
    }
    
    /// 优先通过 PhotoKit PHAssetResourceManager 直接提取相机未转码原片（完整保留 60fps / 119.88fps / 120fps / 240fps 高帧率与 HEVC 杜比视界），
    /// 避免系统 PhotosPicker 默认 `.automatic` 或慢动作合成管线将其强制压制为 30fps H.264。
    // [AUDIT-FIX-S11: 区分 PhotoKit 相机原片导出与 PhotosPicker 兼容流回退，分别标记真实导入来源]
    public static func exportOriginalVideo(from item: PhotosPickerItem) async throws -> (url: URL, isOriginalAsset: Bool)? {
        if let localID = item.itemIdentifier {
            // PhotosPicker grants access to the selected item without granting the app
            // read/write access to the whole library. Never interrupt import by asking
            // for broader authorization here; use PhotoKit only when already authorized.
            let authStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if authStatus == .authorized || authStatus == .limited {
                let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil)
                if let asset = fetchResult.firstObject {
                    let resources = PHAssetResource.assetResources(for: asset)
                    
                    // 相册来源一律优先取原始视频资源；不取 Photos 编辑版或导出渲染版。
                    let chosenResource = resources.first(where: { $0.type == .video })
                    
                    if let videoResource = chosenResource {
                        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PickedPhotosVideos", isDirectory: true)
                        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                        let origName = videoResource.originalFilename.isEmpty ? "Video.MOV" : videoResource.originalFilename
                        let origURL = URL(fileURLWithPath: origName)
                        let ext = origURL.pathExtension.isEmpty ? "MOV" : origURL.pathExtension
                        let baseName = origURL.deletingPathExtension().lastPathComponent
                        let destURL = tempDir.appendingPathComponent("\(baseName)_\(UUID().uuidString.prefix(5)).\(ext)")
                        if FileManager.default.fileExists(atPath: destURL.path) {
                            try? FileManager.default.removeItem(at: destURL)
                        }
                        let options = PHAssetResourceRequestOptions()
                        options.isNetworkAccessAllowed = true
                        do {
                            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                                PHAssetResourceManager.default().writeData(
                                    for: videoResource,
                                    toFile: destURL,
                                    options: options
                                ) { error in
                                    if let error = error {
                                        continuation.resume(throwing: error)
                                    } else {
                                        continuation.resume(returning: ())
                                    }
                                }
                            }
                            if Self.isUsableVideoFile(at: destURL) {
                                print("[InfusePhotoVideoFile] 相册导入来源=PhotoKit 原片，资源类型=\(videoResource.type)")
                                return (destURL, true)
                            }
                            try? FileManager.default.removeItem(at: destURL)
                        } catch {
                            try? FileManager.default.removeItem(at: destURL)
                            print("[InfusePhotoVideoFile] PHAssetResource 导出失败，尝试回退: \(error)")
                        }
                    }
                    
                }
            }
        }

        // 无 PhotoKit 整库授权或原片资源不可用时，使用 PhotosPicker 当前表示兜底。
        // Picker 的 .current 策略会尽可能避免转码；它是受系统授权范围约束的回退路径。
        let fallbackURL: URL?
        do {
            let contentTypes = item.supportedContentTypes.map(\.identifier).joined(separator: ",")
            print("[InfusePhotoVideoFile] 相册导入来源=PhotosPicker current，资源类型=\(contentTypes)")
            fallbackURL = try await item.loadTransferable(type: InfusePhotoVideoFile.self)?.fileURL
        } catch {
            print("[InfusePhotoVideoFile] PhotosPicker 文件传递失败: \(error)")
            throw error
        }
        guard let fallbackURL else { return nil }
        guard Self.isUsableVideoFile(at: fallbackURL) else {
            try? FileManager.default.removeItem(at: fallbackURL)
            throw CocoaError(.fileReadCorruptFile)
        }
        return (fallbackURL, false)
    }
    // [END AUDIT-FIX-S11]

    private static func isUsableVideoFile(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            return false
        }
        return size > 0
    }
}

// MARK: - 1. 导入须知弹窗 (InfuseImportGuideSheet - 支持小说/漫画/视频/音乐全模块)
public struct InfuseImportGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    public let mediaType: MediaType
    public let onSelectChannel: (InfuseImportChannelAction) -> Void
    
    public init(
        mediaType: MediaType = .video,
        onSelectChannel: @escaping (InfuseImportChannelAction) -> Void
    ) {
        self.mediaType = mediaType
        self.onSelectChannel = onSelectChannel
    }
    
    private var isDark: Bool { colorScheme == .dark }
    private var subtleBlockBg: Color { isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04) }
    private var subtleDividerColor: Color { isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08) }
    
    private struct GuideSection: Identifiable {
        let id = UUID()
        let badge: String
        let icon: String
        let title: String
        let subtitle: String
        let steps: [String]
        let tip: String
        let action: InfuseImportChannelAction
        let actionButtonTitle: String
    }
    
    private var accentColor: Color {
        switch mediaType {
        case .novel: return DSTheme.Colors.novelAccent
        case .comic: return DSTheme.Colors.comicAccent
        case .video: return DSTheme.Colors.videoAccent
        case .music: return DSTheme.Colors.musicAccent
        }
    }
    
    private var headerIcon: String {
        switch mediaType {
        case .novel: return "books.vertical.fill"
        case .comic: return "photo.stack.fill"
        case .video: return "sparkles.tv.fill"
        case .music: return "hifispeaker.2.fill"
        }
    }
    
    private var headerTitle: String {
        switch mediaType {
        case .novel: return "小说导入指南"
        case .comic: return "全能漫画导入与挂载指南"
        case .video: return "视频导入与在线播放指南"
        case .music: return "全能无损音乐导入与挂载指南"
        }
    }
    
    private var headerSubtitle: String {
        switch mediaType {
        case .novel: return "支持文件 / iCloud 与 Wi-Fi 传书 · 自动识别文本编码与章节"
        case .comic: return "支持 6 大导漫途径 · 压缩包流式解压 · 条漫长滚与双指无极缩放"
        case .video: return "支持 6 种导入方式 · Apple 原生播放 · 网络资源需兼容系统编码"
        case .music: return "支持 5 大导歌途径 · ID3 / FLAC 封面自动解析 · 后台锁屏播放"
        }
    }
    
    private var supportedFormatTags: [String] {
        switch mediaType {
        case .novel:
            return ["TXT", "EPUB", "MD", "UTF-8", "GB18030/GBK", "BIG5", "iCloud Drive", "Wi-Fi 传书"]
        case .comic:
            return ["CBZ", "ZIP", "PDF", "WEBP", "PNG", "JPG/JPEG", "HEIC", "WebDAV", "SMB/NAS", "HTTP 直链"]
        case .video:
            return ["MP4", "MOV", "M4V", "HTTP/HTTPS", "HLS/M3U8", "Apple 原生播放"]
        case .music:
            return ["FLAC", "WAV", "ALAC", "MP3", "M4A", "AAC", "M3U/M3U8", "WebDAV", "SMB/NAS", "HTTP 流"]
        }
    }
    
    private var guideSections: [GuideSection] {
        switch mediaType {
        case .novel:
            return [
                GuideSection(
                    badge: "最常用 · 本地与 iCloud 图书",
                    icon: "folder.fill.badge.plus",
                    title: "1. 从「文件」App / iCloud Drive / U盘导入",
                    subtitle: "适用：设备本地保存的 TXT / EPUB 电子书、iCloud Drive、外接 U 盘与已挂载的 SMB 共享目录",
                    steps: [
                        "第一步：若书籍保存在 iCloud Drive 或云端目录中，请先在系统「文件」App 内确认已下载到本地。",
                        "第二步：点击右上角「导入 -> 从文件或 iCloud 导入」，在系统文件选择器中勾选一个或多个 TXT / EPUB 文件。",
                        "第三步：系统将自动识别 UTF-8、GB18030、GBK、BIG5 等文本编码并提取全书章节目录入库。"
                    ],
                    tip: "提示：内置多模式章节识别引擎，无论是传统章回体还是现代分卷格式均可秒级生成目录。",
                    action: .localFiles,
                    actionButtonTitle: "立即从「文件」选择书籍"
                ),
                GuideSection(
                    badge: "免数据线 · 电脑无线局域网极速传书",
                    icon: "wifi.circle.fill",
                    title: "2. Wi-Fi 浏览器无线传书",
                    subtitle: "适用：从 Mac / Windows 电脑或另一台设备无线批量传输 TXT / EPUB 小说文件",
                    steps: [
                        "第一步：确保您的手机与电脑连接在同一个局域网 Wi-Fi 下（或手机开启个人热点供电脑连接）。",
                        "第二步：点击导入菜单中的「Wi-Fi 浏览器无线传书」，弹窗会自动启动局域网传输服务并显示专属网址（如 http://192.168.1.x:8088）。",
                        "第三步：在电脑浏览器输入该网址，直接将电脑上的小说文件拖拽到网页能量球中即可极速上传并自动分章入库！"
                    ],
                    tip: "提示：支持一次性拖拽数十本 TXT / EPUB 电子书连续上传，零配置免装任何客户端。",
                    action: .wifiBrowserUpload,
                    actionButtonTitle: "开启 Wi-Fi 浏览器无线传书"
                )
            ]
        case .comic:
            return [
                GuideSection(
                    badge: "最常用 · 本地与 iCloud 漫画包",
                    icon: "folder.fill.badge.plus",
                    title: "1. 从「文件」App / iCloud Drive / U盘导入",
                    subtitle: "适用：设备本地保存的 CBZ / ZIP 漫画包、PDF 画集、高清条漫长图或 iCloud Drive 文件",
                    steps: [
                        "第一步：点击右上角「导入 -> 从文件或 iCloud 导入」，在系统文件选择器中找到漫画归档包或图片。",
                        "第二步：勾选一个或多个漫画文件（支持 CBZ、ZIP、PDF、PNG、JPG、WEBP）。",
                        "第三步：系统将自动流式扫描压缩包内画页数量、提取首张彩页作为高清封面并加入漫阁。"
                    ],
                    tip: "提示：支持系统「文件」App 已挂载的局域网 SMB 服务器目录直接点选导入。",
                    action: .localFiles,
                    actionButtonTitle: "立即从「文件」选择漫画"
                ),
                GuideSection(
                    badge: "免数据线 · 电脑无线局域网极速传漫",
                    icon: "wifi.circle.fill",
                    title: "2. Wi-Fi 浏览器无线传漫",
                    subtitle: "适用：从 Mac / Windows 电脑无线批量传输数百 MB 的 CBZ / ZIP / PDF 高清漫画包",
                    steps: [
                        "第一步：确保手机与电脑连接在同一个局域网 Wi-Fi 下。",
                        "第二步：点击导入菜单中的「Wi-Fi 浏览器无线传漫」，在电脑浏览器打开弹窗显示的 http://... 网址。",
                        "第三步：直接把电脑上的多个 CBZ / ZIP / PDF 漫画包拖拽进网页能量球，上传完毕即自动提取封面并入库！"
                    ],
                    tip: "提示：采用流式直写沙盒技术，连续传输多个大体积单行本漫画包也不会占用额外内存。",
                    action: .wifiBrowserUpload,
                    actionButtonTitle: "开启 Wi-Fi 浏览器无线传漫"
                ),
                GuideSection(
                    badge: "私有漫库 · NAS 远程按需加载",
                    icon: "externaldrive.connected.to.line.below.fill",
                    title: "3. 挂载家庭 NAS / 局域网漫库 (WebDAV / SMB)",
                    subtitle: "适用：群晖 Synology、极空间、绿联 NAS、Komga / Kavita WebDAV 远程漫画库",
                    steps: [
                        "第一步：点击导入菜单中的「挂载 NAS / 局域网共享」，选择 WebDAV 或 SMB 协议。",
                        "第二步：填写 NAS 服务器 IP、端口、用户名与密码。",
                        "第三步：填写远程漫画文件路径（如 /dav/Comics/古典水墨分镜集.cbz），点击「挂载并立即看漫」，打开时将自动流式拉取并解压缓存画页！"
                    ],
                    tip: "提示：解压后的高清画页均由 MediaImageCache 内存池管理，支持 120Hz 双指无极缩放与条漫顺滑长滚。",
                    action: .networkShareNAS,
                    actionButtonTitle: "去配置 SMB / WebDAV 漫库"
                ),
                GuideSection(
                    badge: "手机相册 · 多张插画一键合成画册",
                    icon: "photo.on.rectangle.angled",
                    title: "4. 从系统「相册」多图合成漫画册",
                    subtitle: "适用：将保存在系统相册中的多张连载条漫、分镜手稿或高清插画一键打包为独立画册",
                    steps: [
                        "第一步：点击导入菜单中的「从系统相册导入画集」，调起系统原生相册多选器。",
                        "第二步：按顺序勾选多张漫画图片或插画，点击右上角「添加」。",
                        "第三步：应用会自动按选定顺序构建多页高分画册，并以第一张图片作为漫阁封面。"
                    ],
                    tip: "提示：非常适合整理保存在手机相册中的短篇条漫、摄影集或分镜设计稿。",
                    action: .photoLibrary,
                    actionButtonTitle: "从系统「相册」选择图片"
                ),
                GuideSection(
                    badge: "在线直链 · 远程漫画包与多图直链",
                    icon: "link.circle.fill",
                    title: "5. 在线漫画包 / 多图直链批量导入",
                    subtitle: "适用：HTTP / HTTPS 漫画包直链（.cbz / .zip / .pdf）或多行图片 URL 合成在线画册",
                    steps: [
                        "第一步：复制在线 CBZ/ZIP/PDF 的直链 URL，或复制多行高清图片 URL。",
                        "第二步：点击导入菜单中的「添加在线直链 / 多图列表」，选择单条链接或多图合集模式并粘贴。",
                        "第三步：点击「添加并立即看漫」，阅读器将自动拉取远程画页并呈现高清分镜。"
                    ],
                    tip: "提示：在「多行列表」模式下粘贴多张图片直链，可自动合成为一本多页连载画册。",
                    action: .streamURLOrM3U,
                    actionButtonTitle: "去添加漫画直链或多图列表"
                ),
                GuideSection(
                    badge: "有线高速 · 整套单行本极速拷入",
                    icon: "cable.connector.horizontal",
                    title: "6. Finder / iTunes 数据线传漫 & 跨应用打开",
                    subtitle: "适用：使用数据线从电脑 Finder / iTunes 批量拷入整套 CBZ / ZIP / PDF 漫画单行本",
                    steps: [
                        "方式 A（跨应用直接发入）：在系统「文件」App 或 AirDrop 中选中漫画包，选择「用 WatchAndRead 打开」。",
                        "方式 B（电脑数据线直拷）：用数据线连接电脑，在 Finder / iTunes 文件共享中将漫画包拖入 WatchAndRead 目录。",
                        "第三步：点击导入菜单中的「扫描数据线 / 外部传入目录」，一键批量提取封面并入库！"
                    ],
                    tip: "提示：数据线直拷数十卷高清全彩漫画包仅需数秒。",
                    action: .scanSharedFolder,
                    actionButtonTitle: "立即扫描共享目录与收件箱"
                )
            ]
        case .music:
            return [
                GuideSection(
                    badge: "最常用 · 本地与 iCloud 无损音频",
                    icon: "folder.fill.badge.plus",
                    title: "1. 从「文件」App / iCloud Drive / U盘导入",
                    subtitle: "适用：设备本地保存的 FLAC / WAV / ALAC / MP3 / M4A 音乐、iCloud Drive 与外接 U 盘",
                    steps: [
                        "第一步：点击右上角「导入 -> 从文件或 iCloud 导入」，在系统文件选择器中找到音频文件。",
                        "第二步：勾选一首或多首音乐文件（支持 FLAC、WAV、ALAC、MP3、M4A、AAC）。",
                        "第三步：系统将自动解析内嵌 ID3 / FLAC 歌名、艺术家、时长与高清专辑封面并加入乐库。"
                    ],
                    tip: "提示：支持后台伴读播放与系统锁屏控制中心切歌、拖拽进度。",
                    action: .localFiles,
                    actionButtonTitle: "立即从「文件」选择音乐"
                ),
                GuideSection(
                    badge: "免数据线 · 电脑无线局域网极速传歌",
                    icon: "wifi.circle.fill",
                    title: "2. Wi-Fi 浏览器无线传歌",
                    subtitle: "适用：从 Mac / Windows 电脑无线批量传输整张 FLAC / WAV 无损专辑或 MP3 曲目",
                    steps: [
                        "第一步：确保手机与电脑连接在同一个局域网 Wi-Fi 下。",
                        "第二步：点击导入菜单中的「Wi-Fi 浏览器无线传歌」，在电脑浏览器输入弹窗显示的 http://... 网址。",
                        "第三步：直接将电脑上的整张专辑音频文件拖拽到网页能量球中，上传后自动提取内嵌专辑封面与歌手信息入库！"
                    ],
                    tip: "提示：支持一次性拖拽多首无损曲目连续上传，自动构建个人高解析度乐库。",
                    action: .wifiBrowserUpload,
                    actionButtonTitle: "开启 Wi-Fi 浏览器无线传歌"
                ),
                GuideSection(
                    badge: "私有云音乐 · 零占用手机存储无损串流",
                    icon: "externaldrive.connected.to.line.below.fill",
                    title: "3. 挂载家庭 NAS / 局域网乐库 (WebDAV / SMB)",
                    subtitle: "适用：群晖 Synology、极空间、绿联 NAS、Navidrome 或标准 WebDAV 私有音乐服务器",
                    steps: [
                        "第一步：点击导入菜单中的「挂载 NAS / 局域网共享」，选择 WebDAV 或 SMB 协议。",
                        "第二步：填写家庭 NAS 的 IP 或域名、端口、用户名与密码。",
                        "第三步：填写远程音频路径（如 /dav/Music/Bach_Prelude_BWV846.flac），点击「挂载并立即串流播放」，即可免下载直接通过 HTTP Range 串流听歌！"
                    ],
                    tip: "提示：支持一边串流播放 NAS 中的古典/轻音乐，一边切换到「小说」或「漫画」沉浸伴读。",
                    action: .networkShareNAS,
                    actionButtonTitle: "去配置 SMB / WebDAV 乐库"
                ),
                GuideSection(
                    badge: "在线直链 · 音频流与 M3U 歌单批量导入",
                    icon: "link.circle.fill",
                    title: "4. 在线音频直链 / M3U 歌单批量导入",
                    subtitle: "适用：HTTP / HTTPS 音频直链（.flac / .mp3 / .wav / .m4a / .m3u8）与 #EXTM3U 音乐播放列表",
                    steps: [
                        "第一步：复制在线音频直链 URL 或一整段 #EXTM3U 格式的音乐歌单文本。",
                        "第二步：点击导入菜单中的「添加在线直链 / M3U 歌单」，切换单曲直链或 M3U 歌单批量解析模式并粘贴。",
                        "第三步：点击「添加并立即播放」即可免下载秒开听歌，M3U 歌单可一键将全部曲目批量加入乐库。"
                    ],
                    tip: "提示：AVPlayer 原生支持 HTTP 分片缓冲与 HLS 音频流，锁屏状态下依然稳定连续播放。",
                    action: .streamURLOrM3U,
                    actionButtonTitle: "去添加音频直链或 M3U 歌单"
                ),
                GuideSection(
                    badge: "有线高速 · Hi-Res 母带专辑直拷",
                    icon: "cable.connector.horizontal",
                    title: "5. Finder / iTunes 数据线传歌 & 跨应用打开",
                    subtitle: "适用：使用数据线从电脑 Finder / iTunes 批量拷入大型无损音乐专辑，或通过 AirDrop 导入",
                    steps: [
                        "方式 A（跨应用直接发入）：在系统「文件」App 或 AirDrop 中选中音频文件，选择「用 WatchAndRead 打开」。",
                        "方式 B（电脑数据线直拷）：用数据线连接电脑，在 Finder / iTunes 文件共享中将音乐拖入 WatchAndRead 文件夹。",
                        "第三步：点击导入菜单中的「扫描数据线 / 外部传入目录」，自动批量解析专辑封面入库！"
                    ],
                    tip: "提示：适合快速导入数 GB 的 Hi-Res FLAC / WAV 无损古典与原声大碟。",
                    action: .scanSharedFolder,
                    actionButtonTitle: "立即扫描共享目录与收件箱"
                )
            ]
        case .video:
            return [
                GuideSection(
                    badge: "最常用 · 本地与 iCloud 文件",
                    icon: "folder.fill.badge.plus",
                    title: "1. 从「文件」App / iCloud Drive / U盘导入",
                    subtitle: "适用：设备本地保存的视频、iCloud Drive、外接 Type-C U盘/移动硬盘",
                    steps: [
                        "第一步：若视频保存在 iCloud Drive 或外部云端目录中，请先在系统「文件」App 内将视频「下载到本地」（注意：未下载的云端占位文件大小为 0 字节，无法直接解码）。",
                        "第二步：点击右上角「导入 -> 从文件或 iCloud 导入」，在弹出的系统文件选择器中切换至「浏览」页签，找到对应目录或外接 U 盘。",
                        "第三步：选择 MOV、MP4、M4V 等兼容视频。播放和封面解析由 Apple 系统框架完成，实际支持取决于视频内部编码。"
                    ],
                    tip: "提示：文件导入会拷贝到 App，占用本机空间。在线播放可使用下方「NAS 视频直链」或「流媒体直链」，播放仍会产生缓冲。",
                    action: .localFiles,
                    actionButtonTitle: "立即从「文件」选择视频"
                ),
                GuideSection(
                    badge: "免数据线 · 电脑无线局域网极速传片",
                    icon: "wifi.circle.fill",
                    title: "2. Wi-Fi 浏览器无线传片",
                    subtitle: "适用：从电脑或另一台设备无线传输 MP4 / MOV / M4V 等兼容视频",
                    steps: [
                        "第一步：确保您的手机与电脑连接在同一个局域网 Wi-Fi 下（或手机开启个人热点供电脑连接）。",
                        "第二步：点击导入菜单中的「Wi-Fi 浏览器无线传片」，弹窗会自动启动局域网传输服务并显示专属网址（如 http://192.168.1.x:8088）。",
                        "第三步：在电脑浏览器（Chrome / Safari / Edge）地址栏输入该网址，直接将电脑上的视频文件拖拽到网页能量球中即可高速上传，充满后自动飞入手机影库！"
                    ],
                    tip: "提示：支持一次性拖拽多个不同格式的视频文件，采用流式直写沙盒技术，即使传输数 GB 的 4K 视频也不会占用额外内存。",
                    action: .wifiBrowserUpload,
                    actionButtonTitle: "开启 Wi-Fi 浏览器无线传片"
                ),
                GuideSection(
                    badge: "NAS 视频 · HTTP/HTTPS 在线播放",
                    icon: "externaldrive.connected.to.line.below.fill",
                    title: "3. 添加 NAS 的 HTTP/HTTPS 视频直链",
                    subtitle: "适用：能提供 HTTP/HTTPS 视频文件直链的 NAS 或 WebDAV 服务；不支持挂载、浏览共享目录",
                    steps: [
                        "第一步：在 NAS 中取得可直接访问视频文件的 HTTP/HTTPS 地址；纯苹果视频版本不提供 SMB/FTP 直连。",
                        "第二步：填写服务器地址、端口；建议启用 HTTPS。此功能仅保存单个视频地址，不会扫描 NAS 片库。",
                        "第三步：填写兼容视频文件路径（如 /dav/Videos/video.mp4），添加后交由 Apple AVPlayer 播放。"
                    ],
                    tip: "限制：仅播放系统兼容的封装、视频和音频编码，不自动转码。服务器需允许直接读取媒体；自定义请求头、网页登录、Emby/Jellyfin 登录与 DRM 授权未接入，填写账号密码也不保证认证成功。SMB 可先通过系统「文件」连接并下载后导入；FTP 需另行下载。局域网资源需处于同网或可达的 VPN 环境，文件拖动进度通常需要服务器支持 HTTP Range。",
                    action: .networkShareNAS,
                    actionButtonTitle: "去配置 HTTP/HTTPS 视频来源"
                ),
                GuideSection(
                    badge: "手机相册 · 杜比视界与实拍视频",
                    icon: "photo.on.rectangle.angled",
                    title: "4. 从系统「相册」导入视频",
                    subtitle: "适用：iPhone 相机拍摄的 4K 60fps 杜比视界 (Dolby Vision) 视频与系统相册保存的影片",
                    steps: [
                        "第一步：点击导入菜单中的「从系统相册导入」，调起系统原生相册视频选择器。",
                        "第二步：勾选您需要导入的一个或多个视频，点击右上角「添加」。",
                        "第三步：系统将自动导出原画视频流并解析 HDR / 杜比视界色彩元数据，生成高清封面加入影库。"
                    ],
                    tip: "提示：支持保留 iPhone 原生拍摄的 10-bit HLG / Dolby Vision 动态范围并在播放器中硬解渲染。",
                    action: .photoLibrary,
                    actionButtonTitle: "从系统「相册」选择视频"
                ),
                GuideSection(
                    badge: "在线直链 · 直播流与播放列表",
                    icon: "link.circle.fill",
                    title: "5. 视频 / HLS 直链与 M3U 列表",
                    subtitle: "适用：HTTP/HTTPS 兼容视频直链、HLS (.m3u8) 与 #EXTM3U 播放列表",
                    steps: [
                        "第一步：复制以 http:// 或 https:// 开头的视频直链，或仅包含这些协议的 #EXTM3U 列表。",
                        "第二步：点击导入菜单中的「流媒体直链 / M3U 列表」，切换「单条流媒体直链」或「M3U 播放列表批量解析」模式并点击「粘贴」。",
                        "第三步：单条模式粘贴视频或 HLS（.m3u8）地址；批量模式粘贴 M3U 列表正文或多行完整 HTTP/HTTPS 地址，再选择播放或仅加入影库。"
                    ],
                    tip: "限制：需为可直接访问的媒体地址，网页分享链接不能直接播放。仅支持系统兼容的编码和 HLS，不支持 RTMP/RTSP/SRT、自动转码、自定义请求头或 DRM 授权。批量模式不下载远程 M3U 列表，不解析相对地址；HLS 清单应交给单条模式播放。链接过期或断网后可能无法播放，直播能否暂停、回看和拖动取决于源站。",
                    action: .streamURLOrM3U,
                    actionButtonTitle: "去添加直链或 M3U 列表"
                ),
                GuideSection(
                    badge: "有线高速 · 原画视频与跨应用投送",
                    icon: "cable.connector.horizontal",
                    title: "6. Finder / iTunes 数据线传片 & 跨应用打开",
                    subtitle: "适用：使用数据线从 Mac Finder / Windows iTunes 拷入大体积 4K 视频，或通过 AirDrop「用其他应用打开」",
                    steps: [
                        "方式 A（跨应用直接发入）：在系统「文件」App、Safari 下载或 Mac AirDrop 中选中视频，点击「分享 / 用其他应用打开」，选择「WatchAndRead」，视频会自动入库。",
                        "方式 B（电脑数据线直拷）：用数据线将 iPhone 连接至电脑，在 Mac「访达 (Finder) -> 手机 -> 文件 -> WatchAndRead」或 Windows「iTunes -> 文件共享」中，直接把电脑上的视频拖入 WatchAndRead 文件夹。",
                        "第三步：拖入完成后，点击导入菜单中的「扫描 Finder / 共享目录」，应用会自动扫描所有新拷入的视频并批量生成封面入库！"
                    ],
                    tip: "提示：数据线直拷速度可达数百 MB/s，适合快速导入大体积 4K Remux 无损视频文件。",
                    action: .scanSharedFolder,
                    actionButtonTitle: "立即扫描共享目录与收件箱"
                )
            ]
        }
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                DSTheme.Colors.background.ignoresSafeArea()
                
                LinearGradient(
                    colors: [
                        accentColor.opacity(isDark ? 0.16 : 0.08),
                        Color.clear
                    ],
                    startPoint: .top,
                    endPoint: .center
                )
                .ignoresSafeArea()
                
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: DSTheme.Spacing.lg) {
                        // 顶部总览横幅
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(accentColor.opacity(isDark ? 0.2 : 0.12))
                                        .frame(width: 48, height: 48)
                                    Image(systemName: headerIcon)
                                        .font(.system(size: 22, weight: .bold))
                                        .foregroundStyle(accentColor)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(headerTitle)
                                        .font(.system(.headline, design: .rounded, weight: .bold))
                                        .foregroundStyle(DSTheme.Colors.primaryText)
                                    Text(headerSubtitle)
                                        .font(.system(size: 12))
                                        .foregroundStyle(DSTheme.Colors.secondaryText)
                                }
                            }
                            
                            // 支持的格式胶囊墙
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(supportedFormatTags, id: \.self) { tag in
                                        Text(tag)
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .foregroundStyle(accentColor)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(accentColor.opacity(isDark ? 0.16 : 0.12), in: Capsule())
                                    }
                                }
                            }
                        }
                        .padding(DSTheme.Spacing.md)
                        .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
                        
                        // 导入方式分步详解卡片
                        ForEach(guideSections) { section in
                            VStack(alignment: .leading, spacing: 12) {
                                // 顶部标签
                                HStack {
                                    Text(section.badge)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(accentColor)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(accentColor.opacity(isDark ? 0.16 : 0.12), in: Capsule())
                                    Spacer()
                                }
                                
                                // 标题与副标题
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: section.icon)
                                        .font(.system(size: 22, weight: .bold))
                                        .foregroundStyle(accentColor)
                                        .frame(width: 28)
                                    
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(section.title)
                                            .font(.system(size: 16, weight: .bold, design: .rounded))
                                            .foregroundStyle(DSTheme.Colors.primaryText)
                                        Text(section.subtitle)
                                            .font(.system(size: 12))
                                            .foregroundStyle(DSTheme.Colors.secondaryText)
                                            .lineSpacing(2)
                                    }
                                }
                                
                                Divider().overlay(subtleDividerColor)
                                
                                // 操作步骤列表
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(Array(section.steps.enumerated()), id: \.offset) { idx, stepText in
                                        HStack(alignment: .top, spacing: 8) {
                                            Text("\(idx + 1)")
                                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                                .foregroundStyle(.white)
                                                .frame(width: 18, height: 18)
                                                .background(accentColor, in: Circle())
                                                .padding(.top, 1)
                                            
                                            Text(stepText)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(DSTheme.Colors.primaryText.opacity(0.9))
                                                .lineSpacing(3)
                                        }
                                    }
                                }
                                
                                // 贴士
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "lightbulb.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(DSTheme.Colors.warning)
                                        .padding(.top, 2)
                                    Text(section.tip)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(DSTheme.Colors.secondaryText)
                                        .lineSpacing(2)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(subtleBlockBg, in: RoundedRectangle(cornerRadius: 10))
                                
                                // 快捷跳转执行按钮
                                Button {
                                    let targetAction = section.action
                                    dismiss()
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                        onSelectChannel(targetAction)
                                    }
                                } label: {
                                    HStack {
                                        Text(section.actionButtonTitle)
                                            .font(.system(size: 13, weight: .bold, design: .rounded))
                                        Spacer()
                                        Image(systemName: "arrow.right.circle.fill")
                                            .font(.system(size: 15))
                                    }
                                    .foregroundStyle(isDark ? Color.white : accentColor)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(accentColor.opacity(isDark ? 0.24 : 0.12), in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .strokeBorder(accentColor.opacity(isDark ? 0.55 : 0.35), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(DSTheme.Spacing.md)
                            .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
                        }
                    }
                    .padding(.horizontal, DSTheme.Spacing.md)
                    .padding(.vertical, DSTheme.Spacing.md)
                    .padding(.bottom, DSTheme.Spacing.xl)
                }
            }
            .navigationTitle("导入须知与操作指南")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(accentColor)
                }
            }
        }
    }
}

// MARK: - 2. Infuse Wi-Fi 浏览器无线传输服务 (基于 Network NWListener 真实 HTTP 局域网传输，支持小说/漫画/视频/音乐)
@Observable
@MainActor
public final class InfuseWiFiUploadServer {
    public var isRunning: Bool = false
    public var serverURLString: String = ""
    public var statusMessage: String = "准备就绪"
    public var uploadedFiles: [String] = []
    public var isReceivingFile: Bool = false
    public var mediaType: MediaType = .video
    
    private var listener: NWListener?
    private let port: UInt16 = 8088
    public var onVideoFileReceived: ((URL) async -> Void)?
    
    // [AUDIT-FIX-S06: 追踪所有活跃连接并在 stopServer 时主动彻底取消，防止已接入连接在页面关闭后偷跑]
    private var activeConnections: [NWConnection] = []
    // [END AUDIT-FIX-S06]
    
    public init(mediaType: MediaType = .video) {
        self.mediaType = mediaType
    }
    
    public func startServer() {
        stopServer()
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let currentMediaType = self.mediaType
        
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: nwPort)
            self.listener = listener
            
            let ip = Self.localWiFiIPv4Address() ?? "127.0.0.1"
            self.serverURLString = "http://\(ip):\(port)"
            self.isRunning = true
            self.statusMessage = "服务运行中 · 请在电脑浏览器打开上方地址"
            
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor [weak self] in
                    self?.handleConnection(connection, mediaType: currentMediaType)
                }
            }
            listener.start(queue: .global(qos: .userInitiated))
        } catch {
            self.isRunning = false
            self.statusMessage = "启动局域网服务失败: \(error.localizedDescription)"
        }
    }
    
    public func stopServer() {
        listener?.cancel()
        listener = nil
        // [AUDIT-FIX-S06: 主动取消所有处于已连接/传输中的连接]
        for conn in activeConnections {
            conn.cancel()
        }
        activeConnections.removeAll()
        // [END AUDIT-FIX-S06]
        isRunning = false
    }
    
    private func handleConnection(_ connection: NWConnection, mediaType: MediaType) {
        // [AUDIT-FIX-S06: 注册活跃连接]
        activeConnections.append(connection)
        // [END AUDIT-FIX-S06]
        connection.start(queue: .global(qos: .userInitiated))
        receiveHTTPRequest(on: connection, mediaType: mediaType)
    }
    
    private func receiveHTTPRequest(on connection: NWConnection, mediaType: MediaType) {
        let delimiter = Data("\r\n\r\n".utf8)
        
        @Sendable func readMoreHeader(accumulated: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
                guard let self = self else {
                    connection.cancel()
                    return
                }
                var updatedBuffer = accumulated
                if let data = data, !data.isEmpty {
                    updatedBuffer.append(data)
                    if let range = updatedBuffer.range(of: delimiter) {
                        let headerData = updatedBuffer.subdata(in: 0..<range.lowerBound)
                        let initialBody = updatedBuffer.subdata(in: range.upperBound..<updatedBuffer.count)
                        let headerString = String(data: headerData, encoding: .utf8) ?? ""
                        self.routeHTTPRequest(headerString: headerString, initialBody: initialBody, on: connection, mediaType: mediaType)
                        return
                    }
                }
                if isComplete || error != nil || updatedBuffer.count > 262_144 {
                    connection.cancel()
                } else {
                    readMoreHeader(accumulated: updatedBuffer)
                }
            }
        }
        
        readMoreHeader(accumulated: Data())
    }
    
    nonisolated private func routeHTTPRequest(headerString: String, initialBody: Data, on connection: NWConnection, mediaType: MediaType) {
        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            connection.cancel()
            return
        }
        let parts = requestLine.components(separatedBy: " ")
        guard parts.count >= 2 else {
            connection.cancel()
            return
        }
        let method = parts[0].uppercased()
        let pathAndQuery = parts[1]
        
        if method == "GET" {
            let html = Self.webUploaderHTML(for: mediaType)
            let bodyData = Data(html.utf8)
            let responseHeader = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
            var payload = Data(responseHeader.utf8)
            payload.append(bodyData)
            connection.send(content: payload, completion: .contentProcessed { _ in
                connection.cancel()
            })
        } else if method == "POST" && pathAndQuery.hasPrefix("/upload") {
            // 解析 Content-Length 与文件名
            let contentLength: Int64 = {
                for line in lines.dropFirst() {
                    if line.lowercased().hasPrefix("content-length:") {
                        let valStr = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                        if let parsed = Int64(valStr) {
                            return parsed
                        }
                    }
                }
                return 0
            }()
            
            let fallbackExt: String = {
                switch mediaType {
                case .novel: return "txt"
                case .comic: return "cbz"
                case .video: return "mp4"
                case .music: return "flac"
                }
            }()
            
            let safeFileName: String = {
                if let urlComps = URLComponents(string: "http://localhost\(pathAndQuery)"),
                   let queryName = urlComps.queryItems?.first(where: { $0.name == "filename" })?.value,
                   !queryName.isEmpty {
                    return (queryName as NSString).lastPathComponent
                }
                return "Uploaded_\(Int(Date().timeIntervalSince1970)).\(fallbackExt)"
            }()
            
            if mediaType == .video && !InfuseSupportedFormats.isSupportedVideo(extension: (safeFileName as NSString).pathExtension) {
                let response = "HTTP/1.1 415 Unsupported Media Type\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                return
            }

            let subfolder: String = {
                switch mediaType {
                case .novel: return "ImportedMedia/Novels"
                case .comic: return "ImportedMedia/Comics"
                case .video: return "Videos"
                case .music: return "ImportedMedia/Musics"
                }
            }()
            
            let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let targetDir = docsDir.appendingPathComponent(subfolder, isDirectory: true)
            try? FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
            // [AUDIT-FIX-S05 & S06: Wi-Fi 上传安全性增强：大小限制、临时文件暂存、长度校验与失败回退]
            let maxUploadSize: Int64 = 10 * 1024 * 1024 * 1024 // 10GB 保护上限
            if contentLength > maxUploadSize {
                let resp = "HTTP/1.1 413 Payload Too Large\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(resp.utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }
            
            let tempFileURL = targetDir.appendingPathComponent(".tmp_upload_\(UUID().uuidString)_\(safeFileName)")
            FileManager.default.createFile(atPath: tempFileURL.path, contents: nil)
            
            guard let fileHandle = try? FileHandle(forWritingTo: tempFileURL) else {
                let resp = "HTTP/1.1 500 Internal Server Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(resp.utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }
            
            var initialWriteFailed = false
            let initialReceivedBytes: Int64 = {
                if !initialBody.isEmpty {
                    do {
                        try fileHandle.write(contentsOf: initialBody)
                        return Int64(initialBody.count)
                    } catch {
                        initialWriteFailed = true
                        return 0
                    }
                }
                return 0
            }()
            
            if initialWriteFailed {
                try? fileHandle.close()
                try? FileManager.default.removeItem(at: tempFileURL)
                let resp = "HTTP/1.1 500 Disk Write Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(resp.utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }
            
            Task { @MainActor [weak self] in
                self?.isReceivingFile = true
                self?.statusMessage = "正在接收: \(safeFileName)..."
            }
            
            @Sendable func finishUpload(totalBytes: Int64) {
                try? fileHandle.close()
                
                // 校验实际接收长度：声明了 Content-Length 时必须严格匹配
                let isLengthValid = (contentLength <= 0 || totalBytes >= contentLength)
                if !isLengthValid {
                    try? FileManager.default.removeItem(at: tempFileURL)
                    let resp = "HTTP/1.1 400 Incomplete Upload\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(resp.utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                    Task { @MainActor [weak self] in
                        self?.isReceivingFile = false
                        self?.statusMessage = "上传中断: \(safeFileName)"
                    }
                    return
                }
                
                // IMPORT-DUPLICATE-V1: Keep every upload separate until the user confirms admission.
                let committedURL: URL
                do {
                    committedURL = try FileImportService.shared.moveSharedImport(
                        from: tempFileURL, to: targetDir, fileName: safeFileName
                    )
                } catch {
                    try? FileManager.default.removeItem(at: tempFileURL)
                    let resp = "HTTP/1.1 500 Commit Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(resp.utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                    Task { @MainActor [weak self] in
                        self?.isReceivingFile = false
                        self?.statusMessage = "入库失败: \(safeFileName)"
                    }
                    return
                }
                
                let json = #"{"status":"ok"}"#
                let resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(json.utf8.count)\r\nConnection: close\r\n\r\n\(json)"
                connection.send(content: Data(resp.utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.isReceivingFile = false
                    self.uploadedFiles.insert(safeFileName, at: 0)
                    self.statusMessage = "已接收: \(safeFileName)"
                    await self.onVideoFileReceived?(committedURL)
                }
            }
            
            if contentLength > 0 && initialReceivedBytes >= contentLength {
                finishUpload(totalBytes: initialReceivedBytes)
                return
            }
            
            @Sendable func receiveBodyChunk(accumulatedBytes: Int64) {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { chunk, _, isDone, err in
                    var totalBytes = accumulatedBytes
                    if let chunk = chunk, !chunk.isEmpty {
                        do {
                            try fileHandle.write(contentsOf: chunk)
                            totalBytes += Int64(chunk.count)
                        } catch {
                            try? fileHandle.close()
                            try? FileManager.default.removeItem(at: tempFileURL)
                            let resp = "HTTP/1.1 500 Disk Write Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                            connection.send(content: Data(resp.utf8), completion: .contentProcessed { _ in
                                connection.cancel()
                            })
                            Task { @MainActor [weak self] in
                                self?.isReceivingFile = false
                                self?.statusMessage = "磁盘写入失败"
                            }
                            return
                        }
                    }
                    if err != nil {
                        // 发生网络错误，严禁当成功处理
                        try? fileHandle.close()
                        try? FileManager.default.removeItem(at: tempFileURL)
                        connection.cancel()
                        Task { @MainActor [weak self] in
                            self?.isReceivingFile = false
                            self?.statusMessage = "网络中断，已清理临时文件"
                        }
                        return
                    }
                    if (contentLength > 0 && totalBytes >= contentLength) || isDone {
                        finishUpload(totalBytes: totalBytes)
                    } else {
                        receiveBodyChunk(accumulatedBytes: totalBytes)
                    }
                }
            }
            
            receiveBodyChunk(accumulatedBytes: initialReceivedBytes)
            // [END AUDIT-FIX-S05 & S06]
        } else {
            let resp = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(resp.utf8), completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
    
    /// 获取本机局域网 Wi-Fi IPv4 地址 (en0 / bridge100)
    public nonisolated static func localWiFiIPv4Address() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        
        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let interface = current.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name == "en1" || name == "bridge100" {
                    var hostname = [UInt8](repeating: 0, count: Int(NI_MAXHOST))
                    let res = hostname.withUnsafeMutableBufferPointer { buf -> Int32 in
                        guard let base = buf.baseAddress else { return -1 }
                        return base.withMemoryRebound(to: CChar.self, capacity: buf.count) { ccharPtr in
                            getnameinfo(
                                interface.ifa_addr,
                                socklen_t(interface.ifa_addr.pointee.sa_len),
                                ccharPtr,
                                socklen_t(buf.count),
                                nil,
                                socklen_t(0),
                                NI_NUMERICHOST
                            )
                        }
                    }
                    if res == 0 {
                        let truncated = hostname.prefix { $0 != 0 }
                        let ip = String(decoding: truncated, as: UTF8.self)
                        if !ip.isEmpty && !ip.hasPrefix("169.254") {
                            address = ip
                            if name == "en0" { break }
                        }
                    }
                }
            }
            ptr = interface.ifa_next
        }
        return address
    }
    
    private nonisolated static func webUploaderHTML(for mediaType: MediaType) -> String {
        let title: String
        let subtitle: String
        let orbSelectTitle: String
        let orbSelectSub: String
        let formatBadge: String
        let libraryName: String
        let acceptStr: String
        let primaryHex: String
        let lightHex: String
        let deepHex: String
        let rgbTriplet: String
        let svgIconPath: String
        
        switch mediaType {
        case .novel:
            title = "小说 · Wi-Fi 无线传书"
            subtitle = "点击或拖拽小说文件至中央能量球，流体充盈后化为水滴直飞入您的 iPhone 书架"
            orbSelectTitle = "选择上传的小说文件"
            orbSelectSub = "点击圆球或拖拽电子书入球"
            formatBadge = "TXT · EPUB · MD"
            libraryName = "小说"
            acceptStr = ".txt,.epub,.md,text/plain,application/epub+zip"
            primaryHex = "#f59e0b"
            lightHex = "#fde68a"
            deepHex = "#b45309"
            rgbTriplet = "245, 158, 11"
            svgIconPath = "<path d='M4 19.5v-15A2.5 2.5 0 0 1 6.5 2H20v20H6.5a2.5 2.5 0 0 1 0-5H20' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round' fill='none'/><path d='M9 7h6M9 11h4' stroke='currentColor' stroke-width='2' stroke-linecap='round'/>"
        case .comic:
            title = "漫画 · Wi-Fi 无线传漫"
            subtitle = "点击或拖拽漫画归档包至中央能量球，流体充盈后化为水滴直飞入您的 iPhone 漫阁"
            orbSelectTitle = "选择上传的漫画画册"
            orbSelectSub = "点击圆球或拖拽漫画包入球"
            formatBadge = "CBZ · ZIP · PDF · WEBP/JPG"
            libraryName = "漫画"
            acceptStr = ".zip,.cbz,.pdf,.webp,.png,.jpg,.jpeg,image/*,application/pdf,application/zip"
            primaryHex = "#a855f7"
            lightHex = "#e9d5ff"
            deepHex = "#6b21a8"
            rgbTriplet = "168, 85, 247"
            svgIconPath = "<rect x='3' y='3' width='18' height='18' rx='3' stroke='currentColor' stroke-width='2' fill='none'/><path d='M3 15l5-5 4 4 5-6 4 5' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round' fill='none'/><circle cx='8.5' cy='8.5' r='1.5' fill='currentColor'/>"
        case .video:
            title = "视频 · Wi-Fi 无线传片"
            subtitle = "点击或拖拽高清视频至中央能量球，流体充盈后化为水滴直飞入您的 iPhone 影库"
            orbSelectTitle = "选择上传的视频文件"
            orbSelectSub = "点击圆球或拖拽高清影片入球"
            formatBadge = "MP4 · MOV · M4V · Apple 原生"
            libraryName = "视频"
            acceptStr = ".mp4,.mov,.m4v,.3gp,.3g2"
            primaryHex = "#ff6b4a"
            lightHex = "#ffcab8"
            deepHex = "#c23214"
            rgbTriplet = "255, 107, 74"
            svgIconPath = "<rect x='2' y='4' width='20' height='16' rx='3' stroke='currentColor' stroke-width='2' fill='none'/><polygon points='10,8.5 16,12 10,15.5' fill='currentColor'/>"
        case .music:
            title = "音乐 · Wi-Fi 无线传歌"
            subtitle = "点击或拖拽无损音频至中央能量球，流体充盈后化为水滴直飞入您的 iPhone 乐库"
            orbSelectTitle = "选择上传的音乐文件"
            orbSelectSub = "点击圆球或拖拽无损音频入球"
            formatBadge = "FLAC · WAV · ALAC · MP3 · M4A"
            libraryName = "音乐"
            acceptStr = "audio/*,.flac,.wav,.mp3,.m4a,.aac,.alac,.ogg,.opus"
            primaryHex = "#ec4899"
            lightHex = "#fbcfe8"
            deepHex = "#9d174d"
            rgbTriplet = "236, 72, 153"
            svgIconPath = "<path d='M9 18V5l12-2v13' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round' fill='none'/><circle cx='6' cy='18' r='3' stroke='currentColor' stroke-width='2' fill='none'/><circle cx='18' cy='16' r='3' stroke='currentColor' stroke-width='2' fill='none'/>"
        }
        
        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(title)</title>
        <style>
        :root {
            --accent: \(primaryHex);
            --accent-light: \(lightHex);
            --accent-deep: \(deepHex);
            --accent-rgb: \(rgbTriplet);
        }
        * { box-sizing: border-box; -webkit-user-select: none; user-select: none; }
        body {
            background: radial-gradient(circle at 50% 18%, rgba(var(--accent-rgb), 0.16) 0%, #07090e 58%, #040508 100%);
            color: #f8fafc;
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", "Microsoft YaHei", sans-serif;
            margin: 0;
            min-height: 100vh;
            display: flex;
            flex-direction: column;
            align-items: center;
            padding: 32px 18px 60px;
            overflow-x: hidden;
        }
        .header {
            text-align: center;
            max-width: 580px;
            margin-bottom: 10px;
            z-index: 2;
        }
        .badge-pill {
            display: inline-flex;
            align-items: center;
            gap: 6px;
            padding: 5px 14px;
            border-radius: 999px;
            background: rgba(var(--accent-rgb), 0.14);
            border: 1px solid rgba(var(--accent-rgb), 0.38);
            color: var(--accent-light);
            font-size: 12px;
            font-weight: 600;
            letter-spacing: 0.5px;
            margin-bottom: 10px;
        }
        h1 {
            margin: 0 0 8px 0;
            font-size: 26px;
            font-weight: 800;
            letter-spacing: -0.3px;
            background: linear-gradient(135deg, #ffffff 20%, var(--accent-light) 100%);
            -webkit-background-clip: text;
            -webkit-text-fill-color: transparent;
        }
        p.sub {
            margin: 0;
            font-size: 13.5px;
            color: #94a3b8;
            line-height: 1.55;
        }
        /* 核心交互舞台：包含顶部手机与中央能量圆球/水滴 Canvas */
        .stage-wrap {
            position: relative;
            width: 440px;
            max-width: 95vw;
            height: 490px;
            display: flex;
            align-items: center;
            justify-content: center;
            margin: 4px 0 8px;
        }
        canvas#fxCanvas {
            position: absolute;
            inset: 0;
            width: 100%;
            height: 100%;
            pointer-events: none;
            z-index: 1;
        }
        /* 圆球热区与内部文案层 */
        .orb-hit-area {
            position: absolute;
            left: 50%;
            top: 300px;
            width: 264px;
            height: 264px;
            transform: translate(-50%, -50%);
            border-radius: 50%;
            cursor: pointer;
            z-index: 3;
            display: flex;
            flex-direction: column;
            align-items: center;
            justify-content: center;
            text-align: center;
            padding: 24px;
            transition: transform 0.35s cubic-bezier(0.22, 1, 0.36, 1), opacity 0.3s ease;
        }
        .orb-hit-area:hover {
            transform: translate(-50%, -50%) scale(1.035);
        }
        .orb-hit-area.dragover {
            transform: translate(-50%, -50%) scale(1.07);
        }
        .orb-hit-area.hidden-hit {
            opacity: 0;
            pointer-events: none;
            transform: translate(-50%, -50%) scale(0.4);
        }
        .orb-icon {
            width: 46px;
            height: 46px;
            border-radius: 14px;
            background: rgba(255,255,255,0.10);
            border: 1px solid rgba(255,255,255,0.22);
            display: flex;
            align-items: center;
            justify-content: center;
            color: #fff;
            margin-bottom: 12px;
            box-shadow: 0 8px 24px rgba(0,0,0,0.25);
            backdrop-filter: blur(8px);
        }
        .orb-title {
            font-size: 17px;
            font-weight: 800;
            color: #ffffff;
            text-shadow: 0 2px 12px rgba(0,0,0,0.65);
            margin-bottom: 5px;
        }
        .orb-sub {
            font-size: 12.5px;
            color: rgba(255,255,255,0.82);
            text-shadow: 0 1px 8px rgba(0,0,0,0.6);
            margin-bottom: 10px;
        }
        .orb-formats {
            font-size: 10.5px;
            font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
            font-weight: 700;
            color: var(--accent-light);
            background: rgba(0,0,0,0.38);
            border: 1px solid rgba(255,255,255,0.16);
            padding: 4px 10px;
            border-radius: 999px;
        }
        /* 上传中球心实时数字 HUD */
        .orb-charging-hud {
            display: none;
            flex-direction: column;
            align-items: center;
            justify-content: center;
        }
        .orb-pct {
            font-size: 46px;
            font-weight: 900;
            font-variant-numeric: tabular-nums;
            letter-spacing: -1px;
            color: #ffffff;
            text-shadow: 0 4px 20px rgba(0,0,0,0.72), 0 0 24px rgba(var(--accent-rgb), 0.85);
            line-height: 1.05;
        }
        .orb-pct span {
            font-size: 20px;
            font-weight: 700;
            margin-left: 2px;
        }
        .orb-charging-label {
            margin-top: 6px;
            font-size: 12.5px;
            font-weight: 700;
            color: #ffffff;
            text-shadow: 0 2px 10px rgba(0,0,0,0.8);
            max-width: 200px;
            white-space: nowrap;
            overflow: hidden;
            text-overflow: ellipsis;
        }
        .orb-speed {
            margin-top: 4px;
            font-size: 11px;
            font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
            color: rgba(255,255,255,0.88);
            background: rgba(0,0,0,0.35);
            padding: 2px 9px;
            border-radius: 999px;
        }
        /* 结果反馈浮层 (水滴飞入手机成功 / 水滴被弹出失败) */
        .result-banner {
            position: absolute;
            left: 50%;
            bottom: 24px;
            transform: translateX(-50%) translateY(16px);
            width: 390px;
            max-width: 92vw;
            background: rgba(15, 23, 42, 0.78);
            border: 1px solid rgba(255,255,255,0.16);
            border-radius: 20px;
            padding: 20px 22px;
            text-align: center;
            backdrop-filter: blur(20px);
            box-shadow: 0 18px 45px rgba(0,0,0,0.45);
            opacity: 0;
            pointer-events: none;
            transition: all 0.4s cubic-bezier(0.22, 1, 0.36, 1);
            z-index: 4;
        }
        .result-banner.visible {
            opacity: 1;
            pointer-events: auto;
            transform: translateX(-50%) translateY(0);
        }
        .result-banner.success-mode {
            border-color: rgba(var(--accent-rgb), 0.55);
            box-shadow: 0 18px 45px rgba(0,0,0,0.45), 0 0 35px rgba(var(--accent-rgb), 0.18);
        }
        .result-banner.error-mode {
            border-color: rgba(239, 68, 68, 0.65);
            box-shadow: 0 18px 45px rgba(0,0,0,0.45), 0 0 35px rgba(239, 68, 68, 0.22);
        }
        .res-title {
            font-size: 18px;
            font-weight: 800;
            margin-bottom: 6px;
        }
        .res-desc {
            font-size: 13px;
            color: #cbd5e1;
            line-height: 1.5;
            margin-bottom: 14px;
            word-break: break-all;
        }
        .res-btn {
            display: inline-flex;
            align-items: center;
            justify-content: center;
            gap: 6px;
            padding: 10px 24px;
            border-radius: 999px;
            border: none;
            font-size: 13.5px;
            font-weight: 700;
            color: #fff;
            background: linear-gradient(135deg, var(--accent), var(--accent-deep));
            cursor: pointer;
            box-shadow: 0 6px 20px rgba(var(--accent-rgb), 0.4);
            transition: transform 0.2s;
        }
        .res-btn:hover { transform: scale(1.04); }
        /* 底部已传输列表 */
        .history-card {
            width: 100%;
            max-width: 500px;
            background: rgba(255,255,255,0.04);
            border: 1px solid rgba(255,255,255,0.10);
            border-radius: 18px;
            padding: 16px 18px;
            margin-top: 8px;
            backdrop-filter: blur(16px);
            display: none;
        }
        .history-title {
            font-size: 12.5px;
            font-weight: 700;
            color: #94a3b8;
            margin-bottom: 10px;
            display: flex;
            justify-content: space-between;
        }
        .history-list {
            display: flex;
            flex-direction: column;
            gap: 8px;
        }
        .history-item {
            background: rgba(255,255,255,0.04);
            border-radius: 10px;
            padding: 10px 12px;
            font-size: 12.5px;
            display: flex;
            justify-content: space-between;
            align-items: center;
            gap: 10px;
        }
        .history-name {
            color: #f1f5f9;
            font-weight: 500;
            overflow: hidden;
            text-overflow: ellipsis;
            white-space: nowrap;
        }
        .history-status {
            font-size: 11.5px;
            font-weight: 700;
            flex-shrink: 0;
        }
        </style>
        </head>
        <body>
        <div class="header">
            <div class="badge-pill">⚡ 超级快充式流体无线传输 · \(libraryName)</div>
            <h1>\(title)</h1>
            <p class="sub">\(subtitle)</p>
        </div>

        <div class="stage-wrap" id="stageWrap">
            <canvas id="fxCanvas" width="880" height="980"></canvas>

            <label class="orb-hit-area" id="orbHitArea">
                <div id="idleContent" style="display:flex;flex-direction:column;align-items:center;">
                    <div class="orb-icon">
                        <svg width="24" height="24" viewBox="0 0 24 24">\(svgIconPath)</svg>
                    </div>
                    <div class="orb-title">\(orbSelectTitle)</div>
                    <div class="orb-sub">\(orbSelectSub)</div>
                    <div class="orb-formats">\(formatBadge)</div>
                </div>

                <div class="orb-charging-hud" id="chargingHud">
                    <div class="orb-pct"><strong id="pctNum">0</strong><span>%</span></div>
                    <div class="orb-charging-label" id="curFileName">正在充能传输...</div>
                    <div class="orb-speed" id="curSpeed">超级快充流式写入中</div>
                </div>

                <input type="file" id="fileInput" multiple accept="\(acceptStr)" style="display:none">
            </label>

            <div class="result-banner" id="resultBanner">
                <div class="res-title" id="resTitle"></div>
                <div class="res-desc" id="resDesc"></div>
                <button class="res-btn" id="resBtn" type="button">继续上传更多文件</button>
            </div>
        </div>

        <div class="history-card" id="historyCard">
            <div class="history-title">
                <span>本次传输记录</span>
                <span id="historyCount">0 个文件</span>
            </div>
            <div class="history-list" id="historyList"></div>
        </div>

        <script>
        const canvas = document.getElementById('fxCanvas');
        const ctx = canvas.getContext('2d');
        const orbHitArea = document.getElementById('orbHitArea');
        const idleContent = document.getElementById('idleContent');
        const chargingHud = document.getElementById('chargingHud');
        const pctNum = document.getElementById('pctNum');
        const curFileName = document.getElementById('curFileName');
        const curSpeed = document.getElementById('curSpeed');
        const fileInput = document.getElementById('fileInput');
        const resultBanner = document.getElementById('resultBanner');
        const resTitle = document.getElementById('resTitle');
        const resDesc = document.getElementById('resDesc');
        const resBtn = document.getElementById('resBtn');
        const historyCard = document.getElementById('historyCard');
        const historyList = document.getElementById('historyList');
        const historyCount = document.getElementById('historyCount');

        const PRIMARY_HEX = '\(primaryHex)';
        const LIGHT_HEX = '\(lightHex)';
        const DEEP_HEX = '\(deepHex)';
        const RGB_STR = '\(rgbTriplet)';
        const LIBRARY_NAME = '\(libraryName)';

        // 状态机: 'idle' | 'uploading' | 'fly_success' | 'fly_error'
        let state = 'idle';
        let targetProgress = 0;     // 真实网络进度 0..1
        let displayProgress = 0;    // 视觉液面高度 0..1
        let networkFinished = false;
        let networkFailed = false;
        let lastUploadedNames = [];
        let animStartTime = 0;      // 水滴形态与飞行阶段起始时间戳
        let wavePhase = 0;
        let totalHistoryCount = 0;

        // 舞台坐标系 (逻辑像素 440 x 490, Canvas 2x 880 x 980)
        const W = 440, H = 490;
        const ORB_X = 220, ORB_Y = 300, ORB_R = 132;
        const PHONE_X = 220, PHONE_Y = 92, PHONE_W = 86, PHONE_H = 152;

        // 华为/小米快充上升气泡与外部能量流粒子
        const bubbles = Array.from({ length: 28 }, () => createBubble(true));
        const vortexParticles = Array.from({ length: 22 }, () => createVortexParticle());
        let trailParticles = [];
        let sparkParticles = [];
        let phoneRipples = [];

        function createBubble(randomY) {
            return {
                x: (Math.random() - 0.5) * ORB_R * 1.6,
                y: randomY ? (Math.random() * ORB_R * 2 - ORB_R) : (ORB_R + Math.random() * 20),
                r: 2 + Math.random() * 5.5,
                vy: 1.2 + Math.random() * 2.4,
                wobble: Math.random() * Math.PI * 2,
                alpha: 0.35 + Math.random() * 0.55
            };
        }

        function createVortexParticle() {
            const angle = Math.random() * Math.PI * 2;
            const dist = ORB_R + 18 + Math.random() * 48;
            return {
                angle,
                dist,
                speed: 0.015 + Math.random() * 0.025,
                radialSpeed: 0.45 + Math.random() * 0.65,
                size: 1.5 + Math.random() * 2.5
            };
        }

        // 拖拽与选择文件事件
        window.addEventListener('dragover', e => {
            e.preventDefault();
            if (state === 'idle') orbHitArea.classList.add('dragover');
        });
        window.addEventListener('dragleave', e => {
            if (e.relatedTarget === null) orbHitArea.classList.remove('dragover');
        });
        window.addEventListener('drop', e => {
            e.preventDefault();
            orbHitArea.classList.remove('dragover');
            if (e.dataTransfer && e.dataTransfer.files && e.dataTransfer.files.length > 0) {
                startBatchUpload(e.dataTransfer.files);
            }
        });
        fileInput.addEventListener('change', e => {
            if (e.target.files && e.target.files.length > 0) {
                startBatchUpload(e.target.files);
                fileInput.value = '';
            }
        });
        resBtn.addEventListener('click', () => {
            resetToIdle();
        });

        function resetToIdle() {
            state = 'idle';
            targetProgress = 0;
            displayProgress = 0;
            networkFinished = false;
            networkFailed = false;
            trailParticles = [];
            sparkParticles = [];
            phoneRipples = [];
            resultBanner.classList.remove('visible', 'success-mode', 'error-mode');
            orbHitArea.classList.remove('hidden-hit');
            idleContent.style.display = 'flex';
            chargingHud.style.display = 'none';
        }

        async function startBatchUpload(fileList) {
            const files = Array.from(fileList);
            if (!files.length) return;

            // 若当前处于完成或失败页，先重置进入充能上传态
            resultBanner.classList.remove('visible', 'success-mode', 'error-mode');
            orbHitArea.classList.remove('hidden-hit');
            idleContent.style.display = 'none';
            chargingHud.style.display = 'flex';

            state = 'uploading';
            targetProgress = 0.02;
            displayProgress = 0.0;
            networkFinished = false;
            networkFailed = false;
            lastUploadedNames = [];
            trailParticles = [];
            sparkParticles = [];
            phoneRipples = [];

            const totalBytes = files.reduce((acc, f) => acc + (f.size || 1), 0);
            let completedBytes = 0;
            let anyFailed = false;

            for (let i = 0; i < files.length; i++) {
                const file = files[i];
                const prefix = files.length > 1 ? `(${i + 1}/${files.length}) ` : '';
                curFileName.textContent = prefix + file.name;
                curSpeed.textContent = '超级快充流式传输中...';

                const startStamp = performance.now();
                const ok = await new Promise((resolve) => {
                    const xhr = new XMLHttpRequest();
                    xhr.open('POST', '/upload?filename=' + encodeURIComponent(file.name), true);
                    xhr.upload.onprogress = (ev) => {
                        if (ev.lengthComputable) {
                            const currentTotal = completedBytes + ev.loaded;
                            targetProgress = Math.min(0.99, Math.max(0.03, currentTotal / totalBytes));
                            const elapsedSec = Math.max(0.1, (performance.now() - startStamp) / 1000);
                            const mbps = (ev.loaded / (1024 * 1024)) / elapsedSec;
                            curSpeed.textContent = mbps >= 0.1 ? `${mbps.toFixed(1)} MB/s · 快充注入中` : '快充流式注入中';
                        }
                    };
                    xhr.onload = () => {
                        if (xhr.status >= 200 && xhr.status < 300) {
                            resolve(true);
                        } else {
                            resolve(false);
                        }
                    };
                    xhr.onerror = () => resolve(false);
                    xhr.ontimeout = () => resolve(false);
                    xhr.onabort = () => resolve(false);
                    try {
                        xhr.send(file);
                    } catch (err) {
                        resolve(false);
                    }
                });

                if (ok) {
                    completedBytes += (file.size || 1);
                    targetProgress = Math.min(1.0, completedBytes / totalBytes);
                    lastUploadedNames.push(file.name);
                    appendHistoryItem(file.name, true);
                } else {
                    anyFailed = true;
                    appendHistoryItem(file.name, false);
                    break;
                }
            }

            if (anyFailed) {
                networkFailed = true;
                networkFinished = true;
            } else {
                targetProgress = 1.0;
                networkFinished = true;
            }
        }

        function appendHistoryItem(fileName, success) {
            historyCard.style.display = 'block';
            totalHistoryCount += 1;
            historyCount.textContent = `${totalHistoryCount} 个文件`;
            const row = document.createElement('div');
            row.className = 'history-item';
            const nameSpan = document.createElement('span');
            nameSpan.className = 'history-name';
            nameSpan.textContent = fileName;
            const statusSpan = document.createElement('span');
            statusSpan.className = 'history-status';
            statusSpan.style.color = success ? PRIMARY_HEX : '#ef4444';
            statusSpan.textContent = success ? '💧 水滴已飞入手机' : '⚠️ 飞入失败被弹出';
            row.appendChild(nameSpan);
            row.appendChild(statusSpan);
            historyList.prepend(row);
        }

        function triggerResultBanner(isSuccess) {
            resultBanner.classList.remove('success-mode', 'error-mode');
            resultBanner.classList.add('visible', isSuccess ? 'success-mode' : 'error-mode');
            if (isSuccess) {
                resTitle.style.color = LIGHT_HEX;
                resTitle.textContent = '✨ 上传成功 · 水滴已汇入手机！';
                const namesStr = lastUploadedNames.length > 1
                    ? `${lastUploadedNames[0]} 等 ${lastUploadedNames.length} 个文件`
                    : (lastUploadedNames[0] || '所选文件');
                resDesc.textContent = `「${namesStr}」已化为能量水滴飞入您的 iPhone，并自动载入【${LIBRARY_NAME}】。`;
                resBtn.textContent = '继续上传更多文件';
            } else {
                resTitle.style.color = '#f87171';
                resTitle.textContent = '⚠️ 上传失败 · 水滴飞入受阻被弹出';
                resDesc.textContent = '水滴在飞向手机途中被弹出！请确认手机端 Wi-Fi 传输窗口仍处于开启状态，且与电脑处于同一局域网。';
                resBtn.textContent = '重新选择文件上传';
            }
        }

        // 绘制圆角矩形辅助函数
        function roundRectPath(c, x, y, w, h, r) {
            c.beginPath();
            c.moveTo(x + r, y);
            c.lineTo(x + w - r, y);
            c.quadraticCurveTo(x + w, y, x + w, y + r);
            c.lineTo(x + w, y + h - r);
            c.quadraticCurveTo(x + w, y + h, x + w - r, y + h);
            c.lineTo(x + r, y + h);
            c.quadraticCurveTo(x, y + h, x, y + h - r);
            c.lineTo(x, y + r);
            c.quadraticCurveTo(x, y, x + r, y);
            c.closePath();
        }

        // 绘制水滴形状 (cx, cy 为中心, radius 为水滴下部半径, scaleX/scaleY 用于形变, colorHex 为主色)
        function drawWaterDroplet(c, cx, cy, radius, angleRad, isErrorColor, morphRatio) {
            c.save();
            c.translate(cx, cy);
            c.rotate(angleRad);

            // morphRatio: 0 表示正圆球, 1 表示完整尖头水滴
            const tipOffset = radius * (1.0 + 0.58 * morphRatio);
            const cR = isErrorColor ? '239, 68, 68' : RGB_STR;
            const topColor = isErrorColor ? '#fca5a5' : LIGHT_HEX;
            const midColor = isErrorColor ? '#ef4444' : PRIMARY_HEX;
            const botColor = isErrorColor ? '#991b1b' : DEEP_HEX;

            // 外发光光晕
            c.shadowColor = `rgba(${cR}, 0.85)`;
            c.shadowBlur = 28;

            c.beginPath();
            if (morphRatio < 0.08) {
                c.arc(0, 0, radius, 0, Math.PI * 2);
            } else {
                // 水滴尖端在上方 (0, -tipOffset)，底部为圆弧
                c.moveTo(0, -tipOffset);
                c.bezierCurveTo(
                    radius * 0.55 * morphRatio + radius * (1 - morphRatio), -radius * 0.55,
                    radius * 1.05, -radius * 0.05,
                    radius, radius * 0.25
                );
                c.arc(0, radius * 0.25, radius, 0, Math.PI, false);
                c.bezierCurveTo(
                    -radius * 1.05, -radius * 0.05,
                    -(radius * 0.55 * morphRatio + radius * (1 - morphRatio)), -radius * 0.55,
                    0, -tipOffset
                );
            }
            c.closePath();

            const grad = c.createLinearGradient(0, -tipOffset, 0, radius * 1.25);
            grad.addColorStop(0, topColor);
            grad.addColorStop(0.5, midColor);
            grad.addColorStop(1, botColor);
            c.fillStyle = grad;
            c.fill();

            // 水滴内部高光反射弧
            c.shadowBlur = 0;
            c.beginPath();
            c.ellipse(-radius * 0.32, radius * 0.05, radius * 0.16, radius * 0.36, -0.35, 0, Math.PI * 2);
            c.fillStyle = 'rgba(255, 255, 255, 0.52)';
            c.fill();

            c.restore();
        }

        // 绘制顶部现代智能手机 (iPhone 灵动岛风格)
        function drawSmartphone(c, alpha, shakeOffsetX, glowIntensity, isSuccessDone, isErrorDone) {
            if (alpha <= 0.01) return;
            c.save();
            c.globalAlpha = Math.min(1, alpha);
            const px = PHONE_X - PHONE_W / 2 + shakeOffsetX;
            const py = PHONE_Y - PHONE_H / 2;

            // 手机背光环境晕
            const auraColor = isErrorDone ? '239, 68, 68' : RGB_STR;
            c.shadowColor = `rgba(${auraColor}, ${0.35 + glowIntensity * 0.45})`;
            c.shadowBlur = 26 + glowIntensity * 20;

            // 钛金属外框
            roundRectPath(c, px, py, PHONE_W, PHONE_H, 18);
            c.fillStyle = '#0f172a';
            c.fill();
            c.lineWidth = 2.2;
            c.strokeStyle = isErrorDone ? '#f87171' : (glowIntensity > 0.2 ? LIGHT_HEX : 'rgba(255,255,255,0.42)');
            c.stroke();

            // 手机内屏
            c.shadowBlur = 0;
            roundRectPath(c, px + 4.5, py + 4.5, PHONE_W - 9, PHONE_H - 9, 14);
            const scrGrad = c.createLinearGradient(px, py, px, py + PHONE_H);
            if (isErrorDone) {
                scrGrad.addColorStop(0, 'rgba(127, 29, 29, 0.85)');
                scrGrad.addColorStop(1, 'rgba(23, 15, 28, 0.95)');
            } else {
                scrGrad.addColorStop(0, `rgba(${RGB_STR}, ${0.15 + glowIntensity * 0.45})`);
                scrGrad.addColorStop(1, 'rgba(10, 14, 26, 0.94)');
            }
            c.fillStyle = scrGrad;
            c.fill();

            // 灵动岛胶囊
            roundRectPath(c, PHONE_X + shakeOffsetX - 13, py + 10, 26, 5.5, 3);
            c.fillStyle = '#020617';
            c.fill();

            // 底部 Home 指示条
            roundRectPath(c, PHONE_X + shakeOffsetX - 15, py + PHONE_H - 10, 30, 3, 1.5);
            c.fillStyle = 'rgba(255,255,255,0.45)';
            c.fill();

            // 手机屏幕内部涟漪动效
            for (let i = phoneRipples.length - 1; i >= 0; i--) {
                const rp = phoneRipples[i];
                rp.r += 1.6;
                rp.alpha -= 0.022;
                if (rp.alpha <= 0) {
                    phoneRipples.splice(i, 1);
                    continue;
                }
                c.beginPath();
                c.arc(PHONE_X + shakeOffsetX, PHONE_Y + 6, rp.r, 0, Math.PI * 2);
                c.strokeStyle = `rgba(${auraColor}, ${rp.alpha})`;
                c.lineWidth = 2.2;
                c.stroke();
            }

            // 成功入库对勾 或 失败叉号
            if (isSuccessDone) {
                c.beginPath();
                c.arc(PHONE_X + shakeOffsetX, PHONE_Y + 6, 17, 0, Math.PI * 2);
                c.fillStyle = PRIMARY_HEX;
                c.fill();

                c.beginPath();
                c.moveTo(PHONE_X + shakeOffsetX - 7, PHONE_Y + 6);
                c.lineTo(PHONE_X + shakeOffsetX - 2, PHONE_Y + 11.5);
                c.lineTo(PHONE_X + shakeOffsetX + 8, PHONE_Y + 0.5);
                c.strokeStyle = '#ffffff';
                c.lineWidth = 2.8;
                c.lineCap = 'round';
                c.lineJoin = 'round';
                c.stroke();
            } else if (isErrorDone) {
                c.beginPath();
                c.arc(PHONE_X + shakeOffsetX, PHONE_Y + 6, 17, 0, Math.PI * 2);
                c.fillStyle = '#ef4444';
                c.fill();

                c.beginPath();
                c.moveTo(PHONE_X + shakeOffsetX - 6, PHONE_Y);
                c.lineTo(PHONE_X + shakeOffsetX + 6, PHONE_Y + 12);
                c.moveTo(PHONE_X + shakeOffsetX + 6, PHONE_Y);
                c.lineTo(PHONE_X + shakeOffsetX - 6, PHONE_Y + 12);
                c.strokeStyle = '#ffffff';
                c.lineWidth = 2.6;
                c.lineCap = 'round';
                c.stroke();
            }

            c.restore();
        }

        // 绘制圆球及华为/小米超级快充液体充盈效果
        function drawEnergyOrb(c, fillLevel, isCharging) {
            c.save();

            // 1. 外部旋转能量环与汇聚粒子 (充电时加速汇聚)
            for (const vp of vortexParticles) {
                vp.angle += isCharging ? vp.speed * 2.4 : vp.speed * 0.7;
                if (isCharging) {
                    vp.dist -= vp.radialSpeed * 1.5;
                    if (vp.dist <= ORB_R + 2) {
                        vp.dist = ORB_R + 25 + Math.random() * 45;
                    }
                }
                const vx = ORB_X + Math.cos(vp.angle) * vp.dist;
                const vy = ORB_Y + Math.sin(vp.angle) * vp.dist;
                const pAlpha = isCharging ? 0.65 : 0.28;
                c.beginPath();
                c.arc(vx, vy, vp.size, 0, Math.PI * 2);
                c.fillStyle = `rgba(${RGB_STR}, ${pAlpha})`;
                c.fill();
            }

            // 外部呼吸光晕圆环
            const pulse = Math.sin(wavePhase * 0.8) * 4;
            c.beginPath();
            c.arc(ORB_X, ORB_Y, ORB_R + 10 + pulse, 0, Math.PI * 2);
            c.strokeStyle = `rgba(${RGB_STR}, ${isCharging ? 0.35 : 0.16})`;
            c.lineWidth = 1.5;
            c.stroke();

            // 2. 裁剪圆球内部区域绘制快充流体波浪
            c.save();
            c.beginPath();
            c.arc(ORB_X, ORB_Y, ORB_R, 0, Math.PI * 2);
            c.clip();

            // 球体深色玻璃底
            const bgGrad = c.createRadialGradient(ORB_X, ORB_Y - 30, 15, ORB_X, ORB_Y, ORB_R);
            bgGrad.addColorStop(0, `rgba(${RGB_STR}, 0.16)`);
            bgGrad.addColorStop(0.7, 'rgba(15, 23, 42, 0.82)');
            bgGrad.addColorStop(1, 'rgba(7, 10, 19, 0.96)');
            c.fillStyle = bgGrad;
            c.fillRect(ORB_X - ORB_R, ORB_Y - ORB_R, ORB_R * 2, ORB_R * 2);

            // 计算液面 Y 坐标 (idle 态保留底部 10% 柔和呼吸液体，uploading 态从 0% 涨到 100%)
            const effectiveFill = isCharging ? fillLevel : (0.09 + Math.sin(wavePhase * 0.5) * 0.015);
            const waterTopY = (ORB_Y + ORB_R) - effectiveFill * (ORB_R * 2);
            const waveAmp = isCharging ? (8.5 * Math.sin(effectiveFill * Math.PI) + 3.5) : 4.5;

            // 后层波浪 (半透明亮色波峰)
            c.beginPath();
            c.moveTo(ORB_X - ORB_R - 10, ORB_Y + ORB_R + 10);
            for (let x = -ORB_R - 10; x <= ORB_R + 10; x += 6) {
                const wy = waterTopY + Math.sin(x * 0.032 - wavePhase * 1.35 + 1.2) * (waveAmp * 1.15);
                c.lineTo(ORB_X + x, wy);
            }
            c.lineTo(ORB_X + ORB_R + 10, ORB_Y + ORB_R + 10);
            c.closePath();
            c.fillStyle = `rgba(${RGB_STR}, 0.45)`;
            c.fill();

            // 前层主流体波浪 (华为/小米快充高饱和渐变液体)
            c.beginPath();
            c.moveTo(ORB_X - ORB_R - 10, ORB_Y + ORB_R + 10);
            for (let x = -ORB_R - 10; x <= ORB_R + 10; x += 6) {
                const wy = waterTopY + Math.sin(x * 0.028 + wavePhase * 1.65) * waveAmp;
                c.lineTo(ORB_X + x, wy);
            }
            c.lineTo(ORB_X + ORB_R + 10, ORB_Y + ORB_R + 10);
            c.closePath();

            const liqGrad = c.createLinearGradient(0, waterTopY - 12, 0, ORB_Y + ORB_R);
            liqGrad.addColorStop(0, LIGHT_HEX);
            liqGrad.addColorStop(0.22, PRIMARY_HEX);
            liqGrad.addColorStop(1, DEEP_HEX);
            c.fillStyle = liqGrad;
            c.fill();

            // 液体内部上升能量气泡 (华为/小米快充标志性粒子)
            const activeBubbles = isCharging ? bubbles.length : 8;
            for (let i = 0; i < activeBubbles; i++) {
                const b = bubbles[i];
                b.y -= isCharging ? b.vy * 1.35 : b.vy * 0.45;
                b.wobble += 0.06;
                const bx = ORB_X + b.x + Math.sin(b.wobble) * 5;
                const by = ORB_Y + b.y;

                // 仅在液面以下显示气泡，到达液面后重置到底部
                if (by < waterTopY + 4) {
                    Object.assign(b, createBubble(false));
                    continue;
                }
                c.beginPath();
                c.arc(bx, by, b.r, 0, Math.PI * 2);
                c.fillStyle = `rgba(255, 255, 255, ${b.alpha})`;
                c.fill();
            }

            // 3D 球面高光弧 (左上角立体反光)
            const shineGrad = c.createRadialGradient(
                ORB_X - ORB_R * 0.38, ORB_Y - ORB_R * 0.38, 4,
                ORB_X - ORB_R * 0.25, ORB_Y - ORB_R * 0.25, ORB_R * 0.85
            );
            shineGrad.addColorStop(0, 'rgba(255, 255, 255, 0.32)');
            shineGrad.addColorStop(0.45, 'rgba(255, 255, 255, 0.06)');
            shineGrad.addColorStop(1, 'rgba(255, 255, 255, 0)');
            c.fillStyle = shineGrad;
            c.fillRect(ORB_X - ORB_R, ORB_Y - ORB_R, ORB_R * 2, ORB_R * 2);

            c.restore(); // 结束圆球内部 clip

            // 3. 圆球外圈流光边框与快充进度弧
            c.beginPath();
            c.arc(ORB_X, ORB_Y, ORB_R, 0, Math.PI * 2);
            c.strokeStyle = 'rgba(255, 255, 255, 0.24)';
            c.lineWidth = 2.5;
            c.stroke();

            if (isCharging) {
                c.save();
                c.shadowColor = PRIMARY_HEX;
                c.shadowBlur = 18;
                c.beginPath();
                c.arc(ORB_X, ORB_Y, ORB_R, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * fillLevel);
                c.strokeStyle = LIGHT_HEX;
                c.lineWidth = 4.5;
                c.lineCap = 'round';
                c.stroke();
                c.restore();
            }

            c.restore();
        }

        // 主渲染循环
        function renderLoop(now) {
            ctx.save();
            ctx.setTransform(2, 0, 0, 2, 0, 0); // 2x Retina 渲染
            ctx.clearRect(0, 0, W, H);

            wavePhase += 0.055;

            if (state === 'idle') {
                drawEnergyOrb(ctx, 0, false);
            } else if (state === 'uploading') {
                // 如果网络在极短时间内失败，允许液面涨到约 45% 后触发水滴飞向手机被弹出动效
                if (networkFailed) {
                    const failTarget = Math.max(targetProgress, 0.42);
                    displayProgress += Math.max(0.015, (failTarget - displayProgress) * 0.14);
                    pctNum.textContent = Math.min(99, Math.round(displayProgress * 100));
                    drawEnergyOrb(ctx, displayProgress, true);

                    if (displayProgress >= failTarget - 0.01) {
                        state = 'fly_error';
                        animStartTime = now;
                        orbHitArea.classList.add('hidden-hit');
                    }
                } else {
                    // 平滑追赶真实进度，保证小文件也能完整展现华为/小米液体充盈至 100% 的视觉过程
                    const step = networkFinished ? 0.018 : Math.max(0.004, (targetProgress - displayProgress) * 0.12);
                    displayProgress = Math.min(targetProgress, displayProgress + step);
                    pctNum.textContent = Math.round(displayProgress * 100);
                    drawEnergyOrb(ctx, displayProgress, true);

                    if (networkFinished && displayProgress >= 0.995) {
                        displayProgress = 1.0;
                        pctNum.textContent = '100';
                        state = 'fly_success';
                        animStartTime = now;
                        orbHitArea.classList.add('hidden-hit');
                    }
                }
            } else if (state === 'fly_success') {
                // 阶段 1 (0 ~ 520ms): 充满的圆球收缩凝聚为一颗水滴，同时上方手机浮现
                // 阶段 2 (520 ~ 1120ms): 水滴沿弧线向上飞入手机屏幕
                // 阶段 3 (1120ms+): 水滴汇入手机激起能量涟漪，手机亮起对勾并弹出成功提示文案
                const elapsed = now - animStartTime;
                const phoneAlpha = Math.min(1, elapsed / 420);

                if (elapsed < 520) {
                    const t = elapsed / 520;
                    const ease = 1 - Math.pow(1 - t, 3);
                    const curR = ORB_R * (1 - ease) + 26 * ease;
                    drawSmartphone(ctx, phoneAlpha, 0, ease * 0.3, false, false);
                    drawWaterDroplet(ctx, ORB_X, ORB_Y, curR, 0, false, ease);
                } else if (elapsed < 1120) {
                    const t = (elapsed - 520) / 600;
                    const easeIn = t * t * (3 - 2 * t);
                    const curY = ORB_Y * (1 - easeIn) + (PHONE_Y + 10) * easeIn;
                    const curR = 26 * (1 - easeIn * 0.45);

                    // 生成水滴飞行尾迹粒子
                    trailParticles.push({
                        x: ORB_X + (Math.random() - 0.5) * 10,
                        y: curY + 14,
                        r: 2 + Math.random() * 3.5,
                        alpha: 0.85
                    });

                    drawSmartphone(ctx, 1, 0, 0.3 + easeIn * 0.5, false, false);

                    // 绘制尾迹
                    for (let i = trailParticles.length - 1; i >= 0; i--) {
                        const tp = trailParticles[i];
                        tp.y += 1.2;
                        tp.alpha -= 0.04;
                        if (tp.alpha <= 0) { trailParticles.splice(i, 1); continue; }
                        ctx.beginPath();
                        ctx.arc(tp.x, tp.y, tp.r, 0, Math.PI * 2);
                        ctx.fillStyle = `rgba(${RGB_STR}, ${tp.alpha})`;
                        ctx.fill();
                    }

                    drawWaterDroplet(ctx, ORB_X, curY, curR, 0, false, 1);
                } else {
                    if (phoneRipples.length === 0 && !resultBanner.classList.contains('visible')) {
                        phoneRipples.push({ r: 6, alpha: 0.95 }, { r: 16, alpha: 0.65 });
                        triggerResultBanner(true);
                    }
                    drawSmartphone(ctx, 1, 0, 1.0, true, false);
                }
            } else if (state === 'fly_error') {
                // 失败分支：
                // 阶段 1 (0 ~ 450ms): 化为水滴，手机浮现
                // 阶段 2 (450 ~ 820ms): 水滴飞向手机底部屏障
                // 阶段 3 (820 ~ 1450ms): 撞击手机屏障被弹出 (手机震动 + 火花迸射 + 水滴抛物线弹回坠落)
                const elapsed = now - animStartTime;
                const phoneAlpha = Math.min(1, elapsed / 380);
                const barrierY = PHONE_Y + PHONE_H / 2 + 8;

                if (elapsed < 450) {
                    const t = elapsed / 450;
                    const ease = 1 - Math.pow(1 - t, 3);
                    const curR = ORB_R * (1 - ease) + 25 * ease;
                    drawSmartphone(ctx, phoneAlpha, 0, 0.2, false, false);
                    drawWaterDroplet(ctx, ORB_X, ORB_Y, curR, 0, false, ease);
                } else if (elapsed < 820) {
                    const t = (elapsed - 450) / 370;
                    const curY = ORB_Y * (1 - t * t) + barrierY * (t * t);
                    drawSmartphone(ctx, 1, 0, 0.3, false, false);
                    drawWaterDroplet(ctx, ORB_X, curY, 24, 0, t > 0.7, 1);
                } else {
                    const bounceElapsed = elapsed - 820;
                    // 撞击瞬间生成碰撞火花
                    if (sparkParticles.length === 0) {
                        for (let i = 0; i < 18; i++) {
                            const ang = Math.random() * Math.PI;
                            const spd = 2.5 + Math.random() * 5.5;
                            sparkParticles.push({
                                x: ORB_X,
                                y: barrierY - 6,
                                vx: Math.cos(ang) * spd * (Math.random() > 0.5 ? 1 : -1),
                                vy: Math.sin(ang) * spd - 1.5,
                                alpha: 1.0,
                                r: 2 + Math.random() * 2.5
                            });
                        }
                    }

                    // 手机受撞击左右震颤
                    const shake = bounceElapsed < 360 ? Math.sin(bounceElapsed * 0.085) * 9 * (1 - bounceElapsed / 360) : 0;
                    drawSmartphone(ctx, 1, shake, 0.8, false, true);

                    // 绘制碰撞火花
                    for (const sp of sparkParticles) {
                        sp.x += sp.vx;
                        sp.y += sp.vy;
                        sp.vy += 0.18;
                        sp.alpha = Math.max(0, sp.alpha - 0.026);
                        if (sp.alpha > 0) {
                            ctx.beginPath();
                            ctx.arc(sp.x, sp.y, sp.r, 0, Math.PI * 2);
                            ctx.fillStyle = `rgba(248, 113, 113, ${sp.alpha})`;
                            ctx.fill();
                        }
                    }

                    // 水滴被弹出抛物线轨迹 (向右下方弹开并翻滚消散)
                    if (bounceElapsed < 680) {
                        const bt = bounceElapsed / 680;
                        const dropX = ORB_X + bt * 92;
                        const dropY = barrierY - Math.sin(bt * Math.PI * 0.65) * 28 + bt * bt * 210;
                        const rot = bt * 2.6;
                        ctx.save();
                        ctx.globalAlpha = Math.max(0, 1 - bt * 0.85);
                        drawWaterDroplet(ctx, dropX, dropY, 22 * (1 - bt * 0.3), rot, true, 1);
                        ctx.restore();
                    } else if (!resultBanner.classList.contains('visible')) {
                        triggerResultBanner(false);
                    }
                }
            }

            ctx.restore();
            requestAnimationFrame(renderLoop);
        }

        requestAnimationFrame(renderLoop);
        </script>
        </body>
        </html>
        """
    }
}

// MARK: - Wi-Fi 浏览器无线传输弹窗视图 (InfuseWiFiTransferSheet - 支持小说/漫画/视频/音乐，完美适配白天/黑夜模式)
public struct InfuseWiFiTransferSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var server = InfuseWiFiUploadServer()
    @State private var didCopyURL: Bool = false
    public let mediaType: MediaType
    public let onImportLocalFileURL: (URL) async -> Void
    
    public init(
        mediaType: MediaType = .video,
        onImportLocalFileURL: @escaping (URL) async -> Void
    ) {
        self.mediaType = mediaType
        self.onImportLocalFileURL = onImportLocalFileURL
    }
    
    private var isDark: Bool { colorScheme == .dark }
    private var subtleBlockBg: Color { isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045) }
    private var subtleBorderColor: Color { isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08) }
    
    private var accentColor: Color {
        switch mediaType {
        case .novel: return DSTheme.Colors.novelAccent
        case .comic: return DSTheme.Colors.comicAccent
        case .video: return DSTheme.Colors.videoAccent
        case .music: return DSTheme.Colors.musicAccent
        }
    }
    
    private var sheetTitle: String {
        switch mediaType {
        case .novel: return "Wi-Fi 浏览器无线传书"
        case .comic: return "Wi-Fi 浏览器无线传漫"
        case .video: return "Wi-Fi 浏览器无线传片"
        case .music: return "Wi-Fi 浏览器无线传歌"
        }
    }
    
    private var stepGuideTitle: String {
        switch mediaType {
        case .novel: return "三步无线极速传书"
        case .comic: return "三步无线极速传漫"
        case .video: return "三步无线极速传片"
        case .music: return "三步无线极速传歌"
        }
    }
    
    private var stepGuideSteps: [String] {
        switch mediaType {
        case .novel:
            return [
                "将电脑与当前 iPhone 连接到同一个局域网 Wi-Fi（或手机开启个人热点供电脑连接）；",
                "在电脑浏览器地址栏输入上方显示的 http://... 网址并回车；",
                "点击网页中央的能量球或将电脑上的 TXT / EPUB 电子书拖入球内，液体充满化为水滴飞入手机即自动分章入库。"
            ]
        case .comic:
            return [
                "将电脑与当前 iPhone 连接到同一个局域网 Wi-Fi；",
                "在电脑浏览器地址栏输入上方显示的 http://... 网址并回车；",
                "点击网页中央的能量球或将 CBZ / ZIP / PDF 漫画包拖入球内，液体充满化为水滴飞入手机即自动提取封面入库。"
            ]
        case .video:
            return [
                "将电脑与当前 iPhone 连接到同一个局域网 Wi-Fi；",
                "在电脑浏览器地址栏输入上方显示的 http://... 网址并回车；",
                "点击网页中央的能量球或将 MP4 / MOV / M4V 视频拖入球内，液体充满化为水滴飞入手机即自动出现在影库中。"
            ]
        case .music:
            return [
                "将电脑与当前 iPhone 连接到同一个局域网 Wi-Fi；",
                "在电脑浏览器地址栏输入上方显示的 http://... 网址并回车；",
                "点击网页中央的能量球或将 FLAC / WAV / MP3 / M4A 音频拖入球内，液体充满化为水滴飞入手机即自动提取封面加入乐库。"
            ]
        }
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                DSTheme.Colors.background.ignoresSafeArea()
                
                LinearGradient(
                    colors: [
                        accentColor.opacity(isDark ? 0.16 : 0.08),
                        Color.clear
                    ],
                    startPoint: .top,
                    endPoint: .center
                )
                .ignoresSafeArea()
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: DSTheme.Spacing.lg) {
                        // 顶部动态 Wi-Fi 图标
                        VStack(spacing: 10) {
                            ZStack {
                                Circle()
                                    .fill(accentColor.opacity(isDark ? 0.2 : 0.12))
                                    .frame(width: 84, height: 84)
                                Image(systemName: "wifi")
                                    .font(.system(size: 38, weight: .bold))
                                    .foregroundStyle(accentColor)
                                    .symbolEffect(.pulse, isActive: server.isRunning)
                            }
                            .padding(.top, DSTheme.Spacing.md)
                            
                            Text(sheetTitle)
                                .font(.system(.title3, design: .rounded, weight: .bold))
                                .foregroundStyle(DSTheme.Colors.primaryText)
                            
                            Text(server.statusMessage)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(server.isReceivingFile ? accentColor : DSTheme.Colors.secondaryText)
                        }
                        
                        // 局域网网址大卡片
                        VStack(spacing: 12) {
                            Text("在电脑或另一台设备的浏览器中输入以下网址：")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                            
                            HStack(spacing: 10) {
                                Text(server.serverURLString.isEmpty ? "正在获取局域网地址..." : server.serverURLString)
                                    .font(.system(size: 19, weight: .bold, design: .monospaced))
                                    .foregroundStyle(accentColor)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                
                                #if canImport(UIKit)
                                if !server.serverURLString.isEmpty {
                                    Button {
                                        UIPasteboard.general.string = server.serverURLString
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            didCopyURL = true
                                        }
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                didCopyURL = false
                                            }
                                        }
                                    } label: {
                                        Text(didCopyURL ? "已复制" : "复制")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(accentColor, in: Capsule())
                                    }
                                }
                                #endif
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .frame(maxWidth: .infinity)
                            .background(subtleBlockBg, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(accentColor.opacity(isDark ? 0.5 : 0.38), lineWidth: 1)
                            )
                            
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(DSTheme.Colors.warning)
                                Text("传输期间请保持本窗口处于开启状态，确保电脑与手机连接在同一 Wi-Fi 下。")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(DSTheme.Colors.secondaryText)
                            }
                            .multilineTextAlignment(.center)
                        }
                        .padding(DSTheme.Spacing.md)
                        .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
                        .padding(.horizontal, DSTheme.Spacing.md)
                        
                        // 已接收文件列表
                        if !server.uploadedFiles.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("本次已成功接收并入库 (\(server.uploadedFiles.count))")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .foregroundStyle(DSTheme.Colors.primaryText)
                                
                                ForEach(server.uploadedFiles, id: \.self) { fileName in
                                    HStack(spacing: 8) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                        Text(fileName)
                                            .font(.system(size: 13, design: .monospaced))
                                            .foregroundStyle(DSTheme.Colors.primaryText)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(10)
                                    .background(subtleBlockBg, in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                            .padding(DSTheme.Spacing.md)
                            .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
                            .padding(.horizontal, DSTheme.Spacing.md)
                        }
                        
                        // 操作步骤说明卡片
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(accentColor)
                                Text(stepGuideTitle)
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(DSTheme.Colors.primaryText)
                            }
                            
                            ForEach(Array(stepGuideSteps.enumerated()), id: \.offset) { idx, step in
                                HStack(alignment: .top, spacing: 8) {
                                    Text("\(idx + 1)")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.white)
                                        .frame(width: 18, height: 18)
                                        .background(accentColor, in: Circle())
                                        .padding(.top, 1)
                                    
                                    Text(step)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(DSTheme.Colors.secondaryText)
                                        .lineSpacing(3)
                                }
                            }
                        }
                        .padding(DSTheme.Spacing.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
                        .padding(.horizontal, DSTheme.Spacing.md)
                    }
                    .padding(.bottom, DSTheme.Spacing.xl)
                }
            }
            .navigationTitle(sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") {
                        server.stopServer()
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(accentColor)
                }
            }
            .onAppear {
                server.mediaType = mediaType
                server.onVideoFileReceived = { fileURL in
                    await onImportLocalFileURL(fileURL)
                }
                server.startServer()
            }
            .onDisappear {
                server.stopServer()
            }
        }
    }
}

// MARK: - 3. 局域网共享与家庭 NAS / WebDAV / SMB / FTP 挂载弹窗 (InfuseNetworkShareSheet - 支持小说/漫画/视频/音乐)
public struct InfuseNetworkShareSheet: View {
    public enum ShareProtocolType: String, CaseIterable, Identifiable {
        case webdav = "WebDAV (NAS / 私有云)"
        case smb = "SMB (NAS / 电脑共享)"
        case ftp = "FTP / SFTP"
        case emby = "Emby / Jellyfin 直连"
        
        public var id: String { rawValue }
        
        public var defaultPort: String {
            switch self {
            case .webdav: return "5005"
            case .smb: return "445"
            case .ftp: return "21"
            case .emby: return "8096"
            }
        }
        
        public var schemePrefix: String {
            switch self {
            case .webdav: return "http"
            case .smb: return "smb"
            case .ftp: return "ftp"
            case .emby: return "http"
            }
        }
        
        public func placeholderPath(for mediaType: MediaType) -> String {
            switch mediaType {
            case .novel:
                switch self {
                case .webdav: return "/dav/Books/朱自清散文精选.txt"
                case .smb: return "/Books/朱自清散文精选.txt"
                case .ftp: return "/pub/book.txt"
                case .emby: return "/Items/book_id/Download"
                }
            case .comic:
                switch self {
                case .webdav: return "/dav/Comics/古典水墨分镜集.cbz"
                case .smb: return "/Comics/古典水墨分镜集.cbz"
                case .ftp: return "/pub/comic.cbz"
                case .emby: return "/Items/comic_id/Download"
                }
            case .music:
                switch self {
                case .webdav: return "/dav/Music/Bach_Prelude_BWV846.flac"
                case .smb: return "/Music/Bach_Prelude_BWV846.flac"
                case .ftp: return "/pub/music.flac"
                case .emby: return "/Audio/item_id/stream.flac"
                }
            case .video:
                switch self {
                case .webdav: return "/dav/Videos/video.mp4"
                case .smb: return "/Videos/video.mp4"
                case .ftp: return "/pub/video.mp4"
                case .emby: return "/Videos/item_id/stream.mp4"
                }
            }
        }
    }
    
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedProtocol: ShareProtocolType = .webdav
    @State private var useHTTPS: Bool = false
    @State private var host: String = ""
    @State private var port: String = "5005"
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var remotePath: String = "/dav/"
    @State private var customTitle: String = ""
    @State private var errorMessage: String? = nil
    
    public let mediaType: MediaType
    public let onAddNetworkMedia: (MediaItem, Bool) -> Void
    
    public init(
        mediaType: MediaType = .video,
        onAddNetworkMedia: @escaping (MediaItem, Bool) -> Void
    ) {
        self.mediaType = mediaType
        self.onAddNetworkMedia = onAddNetworkMedia
    }
    
    private var isDark: Bool { colorScheme == .dark }
    private var fieldBg: Color { isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045) }
    private var unselectedChipBg: Color { isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.06) }
    
    private var accentColor: Color {
        switch mediaType {
        case .novel: return DSTheme.Colors.novelAccent
        case .comic: return DSTheme.Colors.comicAccent
        case .video: return DSTheme.Colors.videoAccent
        case .music: return DSTheme.Colors.musicAccent
        }
    }
    
    private var headerTitle: String {
        switch mediaType {
        case .novel: return "挂载家庭 NAS / WebDAV 远程书库"
        case .comic: return "挂载家庭 NAS / WebDAV 远程漫库"
        case .video: return "添加 NAS 视频直链"
        case .music: return "挂载家庭 NAS / WebDAV 无损乐库"
        }
    }
    
    private var headerSubtitle: String {
        switch mediaType {
        case .novel: return "支持 HTTP / WebDAV 按需拉取远程 TXT 与电子书，无需手动下载即可在线分章阅读"
        case .comic: return "支持 HTTP / WebDAV 按需加载远程 CBZ / ZIP / PDF 画册，自动流式解压缓存画页"
        case .video: return "仅添加 Apple AVPlayer 可播放的 HTTP/HTTPS 视频文件直链；不提供 SMB/FTP 客户端"
        case .music: return "支持 HTTP Range 与 WebDAV 直接串流播放 FLAC / WAV / MP3 / M4A，零占用手机存储听歌"
        }
    }
    
    private var pathFieldLabel: String {
        switch mediaType {
        case .novel: return "远程电子书文件路径"
        case .comic: return "远程漫画包或图片路径"
        case .video: return "远程视频文件路径"
        case .music: return "远程音频文件路径"
        }
    }
    
    private var titlePlaceholder: String {
        switch mediaType {
        case .novel: return "例如：朱自清散文精选 (NAS)"
        case .comic: return "例如：浮世绘与古典水墨分镜集 (NAS)"
        case .video: return "例如：Big Buck Bunny 4K HDR (NAS)"
        case .music: return "例如：巴赫 C大调前奏曲 FLAC (NAS)"
        }
    }
    
    private var primaryButtonTitle: String {
        switch mediaType {
        case .novel: return "挂载并立即打开阅读"
        case .comic: return "挂载并立即打开看漫"
        case .video: return "添加并立即播放"
        case .music: return "挂载并立即无损串流播放"
        }
    }
    
    private var primaryButtonIcon: String {
        switch mediaType {
        case .novel: return "book.fill"
        case .comic: return "book.pages.fill"
        case .video: return "play.fill"
        case .music: return "play.fill"
        }
    }
    
    private var secondaryButtonTitle: String {
        switch mediaType {
        case .novel: return "保存挂载至书架"
        case .comic: return "保存挂载至漫阁"
        case .video: return "保存直链至影库"
        case .music: return "保存挂载至乐库"
        }
    }
    
    private var synthesizedURLString: String {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else { return "" }
        
        let scheme: String
        if selectedProtocol == .webdav || selectedProtocol == .emby {
            scheme = useHTTPS ? "https" : "http"
        } else {
            scheme = selectedProtocol.schemePrefix
        }
        
        var authPart = ""
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedUser.isEmpty {
            let encodedUser = trimmedUser.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed) ?? trimmedUser
            if !password.isEmpty {
                let encodedPass = password.addingPercentEncoding(withAllowedCharacters: .urlPasswordAllowed) ?? password
                authPart = "\(encodedUser):\(encodedPass)@"
            } else {
                authPart = "\(encodedUser)@"
            }
        }
        
        let trimmedPort = port.trimmingCharacters(in: .whitespacesAndNewlines)
        let portPart: String
        if !trimmedPort.isEmpty && trimmedPort != "80" && trimmedPort != "443" && !(selectedProtocol == .smb && trimmedPort == "445") {
            portPart = ":\(trimmedPort)"
        } else {
            portPart = ""
        }
        
        var cleanPath = remotePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanPath.hasPrefix("/") {
            cleanPath = "/" + cleanPath
        }
        
        return "\(scheme)://\(authPart)\(trimmedHost)\(portPart)\(cleanPath)"
    }
    
    // [AUDIT-FIX-S07: 界面预览地址脱敏，防止明文显示密码凭据]
    private var sanitizedSynthesizedURLString: String {
        guard !synthesizedURLString.isEmpty else { return "" }
        if let url = URL(string: synthesizedURLString), var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            if comps.password != nil {
                comps.password = "••••••"
            }
            return comps.string ?? synthesizedURLString
        }
        return synthesizedURLString
    }
    // [END AUDIT-FIX-S07]
    
    public var body: some View {
        NavigationStack {
            ZStack {
                DSTheme.Colors.background.ignoresSafeArea()
                
                LinearGradient(
                    colors: [
                        accentColor.opacity(isDark ? 0.16 : 0.08),
                        Color.clear
                    ],
                    startPoint: .top,
                    endPoint: .center
                )
                .ignoresSafeArea()
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: DSTheme.Spacing.lg) {
                        // 顶部介绍
                        VStack(spacing: 6) {
                            Image(systemName: "externaldrive.connected.to.line.below.fill")
                                .font(.system(size: 36))
                                .foregroundStyle(accentColor)
                                .padding(.top, DSTheme.Spacing.sm)
                            Text(headerTitle)
                                .font(.system(.title3, design: .rounded, weight: .bold))
                                .foregroundStyle(DSTheme.Colors.primaryText)
                            Text(headerSubtitle)
                                .font(.system(size: 12))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, DSTheme.Spacing.md)
                        }
                        
                        // 协议选择与配置表单
                        VStack(alignment: .leading, spacing: 14) {
                            Text("传输协议类型")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                            
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(ShareProtocolType.allCases.filter { mediaType != .video || $0 == .webdav || $0 == .emby }) { proto in
                                        let isSelected = (selectedProtocol == proto)
                                        Button {
                                            selectedProtocol = proto
                                            port = proto.defaultPort
                                            if remotePath.isEmpty || remotePath == "/dav/" {
                                                remotePath = proto == .webdav ? "/dav/" : "/"
                                            }
                                        } label: {
                                            Text(mediaType == .video ? (proto == .webdav ? "HTTP / WebDAV 文件直链" : "媒体服务器 HTTP 直链") : proto.rawValue)
                                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                                .foregroundStyle(isSelected ? .white : DSTheme.Colors.primaryText.opacity(0.78))
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 8)
                                                .background(
                                                    isSelected ? AnyShapeStyle(accentColor.gradient) : AnyShapeStyle(unselectedChipBg),
                                                    in: Capsule()
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            
                            if selectedProtocol == .webdav || selectedProtocol == .emby {
                                Toggle("启用 HTTPS 加密连接", isOn: $useHTTPS)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(DSTheme.Colors.primaryText)
                                    .tint(accentColor)
                            }
                            
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("服务器地址 (IP 或域名)")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(DSTheme.Colors.secondaryText)
                                    TextField("如 192.168.1.100", text: $host)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 14, design: .monospaced))
                                        .foregroundStyle(DSTheme.Colors.primaryText)
                                        .autocorrectionDisabled()
                                        .textInputAutocapitalization(.never)
                                        .padding(12)
                                        .background(fieldBg, in: RoundedRectangle(cornerRadius: 10))
                                }
                                
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("端口")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(DSTheme.Colors.secondaryText)
                                    TextField(selectedProtocol.defaultPort, text: $port)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 14, design: .monospaced))
                                        .foregroundStyle(DSTheme.Colors.primaryText)
                                        .frame(width: 82)
                                        .padding(12)
                                        .background(fieldBg, in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                            
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("用户名 (可选)")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(DSTheme.Colors.secondaryText)
                                    TextField("匿名可留空", text: $username)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 14))
                                        .foregroundStyle(DSTheme.Colors.primaryText)
                                        .autocorrectionDisabled()
                                        .textInputAutocapitalization(.never)
                                        .padding(12)
                                        .background(fieldBg, in: RoundedRectangle(cornerRadius: 10))
                                }
                                
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("密码 (可选)")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(DSTheme.Colors.secondaryText)
                                    SecureField("密码", text: $password)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 14))
                                        .foregroundStyle(DSTheme.Colors.primaryText)
                                        .padding(12)
                                        .background(fieldBg, in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                            
                            VStack(alignment: .leading, spacing: 5) {
                                Text(pathFieldLabel)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(DSTheme.Colors.secondaryText)
                                TextField(selectedProtocol.placeholderPath(for: mediaType), text: $remotePath)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 13.5, design: .monospaced))
                                    .foregroundStyle(DSTheme.Colors.primaryText)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                    .padding(12)
                                    .background(fieldBg, in: RoundedRectangle(cornerRadius: 10))
                            }
                            
                            VStack(alignment: .leading, spacing: 5) {
                                Text("显示名称 (可选，留空自动提取文件名)")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(DSTheme.Colors.secondaryText)
                                TextField(titlePlaceholder, text: $customTitle)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 14))
                                    .foregroundStyle(DSTheme.Colors.primaryText)
                                    .padding(12)
                                    .background(fieldBg, in: RoundedRectangle(cornerRadius: 10))
                            }
                            
                            if !synthesizedURLString.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(mediaType == .video ? "视频直链预览：" : "已合成挂载流地址预览：")
                                        .font(.system(size: 11))
                                        .foregroundStyle(DSTheme.Colors.tertiaryText)
                                    Text(sanitizedSynthesizedURLString)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(accentColor)
                                        .lineLimit(2)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(fieldBg, in: RoundedRectangle(cornerRadius: 8))
                            }
                            
                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.red)
                            }
                        }
                        .padding(DSTheme.Spacing.md)
                        .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
                        .padding(.horizontal, DSTheme.Spacing.md)
                        
                        // 底部操作按钮
                        VStack(spacing: DSTheme.Spacing.sm) {
                            Button {
                                submitShare(autoPlay: true)
                            } label: {
                                HStack {
                                    Image(systemName: primaryButtonIcon)
                                    Text(primaryButtonTitle)
                                }
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(accentColor.gradient, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
                            }
                            
                            Button {
                                submitShare(autoPlay: false)
                            } label: {
                                HStack {
                                    Image(systemName: "externaldrive.badge.plus")
                                    Text(secondaryButtonTitle)
                                }
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(DSTheme.Colors.primaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(unselectedChipBg, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
                            }
                        }
                        .padding(.horizontal, DSTheme.Spacing.md)
                    }
                    .padding(.bottom, DSTheme.Spacing.xl)
                }
            }
            .navigationTitle(mediaType == .video ? "NAS 视频直链" : "挂载 NAS / 网络共享")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                }
            }
        }
    }
    
    private func submitShare(autoPlay: Bool) {
        let rawURL = synthesizedURLString
        guard !rawURL.isEmpty,
              let encoded = rawURL.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
              let url = URL(string: rawURL) ?? URL(string: encoded) else {
            errorMessage = "请填写合法的服务器地址与文件路径"
            return
        }
        
        // APPLE-PLAYER-V1: Video has no third-party protocol client.
        guard mediaType != .video || ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            errorMessage = "纯苹果视频版本仅支持 HTTP/HTTPS 直链。SMB 资源可通过系统「文件」连接并下载后导入；FTP 资源需另行下载。"
            return
        }

        var finalTitle = customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if finalTitle.isEmpty {
            let lastComp = (remotePath as NSString).lastPathComponent
            let stripped = (lastComp as NSString).deletingPathExtension
            finalTitle = stripped.isEmpty || stripped == "/" ? "\(selectedProtocol.rawValue) 共享资源" : stripped
        }
        
        let ext = (remotePath as NSString).pathExtension.uppercased()
        let defaultCoverSymbol: String
        let defaultProgressDesc: String
        switch mediaType {
        case .novel:
            defaultCoverSymbol = "book.pages.fill"
            defaultProgressDesc = "NAS 远程书籍"
        case .comic:
            defaultCoverSymbol = "photo.stack.fill"
            defaultProgressDesc = "NAS 远程画册"
        case .video:
            defaultCoverSymbol = "externaldrive.connected.to.line.below.fill"
            defaultProgressDesc = "NAS 串流"
        case .music:
            defaultCoverSymbol = "music.quarternote.3"
            defaultProgressDesc = "NAS 无损串流"
        }
        
        let item = MediaItem(
            type: mediaType,
            title: finalTitle,
            subtitle: "\(selectedProtocol.rawValue) · \(host)",
            fileFormat: ext.isEmpty ? selectedProtocol.schemePrefix.uppercased() : ext,
            fileSizeDescription: "NAS 挂载",
            progress: 0.0,
            progressDescription: defaultProgressDesc,
            coverSymbol: defaultCoverSymbol,
            localRelativePath: url.absoluteString,
            duration: 0.0,
            isStreamMedia: true
        )
        
        onAddNetworkMedia(item, autoPlay)
        dismiss()
    }
}

// MARK: - 3B. 通用在线直链与批量列表导入弹窗 (UniversalStreamImportSheet - 支持小说/漫画/音乐，完美适配白天/黑夜模式)
public struct UniversalStreamImportSheet: View {
    public enum InputMode: String, CaseIterable {
        case singleURL = "单条在线直链"
        case batchList = "批量列表 / M3U 解析"
    }
    
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    public let mediaType: MediaType
    public let onAddItems: ([MediaItem], Bool) -> Void
    
    @State private var inputMode: InputMode = .singleURL
    @State private var urlText: String = ""
    @State private var titleText: String = ""
    @State private var playlistText: String = ""
    @State private var validationError: String? = nil
    
    public init(
        mediaType: MediaType,
        onAddItems: @escaping ([MediaItem], Bool) -> Void
    ) {
        self.mediaType = mediaType
        self.onAddItems = onAddItems
    }
    
    private var isDark: Bool { colorScheme == .dark }
    private var fieldBg: Color { isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045) }
    private var fieldBorder: Color { isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08) }
    private var unselectedChipBg: Color { isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06) }
    
    private var accentColor: Color {
        switch mediaType {
        case .novel: return DSTheme.Colors.novelAccent
        case .comic: return DSTheme.Colors.comicAccent
        case .video: return DSTheme.Colors.videoAccent
        case .music: return DSTheme.Colors.musicAccent
        }
    }
    
    private var headerIcon: String {
        switch mediaType {
        case .novel: return "book.and.wrench.fill"
        case .comic: return "photo.on.rectangle.angled"
        case .video: return "antenna.radiowaves.left.and.right"
        case .music: return "waveform.badge.plus"
        }
    }
    
    private var headerTitle: String {
        switch mediaType {
        case .novel: return "添加在线书籍直链与书单"
        case .comic: return "添加在线漫画包与多图直链"
        case .video: return "添加在线流媒体与播放列表"
        case .music: return "添加在线无损音频与 M3U 歌单"
        }
    }
    
    private var headerSubtitle: String {
        switch mediaType {
        case .novel: return "支持 HTTP / HTTPS / WebDAV 远程 TXT 与 EPUB 直链，自动拉取正文并智能分章"
        case .comic: return "支持远程 CBZ / ZIP / PDF 漫画包直链，或粘贴多行图片直链自动合成连载画册"
        case .video: return "支持 HTTP / HTTPS / HLS (.m3u8) 与 M3U 播放列表"
        case .music: return "支持 FLAC / WAV / MP3 / M4A / HLS 在线音频直链与 #EXTM3U 歌单批量解析"
        }
    }
    
    private var batchExampleText: String {
        switch mediaType {
        case .novel:
            return "示例格式（每行一条书籍直链或 #EXTINF）：\n#EXTM3U\n#EXTINF:-1,朱自清散文选\nhttps://example.com/books/zhuziqing.txt"
        case .comic:
            return "示例格式（粘贴多行图片直链将自动合成为一册多页漫画，或粘贴多个 .cbz/.pdf 链接）：\nhttps://example.com/comic/page_01.jpg\nhttps://example.com/comic/page_02.jpg"
        case .video:
            return "示例格式：\n#EXTM3U\n#EXTINF:-1,4K 演示频道\nhttps://example.com/live/stream.m3u8"
        case .music:
            return "示例格式：\n#EXTM3U\n#EXTINF:-1,巴赫 - C大调前奏曲\nhttps://example.com/music/bach_prelude.flac"
        }
    }
    
    private var formatTags: [String] {
        switch mediaType {
        case .novel: return ["TXT 直链", "EPUB 直链", "Markdown", "WebDAV", "UTF-8/GB18030"]
        case .comic: return ["CBZ/ZIP 直链", "PDF 画册", "多图合集", "WEBP/PNG/JPG", "WebDAV"]
        case .video: return ["HLS (.m3u8)", "MP4/MOV", "HTTP/HTTPS"]
        case .music: return ["FLAC 无损", "WAV/ALAC", "MP3/M4A", "M3U/M3U8 歌单", "WebDAV"]
        }
    }
    
    private var primaryActionTitle: String {
        switch mediaType {
        case .novel: return "添加并立即打开阅读"
        case .comic: return "添加并立即打开看漫"
        case .video: return "添加并立即播放"
        case .music: return "添加并立即播放听歌"
        }
    }
    
    private var secondaryActionTitle: String {
        switch mediaType {
        case .novel: return "仅添加至书架"
        case .comic: return "仅添加至漫阁"
        case .video: return "仅添加至影库"
        case .music: return "仅添加至乐库"
        }
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                DSTheme.Colors.background.ignoresSafeArea()
                
                LinearGradient(
                    colors: [
                        accentColor.opacity(isDark ? 0.16 : 0.08),
                        Color.clear
                    ],
                    startPoint: .top,
                    endPoint: .center
                )
                .ignoresSafeArea()
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: DSTheme.Spacing.lg) {
                        // 顶部图标与说明
                        VStack(spacing: DSTheme.Spacing.xs) {
                            Image(systemName: headerIcon)
                                .font(.system(size: 38))
                                .foregroundStyle(accentColor)
                                .padding(.top, DSTheme.Spacing.md)
                            
                            Text(headerTitle)
                                .font(.system(.title3, design: .rounded, weight: .bold))
                                .foregroundStyle(DSTheme.Colors.primaryText)
                            
                            Text(headerSubtitle)
                                .font(.system(.caption, design: .rounded))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, DSTheme.Spacing.lg)
                        }
                        
                        // 模式切换胶囊
                        HStack(spacing: 8) {
                            ForEach(InputMode.allCases, id: \.self) { mode in
                                let isSelected = (inputMode == mode)
                                Button {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                        inputMode = mode
                                        validationError = nil
                                    }
                                } label: {
                                    Text(mode.rawValue)
                                        .font(.system(size: 13, weight: .bold, design: .rounded))
                                        .foregroundStyle(isSelected ? .white : DSTheme.Colors.primaryText.opacity(0.75))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(
                                            isSelected ? AnyShapeStyle(accentColor.gradient) : AnyShapeStyle(unselectedChipBg),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, DSTheme.Spacing.md)
                        
                        // 输入表单卡片
                        VStack(alignment: .leading, spacing: DSTheme.Spacing.md) {
                            if inputMode == .singleURL {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("远程资源直链 (URL)")
                                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                                        .foregroundStyle(DSTheme.Colors.secondaryText)
                                    
                                    HStack(spacing: 8) {
                                        TextField("https://... 或 http://...", text: $urlText)
                                            .textFieldStyle(.plain)
                                            .font(.system(size: 14, design: .monospaced))
                                            .foregroundStyle(DSTheme.Colors.primaryText)
                                            .autocorrectionDisabled()
                                            .textInputAutocapitalization(.never)
                                        
                                        #if canImport(UIKit)
                                        Button {
                                            if let clip = UIPasteboard.general.string {
                                                urlText = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                                                if titleText.isEmpty, let candidateURL = URL(string: urlText) {
                                                    let candidate = candidateURL.deletingPathExtension().lastPathComponent
                                                    if !candidate.isEmpty && candidate != "/" {
                                                        titleText = candidate.removingPercentEncoding ?? candidate
                                                    }
                                                }
                                            }
                                        } label: {
                                            Text("粘贴")
                                                .font(.system(size: 12, weight: .medium))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(accentColor.opacity(0.18), in: Capsule())
                                                .foregroundStyle(accentColor)
                                        }
                                        #endif
                                    }
                                    .padding(DSTheme.Spacing.md)
                                    .background(fieldBg, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md)
                                            .strokeBorder(accentColor.opacity(urlText.isEmpty ? 0.25 : 0.65), lineWidth: 1)
                                    )
                                }
                                
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("显示名称 (可选)")
                                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                                        .foregroundStyle(DSTheme.Colors.secondaryText)
                                    
                                    TextField("若留空则自动从链接提取名称", text: $titleText)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 14))
                                        .foregroundStyle(DSTheme.Colors.primaryText)
                                        .padding(DSTheme.Spacing.md)
                                        .background(fieldBg, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md)
                                                .strokeBorder(fieldBorder, lineWidth: 1)
                                        )
                                }
                            } else {
                                if mediaType == .comic {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("画册名称 (用于多图直链合成一册)")
                                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                                            .foregroundStyle(DSTheme.Colors.secondaryText)
                                        TextField("例如：在线连载分镜画集 第 1 话", text: $titleText)
                                            .textFieldStyle(.plain)
                                            .font(.system(size: 14))
                                            .foregroundStyle(DSTheme.Colors.primaryText)
                                            .padding(DSTheme.Spacing.md)
                                            .background(fieldBg, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
                                    }
                                }
                                
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("多行直链或 #EXTM3U 列表内容")
                                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                                            .foregroundStyle(DSTheme.Colors.secondaryText)
                                        Spacer()
                                        #if canImport(UIKit)
                                        Button {
                                            if let clip = UIPasteboard.general.string {
                                                playlistText = clip
                                            }
                                        } label: {
                                            Text("粘贴剪贴板")
                                                .font(.system(size: 12, weight: .medium))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(accentColor.opacity(0.18), in: Capsule())
                                                .foregroundStyle(accentColor)
                                        }
                                        #endif
                                    }
                                    
                                    TextEditor(text: $playlistText)
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(DSTheme.Colors.primaryText)
                                        .scrollContentBackground(.hidden)
                                        .frame(minHeight: 140)
                                        .padding(10)
                                        .background(fieldBg, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md)
                                                .strokeBorder(accentColor.opacity(playlistText.isEmpty ? 0.25 : 0.65), lineWidth: 1)
                                        )
                                    
                                    Text(batchExampleText)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(DSTheme.Colors.tertiaryText)
                                }
                            }
                            
                            // 协议标签提示
                            VStack(alignment: .leading, spacing: 8) {
                                Text("支持格式与传输协议")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .foregroundStyle(DSTheme.Colors.tertiaryText)
                                
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(formatTags, id: \.self) { tag in
                                            Text(tag)
                                                .font(.system(size: 11, weight: .medium))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(unselectedChipBg, in: Capsule())
                                                .foregroundStyle(DSTheme.Colors.secondaryText)
                                        }
                                    }
                                }
                            }
                            
                            if let error = validationError {
                                Text(error)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.red.opacity(0.9))
                                    .padding(.top, 4)
                            }
                        }
                        .padding(DSTheme.Spacing.md)
                        .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
                        .padding(.horizontal, DSTheme.Spacing.md)
                        
                        // 操作按钮
                        VStack(spacing: DSTheme.Spacing.sm) {
                            Button {
                                submit(autoOpen: true)
                            } label: {
                                HStack {
                                    Image(systemName: "play.fill")
                                    Text(primaryActionTitle)
                                }
                                .font(.system(.headline, design: .rounded, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(accentColor.gradient, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
                            }
                            
                            Button {
                                submit(autoOpen: false)
                            } label: {
                                Text(secondaryActionTitle)
                                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                    .foregroundStyle(DSTheme.Colors.primaryText)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(unselectedChipBg, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
                            }
                        }
                        .padding(.horizontal, DSTheme.Spacing.md)
                    }
                    .padding(.bottom, DSTheme.Spacing.xl)
                }
            }
            .navigationTitle("添加在线直链")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                    .foregroundStyle(DSTheme.Colors.secondaryText)
                }
            }
        }
    }
    
    private func submit(autoOpen: Bool) {
        if inputMode == .singleURL {
            let trimmedURL = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedURL.isEmpty else {
                validationError = "请输入或粘贴有效的在线直链 URL"
                return
            }
            guard let parsedURL = URL(string: trimmedURL) ?? URL(string: trimmedURL.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? ""),
                  let scheme = parsedURL.scheme?.lowercased(),
                  ["http", "https", "ftp", "smb"].contains(scheme) else {
                validationError = "请输入以 http://、https://、smb:// 开头的有效地址"
                return
            }
            
            var finalTitle = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
            if finalTitle.isEmpty {
                let rawName = parsedURL.deletingPathExtension().lastPathComponent
                let decoded = rawName.removingPercentEncoding ?? rawName
                finalTitle = (decoded.isEmpty || decoded == "/") ? "在线媒体 (\(parsedURL.host ?? "直链"))" : decoded
            }
            
            let item = makeStreamItem(title: finalTitle, urlString: parsedURL.absoluteString, parsedURL: parsedURL)
            onAddItems([item], autoOpen)
            dismiss()
        } else {
            let lines = playlistText.components(separatedBy: .newlines)
            var extractedEntries: [(title: String?, url: URL)] = []
            var pendingTitle: String? = nil
            
            for rawLine in lines {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty { continue }
                if line.uppercased().hasPrefix("#EXTINF:") {
                    if let commaRange = line.range(of: ",", options: .backwards) {
                        let name = String(line[commaRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !name.isEmpty { pendingTitle = name }
                    }
                } else if line.hasPrefix("#") {
                    continue
                } else if let u = URL(string: line) ?? URL(string: line.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? ""),
                          let scheme = u.scheme?.lowercased(),
                          ["http", "https", "ftp", "smb"].contains(scheme) {
                    extractedEntries.append((pendingTitle, u))
                    pendingTitle = nil
                }
            }
            
            guard !extractedEntries.isEmpty else {
                validationError = "未能从输入内容中识别出有效的 http/https 链接"
                return
            }
            
            // 漫画批量图片直链特殊处理：若全部为图片直链（或超过1张图片），合成为一本多页在线漫画册
            let imageExts: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "bmp", "avif"]
            if mediaType == .comic && extractedEntries.count > 1 && extractedEntries.allSatisfy({ imageExts.contains($0.url.pathExtension.lowercased()) }) {
                let joinedURLs = extractedEntries.map { $0.url.absoluteString }.joined(separator: "\n")
                let albumTitle = titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? (extractedEntries.first?.title ?? "在线连载多图画册 (\(extractedEntries.count)P)")
                    : titleText.trimmingCharacters(in: .whitespacesAndNewlines)
                let albumItem = MediaItem(
                    type: .comic,
                    title: albumTitle,
                    subtitle: "在线多图画册 · 共 \(extractedEntries.count) 页",
                    fileFormat: "ONLINE",
                    fileSizeDescription: "在线直链",
                    progress: 0.0,
                    progressDescription: "P1 / P\(extractedEntries.count)",
                    coverSymbol: "photo.stack.fill",
                    localRelativePath: joinedURLs,
                    duration: Double(extractedEntries.count),
                    isStreamMedia: true
                )
                onAddItems([albumItem], autoOpen)
                dismiss()
                return
            }
            
            let items: [MediaItem] = extractedEntries.enumerated().map { idx, entry in
                let fallbackName = entry.url.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? "在线条目 \(idx + 1)"
                let t = entry.title ?? (fallbackName.isEmpty || fallbackName == "/" ? "在线条目 \(idx + 1)" : fallbackName)
                return makeStreamItem(title: t, urlString: entry.url.absoluteString, parsedURL: entry.url)
            }
            onAddItems(items, autoOpen)
            dismiss()
        }
    }
    
    private func makeStreamItem(title: String, urlString: String, parsedURL: URL) -> MediaItem {
        let ext = parsedURL.pathExtension.uppercased()
        let hostName = parsedURL.host ?? "远程服务器"
        switch mediaType {
        case .novel:
            return MediaItem(
                type: .novel,
                title: title,
                subtitle: "在线远程书籍 · \(hostName)",
                fileFormat: ext.isEmpty ? "TXT" : ext,
                fileSizeDescription: "在线直链",
                progress: 0.0,
                progressDescription: "在线阅读",
                coverSymbol: "book.pages.fill",
                localRelativePath: urlString,
                isStreamMedia: true
            )
        case .comic:
            return MediaItem(
                type: .comic,
                title: title,
                subtitle: "在线远程画册 · \(hostName)",
                fileFormat: ext.isEmpty ? "CBZ" : ext,
                fileSizeDescription: "在线直链",
                progress: 0.0,
                progressDescription: "在线看漫",
                coverSymbol: "photo.stack.fill",
                localRelativePath: urlString,
                duration: 12,
                isStreamMedia: true
            )
        case .video:
            return MediaItem(
                type: .video,
                title: title,
                subtitle: "在线流媒体 · \(hostName)",
                fileFormat: ext.isEmpty ? "STREAM" : ext,
                fileSizeDescription: "实时流",
                progress: 0.0,
                progressDescription: "在线播放",
                coverSymbol: "antenna.radiowaves.left.and.right",
                localRelativePath: urlString,
                isStreamMedia: true
            )
        case .music:
            return MediaItem(
                type: .music,
                title: title,
                subtitle: "在线无损音频 · \(hostName)",
                fileFormat: ext.isEmpty ? "AUDIO" : ext,
                fileSizeDescription: "在线串流",
                progress: 0.0,
                progressDescription: "在线听歌",
                coverSymbol: "music.quarternote.3",
                localRelativePath: urlString,
                duration: 210,
                isStreamMedia: true
            )
        }
    }
}

// MARK: - 4. Finder / iTunes 数据线文件共享与收件箱全盘扫描器 (InfuseFolderScanner)
public enum InfuseFolderScanner {
    /// 扫描 Documents 根目录、Documents/Inbox 与 Documents/Videos 中尚未入库的视频文件并自动入库
    @MainActor
    public static func scanAndImportUnregisteredVideos() async -> Int {
        let storage = StorageCoordinator.shared
        let existingPaths = Set(storage.videoItems.compactMap { $0.localRelativePath })
        
        guard let docsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return 0
        }
        
        let videosDir = docsURL.appendingPathComponent("Videos", isDirectory: true)
        try? FileManager.default.createDirectory(at: videosDir, withIntermediateDirectories: true)
        let inboxDir = docsURL.appendingPathComponent("Inbox", isDirectory: true)
        
        let scanDirs = [docsURL, inboxDir, videosDir]
        var candidateURLs: [URL] = []
        
        for dir in scanDirs {
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            
            for fileURL in urls {
                let ext = fileURL.pathExtension.lowercased()
                guard InfuseSupportedFormats.isSupportedVideo(extension: ext) else { continue }
                let relPath = String(fileURL.path.dropFirst(docsURL.path.count + 1))
                if existingPaths.contains(relPath) {
                    continue
                }
                candidateURLs.append(fileURL)
            }
        }
        
        var importedCount = 0
        for candidate in candidateURLs {
            guard (try? await InfuseMediaProbe.validatePlayableVideo(at: candidate)) != nil else { continue }
            let fileName = candidate.lastPathComponent
            guard let destURL = try? FileImportService.shared.moveSharedImport(from: candidate, to: videosDir) else { continue }

            let fileSize = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
            guard fileSize > 0 else { continue }
            
            let sizeStr = ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
            let ext = destURL.pathExtension.uppercased()
            let title = destURL.deletingPathExtension().lastPathComponent
            
            var durationSecs: Double = 0
            var specsBadge = "Finder/共享导入"
            if let probed = await VideoPlayerEngine.probeMediaSpecs(from: destURL) {
                if probed.durationSeconds > 0 {
                    durationSecs = probed.durationSeconds
                }
                specsBadge = probed.libraryCardBadge
            }
            let captureTime = durationSecs > 0 ? min(max(durationSecs * 0.08, 1.0), 5.0) : 1.5
            let thumbData = await VideoPlayerEngine.extractThumbnail(from: destURL, at: captureTime)
            
            let total = Int(durationSecs)
            let h = total / 3600
            let m = (total % 3600) / 60
            let s = total % 60
            let timeStr = h > 0 ? String(format: "%02d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
            
            let newItem = MediaItem(
                type: .video,
                title: title,
                subtitle: durationSecs > 0 ? "\(specsBadge) · \(timeStr)" : specsBadge,
                fileFormat: ext.isEmpty ? "VIDEO" : ext,
                fileSizeDescription: sizeStr,
                progress: 0.0,
                progressDescription: durationSecs > 0 ? "00:00 / \(timeStr)" : "00:00",
                coverSymbol: "film.fill",
                localRelativePath: "Videos/\(destURL.lastPathComponent)",
                duration: durationSecs,
                coverImageData: thumbData,
                isStreamMedia: false,
                importFileName: fileName
            )
            if await storage.importItem(newItem) { importedCount += 1 }
        }
        
        return importedCount
    }
}
