import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CoreDesignSystem
import CoreStorage
import CoreFileIO
import FeatureVideo
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 漫画模块状态机 (ComicViewModel)
@Observable
@MainActor
public final class ComicViewModel: @unchecked Sendable {
    public var searchText: String = ""
    public var selectedComic: MediaItem?
    public var isReaderPresented: Bool = false {
        didSet {
            VideoPlayerEngine.shared.isReaderActive = isReaderPresented
        }
    }
    public var isFileImporterPresented: Bool = false
    public var isPhotosPickerPresented: Bool = false
    public var isImportGuidePresented: Bool = false
    public var isWiFiTransferPresented: Bool = false
    public var isNetworkSharePresented: Bool = false
    public var isAddStreamPresented: Bool = false
    public var isImporting: Bool = false
    
    // 阅读器状态
    public var pages: [ComicPage] = []
    public var currentPage: Int = 1
    public var totalPages: Int = 1
    public var isVerticalScroll: Bool = false     // false: 水平翻页, true: 垂直条漫长滚
    public var isRightToLeft: Bool = false        // true: 日漫习惯 (从右往左翻), false: 左往右
    public var showControls: Bool = true
    public var isLoadingPages: Bool = false
    
    public init() {}
    
    public func openComic(_ item: MediaItem) {
        #if canImport(UIKit)
        if ContextMenuStateTracker.shared.isMenuInteracting {
            ContextMenuStateTracker.shared.dismissActiveMenu()
            return
        }
        #endif
        AdaptiveHighRefreshManager.shared.boost(duration: 0.7)
        self.selectedComic = item
        let initialPages = ComicParserEngine.loadPagesSync(for: item)
        self.pages = initialPages
        self.totalPages = max(initialPages.count, 1)
        if item.progress > 0 && !initialPages.isEmpty {
            let savedPage = Int(round(item.progress * Double(self.totalPages)))
            self.currentPage = min(max(savedPage, 1), self.totalPages)
        } else {
            self.currentPage = 1
        }
        self.isLoadingPages = initialPages.isEmpty
        self.isReaderPresented = true
        
        if initialPages.isEmpty {
            Task {
                await self.loadPages(for: item)
            }
        }
    }
    
    public func loadPages(for comic: MediaItem) async {
        await MainActor.run {
            self.isLoadingPages = true
        }
        let loaded = await ComicParserEngine.loadPages(for: comic)
        await MainActor.run {
            self.pages = loaded
            self.totalPages = max(loaded.count, 1)
            // 根据书籍 progress 还原初始页码
            if comic.progress > 0 {
                let savedPage = Int(round(comic.progress * Double(self.totalPages)))
                self.currentPage = min(max(savedPage, 1), self.totalPages)
            } else {
                self.currentPage = 1
            }
            self.isLoadingPages = false
        }
    }
    
    public func saveProgress(for comic: MediaItem, storage: StorageCoordinator) {
        let ratio = Double(currentPage) / Double(max(totalPages, 1))
        var updated = comic
        updated.progress = min(max(ratio, 0.0), 1.0)
        updated.progressDescription = "P\(currentPage) / P\(totalPages)"
        
        // 替换并持久化
        if let idx = storage.comicItems.firstIndex(where: { $0.id == comic.id }) {
            storage.comicItems[idx] = updated
            if currentPage >= max(totalPages, 1) || ratio >= 0.95 {
                storage.markItemCompleted(id: comic.id, type: .comic)
            } else {
                storage.saveData()
            }
        }
    }
}

// MARK: - 漫画主页面 (ComicMainView)
public struct ComicMainView: View {
    @State private var viewModel = ComicViewModel()
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var importErrorMessage: String? = nil
    @State private var isErrorAlertPresented: Bool = false
    private var storage = StorageCoordinator.shared
    private var videoEngine = VideoPlayerEngine.shared
    private var searchCoordinator = FloatingSearchCoordinator.shared
    
