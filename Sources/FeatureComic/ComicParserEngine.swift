import SwiftUI
import Foundation
import CoreStorage
import CoreFileIO
#if canImport(UIKit)
import UIKit
#endif

public struct ComicPage: Identifiable, Sendable, Hashable {
    public let id: Int // 1-indexed
    public let title: String
    public let fileURL: URL?
    public let fallbackText: String
    public let sceneTitle: String
    public let sfxText: String
    public let panelColor: Color
    
    public init(
        id: Int,
        title: String,
        fileURL: URL? = nil,
        fallbackText: String = "",
        sceneTitle: String = "",
        sfxText: String = "",
        panelColor: Color = .gray
    ) {
        self.id = id
        self.title = title
        self.fileURL = fileURL
        self.fallbackText = fallbackText
        self.sceneTitle = sceneTitle
        self.sfxText = sfxText
        self.panelColor = panelColor
    }
}

public final class ComicParserEngine: @unchecked Sendable {
    public static let shared = ComicParserEngine()
    
    private init() {}
    
    /// 同步快速预检与加载画页（解决初次渲染时总页数为1导致的空状态与Slider边界崩溃）
    public static func loadPagesSync(for comic: MediaItem) -> [ComicPage] {
        let imageExtensions = ["jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "jfif", "avif"]
        // 1. 优先检查专属解压/相册合成缓存目录是否已有画页
        let cacheDir = extractedCacheDirectory(for: comic.id)
        if let cachedFiles = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) {
            let images = cachedFiles.filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            if !images.isEmpty {
                let sorted = images.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                return sorted.enumerated().map { index, url in
                    ComicPage(id: index + 1, title: "第 \(index + 1) 页", fileURL: url)
                }
            }
        }
        
        if let localURL = comic.resolvedFileURL, localURL.isFileURL, FileManager.default.fileExists(atPath: localURL.path) {
            let ext = localURL.pathExtension.lowercased()
            if imageExtensions.contains(ext) {
                return [ComicPage(id: 1, title: "第 1 页", fileURL: localURL)]
            }
            if comic.localRelativePath != nil {
                return []
            }
        }
        if comic.localRelativePath != nil {
            return []
        }
        return generateMockComicPages(for: comic)
    }
    
    /// 加载指定漫画的所有画页，支持本地与远程 ZIP/CBZ/PDF/图片长卷/相册合成画册解压缓存与多页流加载
    public static func loadPages(for comic: MediaItem) async -> [ComicPage] {
        let imageExtensions = ["jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "jfif", "avif"]
        let cacheDir = extractedCacheDirectory(for: comic.id)
        
        // 0. 优先检查缓存目录是否已有解压画页或相册导入画页
        if let cachedFiles = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) {
            let images = cachedFiles.filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            if !images.isEmpty {
                let sorted = images.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                return sorted.enumerated().map { index, url in
                    ComicPage(id: index + 1, title: "第 \(index + 1) 页", fileURL: url)
                }
            }
        }
        
        // 1. 如果有本地物理归档文件
        if let localURL = comic.resolvedFileURL, localURL.isFileURL, FileManager.default.fileExists(atPath: localURL.path) {
            let ext = localURL.pathExtension.lowercased()
            
            // 格式 A：PDF 格式画册
            if ext == "pdf" || PDFComicExtractor.isPDFFile(url: localURL) {
                let imageURLs = PDFComicExtractor.extractAllPages(from: localURL, to: cacheDir)
                if !imageURLs.isEmpty {
                    return imageURLs.enumerated().map { index, url in
                        ComicPage(id: index + 1, title: "第 \(index + 1) 页", fileURL: url)
                    }
                }
            }
            
            // 格式 B：ZIP / CBZ 压缩包
            if ext == "zip" || ext == "cbz" || ZipArchiveExtractor.isZipFile(url: localURL) {
                do {
                    let imageURLs = try ZipArchiveExtractor.extractAllImages(from: localURL, to: cacheDir)
                    if !imageURLs.isEmpty {
                        return imageURLs.enumerated().map { index, url in
                            ComicPage(
                                id: index + 1,
                                title: "第 \(index + 1) 页",
                                fileURL: url
                            )
                        }
                    }
                } catch {
                    print("[ComicParserEngine] 解压漫画包失败: \(error)")
                }
            }
            
            // 格式 C：单张高清图片 (JPG / PNG / WEBP)
            if imageExtensions.contains(ext) {
                return [
                    ComicPage(id: 1, title: "第 1 页", fileURL: localURL)
                ]
            }
            
            // 格式 D：目录中包含多张图片
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: localURL.path, isDirectory: &isDir), isDir.boolValue {
                if let subfiles = try? FileManager.default.contentsOfDirectory(at: localURL, includingPropertiesForKeys: nil) {
                    let images = subfiles.filter { imageExtensions.contains($0.pathExtension.lowercased()) }
                    if !images.isEmpty {
                        let sorted = images.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                        return sorted.enumerated().map { index, url in
                            ComicPage(id: index + 1, title: "第 \(index + 1) 页", fileURL: url)
                        }
                    }
                }
            }
        }
        
