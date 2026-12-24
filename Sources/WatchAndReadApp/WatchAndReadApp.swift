import SwiftUI
import CoreDesignSystem
import CoreStorage
import CoreFileIO
import FeatureVideo
import AVFoundation
#if canImport(UIKit)
import UIKit

// MARK: - 全局定向代理 (强制全应用竖屏，仅视频播放开放横竖屏)
class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        return AppOrientationManager.shared.supportedOrientations
    }
}
#endif

@main
public struct WatchAndReadApp: App {
    #if canImport(UIKit)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif

    @State private var isSplashActive: Bool = true

    public init() {}
    
    public var body: some Scene {
        WindowGroup {
            ZStack {
                RootTabView()
                
                if isSplashActive {
                    SplashScreenView {
                        withAnimation(.easeInOut(duration: 0.35)) {
                            isSplashActive = false
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
                    .zIndex(999)
                }
            }
            .onOpenURL { url in
                handleIncomingURL(url)
            }
        }
    }
    
    /// 处理来自外部应用（如系统「文件」App、AirDrop 隔空投送等「用其他应用打开」）传入的媒体文件
    private func handleIncomingURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        Task {
            let storage = StorageCoordinator.shared
            let fileService = FileImportService.shared
            
            if InfuseSupportedFormats.isSupportedVideo(extension: ext) {
                guard (try? await InfuseMediaProbe.validatePlayableVideo(at: url)) != nil else { return }
                // APPLE-PLAYER-V1: Only native candidate formats enter the video import path.
                if let (destURL, relPath, sizeStr) = try? fileService.copyFileToSandbox(from: url, for: .video) {
                    var durationSecs: Double = 0
                    var specsBadge = "外部导入"
                    if let probed = await VideoPlayerEngine.probeMediaSpecs(from: destURL) {
                        if probed.durationSeconds > 0 {
                            durationSecs = probed.durationSeconds
                        }
                        specsBadge = probed.libraryCardBadge
                    }
                    if durationSecs <= 0 {
                        let asset = AVURLAsset(url: destURL)
                        if let d = try? await asset.load(.duration) {
                            let s = CMTimeGetSeconds(d)
                            if s.isFinite && s > 0 { durationSecs = s }
                        }
                    }
                    let captureTime = durationSecs > 0 ? min(max(durationSecs * 0.08, 1.0), 5.0) : 1.5
                    let thumbData = await VideoPlayerEngine.extractThumbnail(from: destURL, at: captureTime)
                    let total = Int(durationSecs)
                    let h = total / 3600
                    let m = (total % 3600) / 60
                    let s = total % 60
                    let timeStr = h > 0 ? String(format: "%02d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
                    let item = MediaItem(
                        type: .video,
                        title: destURL.deletingPathExtension().lastPathComponent,
                        subtitle: durationSecs > 0 ? "\(specsBadge) · \(timeStr)" : specsBadge,
                        fileFormat: ext.uppercased(),
                        fileSizeDescription: sizeStr,
                        progress: 0.0,
                        progressDescription: "00:00 / \(timeStr)",
                        coverSymbol: "play.rectangle.fill",
                        localRelativePath: relPath,
                        duration: durationSecs,
                        coverImageData: thumbData,
                        importFileName: url.lastPathComponent
                    )
                    await storage.importItem(item, discardFileIfDeclined: destURL.standardizedFileURL != url.standardizedFileURL)
                }
            // [AUDIT-FIX-S18: 补齐外部打开方式对 PDF 与 CBR 漫画格式的直接支持，统一内部与外部入口]
            } else if ["zip", "cbz", "cbr", "pdf"].contains(ext) {
                // 漫画压缩包与 PDF 画册
                if let (destURL, relPath, sizeStr) = try? fileService.copyFileToSandbox(from: url, for: .comic) {
                    let coverData: Data?
                    let count: Int
                    if ext == "pdf" {
                        count = PDFComicExtractor.pageCount(from: destURL)
                        coverData = PDFComicExtractor.extractCoverImage(from: destURL)
                    } else {
                        coverData = ZipArchiveExtractor.extractCoverImage(from: destURL)
                        count = (try? ZipArchiveExtractor.listEntries(from: destURL))?.filter { $0.isImage && !$0.isHiddenOrSystem }.count ?? 1
                    }
                    let item = MediaItem(
                        type: .comic,
                        title: destURL.deletingPathExtension().lastPathComponent,
                        subtitle: "\(count) 页画册 · 外部导入",
                        fileFormat: ext.uppercased(),
                        fileSizeDescription: sizeStr,
                        progress: 0.0,
                        progressDescription: "P1 / P\(count)",
                        coverSymbol: ext == "pdf" ? "doc.richtext.fill" : "photo.stack.fill",
                        localRelativePath: relPath,
                        duration: Double(count),
                        coverImageData: coverData,
                        importFileName: url.lastPathComponent
                    )
                    await storage.importItem(item, discardFileIfDeclined: destURL.standardizedFileURL != url.standardizedFileURL)
                }
            // [END AUDIT-FIX-S18]
            } else if ["txt", "epub"].contains(ext) {
                // 小说文件
                if let (destURL, relPath, sizeStr) = try? fileService.copyFileToSandbox(from: url, for: .novel) {
                    let item = MediaItem(
                        type: .novel,
                        title: destURL.deletingPathExtension().lastPathComponent,
                        subtitle: "外部导入图书",
                        fileFormat: ext.uppercased(),
                        fileSizeDescription: sizeStr,
                        progress: 0.0,
                        progressDescription: "未开始",
                        coverSymbol: "book.closed.fill",
                        localRelativePath: relPath,
                        importFileName: url.lastPathComponent
                    )
                    await storage.importItem(item, discardFileIfDeclined: destURL.standardizedFileURL != url.standardizedFileURL)
                }
            } else if ["mp3", "flac", "wav", "m4a", "aac"].contains(ext) {
                // 音频文件
                if let (destURL, relPath, sizeStr) = try? fileService.copyFileToSandbox(from: url, for: .music) {
                    let (t, a, d, cover) = await fileService.parseAudioMetadata(fileURL: destURL)
                    let total = Int(d)
                    let timeStr = String(format: "%02d:%02d", total / 60, total % 60)
                    let item = MediaItem(
                        type: .music,
                        title: t,
                        subtitle: a,
                        fileFormat: ext.uppercased(),
                        fileSizeDescription: sizeStr,
                        progress: 0.0,
                        progressDescription: "00:00 / \(timeStr)",
                        coverSymbol: "music.note",
                        localRelativePath: relPath,
                        duration: d,
                        coverImageData: cover,
                        importFileName: url.lastPathComponent
                    )
                    await storage.importItem(item, discardFileIfDeclined: destURL.standardizedFileURL != url.standardizedFileURL)
                }
            }
        }
    }
}