    private let columns = [
        GridItem(.flexible(), spacing: DSTheme.Spacing.md),
        GridItem(.flexible(), spacing: DSTheme.Spacing.md)
    ]
    
    public init() {}
    
    public var body: some View {
        VStack(spacing: 0) {
            // 1. 若画中画处于激活状态且当前处于漫画 Tab，顶端由画中画窗口唯一挂载填充满（避免后台保活 Tab 争抢播放器图层导致黑屏）
            if videoEngine.isPiPActive && videoEngine.activeTabIndex == 1 {
                DockedVideoPiPView(slot: .dockedComic) {
                    viewModel.isReaderPresented = false
                    videoEngine.restoreFullScreen()
                }
                .transition(.asymmetric(
                    insertion: .move(edge: .top).combined(with: .opacity),
                    removal: .move(edge: .top).combined(with: .opacity)
                ))
            } else if viewModel.isReaderPresented {
                // 2. 若无画中画且处于看漫模式，顶部 title 栏完全隐藏
                EmptyView()
            } else {
                // 3. 正常画架状态，显示漫画玻璃 title 顶栏
                GlassHeaderBar(
                    title: "漫画",
                    accentColor: DSTheme.Colors.comicAccent,
                    weeklyValues: storage.weeklyStats[.comic],
                    weeklyTotalText: storage.weeklyHoursString(for: .comic),
                    trailingView: AnyView(importMenuButton)
                )
                .transition(.asymmetric(
                    insertion: .move(edge: .top).combined(with: .opacity),
                    removal: .move(edge: .top).combined(with: .opacity)
                ))
            }
            
            // 下方区域：若是正在阅读漫画，展示漫画阅读器；否则展示漫画画架列表
            if viewModel.isReaderPresented, let comic = viewModel.selectedComic {
                ComicReaderView(comic: comic, viewModel: viewModel)
                    .id(comic.id)
                    .transition(.opacity)
            } else {
                ScrollView(showsIndicators: false) {
                    if filteredComics.isEmpty {
                        VStack {
                            Spacer(minLength: 80)
                            GlassEmptyStateView(
                                iconName: searchCoordinator.searchText.isEmpty ? "photo.stack.fill" : "magnifyingglass",
                                title: searchCoordinator.searchText.isEmpty ? "漫阁暂无漫画" : "未找到匹配漫画",
                                subtitle: searchCoordinator.searchText.isEmpty ? "点击右上角「+ 导入」支持从文件/iCloud、相册多图、Wi-Fi 传漫、NAS 挂载等多途径添加" : "换个漫画名或作者关键词试试吧",
                                actionTitle: searchCoordinator.searchText.isEmpty ? "从「文件」导入漫画包" : "清空搜索",
                                accentColor: DSTheme.Colors.comicAccent
                            ) {
                                if searchCoordinator.searchText.isEmpty {
                                    viewModel.isFileImporterPresented = true
                                } else {
                                    searchCoordinator.searchText = ""
                                }
                            }
                            Spacer(minLength: 80)
                        }
                        .frame(maxWidth: .infinity, minHeight: 420)
                    } else {
                        LazyVGrid(columns: columns, spacing: DSTheme.Spacing.md) {
                            ForEach(filteredComics) { comic in
                                ComicCoverCard(item: comic) {
                                    #if canImport(UIKit)
                                    if ContextMenuStateTracker.shared.isMenuInteracting {
                                        ContextMenuStateTracker.shared.dismissActiveMenu()
                                        return
                                    }
                                    #endif
                                    viewModel.openComic(comic)
                                }
                                .contextMenu {
                                    Button(role: .destructive) {
                                        storage.removeItem(comic)
                                    } label: {
                                        Label("删除漫画", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, DSTheme.Spacing.md)
                        .padding(.vertical, DSTheme.Spacing.sm)
                        .padding(.bottom, 140)
                        .trackVerticalScrollForSearchPill()
                    }
                }
                .scrollIndicators(.hidden)
                .scrollDisabled(filteredComics.isEmpty)
            }
        }
        .fileImporter(
            isPresented: $viewModel.isFileImporterPresented,
            allowedContentTypes: [
                .zip,
                .pdf,
                UTType(filenameExtension: "cbz") ?? .zip,
                UTType(filenameExtension: "cbr") ?? .data,
                UTType(filenameExtension: "rar") ?? .data,
                UTType(filenameExtension: "pdf") ?? .pdf,
                .image,
                .jpeg,
                .png,
                UTType(filenameExtension: "webp") ?? .image,
                .data
            ],
            allowsMultipleSelection: true
        ) { result in
            handleComicImport(result)
        }
        .photosPicker(
            isPresented: $viewModel.isPhotosPickerPresented,
            selection: $selectedPhotoItems,
            maxSelectionCount: 150,
            matching: .images
        )
        .onChange(of: selectedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            handleSelectedPhotos(newItems)
        }
        .sheet(isPresented: $viewModel.isImportGuidePresented) {
            InfuseImportGuideSheet(mediaType: .comic) { selectedChannel in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    triggerImportChannel(selectedChannel)
                }
            }
        }
        .sheet(isPresented: $viewModel.isWiFiTransferPresented) {
            InfuseWiFiTransferSheet(mediaType: .comic) { uploadedURL in
                registerUploadedSandboxComic(at: uploadedURL, sourcePrefix: "Wi-Fi 无线传漫")
            }
        }
        .sheet(isPresented: $viewModel.isNetworkSharePresented) {
            InfuseNetworkShareSheet(mediaType: .comic) { newItem, openNow in
                Task { @MainActor in
                    guard await storage.importItem(newItem) else { return }
                    if openNow {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            viewModel.openComic(newItem)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $viewModel.isAddStreamPresented) {
            UniversalStreamImportSheet(mediaType: .comic) { newItems, openNow in
                Task { @MainActor in
                    let accepted = await storage.importItems(newItems)
                    if openNow, let first = accepted.first {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            viewModel.openComic(first)
                        }
                    }
                }
            }
        }
        .overlay {
            if viewModel.isImporting {
                ProgressView("正在解包并构建高分辨率画册...")
                    .padding(DSTheme.Spacing.lg)
                    .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
            }
        }
        .alert("漫画导入提示", isPresented: $isErrorAlertPresented) {
            Button("我知道了", role: .cancel) {}
        } message: {
            Text(importErrorMessage ?? "未能成功导入选中的漫画文件")
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: videoEngine.isPiPActive)
    }
    
    // MARK: - 多途径导入菜单（与视频模块样式完全统一）
    @ViewBuilder
    private var importMenuButton: some View {
        Menu {
            // 1. 第一项固定为：导入须知 (操作指南弹窗)
            Button {
                viewModel.isImportGuidePresented = true
            } label: {
                Label("导入须知 (操作步骤指南)", systemImage: "book.pages.fill")
            }
            
            Divider()
            
            // 2. 本地「文件」/ iCloud / 外接 U 盘
            Button {
                viewModel.isFileImporterPresented = true
            } label: {
                Label("从「文件」或 iCloud 导入", systemImage: "folder.fill.badge.plus")
            }
            
            // 3. 系统「相册」多图合成画册
            Button {
                viewModel.isPhotosPickerPresented = true
            } label: {
                Label("从系统「相册」多图合成画册", systemImage: "photo.on.rectangle.angled")
            }
            
            // 4. Wi-Fi 浏览器无线传漫
            Button {
                viewModel.isWiFiTransferPresented = true
            } label: {
                Label("Wi-Fi 浏览器无线传漫", systemImage: "wifi.router.fill")
            }
            
            // 5. 挂载 NAS / 局域网共享 (SMB / WebDAV / Komga)
            Button {
                viewModel.isNetworkSharePresented = true
            } label: {
                Label("挂载 NAS / 局域网漫库 (SMB / WebDAV)", systemImage: "externaldrive.connected.to.line.below.fill")
            }
            
            // 6. 添加在线漫画包 / 多图直链
            Button {
                viewModel.isAddStreamPresented = true
            } label: {
                Label("添加在线漫画包 / 多图直链", systemImage: "antenna.radiowaves.left.and.right")
            }
            
            Divider()
            
            // 7. 扫描 Finder / iTunes 数据线共享与外部传入目录
            Button {
                scanSharedComicDirectories()
            } label: {
                Label("扫描数据线 / 外部传入目录", systemImage: "cable.connector.horizontal")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .bold))
                Text("导入")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(DSTheme.Colors.primaryText)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .nativeHeaderControlGlass(in: Capsule())
        }
        .buttonStyle(HeaderGlassPressButtonStyle())
    }
    
    private func triggerImportChannel(_ action: InfuseImportChannelAction) {
        switch action {
        case .localFiles:
            viewModel.isFileImporterPresented = true
        case .photoLibrary:
            viewModel.isPhotosPickerPresented = true
        case .wifiBrowserUpload:
            viewModel.isWiFiTransferPresented = true
        case .networkShareNAS:
            viewModel.isNetworkSharePresented = true
        case .streamURLOrM3U:
            viewModel.isAddStreamPresented = true
        case .scanSharedFolder:
            scanSharedComicDirectories()
        }
    }
    
    private var filteredComics: [MediaItem] {
        let query = searchCoordinator.searchText
        if query.isEmpty {
            return storage.comicItems
        }
        return storage.comicItems.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.subtitle.localizedCaseInsensitiveContains(query)
        }
    }
    
    // MARK: - 从系统「相册」多选图片合成独立漫画册
    private func handleSelectedPhotos(_ items: [PhotosPickerItem]) {
        viewModel.isImporting = true
        Task {
            let albumID = UUID()
            let cacheDir = ComicParserEngine.extractedCacheDirectory(for: albumID)
            var coverData: Data? = nil
            var totalBytes: Int64 = 0
            var savedCount = 0
            
            for (idx, item) in items.enumerated() {
                if let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty {
                    let pageName = String(format: "page_%04d.jpg", idx + 1)
                    let outURL = cacheDir.appendingPathComponent(pageName)
                    try? data.write(to: outURL, options: .atomic)
                    if coverData == nil {
                        coverData = data
                    }
                    totalBytes += Int64(data.count)
                    savedCount += 1
                }
            }
            
            await Task { @MainActor in
                selectedPhotoItems = []
                viewModel.isImporting = false
                guard savedCount > 0 else {
                    importErrorMessage = "未能从所选相册图片中读取到有效图像数据"
                    isErrorAlertPresented = true
                    return
                }
                let sizeStr = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
                let formatter = DateFormatter()
                formatter.dateFormat = "MMdd_HHmm"
                let albumTitle = "相册导入画集_\(formatter.string(from: Date()))"
                var newItem = MediaItem(
                    id: albumID,
                    type: .comic,
                    title: albumTitle,
                    subtitle: "系统相册导入 · \(savedCount) 页高清画册",
                    fileFormat: "ALBUM",
                    fileSizeDescription: sizeStr,
                    progress: 0.0,
                    progressDescription: "P1 / P\(savedCount)",
                    coverSymbol: "photo.stack.fill",
                    localRelativePath: "Comics/Extracted/\(albumID.uuidString)",
                    duration: Double(savedCount),
                    coverImageData: coverData
                )
                let identifiers = items.compactMap(\.itemIdentifier)
                if identifiers.count == items.count { newItem.importSourceIdentifiers = identifiers }
                await storage.importItem(newItem, discardFileIfDeclined: true)
            }.value
        }
    }
    
    // MARK: - Wi-Fi 上传与共享目录扫描入库
    private func registerUploadedSandboxComic(at destURL: URL, sourcePrefix: String) {
        Task {
            let comicTitle = destURL.deletingPathExtension().lastPathComponent
            let ext = destURL.pathExtension.uppercased()
            let sizeBytes = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
            let sizeStr = ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
            let relPath = "ImportedMedia/Comics/\(destURL.lastPathComponent)"
            
            var coverData: Data? = nil
            var totalPagesCount = 1
            if PDFComicExtractor.isPDFFile(url: destURL) {
                coverData = PDFComicExtractor.extractCoverImage(from: destURL)
                let pCount = PDFComicExtractor.pageCount(from: destURL)
                if pCount > 0 { totalPagesCount = pCount }
            } else if ZipArchiveExtractor.isZipFile(url: destURL) {
                coverData = ZipArchiveExtractor.extractCoverImage(from: destURL)
                if let entries = try? ZipArchiveExtractor.listEntries(from: destURL) {
                    let imageCount = entries.filter { $0.isImage && !$0.isHiddenOrSystem }.count
                    if imageCount > 0 { totalPagesCount = imageCount }
                }
            } else if let imgData = try? Data(contentsOf: destURL) {
                coverData = imgData
            }
            
            let newItem = MediaItem(
                type: .comic,
                title: comicTitle,
                subtitle: "\(sourcePrefix) · \(totalPagesCount) 页画册",
                fileFormat: ext.isEmpty ? "CBZ" : ext,
                fileSizeDescription: sizeStr,
                progress: 0.0,
                progressDescription: "P1 / P\(totalPagesCount)",
                coverSymbol: "photo.stack.fill",
                localRelativePath: relPath,
                duration: Double(totalPagesCount),
                coverImageData: coverData
            )
            await storage.importItem(newItem)
        }
    }
    
    private func scanSharedComicDirectories() {
        let fm = FileManager.default
        guard let docsDir = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let comicsDir = docsDir.appendingPathComponent("ImportedMedia/Comics", isDirectory: true)
        try? fm.createDirectory(at: comicsDir, withIntermediateDirectories: true)
        
        let validExts: Set<String> = ["cbz", "zip", "pdf", "cbr", "rar", "jpg", "jpeg", "png", "webp"]
        var discoveredCount = 0
        var existingPaths = Set(storage.comicItems.compactMap { $0.localRelativePath })
        
        if let rootFiles = try? fm.contentsOfDirectory(at: docsDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for fileURL in rootFiles {
                let ext = fileURL.pathExtension.lowercased()
                guard validExts.contains(ext) else { continue }
                guard let destURL = try? FileImportService.shared.moveSharedImport(from: fileURL, to: comicsDir) else { continue }
                let relPath = "ImportedMedia/Comics/\(destURL.lastPathComponent)"
                if !existingPaths.contains(relPath) {
                    existingPaths.insert(relPath)
                    registerUploadedSandboxComic(at: destURL, sourcePrefix: "共享目录扫描")
                    discoveredCount += 1
                }
            }
        }
        
        if let subFiles = try? fm.contentsOfDirectory(at: comicsDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for fileURL in subFiles {
                let ext = fileURL.pathExtension.lowercased()
                guard validExts.contains(ext) else { continue }
                let relPath = "ImportedMedia/Comics/\(fileURL.lastPathComponent)"
                if !existingPaths.contains(relPath) {
                    registerUploadedSandboxComic(at: fileURL, sourcePrefix: "本地漫库扫描")
                    discoveredCount += 1
                }
            }
        }
        
        if discoveredCount == 0 {
            importErrorMessage = "已完成共享目录扫描，暂未发现尚未入库的新漫画（支持将 .cbz / .zip / .pdf 放入应用「文件共享」目录）。"
            isErrorAlertPresented = true
        }
    }
    
    private func handleComicImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            viewModel.isImporting = true
            Task {
                for url in urls {
                    do {
                        let (destURL, relPath, sizeStr) = try FileImportService.shared.copyFileToSandbox(from: url, for: .comic)
                        let comicTitle = destURL.deletingPathExtension().lastPathComponent
                        let ext = destURL.pathExtension.uppercased()
                        
                        // 尝试快速提取第一页作为封面及统计总页数
                        var coverData: Data? = nil
                        var totalPagesCount = 1
                        
                        if PDFComicExtractor.isPDFFile(url: destURL) {
                            coverData = PDFComicExtractor.extractCoverImage(from: destURL)
                            let pCount = PDFComicExtractor.pageCount(from: destURL)
                            if pCount > 0 { totalPagesCount = pCount }
                        } else if ZipArchiveExtractor.isZipFile(url: destURL) {
                            coverData = ZipArchiveExtractor.extractCoverImage(from: destURL)
                            if let entries = try? ZipArchiveExtractor.listEntries(from: destURL) {
                                let imageCount = entries.filter { $0.isImage && !$0.isHiddenOrSystem }.count
                                if imageCount > 0 { totalPagesCount = imageCount }
                            }
                        } else if let imgData = try? Data(contentsOf: destURL) {
                            coverData = imgData
                        }
                        
                        let newItem = MediaItem(
                            type: .comic,
                            title: comicTitle,
                            subtitle: "\(totalPagesCount) 页画册 · 高清分镜",
                            fileFormat: ext.isEmpty ? "CBZ" : ext,
                            fileSizeDescription: sizeStr,
                            progress: 0.0,
                            progressDescription: "P1 / P\(totalPagesCount)",
                            coverSymbol: "photo.stack.fill",
                            localRelativePath: relPath,
                            duration: Double(totalPagesCount),
                            coverImageData: coverData,
                            importFileName: url.lastPathComponent
                        )
                        
                        await storage.importItem(newItem, discardFileIfDeclined: destURL.standardizedFileURL != url.standardizedFileURL)
                    } catch {
                        print("[ComicMainView] 导入漫画失败: \(error)")
                        await MainActor.run {
                            importErrorMessage = FileImportService.friendlyErrorMessage(from: error)
                            isErrorAlertPresented = true
                        }
                    }
                }
                await MainActor.run {
                    viewModel.isImporting = false
                }
            }
        case .failure(let error):
            print("[ComicMainView] 文件选择错误: \(error)")
            importErrorMessage = FileImportService.friendlyErrorMessage(from: error)
            isErrorAlertPresented = true
        }
    }
}

// MARK: - 漫画双列质感封面卡片
struct ComicCoverCard: View {
    let item: MediaItem
    let action: () -> Void
    
