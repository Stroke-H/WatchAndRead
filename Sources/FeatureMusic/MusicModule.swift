import SwiftUI
import UniformTypeIdentifiers
import CoreDesignSystem
import CoreStorage
import CoreFileIO
import FeatureVideo

@Observable
public final class MusicViewModel {
    public var searchText: String = ""
    public var isFullPlayerPresented: Bool = false
    public var isFileImporterPresented: Bool = false
    public var isImportGuidePresented: Bool = false
    public var isWiFiTransferPresented: Bool = false
    public var isNetworkSharePresented: Bool = false
    public var isAddStreamPresented: Bool = false
    public var isImporting: Bool = false
    public var importStatusMessage: String?
    
    public init() {}
}

public struct MusicMainView: View {
    @State private var viewModel = MusicViewModel()
    @State private var importErrorMessage: String? = nil
    @State private var isErrorAlertPresented: Bool = false
    @State private var swipedMusicID: UUID? = nil
    private var storage = StorageCoordinator.shared
    private var engine = AudioPlayerEngine.shared
    private var searchCoordinator = FloatingSearchCoordinator.shared
    
    public init() {}
    
    public var body: some View {
        VStack(spacing: 0) {
            GlassHeaderBar(
                title: "音乐",
                accentColor: DSTheme.Colors.musicAccent,
                weeklyValues: storage.weeklyStats[.music],
                weeklyTotalText: storage.weeklyHoursString(for: .music),
                trailingView: AnyView(importMenuButton)
            )
            
            ScrollView(showsIndicators: false) {
                if filteredMusic.isEmpty {
                    VStack {
                        Spacer(minLength: 80)
                        GlassEmptyStateView(
                            iconName: searchCoordinator.searchText.isEmpty ? "music.note.list" : "magnifyingglass",
                            title: searchCoordinator.searchText.isEmpty ? "还没有导入任何音乐" : "未找到匹配音乐",
                            subtitle: searchCoordinator.searchText.isEmpty ? "点击右上角「+ 导入」支持从文件/iCloud、Wi-Fi 传歌、NAS 音乐库、M3U 歌单等多途径添加" : "换个歌曲名、歌手或专辑名关键词试试吧",
                            actionTitle: searchCoordinator.searchText.isEmpty ? "从「文件」导入音乐" : "清空搜索",
                            accentColor: DSTheme.Colors.musicAccent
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
                    LazyVStack(spacing: DSTheme.Spacing.sm) {
                        ForEach(filteredMusic) { track in
                            SwipeableRowContainer(
                                isSwipedOpen: swipedMusicID == track.id,
                                cornerRadius: DSTheme.CornerRadius.card,
                                onSwipeOpened: {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                        swipedMusicID = track.id
                                    }
                                },
                                onSwipeClosed: {
                                    if swipedMusicID == track.id {
                                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                            swipedMusicID = nil
                                        }
                                    }
                                },
                                onDelete: {
                                    if swipedMusicID == track.id {
                                        swipedMusicID = nil
                                    }
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                        storage.removeItem(track)
                                    }
                                },
                                onTap: {
                                    #if canImport(UIKit)
                                    if ContextMenuStateTracker.shared.isMenuInteracting {
                                        ContextMenuStateTracker.shared.dismissActiveMenu()
                                        return
                                    }
                                    #endif
                                    if swipedMusicID != nil {
                                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                            swipedMusicID = nil
                                        }
                                    } else {
                                        if engine.currentTrack?.id == track.id {
                                            engine.togglePlayPause()
                                        } else {
                                            engine.playTrack(track, in: filteredMusic)
                                        }
                                    }
                                }
                            ) {
                                MusicTrackRow(
                                    item: track,
                                    isPlaying: engine.currentTrack?.id == track.id && engine.isPlaying
                                )
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    storage.removeItem(track)
                                } label: {
                                    Label("删除歌曲", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, DSTheme.Spacing.md)
                    .padding(.vertical, DSTheme.Spacing.sm)
                    .padding(.bottom, 180) // 留出搜索栏 + 迷你播放条 + TabBar 空间
                    .trackVerticalScrollForSearchPill()
                }
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(filteredMusic.isEmpty)
        }
        .fileImporter(
            isPresented: $viewModel.isFileImporterPresented,
            allowedContentTypes: [
                .audio,
                .mp3,
                .wav,
                .aiff,
                UTType(filenameExtension: "flac") ?? .audio,
                UTType(filenameExtension: "m4a") ?? .audio,
                UTType(filenameExtension: "aac") ?? .audio,
                UTType(filenameExtension: "alac") ?? .audio,
                UTType(filenameExtension: "ogg") ?? .audio,
                UTType(filenameExtension: "m3u") ?? .plainText,
                UTType(filenameExtension: "m3u8") ?? .plainText
            ],
            allowsMultipleSelection: true
        ) { result in
            handleImportResult(result)
        }
        .sheet(isPresented: $viewModel.isImportGuidePresented) {
            InfuseImportGuideSheet(mediaType: .music) { selectedChannel in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    triggerImportChannel(selectedChannel)
                }
            }
        }
        .sheet(isPresented: $viewModel.isWiFiTransferPresented) {
            InfuseWiFiTransferSheet(mediaType: .music) { uploadedURL in
                registerUploadedSandboxMusic(at: uploadedURL, sourcePrefix: "Wi-Fi 无线传歌")
            }
        }
        .sheet(isPresented: $viewModel.isNetworkSharePresented) {
            InfuseNetworkShareSheet(mediaType: .music) { newItem, openNow in
                Task { @MainActor in
                    guard await storage.importItem(newItem) else { return }
                    if openNow {
                        engine.playTrack(newItem, in: storage.musicItems)
                    }
                }
            }
        }
        .sheet(isPresented: $viewModel.isAddStreamPresented) {
            UniversalStreamImportSheet(mediaType: .music) { newItems, openNow in
                Task { @MainActor in
                    let accepted = await storage.importItems(newItems)
                    if openNow, let first = accepted.first {
                        engine.playTrack(first, in: storage.musicItems)
                    }
                }
            }
        }
        .overlay {
            if viewModel.isImporting {
                ProgressView("正在安全导入与解析元数据...")
                    .padding(DSTheme.Spacing.lg)
                    .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
            }
        }
        .alert("音乐导入提示", isPresented: $isErrorAlertPresented) {
            Button("我知道了", role: .cancel) {}
        } message: {
            Text(importErrorMessage ?? "未能成功导入选中的音频文件")
        }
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
            
            // 3. Wi-Fi 浏览器无线传歌
            Button {
                viewModel.isWiFiTransferPresented = true
            } label: {
                Label("Wi-Fi 浏览器无线传歌", systemImage: "wifi.router.fill")
            }
            
            // 4. 挂载 NAS / 局域网共享 (SMB / WebDAV / Navidrome)
            Button {
                viewModel.isNetworkSharePresented = true
            } label: {
                Label("挂载 NAS / 局域网音乐库 (SMB / WebDAV)", systemImage: "externaldrive.connected.to.line.below.fill")
            }
            
            // 5. 添加在线音频流 / M3U 歌单
            Button {
                viewModel.isAddStreamPresented = true
            } label: {
                Label("添加在线音频流 / M3U 歌单", systemImage: "antenna.radiowaves.left.and.right")
            }
            
            Divider()
            
            // 6. 扫描 Finder / iTunes 数据线共享与外部传入目录
            Button {
                scanSharedMusicDirectories()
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
        case .localFiles, .photoLibrary:
            viewModel.isFileImporterPresented = true
        case .wifiBrowserUpload:
            viewModel.isWiFiTransferPresented = true
        case .networkShareNAS:
            viewModel.isNetworkSharePresented = true
        case .streamURLOrM3U:
            viewModel.isAddStreamPresented = true
        case .scanSharedFolder:
            scanSharedMusicDirectories()
        }
    }
    
    private var filteredMusic: [MediaItem] {
        let query = searchCoordinator.searchText
        if query.isEmpty {
            return storage.musicItems
        }
        return storage.musicItems.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.subtitle.localizedCaseInsensitiveContains(query)
        }
    }
    
