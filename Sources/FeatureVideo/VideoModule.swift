import SwiftUI
import UniformTypeIdentifiers
import PhotosUI
import Photos
import CoreDesignSystem
import CoreStorage
import CoreFileIO
import AVFoundation
#if canImport(UIKit)
import UIKit
#endif

@Observable
@MainActor
public final class VideoViewModel {
    public var searchText: String = ""
    public var selectedVideo: MediaItem?
    public var isPlayerPresented: Bool = false
    public var isImportGuidePresented: Bool = false
    public var isFileImporterPresented: Bool = false
    public var isPhotosPickerPresented: Bool = false
    public var isWiFiTransferPresented: Bool = false
    public var isNetworkSharePresented: Bool = false
    public var isImportOptionsPresented: Bool = false
    public var isAddStreamPresented: Bool = false
    public var isImporting: Bool = false
    public var reimportTarget: MediaItem? = nil
    
    public init() {}
    
    public func openVideo(_ item: MediaItem) {
        #if canImport(UIKit)
        if ContextMenuStateTracker.shared.isMenuInteracting {
            ContextMenuStateTracker.shared.dismissActiveMenu()
            return
        }
        #endif
        self.selectedVideo = item
        VideoPlayerEngine.shared.loadVideo(item)
        VideoPlayerEngine.shared.isFullScreenPresented = true
    }
    
    public func reimportVideo(_ item: MediaItem) {
        self.reimportTarget = item
        self.isFileImporterPresented = true
    }
}

public struct VideoMainView: View {
    @State private var viewModel = VideoViewModel()
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var alertTitle: String = "视频导入提示"
    @State private var importErrorMessage: String? = nil
    @State private var isErrorAlertPresented: Bool = false
    @State private var deletingVideoID: UUID? = nil
    @State private var menuPreview = VideoMenuPreviewModel()
    @State private var groupingDrag = VideoGroupingDragModel()
    @AppStorage("video_list_is_waterfall") private var isWaterfall: Bool = true
    @State private var selectedGroupForDetail: VideoGroup? = nil
    @State private var videoToAddToGroup: MediaItem? = nil
    @State private var groupToAddVideos: VideoGroup? = nil
    @State private var renamingGroup: VideoGroup? = nil
    @State private var renameGroupText: String = ""
    @State private var isRenameGroupAlertPresented: Bool = false
    @State private var isCreateGroupAlertPresented: Bool = false
    @State private var newGroupPromptText: String = ""
    private var storage = StorageCoordinator.shared
    private var searchCoordinator = FloatingSearchCoordinator.shared
    
    public init() {}
    
    private static let supportedFileTypes: [UTType] = InfuseSupportedFormats.videoExtensions.compactMap {
        UTType(filenameExtension: $0)
    }
    