    var body: some View {
        Button(action: {
            #if canImport(UIKit)
            if ContextMenuStateTracker.shared.isMenuInteracting {
                ContextMenuStateTracker.shared.dismissActiveMenu()
                return
            }
            #endif
            action()
        }) {
            VStack(alignment: .leading, spacing: 10) {
                // 封面 (通过 MediaImageCache 内存缓存池复用，杜绝双列网格滑动时重复解码封面)
                ZStack(alignment: .topTrailing) {
                    if let uiImage = MediaImageCache.shared.image(for: item.id, data: item.coverImageData) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .aspectRatio(0.72, contentMode: .fill)
                            .clipShape(RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
                    } else {
                        RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md)
                            .fill(
                                LinearGradient(
                                    colors: [DSTheme.Colors.comicAccent.opacity(0.85), Color.black.opacity(0.8)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .aspectRatio(0.72, contentMode: .fit)
                        
                        Image(systemName: item.coverSymbol)
                            .font(.system(size: 38))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    
                    // 格式标签
                    Text(item.fileFormat)
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: Capsule())
                        .foregroundStyle(Color.white)
                        .padding(8)
                }
                .shadow(color: DSTheme.Colors.comicAccent.opacity(0.3), radius: 6, x: 0, y: 3)
                
                // 标题和进度
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(DSTheme.Colors.primaryText)
                        .lineLimit(1)
                    
                    Text(item.subtitle)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                        .lineLimit(1)
                    
                    HStack {
                        Text(item.progressDescription)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(DSTheme.Colors.comicAccent)
                        Spacer()
                        Text(item.fileSizeDescription)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(DSTheme.Colors.tertiaryText)
                    }
                }
            }
            .padding(DSTheme.Spacing.sm)
            .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 液态玻璃漫画全屏阅读器 (ComicReaderView)
struct ComicReaderView: View {
    @Environment(\.phoneLayout) private var phoneLayout // [IPHONE-LAYOUT-V4]
    let comic: MediaItem
    @Bindable var viewModel: ComicViewModel
    private var storage = StorageCoordinator.shared
    @Environment(\.dismiss) private var dismiss
    
    @State private var sessionStartDate: Date = Date()
    
    init(comic: MediaItem, viewModel: ComicViewModel) {
        self.comic = comic
        self.viewModel = viewModel
    }
    
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            
            if viewModel.isLoadingPages {
                VStack(spacing: 16) {
                    ProgressView()
                        .tint(DSTheme.Colors.comicAccent)
                    Text("正在装载漫画画页...")
                        .font(.system(.subheadline, design: .rounded))
                        .foregroundStyle(.white.opacity(0.8))
                }
            } else if viewModel.pages.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: 40))
                        .foregroundStyle(DSTheme.Colors.warning)
                    Text("未读取到可用漫画画页")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Button("返回") {
                        AdaptiveHighRefreshManager.shared.boost(duration: 0.65)
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                            viewModel.isReaderPresented = false
                        }
                        dismiss()
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .liquidGlass(cornerRadius: DSTheme.CornerRadius.pill)
                }
            } else {
                // 核心阅读区域：支持水平翻页与垂直条漫长滚
                if viewModel.isVerticalScroll {
                    verticalWebtoonView
                } else {
                    horizontalPageView
                }
            }
            