    private func registerUploadedSandboxMusic(at destURL: URL, sourcePrefix: String) {
        Task {
            let (title, artist, duration, coverData) = await FileImportService.shared.parseAudioMetadata(fileURL: destURL)
            let sizeBytes = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
            let sizeStr = ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
            let relPath = "ImportedMedia/Musics/\(destURL.lastPathComponent)"
            let durationMinutes = Int(duration) / 60
            let durationSecs = Int(duration) % 60
            let durationDesc = duration > 0 ? String(format: "%02d:%02d", durationMinutes, durationSecs) : "无损音频"
            
            let newItem = MediaItem(
                type: .music,
                title: title,
                subtitle: artist.isEmpty ? sourcePrefix : "\(artist) · \(sourcePrefix)",
                fileFormat: destURL.pathExtension.uppercased().isEmpty ? "FLAC" : destURL.pathExtension.uppercased(),
                fileSizeDescription: sizeStr,
                progress: 0.0,
                progressDescription: durationDesc,
                coverSymbol: "music.quarternote.3",
                localRelativePath: relPath,
                duration: duration,
                coverImageData: coverData
            )
            await storage.importItem(newItem)
        }
    }
    
    private func scanSharedMusicDirectories() {
        let fm = FileManager.default
        guard let docsDir = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let musicsDir = docsDir.appendingPathComponent("ImportedMedia/Musics", isDirectory: true)
        try? fm.createDirectory(at: musicsDir, withIntermediateDirectories: true)
        
        let validExts: Set<String> = ["mp3", "flac", "wav", "m4a", "aac", "alac", "ogg", "opus", "aiff"]
        var discoveredCount = 0
        var existingPaths = Set(storage.musicItems.compactMap { $0.localRelativePath })
        
        if let rootFiles = try? fm.contentsOfDirectory(at: docsDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for fileURL in rootFiles {
                let ext = fileURL.pathExtension.lowercased()
                guard validExts.contains(ext) else { continue }
                guard let destURL = try? FileImportService.shared.moveSharedImport(from: fileURL, to: musicsDir) else { continue }
                let relPath = "ImportedMedia/Musics/\(destURL.lastPathComponent)"
                if !existingPaths.contains(relPath) {
                    existingPaths.insert(relPath)
                    registerUploadedSandboxMusic(at: destURL, sourcePrefix: "共享目录扫描")
                    discoveredCount += 1
                }
            }
        }
        
        if let subFiles = try? fm.contentsOfDirectory(at: musicsDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for fileURL in subFiles {
                let ext = fileURL.pathExtension.lowercased()
                guard validExts.contains(ext) else { continue }
                let relPath = "ImportedMedia/Musics/\(fileURL.lastPathComponent)"
                if !existingPaths.contains(relPath) {
                    registerUploadedSandboxMusic(at: fileURL, sourcePrefix: "本地乐库扫描")
                    discoveredCount += 1
                }
            }
        }
        
        if discoveredCount == 0 {
            importErrorMessage = "已完成共享目录扫描，暂未发现尚未入库的新音乐（支持将 .flac / .mp3 / .wav / .m4a 放入应用「文件共享」目录）。"
            isErrorAlertPresented = true
        }
    }
    
    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            viewModel.isImporting = true
            Task {
                for url in urls {
                    let ext = url.pathExtension.lowercased()
                    // 支持直接导入 .m3u / .m3u8 音乐播放列表文件
                    if ext == "m3u" || ext == "m3u8" {
                        let hasAccess = url.startAccessingSecurityScopedResource()
                        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
                        if let content = try? String(contentsOf: url, encoding: .utf8) {
                            let lines = content.components(separatedBy: .newlines)
                            var pendingTitle: String? = nil
                            var index = 1
                            for rawLine in lines {
                                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                                if line.isEmpty { continue }
                                if line.hasPrefix("#EXTINF:") {
                                    if let commaIdx = line.lastIndex(of: ",") {
                                        let t = String(line[line.index(after: commaIdx)...]).trimmingCharacters(in: .whitespaces)
                                        if !t.isEmpty { pendingTitle = t }
                                    }
                                    continue
                                }
                                if line.hasPrefix("#") { continue }
                                let itemTitle = pendingTitle ?? (URL(string: line)?.deletingPathExtension().lastPathComponent ?? "歌单曲目 #\(index)")
                                let trackExt = URL(string: line)?.pathExtension.uppercased() ?? ""
                                let newItem = MediaItem(
                                    type: .music,
                                    title: itemTitle,
                                    subtitle: "M3U 歌单导入 · 在线音频流",
                                    fileFormat: trackExt.isEmpty ? "STREAM" : trackExt,
                                    fileSizeDescription: "在线串流",
                                    progress: 0.0,
                                    progressDescription: "00:00",
                                    coverSymbol: "music.quarternote.3",
                                    localRelativePath: line,
                                    duration: 210
                                )
                                await storage.importItem(newItem)
                                pendingTitle = nil
                                index += 1
                            }
                            continue
                        }
                    }
                    
                    do {
                        let (destURL, relPath, sizeStr) = try FileImportService.shared.copyFileToSandbox(from: url, for: .music)
                        let (title, artist, duration, coverData) = await FileImportService.shared.parseAudioMetadata(fileURL: destURL)
                        
                        let durationMinutes = Int(duration) / 60
                        let durationSecs = Int(duration) % 60
                        let durationDesc = duration > 0 ? String(format: "%02d:%02d", durationMinutes, durationSecs) : "未知时长"
                        
                        let newItem = MediaItem(
                            type: .music,
                            title: title,
                            subtitle: artist,
                            fileFormat: destURL.pathExtension.uppercased(),
                            fileSizeDescription: sizeStr,
                            progress: 0.0,
                            progressDescription: durationDesc,
                            coverSymbol: "music.quarternote.3",
                            localRelativePath: relPath,
                            duration: duration,
                            coverImageData: coverData,
                            importFileName: url.lastPathComponent
                        )
                        
                        await storage.importItem(newItem, discardFileIfDeclined: destURL.standardizedFileURL != url.standardizedFileURL)
                    } catch {
                        print("[MusicMainView] 导入单个文件失败: \(error)")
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
            print("[MusicMainView] 文件选择器返回错误: \(error)")
            importErrorMessage = FileImportService.friendlyErrorMessage(from: error)
            isErrorAlertPresented = true
        }
    }
}

// MARK: - 七彩渐变等分细微圆形进度环 (RainbowCircularProgressRing，紧致贴合播放按钮外边框)
public struct RainbowCircularProgressRing: View {
    public let currentTime: Double
    public let duration: Double
    public let isPlaying: Bool
    public var ringSize: CGFloat
    public var strokeWidth: CGFloat
    