    public var body: some View {
        mainContentView
            // VIDEO-GROUP-THEME-V2: Includes the native create/rename alerts presented by this host.
            .enableGlobalAdaptiveHighRefresh()
            .fileImporter(
                isPresented: $viewModel.isFileImporterPresented,
                allowedContentTypes: Self.supportedFileTypes,
                allowsMultipleSelection: true
            ) { result in
                handleVideoImport(result)
            }
            .photosPicker(
                isPresented: $viewModel.isPhotosPickerPresented,
                selection: $selectedPhotoItems,
                maxSelectionCount: 10,
                matching: .videos,
                preferredItemEncoding: .current,
                photoLibrary: .shared()
            )
            .onChange(of: selectedPhotoItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                handlePhotosImport(newItems)
            }
            .overlay {
                if viewModel.isImporting {
                    ProgressView("正在探测编码并抽取高清首帧...")
                        .padding(DSTheme.Spacing.lg)
                        .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .videoRestoreFullScreen)) { notif in
                if let video = notif.object as? MediaItem {
                    viewModel.selectedVideo = video
                } else if let cur = VideoPlayerEngine.shared.currentVideo {
                    viewModel.selectedVideo = cur
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("videoItemDidUpdate"))) { notif in
                if let updated = notif.object as? MediaItem {
                    viewModel.selectedVideo = updated
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .requestVideoReimport)) { notif in
                if let item = notif.object as? MediaItem {
                    viewModel.reimportTarget = item
                }
                viewModel.isPlayerPresented = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    viewModel.isFileImporterPresented = true
                }
            }
            // 1. 导入须知 (分步操作指南弹窗，支持一键跳转任意导入方式)
            .sheet(isPresented: $viewModel.isImportGuidePresented) {
                InfuseImportGuideSheet { selectedChannel in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
                        switch selectedChannel {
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
                            scanSharedDirectories()
                        }
                    }
                }
            }
            // 2. Wi-Fi 局域网浏览器无线传片弹窗
            .sheet(isPresented: $viewModel.isWiFiTransferPresented) {
                InfuseWiFiTransferSheet { uploadedFileURL in
                    await importAlreadySavedSandboxVideo(at: uploadedFileURL, sourcePrefix: "Wi-Fi 传片")
                }
            }
            // 3. 挂载 NAS / 局域网共享 (SMB / WebDAV / FTP / Emby) 弹窗
            .sheet(isPresented: $viewModel.isNetworkSharePresented) {
                InfuseNetworkShareSheet { newItem, shouldPlay in
                    Task { @MainActor in
                        guard await storage.importItem(newItem) else { return }
                        if shouldPlay {
                            viewModel.selectedVideo = newItem
                            VideoPlayerEngine.shared.loadVideo(newItem)
                            VideoPlayerEngine.shared.isFullScreenPresented = true
                        }
                    }
                }
            }
            // 4. 添加流媒体直链 / M3U 播放列表弹窗
            .sheet(isPresented: $viewModel.isAddStreamPresented) {
                AddStreamMediaSheet { newItems, shouldPlayFirst in
                    Task { @MainActor in
                        let accepted = await storage.importItems(newItems)
                        if shouldPlayFirst, let firstItem = accepted.first {
                            viewModel.selectedVideo = firstItem
                            VideoPlayerEngine.shared.loadVideo(firstItem)
                            VideoPlayerEngine.shared.isFullScreenPresented = true
                        }
                    }
                }
            }
            .alert(alertTitle, isPresented: $isErrorAlertPresented) {
                Button("我知道了", role: .cancel) {}
            } message: {
                Text(importErrorMessage ?? "未能成功导入选中的视频文件")
            }
            .sheet(item: $selectedGroupForDetail) { group in
                VideoGroupDetailView(
                    group: group,
                    isPresented: Binding(
                        get: { selectedGroupForDetail != nil },
                        set: { if !$0 { selectedGroupForDetail = nil } }
                    ),
                    onPlayVideo: { video in
                        selectedGroupForDetail = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            handleVideoSelection(video)
                        }
                    }
                )
            }
            .sheet(item: $videoToAddToGroup) { video in
                VideoAddToGroupSheet(video: video)
            }
            .sheet(item: $groupToAddVideos) { group in
                VideoSelectVideosToGroupSheet(group: group)
            }
            .alert("新建视频分组", isPresented: $isCreateGroupAlertPresented) {
                TextField("分组名称", text: $newGroupPromptText)
                Button("取消", role: .cancel) {}
                Button("创建") {
                    let trimmed = newGroupPromptText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    storage.createVideoGroup(title: trimmed)
                }
            }
            .alert("新建视频分组", isPresented: $groupingDrag.isNamingPresented, presenting: groupingDrag.pendingCreation) { request in
                TextField(request.suggestedName, text: $groupingDrag.draftName)
                Button("取消", role: .cancel) { groupingDrag.cancelNaming() }
                Button("确定") { groupingDrag.confirm(request) }
            } message: { _ in
                Text("输入分组名称；留空确认将使用建议名称。")
            }
            .onDisappear { groupingDrag.cancelInteraction() }
            .alert("重命名视频分组", isPresented: $isRenameGroupAlertPresented) {
                TextField("分组名称", text: $renameGroupText)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    guard let group = renamingGroup else { return }
                    let trimmed = renameGroupText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    var updated = group
                    updated.title = trimmed
                    storage.updateVideoGroup(updated)
                }
            }
    }
    
    @ViewBuilder
    private var mainContentView: some View {
        VStack(spacing: 0) {
            GlassHeaderBar(
                title: "视频",
                accentColor: DSTheme.Colors.videoAccent,
                weeklyValues: storage.weeklyStats[.video],
                weeklyTotalText: storage.weeklyHoursString(for: .video),
                trailingView: AnyView(headerTrailingActions)
            )
            
            ScrollView(showsIndicators: false) {
                videoListContent
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(libraryEntries.isEmpty)
        }
    }
    
    @ViewBuilder
    private var headerTrailingActions: some View {
        HStack(spacing: 8) {
            layoutToggleButton
            importMenuButton
        }
    }
    
    @ViewBuilder
    private var layoutToggleButton: some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                isWaterfall.toggle()
            }
            #if canImport(UIKit)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
        } label: {
            Image(systemName: isWaterfall ? "square.grid.2x2" : "rectangle.grid.2x2")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DSTheme.Colors.primaryText)
                .frame(width: 36, height: 36)
                .nativeHeaderControlGlass(in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isWaterfall ? "切换至对齐网格布局" : "切换至不对齐瀑布流布局")
    }
    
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
            
            // 3. 系统「相册」视频导入
            Button {
                // Let the native Menu finish dismissing before presenting PhotosPicker.
                // Presenting both UIKit presentation controllers in the same update can
                // leave the picker closed while the selection binding remains empty.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
                    viewModel.isPhotosPickerPresented = true
                }
            } label: {
                Label("从系统「相册」导入", systemImage: "photo.on.rectangle.angled")
            }
            
            // 4. Wi-Fi 浏览器无线传片 (Infuse 局域网 HTTP 传片)
            Button {
                viewModel.isWiFiTransferPresented = true
            } label: {
                Label("Wi-Fi 浏览器无线传片", systemImage: "wifi.router.fill")
            }
            
            // 5. NAS HTTP/HTTPS 视频直链
            Button {
                viewModel.isNetworkSharePresented = true
            } label: {
                Label("添加 NAS 视频直链 (HTTP / HTTPS)", systemImage: "externaldrive.connected.to.line.below.fill")
            }
            
            // 6. 添加流媒体直链 / M3U 播放列表
            Button {
                viewModel.isAddStreamPresented = true
            } label: {
                Label("添加流媒体直链 / M3U 列表", systemImage: "antenna.radiowaves.left.and.right")
            }
            
            Divider()
            
            // 7. 扫描 Finder / iTunes 数据线共享与外部传入目录
            Button {
                scanSharedDirectories()
            } label: {
                Label("扫描数据线 / 外部传入目录", systemImage: "cable.connector.horizontal")
            }
            
            Divider()
            
            // 8. 新建视频分组 / 文件夹
            Button {
                newGroupPromptText = ""
                isCreateGroupAlertPresented = true
            } label: {
                Label("新建视频分组 / 文件夹", systemImage: "folder.badge.plus")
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
    
    @ViewBuilder
    private var videoListContent: some View {
        if libraryEntries.isEmpty {
            VStack {
                Spacer(minLength: 80)
                GlassEmptyStateView(
                    iconName: searchCoordinator.searchText.isEmpty ? "play.rectangle.on.rectangle" : "magnifyingglass",
                    title: searchCoordinator.searchText.isEmpty ? "影库暂无视频" : "未找到匹配视频",
                    subtitle: searchCoordinator.searchText.isEmpty ? "支持文件、系统相册、Wi-Fi 传片、NAS HTTP/HTTPS 视频直链、HLS 与数据线导入" : "换个视频名或标签关键词试试吧",
                    actionTitle: searchCoordinator.searchText.isEmpty ? "查看导入须知与全部导入方式" : "清空搜索",
                    accentColor: DSTheme.Colors.videoAccent
                ) {
                    if searchCoordinator.searchText.isEmpty {
                        viewModel.isImportGuidePresented = true
                    } else {
                        searchCoordinator.searchText = ""
                    }
                }
                Spacer(minLength: 80)
            }
            .frame(maxWidth: .infinity, minHeight: 420)
        } else {
            Group {
                if isWaterfall {
                    waterfallListView
                } else {
                    gridListView
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, DSTheme.Spacing.xs)
            .padding(.bottom, 140)
            .trackVerticalScrollForSearchPill()
        }
    }
    
    private var libraryEntries: [VideoLibraryEntry] {
        let query = searchCoordinator.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let videoMap = Dictionary(uniqueKeysWithValues: storage.videoItems.map { ($0.id, $0) })
        let groupedIDs = Set(storage.videoGroups.flatMap { $0.videoIDs })
        
        var entries: [VideoLibraryEntry] = []
        
        // 1. 分组卡片项 (优先排在前面，支持组名与子视频搜索)
        for group in storage.videoGroups {
            let items = group.videoIDs.compactMap { videoMap[$0] }
            if query.isEmpty {
                entries.append(.group(group, items: items))
            } else {
                let matchesGroup = group.title.localizedCaseInsensitiveContains(query)
                let matchesChild = items.contains {
                    $0.title.localizedCaseInsensitiveContains(query) ||
                    $0.subtitle.localizedCaseInsensitiveContains(query)
                }
                if matchesGroup || matchesChild {
                    entries.append(.group(group, items: items))
                }
            }
        }
        
        // 2. 未分组的独立视频卡片项 (严格保证未分组视频原生纯粹呈现)
        for video in storage.videoItems where !groupedIDs.contains(video.id) {
            if query.isEmpty {
                entries.append(.video(video))
            } else if video.title.localizedCaseInsensitiveContains(query) ||
                      video.subtitle.localizedCaseInsensitiveContains(query) {
                entries.append(.video(video))
            }
        }
        
        return entries
    }
    
    private var leftColumnEntries: [VideoLibraryEntry] {
        libraryEntries.enumerated().filter { $0.offset % 2 == 0 }.map { $0.element }
    }
    
    private var rightColumnEntries: [VideoLibraryEntry] {
        libraryEntries.enumerated().filter { $0.offset % 2 == 1 }.map { $0.element }
    }
    
    @ViewBuilder
    private var waterfallListView: some View {
        HStack(alignment: .top, spacing: 12) {
            LazyVStack(spacing: 12) {
                ForEach(leftColumnEntries) { entry in
                    entryCard(for: entry, isAligned: false)
                }
            }
            .frame(maxWidth: .infinity)
            
            LazyVStack(spacing: 12) {
                ForEach(rightColumnEntries) { entry in
                    entryCard(for: entry, isAligned: false)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
    
    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]
    
    @ViewBuilder
    private var gridListView: some View {
        LazyVGrid(columns: gridColumns, spacing: 12) {
            ForEach(libraryEntries) { entry in
                entryCard(for: entry, isAligned: true)
            }
        }
    }
    
    @ViewBuilder
    private func entryCard(for entry: VideoLibraryEntry, isAligned: Bool) -> some View {
        switch entry {
        case .video(let video):
            videoCardWithContextMenu(for: video, isAligned: isAligned)
                .onDrag {
                    menuPreview.stop()
                    return groupingDrag.beginDragging(video.id)
                }
                .modifier(VideoGroupingDropModifier(model: groupingDrag, target: .video(video.id)))
        case .group(let group, let items):
            groupCardWithContextMenu(for: group, items: items, isAligned: isAligned)
                .modifier(VideoGroupingDropModifier(model: groupingDrag, target: .group(group.id)))
        }
    }
    
    @ViewBuilder
    private func groupCardWithContextMenu(for group: VideoGroup, items: [MediaItem], isAligned: Bool) -> some View {
        VideoGroupCardContextMenu(
            group: group,
            items: items,
            isAligned: isAligned,
            onSelect: {
                selectedGroupForDetail = group
            },
            onPlayAll: {
                if let target = items.first(where: { $0.progress < 0.95 }) ?? items.first {
                    handleVideoSelection(target)
                }
            },
            onRename: {
                renamingGroup = group
                renameGroupText = group.title
                isRenameGroupAlertPresented = true
            },
            onAddVideos: {
                groupToAddVideos = group
            },
            onDissolve: {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    storage.removeVideoGroup(id: group.id)
                }
            }
        )
    }
    
    @ViewBuilder
    private func videoCardWithContextMenu(for video: MediaItem, isAligned: Bool) -> some View {
        VideoCardContextMenu(video: video, isAligned: isAligned, model: menuPreview, onSelect: {
            handleVideoSelection(video)
        }) {
            Button {
                menuPreview.stop()
                viewModel.selectedVideo = video
                AppOrientationManager.shared.lockPortrait()
                VideoPlayerEngine.shared.playInPictureInPicture(video)
                if let error = VideoPlayerEngine.shared.errorMessage {
                    alertTitle = "视频无法播放"
                    importErrorMessage = error
                    isErrorAlertPresented = true
                }
            } label: {
                Label("画中画播放", systemImage: "pip.enter")
            }

            Button {
                menuPreview.stop()
                videoToAddToGroup = video
            } label: {
                Label("移至 / 加入分组...", systemImage: "folder.badge.plus")
            }

            Button(role: .destructive) {
                guard deletingVideoID == nil else { return }
                menuPreview.stop()
                deletingVideoID = video.id
                // 关键修复：延迟 0.28s 等待系统 UIContextMenuInteraction 完成缩回消失动画后再从数据源移除，
                // 避免因卡片视图突发卸载导致系统 ContextMenu 悬空粘滞在屏幕上、或点击穿透进入播放器的 Bug
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        storage.removeItem(video)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        deletingVideoID = nil
                    }
                }
            } label: {
                Label("删除视频", systemImage: "trash")
            }
        }
    }
    
    private func handleVideoSelection(_ video: MediaItem) {
        guard deletingVideoID == nil else { return }
        #if canImport(UIKit)
        if ContextMenuStateTracker.shared.isMenuInteracting {
            ContextMenuStateTracker.shared.dismissActiveMenu()
            return
        }
        #endif
        if VideoPlayerEngine.shared.isPiPActive {
            VideoPlayerEngine.shared.isPiPActive = false
            viewModel.selectedVideo = video
            if VideoPlayerEngine.shared.currentVideo?.id != video.id {
                VideoPlayerEngine.shared.loadVideo(video)
            }
            VideoPlayerEngine.shared.isFullScreenPresented = true
        } else {
            viewModel.openVideo(video)
        }
    }
    
    private var filteredVideos: [MediaItem] {
        let query = searchCoordinator.searchText
        if query.isEmpty {
            return storage.videoItems
        }
        return storage.videoItems.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.subtitle.localizedCaseInsensitiveContains(query)
        }
    }
    
    // MARK: - 从系统「文件」或云盘导入
    private func handleVideoImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            viewModel.isImporting = true
            Task {
                for url in urls {
                    let isAccessing = url.startAccessingSecurityScopedResource()
                    defer {
                        if isAccessing {
                            url.stopAccessingSecurityScopedResource()
                        }
                    }
                    
                    // 1. 深度检测文件是否真实下载到手机本地（防止未下载的 0 字节网盘云端文件被误导入引发解码失败）
                    let readiness = FileImportService.shared.checkFileReadiness(at: url)
                    guard readiness.isReady else {
                        print("[VideoMainView] 拦截到未下载的网盘云端文件: \(url.lastPathComponent)")
                        await MainActor.run {
                            alertTitle = "视频导入提示"
                            importErrorMessage = readiness.reason
                            isErrorAlertPresented = true
                            viewModel.isImporting = false
                        }
                        return
                    }
                    
                    do {
                        try await InfuseMediaProbe.validatePlayableVideo(at: url)
                        // 2. 将就绪的物理视频安全导入至 App 沙盒 (带流式分块缓冲与 0 内存峰值保护)
                        let (destURL, relPath, sandboxSizeStr) = try FileImportService.shared.copyFileToSandbox(from: url, for: .video)
                        var newItem = await buildMediaItemForLocalVideo(
                            destURL: destURL,
                            relPath: relPath,
                            sandboxSizeStr: sandboxSizeStr,
                            fallbackBadge: "本地片源"
                        )
                        newItem.importFileName = url.lastPathComponent
                        
                        if let target = viewModel.reimportTarget,
                           let idx = storage.videoItems.firstIndex(where: { $0.id == target.id }) {
                            var updated = newItem
                            updated.id = target.id
                            storage.videoItems[idx] = updated
                            storage.saveData()
                            viewModel.reimportTarget = nil
                            NotificationCenter.default.post(name: Notification.Name("videoItemDidUpdate"), object: updated)
                        } else {
                            await storage.importItem(newItem, discardFileIfDeclined: destURL.standardizedFileURL != url.standardizedFileURL)
                        }
                    } catch {
                        print("[VideoMainView] 导入视频失败: \(error)")
                        await MainActor.run {
                            alertTitle = "视频导入提示"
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
            print("[VideoMainView] 文件选择错误: \(error)")
            alertTitle = "视频导入提示"
            importErrorMessage = FileImportService.friendlyErrorMessage(from: error)
            isErrorAlertPresented = true
        }
    }
    
    // MARK: - 从系统「相册」导入
    private func handlePhotosImport(_ items: [PhotosPickerItem]) {
        viewModel.isImporting = true
        Task {
            var importedCount = 0
            var failures: [String] = []
            for (index, item) in items.enumerated() {
                do {
                    // [AUDIT-FIX-S11: 精确区分相册原始资源与当前兼容表示，准确呈现来源角标]
                    guard let exportResult = try await InfusePhotoVideoFile.exportOriginalVideo(from: item) else {
                        throw CocoaError(.fileReadNoSuchFile)
                    }
                    let exportedURL = exportResult.url
                    defer { try? FileManager.default.removeItem(at: exportedURL) }
                    try await InfuseMediaProbe.validatePlayableVideo(at: exportedURL)
                    let (destURL, relPath, sandboxSizeStr) = try FileImportService.shared.copyFileToSandbox(from: exportedURL, for: .video)
                    var newItem = await buildMediaItemForLocalVideo(
                        destURL: destURL,
                        relPath: relPath,
                        sandboxSizeStr: sandboxSizeStr,
                        fallbackBadge: exportResult.isOriginalAsset ? "相册原片" : "相册导入",
                        videoPlaybackRoute: .systemNative
                    )
                    // [END AUDIT-FIX-S11]
                    newItem.importSourceIdentifiers = item.itemIdentifier.map { [$0] }
                    newItem.importFileName = exportedURL.lastPathComponent.replacingOccurrences(
                        of: #"_[0-9a-fA-F]{5}(?=\.[^.]+$)"#, with: "", options: .regularExpression
                    )
                    if await storage.importItem(newItem, discardFileIfDeclined: true) { importedCount += 1 }
                } catch {
                    let failure = "第 \(index + 1) 个视频：\(error.localizedDescription)"
                    print("[VideoMainView] 相册视频导入失败: \(failure)")
                    failures.append(failure)
                }
            }
            await MainActor.run {
                selectedPhotoItems.removeAll()
                viewModel.isImporting = false
                if !failures.isEmpty {
                    alertTitle = "相册导入提示"
                    if importedCount == 0 {
                        importErrorMessage = "未能导入所选视频。请确认照片已下载到本机后重试。\n\n\(failures.prefix(3).joined(separator: "\n"))"
                    } else {
                        importErrorMessage = "已导入 \(importedCount) 个视频，\(failures.count) 个失败。\n\n\(failures.prefix(3).joined(separator: "\n"))"
                    }
                    isErrorAlertPresented = true
                }
            }
        }
    }
    
    // MARK: - Wi-Fi 无线传片已落盘视频入库
    private func importAlreadySavedSandboxVideo(at destURL: URL, sourcePrefix: String) async {
        do { try await InfuseMediaProbe.validatePlayableVideo(at: destURL) }
        catch {
            alertTitle = "视频未入库"
            importErrorMessage = error.localizedDescription
            isErrorAlertPresented = true
            return
        }
        let relPath = "Videos/\(destURL.lastPathComponent)"
        let sizeBytes = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(sizeBytes), countStyle: .file)
        let newItem = await buildMediaItemForLocalVideo(
            destURL: destURL,
            relPath: relPath,
            sandboxSizeStr: sizeStr,
            fallbackBadge: sourcePrefix
        )
        await storage.importItem(newItem)
    }
    
    // MARK: - 扫描 Finder / iTunes 数据线文件共享与外部传入目录
    private func scanSharedDirectories() {
        viewModel.isImporting = true
        Task {
            let count = await InfuseFolderScanner.scanAndImportUnregisteredVideos()
            await MainActor.run {
                viewModel.isImporting = false
                alertTitle = "目录扫描完成"
                if count > 0 {
                    importErrorMessage = "成功扫描并自动入库了 \(count) 部新视频！您现在可以直接点击播放。"
                } else {
                    importErrorMessage = "未发现新的未入库视频文件。\n\n您可以通过电脑 Finder / iTunes「文件共享」将视频拖入 WatchAndRead，或在系统其它 App 中选择「用 WatchAndRead 打开」后再点击扫描。"
                }
                isErrorAlertPresented = true
            }
        }
    }
    
    // MARK: - 公共本地视频规格探测与首帧提取构建器
    private func buildMediaItemForLocalVideo(
        destURL: URL,
        relPath: String,
        sandboxSizeStr: String,
        fallbackBadge: String,
        videoPlaybackRoute: VideoPlaybackRoute? = nil
    ) async -> MediaItem {
        let videoTitle = destURL.deletingPathExtension().lastPathComponent
        let ext = destURL.pathExtension.uppercased()
        
        var durationSecs: Double = 0
        var specsBadge: String = fallbackBadge
        
        if let probedSpecs = await VideoPlayerEngine.probeMediaSpecs(from: destURL) {
            if probedSpecs.durationSeconds > 0 {
                durationSecs = probedSpecs.durationSeconds
            }
            specsBadge = probedSpecs.libraryCardBadge
            print("[VideoModule] 导入后规格识别：\(probedSpecs.width)×\(probedSpecs.height)，\(probedSpecs.nominalFPS)fps，\(probedSpecs.normalizedVideoCodecDisplay)")
        }
        
        if durationSecs <= 0 {
            let asset = AVURLAsset(url: destURL)
            if let durationTime = try? await asset.load(.duration) {
                let s = CMTimeGetSeconds(durationTime)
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
        
        return MediaItem(
            type: .video,
            title: videoTitle,
            subtitle: durationSecs > 0 ? "\(specsBadge) · \(timeStr)" : specsBadge,
            fileFormat: ext.isEmpty ? "VIDEO" : ext,
            fileSizeDescription: sandboxSizeStr,
            progress: 0.0,
            progressDescription: durationSecs > 0 ? "00:00 / \(timeStr)" : "00:00",
            coverSymbol: "film.fill",
            localRelativePath: relPath,
            duration: durationSecs,
            coverImageData: thumbData,
            isStreamMedia: false,
            videoPlaybackRoute: videoPlaybackRoute
        )
    }
    
    private func repairVideoInList(_ video: MediaItem) {
        guard let fileURL = video.resolvedFileURL else { return }
        viewModel.isImporting = true
        Task {
            do {
                // [AUDIT-FIX-S15: 转码修复后重新探测元数据，更新真实格式、时长与角标，避免相册原片标记污染]
                let (fixedURL, newSizeStr) = try await VideoTranscodeService.shared.transcodeToCompatibleFormat(sourceURL: fileURL)
                var updated = video
                let subfolder = "Videos"
                updated.localRelativePath = "\(subfolder)/\(fixedURL.lastPathComponent)"
                updated.fileSizeDescription = newSizeStr
                updated.fileFormat = fixedURL.pathExtension.uppercased()
                updated.videoPlaybackRoute = nil
                
                let newSpecs = await InfuseMediaProbe.probe(url: fixedURL)
                let newDuration = (newSpecs?.durationSeconds ?? 0) > 0 ? (newSpecs?.durationSeconds ?? 0) : video.duration
                updated.duration = newDuration
                let timeStr = String(format: "%02d:%02d", Int(newDuration) / 60, Int(newDuration) % 60)
                updated.subtitle = "已修复编码 · \(timeStr)"
                updated.progressDescription = newDuration > 0 ? "00:00 / \(timeStr)" : "00:00"
                
                if let newThumb = await VideoPlayerEngine.extractThumbnail(from: fixedURL, at: 1.0) {
                    updated.coverImageData = newThumb
                }
                // [END AUDIT-FIX-S15]
                await MainActor.run {
                    if let idx = storage.videoItems.firstIndex(where: { $0.id == video.id }) {
                        storage.videoItems[idx] = updated
                        storage.saveData()
                    }
                    viewModel.isImporting = false
                }
            } catch {
                await MainActor.run {
                    viewModel.isImporting = false
                    alertTitle = "转码修复提示"
                    importErrorMessage = "转码修复失败: \(error.localizedDescription)"
                    isErrorAlertPresented = true
                }
            }
        }
    }
}

// MARK: - 视频两列网格与瀑布流卡片 (VideoGridItemCard)
struct VideoGridItemCard: View {
    let item: MediaItem
    let isAligned: Bool
    let previewModel: VideoMenuPreviewModel?
    let action: () -> Void

    private var cardCornerRadius: CGFloat {
        previewModel == nil ? DSTheme.VideoCard.cornerRadius : DSTheme.VideoCard.previewCornerRadius
    }

    private var thumbnailCornerRadius: CGFloat {
        previewModel == nil ? DSTheme.VideoCard.thumbnailCornerRadius : DSTheme.VideoCard.previewThumbnailCornerRadius
    }

    init(item: MediaItem, isAligned: Bool, previewModel: VideoMenuPreviewModel? = nil,
         action: @escaping () -> Void) {
        self.item = item
        self.isAligned = isAligned
        self.previewModel = previewModel
        self.action = action
    }
    
    private var coverAspectRatio: CGFloat {
        if isAligned {
            return 16.0 / 10.0
        }
        // 不对齐瀑布流：提取真实首帧宽高比，或按 hash 提供多样的电影/画幅比例
        if let uiImage = MediaImageCache.shared.image(for: item.id, data: item.coverImageData) {
            let w = uiImage.size.width
            let h = uiImage.size.height
            if w > 0 && h > 0 {
                let ratio = w / h
                return min(max(ratio, 0.78), 2.1)
            }
        }
        let presets: [CGFloat] = [16.0 / 9.0, 4.0 / 3.0, 1.0, 16.0 / 10.0, 2.1 / 1.0]
        let hash = abs(item.id.hashValue)
        return presets[hash % presets.count]
    }
    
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
            VStack(alignment: .leading, spacing: 6) {
                // 缩略图区域 (严格约束在卡片内部，自适应列宽)
                ZStack(alignment: .bottomTrailing) {
                    ZStack {
                        if let uiImage = MediaImageCache.shared.image(for: item.id, data: item.coverImageData) {
                            Image(uiImage: uiImage)
                                .resizable()
                                .aspectRatio(coverAspectRatio, contentMode: .fill)
                                .frame(maxWidth: .infinity)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: thumbnailCornerRadius, style: .continuous))
                        } else {
                            RoundedRectangle(cornerRadius: thumbnailCornerRadius, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            DSTheme.Colors.videoAccent.opacity(0.75),
                                            Color.black.opacity(0.85)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .aspectRatio(coverAspectRatio, contentMode: .fit)
                                .frame(maxWidth: .infinity)
                        
                            Image(systemName: item.coverSymbol)
                                .font(.system(size: 26))
                                .foregroundStyle(.white.opacity(0.75))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .overlay {
                        // VIDEO-MENU-PREVIEW-V3: The player receives the thumbnail's exact bounds,
                        // independent of its native view's intrinsic size or the movie dimensions.
                        if let previewModel {
                            GeometryReader { geometry in
                                VideoMenuPreview(video: item, model: previewModel)
                                    .frame(width: geometry.size.width, height: geometry.size.height)
                                    .clipShape(RoundedRectangle(cornerRadius: thumbnailCornerRadius, style: .continuous))
                            }
                            .clipped()
                            .allowsHitTesting(false)
                        }
                    }
                    
                    // 居中半透明播放浮标
                    if previewModel == nil {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.white.opacity(0.92))
                            .shadow(color: Color.black.opacity(0.4), radius: 4, x: 0, y: 2)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    
                    // 左上角格式胶囊徽标
                    VStack {
                        HStack {
                            HStack(spacing: 3) {
                                if item.isStreamMedia {
                                    Image(systemName: "antenna.radiowaves.left.and.right")
                                        .font(.system(size: 7.5, weight: .bold))
                                }
                                Text(item.fileFormat)
                                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.55), in: Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 0.5))
                            
                            Spacer()
                        }
                        Spacer()
                    }
                    .padding(5)
                    
                    // VIDEO-MENU-PREVIEW-V5: Show the time badge only on regular library cards.
                    if previewModel == nil {
                        Text(item.progressDescription)
                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.65), in: Capsule())
                            .padding(5)
                    }
                }
                
                // 底部文字与信息区
                VStack(alignment: .leading, spacing: 3) {
                    if isAligned {
                        Text(item.title)
                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                            .foregroundStyle(DSTheme.Colors.primaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(height: 36, alignment: .topLeading)
                    } else {
                        Text(item.title)
                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                            .foregroundStyle(DSTheme.Colors.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                        
                        if !item.subtitle.isEmpty {
                            Text(item.subtitle)
                                .font(.system(size: 10.5, design: .rounded))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                                .lineLimit(1)
                        }
                    }
                    
                    HStack(spacing: 4) {
                        if item.isStreamMedia {
                            Text(item.bookmarkData != nil ? "网盘秒开" : "流媒体")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(DSTheme.Colors.videoAccent)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1.5)
                                .background(DSTheme.Colors.videoAccent.opacity(0.15), in: Capsule())
                        }
                        
                        Spacer(minLength: 4)
                        
                        Text(item.fileSizeDescription)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(DSTheme.Colors.tertiaryText)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 2)
            }
            .padding(DSTheme.VideoCard.contentInset)
            .frame(maxWidth: .infinity)
            .liquidGlass(cornerRadius: cardCornerRadius)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 兼容旧版调用
struct VideoItemCard: View {
    let item: MediaItem
    let action: () -> Void
    
    var body: some View {
        VideoGridItemCard(item: item, isAligned: true, action: action)
    }
}

// MARK: - 沉浸式液态玻璃手势视频播放器 (VideoPlayerSheetView)
public struct VideoPlayerSheetView: View {
    @Environment(\.phoneLayout) private var phoneLayout // [IPHONE-LAYOUT-V4]
    private enum VideoControlSubOption: String, Identifiable, Equatable {
        case playbackRate = "倍速调节"
        case audioTrack = "音轨切换"
        case subtitleTrack = "字幕轨道"
        
        var id: String { rawValue }
        
        var iconName: String {
            switch self {
            case .playbackRate: return "gauge.with.needle"
            case .audioTrack: return "speaker.wave.2.bubble.fill"
            case .subtitleTrack: return "captions.bubble.fill"
            }
        }
    }
    
    private enum PanGestureAxisMode {
        case undecided
        case horizontalProgress
        case verticalBrightness
        case verticalVolume
    }
    
    @State private var currentVideo: MediaItem
    @Environment(\.dismiss) private var dismiss
    @Bindable private var engine = VideoPlayerEngine.shared
    @ObservedObject private var orientationManager = AppOrientationManager.shared
    
    public init(video: MediaItem) {
        _currentVideo = State(initialValue: video)
    }
    
    @State private var showControls: Bool = false
    @State private var activeSubOption: VideoControlSubOption? = nil
    @State private var showDecodeInspector: Bool = false
    @State private var isSubtitleImporterPresented: Bool = false
    @State private var autoHideTask: Task<Void, Never>?
    @State private var isDraggingScrubber: Bool = false
    @State private var draggedProgress: Double = 0.0
    @State private var isTranscoding: Bool = false
    @State private var transcodeError: String? = nil
    @State private var activePanMode: PanGestureAxisMode = .undecided
    @State private var lastPanTranslation: CGPoint = .zero
    @State private var panStartProgressSeconds: Double = 0.0
    
    /// 当前是否打开了控制栏的任何子选项（倍速/解码内核/音轨/字幕面板、实时解码监控浮层、外挂字幕文件选择器或正在拖拽进度条）
    private var isAnyControlSubOptionOpen: Bool {
        activeSubOption != nil || showDecodeInspector || isSubtitleImporterPresented || isDraggingScrubber
    }
    
    public var body: some View {
        GeometryReader { screenGeo in
            let portraitW = min(screenGeo.size.width, screenGeo.size.height)
            let portraitH = max(screenGeo.size.width, screenGeo.size.height)
            let isLandscape = orientationManager.isLandscape
            let contentW = isLandscape ? portraitH : portraitW
            let contentH = isLandscape ? portraitW : portraitH
            let containerSize = CGSize(width: contentW, height: contentH)
            // [IPHONE-LAYOUT-V4] 横屏是内部旋转：竖屏顶部开孔会转到左右侧，需按它预留横向空间。
            let topControlPadding: CGFloat = isLandscape ? 18 : phoneLayout.videoTopInset
            let bottomControlPadding: CGFloat = isLandscape ? 18 : phoneLayout.videoBottomInset
            let horizontalControlPadding: CGFloat = isLandscape ? phoneLayout.landscapeControlInset : phoneLayout.contentInset
            
            let videoAspect: CGFloat = {
                if let specs = engine.mediaSpecs, specs.displayAspectRatio > 0 {
                    return specs.displayAspectRatio
                }
                return 16.0 / 9.0
            }()
            let landVideoW: CGFloat = engine.aspectRatio == .fill ? portraitH : min(portraitH, portraitW * videoAspect)
            let landVideoH: CGFloat = engine.aspectRatio == .fill ? portraitW : min(portraitW, portraitH / max(videoAspect, 0.1))
            let portVideoW: CGFloat = engine.aspectRatio == .fill ? portraitW : min(portraitW, portraitH * videoAspect)
            let portVideoH: CGFloat = engine.aspectRatio == .fill ? portraitH : min(portraitH, portraitW / max(videoAspect, 0.1))
            let portraitScaleX = portVideoW / max(landVideoW, 1)
            let portraitScaleY = portVideoH / max(landVideoH, 1)
            
            ZStack {
                Color.black.ignoresSafeArea()
                
                // 1. 软硬协同视频与字幕渲染层：
                // 采用固定画布尺寸 + 纯 GPU 矩阵缩放与旋转 (scaleEffect + rotationEffect)，
                // 避免底层 CAMetalLayer / AVSampleBufferDisplayLayer 在横竖屏切换首帧突变尺寸，实现丝滑的旋转缩放过渡。
                #if canImport(UIKit)
                VideoSurfaceView(player: engine.avPlayer, gravity: engine.aspectRatio.gravity, isPiPMode: false, slot: .fullScreen)
                    .id(engine.playerToken)
                    .frame(width: landVideoW, height: landVideoH)
                    .scaleEffect(
                        x: isLandscape ? 1.0 : portraitScaleX,
                        y: isLandscape ? 1.0 : portraitScaleY
                    )
                    .rotationEffect(.degrees(isLandscape ? orientationManager.landscapeAngle : 0))
                    .position(x: screenGeo.size.width / 2, y: screenGeo.size.height / 2)
                    .animation(.spring(response: 0.42, dampingFraction: 0.88), value: isLandscape)
                    .animation(.spring(response: 0.42, dampingFraction: 0.88), value: orientationManager.landscapeAngle)
                    .animation(.spring(response: 0.32, dampingFraction: 0.86), value: engine.aspectRatio)
                #else
                Color.black.ignoresSafeArea()
                #endif
                
                // 2. 交互手势层、HUD 与悬浮控制栏容器
                ZStack {
                    // 2.1 全屏幕手势交互层 (原生 UIKit 解耦手势层，彻底消除 SwiftUI 手势冲突与失灵)
                    #if canImport(UIKit)
                    VideoGestureControllerView(
                        onSingleTap: {
                            guard !engine.isFastForwarding else { return }
                            handleSingleTapOnVideoSurface()
                        },
                        onDoubleTap: { location, size in
                            guard !engine.isFastForwarding else { return }
                            handleDoubleTap(location: location, size: size)
                        },
                        onLongPressChanged: { isPressing in
                            if isPressing {
                                if !engine.isFastForwarding && engine.isPlaying {
                                    engine.startFastForward(rate: 2.0)
                                }
                            } else {
                                if engine.isFastForwarding {
                                    engine.stopFastForward()
                                }
                            }
                        },
                        onPanChanged: { translation, startLocation, size in
                            handleDragChanged(translation: translation, startLocation: startLocation, size: size)
                        },
                        onPanEnded: { _, _ in
                            handleDragEnded()
                        }
                    )
                    .ignoresSafeArea()
                    #else
                    GeometryReader { _ in
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture {
                                handleSingleTapOnVideoSurface()
                            }
                    }
                    .ignoresSafeArea()
                    #endif
                
                // 3. 手势悬浮 HUD (亮度 / 音量 / 进度拖拽 / 2.0x 倍速指示器，纯展示不拦截点击)
                GestureHUDOverlay(
                    containerSize: containerSize,
                    isLandscape: isLandscape
                )
                .allowsHitTesting(false)
                
                // 3.0 流媒体/视频缓冲加载指示器 (动效波浪线 + 实时网速，纯净悬浮无背景)
                if engine.isBuffering && engine.errorMessage == nil {
                    VStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(Color.white)
                            .symbolEffect(.variableColor.iterative.reversing)
                            .shadow(color: Color.white.opacity(0.6), radius: 8, x: 0, y: 2)
                        
                        VStack(spacing: 3) {
                            Text("正在解码缓冲...")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.8), radius: 4, x: 0, y: 1)
                            
                            Text(engine.networkSpeedText)
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.white)
                                .shadow(color: .black.opacity(0.8), radius: 4, x: 0, y: 1)
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    .animation(.easeInOut(duration: 0.25), value: engine.isBuffering)
                    .allowsHitTesting(false)
                }
                
                // 3.05 Infuse 实时解码器与技术规格诊断浮层
                if showDecodeInspector && engine.errorMessage == nil {
                    InfuseDecodeInspectorOverlay(
                        engine: engine,
                        onClose: {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                showDecodeInspector = false
                            }
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .zIndex(15)
                }
                
                // 3.1 视频播放异常提示浮层 (统一按钮尺寸、圆角与对称网格排版)
                if let errorMsg = engine.errorMessage {
                    let isMissingOrZeroByte = errorMsg.contains("0 字节") || errorMsg.contains("不存在") || errorMsg.contains("已被清理") || errorMsg.contains("未找到")
                    
                    VStack(spacing: 18) {
                        ZStack {
                            Circle()
                                .fill(DSTheme.Colors.warning.opacity(0.16))
                                .frame(width: 68, height: 68)
                            Image(systemName: isMissingOrZeroByte ? "externaldrive.badge.xmark" : "exclamationmark.triangle.fill")
                                .font(.system(size: 32, weight: .bold))
                                .foregroundStyle(DSTheme.Colors.warning)
                        }
                        
                        VStack(spacing: 6) {
                            Text(isMissingOrZeroByte ? "视频源文件不可用" : "视频解码遇到问题")
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            
                            Text(errorMsg)
                                .font(.system(size: 13.5, design: .rounded))
                                .foregroundStyle(.white.opacity(0.8))
                                .multilineTextAlignment(.center)
                                .lineSpacing(3)
                        }
                        
                        if let tErr = transcodeError {
                            Text("修复提示: \(tErr)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(DSTheme.Colors.warning)
                                .multilineTextAlignment(.center)
                        }
                        
                        VStack(spacing: 10) {
                            if isMissingOrZeroByte {
                                // 1. 主操作：重新关联片源（全宽 46pt）
                                Button(action: {
                                    exitFullScreenPlayer()
                                    NotificationCenter.default.post(name: .requestVideoReimport, object: currentVideo)
                                }) {
                                    HStack(spacing: 8) {
                                        Image(systemName: "arrow.triangle.2.circlepath")
                                            .font(.system(size: 14, weight: .bold))
                                        Text("重新关联片源")
                                            .font(.system(size: 14, weight: .bold, design: .rounded))
                                    }
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                                    .nativeVideoControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.VideoControls.recoveryRadius, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                
                                // 2. 次操作：返回影库（全宽 46pt 液态玻璃）
                                Button(action: {
                                    exitFullScreenPlayer()
                                }) {
                                    HStack(spacing: 8) {
                                        Image(systemName: "chevron.left")
                                            .font(.system(size: 13, weight: .bold))
                                        Text("返回影库")
                                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                                    }
                                    .foregroundStyle(.white.opacity(0.9))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                                    .nativeVideoControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.VideoControls.recoveryRadius, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            } else {
                                // 1. 主操作：尝试系统无损导出（全宽 46pt 强调按钮）
                                Button(action: {
                                    startRepairTranscode()
                                }) {
                                    HStack(spacing: 8) {
                                        if isTranscoding {
                                            ProgressView()
                                                .tint(.white)
                                                .scaleEffect(0.85)
                                        } else {
                                            Image(systemName: "wand.and.stars")
                                                .font(.system(size: 14, weight: .bold))
                                        }
                                        Text(isTranscoding ? "正在系统无损导出..." : "尝试系统无损导出")
                                            .font(.system(size: 14, weight: .bold, design: .rounded))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                                    .nativeVideoControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.VideoControls.recoveryRadius, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .disabled(isTranscoding)
                                
                                // APPLE-PLAYER-V1: 原生重试与重新关联，保留按钮布局。
                                HStack(spacing: 10) {
                                    Button(action: {
                                        engine.loadVideo(currentVideo)
                                    }) {
                                        HStack(spacing: 6) {
                                            Image(systemName: "memorychip.fill")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(Color.white)
                                            Text("重新尝试播放")
                                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                                .lineLimit(1)
                                                .minimumScaleFactor(0.85)
                                        }
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 46)
                                        .nativeVideoControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.VideoControls.recoveryRadius, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    
                                    Button(action: {
                                        exitFullScreenPlayer()
                                        NotificationCenter.default.post(name: .requestVideoReimport, object: currentVideo)
                                    }) {
                                        HStack(spacing: 6) {
                                            Image(systemName: "arrow.triangle.2.circlepath")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(Color.white)
                                            Text("重新关联片源")
                                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                                .lineLimit(1)
                                                .minimumScaleFactor(0.85)
                                        }
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 46)
                                        .nativeVideoControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.VideoControls.recoveryRadius, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                                
                                // 3. 底部次级按钮：返回影库（全宽 44pt）
                                Button(action: {
                                    exitFullScreenPlayer()
                                }) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "chevron.left")
                                            .font(.system(size: 12, weight: .bold))
                                        Text("返回影库")
                                            .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                                    }
                                    .foregroundStyle(.white.opacity(0.78))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .nativeVideoControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.VideoControls.recoveryRadius, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 380)
                    .liquidGlass(cornerRadius: 24)
                    .padding(.horizontal, 24)
                }
                
                // 4. 无矩形背景悬浮液态玻璃控制顶栏、正中播放按钮与一屏全显底栏
                if showControls && !engine.isLocked {
                    ZStack {
                        // 画面正中间：播放 / 暂停 / 重播 三态按钮（视频播放完后显示重播图标，点击从头开始播放）
                        if activeSubOption == nil && !showDecodeInspector && engine.errorMessage == nil && !engine.isBuffering {
                            Button(action: {
                                engine.togglePlayPause()
                                resetAutoHideTimerIfNoSubOptionOpen()
                            }) {
                                Image(systemName: engine.playButtonState.iconName)
                                    .font(.system(size: 24, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 58, height: 58)
                                    .nativeVideoControlGlass(in: Circle())
                            }
                            .buttonStyle(.plain)
                            .transition(.opacity.combined(with: .scale(scale: 0.92)))
                        }
                        
                        VStack(spacing: 0) {
                            // 顶栏：取消外层矩形背景框，各独立圆形液态玻璃按钮与文字直接悬浮
                            HStack(spacing: 12) {
                                Button(action: {
                                    exitFullScreenPlayer()
                                }) {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 38, height: 38)
                                        .nativeVideoControlGlass(in: Circle())
                                }
                                .buttonStyle(.plain)
                                
                                Button(action: {
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                        showDecodeInspector.toggle()
                                    }
                                }) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(currentVideo.title)
                                            .font(.system(size: 15, weight: .bold, design: .rounded))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .shadow(color: .black.opacity(0.85), radius: 4, x: 0, y: 1)
                                        HStack(spacing: 4) {
                                            Image(systemName: engine.isUsingHardwareDecode ? "bolt.horizontal.circle.fill" : "memorychip.fill")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(Color.white)
                                            Text(engine.topBarDecodeSummary)
                                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                                .foregroundStyle(.white.opacity(0.88))
                                                .lineLimit(1)
                                        }
                                        .shadow(color: .black.opacity(0.85), radius: 4, x: 0, y: 1)
                                    }
                                    .padding(.horizontal, DSTheme.VideoControls.titleInset)
                                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: DSTheme.VideoControls.headerHeight, maxHeight: DSTheme.VideoControls.headerHeight, alignment: .leading)
                                    .clipped()
                                    .nativeVideoControlGlass(in: Capsule())
                                }
                                .buttonStyle(.plain)
                                
                                // 实时解码器诊断浮层按钮
                                Button(action: {
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                        showDecodeInspector.toggle()
                                    }
                                }) {
                                    Image(systemName: "waveform.path.ecg")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(showDecodeInspector ? .white : Color.white)
                                        .frame(width: 38, height: 38)
                                        .nativeVideoControlGlass(in: Circle())
                                }
                                .buttonStyle(.plain)
                                
                                // 画中画 (PiP) 切换按钮
                                Button(action: {
                                    enterPiPMode()
                                }) {
                                    Image(systemName: "pip.enter")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(Color.white)
                                        .frame(width: 38, height: 38)
                                        .nativeVideoControlGlass(in: Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, horizontalControlPadding)
                            .padding(.top, topControlPadding)
                            
                            Spacer()
                            
                            // 底部控制栏上方的子选项展开面板
                            if let subOption = activeSubOption {
                                controlSubOptionPanel(for: subOption)
                                    .padding(.horizontal, horizontalControlPadding)
                                    .padding(.bottom, 10)
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                            
                            // 底栏：取消外层矩形背景框，纯白高对比时间轴与 5 等分液态玻璃功能按钮直接悬浮展示
                            VStack(spacing: 12) {
                                // 第一行：精准时间轴与纯白进度条
                                HStack(spacing: 10) {
                                    Text(isDraggingScrubber ? engine.formatTime(draggedProgress * engine.duration) : engine.currentTimeString)
                                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.white)
                                        .shadow(color: .black.opacity(0.85), radius: 3, x: 0, y: 1)
                                        .frame(minWidth: 44, alignment: .leading)
                                    
                                    whiteVideoProgressScrubber
                                    
                                    Text(engine.durationString)
                                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.92))
                                        .shadow(color: .black.opacity(0.85), radius: 3, x: 0, y: 1)
                                        .frame(minWidth: 44, alignment: .trailing)
                                }
                                
                                // 第二行：5 等分一屏全显液态玻璃功能矩阵（倍速 / 音轨 / 字幕 / 比例 / 旋转）
                                HStack(spacing: phoneLayout.videoTileGap) {
                                    // 1. 倍速
                                    subOptionDockTile(
                                        option: .playbackRate,
                                        icon: "gauge.with.needle",
                                        label: formatCompactRate(engine.playbackRate)
                                    )
                                    
                                    // 3. 音轨
                                    subOptionDockTile(
                                        option: .audioTrack,
                                        icon: "speaker.wave.2.fill",
                                        label: engine.availableAudioTracks.count > 1 ? "音轨·\(engine.availableAudioTracks.count)" : "音轨"
                                    )
                                    
                                    // 4. 字幕
                                    subOptionDockTile(
                                        option: .subtitleTrack,
                                        icon: "captions.bubble.fill",
                                        label: engine.availableSubtitleTracks.isEmpty ? "字幕" : "字幕·\(engine.availableSubtitleTracks.count)"
                                    )
                                    
                                    // 5. 画面比例 (适应 / 填充)
                                    actionDockTile(
                                        icon: engine.aspectRatio == .fit ? "aspectratio" : "arrow.up.left.and.down.right.magnifyingglass",
                                        label: engine.aspectRatio.rawValue,
                                        isHighlighted: engine.aspectRatio == .fill
                                    ) {
                                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                            engine.aspectRatio = engine.aspectRatio == .fit ? .fill : .fit
                                        }
                                        resetAutoHideTimerIfNoSubOptionOpen()
                                    }
                                    
                                    // 6. 横竖屏切换
                                    actionDockTile(
                                        icon: orientationManager.isLandscape ? "iphone" : "iphone.landscape",
                                        label: orientationManager.isLandscape ? "竖屏" : "横屏",
                                        isHighlighted: orientationManager.isLandscape
                                    ) {
                                        withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                                            orientationManager.toggleVideoOrientation()
                                        }
                                        resetAutoHideTimerIfNoSubOptionOpen()
                                    }
                                }
                            }
                            .padding(.horizontal, horizontalControlPadding)
                            .padding(.bottom, bottomControlPadding)
                        }
                    }
                    .transition(.opacity)
                }
                }
                .frame(width: contentW, height: contentH)
                // VIDEO-LANDSCAPE-STATUS-V1: Rotate information with the video canvas.
                // Overlay keeps the existing buttons, title, and video frames unchanged.
                .overlay(alignment: .top) {
                    #if canImport(UIKit)
                    if isLandscape && showControls && !engine.isLocked {
                        VideoLandscapeStatusBar()
                            .padding(.horizontal, horizontalControlPadding)
                            .padding(.top, DSTheme.VideoControls.statusTopInset)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                    #endif
                }
                .rotationEffect(.degrees(isLandscape ? orientationManager.landscapeAngle : 0))
                .position(x: screenGeo.size.width / 2, y: screenGeo.size.height / 2)
                .animation(.spring(response: 0.42, dampingFraction: 0.88), value: isLandscape)
                .animation(.spring(response: 0.42, dampingFraction: 0.88), value: orientationManager.landscapeAngle)
            }
            .fileImporter(
                isPresented: $isSubtitleImporterPresented,
                allowedContentTypes: [
                    .plainText,
                    UTType(filenameExtension: "srt") ?? .plainText,
                    UTType(filenameExtension: "vtt") ?? .plainText
                ],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let firstURL = urls.first {
                    engine.loadExternalSubtitle(from: firstURL)
                }
            }
            .onChange(of: isAnyControlSubOptionOpen) { wasOpen, isNowOpen in
                if isNowOpen {
                    // 当用户打开了控制栏的某个子选项时，立即取消自动隐藏定时器，绝不自动进入沉浸模式
                    autoHideTask?.cancel()
                    autoHideTask = nil
                } else if wasOpen && !isNowOpen && showControls {
                    // 当用户关闭控制栏的子选项后，5s 后自动进入沉浸播放模式
                    resetAutoHideTimer(delaySeconds: 5.0)
                }
            }
            .onChange(of: engine.isPlaybackEnded) { _, isEnded in
                if isEnded {
                    // 视频播放完毕时，自动取消隐藏计时并呼出画面正中央的「重播」按钮
                    autoHideTask?.cancel()
                    autoHideTask = nil
                    withAnimation(.easeInOut(duration: 0.22)) {
                        showControls = true
                    }
                }
            }
            .onAppear {
                orientationManager.allowVideoRotations()
                if engine.currentVideo?.id != currentVideo.id {
                    engine.loadVideo(currentVideo)
                }
            }
            .onDisappear {
                autoHideTask?.cancel()
                orientationManager.lockPortrait()
                if !engine.isPiPActive && !engine.isFullScreenPresented {
                    engine.cleanup()
                }
            }
        }
        .ignoresSafeArea()
        // The actual window remains portrait; never leave its status bar at the island in landscape.
        .statusBarHidden(orientationManager.isLandscape)
    }
    
    /// 保留系统原生 Slider（完整保留进度节点按钮点击时的原生 iOS 液态玻璃膨胀折射效果），同时将已播放与未播放进度条轨道改为高对比度纯白样式
    private var whiteVideoProgressScrubber: some View {
        let currentProgress = min(max(isDraggingScrubber ? draggedProgress : engine.progress, 0.0), 1.0)
        return Slider(
            value: Binding(
                get: { isDraggingScrubber ? draggedProgress : engine.progress },
                set: { val in
                    isDraggingScrubber = true
                    draggedProgress = val
                }
            ),
            in: 0...1.0
        ) { editing in
            if editing {
                isDraggingScrubber = true
                AdaptiveHighRefreshManager.shared.beginInteraction("video_scrubber")
            } else {
                engine.seek(to: draggedProgress)
                isDraggingScrubber = false
                AdaptiveHighRefreshManager.shared.endInteraction("video_scrubber", tailDuration: 0.45)
            }
        }
        .tint(.white)
        .background(
            NativeSliderWhiteTrackConfigurator(progress: currentProgress)
                .allowsHitTesting(false)
        )
    }
    
    /// 安全退出全屏播放器：
    /// - 由于根窗口始终锁定在竖屏，仅播放器容器内部旋转，因此退出时无需触发系统级 UIWindow 旋转，彻底消除「黑框从横屏转换成竖屏」的残影。
    private func exitFullScreenPlayer() {
        AdaptiveHighRefreshManager.shared.boost(duration: 0.7)
        autoHideTask?.cancel()
        autoHideTask = nil
        engine.pause()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            orientationManager.lockPortrait()
            engine.isFullScreenPresented = false
        }
    }
    
    /// 安全进入画中画模式：
    /// - 根窗口保持竖屏，无感切换至画中画小窗，且底层播放器图层由 PiP 容器唯一接管。
    private func enterPiPMode() {
        AdaptiveHighRefreshManager.shared.boost(duration: 0.7)
        autoHideTask?.cancel()
        autoHideTask = nil
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            orientationManager.lockPortrait()
            engine.startPiP()
        }
    }
    
    // MARK: - 底部控制栏一屏全显液态玻璃功能按钮与子选项面板
    private func formatCompactRate(_ rate: Float) -> String {
        if abs(rate - 1.0) < 0.01 { return "1.0x" }
        if abs(rate - 0.5) < 0.01 { return "0.5x" }
        if abs(rate - 1.5) < 0.01 { return "1.5x" }
        if abs(rate - 2.0) < 0.01 { return "2.0x" }
        return String(format: "%.2fx", rate)
    }
    
    private func compactDecodeModeTitle(_ mode: InfuseDecodeMode) -> String {
        switch mode {
        case .systemNative: return "Apple 原生"
        }
    }
    
    @ViewBuilder
    private func subOptionDockTile(option: VideoControlSubOption, icon: String, label: String) -> some View {
        let isSelected = activeSubOption == option
        Button {
            AdaptiveHighRefreshManager.shared.boost(duration: 0.55)
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                if activeSubOption == option {
                    activeSubOption = nil
                } else {
                    activeSubOption = option
                }
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.8))
                Text(label)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.95))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .frame(height: phoneLayout.videoTileHeight)
            .nativeVideoControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.VideoControls.tileRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }
    
    @ViewBuilder
    private func actionDockTile(icon: String, label: String, isHighlighted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isHighlighted ? .white : .white.opacity(0.8))
                Text(label)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(isHighlighted ? .white : .white.opacity(0.95))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .frame(height: phoneLayout.videoTileHeight)
            .nativeVideoControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.VideoControls.tileRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }
    
    @ViewBuilder
    private func controlSubOptionPanel(for option: VideoControlSubOption) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // 子选项面板顶部栏（无多余提示文案）
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: option.iconName)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.white)
                    Text(option.rawValue)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
                
                Spacer()
                
                Button {
                    closeSubOption()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: DSTheme.VideoControls.compactActionFont, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: DSTheme.VideoControls.compactActionSide, height: DSTheme.VideoControls.compactActionSide)
                        .nativeVideoControlGlass(in: Circle())
                }
                .buttonStyle(.plain)
            }
            
            Divider().overlay(Color.white.opacity(0.12))
            
            switch option {
            case .playbackRate:
                HStack(spacing: 8) {
                    ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                        let isCurrent = abs(engine.playbackRate - Float(rate)) < 0.01
                        Button {
                            engine.setRate(Float(rate))
                            closeSubOption()
                        } label: {
                            Text("\(String(format: "%.2f", rate))x")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(isCurrent ? .white : .white.opacity(0.8))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .nativeVideoControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.VideoControls.optionRadius, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                
            case .audioTrack:
                if engine.availableAudioTracks.isEmpty {
                    HStack {
                        Image(systemName: "speaker.wave.2.fill")
                            .foregroundStyle(Color.white)
                        Text("当前使用默认主音轨 (\(engine.mediaSpecs?.primaryAudioSummary ?? "立体声"))")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.white)
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 6) {
                            ForEach(engine.availableAudioTracks) { track in
                                Button {
                                    engine.selectAudioTrack(track.id)
                                    closeSubOption()
                                } label: {
                                    HStack {
                                        Text(track.displayTitle)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(.white)
                                        Spacer()
                                        if track.isSelected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(Color.white)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .nativeVideoControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.VideoControls.trackRadius, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 150)
                }
                
            case .subtitleTrack:
                VStack(spacing: 8) {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 6) {
                            let isSubOff = !engine.isSubtitlesEnabled || engine.selectedSubtitleID == nil
                            Button {
                                engine.selectSubtitleTrack(nil)
                                closeSubOption()
                            } label: {
                                HStack {
                                    Text("关闭字幕")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                    Spacer()
                                    if isSubOff {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.white)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .nativeVideoControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.VideoControls.trackRadius, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            
                            ForEach(engine.availableSubtitleTracks) { sub in
                                Button {
                                    engine.selectSubtitleTrack(sub.id)
                                    closeSubOption()
                                } label: {
                                    HStack {
                                        Text(sub.displayTitle)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(.white)
                                        Spacer()
                                        if sub.isSelected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(Color.white)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .nativeVideoControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.VideoControls.trackRadius, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 130)
                    
                    Button {
                        activeSubOption = nil
                        isSubtitleImporterPresented = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.badge.plus")
                            Text("加载本地外挂字幕 (.srt / .ass / .ssa / .vtt)...")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .nativeVideoControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.VideoControls.optionRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
    }
    
    private func closeSubOption() {
        AdaptiveHighRefreshManager.shared.boost(duration: 0.5)
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            activeSubOption = nil
        }
    }
    
    // MARK: - 手势识别与 HUD 处理
    private func handleDragChanged(translation: CGPoint, startLocation: CGPoint, size: CGSize) {
        if activePanMode == .undecided {
            guard hypot(translation.x, translation.y) > 4 else { return }
            AdaptiveHighRefreshManager.shared.beginInteraction("video_pan_gesture")
            if abs(translation.x) > abs(translation.y) {
                activePanMode = .horizontalProgress
                panStartProgressSeconds = engine.currentTime
                engine.isAdjustingProgress = true
            } else if startLocation.x < size.width * 0.5 {
                activePanMode = .verticalBrightness
                #if canImport(UIKit)
                engine.brightnessLevel = Double(UIScreen.main.brightness)
                #endif
                engine.isAdjustingBrightness = true
            } else {
                activePanMode = .verticalVolume
                engine.isAdjustingVolume = true
            }
            lastPanTranslation = .zero
        }
        
        let stepDeltaY = Double(translation.y - lastPanTranslation.y)
        lastPanTranslation = translation
        
        switch activePanMode {
        case .horizontalProgress:
            // 水平滑动：基于起始时间点做线性映射，消除播放推进引起的跳变
            let effectiveWidth = max(Double(size.width), 1.0)
            let maxScrubSpan = min(max(engine.duration, 60.0), 120.0)
            let deltaSeconds = Double(translation.x) / effectiveWidth * maxScrubSpan
            engine.progressDeltaSeconds = deltaSeconds
            engine.targetProgressSeconds = min(max(panStartProgressSeconds + deltaSeconds, 0.0), engine.duration)
            
        case .verticalBrightness:
            // 垂直滑动（左半屏亮度）：采用逐帧增量 deltaY，约 210pt 行程覆盖 0%~100%，1:1 绝对跟手且反向滑动零死区
            let fullRangeSpan = min(max(Double(size.height) * 0.40, 180.0), 240.0)
            let delta = -stepDeltaY / fullRangeSpan
            let newBrightness = min(max(engine.brightnessLevel + delta, 0.0), 1.0)
            engine.brightnessLevel = newBrightness
            #if canImport(UIKit)
            UIScreen.main.brightness = CGFloat(newBrightness)
            #endif
            
        case .verticalVolume:
            // 垂直滑动（右半屏音量）：采用逐帧增量 deltaY，约 210pt 行程覆盖 0%~100%，1:1 绝对跟手且反向滑动零死区
            let fullRangeSpan = min(max(Double(size.height) * 0.40, 180.0), 240.0)
            let delta = -stepDeltaY / fullRangeSpan
            let newVolume = min(max(engine.volumeLevel + delta, 0.0), 1.0)
            engine.setVolume(newVolume)
            
        case .undecided:
            break
        }
    }
    
    private func handleDragEnded() {
        AdaptiveHighRefreshManager.shared.endInteraction("video_pan_gesture", tailDuration: 0.4)
        if engine.isAdjustingProgress {
            engine.seek(toSeconds: engine.targetProgressSeconds)
            engine.isAdjustingProgress = false
        }
        engine.isAdjustingBrightness = false
        engine.isAdjustingVolume = false
        activePanMode = .undecided
        lastPanTranslation = .zero
    }
    
    private func handleDoubleTap(location: CGPoint, size: CGSize) {
        if location.x < size.width * 0.35 {
            engine.skip(seconds: -10)
        } else if location.x > size.width * 0.65 {
            engine.skip(seconds: 10)
        } else {
            engine.togglePlayPause()
        }
        resetAutoHideTimerIfNoSubOptionOpen()
    }
    
    /// 用户单击视频画面：
    /// - 若当前处于控制栏开启状态（不论是否打开了子选项），单击画面立即手动触发进入沉浸播放模式；
    /// - 若当前仅打开了解码监控浮层，单击关闭浮层并保持沉浸播放模式；
    /// - 若当前处于沉浸播放模式，单击唤醒控制栏，并在无子选项打开的情况下 5s 后自动进入沉浸模式。
    private func handleSingleTapOnVideoSurface() {
        AdaptiveHighRefreshManager.shared.boost(duration: 0.45)
        if showControls || showDecodeInspector || activeSubOption != nil {
            enterImmersiveModeImmediately()
        } else {
            withAnimation(.easeInOut(duration: 0.22)) {
                showControls = true
            }
            resetAutoHideTimer(delaySeconds: 5.0)
        }
    }
    
    /// 手动立即进入沉浸播放模式
    private func enterImmersiveModeImmediately() {
        AdaptiveHighRefreshManager.shared.boost(duration: 0.45)
        autoHideTask?.cancel()
        autoHideTask = nil
        withAnimation(.easeInOut(duration: 0.24)) {
            activeSubOption = nil
            showDecodeInspector = false
            showControls = false
        }
    }
    
    /// 仅当没有打开任何控制栏子选项时重置 5s 自动沉浸计时器
    private func resetAutoHideTimerIfNoSubOptionOpen() {
        guard showControls, !isAnyControlSubOptionOpen else {
            autoHideTask?.cancel()
            autoHideTask = nil
            return
        }
        resetAutoHideTimer(delaySeconds: 5.0)
    }
    
    /// 启动指定秒数（默认 5s）后自动隐藏控制栏进入沉浸播放模式
    private func resetAutoHideTimer(delaySeconds: Double = 5.0) {
        autoHideTask?.cancel()
        guard !isAnyControlSubOptionOpen else {
            autoHideTask = nil
            return
        }
        let nanoseconds = UInt64(max(delaySeconds, 1.0) * 1_000_000_000)
        autoHideTask = Task {
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                // 二次校验：若等待期间用户打开了任何子选项，则不进入沉浸模式
                guard !self.isAnyControlSubOptionOpen else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    self.showControls = false
                }
            }
        }
    }
    
    private func startRepairTranscode() {
        guard let fileURL = currentVideo.resolvedFileURL else { return }
        isTranscoding = true
        transcodeError = nil
        Task {
            do {
                let (fixedURL, newSizeStr) = try await VideoTranscodeService.shared.transcodeToCompatibleFormat(sourceURL: fileURL)
                var updated = currentVideo
                let subfolder = "Videos"
                updated.localRelativePath = "\(subfolder)/\(fixedURL.lastPathComponent)"
                updated.fileSizeDescription = newSizeStr
                updated.fileFormat = "MP4"
                updated.videoPlaybackRoute = .systemNative
                if let specs = await VideoPlayerEngine.probeMediaSpecs(from: fixedURL) {
                    updated.duration = specs.durationSeconds
                    updated.subtitle = "系统无损导出 · \(specs.libraryCardBadge)"
                } else {
                    updated.subtitle = "系统无损导出 · MP4"
                }
                
                if let newThumb = await VideoPlayerEngine.extractThumbnail(from: fixedURL, at: 1.0) {
                    updated.coverImageData = newThumb
                }
                
                await MainActor.run {
                    self.currentVideo = updated
                    if let idx = StorageCoordinator.shared.videoItems.firstIndex(where: { $0.id == updated.id }) {
                        StorageCoordinator.shared.videoItems[idx] = updated
                        StorageCoordinator.shared.saveData()
                    }
                    NotificationCenter.default.post(name: Notification.Name("videoItemDidUpdate"), object: updated)
                    isTranscoding = false
                    engine.errorMessage = nil
                    engine.loadVideo(updated)
                }
            } catch {
                await MainActor.run {
                    isTranscoding = false
                    transcodeError = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - 原生 Slider 白色轨道配置器 (保留系统 UISlider 进度节点按钮的原生液态玻璃点击效果，仅将进度条底轨与已播放轨道改为高对比白色)
#if canImport(UIKit)
private struct NativeSliderWhiteTrackConfigurator: UIViewRepresentable {
    let progress: Double
    
    func makeUIView(context: Context) -> SliderWhiteTrackBackingView {
        let view = SliderWhiteTrackBackingView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.progress = CGFloat(min(max(progress, 0.0), 1.0))
        return view
    }
    
    func updateUIView(_ uiView: SliderWhiteTrackBackingView, context: Context) {
        uiView.progress = CGFloat(min(max(progress, 0.0), 1.0))
        uiView.syncWithSiblingSlider()
    }
}

private final class SliderWhiteTrackBackingView: UIView {
    private let unplayedTrackView = UIView()
    private let playedTrackView = UIView()
    weak var attachedSlider: UISlider?
    
    var progress: CGFloat = 0 {
        didSet {
            updateTrackFrames()
        }
    }
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        
        unplayedTrackView.isUserInteractionEnabled = false
        unplayedTrackView.backgroundColor = UIColor.white.withAlphaComponent(0.38)
        unplayedTrackView.layer.borderColor = UIColor.white.withAlphaComponent(0.24).cgColor
        unplayedTrackView.layer.borderWidth = 0.5
        addSubview(unplayedTrackView)
        
        playedTrackView.isUserInteractionEnabled = false
        playedTrackView.backgroundColor = UIColor.white
        addSubview(playedTrackView)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            syncWithSiblingSlider()
            DispatchQueue.main.async { [weak self] in
                self?.syncWithSiblingSlider()
            }
        }
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        syncWithSiblingSlider()
        updateTrackFrames()
    }
    
    func syncWithSiblingSlider() {
        if attachedSlider == nil {
            attachedSlider = findSiblingSlider()
        }
        if let slider = attachedSlider {
            if slider.minimumTrackTintColor != .white {
                slider.minimumTrackTintColor = .white
            }
            let targetMaxTint = UIColor.white.withAlphaComponent(0.55)
            if slider.maximumTrackTintColor != targetMaxTint {
                slider.maximumTrackTintColor = targetMaxTint
            }
        }
        updateTrackFrames()
    }
    
    private func updateTrackFrames() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        // 严格锁定轨道高度为 4.5pt 并基于自身 bounds 垂直居中计算，
        // 严禁在旋转动画期间调用跨视图层级的 slider.convert(rawRect, to: self)（旋转矩阵下的 CGRect 包围盒会导致高度暴涨使进度条瞬间变粗）
        let h: CGFloat = 4.5
        let insetX: CGFloat = 2.0
        let trackRect = CGRect(
            x: insetX,
            y: (bounds.height - h) * 0.5,
            width: max(bounds.width - insetX * 2.0, 1),
            height: h
        )
        let cornerRadius = h * 0.5
        let clamped = min(max(progress, 0.0), 1.0)
        let playedWidth = trackRect.width * clamped
        
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        unplayedTrackView.frame = trackRect
        unplayedTrackView.layer.cornerRadius = cornerRadius
        playedTrackView.frame = CGRect(
            x: trackRect.minX,
            y: trackRect.minY,
            width: playedWidth,
            height: h
        )
        playedTrackView.layer.cornerRadius = cornerRadius
        CATransaction.commit()
    }
    
    private func findSiblingSlider() -> UISlider? {
        var current: UIView? = superview
        for _ in 0..<4 {
            guard let parent = current else { break }
            if let found = searchSlider(in: parent) {
                return found
            }
            current = parent.superview
        }
        return nil
    }
    
    private func searchSlider(in root: UIView) -> UISlider? {
        if let slider = root as? UISlider {
            return slider
        }
        for sub in root.subviews where sub !== self {
            if let found = searchSlider(in: sub) {
                return found
            }
        }
        return nil
    }
}
#else
private struct NativeSliderWhiteTrackConfigurator: View {
    let progress: Double
    var body: some View { EmptyView() }
}
#endif

// MARK: - 手势悬浮 HUD 组件 (苹果竖向椭圆亮度/音量滑杆、无背景快进快退文案、贴合视频区域的 2.0x 倍速提示)
struct GestureHUDOverlay: View {
    let containerSize: CGSize
    let isLandscape: Bool
    private var engine = VideoPlayerEngine.shared
    
    init(containerSize: CGSize, isLandscape: Bool) {
        self.containerSize = containerSize
        self.isLandscape = isLandscape
    }
    
    var body: some View {
        ZStack {
            if engine.isAdjustingBrightness {
                // 左侧上下滑动调节亮度：气泡靠左边垂直居中显示
                HStack {
                    appleVerticalPillHUD(
                        value: engine.brightnessLevel,
                        icon: engine.brightnessLevel > 0.5 ? "sun.max.fill" : "sun.min.fill"
                    )
                    Spacer()
                }
                .padding(.leading, isLandscape ? 52 : 24)
                .transition(.scale(scale: 0.88, anchor: .leading).combined(with: .opacity))
            } else if engine.isAdjustingVolume {
                // 右侧上下滑动调节音量：气泡靠右边垂直居中显示
                HStack {
                    Spacer()
                    appleVerticalPillHUD(
                        value: engine.volumeLevel,
                        icon: volumeIconName(for: engine.volumeLevel)
                    )
                }
                .padding(.trailing, isLandscape ? 52 : 24)
                .transition(.scale(scale: 0.88, anchor: .trailing).combined(with: .opacity))
            } else if engine.isAdjustingProgress {
                // 屏幕正中间：取消背景框，仅显示快进/快退秒数与目标时间文案
                VStack(spacing: 4) {
                    Text(String(format: "%@%.0f秒", engine.progressDeltaSeconds >= 0 ? "+" : "", engine.progressDeltaSeconds))
                        .font(.system(size: 20, weight: .bold, design: .monospaced))
                        .foregroundStyle(DSTheme.Colors.videoAccent)
                        .shadow(color: .black.opacity(0.9), radius: 4, x: 0, y: 1)
                    
                    Text("\(engine.formatTime(engine.targetProgressSeconds)) / \(engine.durationString)")
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.9), radius: 4, x: 0, y: 1)
                }
                .transition(.opacity)
            } else if engine.isFastForwarding {
                fastForwardBadgePositioned
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private func volumeIconName(for level: Double) -> String {
        if level <= 0.001 { return "speaker.slash.fill" }
        if level < 0.33 { return "speaker.wave.1.fill" }
        if level < 0.66 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
    
    /// 苹果风格竖向椭圆亮度/音量滑杆（与小说阅读页亮度调节视觉一致，零动画延迟实时跟手）
    @ViewBuilder
    private func appleVerticalPillHUD(value: Double, icon: String) -> some View {
        let pillWidth: CGFloat = 42
        let pillHeight: CGFloat = 156
        let clamped = min(max(value, 0.0), 1.0)
        let fillHeight = CGFloat(clamped) * pillHeight
        
        ZStack(alignment: .bottom) {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8)
                }
                .shadow(color: Color.black.opacity(0.32), radius: 16, x: 0, y: 6)
            
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.95),
                                Color.white.opacity(0.78)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: fillHeight)
                    .animation(nil, value: clamped)
            }
            .clipShape(Capsule(style: .continuous))
            
            VStack {
                Text("\(Int(round(clamped * 100)))%")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(clamped > 0.84 ? Color.black.opacity(0.75) : Color.white.opacity(0.90))
                    .padding(.top, 11)
                    .animation(nil, value: clamped)
                
                Spacer()
                
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(clamped > 0.22 ? Color.black.opacity(0.78) : Color.white.opacity(0.90))
                    .padding(.bottom, 12)
            }
        }
        .frame(width: pillWidth, height: pillHeight)
        .clipShape(Capsule(style: .continuous))
    }
    
    /// 长按 2.0x 倍速播放提示：
    /// - 竖屏且视频下方存在黑幕区域时：置于视频播放区域正下方、右侧黑幕区域（紧贴视频下边缘）；
    /// - 横屏（或竖屏满屏视频）时：置于视频画面右下角。
    @ViewBuilder
    private var fastForwardBadgePositioned: some View {
        let w = max(containerSize.width, 1)
        let h = max(containerSize.height, 1)
        let videoAspect: CGFloat = {
            if let specs = engine.mediaSpecs, specs.width > 0, specs.height > 0 {
                return CGFloat(specs.width) / CGFloat(specs.height)
            }
            return 16.0 / 9.0
        }()
        
        let videoDisplayW: CGFloat = engine.aspectRatio == .fill ? w : min(w, h * videoAspect)
        let videoDisplayH: CGFloat = engine.aspectRatio == .fill ? h : min(h, w / max(videoAspect, 0.1))
        let videoBottomY: CGFloat = (h + videoDisplayH) / 2.0
        let rightBlackMargin: CGFloat = max((w - videoDisplayW) / 2.0, 0)
        let bottomBlackMargin: CGFloat = max((h - videoDisplayH) / 2.0, 0)
        
        let badge = HStack(spacing: 6) {
            Image(systemName: "forward.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(DSTheme.Colors.videoAccent)
            Text("2.0x 倍速播放中")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8)
        }
        .shadow(color: Color.black.opacity(0.35), radius: 6, x: 0, y: 2)
        
        if !isLandscape && (videoBottomY + 42 < h) {
            // 竖屏：放在视频播放区域下面、右边黑幕区域（紧贴视频底边右侧）
            ZStack(alignment: .topTrailing) {
                Color.clear
                badge
                    .padding(.top, videoBottomY + 8)
                    .padding(.trailing, rightBlackMargin + 12)
            }
        } else {
            // 横屏（或竖屏全屏比例视频）：放在视频右下角
            ZStack(alignment: .bottomTrailing) {
                Color.clear
                badge
                    .padding(.bottom, bottomBlackMargin + 18)
                    .padding(.trailing, rightBlackMargin + 16)
            }
        }
    }
}

// MARK: - 实时解码诊断与模式切换面板 (InfuseDecodeInspectorOverlay)
struct InfuseDecodeInspectorOverlay: View {
    @Bindable var engine: VideoPlayerEngine
    let onClose: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 标题栏
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: engine.isUsingHardwareDecode ? "bolt.horizontal.circle.fill" : "memorychip.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Color.white)
                    Text("解码内核实时监控")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: DSTheme.VideoControls.compactActionFont, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: DSTheme.VideoControls.compactActionSide, height: DSTheme.VideoControls.compactActionSide)
                        .nativeVideoControlGlass(in: Circle())
                }
            }
            
            // 解码器模式快捷切换分段胶囊
            if engine.currentVideo?.videoPlaybackRoute == .systemNative {
                Label("当前版本仅使用 Apple 原生播放器，不提供其他解码内核。", systemImage: "iphone")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            } else {
                HStack(spacing: 8) {
                    ForEach(InfuseDecodeMode.allCases, id: \.self) { mode in
                        let isSelected = engine.decodeMode == mode
                        Button {
                            engine.switchDecodeMode(mode)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: mode.iconName)
                                    .font(.system(size: 11, weight: .bold))
                                Text(mode.shortLabel)
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                            }
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.75))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .nativeVideoControlGlass(in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            
            Divider().overlay(Color.white.opacity(0.15))
            
            // 媒体与解码技术规格网格
            let specs = engine.mediaSpecs
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                specCell(
                    label: "当前活跃解码器",
                    value: engine.activeDecoderName,
                    highlight: true
                )
                specCell(
                    label: "视频编码 / Profile",
                    value: specs != nil ? "\(specs!.normalizedVideoCodecDisplay) \(specs!.videoProfileName)" : (engine.currentVideo?.fileFormat ?? "H.264")
                )
                specCell(
                    label: "分辨率与帧率",
                    value: specs != nil ? "\(specs!.width)×\(specs!.height) · \(String(format: "%.2f", specs!.nominalFPS))fps" : "读取中"
                )
                specCell(
                    label: "色彩与动态范围",
                    value: specs != nil ? "\(specs!.dynamicRangeTag) · \(specs!.bitDepth > 0 ? "\(specs!.bitDepth)-bit" : "位深未提供") (\(specs!.colorPrimariesTag))" : "读取中"
                )
                specCell(
                    label: "渲染帧率 / 网络观测码率",
                    value: "\(engine.liveDisplayFPS > 0 ? String(format: "%.1f FPS", engine.liveDisplayFPS) : "系统未公开") · \(engine.liveVideoBitrateText)"
                )
                specCell(
                    label: "音频流与字幕轨",
                    value: "\(specs?.primaryAudioSummary ?? "立体声") · \(engine.availableAudioTracks.count)音轨/\(engine.availableSubtitleTracks.count)字幕"
                )
            }
            
            Text(engine.currentVideo?.videoPlaybackRoute == .systemNative
                 ? "所有来源均使用 Apple AVPlayer，解码由系统管理。"
                 : engine.decodeMode.subtitleDescription)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(2)
        }
        .padding(18)
        .frame(maxWidth: 420)
        .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
        .padding(.horizontal, 24)
    }
    
    @ViewBuilder
    private func specCell(label: String, value: String, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
            Text(value)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(highlight ? Color.white : .white.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - 添加流媒体直链 / M3U 播放列表弹窗 (AddStreamMediaSheet)
struct AddStreamMediaSheet: View {
    enum InputMode: String, CaseIterable {
        case singleURL = "单条流媒体直链"
        case m3uPlaylist = "M3U 播放列表批量导入"
    }
    
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var inputMode: InputMode = .singleURL
    @State private var urlText: String = ""
    @State private var titleText: String = ""
    @State private var playlistText: String = ""
    @State private var validationError: String? = nil
    
    let onAddStreams: ([MediaItem], Bool) -> Void
    
    private var isDark: Bool { colorScheme == .dark }
    private var fieldBg: Color { isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045) }
    private var fieldBorder: Color { isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08) }
    private var unselectedChipBg: Color { isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06) }
    
    var body: some View {
        NavigationStack {
            ZStack {
                DSTheme.Colors.background.ignoresSafeArea()
                
                LinearGradient(
                    colors: [
                        DSTheme.Colors.videoAccent.opacity(isDark ? 0.16 : 0.08),
                        Color.clear
                    ],
                    startPoint: .top,
                    endPoint: .center
                )
                .ignoresSafeArea()
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: DSTheme.Spacing.lg) {
                        // 顶部装饰图标与介绍
                        VStack(spacing: DSTheme.Spacing.xs) {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .font(.system(size: 40))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [DSTheme.Colors.videoAccent, DSTheme.Colors.videoAccent.opacity(0.6)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .padding(.top, DSTheme.Spacing.md)
                            
                            Text("添加流媒体直链 / M3U 列表")
                                .font(.system(.title3, design: .rounded, weight: .bold))
                                .foregroundStyle(DSTheme.Colors.primaryText)
                            
                            Text("支持 HTTP/HTTPS 兼容视频直链、HLS (.m3u8) 与 #EXTM3U 列表；仅使用 Apple 原生播放器")
                                .font(.system(size: 13))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, DSTheme.Spacing.md)
                        }
                        
                        // 模式切换胶囊
                        HStack(spacing: 8) {
                            ForEach(InputMode.allCases, id: \.self) { mode in
                                let isSelected = inputMode == mode
                                Button {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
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
                                            isSelected ? AnyShapeStyle(DSTheme.Colors.videoAccent.gradient) : AnyShapeStyle(unselectedChipBg),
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
                                // URL 输入栏
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("流媒体直链 (URL)")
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
                                                .background(DSTheme.Colors.videoAccent.opacity(0.18), in: Capsule())
                                                .foregroundStyle(DSTheme.Colors.videoAccent)
                                        }
                                        #endif
                                    }
                                    .padding(DSTheme.Spacing.md)
                                    .background(fieldBg, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md)
                                            .strokeBorder(DSTheme.Colors.videoAccent.opacity(urlText.isEmpty ? 0.25 : 0.65), lineWidth: 1)
                                    )
                                }
                                
                                // 标题输入栏
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("视频名称 (可选)")
                                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                                        .foregroundStyle(DSTheme.Colors.secondaryText)
                                    
                                    TextField("若留空则自动从链接提取", text: $titleText)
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
                                // M3U 播放列表多行粘贴框
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("M3U 文本内容或多行视频直链")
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
                                                .background(DSTheme.Colors.videoAccent.opacity(0.18), in: Capsule())
                                                .foregroundStyle(DSTheme.Colors.videoAccent)
                                        }
                                        #endif
                                    }
                                    
                                    TextEditor(text: $playlistText)
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(DSTheme.Colors.primaryText)
                                        .scrollContentBackground(.hidden)
                                        .frame(minHeight: 150)
                                        .padding(10)
                                        .background(fieldBg, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md)
                                                .strokeBorder(DSTheme.Colors.videoAccent.opacity(playlistText.isEmpty ? 0.25 : 0.65), lineWidth: 1)
                                        )
                                    
                                    Text("示例格式：\n#EXTM3U\n#EXTINF:-1,4K 演示频道\nhttps://example.com/live/stream.m3u8")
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
                                        ForEach(["HLS (.m3u8)", "M3U 列表", "MP4/MOV", "HTTP/HTTPS"], id: \.self) { tag in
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
                        
                        // 家庭 NAS 与私有云免下载流媒体使用指南
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: "lightbulb.fill")
                                    .foregroundStyle(DSTheme.Colors.warning)
                                Text("家庭 NAS / WebDAV / HLS 免下载串流指南")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(DSTheme.Colors.primaryText)
                            }
                            Text("可粘贴家庭 NAS 或私有云的 HTTP/HTTPS 媒体直链。系统播放器需要兼容的视频编码和可访问的媒体地址；不提供共享目录浏览或 SMB/FTP 直连；SMB 可通过系统「文件」连接并下载后导入，FTP 需另行下载。认证、自定义请求头和 DRM 限制请查看导入须知。")
                                .font(.system(size: 12))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                                .lineSpacing(3)
                        }
                        .padding(DSTheme.Spacing.md)
                        .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
                        .padding(.horizontal, DSTheme.Spacing.md)
                        
                        // 操作按钮
                        VStack(spacing: DSTheme.Spacing.sm) {
                            Button {
                                submit(autoPlay: true)
                            } label: {
                                HStack {
                                    Image(systemName: "play.fill")
                                    Text(inputMode == .singleURL ? "添加并立即播放" : "解析列表并播放首部")
                                }
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(
                                    LinearGradient(
                                        colors: [DSTheme.Colors.videoAccent, DSTheme.Colors.videoAccent.opacity(0.8)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md)
                                )
                            }
                            
                            Button {
                                submit(autoPlay: false)
                            } label: {
                                HStack {
                                    Image(systemName: "plus.rectangle.on.folder")
                                    Text(inputMode == .singleURL ? "仅加入影库" : "批量解析并全部加入影库")
                                }
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(DSTheme.Colors.primaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(unselectedChipBg, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
                            }
                        }
                        .padding(.horizontal, DSTheme.Spacing.md)
                        .padding(.top, DSTheme.Spacing.sm)
                    }
                    .padding(.bottom, DSTheme.Spacing.xl)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("添加流媒体 / M3U")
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
    
    private static let supportedSchemes = ["http", "https"]
    
    private func submit(autoPlay: Bool) {
        if inputMode == .singleURL {
            let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let targetURL = URL(string: trimmed), let scheme = targetURL.scheme?.lowercased(),
                  Self.supportedSchemes.contains(scheme) else {
                validationError = "纯苹果版本仅支持 HTTP/HTTPS 媒体地址，不支持 RTMP、RTSP、SRT 或 SMB 直连"
                return
            }
            
            var finalTitle = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
            if finalTitle.isEmpty {
                let candidate = targetURL.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? ""
                finalTitle = (candidate.isEmpty || candidate == "/") ? "在线流媒体" : candidate
            }
            
            let ext = targetURL.pathExtension.uppercased()
            let newItem = MediaItem(
                type: .video,
                title: finalTitle,
                subtitle: "流媒体直链 · \(scheme.uppercased())",
                fileFormat: ext.isEmpty ? "STREAM" : ext,
                fileSizeDescription: "实时流媒体",
                progress: 0.0,
                progressDescription: "流媒体",
                coverSymbol: "antenna.radiowaves.left.and.right",
                localRelativePath: trimmed,
                duration: 0.0,
                isStreamMedia: true
            )
            
            onAddStreams([newItem], autoPlay)
            dismiss()
        } else {
            // 解析 M3U 播放列表或多行直链
            let lines = playlistText.components(separatedBy: .newlines)
            var parsedItems: [MediaItem] = []
            var pendingExtInfTitle: String? = nil
            
            for rawLine in lines {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty { continue }
                
                if line.uppercased().hasPrefix("#EXTINF:") {
                    if let commaIndex = line.lastIndex(of: ",") {
                        let name = String(line[line.index(after: commaIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !name.isEmpty {
                            pendingExtInfTitle = name
                        }
                    }
                    continue
                }
                
                if line.hasPrefix("#") { continue }
                
                if let targetURL = URL(string: line), let scheme = targetURL.scheme?.lowercased(),
                   Self.supportedSchemes.contains(scheme) {
                    let fallbackName = targetURL.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? ""
                    let itemTitle = pendingExtInfTitle ?? ((fallbackName.isEmpty || fallbackName == "/") ? "M3U 频道 \(parsedItems.count + 1)" : fallbackName)
                    let ext = targetURL.pathExtension.uppercased()
                    let item = MediaItem(
                        type: .video,
                        title: itemTitle,
                        subtitle: "M3U 播放列表 · \(scheme.uppercased())",
                        fileFormat: ext.isEmpty ? "M3U8" : ext,
                        fileSizeDescription: "实时流媒体",
                        progress: 0.0,
                        progressDescription: "流媒体",
                        coverSymbol: "antenna.radiowaves.left.and.right",
                        localRelativePath: line,
                        duration: 0.0,
                        isStreamMedia: true
                    )
                    parsedItems.append(item)
                    pendingExtInfTitle = nil
                }
            }
            
            guard !parsedItems.isEmpty else {
                validationError = "未能在输入文本中解析出有效的流媒体链接，请检查是否包含 http:// 或 https:// 链接。"
                return
            }
            
            onAddStreams(parsedItems, autoPlay)
            dismiss()
        }
    }
}




// MARK: - 视频影库呈现项 (平权抽象：保证未分组视频与分组卡片在同一网格/瀑布流中优雅共存)
public enum VideoLibraryEntry: Identifiable, Sendable {
    case video(MediaItem)
    case group(VideoGroup, items: [MediaItem])
    
    public var id: UUID {
        switch self {
        case .video(let item): return item.id
        case .group(let group, _): return group.id
        }
    }
}

// MARK: - 视频分组拟态层叠封面卡片 (VideoGroupItemCard)
public struct VideoGroupItemCard: View {
    let group: VideoGroup
    let items: [MediaItem]
    let isAligned: Bool
    let action: () -> Void
    
    private var cardCornerRadius: CGFloat {
        DSTheme.VideoCard.cornerRadius
    }
    
    private var thumbnailCornerRadius: CGFloat {
        DSTheme.VideoCard.thumbnailCornerRadius
    }
    
    public init(
        group: VideoGroup,
        items: [MediaItem],
        isAligned: Bool,
        action: @escaping () -> Void
    ) {
        self.group = group
        self.items = items
        self.isAligned = isAligned
        self.action = action
    }
    
    private var coverAspectRatio: CGFloat {
        if isAligned {
            return 16.0 / 10.0
        }
        if let first = items.first,
           let uiImage = MediaImageCache.shared.image(for: first.id, data: first.coverImageData) {
            let w = uiImage.size.width
            let h = uiImage.size.height
            if w > 0 && h > 0 {
                let ratio = w / h
                return min(max(ratio, 0.78), 2.1)
            }
        }
        return 16.0 / 10.0
    }
    
    /// 统计组内视频总容量描述或格式汇总
    private var totalSizeDescription: String {
        let count = items.count
        guard count > 0 else { return "0 项" }
        return "共 \(count) 项"
    }
    
    public var body: some View {
        Button(action: {
            #if canImport(UIKit)
            if ContextMenuStateTracker.shared.isMenuInteracting {
                ContextMenuStateTracker.shared.dismissActiveMenu()
                return
            }
            #endif
            action()
        }) {
            VStack(alignment: .leading, spacing: 6) {
                // 3D 拟态层叠封面区域
                ZStack(alignment: .bottomTrailing) {
                    stackedDeckCovers
                        .frame(maxWidth: .infinity)
                        .aspectRatio(coverAspectRatio, contentMode: .fit)
                    
                    // 左上角特征胶囊: [ 📁 N 部视频 ]
                    VStack {
                        HStack {
                            HStack(spacing: 4) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 8.5, weight: .bold))
                                Text("\(items.count) 部视频")
                                    .font(.system(size: 9, weight: .bold, design: .rounded))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                LinearGradient(
                                    colors: [
                                        DSTheme.VideoGroupStyle.accent,
                                        DSTheme.VideoGroupStyle.accent.opacity(0.85)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: Capsule()
                            )
                            .overlay(Capsule().stroke(Color.white.opacity(0.3), lineWidth: 0.5))
                            .shadow(color: Color.black.opacity(0.25), radius: 2, y: 1)
                            
                            Spacer()
                            
                            // 右上角系列合集标识
                            Text("系列合集")
                                .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 2.5)
                                .background(Color.black.opacity(0.6), in: Capsule())
                                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
                        }
                        Spacer()
                    }
                    .padding(6)
                    .padding(.top, DSTheme.VideoGroupStyle.stackTopInset)
                    
                    // 居中合集播放图标 (极光绿大圆钮，象征合集入口)
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    DSTheme.VideoGroupStyle.accent.opacity(0.9),
                                    DSTheme.VideoGroupStyle.accent
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: Color.black.opacity(0.4), radius: 4, x: 0, y: 2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    
                    // 右下角总容量/项数胶囊
                    Text(totalSizeDescription)
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.65), in: Capsule())
                        .padding(6)
                }
                
                // 底部文字与信息区 (与普通视频卡片布局完美对齐)
                VStack(alignment: .leading, spacing: 3) {
                    Text(group.title)
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(DSTheme.Colors.primaryText)
                        .lineLimit(isAligned ? 2 : nil)
                        .multilineTextAlignment(.leading)
                        .frame(height: isAligned ? 36 : nil, alignment: .topLeading)
                    
                    HStack(spacing: 4) {
                        Text("合集已归组")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(DSTheme.VideoGroupStyle.accent)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1.5)
                            .background(DSTheme.VideoGroupStyle.accent.opacity(0.15), in: Capsule())
                        
                        Spacer(minLength: 4)
                        
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(DSTheme.Colors.tertiaryText)
                    }
                }
                .padding(.horizontal, 2)
            }
            .padding(DSTheme.VideoCard.contentInset)
            .frame(maxWidth: .infinity)
            .liquidGlass(cornerRadius: cardCornerRadius)
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - 3D 拟态层叠封面构建 (主封面 + 背后透叠阶梯微层)
    @ViewBuilder
    private var stackedDeckCovers: some View {
        ZStack(alignment: .bottom) {
            // 第 3 层 (底部背景微缩微透)
            if items.count >= 3 {
                coverLayer(for: items[2], heightOffset: 10, horizontalInset: 14, opacity: 0.35)
            }
            // 第 2 层 (中间背景微缩微透)
            if items.count >= 2 {
                coverLayer(for: items[1], heightOffset: 5, horizontalInset: 7, opacity: 0.6)
            }
            // 第 1 层 (主封面，前置实色)
            coverLayer(for: items.first, heightOffset: 0, horizontalInset: 0, opacity: 1.0)
        }
    }
    
    @ViewBuilder
    private func coverLayer(for item: MediaItem?, heightOffset: CGFloat, horizontalInset: CGFloat, opacity: Double) -> some View {
        GeometryReader { proxy in
            let w = max(0, proxy.size.width - horizontalInset * 2)
            let h = max(0, proxy.size.height - DSTheme.VideoGroupStyle.stackTopInset)
            
            ZStack {
                if let item, let uiImage = MediaImageCache.shared.image(for: item.id, data: item.coverImageData) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: w, height: h)
                        .clipped()
                } else {
                    LinearGradient(
                        colors: [
                            DSTheme.Colors.secondaryBackground,
                            DSTheme.Colors.tertiaryBackground
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(width: w, height: h)
                    
                    Image(systemName: "folder.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: thumbnailCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: thumbnailCornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.18 * opacity), lineWidth: 0.8)
            )
            .opacity(opacity)
            .shadow(color: Color.black.opacity(0.25 * opacity), radius: 3, y: 1)
            // VIDEO-GROUP-STACK-V2: All layers fit inside the original thumbnail allocation.
            .offset(x: horizontalInset, y: DSTheme.VideoGroupStyle.stackTopInset - heightOffset)
        }
    }
}

// MARK: - 分组卡片专属 Context Menu 包装
public struct VideoGroupCardContextMenu: View {
    let group: VideoGroup
    let items: [MediaItem]
    let isAligned: Bool
    let onSelect: () -> Void
    let onPlayAll: () -> Void
    let onRename: () -> Void
    let onAddVideos: () -> Void
    let onDissolve: () -> Void
    
    public init(
        group: VideoGroup,
        items: [MediaItem],
        isAligned: Bool,
        onSelect: @escaping () -> Void,
        onPlayAll: @escaping () -> Void,
        onRename: @escaping () -> Void,
        onAddVideos: @escaping () -> Void,
        onDissolve: @escaping () -> Void
    ) {
        self.group = group
        self.items = items
        self.isAligned = isAligned
        self.onSelect = onSelect
        self.onPlayAll = onPlayAll
        self.onRename = onRename
        self.onAddVideos = onAddVideos
        self.onDissolve = onDissolve
    }
    
    public var body: some View {
        VideoGroupItemCard(group: group, items: items, isAligned: isAligned, action: onSelect)
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: DSTheme.VideoCard.cornerRadius, style: .continuous))
            .contextMenu {
                Button {
                    onPlayAll()
                } label: {
                    Label("连续播放全部", systemImage: "play.fill")
                }
                
                Button {
                    onAddVideos()
                } label: {
                    Label("添加视频到此组...", systemImage: "plus.rectangle.on.folder")
                }
                
                Button {
                    onRename()
                } label: {
                    Label("重命名分组", systemImage: "pencil")
                }
                
                Divider()
                
                Button(role: .destructive) {
                    onDissolve()
                } label: {
                    Label("解散分组 (保留本地视频)", systemImage: "folder.badge.minus")
                }
            }
    }
}

// MARK: - 沉浸式分组详情播放架视图 (VideoGroupDetailView)
public struct VideoGroupDetailView: View {
    let group: VideoGroup
    @Binding var isPresented: Bool
    let onPlayVideo: (MediaItem) -> Void
    
    @State private var isRenameAlertPresented: Bool = false
    @State private var renameText: String = ""
    @State private var isAddVideosSheetPresented: Bool = false
    @State private var isDissolveConfirmPresented: Bool = false
    
    private var storage = StorageCoordinator.shared
    
    public init(
        group: VideoGroup,
        isPresented: Binding<Bool>,
        onPlayVideo: @escaping (MediaItem) -> Void
    ) {
        self.group = group
        self._isPresented = isPresented
        self.onPlayVideo = onPlayVideo
    }
    
    private var currentGroup: VideoGroup {
        storage.videoGroups.first(where: { $0.id == group.id }) ?? group
    }

    /// 获取当前组内的完整视频列表（按存储的 videoIDs 顺序）
    private var groupVideos: [MediaItem] {
        let videoMap = Dictionary(uniqueKeysWithValues: storage.videoItems.map { ($0.id, $0) })
        return currentGroup.videoIDs.compactMap { videoMap[$0] }
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                DSTheme.Colors.background.ignoresSafeArea()
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 20) {
                        videosListSection
                        Spacer(minLength: DSTheme.Spacing.xl)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        isPresented = false
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 14, weight: .bold))
                            Text("返回")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(DSTheme.Colors.primaryText)
                    }
                }
                
                ToolbarItem(placement: .principal) {
                    Text(currentGroup.title)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(DSTheme.Colors.primaryText)
                        .lineLimit(1)
                }
                
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            renameText = currentGroup.title
                            isRenameAlertPresented = true
                        } label: {
                            Label("重命名分组", systemImage: "pencil")
                        }
                        
                        Button {
                            isAddVideosSheetPresented = true
                        } label: {
                            Label("添加视频...", systemImage: "plus.rectangle.on.folder")
                        }
                        
                        Divider()
                        
                        Button(role: .destructive) {
                            isDissolveConfirmPresented = true
                        } label: {
                            Label("解散分组", systemImage: "folder.badge.minus")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(DSTheme.Colors.primaryText)
                    }
                }
            }
            .alert("重命名视频分组", isPresented: $isRenameAlertPresented) {
                TextField("分组名称", text: $renameText)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    var updated = currentGroup
                    updated.title = trimmed
                    storage.updateVideoGroup(updated)
                }
            }
            .confirmationDialog("确定要解散此分组吗？", isPresented: $isDissolveConfirmPresented, titleVisibility: .visible) {
                Button("解散分组 (保留视频原文件)", role: .destructive) {
                    storage.removeVideoGroup(id: group.id)
                    isPresented = false
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("解散后仅解除分组归类关系，组内的所有视频仍会完整保存在本地影库中。")
            }
            .sheet(isPresented: $isAddVideosSheetPresented) {
                VideoSelectVideosToGroupSheet(group: currentGroup)
            }
        }
        .tint(DSTheme.VideoGroupStyle.accent)
        .presentationDetents([.height(DSTheme.VideoGroupStyle.initialSheetHeight), .large])
        .presentationDragIndicator(.visible)
        .enableGlobalAdaptiveHighRefresh()
    }
    
    // MARK: - 组内视频列表区
    @ViewBuilder
    private var videosListSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("包含视频列表 (\(groupVideos.count))")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(DSTheme.Colors.primaryText)
                Spacer()
                Text("点击即可开播")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(DSTheme.Colors.tertiaryText)
            }
            
            if groupVideos.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 36))
                        .foregroundStyle(DSTheme.Colors.tertiaryText)
                    Text("此分组暂无视频")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .liquidGlass(cornerRadius: 16)
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(groupVideos.enumerated()), id: \.element.id) { index, video in
                        videoRow(index: index + 1, video: video)
                    }
                }
            }
        }
    }
    
    // MARK: - 单行分集视频卡片
    @ViewBuilder
    private func videoRow(index: Int, video: MediaItem) -> some View {
        Button {
            #if canImport(UIKit)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
            onPlayVideo(video)
        } label: {
            HStack(spacing: 12) {
                // 序号
                Text("\(index)")
                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                    .foregroundStyle(DSTheme.Colors.secondaryText)
                    .frame(width: 24)
                
                // 缩略图
                ZStack(alignment: .bottomTrailing) {
                    if let uiImage = MediaImageCache.shared.image(for: video.id, data: video.coverImageData) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .aspectRatio(16/10, contentMode: .fill)
                            .frame(width: 88, height: 55)
                            .clipped()
                    } else {
                        DSTheme.Colors.secondaryBackground
                            .frame(width: 88, height: 55)
                        Image(systemName: "film")
                            .font(.system(size: 18))
                            .foregroundStyle(DSTheme.Colors.secondaryText)
                    }
                    
                    Image(systemName: "play.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Color.black.opacity(0.65), in: Circle())
                        .padding(3)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(DSTheme.VideoGroupStyle.border, lineWidth: 0.5)
                )
                
                // 标题与信息
                VStack(alignment: .leading, spacing: 4) {
                    Text(video.title)
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(DSTheme.Colors.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    
                    HStack(spacing: 6) {
                        Text(video.fileFormat)
                            .font(.system(size: 8.5, weight: .bold, design: .rounded))
                            .foregroundStyle(DSTheme.Colors.primaryText)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1.5)
                            .background(DSTheme.VideoGroupStyle.badgeFill, in: Capsule())
                        
                        Text(video.progressDescription)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(DSTheme.Colors.tertiaryText)
                    }
                }
                
                Spacer()
                
                // 播放状态角标
                progressBadge(for: video)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .liquidGlass(cornerRadius: 14)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                onPlayVideo(video)
            } label: {
                Label("播放视频", systemImage: "play.fill")
            }
            
            Button {
                storage.removeVideo(video.id, from: group.id)
            } label: {
                Label("从分组中移出", systemImage: "folder.badge.minus")
            }
            
            Divider()
            
            Button(role: .destructive) {
                storage.removeItem(video)
            } label: {
                Label("彻底删除视频原文件", systemImage: "trash")
            }
        }
    }
    
    @ViewBuilder
    private func progressBadge(for video: MediaItem) -> some View {
        let ratio = video.progress.isFinite ? min(max(video.progress, 0), 1) : 0
        let completed = video.videoPlaybackCompleted ??
            (ratio >= 1 || storage.completedItemIDs[.video]?.contains(video.id) == true)
        if completed {
            Text("已看完")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(DSTheme.VideoGroupStyle.completed)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(DSTheme.VideoGroupStyle.completed.opacity(0.15), in: Capsule())
        } else if ratio > 0 {
            Text("已看 \(min(max(Int(ratio * 100), 1), 99))%")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(DSTheme.VideoGroupStyle.resume)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(DSTheme.VideoGroupStyle.resume.opacity(0.15), in: Capsule())
        } else {
            Text("未看")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(DSTheme.Colors.tertiaryText)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(DSTheme.VideoGroupStyle.badgeFill, in: Capsule())
        }
    }
    
}