            // 液态玻璃控制浮层
            if viewModel.showControls {
                readerControlHUD
            }
        }
        .onAppear {
            sessionStartDate = Date()
        }
        .task {
            if viewModel.pages.isEmpty {
                await viewModel.loadPages(for: comic)
            }
        }
        .onDisappear {
            let elapsed = Date().timeIntervalSince(sessionStartDate)
            if elapsed >= 3 {
                storage.recordUsage(seconds: elapsed, for: .comic)
            }
            viewModel.saveProgress(for: comic, storage: storage)
        }
    }
    
    // MARK: - 模式 1：水平无级翻页
    private var horizontalPageView: some View {
        TabView(selection: $viewModel.currentPage) {
            ForEach(displayOrderedPages) { page in
                ZoomableComicPageView(page: page) {
                    toggleControls()
                }
                .tag(page.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea()
        .overlay {
            // 边缘快捷翻页触控辅助区
            HStack {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: phoneLayout.comicEdgeTapWidth)
                    .onTapGesture {
                        if viewModel.isRightToLeft {
                            turnNextPage()
                        } else {
                            turnPreviousPage()
                        }
                    }
                Spacer()
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: phoneLayout.comicEdgeTapWidth)
                    .onTapGesture {
                        if viewModel.isRightToLeft {
                            turnPreviousPage()
                        } else {
                            turnNextPage()
                        }
                    }
            }
            .ignoresSafeArea()
        }
    }
    
    // MARK: - 模式 2：垂直条漫长滚流 (Webtoon Stream)
    private var verticalWebtoonView: some View {
        ScrollViewReader { scrollProxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 4) {
                    ForEach(viewModel.pages) { page in
                        ZoomableComicPageView(page: page) {
                            toggleControls()
                        }
                        .containerRelativeFrame(.vertical) { available, _ in
                            available * phoneLayout.verticalComicPageRatio
                        }
                        .id(page.id)
                        .onAppear {
                            viewModel.currentPage = page.id
                        }
                    }
                }
                .padding(.vertical, 40)
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea()
            .onChange(of: viewModel.currentPage) { _, newPage in
                // 滑块变动时平滑滚至指定页
                withAnimation(.easeInOut(duration: 0.2)) {
                    scrollProxy.scrollTo(newPage, anchor: .center)
                }
            }
        }
    }
    
    // MARK: - 液态玻璃控制 HUD
    private var readerControlHUD: some View {
        VStack {
            // 顶栏
            HStack(spacing: DSTheme.Spacing.md) {
                Button(action: {
                    viewModel.saveProgress(for: comic, storage: storage)
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                        viewModel.isReaderPresented = false
                    }
                    dismiss()
                }) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .liquidGlass(cornerRadius: DSTheme.CornerRadius.pill)
                }
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(comic.title)
                        .font(.system(.headline, design: .rounded, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("第 \(viewModel.currentPage) 页 · 共 \(viewModel.totalPages) 页")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.65))
                }
                
                Spacer()
                
                // 日漫 (右起) / 国漫 (左起) 翻页方向切换
                if !viewModel.isVerticalScroll {
                    Button(action: {
                        withAnimation {
                            viewModel.isRightToLeft.toggle()
                        }
                    }) {
                        Text(viewModel.isRightToLeft ? "日漫(右起)" : "国漫(左起)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(DSTheme.Colors.comicAccent)
                            .padding(.horizontal, 10)
                            .frame(height: 38)
                            .liquidGlass(cornerRadius: DSTheme.CornerRadius.pill)
                    }
                }
                
                // 水平翻页 <-> 垂直条漫切换
                Button(action: {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        viewModel.isVerticalScroll.toggle()
                    }
                }) {
                    Image(systemName: viewModel.isVerticalScroll ? "arrow.left.and.right" : "arrow.up.and.down")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .liquidGlass(cornerRadius: DSTheme.CornerRadius.pill)
                }
            }
            .padding(.horizontal, DSTheme.Spacing.md)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .liquidGlassBar()
            
            Spacer()
            
            // 底栏页码跳转滑块与画页胶卷
            VStack(spacing: 12) {
                // 页码滑块控制行
                HStack(spacing: 12) {
                    Button(action: { viewModel.currentPage = 1 }) {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    
                    Text("P\(viewModel.currentPage)")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(DSTheme.Colors.comicAccent)
                        .frame(minWidth: 42, alignment: .leading)
                    
                    if viewModel.totalPages > 1 {
                        Slider(
                            value: Binding(
                                get: { Double(viewModel.currentPage) },
                                set: { viewModel.currentPage = Int($0) }
                            ),
                            in: 1...Double(viewModel.totalPages),
                            step: 1
                        )
                        .tint(DSTheme.Colors.comicAccent)
                    } else {
                        Spacer()
                    }
                    
                    Text("P\(viewModel.totalPages)")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(minWidth: 42, alignment: .trailing)
                    
                    Button(action: { viewModel.currentPage = viewModel.totalPages }) {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                
                // 底部快速画页胶卷预览条 (Filmstrip)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(viewModel.pages) { page in
                            Button(action: {
                                withAnimation {
                                    viewModel.currentPage = page.id
                                }
                            }) {
                                VStack(spacing: 2) {
                                    Text("\(page.id)")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundStyle(viewModel.currentPage == page.id ? Color.white : Color.white.opacity(0.6))
                                }
                                .frame(width: 38, height: 32)
                                .background(
                                    viewModel.currentPage == page.id
                                        ? DSTheme.Colors.comicAccent.opacity(0.8)
                                        : Color.white.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(
                                            viewModel.currentPage == page.id ? Color.white : Color.clear,
                                            lineWidth: 1.5
                                        )
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
            .padding(DSTheme.Spacing.md)
            .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
            .padding(.horizontal, DSTheme.Spacing.md)
            .padding(.bottom, 24)
        }
        .transition(.opacity)
    }
    
    private var displayOrderedPages: [ComicPage] {
        if viewModel.isRightToLeft {
            return viewModel.pages.reversed()
        }
        return viewModel.pages
    }
    
    private func toggleControls() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            viewModel.showControls.toggle()
        }
    }
    
    private func turnNextPage() {
        if viewModel.currentPage < viewModel.totalPages {
            withAnimation {
                viewModel.currentPage += 1
            }
        }
    }
    
    private func turnPreviousPage() {
        if viewModel.currentPage > 1 {
            withAnimation {
                viewModel.currentPage -= 1
            }
        }
    }
}