    public init(
        currentTime: Double,
        duration: Double,
        isPlaying: Bool,
        ringSize: CGFloat = 36,
        strokeWidth: CGFloat = 1.5
    ) {
        self.currentTime = currentTime
        self.duration = duration
        self.isPlaying = isPlaying
        self.ringSize = ringSize
        self.strokeWidth = strokeWidth
    }
    
    public var body: some View {
        let totalDuration = max(1.0, duration > 0 ? duration : 240.0)
        // 控制圆环分段上限为 90 段，兼顾细腻视觉与 Canvas 极速渲染
        let segmentCount = min(max(12, Int(totalDuration)), 90)
        let progressRatio = min(max(currentTime / totalDuration, 0.0), 1.0)
        let filledSegments = Int((progressRatio * Double(segmentCount)).rounded(.down))
        
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            // 精确计算贴合半径：让圆环内沿无缝贴合播放按钮边框
            let radius = (min(size.width, size.height) - strokeWidth) / 2
            
            let stepAngle = 360.0 / Double(segmentCount)
            let arcSpan = max(0.6, stepAngle * 0.82)
            
            for i in 0..<segmentCount {
                let startDeg = -90.0 + Double(i) * stepAngle
                let endDeg = startDeg + arcSpan
                
                var path = Path()
                path.addArc(
                    center: center,
                    radius: radius,
                    startAngle: .degrees(startDeg),
                    endAngle: .degrees(endDeg),
                    clockwise: false
                )
                
                if i < filledSegments {
                    // 填充部分：根据全圆角度映射七彩渐变色 (Hue 0.0 ~ 1.0)
                    let hue = Double(i) / Double(segmentCount)
                    let rainbowColor = Color(hue: hue, saturation: 0.92, brightness: 1.0)
                    context.stroke(
                        path,
                        with: .color(rainbowColor),
                        style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round)
                    )
                } else {
                    // 未填充部分：自适应背景槽位底色 (适配白天/暗夜模式)
                    let unfilledColor = Color.primary.opacity(0.12)
                    context.stroke(
                        path,
                        with: .color(unfilledColor),
                        style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round)
                    )
                }
            }
        }
        .frame(width: ringSize, height: ringSize)
    }
}

// MARK: - 音乐列表单行卡片
struct MusicTrackRow: View {
    let item: MediaItem
    let isPlaying: Bool
    private var engine = AudioPlayerEngine.shared
    
    init(item: MediaItem, isPlaying: Bool) {
        self.item = item
        self.isPlaying = isPlaying
    }
    
    private var isCurrentTrack: Bool {
        engine.currentTrack?.id == item.id
    }
    