// MARK: - 未分组视频快捷归入分组抽屉 (VideoAddToGroupSheet)
public struct VideoAddToGroupSheet: View {
    let video: MediaItem
    @Environment(\.dismiss) private var dismiss
    @State private var isCreateNewGroupPresented: Bool = false
    @State private var newGroupName: String = ""
    
    private var storage = StorageCoordinator.shared
    
    public init(video: MediaItem) {
        self.video = video
    }
    
    public var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                // 顶部说明
                VStack(spacing: 4) {
                    Text("将《\(video.title)》加入分组")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(DSTheme.Colors.primaryText)
                        .lineLimit(1)
                    Text("选择已有分组，或新建专属合集文件夹")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                }
                .padding(.top, 16)
                
                // 新建分组按钮
                Button {
                    newGroupName = ""
                    isCreateNewGroupPresented = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                        Text("新建视频分组...")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(DSTheme.Colors.tertiaryText)
                    }
                    .foregroundStyle(DSTheme.VideoGroupStyle.accent)
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .background(DSTheme.VideoGroupStyle.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(DSTheme.VideoGroupStyle.accent.opacity(0.3), lineWidth: 0.8)
                    )
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                
                // 现有分组列表
                ScrollView {
                    VStack(spacing: 10) {
                        if storage.videoGroups.isEmpty {
                            VStack(spacing: 8) {
                                Text("暂无其他分组")
                                    .font(.system(size: 13))
                                    .foregroundStyle(DSTheme.Colors.secondaryText)
                                Text("点击上方按钮即可创建第一个合集")
                                    .font(.system(size: 11))
                                    .foregroundStyle(DSTheme.Colors.tertiaryText)
                            }
                            .padding(.vertical, 32)
                        } else {
                            ForEach(storage.videoGroups) { group in
                                let isAlreadyInGroup = group.videoIDs.contains(video.id)
                                Button {
                                    if !isAlreadyInGroup {
                                        #if canImport(UIKit)
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                        #endif
                                        storage.addVideos([video.id], to: group.id)
                                        dismiss()
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "folder.fill")
                                            .font(.system(size: 18))
                                            .foregroundStyle(isAlreadyInGroup ? DSTheme.VideoGroupStyle.accent : DSTheme.VideoGroupStyle.accent)
                                        
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(group.title)
                                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                                .foregroundStyle(DSTheme.Colors.primaryText)
                                            Text("\(group.videoIDs.count) 部视频")
                                                .font(.system(size: 11, design: .rounded))
                                                .foregroundStyle(DSTheme.Colors.secondaryText)
                                        }
                                        
                                        Spacer()
                                        
                                        if isAlreadyInGroup {
                                            Text("已在此组")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(DSTheme.VideoGroupStyle.accent)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(DSTheme.VideoGroupStyle.accent.opacity(0.15), in: Capsule())
                                        } else {
                                            Image(systemName: "plus")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(DSTheme.Colors.secondaryText)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .frame(height: 58)
                                    .liquidGlass(cornerRadius: 14)
                                }
                                .buttonStyle(.plain)
                                .disabled(isAlreadyInGroup)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .background(DSTheme.Colors.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .font(.system(size: 15, weight: .semibold))
                }
            }
            .alert("新建视频分组", isPresented: $isCreateNewGroupPresented) {
                TextField("输入合集或分组名称", text: $newGroupName)
                Button("取消", role: .cancel) {}
                Button("创建并移入") {
                    let trimmed = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    storage.createVideoGroup(title: trimmed, videoIDs: [video.id])
                    #if canImport(UIKit)
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    #endif
                    dismiss()
                }
            }
        }
        .background(DSTheme.Colors.background)
        .tint(DSTheme.VideoGroupStyle.accent)
        .enableGlobalAdaptiveHighRefresh()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 从现有未分组视频中勾选添加至分组抽屉 (VideoSelectVideosToGroupSheet)
public struct VideoSelectVideosToGroupSheet: View {
    let group: VideoGroup
    @Environment(\.dismiss) private var dismiss
    @State private var selectedVideoIDs: Set<UUID> = []
    @State private var searchText: String = ""
    
    private var storage = StorageCoordinator.shared
    
    public init(group: VideoGroup) {
        self.group = group
    }
    
    /// 候选视频（排除已在该组内的视频）
    private var candidateVideos: [MediaItem] {
        let existingIDs = Set(group.videoIDs)
        let candidates = storage.videoItems.filter { !existingIDs.contains($0.id) }
        if searchText.isEmpty {
            return candidates
        }
        return candidates.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            $0.subtitle.localizedCaseInsensitiveContains(searchText)
        }
    }
    
    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if candidateVideos.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(DSTheme.VideoGroupStyle.accent)
                        Text("影库中没有更多可添加的视频")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(DSTheme.Colors.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(candidateVideos) { video in
                            let isSelected = selectedVideoIDs.contains(video.id)
                            Button {
                                if isSelected {
                                    selectedVideoIDs.remove(video.id)
                                } else {
                                    selectedVideoIDs.insert(video.id)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 20))
                                        .foregroundStyle(isSelected ? DSTheme.VideoGroupStyle.accent : DSTheme.Colors.tertiaryText)
                                    
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(video.title)
                                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                                            .foregroundStyle(DSTheme.Colors.primaryText)
                                            .lineLimit(1)
                                        
                                        Text("\(video.fileFormat) · \(video.fileSizeDescription)")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(DSTheme.Colors.secondaryText)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listStyle(.plain)
                    .searchable(text: $searchText, prompt: "搜索待添加视频...")
                }
            }
            .background(DSTheme.Colors.background)
            .navigationTitle("添加视频到分组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .topBarTrailing) {
                    Button("确认添加 (\(selectedVideoIDs.count))") {
                        guard !selectedVideoIDs.isEmpty else { return }
                        storage.addVideos(Array(selectedVideoIDs), to: group.id)
                        #if canImport(UIKit)
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        #endif
                        dismiss()
                    }
                    .disabled(selectedVideoIDs.isEmpty)
                    .font(.system(size: 15, weight: .bold))
                }
            }
        }
        .background(DSTheme.Colors.background)
        .tint(DSTheme.VideoGroupStyle.accent)
        .enableGlobalAdaptiveHighRefresh()
    }
}

#if canImport(UIKit)
// A presentation-only status row. Timeline exists only while the controls are visible.
private struct VideoLandscapeStatusBar: View {
    @State private var model = VideoLandscapeStatusModel.shared

    var body: some View {
        HStack {
            TimelineView(.periodic(from: Calendar.current.dateInterval(of: .minute, for: .now)?.start ?? .now, by: 60)) { context in
                Text(context.date, format: .dateTime.hour().minute())
                    .monospacedDigit()
            }
            Spacer()
            if let percent = model.batteryPercent {
                HStack(spacing: DSTheme.VideoControls.statusSpacing) {
                    Text("\(percent)%").monospacedDigit()
                    Image(systemName: model.batterySymbol)
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("电量 \(percent)%" + (model.isCharging ? "，已连接电源" : ""))
            }
        }
        .font(.system(size: DSTheme.VideoControls.statusFont, weight: .semibold))
        .lineLimit(1)
        .foregroundStyle(DSTheme.VideoControls.statusForeground)
        .shadow(color: DSTheme.VideoControls.statusShadow, radius: DSTheme.VideoControls.statusShadowRadius)
        .frame(height: DSTheme.VideoControls.statusHeight)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}
#endif