        // 1B. 如果是远程在线直链 / WebDAV / 多图 URL 列表
        if let rawPath = comic.localRelativePath {
            let lines = rawPath
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.lowercased().hasPrefix("http://") || $0.lowercased().hasPrefix("https://") }
            
            if lines.count > 1 {
                // 多图直链合成画册：按序异步拉取图片并写入缓存目录
                var downloadedPages: [ComicPage] = []
                for (idx, line) in lines.enumerated() {
                    let safeStr = line.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? line
                    guard let remoteURL = URL(string: line) ?? URL(string: safeStr),
                          let (data, _) = try? await URLSession.shared.data(from: remoteURL),
                          !data.isEmpty else { continue }
                    let ext = remoteURL.pathExtension.lowercased()
                    let validExt = imageExtensions.contains(ext) ? ext : "jpg"
                    let outURL = cacheDir.appendingPathComponent(String(format: "page_%04d.%@", idx + 1, validExt))
                    try? data.write(to: outURL, options: .atomic)
                    downloadedPages.append(ComicPage(id: downloadedPages.count + 1, title: "第 \(downloadedPages.count + 1) 页", fileURL: outURL))
                }
                if !downloadedPages.isEmpty {
                    return downloadedPages
                }
            } else if let remoteURL = comic.resolvedFileURL,
                      let scheme = remoteURL.scheme?.lowercased(),
                      (scheme == "http" || scheme == "https") {
                if let (remoteData, _) = try? await URLSession.shared.data(from: remoteURL), !remoteData.isEmpty {
                    let ext = remoteURL.pathExtension.lowercased()
                    let tempArchiveURL = FileManager.default.temporaryDirectory.appendingPathComponent("remote_comic_\(comic.id.uuidString).\(ext.isEmpty ? "cbz" : ext)")
                    defer { try? FileManager.default.removeItem(at: tempArchiveURL) }
                    try? remoteData.write(to: tempArchiveURL, options: .atomic)
                    
                    if ext == "pdf" || PDFComicExtractor.isPDFFile(url: tempArchiveURL) {
                        let imageURLs = PDFComicExtractor.extractAllPages(from: tempArchiveURL, to: cacheDir)
                        if !imageURLs.isEmpty {
                            return imageURLs.enumerated().map { index, url in
                                ComicPage(id: index + 1, title: "第 \(index + 1) 页", fileURL: url)
                            }
                        }
                    } else if ext == "zip" || ext == "cbz" || ZipArchiveExtractor.isZipFile(url: tempArchiveURL) {
                        if let imageURLs = try? ZipArchiveExtractor.extractAllImages(from: tempArchiveURL, to: cacheDir), !imageURLs.isEmpty {
                            return imageURLs.enumerated().map { index, url in
                                ComicPage(id: index + 1, title: "第 \(index + 1) 页", fileURL: url)
                            }
                        }
                    } else {
                        let validExt = imageExtensions.contains(ext) ? ext : "jpg"
                        let outURL = cacheDir.appendingPathComponent("page_0001.\(validExt)")
                        try? remoteData.write(to: outURL, options: .atomic)
                        return [ComicPage(id: 1, title: "第 1 页", fileURL: outURL)]
                    }
                }
            }
        }
        
        // 2. 如果是用户导入的真实文件（localRelativePath != nil），但未解压出图片或解压失败：
        // 绝不静默展示预置 Demo 假分镜！返回空数组让界面提示「未能解析出漫画图片」
        if comic.localRelativePath != nil {
            print("[ComicParserEngine] 用户导入漫画未能解压出画页: \(comic.title), 路径: \(comic.localRelativePath ?? "")")
            return []
        }
        
        // 3. 预置示例漫画：生成 12 页高保真风格化连载分镜页面
        return generateMockComicPages(for: comic)
    }
    
    /// 漫画解压专属持久化缓存目录
    public static func extractedCacheDirectory(for comicID: UUID) -> URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("Comics/Extracted/\(comicID.uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    // MARK: - 内置原创/公版演示漫画页面分镜生成 (12 页高清矢量渲染分镜画页，支持双指无极缩放与条漫模式)
    private static func generateMockComicPages(for comic: MediaItem) -> [ComicPage] {
        let title = comic.title
        let cacheDir = extractedCacheDirectory(for: comic.id)
        let sfxSamples = ["WHOOSH!", "BEEP—", "SHING!", "RUMBLE...", "铮——", "飒——", "嗡——", "唰——"]
        let colors: [Color] = [
            Color(red: 0.12, green: 0.14, blue: 0.22),
            Color(red: 0.14, green: 0.18, blue: 0.20),
            Color(red: 0.16, green: 0.13, blue: 0.22),
            Color(red: 0.12, green: 0.16, blue: 0.16)
        ]
        
        return (1...12).map { pageIndex in
            let sfx = sfxSamples[pageIndex % sfxSamples.count]
            let color = colors[pageIndex % colors.count]
            let scene: String
            let desc: String
            
            if pageIndex == 1 {
                scene = "【卷首扉页 · 序幕开启】"
                desc = "「远航号巡天望远镜已完成校准，深空航行日志正式开启。」"
            } else if pageIndex == 12 {
                scene = "【本卷完 · 航行日志归档】"
                desc = "「感谢体验 WatchAndRead 高清漫画阅读引擎（支持双指缩放与条漫切换）」"
            } else if pageIndex % 4 == 0 {
                scene = "【跨页全景 · 星云观测】"
                desc = "第 \(pageIndex) 页：广角全景分镜，双指捏合或双击画面可测试高清放大细节。"
            } else {
                scene = "【分镜推进 · 第 \(pageIndex) 幕】"
                desc = "第 \(pageIndex) 页：标准三格漫画分镜排版与高对比度对话框演示。"
            }
            
            let pageFileURL = cacheDir.appendingPathComponent(String(format: "demo_page_%02d.jpg", pageIndex))
            #if canImport(UIKit)
            if !FileManager.default.fileExists(atPath: pageFileURL.path) {
                renderDemoComicPageImage(
                    to: pageFileURL,
                    comicTitle: title,
                    pageIndex: pageIndex,
                    totalPages: 12,
                    sceneTitle: scene,
                    dialogue: desc,
                    sfxText: sfx
                )
            }
            #endif
            
            let validURL = FileManager.default.fileExists(atPath: pageFileURL.path) ? pageFileURL : nil
            return ComicPage(
                id: pageIndex,
                title: "\(title) · P\(pageIndex)",
                fileURL: validURL,
                fallbackText: desc,
                sceneTitle: scene,
                sfxText: sfx,
                panelColor: color
            )
        }
    }
    
    #if canImport(UIKit)
    private static func renderDemoComicPageImage(
        to url: URL,
        comicTitle: String,
        pageIndex: Int,
        totalPages: Int,
        sceneTitle: String,
        dialogue: String,
        sfxText: String
    ) {
        let size = CGSize(width: 900, height: 1320)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            
            // 1. 纸张底色
            let isInkStyle = comicTitle.contains("水墨")
            let isGeoStyle = comicTitle.contains("几何")
            let paperColor = isInkStyle
                ? UIColor(red: 0.95, green: 0.93, blue: 0.88, alpha: 1.0)
                : UIColor(red: 0.09, green: 0.11, blue: 0.16, alpha: 1.0)
            paperColor.setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            
            let inkColor = isInkStyle ? UIColor(red: 0.15, green: 0.16, blue: 0.18, alpha: 1.0) : UIColor.white
            let accentColor = isInkStyle
                ? UIColor(red: 0.68, green: 0.22, blue: 0.18, alpha: 1.0)
                : (isGeoStyle ? UIColor(red: 0.96, green: 0.62, blue: 0.18, alpha: 1.0) : UIColor(red: 0.28, green: 0.68, blue: 0.98, alpha: 1.0))
            
            // 2. 顶部眉题栏
            let headerAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 22, weight: .bold),
                .foregroundColor: inkColor.withAlphaComponent(0.75)
            ]
            (comicTitle as NSString).draw(at: CGPoint(x: 48, y: 36), withAttributes: headerAttrs)
            
            let pageBadge = String(format: "PAGE %02d / %02d", pageIndex, totalPages)
            let badgeAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 20, weight: .bold),
                .foregroundColor: accentColor
            ]
            (pageBadge as NSString).draw(at: CGPoint(x: size.width - 230, y: 38), withAttributes: badgeAttrs)
            
            // 3. 三格标准漫画分镜框 (Panel 1: 顶部宽幅主镜, Panel 2 & 3: 中部双并列分镜, Panel 4: 底部叙事大镜)
            let panels: [CGRect] = [
                CGRect(x: 48, y: 84, width: 804, height: 390),
                CGRect(x: 48, y: 498, width: 390, height: 340),
                CGRect(x: 462, y: 498, width: 390, height: 340),
                CGRect(x: 48, y: 862, width: 804, height: 380)
            ]
            
            for (idx, rect) in panels.enumerated() {
                cg.saveGState()
                let panelFill = isInkStyle
                    ? UIColor(white: 1.0, alpha: 0.65)
                    : UIColor(red: 0.14 + CGFloat(idx) * 0.02, green: 0.17 + CGFloat(pageIndex % 3) * 0.03, blue: 0.25 + CGFloat(idx) * 0.03, alpha: 1.0)
                panelFill.setFill()
                cg.fill(rect)
                
                // 分镜内装饰几何/星轨/水墨山峦线条
                cg.clip(to: rect)
                accentColor.withAlphaComponent(0.22).setStroke()
                cg.setLineWidth(2.0)
                for step in stride(from: -100, to: Int(rect.width + rect.height), by: 36) {
                    cg.move(to: CGPoint(x: rect.minX + CGFloat(step), y: rect.minY))
                    cg.addLine(to: CGPoint(x: rect.minX + CGFloat(step) - 120, y: rect.maxY))
                }
                cg.strokePath()
                
                // 绘制集中线或圆环视觉焦点
                let center = CGPoint(x: rect.midX, y: rect.midY)
                for r in [45.0, 90.0, 145.0] {
                    let circleRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                    accentColor.withAlphaComponent(0.32).setStroke()
                    cg.setLineWidth(3.0)
                    cg.strokeEllipse(in: circleRect)
                }
                cg.restoreGState()
                
                // 分镜粗描边
                inkColor.withAlphaComponent(0.88).setStroke()
                cg.setLineWidth(4.0)
                cg.stroke(rect)
            }
            
            // 4. 绘制拟音词与分镜标题标签
            let sceneAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 32, weight: .heavy),
                .foregroundColor: inkColor
            ]
            (sceneTitle as NSString).draw(at: CGPoint(x: 78, y: 120), withAttributes: sceneAttrs)
            
            let sfxAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.italicSystemFont(ofSize: 44),
                .foregroundColor: accentColor
            ]
            (sfxText as NSString).draw(at: CGPoint(x: 520, y: 580), withAttributes: sfxAttrs)
            
            // 5. 底部对话框气泡与台词
            let bubbleRect = CGRect(x: 84, y: 920, width: 732, height: 260)
            let bubblePath = UIBezierPath(roundedRect: bubbleRect, cornerRadius: 24)
            (isInkStyle ? UIColor.white.withAlphaComponent(0.92) : UIColor(white: 0.08, alpha: 0.88)).setFill()
            bubblePath.fill()
            accentColor.setStroke()
            bubblePath.lineWidth = 3.0
            bubblePath.stroke()
            
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 10
            let dialogueAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 26, weight: .semibold),
                .foregroundColor: inkColor,
                .paragraphStyle: paragraph
            ]
            (dialogue as NSString).draw(in: bubbleRect.insetBy(dx: 32, dy: 34), withAttributes: dialogueAttrs)
        }
        
        if let jpgData = image.jpegData(compressionQuality: 0.88) {
            try? jpgData.write(to: url, options: .atomic)
        }
    }
    #endif
}