    var body: some View {
        HStack(spacing: DSTheme.Spacing.md) {
            // 封面 (通过 MediaImageCache 内存缓存池复用，杜绝滑动与播放读秒时重复解码封面)
            ZStack {
                if let uiImage = MediaImageCache.shared.image(for: item.id, data: item.coverImageData) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
                } else {
                    RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md)
                        .fill(
                            LinearGradient(
                                colors: [DSTheme.Colors.musicAccent.opacity(0.85), Color.black.opacity(0.7)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 48, height: 48)
                    
                    Image(systemName: item.coverSymbol)
                        .font(.system(size: 18))
                        .foregroundStyle(.white.opacity(0.9))
                }
                
                if isPlaying {
                    RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md)
                        .fill(Color.black.opacity(0.45))
                        .frame(width: 48, height: 48)
                    
                    Image(systemName: "waveform")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .symbolEffect(.variableColor.iterative.reversing)
                }
            }
            .shadow(color: isPlaying ? DSTheme.Colors.musicAccent.opacity(0.4) : .clear, radius: 5, x: 0, y: 2)
            
            // 歌名与歌手
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(isPlaying ? DSTheme.Colors.musicAccent : DSTheme.Colors.primaryText)
                    .lineLimit(1)
                
                HStack(spacing: 6) {
                    Text(item.subtitle)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                        .lineLimit(1)
                    
                    Text(item.fileFormat)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(DSTheme.Colors.musicAccent.opacity(0.15), in: RoundedRectangle(cornerRadius: 3))
                        .foregroundStyle(DSTheme.Colors.musicAccent)
                }
            }
            
            Spacer()
            
            // 右侧时间：当前播放音轨以高对比度实时读秒展示 (完美适配白天/暗夜模式)，其余展示原时长
            if isCurrentTrack {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(engine.currentTimeString)
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(DSTheme.Colors.primaryText)
                        .contentTransition(.numericText())
                        .animation(.linear(duration: 0.2), value: engine.elapsedWholeSeconds)
                    Text(item.progressDescription)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                }
            } else {
                Text(item.progressDescription)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(DSTheme.Colors.secondaryText)
            }
        }
        .padding(DSTheme.Spacing.sm)
        // 关键：底层添加系统背景色实体底板，彻底阻断左滑时底层红色反渗到歌曲卡片中
        .background(
            RoundedRectangle(cornerRadius: DSTheme.CornerRadius.card)
                .fill(DSTheme.Colors.background)
        )
        .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
    }
}

// MARK: - 全局悬浮液态玻璃迷你播放条 (MiniPlayerBar)
public struct MiniPlayerBar: View {
    private var engine = AudioPlayerEngine.shared
    public var onExpand: () -> Void
    
    public init(onExpand: @escaping () -> Void) {
        self.onExpand = onExpand
    }
    
    public var body: some View {
        if let track = engine.currentTrack {
            Button(action: onExpand) {
                VStack(spacing: 0) {
                    HStack(spacing: DSTheme.Spacing.sm) {
                        // 迷你专辑封面（使用 MediaImageCache 内存缓存）
                        ZStack {
                            if let uiImage = MediaImageCache.shared.image(for: track.id, data: track.coverImageData) {
                                Image(uiImage: uiImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: 38, height: 38)
                                    .clipShape(Circle())
                            } else {
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: [DSTheme.Colors.musicAccent, Color.black],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 38, height: 38)
                                Image(systemName: "music.note")
                                    .font(.system(size: 14))
                                    .foregroundStyle(.white)
                            }
                        }
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(DSTheme.Colors.primaryText)
                                .lineLimit(1)
                            Text(track.subtitle)
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                                .lineLimit(1)
                        }
                        
                        Spacer()
                        
                        // 播放/暂停控制 (由七彩渐变细微进度环紧致贴合包裹)
                        ZStack {
                            Button(action: {
                                engine.togglePlayPause()
                            }) {
                                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(DSTheme.Colors.musicAccent)
                                    .frame(width: 32, height: 32)
                                    .liquidGlass(cornerRadius: DSTheme.CornerRadius.pill)
                            }
                            .buttonStyle(.plain)
                            
                            // 仅订阅整秒级 elapsedWholeSeconds（1Hz 刷新而非 10Hz），大幅降低全局底部栏重绘开销
                            RainbowCircularProgressRing(
                                currentTime: Double(engine.elapsedWholeSeconds),
                                duration: engine.duration > 0 ? engine.duration : (track.duration > 0 ? track.duration : 240),
                                isPlaying: engine.isPlaying,
                                ringSize: 35.5,
                                strokeWidth: 1.5
                            )
                            .allowsHitTesting(false)
                        }
                        .frame(width: 38, height: 38)
                    }
                    .padding(.horizontal, DSTheme.Spacing.md)
                    .padding(.vertical, 10)
                }
                .liquidGlass(
                    cornerRadius: DSTheme.CornerRadius.pill,
                    material: .ultraThinMaterial,
                    borderOpacity: 0.28,
                    shadowRadius: 10
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, DSTheme.Spacing.md)
        }
    }
}

// MARK: - 音乐头像音浪动效样式枚举
public enum MusicAvatarWaveStyle: Int, CaseIterable, Identifiable {
    case radialHalo = 0     // 方案一：360° 环绕频谱辐射音浪 (默认首选)
    case liquidRipple = 1   // 方案二：液态玻璃流体脉冲涟漪音浪
    case dualWingVinyl = 2  // 方案三：双翼对称交响声浪谱 (黑胶经典)
    
    public var id: Int { rawValue }
    
    public var title: String {
        switch self {
        case .radialHalo: return "环绕光晕"
        case .liquidRipple: return "流体涟漪"
        case .dualWingVinyl: return "双翼交响"
        }
    }
    
    public var iconName: String {
        switch self {
        case .radialHalo: return "sun.max.fill"
        case .liquidRipple: return "waveform.path"
        case .dualWingVinyl: return "opticaldisc"
        }
    }
}

// MARK: - 音浪动效切换微型胶囊选择器 (WaveStyleCapsulePicker)
public struct WaveStyleCapsulePicker: View {
    @Binding public var selection: MusicAvatarWaveStyle
    
    public init(selection: Binding<MusicAvatarWaveStyle>) {
        self._selection = selection
    }
    
    public var body: some View {
        HStack(spacing: 4) {
            ForEach(MusicAvatarWaveStyle.allCases) { style in
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                        selection = style
                    }
                    #if canImport(UIKit)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: style.iconName)
                            .font(.system(size: 10, weight: .semibold))
                        Text(style.title)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(selection == style ? DSTheme.Colors.musicAccent.opacity(0.22) : Color.clear)
                    )
                    .overlay(
                        Capsule()
                            .stroke(selection == style ? DSTheme.Colors.musicAccent.opacity(0.4) : Color.clear, lineWidth: 0.8)
                    )
                    .foregroundStyle(selection == style ? DSTheme.Colors.musicAccent : DSTheme.Colors.secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(DSTheme.Colors.background.opacity(0.35))
        )
        .liquidGlass(
            cornerRadius: DSTheme.CornerRadius.pill,
            material: .ultraThinMaterial,
            borderOpacity: 0.2,
            shadowRadius: 6
        )
    }
}

// MARK: - 头像中心封面复用组件
private struct MusicAvatarCenterCoverView: View {
    let track: MediaItem
    let size: CGFloat
    
    var body: some View {
        ZStack {
            if let uiImage = MediaImageCache.shared.image(for: track.id, data: track.coverImageData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                Circle()
                    .fill(DSTheme.Colors.musicAccent.gradient)
                    .frame(width: size, height: size)
                    .overlay {
                        Image(systemName: track.coverSymbol)
                            .font(.system(size: size * 0.36))
                            .foregroundStyle(.white)
                    }
            }
        }
    }
}

// MARK: - 方案一：360° 环绕频谱辐射音浪 (RadialHaloWaveView)
private struct RadialHaloWaveView: View {
    let track: MediaItem
    let isPlaying: Bool
    let time: Double
    let beat: Double
    let avatarScale: CGFloat
    
    var body: some View {
        ZStack {
            // 环绕声浪光柱与外层光晕 Canvas
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let innerRadius: CGFloat = 83.0
                let barCount = 64
                let stepAngle = (2.0 * .pi) / Double(barCount)
                
                // 1. 底层微光呼吸光晕
                let glowRadius = innerRadius + (isPlaying ? 14.0 + CGFloat(beat) * 8.0 : 10.0)
                var glowCircle = Path()
                glowCircle.addArc(center: center, radius: glowRadius, startAngle: .zero, endAngle: .degrees(360), clockwise: false)
                context.stroke(
                    glowCircle,
                    with: .color(DSTheme.Colors.musicAccent.opacity(isPlaying ? 0.22 + beat * 0.16 : 0.08)),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                
                // 2. 64 根 360° 辐射多频声浪光柱
                for i in 0..<barCount {
                    let angle = Double(i) * stepAngle - (.pi / 2.0)
                    let normalizedIdx = Double(i) / Double(barCount)
                    
                    let wave1 = sin(time * 5.2 + normalizedIdx * .pi * 4.0) * 0.35
                    let wave2 = sin(time * 8.4 - normalizedIdx * .pi * 6.0) * 0.25
                    let wave3 = cos(time * 12.0 + Double(i % 8) * 1.4) * 0.2
                    let flutter = (sin(Double(i * 11) + time * 13.0) + 1.0) * 0.12
                    let harmonic = max(0.0, wave1 + wave2 + wave3 + flutter + 0.5)
                    
                    let dynamicHeight: CGFloat = isPlaying ? (CGFloat(harmonic * 22.0 + beat * 14.0 + Double(i % 5) * 1.2)) : 3.0
                    let barHeight = max(3.0, min(dynamicHeight, 38.0))
                    
                    let startR = innerRadius
                    let endR = innerRadius + barHeight
                    
                    let p1 = CGPoint(x: center.x + CGFloat(cos(angle)) * startR, y: center.y + CGFloat(sin(angle)) * startR)
                    let p2 = CGPoint(x: center.x + CGFloat(cos(angle)) * endR, y: center.y + CGFloat(sin(angle)) * endR)
                    
                    var barPath = Path()
                    barPath.move(to: p1)
                    barPath.addLine(to: p2)
                    
                    let hue = (0.46 + normalizedIdx * 0.45 + (isPlaying ? time * 0.03 : 0.0)).truncatingRemainder(dividingBy: 1.0)
                    let barColor = Color(hue: hue, saturation: 0.9, brightness: 1.0)
                    
                    context.stroke(
                        barPath,
                        with: .color(barColor.opacity(isPlaying ? 0.88 : 0.28)),
                        style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
                    )
                }
            }
            .frame(width: 270, height: 270)
            
            // 中心圆形封面
            MusicAvatarCenterCoverView(track: track, size: 154)
                .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1.5))
                .scaleEffect(avatarScale)
                .shadow(
                    color: DSTheme.Colors.musicAccent.opacity(isPlaying ? 0.35 + beat * 0.25 : 0.14),
                    radius: isPlaying ? 24 + CGFloat(beat) * 8 : 16,
                    x: 0,
                    y: 8
                )
        }
    }
}

// MARK: - 方案二：液态玻璃流体脉冲涟漪音浪 (LiquidRippleWaveView)
private struct LiquidRippleWaveView: View {
    let track: MediaItem
    let isPlaying: Bool
    let time: Double
    let beat: Double
    let avatarScale: CGFloat
    
    var body: some View {
        ZStack {
            // 液态流体涟漪 Canvas
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let rippleLayers = 4
                let samplePoints = 72
                let stepPhi = (2.0 * .pi) / Double(samplePoints)
                
                let layerColors: [Color] = [
                    DSTheme.Colors.musicAccent,
                    Color(red: 0.2, green: 0.75, blue: 1.0),
                    Color(red: 0.65, green: 0.35, blue: 0.95),
                    Color(red: 0.15, green: 0.9, blue: 0.65)
                ]
                
                for layer in 0..<rippleLayers {
                    let baseR: CGFloat = 78.0 + CGFloat(layer) * 14.0
                    let lobes = Double(3 + layer)
                    let dir: Double = (layer % 2 == 0) ? 1.0 : -1.0
                    let speed = (2.0 + Double(layer) * 0.7) * dir
                    let amp: CGFloat = isPlaying ? (6.2 - CGFloat(layer) * 0.85) * (1.0 + CGFloat(beat) * 0.55) : 1.2
                    
                    var path = Path()
                    for j in 0...samplePoints {
                        let phi = Double(j) * stepPhi
                        let wave = sin(lobes * phi + (isPlaying ? time * speed : 0.0))
                        let harmonicWave = cos((lobes + 1.0) * phi - (isPlaying ? time * speed * 0.6 : 0.0)) * 0.35
                        let r = baseR + amp * CGFloat(wave + harmonicWave)
                        let pt = CGPoint(x: center.x + CGFloat(cos(phi)) * r, y: center.y + CGFloat(sin(phi)) * r)
                        if j == 0 {
                            path.move(to: pt)
                        } else {
                            path.addLine(to: pt)
                        }
                    }
                    path.closeSubpath()
                    
                    let baseColor = layerColors[layer % layerColors.count]
                    let strokeW: CGFloat = max(1.2, 2.5 - CGFloat(layer) * 0.35)
                    let alpha = isPlaying ? (0.78 - Double(layer) * 0.14) : 0.22
                    
                    context.fill(path, with: .color(baseColor.opacity(isPlaying ? 0.035 : 0.01)))
                    context.stroke(
                        path,
                        with: .color(baseColor.opacity(alpha)),
                        style: StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round)
                    )
                }
            }
            .frame(width: 270, height: 270)
            
            // 中心圆形封面
            MusicAvatarCenterCoverView(track: track, size: 144)
                .overlay(Circle().stroke(Color.white.opacity(0.2), lineWidth: 1.5))
                .scaleEffect(avatarScale)
                .shadow(
                    color: DSTheme.Colors.musicAccent.opacity(isPlaying ? 0.32 + beat * 0.22 : 0.12),
                    radius: isPlaying ? 22 + CGFloat(beat) * 6 : 14,
                    x: 0,
                    y: 6
                )
        }
    }
}

// MARK: - 方案三：双翼对称交响声浪谱 (DualWingVinylWaveView)
private struct DualWingVinylWaveView: View {
    let track: MediaItem
    let isPlaying: Bool
    let time: Double
    let beat: Double
    
    var body: some View {
        ZStack {
            // 双翼立体声 EQ 声浪 Canvas
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let barCount = 12
                
                for i in 0..<barCount {
                    let norm = Double(i) / Double(barCount)
                    let bassFactor = pow(1.0 - norm, 1.4) * (beat * 24.0)
                    let midWave = sin(time * 6.2 + Double(i) * 0.75) * 8.0
                    let trebleSparkle = sin(time * 11.5 - Double(i) * 1.4) * 5.0
                    let dynamicHeight = isPlaying ? max(4.0, 10.0 + bassFactor + midWave + trebleSparkle) : 4.0
                    let barH = min(dynamicHeight, 74.0)
                    
                    let xLeft = center.x - 94.0 - CGFloat(i) * 4.0
                    let xRight = center.x + 94.0 + CGFloat(i) * 4.0
                    
                    // 左翼
                    var leftPath = Path()
                    leftPath.move(to: CGPoint(x: xLeft, y: center.y - barH / 2))
                    leftPath.addLine(to: CGPoint(x: xLeft, y: center.y + barH / 2))
                    
                    // 右翼
                    var rightPath = Path()
                    rightPath.move(to: CGPoint(x: xRight, y: center.y - barH / 2))
                    rightPath.addLine(to: CGPoint(x: xRight, y: center.y + barH / 2))
                    
                    let hue = (0.50 + norm * 0.35).truncatingRemainder(dividingBy: 1.0)
                    let barColor = Color(hue: hue, saturation: 0.85, brightness: 1.0)
                    let alpha = isPlaying ? (0.85 - norm * 0.25) : 0.25
                    
                    context.stroke(
                        leftPath,
                        with: .color(barColor.opacity(alpha)),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                    )
                    context.stroke(
                        rightPath,
                        with: .color(barColor.opacity(alpha)),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                    )
                }
            }
            .frame(width: 280, height: 260)
            
            // 中心黑胶唱片底盘 + 封面
            ZStack {
                // 黑胶底盘
                Circle()
                    .fill(Color(white: 0.08))
                    .frame(width: 176, height: 176)
                    .overlay {
                        Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                        Circle().strokeBorder(Color.white.opacity(0.05), lineWidth: 1).padding(16)
                        Circle().strokeBorder(Color.white.opacity(0.05), lineWidth: 1).padding(32)
                        Circle().strokeBorder(Color.white.opacity(0.05), lineWidth: 1).padding(48)
                    }
                
                // 唱片中心标签 / 封面
                MusicAvatarCenterCoverView(track: track, size: 82)
                    .overlay(Circle().stroke(Color.black, lineWidth: 3))
            }
            .rotationEffect(.degrees(isPlaying ? (time * 24.0).truncatingRemainder(dividingBy: 360) : 0.0))
            .shadow(
                color: DSTheme.Colors.musicAccent.opacity(isPlaying ? 0.35 + beat * 0.2 : 0.12),
                radius: isPlaying ? 20 + CGFloat(beat) * 6 : 14,
                x: 0,
                y: 6
            )
        }
    }
}

// MARK: - 随音乐动态变化的音浪头像容器视图 (DynamicSoundWaveAvatarView)
public struct DynamicSoundWaveAvatarView: View {
    public let track: MediaItem
    public let isPlaying: Bool
    public let style: MusicAvatarWaveStyle
    public var onTapSwitch: (() -> Void)? = nil
    
    public init(
        track: MediaItem,
        isPlaying: Bool,
        style: MusicAvatarWaveStyle = .radialHalo,
        onTapSwitch: (() -> Void)? = nil
    ) {
        self.track = track
        self.isPlaying = isPlaying
        self.style = style
        self.onTapSwitch = onTapSwitch
    }
    
    public var body: some View {
        TimelineView(.animation(minimumInterval: 0.033, paused: !isPlaying)) { timeline in
            let time = isPlaying ? timeline.date.timeIntervalSinceReferenceDate : 0.0
            let beat = isPlaying ? pow(max(0.0, sin(time * 3.8)), 3.0) : 0.0
            let avatarScale = 1.0 + (isPlaying ? CGFloat(beat) * 0.035 : 0.0)
            
            ZStack {
                switch style {
                case .radialHalo:
                    RadialHaloWaveView(
                        track: track,
                        isPlaying: isPlaying,
                        time: time,
                        beat: beat,
                        avatarScale: avatarScale
                    )
                case .liquidRipple:
                    LiquidRippleWaveView(
                        track: track,
                        isPlaying: isPlaying,
                        time: time,
                        beat: beat,
                        avatarScale: avatarScale
                    )
                case .dualWingVinyl:
                    DualWingVinylWaveView(
                        track: track,
                        isPlaying: isPlaying,
                        time: time,
                        beat: beat
                    )
                }
            }
            .frame(width: 280, height: 270)
            .contentShape(Rectangle())
            .onTapGesture {
                onTapSwitch?()
            }
        }
    }
}

// MARK: - 全屏沉浸式液态玻璃音乐播放器 (FullMusicPlayerView)
public struct FullMusicPlayerView: View {
    @Environment(\.phoneLayout) private var phoneLayout // [IPHONE-LAYOUT-V4]
    private var engine = AudioPlayerEngine.shared
    @Environment(\.dismiss) private var dismiss
    @State private var isPlaylistPresented = false
    @State private var isDraggingSlider: Bool = false
    @State private var draggedProgress: Double = 0
    @AppStorage("music_avatar_wave_style") private var waveStyleRaw: Int = 0
    
    private var waveStyle: MusicAvatarWaveStyle {
        get { MusicAvatarWaveStyle(rawValue: waveStyleRaw) ?? .radialHalo }
        nonmutating set { waveStyleRaw = newValue.rawValue }
    }
    
    private func cycleWaveStyle() {
        let all = MusicAvatarWaveStyle.allCases
        if let idx = all.firstIndex(of: waveStyle) {
            let nextIdx = (idx + 1) % all.count
            waveStyleRaw = all[nextIdx].rawValue
        } else {
            waveStyleRaw = MusicAvatarWaveStyle.radialHalo.rawValue
        }
    }
    
    public init() {}
    
    public var body: some View {
        ZStack {
            // 背景渐变 + 毛玻璃
            LinearGradient(
                colors: [
                    DSTheme.Colors.musicAccent.opacity(0.35),
                    DSTheme.Colors.background
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            
            VStack(spacing: DSTheme.Spacing.md) {
                // 顶栏向下收起手柄
                Capsule()
                    .fill(Color.secondary.opacity(0.4))
                    .frame(width: 36, height: 5)
                    .padding(.top, 12)
                
                HStack {
                    Button(action: {
                        AdaptiveHighRefreshManager.shared.boost(duration: 0.65)
                        dismiss()
                    }) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(DSTheme.Colors.primaryText)
                            .frame(width: 38, height: 38)
                            .liquidGlass(cornerRadius: DSTheme.CornerRadius.pill)
                    }
                    Spacer()
                    VStack(spacing: 2) {
                        Text("正在播放")
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .foregroundStyle(DSTheme.Colors.primaryText)
                        Text(engine.playbackMode.rawValue)
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(DSTheme.Colors.secondaryText)
                    }
                    Spacer()
                    Button(action: {
                        engine.togglePlaybackMode()
                    }) {
                        Image(systemName: engine.playbackMode.iconName)
                            .font(.system(size: 16))
                            .foregroundStyle(DSTheme.Colors.musicAccent)
                            .frame(width: 38, height: 38)
                            .liquidGlass(cornerRadius: DSTheme.CornerRadius.pill)
                    }
                }
                .padding(.horizontal, DSTheme.Spacing.lg)
                
                Spacer()
                
                // 随音乐高低起伏的动态音浪头像（隔离重绘、轻触切换）
                if let track = engine.currentTrack {
                    DynamicSoundWaveAvatarView(
                        track: track,
                        isPlaying: engine.isPlaying,
                        style: waveStyle,
                        onTapSwitch: {
                            #if canImport(UIKit)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                                cycleWaveStyle()
                            }
                        }
                    )
                    // [IPHONE-LAYOUT-V4] 绘制与占位同步缩放，保留现有三套封面绘制坐标。
                    .scaleEffect(phoneLayout.musicArtworkScale)
                    .frame(width: 280 * phoneLayout.musicArtworkScale, height: 270 * phoneLayout.musicArtworkScale)

                    // 音浪动效模式切换微型胶囊
                    WaveStyleCapsulePicker(
                        selection: Binding(
                            get: { waveStyle },
                            set: { newValue in
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                                    waveStyleRaw = newValue.rawValue
                                }
                            }
                        )
                    )
                    .padding(.top, 2)
                    
                    VStack(spacing: 6) {
                        Text(track.title)
                            .font(.system(.title2, design: .rounded, weight: .bold))
                            .foregroundStyle(DSTheme.Colors.primaryText)
                            .lineLimit(1)
                        
                        Text(track.subtitle)
                            .font(.system(.headline, design: .rounded))
                            .foregroundStyle(DSTheme.Colors.secondaryText)
                            .lineLimit(1)
                    }
                    .padding(.top, 10)
                    .padding(.horizontal, phoneLayout.contentInset + DSTheme.Spacing.xs)
                    
                    // 真实进度条与时间
                    VStack(spacing: 8) {
                        Slider(
                            value: Binding(
                                get: { isDraggingSlider ? draggedProgress : engine.progress },
                                set: { newValue in
                                    isDraggingSlider = true
                                    draggedProgress = newValue
                                }
                            ),
                            in: 0...1.0
                        ) { editing in
                            if editing {
                                AdaptiveHighRefreshManager.shared.beginInteraction("music_slider")
                            } else {
                                engine.seek(to: draggedProgress)
                                isDraggingSlider = false
                                AdaptiveHighRefreshManager.shared.endInteraction("music_slider", tailDuration: 0.4)
                            }
                        }
                        .tint(DSTheme.Colors.musicAccent)
                        
                        HStack {
                            Text(isDraggingSlider ? engine.formatTime(draggedProgress * engine.duration) : engine.currentTimeString)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                            Spacer()
                            Text(engine.durationString)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                        }
                    }
                    .padding(.horizontal, phoneLayout.contentInset + DSTheme.Spacing.xs)
                    
                    // 控制按钮行 (液态玻璃)
                    HStack(spacing: phoneLayout.musicControlGap) {
                        Button(action: { engine.togglePlaybackMode() }) {
                            Image(systemName: engine.playbackMode.iconName)
                                .font(.system(size: 20))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                        }
                        
                        Button(action: { engine.playPrevious() }) {
                            Image(systemName: "backward.fill")
                                .font(.system(size: 26))
                                .foregroundStyle(DSTheme.Colors.primaryText)
                        }
                        
                        Button(action: { engine.togglePlayPause() }) {
                            Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(.white)
                                .frame(width: phoneLayout.musicPlayDiameter, height: phoneLayout.musicPlayDiameter)
                                .background(DSTheme.Colors.musicAccent.gradient, in: Circle())
                                .shadow(color: DSTheme.Colors.musicAccent.opacity(0.45), radius: 12, x: 0, y: 6)
                        }
                        
                        Button(action: { engine.playNext() }) {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 26))
                                .foregroundStyle(DSTheme.Colors.primaryText)
                        }
                        
                        Button(action: {
                            AdaptiveHighRefreshManager.shared.boost(duration: 0.65)
                            isPlaylistPresented = true
                        }) {
                            Image(systemName: "list.bullet")
                                .font(.system(size: 20))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                        }
                        .accessibilityLabel("播放列表")
                    }
                    .padding(.top, 8)
                }
                
                Spacer()
            }
        }
        .enableGlobalAdaptiveHighRefresh()
        .sheet(isPresented: $isPlaylistPresented) {
            MusicPlaybackQueueSheet()
        }
    }
}



// MUSIC-QUEUE-V1: Displays the actual playback queue, including the single-track case.
private struct MusicPlaybackQueueSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var engine = AudioPlayerEngine.shared

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        ForEach(engine.playlist) { track in
                            Button {
                                engine.selectPlaylistTrack(id: track.id)
                            } label: {
                                MusicPlaybackQueueRow(
                                    track: track,
                                    isCurrent: engine.currentTrack?.id == track.id,
                                    isPlaying: engine.isPlaying,
                                    hasError: engine.currentTrack?.id == track.id && engine.errorMessage != nil
                                )
                            }
                            .buttonStyle(.plain)
                            .id(track.id)
                            .listRowBackground(engine.currentTrack?.id == track.id
                                ? DSTheme.Colors.musicAccent.opacity(DSTheme.MusicQueue.selectedOpacity)
                                : DSTheme.Colors.secondaryBackground)
                        }
                        .onMove { offsets, destination in
                            engine.movePlaylistTracks(fromOffsets: offsets, toOffset: destination)
                        }
                    } header: {
                        HStack {
                            Button { engine.togglePlaybackMode() } label: {
                                Label(engine.playbackMode.rawValue, systemImage: engine.playbackMode.iconName)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(DSTheme.Colors.musicAccent)
                            Spacer()
                            Text("\(engine.playlist.count) 首")
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                        }
                        .textCase(nil)
                    }
                    if let error = engine.errorMessage {
                        Section {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(DSTheme.Colors.error)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .overlay {
                    if engine.playlist.isEmpty {
                        ContentUnavailableView("暂无待播放音乐", systemImage: "music.note.list",
                                               description: Text("从音乐列表选择一首歌曲开始播放"))
                    }
                }
                .task {
                    await Task.yield()
                    if let id = engine.currentTrack?.id { proxy.scrollTo(id, anchor: .center) }
                }
                .onChange(of: engine.currentTrack?.id) { _, id in
                    if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
                }
            }
            .navigationTitle("播放列表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton().disabled(engine.playlist.count < 2)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(.regularMaterial)
        .enableGlobalAdaptiveHighRefresh()
    }
}

private struct MusicPlaybackQueueRow: View {
    let track: MediaItem
    let isCurrent: Bool
    let isPlaying: Bool
    let hasError: Bool

    private var statusText: String {
        hasError ? "播放失败，点击重试" : (isPlaying ? "正在播放，点击暂停" : "已暂停，点击继续播放")
    }

    var body: some View {
        HStack(spacing: DSTheme.Spacing.sm) {
            artwork
            VStack(alignment: .leading, spacing: DSTheme.Spacing.xxs) {
                Text(track.title)
                    .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(DSTheme.Colors.primaryText)
                    .lineLimit(1)
                if !track.subtitle.isEmpty {
                    Text(track.subtitle)
                        .font(.caption)
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: DSTheme.Spacing.xs)
            if isCurrent {
                Image(systemName: hasError ? "exclamationmark.circle" : (isPlaying ? "speaker.wave.2.fill" : "pause.fill"))
                    .font(.system(size: DSTheme.MusicQueue.stateIconSize))
                    .foregroundStyle(hasError ? DSTheme.Colors.error : DSTheme.Colors.musicAccent)
                    .frame(width: DSTheme.MusicQueue.stateWidth)
            }
        }
        .frame(minHeight: DSTheme.MusicQueue.minimumRowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(track.title + (isCurrent ? "，" + statusText : "，点击播放"))
    }

    private var artwork: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DSTheme.CornerRadius.sm)
                .fill(DSTheme.Colors.tertiaryBackground)
            #if canImport(UIKit)
            if let image = MediaImageCache.shared.image(for: track.id, data: track.coverImageData) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: DSTheme.MusicQueue.artworkIconSize))
                    .foregroundStyle(DSTheme.Colors.secondaryText)
            }
            #else
            Image(systemName: "music.note").foregroundStyle(DSTheme.Colors.secondaryText)
            #endif
        }
        .frame(width: DSTheme.MusicQueue.artworkSide, height: DSTheme.MusicQueue.artworkSide)
        .clipShape(RoundedRectangle(cornerRadius: DSTheme.CornerRadius.sm))
        .accessibilityHidden(true)
    }
}
