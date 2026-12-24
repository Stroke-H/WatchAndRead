import SwiftUI
import UniformTypeIdentifiers
import CoreDesignSystem
import CoreStorage
import CoreFileIO
import FeatureVideo
import SceneKit
#if canImport(UIKit)
import UIKit
import CoreText
#endif

#if canImport(UIKit)
@MainActor
public final class AppBrightnessManager {
    public static let shared = AppBrightnessManager()
    
    /// 记录切入 App 或启用 App 专属亮度前的系统原始亮度
    private var systemBrightness: CGFloat = UIScreen.main.brightness
    /// 记录切出活跃态还原系统亮度瞬间的基准值，用于检测在控制中心或后台期间系统亮度是否被环境光/用户改变
    private var lastRestoredSystemBrightness: CGFloat? = nil
    /// 当前是否处于已应用 App 专属亮度的激活态
    private var isAppBrightnessApplied: Bool = false
    /// 标记当前是否正在由 App 内部代码主动写入 UIScreen.main.brightness，用于区分「用户拖动小说滑杆」与「系统环境光自动调节/控制中心调节」
    private var isWritingScreenBrightness: Bool = false
    /// 用户是否在 App 内主动调节过专属亮度
    public private(set) var hasCustomAppBrightness: Bool = false
    /// App 内当前生效的亮度值 (0.05 ~ 1.0)
    public private(set) var appBrightness: Double = 1.0
    /// 当系统自动亮度（环境光传感器）或控制中心改变屏幕实际亮度时的实时同步回调
    public var onExternalBrightnessChanged: ((Double) -> Void)?
    
    private init() {
        let initialScreenBrightness = Double(UIScreen.main.brightness)
        self.systemBrightness = CGFloat(initialScreenBrightness)
        
        if UserDefaults.standard.object(forKey: "novel_reader_page_brightness") != nil {
            let saved = UserDefaults.standard.double(forKey: "novel_reader_page_brightness")
            self.appBrightness = min(max(saved, 0.05), 1.0)
            self.hasCustomAppBrightness = true
        } else {
            self.appBrightness = min(max(initialScreenBrightness, 0.05), 1.0)
            self.hasCustomAppBrightness = false
        }
        
        setupLifecycleObservers()
    }
    
    private func setupLifecycleObservers() {
        let center = NotificationCenter.default
        // 切出 App（上滑多任务/主屏幕、下拉控制中心/通知中心、锁屏）时立即恢复系统原有亮度
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restoreSystemBrightnessIfNeeded()
            }
        }
        // 进入后台时确保恢复系统原有亮度
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restoreSystemBrightnessIfNeeded()
            }
        }
        // 退出/终止 App 时恢复系统原有亮度
        center.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restoreSystemBrightnessIfNeeded()
            }
        }
        // 重新回到当前 App 前台激活时，延后一帧在 scene-update 完成后再按需应用或同步亮度，避免阻塞 FrontBoard 场景恢复
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard UIApplication.shared.applicationState == .active else { return }
                    self?.applyAppBrightnessIfNeeded()
                }
            }
        }
        // 监听系统环境光自动亮度调节 (Auto-Brightness) 或控制中心亮度变化，实时同步小说内显示的亮度值
        center.addObserver(forName: UIScreen.brightnessDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isWritingScreenBrightness else { return }
                let liveScreenBrightness = min(max(Double(UIScreen.main.brightness), 0.05), 1.0)
                if UIApplication.shared.applicationState != .active {
                    // 在下拉控制中心或非激活态下系统亮度发生变化：同步更新基准值与小说显示值
                    self.systemBrightness = CGFloat(liveScreenBrightness)
                    self.lastRestoredSystemBrightness = CGFloat(liveScreenBrightness)
                    self.appBrightness = liveScreenBrightness
                    if self.hasCustomAppBrightness {
                        UserDefaults.standard.set(liveScreenBrightness, forKey: "novel_reader_page_brightness")
                    }
                    self.onExternalBrightnessChanged?(liveScreenBrightness)
                    return
                }
                if !self.isAppBrightnessApplied {
                    self.systemBrightness = CGFloat(liveScreenBrightness)
                }
                if abs(self.appBrightness - liveScreenBrightness) > 0.004 {
                    self.appBrightness = liveScreenBrightness
                    if self.hasCustomAppBrightness {
                        UserDefaults.standard.set(liveScreenBrightness, forKey: "novel_reader_page_brightness")
                    }
                    self.onExternalBrightnessChanged?(liveScreenBrightness)
                }
            }
        }
    }
    
    public func setAppBrightness(_ value: Double) {
        let clamped = min(max(value, 0.05), 1.0)
        if !isAppBrightnessApplied {
            systemBrightness = UIScreen.main.brightness
            isAppBrightnessApplied = true
        }
        hasCustomAppBrightness = true
        appBrightness = clamped
        UserDefaults.standard.set(clamped, forKey: "novel_reader_page_brightness")
        isWritingScreenBrightness = true
        UIScreen.main.brightness = CGFloat(clamped)
        isWritingScreenBrightness = false
    }
    
    public func applyAppBrightnessIfNeeded() {
        let currentScreen = min(max(Double(UIScreen.main.brightness), 0.05), 1.0)
        // 如果在控制中心或切出后台期间，环境光自动亮度或用户手动改变了系统亮度，则优先跟随最新的系统实际亮度
        if let restored = lastRestoredSystemBrightness,
           abs(Double(restored) - currentScreen) > 0.015 {
            systemBrightness = CGFloat(currentScreen)
            appBrightness = currentScreen
            lastRestoredSystemBrightness = nil
            if hasCustomAppBrightness {
                UserDefaults.standard.set(currentScreen, forKey: "novel_reader_page_brightness")
            }
            onExternalBrightnessChanged?(currentScreen)
            return
        }
        lastRestoredSystemBrightness = nil
        
        guard hasCustomAppBrightness else {
            systemBrightness = CGFloat(currentScreen)
            appBrightness = currentScreen
            onExternalBrightnessChanged?(currentScreen)
            return
        }
        if !isAppBrightnessApplied {
            systemBrightness = UIScreen.main.brightness
            isAppBrightnessApplied = true
        }
        let target = CGFloat(appBrightness)
        if abs(UIScreen.main.brightness - target) > 0.005 {
            isWritingScreenBrightness = true
            UIScreen.main.brightness = target
            isWritingScreenBrightness = false
        }
        // 确保读取写后真实生效的屏幕亮度并同步给 UI
        let effective = min(max(Double(UIScreen.main.brightness), 0.05), 1.0)
        appBrightness = effective
        onExternalBrightnessChanged?(effective)
    }
    
    /// 主动将当前真实屏幕亮度同步至阅读器状态（例如进入正文页或打开亮度面板时）
    public func currentEffectiveBrightness() -> Double {
        let live = min(max(Double(UIScreen.main.brightness), 0.05), 1.0)
        appBrightness = live
        return live
    }
    
    public func restoreSystemBrightnessIfNeeded() {
        guard isAppBrightnessApplied else { return }
        isAppBrightnessApplied = false
        lastRestoredSystemBrightness = systemBrightness
        isWritingScreenBrightness = true
        UIScreen.main.brightness = systemBrightness
        isWritingScreenBrightness = false
    }
}
#endif

@Observable
@MainActor
public final class NovelViewModel {
    public var searchText: String = ""
    public var selectedNovel: MediaItem?
    public var isReaderPresented: Bool = false {
        didSet {
            VideoPlayerEngine.shared.isReaderActive = isReaderPresented
        }
    }
    public var isFileImporterPresented: Bool = false
    public var isImportGuidePresented: Bool = false
    public var isWiFiTransferPresented: Bool = false
    public var isImporting: Bool = false
    private var isSyncingBrightnessFromSystem: Bool = false
    
    // 阅读器偏好设置 (自动持久化缓存至 UserDefaults)
    public var fontSize: CGFloat {
        didSet {
            UserDefaults.standard.set(Double(fontSize), forKey: "novel_reader_font_size")
        }
    }
    public var typographyPreset: NovelTypographyPreset {
        didSet {
            UserDefaults.standard.set(typographyPreset.rawValue, forKey: "novel_reader_typography_preset")
            lineSpacingRatio = typographyPreset.lineSpacingRatio
        }
    }
    public var lineSpacingRatio: CGFloat {
        didSet {
            UserDefaults.standard.set(Double(lineSpacingRatio), forKey: "novel_reader_line_spacing_ratio")
        }
    }
    public var readerTheme: Int {
        didSet {
            UserDefaults.standard.set(readerTheme, forKey: "novel_reader_theme")
            if readerTheme != 3 {
                lastDayTheme = readerTheme
            }
        }
    }
    public var lastDayTheme: Int {
        didSet {
            UserDefaults.standard.set(lastDayTheme, forKey: "novel_reader_last_day_theme")
        }
    }
    public var isVerticalScroll: Bool {
        didSet {
            UserDefaults.standard.set(isVerticalScroll, forKey: "novel_reader_vertical_scroll")
        }
    }
    public var isPageCurlEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isPageCurlEnabled, forKey: "novel_reader_page_curl_enabled")
        }
    }
    public var pageBrightness: Double {
        didSet {
            guard !isSyncingBrightnessFromSystem else { return }
            #if canImport(UIKit)
            AppBrightnessManager.shared.setAppBrightness(pageBrightness)
            #else
            UserDefaults.standard.set(pageBrightness, forKey: "novel_reader_page_brightness")
            #endif
        }
    }
    
    public init() {
        let savedFontSize = UserDefaults.standard.double(forKey: "novel_reader_font_size")
        if savedFontSize >= 12 && savedFontSize <= 40 {
            self.fontSize = CGFloat(round(savedFontSize))
        } else {
            self.fontSize = 18
        }
        
        let resolvedPreset: NovelTypographyPreset
        if UserDefaults.standard.object(forKey: "novel_reader_typography_preset") != nil,
           let preset = NovelTypographyPreset(rawValue: UserDefaults.standard.integer(forKey: "novel_reader_typography_preset")) {
            resolvedPreset = preset
        } else {
            resolvedPreset = .standard
        }
        self.typographyPreset = resolvedPreset
        self.lineSpacingRatio = resolvedPreset.lineSpacingRatio
        
        let savedTheme = UserDefaults.standard.integer(forKey: "novel_reader_theme")
        self.readerTheme = savedTheme
        let savedLastDay = UserDefaults.standard.integer(forKey: "novel_reader_last_day_theme")
        self.lastDayTheme = ((savedLastDay >= 0 && savedLastDay <= 2) || savedLastDay == 4) ? savedLastDay : (savedTheme != 3 ? savedTheme : 0)
        self.isVerticalScroll = UserDefaults.standard.bool(forKey: "novel_reader_vertical_scroll")
        
        if UserDefaults.standard.object(forKey: "novel_reader_page_curl_enabled") != nil {
            self.isPageCurlEnabled = UserDefaults.standard.bool(forKey: "novel_reader_page_curl_enabled")
        } else {
            self.isPageCurlEnabled = true
        }
        
        #if canImport(UIKit)
        self.pageBrightness = AppBrightnessManager.shared.appBrightness
        AppBrightnessManager.shared.onExternalBrightnessChanged = { [weak self] newBrightness in
            guard let self else { return }
            self.syncDisplayedBrightness(newBrightness)
        }
        #else
        if UserDefaults.standard.object(forKey: "novel_reader_page_brightness") != nil {
            let savedBrightness = UserDefaults.standard.double(forKey: "novel_reader_page_brightness")
            self.pageBrightness = min(max(savedBrightness, 0.05), 1.0)
        } else {
            self.pageBrightness = 1.0
        }
        #endif
    }
    
    /// 将系统环境光自动调节或当前屏幕真实亮度同步到 UI 状态，而不反向触发硬件亮度覆盖
    public func syncDisplayedBrightness(_ value: Double) {
        let clamped = min(max(value, 0.05), 1.0)
        guard abs(pageBrightness - clamped) > 0.003 else { return }
        isSyncingBrightnessFromSystem = true
        pageBrightness = clamped
        isSyncingBrightnessFromSystem = false
    }
    
    public func refreshBrightnessFromScreen() {
        #if canImport(UIKit)
        let actual = AppBrightnessManager.shared.currentEffectiveBrightness()
        syncDisplayedBrightness(actual)
        #endif
    }
    
    public func toggleDayNightMode() {
        if readerTheme == 3 {
            readerTheme = ((lastDayTheme >= 0 && lastDayTheme <= 2) || lastDayTheme == 4) ? lastDayTheme : 0
        } else {
            lastDayTheme = readerTheme
            readerTheme = 3
        }
    }
    
    public func openNovel(_ item: MediaItem) {
        #if canImport(UIKit)
        if ContextMenuStateTracker.shared.isMenuInteracting {
            ContextMenuStateTracker.shared.dismissActiveMenu()
            return
        }
        #endif
        AdaptiveHighRefreshManager.shared.boost(duration: 0.7)
        self.selectedNovel = item
        self.isReaderPresented = true
        StorageCoordinator.shared.recordNovelLastRead(id: item.id)
    }
    // [READER-MEDIA-ACTIONS-V2: START] 正文动作留在 ViewModel，不改变页面呈现状态。
    // MARK: - [DYNAMIC-ISLAND-ACTIONS: START 画中画视频无缝切片与随机音乐退出画中画逻辑]
    public func switchPiPVideo(to video: MediaItem) {
        guard isReaderPresented else { return }
        let videoEngine = VideoPlayerEngine.shared
        // 1. 若选择的是新视频，载入新片；若是同片且暂停，恢复播放
        if videoEngine.currentVideo?.id != video.id {
            videoEngine.loadVideo(video)
        } else if !videoEngine.isPlaying {
            videoEngine.play()
        }
        // 2. 严格锁定画中画状态，关闭全屏标志，避免任何全屏再退出的多余过渡动画
        videoEngine.isFullScreenPresented = false
        videoEngine.isPiPActive = true
        videoEngine.activeTabIndex = 0
    }
    
    public func playRandomMusicAndExitPiP() {
        guard isReaderPresented else { return }
        let videoEngine = VideoPlayerEngine.shared
        // 1. 退出画中画模式，平滑过渡让小说正文页全屏铺满
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            videoEngine.stopPiP(deactivateAudioSession: false)
        }
        
        // 2. 随机播放音乐列表中一首歌
        let musics = StorageCoordinator.shared.musicItems
        if let randomTrack = musics.randomElement() {
            NotificationCenter.default.post(name: .requestReaderMusicPlayback, object: randomTrack)
        } else {
            // 若列表为空，播放预设的纯音乐伴读旋律
            let fallbackTrack = MediaItem(
                type: .music,
                title: "轻柔伴读旋律",
                subtitle: "古典纯音乐伴读",
                fileFormat: "MP3",
                fileSizeDescription: "内置",
                duration: 180
            )
            NotificationCenter.default.post(name: .requestReaderMusicPlayback, object: fallbackTrack)
        }
    }
    // [DYNAMIC-ISLAND-ACTIONS: END 画中画视频无缝切片与随机音乐退出画中画逻辑]
    // [READER-MEDIA-ACTIONS-V2: END]

}

public struct NovelMainView: View {
    @Environment(\.phoneLayout) private var phoneLayout // [IPHONE-LAYOUT-V4]
    @State private var viewModel = NovelViewModel()
    @State private var importErrorMessage: String? = nil
    @State private var isErrorAlertPresented: Bool = false
    @State private var swipedNovelID: UUID? = nil
    @State private var readerHasBookmark = false
    @State private var isSharePoolPresented: Bool = false
    private var storage = StorageCoordinator.shared
    private var videoEngine = VideoPlayerEngine.shared
    private var searchCoordinator = FloatingSearchCoordinator.shared
    
    // [DYNAMIC-ISLAND-PROGRESS: 顶部安全区高度计算]
    private var windowSafeAreaTop: CGFloat { phoneLayout.safeTop }
    // [END DYNAMIC-ISLAND-PROGRESS]
    
    public init() {}
    
    public var body: some View {
        VStack(spacing: 0) {
            // 1. 若画中画处于激活状态且当前处于小说 Tab，顶端由画中画窗口唯一挂载填充满（避免后台保活 Tab 争抢播放器图层导致黑屏）
            if videoEngine.isPiPActive && videoEngine.activeTabIndex == 0 {
                VStack(spacing: 0) {
                    // [DYNAMIC-ISLAND-PROGRESS: 正文全屏阅读时，在画中画上方保留安全区黑底，供灵动岛环绕进度条展示]
                    if viewModel.isReaderPresented {
                        Color.black
                            .frame(height: windowSafeAreaTop)
                    }
                    // [END DYNAMIC-ISLAND-PROGRESS]
                    
                    DockedVideoPiPView(slot: .dockedNovel) {
                        viewModel.isReaderPresented = false
                        videoEngine.restoreFullScreen()
                    }
                }
                .transition(.asymmetric(
                    insertion: .move(edge: .top).combined(with: .opacity),
                    removal: .move(edge: .top).combined(with: .opacity)
                ))
            } else if viewModel.isReaderPresented {
                // 2. 若无画中画且处于阅读模式，顶部 title 栏完全隐藏
                EmptyView()
            } else {
                // 3. 正常书架状态，显示小说玻璃 title 顶栏
                GlassHeaderBar(
                    title: "小说",
                    accentColor: DSTheme.Colors.novelAccent,
                    weeklyValues: storage.weeklyStats[.novel],
                    weeklyTotalText: storage.weeklyHoursString(for: .novel),
                    trailingView: AnyView(importMenuButton)
                )
                .transition(.asymmetric(
                    insertion: .move(edge: .top).combined(with: .opacity),
                    removal: .move(edge: .top).combined(with: .opacity)
                ))
            }
            
            // 下方区域：若是正在阅读小说，展示小说正文；否则展示书架列表
            if viewModel.isReaderPresented, let novel = viewModel.selectedNovel {
                NovelReaderView(novel: novel, viewModel: viewModel)
                    .id(novel.id)
                    // READER-BACKGROUND-EXIT-V1: Fade the complete page, not its image/color layers separately.
                    .compositingGroup()
                    .transition(.opacity)
                    .zIndex(1)
            } else {
                ScrollView(showsIndicators: false) {
                    if filteredNovels.isEmpty {
                        VStack {
                            Spacer(minLength: 80)
                            GlassEmptyStateView(
                                iconName: searchCoordinator.searchText.isEmpty ? "book.pages" : "magnifyingglass",
                                title: searchCoordinator.searchText.isEmpty ? "书架空空如也" : "未找到匹配书籍",
                                subtitle: searchCoordinator.searchText.isEmpty ? "点击右上角「+ 导入」，从文件 / iCloud 或通过 Wi-Fi 传书添加小说" : "换个书名或作者名关键词试试吧",
                                actionTitle: searchCoordinator.searchText.isEmpty ? "从「文件」导入小说" : "清空搜索",
                                accentColor: DSTheme.Colors.novelAccent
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
                            ForEach(filteredNovels) { novel in
                                SwipeableRowContainer(
                                    isSwipedOpen: swipedNovelID == novel.id,
                                    cornerRadius: DSTheme.CornerRadius.card,
                                    onSwipeOpened: {
                                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                            swipedNovelID = novel.id
                                        }
                                    },
                                    onSwipeClosed: {
                                        if swipedNovelID == novel.id {
                                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                                swipedNovelID = nil
                                            }
                                        }
                                    },
                                    onDelete: {
                                        if swipedNovelID == novel.id {
                                            swipedNovelID = nil
                                        }
                                        NovelParserEngine.shared.removeCache(for: novel.id)
                                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                            storage.removeItem(novel)
                                        }
                                    },
                                    onTap: {
                                        #if canImport(UIKit)
                                        if ContextMenuStateTracker.shared.isMenuInteracting {
                                            ContextMenuStateTracker.shared.dismissActiveMenu()
                                            return
                                        }
                                        #endif
                                        if swipedNovelID != nil {
                                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                                swipedNovelID = nil
                                            }
                                        } else {
                                            viewModel.openNovel(novel)
                                        }
                                    }
                                ) {
                                    NovelBookCard(
                                        item: novel,
                                        isRecentlyRead: novel.id == storage.lastReadNovelID
                                    )
                                }
                                .contextMenu {
                                    Button(role: .destructive) {
                                        NovelParserEngine.shared.removeCache(for: novel.id)
                                        storage.removeItem(novel)
                                    } label: {
                                        Label("删除图书", systemImage: "trash")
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
                .scrollDisabled(filteredNovels.isEmpty || isSharePoolPresented)
                // POND-V7: An effect over the bookshelf, bounded by the existing title and Tab bar.
                .overlay {
                    if isSharePoolPresented {
                        NovelSharePoolMainView(isPresented: $isSharePoolPresented, isInlineEffect: true)
                            .padding(.bottom, phoneLayout.tabHeight + DSTheme.Spacing.md)
                            .transition(.opacity)
                    }
                }
            }
        }
        .onChange(of: videoEngine.activeTabIndex) { _, tab in
            if tab != 0 { isSharePoolPresented = false }
        }
        .onChange(of: viewModel.isReaderPresented) { _, reading in
            if reading { isSharePoolPresented = false }
        }
        .onAppear {
            NovelParserEngine.shared.prewarmCache(for: storage.novelItems.map(\.id))
        }
        .fileImporter(
            isPresented: $viewModel.isFileImporterPresented,
            allowedContentTypes: [
                .plainText,
                .text,
                UTType(filenameExtension: "epub") ?? .data,
                UTType(filenameExtension: "txt") ?? .plainText,
                UTType(filenameExtension: "md") ?? .plainText
            ],
            allowsMultipleSelection: true
        ) { result in
            handleFileImport(result)
        }
        .sheet(isPresented: $viewModel.isImportGuidePresented) {
            InfuseImportGuideSheet(mediaType: .novel) { selectedChannel in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    triggerImportChannel(selectedChannel)
                }
            }
        }
        .sheet(isPresented: $viewModel.isWiFiTransferPresented) {
            InfuseWiFiTransferSheet(mediaType: .novel) { uploadedURL in
                let item = registerUploadedSandboxNovel(at: uploadedURL, sourcePrefix: "Wi-Fi 无线传书")
                await storage.importItem(item)
            }
        }
        .alert("小说导入提示", isPresented: $isErrorAlertPresented) {
            Button("我知道了", role: .cancel) {}
        } message: {
            Text(importErrorMessage ?? "未能成功导入选中的小说文件")
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: videoEngine.isPiPActive)
        // [DYNAMIC-ISLAND-PROGRESS: 当处于正文阅读模式时全屏忽略安全区，使顶部灵动岛浮层坐标原点严格贴合物理屏幕 (y=0)]
        .ignoresSafeArea(edges: viewModel.isReaderPresented ? .all : [])
        .onPreferenceChange(NovelReaderBookmarkPreference.self) { readerHasBookmark = $0 }
        .overlay {
            if viewModel.isReaderPresented && readerHasBookmark {
                NovelReaderBookmarkMarker()
            }
        }
        // [END DYNAMIC-ISLAND-PROGRESS]
        // [DYNAMIC-ISLAND-PROGRESS: START 灵动岛画中画视频进度条顶层注入]
        // [ISLAND-15PRO-POSITION-V1] 仅调整 overlay 的对齐，不改变正文和画中画布局。
        .overlay(alignment: .topLeading) {
            if videoEngine.isPiPActive && viewModel.isReaderPresented {
                DynamicIslandVideoProgressBar(
                    progress: videoEngine.isPlaybackEnded ? 1.0 : videoEngine.progress,
                    isDarkMode: viewModel.readerTheme == 3,
                    onSelectVideo: { video in
                        viewModel.switchPiPVideo(to: video)
                    },
                    onPlayMusicTap: {
                        viewModel.playRandomMusicAndExitPiP()
                    }
                )
                .transition(.opacity)
            }
        }
        // [DYNAMIC-ISLAND-PROGRESS: END 灵动岛画中画视频进度条顶层注入]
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
            
            // 3. Wi-Fi 浏览器无线传书
            Button {
                viewModel.isWiFiTransferPresented = true
            } label: {
                Label("Wi-Fi 浏览器无线传书", systemImage: "wifi.router.fill")
            }
            
            Divider()
            
            // 4. 水月分享池 (3D 荷塘与字句分享)
            Button {
                withAnimation(.easeInOut(duration: 0.45)) {
                    isSharePoolPresented.toggle()
                }
            } label: {
                Label("分享池", systemImage: "water.waves")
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
        case .networkShareNAS, .streamURLOrM3U, .scanSharedFolder:
            // Novel imports are limited to Files/iCloud and Wi-Fi transfer.
            break
        }
    }
    
    private var filteredNovels: [MediaItem] {
        let baseList: [MediaItem]
        let query = searchCoordinator.searchText
        if query.isEmpty {
            baseList = storage.novelItems
        } else {
            baseList = storage.novelItems.filter {
                $0.title.localizedCaseInsensitiveContains(query) ||
                $0.subtitle.localizedCaseInsensitiveContains(query)
            }
        }
        
        // 需求：最后阅读的书只能放到列表第一行
        if let lastID = storage.lastReadNovelID,
           let lastIndex = baseList.firstIndex(where: { $0.id == lastID }) {
            var reordered = baseList
            let lastReadItem = reordered.remove(at: lastIndex)
            reordered.insert(lastReadItem, at: 0)
            return reordered
        }
        return baseList
    }
    
    /// 根据文件字节大小极速估算字数描述（免读取全文、零正则扫描，实现秒级入库；首次点开阅读时再回写精确章节数与字数）
    private nonisolated static func makeFastNovelMediaItem(
        destURL: URL,
        relPath: String,
        sizeStr: String,
        sourcePrefix: String
    ) -> MediaItem {
        let sizeBytes = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
        // 中文 TXT 常见为 UTF-8（约 3 字节/字）或 GB18030（约 2 字节/字），折中按 2.6 字节估算字数作为初始展示
        let estimatedWords = max(Int(Double(sizeBytes) / 2.6), 100)
        let wordsDesc = estimatedWords > 10000 ? "约 \(estimatedWords / 10000) 万字" : "约 \(estimatedWords) 字"
        let bookTitle = destURL.deletingPathExtension().lastPathComponent
        let ext = destURL.pathExtension.uppercased()
        return MediaItem(
            type: .novel,
            title: bookTitle,
            subtitle: "\(sourcePrefix) · \(wordsDesc)",
            fileFormat: ext.isEmpty ? "TXT" : ext,
            fileSizeDescription: sizeStr,
            progress: 0.0,
            progressDescription: "未读 · 0%",
            coverSymbol: "book.pages.fill",
            localRelativePath: relPath
        )
    }
    
    private func registerUploadedSandboxNovel(at destURL: URL, sourcePrefix: String) -> MediaItem {
        let sizeBytes = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
        let sizeStr = ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        let relPath = "ImportedMedia/Novels/\(destURL.lastPathComponent)"
        return Self.makeFastNovelMediaItem(
            destURL: destURL,
            relPath: relPath,
            sizeStr: sizeStr,
            sourcePrefix: sourcePrefix
        )
    }
    
    private func scanSharedNovelDirectories() {
        let fm = FileManager.default
        guard let docsDir = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let novelsDir = docsDir.appendingPathComponent("ImportedMedia/Novels", isDirectory: true)
        try? fm.createDirectory(at: novelsDir, withIntermediateDirectories: true)
        
        let validExts: Set<String> = ["txt", "epub", "md", "text"]
        var discoveredItems: [MediaItem] = []
        var existingPaths = Set(storage.novelItems.compactMap { $0.localRelativePath })
        
        // 1. 扫描 Documents 根目录（Finder / iTunes 文件共享拖入或 AirDrop 存入）
        if let rootFiles = try? fm.contentsOfDirectory(at: docsDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for fileURL in rootFiles {
                let ext = fileURL.pathExtension.lowercased()
                guard validExts.contains(ext) else { continue }
                guard let destURL = try? FileImportService.shared.moveSharedImport(from: fileURL, to: novelsDir) else { continue }
                let relPath = "ImportedMedia/Novels/\(destURL.lastPathComponent)"
                if !existingPaths.contains(relPath) {
                    existingPaths.insert(relPath)
                    discoveredItems.append(registerUploadedSandboxNovel(at: destURL, sourcePrefix: "共享目录扫描"))
                }
            }
        }
        
        // 2. 扫描 ImportedMedia/Novels 子目录中尚未入库的小说文件
        if let subFiles = try? fm.contentsOfDirectory(at: novelsDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for fileURL in subFiles {
                let ext = fileURL.pathExtension.lowercased()
                guard validExts.contains(ext) else { continue }
                let relPath = "ImportedMedia/Novels/\(fileURL.lastPathComponent)"
                if !existingPaths.contains(relPath) {
                    discoveredItems.append(registerUploadedSandboxNovel(at: fileURL, sourcePrefix: "本地书库扫描"))
                }
            }
        }
        
        if !discoveredItems.isEmpty {
            Task { await storage.importItems(discoveredItems) }
        } else {
            importErrorMessage = "已完成共享目录扫描，暂未发现尚未入库的新小说（支持将 .txt / .epub / .md 放入应用「文件共享」目录）。"
            isErrorAlertPresented = true
        }
    }
    
    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            viewModel.isImporting = true
            // 纯竞品极速导入模式：后台并发执行沙盒文件拷贝 + 零全文读取/零正则分章 + 单次批量入库
            // 分章与编码解析延后至用户首次点开某本小说时按需执行并持久化缓存
            Task.detached(priority: .userInitiated) {
                var importedEntries: [(Int, MediaItem)] = []
                var firstError: Error?
                
                await withTaskGroup(of: (Int, Result<MediaItem, Error>).self) { group in
                    for (index, url) in urls.enumerated() {
                        group.addTask(priority: .userInitiated) {
                            do {
                                let (destURL, relPath, sizeStr) = try FileImportService.shared.copyFileToSandbox(from: url, for: .novel)
                                var item = Self.makeFastNovelMediaItem(
                                    destURL: destURL,
                                    relPath: relPath,
                                    sizeStr: sizeStr,
                                    sourcePrefix: "本地导入"
                                )
                                item.importFileName = url.lastPathComponent
                                return (index, .success(item))
                            } catch {
                                return (index, .failure(error))
                            }
                        }
                    }
                    
                    for await (index, taskResult) in group {
                        switch taskResult {
                        case .success(let item):
                            importedEntries.append((index, item))
                        case .failure(let error):
                            print("[NovelMainView] 导入小说失败: \(error)")
                            if firstError == nil {
                                firstError = error
                            }
                        }
                    }
                }
                
                importedEntries.sort { $0.0 < $1.0 }
                let capturedError = firstError
                
                let stagedIDs = Set(importedEntries.compactMap { index, item in
                    item.resolvedPlaybackURL?.standardizedFileURL != urls[index].standardizedFileURL ? item.id : nil
                })
                await storage.importItems(importedEntries.map { $0.1 }, stagedCopyIDs: stagedIDs)
                await MainActor.run {
                    viewModel.isImporting = false
                    if let error = capturedError {
                        importErrorMessage = FileImportService.friendlyErrorMessage(from: error)
                        isErrorAlertPresented = true
                    }
                }
            }
        case .failure(let error):
            print("[NovelMainView] 文件选择错误: \(error)")
            importErrorMessage = FileImportService.friendlyErrorMessage(from: error)
            isErrorAlertPresented = true
        }
    }
}

// MARK: - 书籍列表卡片
struct NovelBookCard: View {
    let item: MediaItem
    var isRecentlyRead: Bool = false
    
    var body: some View {
        HStack(spacing: DSTheme.Spacing.md) {
            // 封面
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md)
                    .fill(
                        LinearGradient(
                            colors: [DSTheme.Colors.novelAccent.opacity(0.85), DSTheme.Colors.novelAccent.opacity(0.4)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: item.coverSymbol)
                    .font(.system(size: 26))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                
                // 需求：最后阅读的书在封面上增加最近阅读角标
                if isRecentlyRead {
                    Text("最近阅读")
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2.5)
                        .background(
                            UnevenRoundedRectangle(
                                topLeadingRadius: DSTheme.CornerRadius.md,
                                bottomLeadingRadius: 0,
                                bottomTrailingRadius: 6,
                                topTrailingRadius: 0
                            )
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 1.0, green: 0.42, blue: 0.20), Color(red: 0.95, green: 0.22, blue: 0.28)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        )
                        .shadow(color: Color.black.opacity(0.25), radius: 2, x: 0, y: 1)
                }
            }
            .frame(width: 58, height: 76)
            .clipShape(RoundedRectangle(cornerRadius: DSTheme.CornerRadius.md))
            .shadow(color: DSTheme.Colors.novelAccent.opacity(0.3), radius: 5, x: 0, y: 3)
            
            // 信息
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(item.title)
                        .font(.system(.headline, design: .rounded, weight: .bold))
                        .foregroundStyle(DSTheme.Colors.primaryText)
                        .lineLimit(1)
                    if item.isFavorite {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(DSTheme.Colors.novelAccent)
                    }
                    Spacer()
                    Text(item.fileFormat)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(DSTheme.Colors.novelAccent.opacity(0.18), in: Capsule())
                        .foregroundStyle(DSTheme.Colors.novelAccent)
                }
                
                Text(item.subtitle)
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(DSTheme.Colors.secondaryText)
                    .lineLimit(1)
                
                HStack(spacing: 8) {
                    // 左侧进度条：固定宽度 52，保证自身和右侧不被挤压变形
                    ProgressView(value: item.progress)
                        .tint(DSTheme.Colors.novelAccent)
                        .frame(width: 52)
                    
                    // 中间阅读进度：优先保证单行不换行，章节名超长时以 ... 截断，百分比完整显示在尾部
                    progressDescriptionView(for: item.progressDescription)
                    
                    Spacer(minLength: 4)
                    
                    // 右侧文件大小：固定宽度不被压缩
                    Text(item.fileSizeDescription)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(DSTheme.Colors.tertiaryText)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .padding(DSTheme.Spacing.md)
        // 关键：底层添加系统背景色实体底板，彻底阻断任何底层颜色反渗
        .background(
            RoundedRectangle(cornerRadius: DSTheme.CornerRadius.card)
                .fill(DSTheme.Colors.background)
        )
        .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
    }
    
    @ViewBuilder
    private func progressDescriptionView(for description: String) -> some View {
        let clean = description
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        if let dotRange = clean.range(of: " · ", options: .backwards) {
            let titlePart = String(clean[..<dotRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            let percentPart = String(clean[dotRange.lowerBound...]) // 包含 " · XX%"
            
            HStack(spacing: 0) {
                Text(titlePart)
                    .lineLimit(1)
                    .truncationMode(.tail)
                
                Text(percentPart)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .font(.system(size: 11, design: .rounded))
            .foregroundStyle(DSTheme.Colors.secondaryText)
            .lineLimit(1)
        } else {
            Text(clean)
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(DSTheme.Colors.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}

// MARK: - 真实纸质书单页排版视图 (NovelSinglePagePaperView)
struct NovelSinglePagePaperView: View {
    let content: String
    let chapterTitle: String
    let pageIndex: Int
    let totalPages: Int
    let novelTitle: String
    let progressPercentage: Int
    let fontSize: CGFloat
    let lineSpacingRatio: CGFloat
    var typographyPreset: NovelTypographyPreset = .standard
    let textColor: Color
    let backgroundColor: Color
    let fullPageSize: CGSize
    let textContainerSize: CGSize
    let topHeaderPad: CGFloat
    let bottomFooterPad: CGFloat
    var usesCustomBackground: Bool = false
    var underlines: [NovelUnderline] = []
    var corrections: [NovelTextCorrection] = []
    var rubies: [NovelRubyAnnotation] = []
    var selectionSession: NovelSelectionSession? = nil
    var onBackgroundTap: ((CGPoint) -> Void)? = nil
    var onSelectionCompleted: ((String, NSRange, CGRect) -> Void)? = nil
    var onSelectionCleared: (() -> Void)? = nil
    var onSelectionDragStateChanged: ((Bool) -> Void)? = nil
    var onUnderlineTapped: ((NovelUnderline, CGRect) -> Void)? = nil
    var onCorrectionTapped: ((NovelTextCorrection, CGRect) -> Void)? = nil
    var onRubyTapped: ((NovelRubyAnnotation, CGRect) -> Void)? = nil
    
    var body: some View {
        let printWidth = floor(max(textContainerSize.width - 48, 80))
        let printHeight = floor(max(textContainerSize.height - 34, 60))
        
        ZStack(alignment: .topLeading) {
            // 1. 真实全屏纸张底色（涵盖顶部状态栏与底部安全区）
            NovelReaderBackgroundSurface(baseColor: backgroundColor, usesCustom: usesCustomBackground)
            
            // 2. 实体书脊装订暗影（贯穿全屏高度，翻页时随整页纸张完整卷起）
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.12), location: 0.0),
                    .init(color: Color.black.opacity(0.04), location: 0.5),
                    .init(color: Color.clear, location: 1.0)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 18)
            .allowsHitTesting(false)
            
            // 3. 完整纸面排版：顶部页眉 + 中间正文 + 底部页脚统一印制在同一张全屏书页上，完整参与 3D 翻页
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(chapterTitle)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(textColor.opacity(0.5))
                        .lineLimit(1)
                    Spacer()
                    Text("第 \(pageIndex + 1) / \(max(totalPages, 1)) 页")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(textColor.opacity(0.5))
                }
                .frame(height: 16)
                .padding(.horizontal, 24)
                .padding(.top, topHeaderPad)
                .padding(.bottom, 6)
                
                // 正文排版：接入升级版支持手指持续长按滑动选中与划线渲染的 CoreText 画布
                #if canImport(UIKit)
                NovelCoreTextPageView(
                    text: content,
                    fontSize: fontSize,
                    lineSpacing: fontSize * lineSpacingRatio,
                    typographyPreset: typographyPreset,
                    textColor: textColor,
                    printWidth: printWidth,
                    underlines: underlines,
                    corrections: corrections,
                    rubies: rubies,
                    selectionSession: selectionSession,
                    onBackgroundTap: onBackgroundTap,
                    onSelectionCompleted: onSelectionCompleted,
                    onSelectionCleared: onSelectionCleared,
                    onSelectionDragStateChanged: onSelectionDragStateChanged,
                    onUnderlineTapped: onUnderlineTapped,
                    onCorrectionTapped: onCorrectionTapped,
                    onRubyTapped: onRubyTapped
                )
                .frame(width: printWidth, height: printHeight, alignment: .topLeading)
                .padding(.horizontal, 24)
                .padding(.top, DSTheme.NovelSelection.canvasTopInset)
                .padding(.bottom, 16)
                .frame(width: textContainerSize.width, height: textContainerSize.height, alignment: .topLeading)
                #else
                Text(content)
                    .font(.system(size: fontSize, weight: .regular, design: .serif))
                    .lineSpacing(fontSize * lineSpacingRatio)
                    .foregroundStyle(textColor)
                    .frame(width: printWidth, height: printHeight, alignment: .topLeading)
                    .padding(.horizontal, 24)
                    .padding(.top, 18)
                    .padding(.bottom, 16)
                    .frame(width: textContainerSize.width, height: textContainerSize.height, alignment: .topLeading)
                #endif
                
                HStack {
                    Text(novelTitle)
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(textColor.opacity(0.4))
                        .lineLimit(1)
                    Spacer()
                    Text("进度 \(progressPercentage)%")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(textColor.opacity(0.4))
                }
                .frame(height: 14)
                .padding(.horizontal, 24)
                .padding(.top, 4)
                .padding(.bottom, bottomFooterPad)
            }
            .frame(width: fullPageSize.width, height: fullPageSize.height, alignment: .topLeading)
        }
        .frame(width: fullPageSize.width, height: fullPageSize.height)
        .ignoresSafeArea()
        .clipped()
    }
}

private enum NativePageTurnDirection: Equatable {
    case forward
    case backward
}

#if canImport(UIKit)
private struct NovelPageTurnPage: Equatable {
    let chapterIndex: Int
    let chapterTitle: String
    let pageIndex: Int
    let totalPages: Int
    let progressPercentage: Int
    let content: String
    let chapterOffset: Int?

    var id: String {
        "\(chapterIndex):\(pageIndex)"
    }
}

/// UIKit 原生仿真卷页容器 (UIPageViewController)
/// 完整接入全屏尺寸与动态章节分页数据源，使上下状态栏与页眉页脚完整参与 3D 仿真卷页，彻底消除裁剪感
@MainActor
private struct NativeNovelPageCurlView: UIViewControllerRepresentable {
    let bookID: UUID
    let novelTitle: String
    let chapters: [NovelChapter]
    let currentChapterIndex: Int
    let currentPageIndex: Int
    let currentPages: [String]
    let fullPageSize: CGSize
    let textContainerSize: CGSize
    let topHeaderPad: CGFloat
    let bottomFooterPad: CGFloat
    let fontSize: CGFloat
    let lineSpacingRatio: CGFloat
    let typographyPreset: NovelTypographyPreset
    let textColor: Color
    let backgroundColor: Color
    let requestID: Int
    let requestDirection: NativePageTurnDirection
    let onPageChanged: (Int, Int) -> Void
    var usesCustomBackground: Bool = false
    var selectionSession: NovelSelectionSession? = nil
    var showsSystemStatusBar: Bool = false
    var onBackgroundTap: ((CGPoint) -> Void)? = nil
    var onSelectionCompleted: ((String, NSRange, CGRect) -> Void)? = nil
    var onSelectionCleared: (() -> Void)? = nil
    var onSelectionDragStateChanged: ((Bool) -> Void)? = nil
    var isSelectingText: Bool = false
    var hasActiveSelection: Bool = false
    var lastSelectionFinishedTimestamp: Date = .distantPast
    var onUnderlineTapped: ((NovelUnderline, CGRect) -> Void)? = nil
    var onCorrectionTapped: ((NovelTextCorrection, CGRect) -> Void)? = nil
    var onRubyTapped: ((NovelRubyAnnotation, CGRect) -> Void)? = nil
    var underlineTrigger: UUID = UUID()

    /// 排版缓存 Key：仅依赖真实影响排版的尺寸、字号、行距、预设与章节数，不依赖 currentPages.count，
    /// 彻底杜绝跨章翻页完成瞬间因新旧章总页数不同而清空缓存并触发二次跳变
    var layoutCacheKey: String {
        "\(Int(floor(fullPageSize.width)))_\(Int(floor(fullPageSize.height)))_\(Int(floor(textContainerSize.width)))_\(Int(floor(textContainerSize.height)))_\(Int(floor(topHeaderPad)))_\(Int(floor(bottomFooterPad)))_\(Int(round(fontSize * 10)))_\(Int(round(lineSpacingRatio * 100)))_p\(typographyPreset.rawValue)_\(chapters.count)"
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let options: [UIPageViewController.OptionsKey: Any] = [
            .spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)
        ]
        let controller = UIPageViewController(
            transitionStyle: .pageCurl,
            navigationOrientation: .horizontal,
            options: options
        )
        controller.isDoubleSided = false
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        controller.view.backgroundColor = .clear
        controller.view.isOpaque = false
        controller.view.insetsLayoutMarginsFromSafeArea = false
        
        // 禁用 UIPageViewController(transitionStyle: .pageCurl) 默认附带的边缘点击手势 (UITapGestureRecognizer)
        // 仅保留滑动卷页手势 (UIPanGestureRecognizer)，点击翻页统一由外层 SwiftUI 的 handleTapGesture 驱动，
        // 根除单次点击同时触发 UIKit 内置 Tap 与 SwiftUI Tap 导致的二次翻页/回跳问题
        for recognizer in controller.gestureRecognizers {
            if recognizer is UITapGestureRecognizer {
                recognizer.isEnabled = false
            } else if recognizer is UIPanGestureRecognizer {
                // READER-SWIPE-V1: Use the whole page as the public UIKit gesture surface.
                controller.view.addGestureRecognizer(recognizer)
            }
        }
        
        let initialVC = context.coordinator.controller(for: currentChapterIndex, page: currentPageIndex)
        controller.setViewControllers(
            [initialVC],
            direction: .forward,
            animated: false
        )
        return controller
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        for host in coordinator.controllers.values { host.showsSystemStatusBar = showsSystemStatusBar }

        let isSuppressed = isSelectingText || hasActiveSelection || selectionSession?.hasSelection == true ||
            selectionSession?.isDragging == true || selectionSession?.isConsumingTouch == true
        for recognizer in controller.gestureRecognizers {
            if recognizer is UITapGestureRecognizer, recognizer.isEnabled {
                recognizer.isEnabled = false
            }
            if recognizer is UIPanGestureRecognizer {
                recognizer.isEnabled = !isSuppressed
            }
        }
        
        // 后台/非激活态快照期间跳过 UIPageViewController 卷页控制器的视图重置，避免触发 UIKit.inProcessAnimationManager (AnimationKit) 信号量死锁
        if UIApplication.shared.applicationState != .active,
           let existingVCs = controller.viewControllers,
           !existingVCs.isEmpty {
            return
        }

        // 1. 检查排版参数 (字号、行距、预设、全屏尺寸、正文容器尺寸) 是否发生改变，若改变则重置排版与控制器缓存
        let currentKey = layoutCacheKey
        let currentStyleKey = "\(textColor)_\(backgroundColor)_\(usesCustomBackground)_\(usesCustomBackground ? NovelReaderBackgroundStore.shared.revision.uuidString : "")"
        if coordinator.cacheKey != currentKey {
            coordinator.cacheKey = currentKey
            coordinator.styleKey = currentStyleKey
            coordinator.chapterPagesCache.removeAll()
            coordinator.controllers.removeAll()
            coordinator.lastFontSize = fontSize
            coordinator.lastLineSpacingRatio = lineSpacingRatio
            coordinator.lastContainerSize = textContainerSize
            
            let targetVC = coordinator.controller(for: currentChapterIndex, page: currentPageIndex)
            controller.setViewControllers([targetVC], direction: .forward, animated: false)
            return
        }

        // 2. 仅在主题颜色或划线/修正真正发生改变时才刷新缓存控制器的样式，并重新载入当前页面
        if coordinator.styleKey != currentStyleKey || coordinator.lastUnderlineTrigger != underlineTrigger {
            coordinator.styleKey = currentStyleKey
            coordinator.lastUnderlineTrigger = underlineTrigger
            coordinator.chapterPagesCache.removeAll()
            coordinator.controllers.removeAll()
            let currentVC = coordinator.controller(for: currentChapterIndex, page: currentPageIndex)
            controller.setViewControllers([currentVC], direction: .forward, animated: false)
        }

        // 3. 处理程序化翻页请求 (例如点击屏幕左右边缘触发翻页)
        if requestID != coordinator.lastRequestID {
            coordinator.lastRequestID = requestID
            guard requestID > 0, !isSuppressed, selectionSession?.blocksPageTurn != true,
                  !coordinator.isProgrammaticTurn, !coordinator.isInteractiveTransitioning else { return }
            
            let visibleHost = controller.viewControllers?.first as? NovelPageHostingController
            let baseChapter = visibleHost?.chapterIndex ?? currentChapterIndex
            let basePage = visibleHost?.pageIndex ?? currentPageIndex
            
            guard let targetLocation = (requestDirection == .forward)
                ? coordinator.nextPageLocation(after: baseChapter, pageIndex: basePage)
                : coordinator.previousPageLocation(before: baseChapter, pageIndex: basePage)
            else { return }
            
            let targetVC = coordinator.controller(for: targetLocation.chapter, page: targetLocation.page)
            coordinator.isProgrammaticTurn = true
            controller.setViewControllers(
                [targetVC],
                direction: requestDirection == .forward ? .forward : .reverse,
                animated: true
            ) { [weak coordinator, weak controller] _ in
                guard let coordinator else { return }
                coordinator.isProgrammaticTurn = false
                let actualHost = (controller?.viewControllers?.first as? NovelPageHostingController) ?? targetVC
                coordinator.parent.onPageChanged(actualHost.chapterIndex, actualHost.pageIndex)
            }
            return
        }

        // 4. 用户正在手势操作或正在翻页动画中，绝不能打断 UIPageViewController 内部状态
        if coordinator.isInteractiveTransitioning || coordinator.isProgrammaticTurn {
            return
        }

        // 5. 若当前屏幕上展示的页面与外部状态已完全一致，直接跳过
        if let visibleHost = controller.viewControllers?.first as? NovelPageHostingController {
            if visibleHost.chapterIndex == currentChapterIndex && visibleHost.pageIndex == currentPageIndex {
                return
            }
        }

        // 6. 外部发生了非手势跳转 (如切换章节、拖拽进度条、搜索结果跳转)，以无动画方式直接对齐
        let currentVC = coordinator.controller(for: currentChapterIndex, page: currentPageIndex)
        controller.setViewControllers([currentVC], direction: .forward, animated: false)
    }

    func makePageView(_ page: NovelPageTurnPage) -> NovelSinglePagePaperView {
        let pageUnderlines = NovelUnderlineManager.shared.getUnderlines(
            for: bookID,
            chapterIndex: page.chapterIndex,
            pageIndex: page.pageIndex
        )
        let pageCorrections = NovelCorrectionManager.shared.correctionsForPage(
            bookID: bookID, chapterIndex: page.chapterIndex, pageText: page.content,
            pageOffset: page.chapterOffset, pageIndex: page.pageIndex
        )
        let pageRubies = NovelCorrectionManager.shared.getRubies(
            for: bookID,
            chapterIndex: page.chapterIndex,
            pageIndex: page.pageIndex
        )
        return NovelSinglePagePaperView(
            content: page.content,
            chapterTitle: page.chapterTitle,
            pageIndex: page.pageIndex,
            totalPages: page.totalPages,
            novelTitle: novelTitle,
            progressPercentage: page.progressPercentage,
            fontSize: fontSize,
            lineSpacingRatio: lineSpacingRatio,
            typographyPreset: typographyPreset,
            textColor: textColor,
            backgroundColor: backgroundColor,
            fullPageSize: fullPageSize,
            textContainerSize: textContainerSize,
            topHeaderPad: topHeaderPad,
            bottomFooterPad: bottomFooterPad,
            usesCustomBackground: usesCustomBackground,
            underlines: pageUnderlines,
            corrections: pageCorrections,
            rubies: pageRubies,
            selectionSession: selectionSession,
            onBackgroundTap: onBackgroundTap,
            onSelectionCompleted: onSelectionCompleted,
            onSelectionCleared: onSelectionCleared,
            onSelectionDragStateChanged: onSelectionDragStateChanged,
            onUnderlineTapped: onUnderlineTapped,
            onCorrectionTapped: onCorrectionTapped,
            onRubyTapped: onRubyTapped
        )
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: NativeNovelPageCurlView
        var controllers: [String: NovelPageHostingController] = [:]
        var chapterPagesCache: [Int: [String]] = [:]
        var cacheKey: String = ""
        var styleKey: String = ""
        var lastFontSize: CGFloat = 0
        var lastLineSpacingRatio: CGFloat = 0
        var lastContainerSize: CGSize = .zero
        var lastRequestID = 0
        var lastUnderlineTrigger: UUID? = nil
        var isProgrammaticTurn = false
        var isInteractiveTransitioning = false

        init(parent: NativeNovelPageCurlView) {
            self.parent = parent
            self.lastFontSize = parent.fontSize
            self.lastLineSpacingRatio = parent.lineSpacingRatio
            self.lastContainerSize = parent.textContainerSize
            self.cacheKey = parent.layoutCacheKey
            self.styleKey = "\(parent.textColor)_\(parent.backgroundColor)_\(parent.usesCustomBackground)_\(parent.usesCustomBackground ? NovelReaderBackgroundStore.shared.revision.uuidString : "")"
            self.lastRequestID = parent.requestID
            self.lastUnderlineTrigger = parent.underlineTrigger
        }

        func pagesForChapter(_ chapterIndex: Int) -> [String] {
            guard chapterIndex >= 0 && chapterIndex < parent.chapters.count else { return [] }
            
            // 优先命中当前排版参数下的章节分页缓存，确保翻页动画中与翻页完成后的分页结果 100% 一致
            if let cached = chapterPagesCache[chapterIndex], !cached.isEmpty {
                return cached
            }
            
            let printableSize = CGSize(
                width: floor(max(parent.textContainerSize.width - 48, 80)),
                height: floor(max(parent.textContainerSize.height - 34, 60))
            )
            let lineSpacing = parent.fontSize * parent.lineSpacingRatio
            let pages = NovelParserEngine.shared.paginate(
                chapter: parent.chapters[chapterIndex],
                bookID: parent.bookID,
                containerSize: printableSize,
                fontSize: parent.fontSize,
                lineSpacing: lineSpacing,
                typographyPreset: parent.typographyPreset
            )
            chapterPagesCache[chapterIndex] = pages
            return pages
        }

        func totalPages(for chapterIndex: Int) -> Int {
            max(pagesForChapter(chapterIndex).count, 1)
        }

        func pageContent(for chapterIndex: Int, pageIndex: Int) -> String {
            let pages = pagesForChapter(chapterIndex)
            if pageIndex >= 0 && pageIndex < pages.count {
                return pages[pageIndex]
            }
            return ""
        }

        func nextPageLocation(after chapterIndex: Int, pageIndex: Int) -> (chapter: Int, page: Int)? {
            let count = totalPages(for: chapterIndex)
            if pageIndex + 1 < count {
                return (chapterIndex, pageIndex + 1)
            } else if chapterIndex + 1 < parent.chapters.count {
                return (chapterIndex + 1, 0)
            }
            return nil
        }

        func previousPageLocation(before chapterIndex: Int, pageIndex: Int) -> (chapter: Int, page: Int)? {
            if pageIndex > 0 {
                return (chapterIndex, pageIndex - 1)
            } else if chapterIndex > 0 {
                let prevChapter = chapterIndex - 1
                let prevCount = totalPages(for: prevChapter)
                return (prevChapter, max(prevCount - 1, 0))
            }
            return nil
        }

        func controller(for chapterIndex: Int, page pageIndex: Int) -> NovelPageHostingController {
            let pages = pagesForChapter(chapterIndex)
            let total = max(pages.count, 1)
            let safePageIdx = min(max(pageIndex, 0), total - 1)
            let key = "\(chapterIndex):\(safePageIdx)"
            let content = (safePageIdx < pages.count) ? pages[safePageIdx] : ""
            let chapterTitle = (chapterIndex >= 0 && chapterIndex < parent.chapters.count)
                ? parent.chapters[chapterIndex].title
                : parent.novelTitle
            let totalChapters = max(parent.chapters.count, 1)
            let chapterRatio = Double(chapterIndex) / Double(totalChapters)
            let pageRatio = (Double(safePageIdx) / Double(total)) / Double(totalChapters)
            let progressPct = min(Int((chapterRatio + pageRatio) * 100), 100)

            let page = NovelPageTurnPage(
                chapterIndex: chapterIndex,
                chapterTitle: chapterTitle,
                pageIndex: safePageIdx,
                totalPages: total,
                progressPercentage: progressPct,
                content: content,
                chapterOffset: NovelCorrectionManager.shared.pageOffset(in: parent.chapters[chapterIndex].content, pages: pages, index: safePageIdx)
            )

            if let existing = controllers[key] {
                if existing.page != page {
                    existing.page = page
                    existing.rootView = parent.makePageView(page)
                }
                return existing
            }

            let hosted = NovelPageHostingController(page: page, rootView: parent.makePageView(page))
            hosted.showsSystemStatusBar = parent.showsSystemStatusBar
            hosted.view.backgroundColor = .clear
            hosted.view.insetsLayoutMarginsFromSafeArea = false
            hosted.view.isOpaque = false
            controllers[key] = hosted
            return hosted
        }

        func pruneCacheIfNeeded(currentChapter: Int, currentPage: Int, activeControllers: [UIViewController]) {
            guard controllers.count > 30 else { return }
            let activeSet = Set(activeControllers.compactMap { $0 as? NovelPageHostingController })
            controllers = controllers.filter { _, host in
                if activeSet.contains(host) { return true }
                if host.chapterIndex == currentChapter && abs(host.pageIndex - currentPage) <= 10 {
                    return true
                }
                if abs(host.chapterIndex - currentChapter) <= 1 && abs(host.pageIndex - currentPage) <= 5 {
                    return true
                }
                return false
            }
        }

        // MARK: - UIPageViewControllerDataSource
        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerBefore viewController: UIViewController) -> UIViewController? {
            guard !parent.hasActiveSelection, parent.selectionSession?.blocksPageTurn != true else { return nil }
            guard let host = viewController as? NovelPageHostingController else { return nil }
            guard let prev = previousPageLocation(before: host.chapterIndex, pageIndex: host.pageIndex) else {
                return nil
            }
            return controller(for: prev.chapter, page: prev.page)
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard !parent.hasActiveSelection, parent.selectionSession?.blocksPageTurn != true else { return nil }
            guard let host = viewController as? NovelPageHostingController else { return nil }
            guard let next = nextPageLocation(after: host.chapterIndex, pageIndex: host.pageIndex) else {
                return nil
            }
            return controller(for: next.chapter, page: next.page)
        }

        // MARK: - UIPageViewControllerDelegate
        func pageViewController(_ pageViewController: UIPageViewController,
                                willTransitionTo pendingViewControllers: [UIViewController]) {
            isInteractiveTransitioning = true
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController],
                                transitionCompleted completed: Bool) {
            isInteractiveTransitioning = false
            
            guard completed, let visibleHost = pageViewController.viewControllers?.first as? NovelPageHostingController else {
                return
            }

            pruneCacheIfNeeded(
                currentChapter: visibleHost.chapterIndex,
                currentPage: visibleHost.pageIndex,
                activeControllers: pageViewController.viewControllers ?? []
            )

            parent.onPageChanged(visibleHost.chapterIndex, visibleHost.pageIndex)
        }
    }
}

@MainActor
private final class NovelPageHostingController: UIHostingController<NovelSinglePagePaperView> {
    var page: NovelPageTurnPage
    var chapterIndex: Int { page.chapterIndex }
    var pageIndex: Int { page.pageIndex }


    // READER-STATUS-V1: Keep the UIKit page host in sync with the SwiftUI overlay preference.
    var showsSystemStatusBar = false {
        didSet {
            guard oldValue != showsSystemStatusBar else { return }
            setNeedsStatusBarAppearanceUpdate()
            parent?.setNeedsStatusBarAppearanceUpdate()
        }
    }
    override var prefersStatusBarHidden: Bool { !showsSystemStatusBar }

    init(page: NovelPageTurnPage, rootView: NovelSinglePagePaperView) {
        self.page = page
        super.init(rootView: rootView)
        self.safeAreaRegions = []
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.insetsLayoutMarginsFromSafeArea = false
        view.clipsToBounds = false
    }

    @objc required dynamic init?(coder aDecoder: NSCoder) { fatalError("init(coder:) is not supported") }
}
#endif

private struct VerticalChapterFramesPreferenceKey: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

// MARK: - 真实液态玻璃沉浸式分页阅读器 (NovelReaderView)
struct NovelReaderView: View {
    @Environment(\.phoneLayout) private var phoneLayout // [IPHONE-LAYOUT-V4]
    let novel: MediaItem
    @Bindable var viewModel: NovelViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    
    @StateObject private var speechReader = NovelSpeechViewModel()
    @State private var isSpeechSettingsPresented = false
    @StateObject private var readingRecords: NovelReadingRecordsViewModel
    @State private var editingSelectionNote: NovelUnderline?
    @State private var pendingRecordContext: NovelRecordContext?
    @State private var activeRecordContext: NovelRecordContext?
    @State private var bookmarkPullState = NovelBookmarkPullState()
    @State private var bookmarkPullStarted = false
    @State private var bookmarkPullLocation: NovelReadingLocation?
    @State private var bookmarkPullTargets: [NovelReadingBookmark] = []
    @State private var verticalReaderAtTop = true
    @State private var bookmarkFeedback: String?

    // 章节与分页状态
    private var videoEngine = VideoPlayerEngine.shared
    
    init(novel: MediaItem, viewModel: NovelViewModel) {
        self.novel = novel
        self.viewModel = viewModel
        self._isFavorite = State(initialValue: novel.isFavorite)
        self._readingRecords = StateObject(wrappedValue: NovelReadingRecordsViewModel(bookID: novel.id))
        
        // 若内存或磁盘持久化缓存中已存在该书章节与排版数据，在初始化阶段直接同步完成恢复，
        // 冷启动进入已打开过的小说时 0 帧等待、绝不闪现“正在排版页面...”加载占位图
        if let cached = NovelParserEngine.shared.cachedChapters(for: novel.id), !cached.isEmpty {
            let savedCorrections = NovelCorrectionManager.shared.loadCorrections(for: novel.id)
            var activeChapters = cached
            if !savedCorrections.isEmpty {
                for c in savedCorrections {
                    switch c.scope {
                    case .entireBook:
                        for i in 0..<activeChapters.count {
                            let updated = activeChapters[i].content.replacingOccurrences(of: c.originalText, with: c.replacementText)
                            activeChapters[i] = NovelChapter(id: activeChapters[i].id, title: activeChapters[i].title, content: updated)
                        }
                    case .currentChapter, .currentSelection:
                        if c.chapterIndex < activeChapters.count {
                            let updated = activeChapters[c.chapterIndex].content.replacingOccurrences(of: c.originalText, with: c.replacementText)
                            activeChapters[c.chapterIndex] = NovelChapter(id: activeChapters[c.chapterIndex].id, title: activeChapters[c.chapterIndex].title, content: updated)
                        }
                    }
                }
            }
            
            var targetChapter = 0
            var targetPage = 0
            var targetOffset = 0
            if let saved = StorageCoordinator.shared.getNovelProgress(for: novel.id) {
                targetChapter = saved.chapterIndex
                targetPage = saved.pageIndex
                targetOffset = saved.characterOffset
            } else if novel.progress > 0 {
                let est = Int(round(novel.progress * Double(activeChapters.count - 1)))
                targetChapter = min(max(est, 0), activeChapters.count - 1)
            }
            let validChapter = min(max(targetChapter, 0), activeChapters.count - 1)
            
            #if canImport(UIKit)
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let keyWindow = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }
            let topInset = keyWindow?.safeAreaInsets.top ?? 0
            let safeTop: CGFloat = topInset > 0 ? topInset : 54
            let safeBottom: CGFloat = keyWindow?.safeAreaInsets.bottom ?? 0
            let screenBounds = UIScreen.main.bounds
            #else
            let safeTop: CGFloat = 54
            let safeBottom: CGFloat = 34
            let screenBounds = CGRect(x: 0, y: 0, width: 393, height: 852)
            #endif
            
            let isPiP = VideoPlayerEngine.shared.isPiPActive
            let topHeaderPad: CGFloat = isPiP ? 8 : (safeTop + 4)
            let bottomFooterPad: CGFloat = safeBottom > 0 ? (safeBottom - 6) : 16
            let headerFooterHeight: CGFloat = (topHeaderPad + 22) + (bottomFooterPad + 18)
            let initContainerSize = CGSize(
                width: max(screenBounds.width, 100),
                height: max(screenBounds.height - headerFooterHeight, 60)
            )
            let printableSize = CGSize(
                width: floor(max(initContainerSize.width - 48, 80)),
                height: floor(max(initContainerSize.height - 34, 60))
            )
            let lineSpacing = viewModel.fontSize * viewModel.lineSpacingRatio
            let pages = NovelParserEngine.shared.paginate(
                chapter: activeChapters[validChapter],
                bookID: novel.id,
                containerSize: printableSize,
                fontSize: viewModel.fontSize,
                lineSpacing: lineSpacing,
                typographyPreset: viewModel.typographyPreset
            )
            
            var resolvedPage = 0
            if targetOffset > 0 && !pages.isEmpty {
                var accumulated = 0
                for (idx, pageStr) in pages.enumerated() {
                    if targetOffset < accumulated + pageStr.count {
                        resolvedPage = idx
                        break
                    }
                    accumulated += pageStr.count
                }
                resolvedPage = min(resolvedPage, max(pages.count - 1, 0))
            } else if !pages.isEmpty {
                resolvedPage = min(max(targetPage, 0), pages.count - 1)
            }
            
            self._chapters = State(initialValue: activeChapters)
            self._currentChapterIndex = State(initialValue: validChapter)
            self._currentPageIndex = State(initialValue: resolvedPage)
            self._currentPages = State(initialValue: pages)
            self._containerSize = State(initialValue: initContainerSize)
            self._verticalLoadedChapters = State(initialValue: [validChapter])
            self._isBookLoading = State(initialValue: false)
            self._hasRestoredProgress = State(initialValue: true)
        }
    }
    @State private var chapters: [NovelChapter] = []
    @State private var currentChapterIndex: Int = 0
    @State private var currentPageIndex: Int = 0
    @State private var currentPages: [String] = []
    @State private var containerSize: CGSize = .zero
    @State private var showControls: Bool = false
    @State private var showDirectorySheet: Bool = false
    @State private var isBookLoading: Bool = true
    // [AUDIT-FIX-S13: 增加书籍读取错误状态，避免失败时静默展示公版示例内容]
    @State private var bookLoadErrorMessage: String? = nil
    // [END AUDIT-FIX-S13]
    @State private var hasRestoredProgress: Bool = false
    @State private var progressSaveTask: Task<Void, Never>? = nil
    @State private var sessionStartDate: Date = Date()
    @State private var isFavorite: Bool = false
    
    // 竖屏上下滚动模式连续已加载章节列表（支持滚动到底部自动无缝衔接下一章）
    @State private var verticalLoadedChapters: [Int] = []
    @State private var verticalScrollResetID: UUID = UUID()
    
    // 药丸行交互状态：翻页模式大药丸展开态、预设排版大药丸展开态、苹果音量风格竖向亮度椭圆滑杆显示态
    @State private var isPageModePillExpanded: Bool = false
    @State private var isTypographyPillExpanded: Bool = false
    @State private var isBrightnessSliderVisible: Bool = false
    
    // 全文精确搜索状态
    @State private var isSearchActive: Bool = false
    @State private var searchKeyword: String = ""
    @State private var searchResults: [NovelSearchResult] = []
    @State private var isSearching: Bool = false
    @State private var hasSearched: Bool = false
    @State private var searchTask: Task<Void, Never>? = nil
    @State private var isSearchPillPressed: Bool = false
    @State private var readerSearchRestingMaxY: CGFloat = 0
    @State private var readerKeyboardLiftOffset: CGFloat = 0
    @FocusState private var isSearchFieldFocused: Bool
    
    // 原生交互式 page-curl 翻页动画触发状态
    @State private var pageTurnRequestID = 0
    @State private var pageTurnDirection: NativePageTurnDirection = .forward
    
    // 哈士奇探头护眼提醒动画状态（连续阅读满 1 小时自动触发）
    @State private var huskyReminderStartDate: Date? = nil
    @State private var huskyReminderTask: Task<Void, Never>? = nil
    
    // 文本长按选中与划线操作状态
    @State private var activeSelectedText: String? = nil
    @State private var activeSelectionRange: NSRange? = nil
    @State private var activeSelectionAnchorRect: CGRect = .zero
    @State private var activeTappedNote: NovelUnderline?
    @State private var activeNoteAnchorRect: CGRect = .zero
    @State private var activeTappedUnderline: NovelUnderline? = nil
    @State private var activeUnderlineAnchorRect: CGRect = .zero
    @State private var underlineRefreshTrigger: UUID = UUID()
    
    // 金句分享卡片状态
    @State private var backgroundSamplingImage: UIImage?
    @State private var isCustomBackgroundPresented = false
    @State private var isShareCardPresented: Bool = false
    @State private var shareCardQuoteText: String = ""
    @State private var shareCardChapterTitle: String = ""
    @State private var paperPlaneCastItem: SharePoolItem? = nil
    @State private var pendingPaperPlaneCastItem: SharePoolItem? = nil
    
    // 正文纠错与修正状态
    @State private var isCorrectionSheetPresented: Bool = false
    @State private var correctionOriginalText: String = ""
    @State private var correctionError: String? = nil
    @State private var correctionTargetRange: NSRange? = nil
    @State private var activeTappedCorrection: NovelTextCorrection? = nil
    @State private var activeCorrectionAnchorRect: CGRect = .zero
    
    // 文本选择交互与翻页互斥保护
    @State private var selectionSession = NovelSelectionSession()
    @State private var isSelectingText: Bool = false
    @State private var lastSelectionFinishedTimestamp: Date = .distantPast
    
    // 汉字注音状态
    @State private var isRubySheetPresented: Bool = false
    @State private var rubyTargetCharacter: String = ""
    @State private var rubyTargetCharIndex: Int = 0
    @State private var activeTappedRuby: NovelRubyAnnotation? = nil
    @State private var activeRubyAnchorRect: CGRect = .zero

    private var isTextOperationPresented: Bool {
        isSpeechSettingsPresented || activeRecordContext != nil || pendingRecordContext != nil || editingSelectionNote != nil || isCustomBackgroundPresented || isRubySheetPresented || isCorrectionSheetPresented || activeTappedRuby != nil || activeTappedCorrection != nil || activeTappedNote != nil
    }
    
    // 主题色彩配置
    var themeBackground: Color {
        switch viewModel.readerTheme {
        case 0: return Color(red: 0.96, green: 0.93, blue: 0.86) // 暖黄宣纸
        case 1: return Color(red: 0.89, green: 0.94, blue: 0.89) // 护眼豆沙绿
        case 4: return NovelReaderBackgroundStore.shared.color
        case 2: return Color.white                               // 纯洁明亮
        default: return Color(red: 0.09, green: 0.09, blue: 0.10) // 极夜深黑 (OLED)
        }
    }
    
    private var isDarkReaderBackground: Bool {
        viewModel.readerTheme == 3 || (viewModel.readerTheme == 4 && NovelReaderBackgroundStore.shared.isDark)
    }

    var themeTextColor: Color {
        isDarkReaderBackground ? Color.white.opacity(0.88) : Color(red: 0.16, green: 0.16, blue: 0.18)
    }
    
    // NOVEL-TEXT-THEME-V1: Reader night/day mode controls its editing surfaces.
    private var textControlColorScheme: ColorScheme { isDarkReaderBackground ? .dark : .light }

    private var windowSafeAreaTop: CGFloat { phoneLayout.safeTop }
    
    private var windowSafeAreaBottom: CGFloat { phoneLayout.safeBottom }
    
    var body: some View {
        GeometryReader { geo in
            let isPiP = videoEngine.isPiPActive
            let effectiveTopSafe: CGFloat = isPiP ? 0 : max(geo.safeAreaInsets.top, windowSafeAreaTop)
            let effectiveBottomSafe: CGFloat = max(geo.safeAreaInsets.bottom, windowSafeAreaBottom)
            let topHeaderPad: CGFloat = isPiP ? 8 : (effectiveTopSafe + 4)
            let bottomFooterPad: CGFloat = effectiveBottomSafe > 0 ? (effectiveBottomSafe - 6) : 16
            let headerHeight: CGFloat = topHeaderPad + 22
            let footerHeight: CGFloat = bottomFooterPad + 18
            let liveTextContainerSize = CGSize(
                width: max(geo.size.width, 100),
                height: max(geo.size.height - headerHeight - footerHeight, 60)
            )
            let activeTextContainerSize = containerSize.height > 60 ? containerSize : liveTextContainerSize
            
            ZStack {
                NovelReaderBackgroundSurface(baseColor: themeBackground, usesCustom: viewModel.readerTheme == 4).ignoresSafeArea()
                
                if isBookLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在排版页面...")
                            .font(.system(.subheadline, design: .rounded))
                            .foregroundStyle(themeTextColor.opacity(0.7))
                    }
                } else if let errorMsg = bookLoadErrorMessage {
                    // [AUDIT-FIX-S13: 真实用户文件读取失败展示明确错误态，不影响整体 UI 风格]
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(DSTheme.Colors.novelAccent)
                        Text("书籍无法打开")
                            .font(.system(.headline, design: .rounded, weight: .bold))
                            .foregroundStyle(themeTextColor)
                        Text(errorMsg)
                            .font(.system(.subheadline, design: .rounded))
                            .foregroundStyle(themeTextColor.opacity(0.7))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        Button(action: {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                                viewModel.isReaderPresented = false
                            }
                            dismiss()
                        }) {
                            Text("返回书架")
                                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 24)
                                .padding(.vertical, 10)
                                .background(Capsule().fill(DSTheme.Colors.novelAccent))
                        }
                        .padding(.top, 8)
                    }
                    // [END AUDIT-FIX-S13]
                } else {
                    ZStack {
                        // 正文展示区
                        if viewModel.isVerticalScroll {
                            // 竖屏上下滚动模式（支持滚动至章末自动加载并无缝衔接下一章）
                            let activeVerticalChapters = verticalLoadedChapters.isEmpty ? [currentChapterIndex] : verticalLoadedChapters
                            ScrollView(showsIndicators: false) {
                                LazyVStack(alignment: .leading, spacing: 36) {
                                    if let firstIdx = activeVerticalChapters.first, firstIdx > 0 {
                                        Button {
                                            #if canImport(UIKit)
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            #endif
                                            jumpChapter(to: firstIdx - 1)
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: "arrow.up.circle.fill")
                                                Text("加载上一章：\(chapters[firstIdx - 1].title)")
                                                    .lineLimit(1)
                                            }
                                            .font(.system(size: 13, weight: .medium, design: .rounded))
                                            .foregroundStyle(themeTextColor.opacity(0.65))
                                            .frame(maxWidth: .infinity)
                                            .padding(.top, isPiP ? 16 : (effectiveTopSafe + 12))
                                            .padding(.bottom, 4)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    
                                    ForEach(activeVerticalChapters, id: \.self) { chapterIdx in
                                        if chapterIdx >= 0 && chapterIdx < chapters.count {
                                            let chapter = chapters[chapterIdx]
                                            VStack(alignment: .leading, spacing: 18) {
                                                if chapterIdx != activeVerticalChapters.first {
                                                    Divider()
                                                        .opacity(0.25)
                                                        .padding(.bottom, 8)
                                                }
                                                
                                                Text(chapter.title)
                                                    .font(.system(size: viewModel.fontSize + 6, weight: .bold, design: .serif))
                                                    .foregroundStyle(themeTextColor)
                                                    .padding(.top, (chapterIdx == activeVerticalChapters.first && chapterIdx == 0) ? (isPiP ? 16 : (effectiveTopSafe + 16)) : 8)
                                                
                                                let paragraphs = chapter.content.components(separatedBy: "\n").filter { !$0.isEmpty }
                                                VStack(alignment: .leading, spacing: round(viewModel.fontSize * viewModel.typographyPreset.paragraphSpacingRatio)) {
                                                    ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, para in
                                                        Text(para)
                                                            .font(.system(size: viewModel.fontSize, weight: .regular, design: .serif))
                                                            .kerning(viewModel.fontSize * viewModel.typographyPreset.kernRatio)
                                                            .lineSpacing(round(viewModel.fontSize * viewModel.typographyPreset.lineSpacingRatio))
                                                            .foregroundStyle(themeTextColor)
                                                            .frame(maxWidth: .infinity, alignment: .leading)
                                                    }
                                                }
                                                
                                                // 章末自动衔接下一章触发器
                                                if chapterIdx == activeVerticalChapters.last {
                                                    if chapterIdx + 1 < chapters.count {
                                                        let nextIdx = chapterIdx + 1
                                                        VStack(spacing: 8) {
                                                            ProgressView()
                                                                .controlSize(.small)
                                                            Text("正在自动衔接下一章：\(chapters[nextIdx].title)")
                                                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                                                .foregroundStyle(themeTextColor.opacity(0.55))
                                                        }
                                                        .frame(maxWidth: .infinity)
                                                        .padding(.vertical, 20)
                                                        .onAppear {
                                                            appendNextVerticalChapterIfNeeded(after: chapterIdx)
                                                        }
                                                    } else {
                                                        Text("— 全书完 —")
                                                            .font(.system(size: 13, weight: .medium, design: .rounded))
                                                            .foregroundStyle(themeTextColor.opacity(0.45))
                                                            .frame(maxWidth: .infinity)
                                                            .padding(.vertical, 24)
                                                    }
                                                }
                                            }
                                            .background(
                                                GeometryReader { chapterGeo in
                                                    Color.clear.preference(
                                                        key: VerticalChapterFramesPreferenceKey.self,
                                                        value: [chapterIdx: chapterGeo.frame(in: .named("NovelVerticalScrollSpace"))]
                                                    )
                                                }
                                            )
                                        }
                                    }
                                }
                                .padding(.horizontal, 24)
                                .padding(.bottom, max(effectiveBottomSafe, 16) + 64)
                            }
                            .id(verticalScrollResetID)
                            .coordinateSpace(name: "NovelVerticalScrollSpace")
                            .scrollIndicators(.hidden)
                            .onAppear {
                                if verticalLoadedChapters.isEmpty || !verticalLoadedChapters.contains(currentChapterIndex) {
                                    verticalLoadedChapters = [currentChapterIndex]
                                }
                            }
                            .onPreferenceChange(VerticalChapterFramesPreferenceKey.self) { frames in
                                guard viewModel.isVerticalScroll else { return }
                                if let first = verticalLoadedChapters.first, let frame = frames[first] {
                                    verticalReaderAtTop = frame.minY >= 0
                                }
                                // 1. 当最后一个已加载章节底部接近视口底部时，自动追加下一章
                                if let lastLoaded = verticalLoadedChapters.last,
                                   let lastRect = frames[lastLoaded],
                                   lastRect.maxY <= geo.size.height + 320 {
                                    appendNextVerticalChapterIfNeeded(after: lastLoaded)
                                }
                                // 2. 根据视口位置自动同步当前章节索引与阅读进度
                                let anchorY = max(geo.size.height * 0.48, 220)
                                let visibleChapters = frames.filter { _, rect in
                                    rect.minY <= anchorY && rect.maxY > 80
                                }
                                if let activeChapter = visibleChapters.keys.max(),
                                   activeChapter != currentChapterIndex,
                                   activeChapter >= 0 && activeChapter < chapters.count {
                                    currentChapterIndex = activeChapter
                                    currentPageIndex = 0
                                    recalculatePages()
                                    scheduleSaveProgress()
                                }
                            }
                        } else if viewModel.isPageCurlEnabled {
                            // 左右翻页 + 仿真翻页效果：全屏原生 3D 纸张卷页
                            #if canImport(UIKit)
                            NativeNovelPageCurlView(
                                bookID: novel.id,
                                novelTitle: novel.title,
                                chapters: chapters,
                                currentChapterIndex: currentChapterIndex,
                                currentPageIndex: currentPageIndex,
                                currentPages: currentPages,
                                fullPageSize: geo.size,
                                textContainerSize: activeTextContainerSize,
                                topHeaderPad: topHeaderPad,
                                bottomFooterPad: bottomFooterPad,
                                fontSize: viewModel.fontSize,
                                lineSpacingRatio: viewModel.lineSpacingRatio,
                                typographyPreset: viewModel.typographyPreset,
                                textColor: themeTextColor,
                                backgroundColor: themeBackground,
                                requestID: pageTurnRequestID,
                                requestDirection: pageTurnDirection,
                                onPageChanged: { newChapter, newPage in
                                    handlePageChanged(newChapter: newChapter, newPage: newPage)
                                },
                                usesCustomBackground: viewModel.readerTheme == 4,
                                selectionSession: selectionSession,
                                showsSystemStatusBar: showControls,
                                onBackgroundTap: { handleReaderPageTap(location: $0, fromCanvas: true) },
                                onSelectionCompleted: { text, range, rect in
                                    activeSelectedText = text
                                    activeSelectionRange = range
                                    activeSelectionAnchorRect = rect
                                    lastSelectionFinishedTimestamp = Date()
                                    activeTappedUnderline = nil
                                },
                                onSelectionCleared: {
                                    activeSelectedText = nil
                                    activeSelectionRange = nil
                                },
                                onSelectionDragStateChanged: { isSelecting in
                                    isSelectingText = isSelecting
                                },
                                isSelectingText: isSelectingText,
                                hasActiveSelection: activeSelectedText != nil || isTextOperationPresented,
                                lastSelectionFinishedTimestamp: lastSelectionFinishedTimestamp,
                                onUnderlineTapped: { underline, rect in
                                    handleSavedAnnotationTap(underline, rect: rect)
                                },
                                onCorrectionTapped: { correction, rect in
                                    selectionSession.suppressPageInteraction()
                                    showControls = false
                                    activeTappedCorrection = correction
                                    activeCorrectionAnchorRect = rect
                                    activeSelectedText = nil
                                    activeSelectionRange = nil
                                    activeTappedUnderline = nil
                                },
                                onRubyTapped: { ruby, rect in
                                    showControls = false
                                    rubyTargetCharacter = ruby.character
                                    rubyTargetCharIndex = ruby.charIndex
                                    selectionSession.suppressPageInteraction()
                                    activeTappedRuby = ruby
                                    activeRubyAnchorRect = rect
                                    activeTappedCorrection = nil
                                    activeTappedUnderline = nil
                                    activeSelectedText = nil
                                    activeSelectionRange = nil
                                    activeTappedUnderline = nil
                                },
                                underlineTrigger: underlineRefreshTrigger
                            )
                            .frame(width: geo.size.width, height: geo.size.height)
                            .ignoresSafeArea()
                            #else
                            NovelSinglePagePaperView(
                                content: currentPageContent,
                                chapterTitle: currentChapter?.title ?? novel.title,
                                pageIndex: currentPageIndex,
                                totalPages: max(currentPages.count, 1),
                                novelTitle: novel.title,
                                progressPercentage: calculateTotalProgressPercentage(),
                                fontSize: viewModel.fontSize,
                                lineSpacingRatio: viewModel.lineSpacingRatio,
                                typographyPreset: viewModel.typographyPreset,
                                textColor: themeTextColor,
                                backgroundColor: themeBackground,
                                fullPageSize: geo.size,
                                textContainerSize: activeTextContainerSize,
                                topHeaderPad: topHeaderPad,
                                bottomFooterPad: bottomFooterPad,
                                usesCustomBackground: viewModel.readerTheme == 4,
                                underlines: NovelUnderlineManager.shared.getUnderlines(
                                    for: novel.id,
                                    chapterIndex: currentChapterIndex,
                                    pageIndex: currentPageIndex
                                ),
                                corrections: NovelCorrectionManager.shared.correctionsForPage(
                                    bookID: novel.id, chapterIndex: currentChapterIndex,
                                    chapter: currentChapter?.content ?? "", pages: currentPages, pageIndex: currentPageIndex
                                ),
                                rubies: NovelCorrectionManager.shared.getRubies(
                                    for: novel.id,
                                    chapterIndex: currentChapterIndex,
                                    pageIndex: currentPageIndex
                                ),
                                selectionSession: selectionSession,
                                onBackgroundTap: { handleReaderPageTap(location: $0, fromCanvas: true) },
                                onSelectionCompleted: { text, range, rect in
                                    activeSelectedText = text
                                    activeSelectionRange = range
                                    activeSelectionAnchorRect = rect
                                    activeTappedUnderline = nil
                                    activeTappedCorrection = nil
                                },
                                onSelectionCleared: {
                                    activeSelectedText = nil
                                    activeSelectionRange = nil
                                },
                                onUnderlineTapped: { underline, rect in
                                    handleSavedAnnotationTap(underline, rect: rect)
                                },
                                onCorrectionTapped: { correction, rect in
                                    selectionSession.suppressPageInteraction()
                                    showControls = false
                                    activeTappedCorrection = correction
                                    activeCorrectionAnchorRect = rect
                                    activeSelectedText = nil
                                    activeSelectionRange = nil
                                    activeTappedUnderline = nil
                                },
                                onRubyTapped: { ruby, rect in
                                    showControls = false
                                    rubyTargetCharacter = ruby.character
                                    rubyTargetCharIndex = ruby.charIndex
                                    selectionSession.suppressPageInteraction()
                                    activeTappedRuby = ruby
                                    activeRubyAnchorRect = rect
                                    activeTappedCorrection = nil
                                    activeTappedUnderline = nil
                                    activeSelectedText = nil
                                    activeSelectionRange = nil
                                    activeTappedUnderline = nil
                                }
                            )
                            .id("\(currentChapterIndex)_\(currentPageIndex)_\(underlineRefreshTrigger)")
                            .frame(width: geo.size.width, height: geo.size.height)
                            #endif
                        } else {
                            // 左右翻页 + 无翻页效果：直接秒切页面，支持点击左右边缘或左右滑动直接切换
                            NovelSinglePagePaperView(
                                content: currentPageContent,
                                chapterTitle: currentChapter?.title ?? novel.title,
                                pageIndex: currentPageIndex,
                                totalPages: max(currentPages.count, 1),
                                novelTitle: novel.title,
                                progressPercentage: calculateTotalProgressPercentage(),
                                fontSize: viewModel.fontSize,
                                lineSpacingRatio: viewModel.lineSpacingRatio,
                                typographyPreset: viewModel.typographyPreset,
                                textColor: themeTextColor,
                                backgroundColor: themeBackground,
                                fullPageSize: geo.size,
                                textContainerSize: activeTextContainerSize,
                                topHeaderPad: topHeaderPad,
                                bottomFooterPad: bottomFooterPad,
                                usesCustomBackground: viewModel.readerTheme == 4,
                                underlines: NovelUnderlineManager.shared.getUnderlines(
                                    for: novel.id,
                                    chapterIndex: currentChapterIndex,
                                    pageIndex: currentPageIndex
                                ),
                                corrections: NovelCorrectionManager.shared.correctionsForPage(
                                    bookID: novel.id, chapterIndex: currentChapterIndex,
                                    chapter: currentChapter?.content ?? "", pages: currentPages, pageIndex: currentPageIndex
                                ),
                                rubies: NovelCorrectionManager.shared.getRubies(
                                    for: novel.id,
                                    chapterIndex: currentChapterIndex,
                                    pageIndex: currentPageIndex
                                ),
                                selectionSession: selectionSession,
                                onBackgroundTap: { handleReaderPageTap(location: $0, fromCanvas: true) },
                                onSelectionCompleted: { text, range, rect in
                                    activeSelectedText = text
                                    activeSelectionRange = range
                                    activeSelectionAnchorRect = rect
                                    lastSelectionFinishedTimestamp = Date()
                                    activeTappedUnderline = nil
                                    activeTappedCorrection = nil
                                },
                                onSelectionCleared: {
                                    activeSelectedText = nil
                                    activeSelectionRange = nil
                                },
                                onSelectionDragStateChanged: { isSelecting in
                                    isSelectingText = isSelecting
                                },
                                onUnderlineTapped: { underline, rect in
                                    handleSavedAnnotationTap(underline, rect: rect)
                                },
                                onCorrectionTapped: { correction, rect in
                                    selectionSession.suppressPageInteraction()
                                    showControls = false
                                    activeTappedCorrection = correction
                                    activeCorrectionAnchorRect = rect
                                    activeSelectedText = nil
                                    activeSelectionRange = nil
                                    activeTappedUnderline = nil
                                },
                                onRubyTapped: { ruby, rect in
                                    showControls = false
                                    rubyTargetCharacter = ruby.character
                                    rubyTargetCharIndex = ruby.charIndex
                                    selectionSession.suppressPageInteraction()
                                    activeTappedRuby = ruby
                                    activeRubyAnchorRect = rect
                                    activeTappedCorrection = nil
                                    activeTappedUnderline = nil
                                    activeSelectedText = nil
                                    activeSelectionRange = nil
                                    activeTappedUnderline = nil
                                }
                            )
                            .id("\(currentChapterIndex)_\(currentPageIndex)_\(underlineRefreshTrigger)")
                            .frame(width: geo.size.width, height: geo.size.height)
                            .ignoresSafeArea()
                            .gesture(
                                DragGesture(minimumDistance: DSTheme.NovelPageGesture.swipeRecognitionDistance)
                                    .onEnded { value in
                                        guard !isTextOperationPresented, !selectionSession.consumePageInteraction(),
                                              !isSelectingText, activeSelectedText == nil else { return }
                                        let dx = value.translation.width
                                        let dy = value.translation.height
                                        guard abs(dx) > abs(dy) * DSTheme.NovelPageGesture.horizontalDominance,
                                              abs(dx) >= DSTheme.NovelPageGesture.swipeCommitDistance else { return }
                                        if dx < 0 {
                                            nextPage()
                                        } else {
                                            previousPage()
                                        }
                                    }
                            )
                        }
                    }
                    .modifier(NovelBookmarkPullOffset(state: bookmarkPullState, topInset: effectiveTopSafe))
                    .contentShape(Rectangle())
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                // READER-BOOKMARK-PULL-V1: Capture eligibility before a selection dismissal changes it.
                                if !bookmarkPullStarted {
                                    bookmarkPullStarted = true
                                    let canAdd = !isBookLoading && !isTextOperationPresented && !isSearchActive &&
                                        !showDirectorySheet && !isShareCardPresented && !isSelectingText &&
                                        activeSelectedText == nil && !selectionSession.blocksPageTurn &&
                                        (!viewModel.isVerticalScroll || verticalReaderAtTop)
                                    bookmarkPullLocation = canAdd ? currentDirectoryLocation : nil
                                    bookmarkPullTargets = canAdd ? currentPageBookmarks : []
                                    bookmarkPullState.isEligible = canAdd
                                    bookmarkPullState.isRemoving = !bookmarkPullTargets.isEmpty
                                }
                                let isDownward = value.translation.height > abs(value.translation.width) * DSTheme.NovelReadingRecords.bookmarkPullDominance
                                let pullDist = bookmarkPullLocation != nil && isDownward ? max(value.translation.height, 0) : 0
                                bookmarkPullState.distance = pullDist
                                if pullDist >= DSTheme.NovelReadingRecords.bookmarkPullDistance {
                                    if !bookmarkPullState.hasFiredHaptic {
                                        #if canImport(UIKit)
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                        #endif
                                        bookmarkPullState.hasFiredHaptic = true
                                    }
                                } else {
                                    bookmarkPullState.hasFiredHaptic = false
                                }
                                if selectionSession.hasSelection && !selectionSession.isDragging {
                                    selectionSession.beginDismissalTouch()
                                    activeSelectedText = nil
                                    activeSelectionRange = nil
                                }
                            }
                            .onEnded { value in
                                defer {
                                    bookmarkPullStarted = false
                                    bookmarkPullLocation = nil
                                    bookmarkPullTargets = []
                                    bookmarkPullState.isEligible = false
                                    bookmarkPullState.distance = 0
                                    bookmarkPullState.hasFiredHaptic = false
                                }
                                let consumed = selectionSession.isConsumingTouch
                                if consumed {
                                    selectionSession.endDismissalTouch()
                                    lastSelectionFinishedTimestamp = Date()
                                }
                                guard !consumed, !isTextOperationPresented, !selectionSession.blocksPageTurn,
                                      let location = bookmarkPullLocation,
                                      value.translation.height >= DSTheme.NovelReadingRecords.bookmarkPullDistance,
                                      value.translation.height > abs(value.translation.width) * DSTheme.NovelReadingRecords.bookmarkPullDominance else { return }
                                togglePulledBookmark(at: location, existing: bookmarkPullTargets)
                            }
                    )
                    .onTapGesture { location in
                        handleReaderPageTap(location: location)
                    }
                }
                
                // 选中文本快捷操作浮动菜单 (5 种划线、调色板、分享金句卡片、复制)
                if !isSelectingText, let selectedText = activeSelectedText, let range = activeSelectionRange {
                    let toolbarY: CGFloat = {
                        // NOVEL-SELECTION-V1: Anchor is canvas-local, below the entire header + text inset.
                        let canvasTop = headerHeight + DSTheme.NovelSelection.canvasTopInset
                        let targetY = activeSelectionAnchorRect.minY + canvasTop - 50
                        if targetY < effectiveTopSafe + 30 {
                            return min(activeSelectionAnchorRect.maxY + canvasTop + 50, geo.size.height - effectiveBottomSafe - 60)
                        }
                        return max(targetY, effectiveTopSafe + 30)
                    }()
                    NovelSelectionToolbar(
                        selectedText: selectedText,
                        anchorRect: activeSelectionAnchorRect,
                        onSelectStyle: { style, colorHex in
                            let underline = NovelUnderline(
                                bookID: novel.id,
                                chapterIndex: currentChapterIndex,
                                pageIndex: currentPageIndex,
                                range: range,
                                selectedText: selectedText,
                                style: style,
                                colorHex: colorHex,
                                chapterOffset: currentChapter.flatMap {
                                    NovelCorrectionManager.shared.pageOffset(in: $0.content, pages: currentPages, index: currentPageIndex)
                                }.map { $0 + range.location }
                            )
                            NovelUnderlineManager.shared.addUnderline(underline)
                            underlineRefreshTrigger = UUID()
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                activeSelectedText = nil
                                activeSelectionRange = nil
                            }
                        },
                        onShare: {
                            shareCardQuoteText = selectedText
                            shareCardChapterTitle = currentChapter?.title ?? novel.title
                            isShareCardPresented = true
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                activeSelectedText = nil
                                activeSelectionRange = nil
                            }
                        },
                        onCopy: {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                activeSelectedText = nil
                                activeSelectionRange = nil
                            }
                        },
                        onCorrect: {
                            correctionOriginalText = selectedText
                            correctionTargetRange = range
                            isCorrectionSheetPresented = true
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                activeSelectedText = nil
                                activeSelectionRange = nil
                            }
                        },
                        onNote: {
                            let existing = NovelUnderlineManager.shared.loadUnderlines(for: novel.id).first {
                                $0.chapterIndex == currentChapterIndex && $0.pageIndex == currentPageIndex && $0.range == range
                            }
                            editingSelectionNote = existing ?? NovelUnderline(
                                bookID: novel.id, chapterIndex: currentChapterIndex, pageIndex: currentPageIndex,
                                range: range, selectedText: selectedText, style: .wavy,
                                chapterOffset: currentChapter.flatMap {
                                    NovelCorrectionManager.shared.pageOffset(in: $0.content, pages: currentPages, index: currentPageIndex)
                                }.map { $0 + range.location },
                                isStandaloneNote: true
                            )
                            selectionSession.clearSelection()
                            activeSelectedText = nil
                            activeSelectionRange = nil
                        },
                        onRuby: {
                            selectionSession.suppressPageInteraction()
                            let trimmed = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if (1...2).contains(trimmed.count) {
                                rubyTargetCharacter = trimmed
                                let leadingOffset = (selectedText as NSString).range(of: trimmed).location
                                rubyTargetCharIndex = range.location + leadingOffset
                                activeTappedRuby = nil
                                isRubySheetPresented = true
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                    activeSelectedText = nil
                                    activeSelectionRange = nil
                                }
                            }
                        },
                        onDismiss: {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                activeSelectedText = nil
                                activeSelectionRange = nil
                            }
                        }
                    )
                    .environment(\.colorScheme, textControlColorScheme)
                    .position(x: geo.size.width / 2, y: toolbarY)
                    .zIndex(22)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.9).combined(with: .opacity),
                        removal: .opacity
                    ))
                }
                
                if let annotation = activeTappedNote {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectionSession.suppressPageInteraction()
                            activeTappedNote = nil
                        }
                        .zIndex(21)
                    let halfHeight = DSTheme.NovelReadingRecords.notePopoverHalfHeight
                    let canvasTop = headerHeight + DSTheme.NovelSelection.canvasTopInset
                    let above = activeNoteAnchorRect.minY + canvasTop - halfHeight - DSTheme.Spacing.sm
                    let target = above < effectiveTopSafe + halfHeight
                        ? activeNoteAnchorRect.maxY + canvasTop + halfHeight + DSTheme.Spacing.sm : above
                    let y = min(max(target, effectiveTopSafe + halfHeight), geo.size.height - effectiveBottomSafe - halfHeight)
                    NovelNoteDetailPopover(annotation: annotation, onEdit: {
                        editingSelectionNote = annotation
                        activeTappedNote = nil
                    }, onDelete: {
                        if annotation.isStandaloneNote == true {
                            NovelUnderlineManager.shared.removeUnderline(id: annotation.id, bookID: novel.id)
                        } else {
                            NovelUnderlineManager.shared.updateUnderline(annotation.withNote(nil))
                        }
                        readingRecords.refreshNotes()
                        underlineRefreshTrigger = UUID()
                        selectionSession.suppressPageInteraction()
                        activeTappedNote = nil
                    }, onDismiss: {
                        selectionSession.suppressPageInteraction()
                        activeTappedNote = nil
                    })
                    .environment(\.colorScheme, textControlColorScheme)
                    .position(x: geo.size.width / 2, y: y)
                    .zIndex(22)
                }

                // 点击已有划线弹出的修改/删除浮层
                if let tappedUnderline = activeTappedUnderline {
                    let popoverY: CGFloat = {
                        let targetY = activeUnderlineAnchorRect.minY + topHeaderPad - 55
                        if targetY < effectiveTopSafe + 30 {
                            return min(activeUnderlineAnchorRect.maxY + topHeaderPad + 55, geo.size.height - effectiveBottomSafe - 60)
                        }
                        return max(targetY, effectiveTopSafe + 30)
                    }()
                    NovelUnderlineDetailPopover(
                        underline: tappedUnderline,
                        onUpdateStyle: { newStyle in
                            NovelUnderlineManager.shared.updateUnderlineStyle(id: tappedUnderline.id, bookID: novel.id, style: newStyle)
                            activeTappedUnderline = tappedUnderline.withStyle(newStyle)
                            underlineRefreshTrigger = UUID()
                        },
                        onUpdateColor: { newColorHex in
                            NovelUnderlineManager.shared.updateUnderlineColor(id: tappedUnderline.id, bookID: novel.id, colorHex: newColorHex)
                            activeTappedUnderline = tappedUnderline.withColor(newColorHex)
                            underlineRefreshTrigger = UUID()
                        },
                        onShare: {
                            shareCardQuoteText = tappedUnderline.text
                            shareCardChapterTitle = currentChapter?.title ?? novel.title
                            isShareCardPresented = true
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                activeTappedUnderline = nil
                            }
                        },
                        onDelete: {
                            NovelUnderlineManager.shared.removeUnderline(id: tappedUnderline.id, bookID: novel.id)
                            underlineRefreshTrigger = UUID()
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                activeTappedUnderline = nil
                            }
                        },
                        onDismiss: {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                activeTappedUnderline = nil
                            }
                        }
                    )
                    .environment(\.colorScheme, textControlColorScheme)
                    .position(x: geo.size.width / 2, y: popoverY)
                    .zIndex(22)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.9).combined(with: .opacity),
                        removal: .opacity
                    ))
                }
                
                // 点击已有修正文本弹出的详情与撤销浮层
                if let tappedCorrection = activeTappedCorrection {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { activeTappedCorrection = nil }
                        .zIndex(21)
                    let popoverY: CGFloat = {
                        let canvasTop = headerHeight + DSTheme.NovelSelection.canvasTopInset
                        let targetY = activeCorrectionAnchorRect.minY + canvasTop - 55
                        if targetY < effectiveTopSafe + 30 {
                            return min(activeCorrectionAnchorRect.maxY + canvasTop + 55, geo.size.height - effectiveBottomSafe - 60)
                        }
                        return max(targetY, effectiveTopSafe + 30)
                    }()
                    NovelCorrectionDetailPopover(
                        correction: tappedCorrection,
                        onRevert: {
                            revertCorrection(tappedCorrection)
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                activeTappedCorrection = nil
                            }
                        },
                        onDismiss: {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                activeTappedCorrection = nil
                            }
                        }
                    )
                    .environment(\.colorScheme, textControlColorScheme)
                    .position(x: geo.size.width / 2, y: popoverY)
                    .zIndex(22)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.9).combined(with: .opacity),
                        removal: .opacity
                    ))
                }
                
                // NOVEL-RUBY-TOUCH-V2: Existing ruby uses the same dismissible detail pattern as corrections.
                if !isRubySheetPresented, let ruby = activeTappedRuby {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectionSession.suppressPageInteraction()
                            activeTappedRuby = nil
                        }
                        .zIndex(21)
                    let canvasTop = headerHeight + DSTheme.NovelSelection.canvasTopInset
                    let offset = DSTheme.NovelEditWindow.rubyPopoverOffset
                    let above = activeRubyAnchorRect.minY + canvasTop - offset
                    let popoverY = above < effectiveTopSafe + offset
                        ? min(activeRubyAnchorRect.maxY + canvasTop + offset, geo.size.height - effectiveBottomSafe - offset)
                        : above
                    NovelRubyDetailPopover(
                        ruby: ruby,
                        onEdit: {
                            selectionSession.suppressPageInteraction()
                            isRubySheetPresented = true
                        },
                        onDelete: {
                            NovelCorrectionManager.shared.removeRuby(id: ruby.id, bookID: novel.id)
                            underlineRefreshTrigger = UUID()
                            selectionSession.suppressPageInteraction()
                            activeTappedRuby = nil
                        },
                        onDismiss: {
                            selectionSession.suppressPageInteraction()
                            activeTappedRuby = nil
                        }
                    )
                    .environment(\.colorScheme, textControlColorScheme)
                    .position(x: geo.size.width / 2, y: popoverY)
                    .zIndex(22)
                }

                // 哈士奇探头微笑哈气护眼提醒动画浮层（位于章节标题下方、屏幕最左边框处，连续阅读满 1 小时自动触发）
                if let startDate = huskyReminderStartDate, !isBookLoading {
                    HuskyEyeCareReminderOverlay(
                        startDate: startDate,
                        topOffset: (isPiP ? 36 : (effectiveTopSafe + 34)),
                        isLightMode: viewModel.readerTheme != 3
                    )
                    .zIndex(15)
                    .allowsHitTesting(false)
                }
            
                // 液态玻璃控制浮层（顶部栏 + 底栏上方居中搜索药丸/亮度椭圆 + 底部三行控制栏）
                if showControls {
                    let isLight = colorScheme == .light
                    let rowWidth = max(geo.size.width - DSTheme.Spacing.md * 2, 120)
                    let collapsedPillWidth: CGFloat = 88
                    let collapsedPillHeight: CGFloat = 36
                    let expandedBarHeight: CGFloat = 44
                    let currentPillWidth = isSearchActive ? rowWidth : collapsedPillWidth
                    let currentPillHeight = isSearchActive ? expandedBarHeight : collapsedPillHeight
                    let fixedInputWidth = max(rowWidth - 96, 120)
                    
                    VStack(spacing: 0) {
                        // 1. 原生液态玻璃悬浮顶栏（已移除右侧搜索、书签与章节目录按钮）
                        HStack {
                            Button(action: {
                                dismissReaderKeyboard()
                                saveCurrentProgress()
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                                    viewModel.isReaderPresented = false
                                }
                                dismiss()
                            }) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(DSTheme.Colors.primaryText)
                                    .frame(width: 38, height: 38)
                                    .background(.ultraThinMaterial, in: Circle())
                                    .overlay(Circle().strokeBorder(Color.white.opacity(isLight ? 0.60 : 0.20), lineWidth: 0.5))
                                    .shadow(color: Color.black.opacity(isLight ? 0.06 : 0.20), radius: 4, x: 0, y: 2)
                            }
                            
                            Spacer()
                            
                            Text(currentChapter?.title ?? novel.title)
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                .foregroundStyle(DSTheme.Colors.primaryText)
                                .lineLimit(1)
                            
                            Spacer()
                            
                            // READER-SPEECH-V1: Reuse the exact trailing slot to preserve the title layout.
                            Button {
                                selectionSession.suppressPageInteraction()
                                if !speechReader.hasSession { startReadingAloud() }
                                else if !speechReader.isReading && !speechReader.isPreparing { speechReader.resume() }
                                isSpeechSettingsPresented = true
                            } label: {
                                Image(systemName: "headphones")
                                    .font(.system(size: DSTheme.NovelSpeech.toolbarFont, weight: .semibold))
                                    .foregroundStyle(DSTheme.Colors.primaryText)
                                    .frame(width: DSTheme.NovelSpeech.toolbarSide, height: DSTheme.NovelSpeech.toolbarSide)
                                    .nativeHeaderControlGlass(in: Circle())
                            }
                            .buttonStyle(HeaderGlassPressButtonStyle())
                            .disabled(isBookLoading || chapters.isEmpty)
                            .accessibilityLabel(speechReader.hasSession ? "朗读设置" : "开始朗读")
                        }
                        .padding(.horizontal, DSTheme.Spacing.md)
                        .padding(.vertical, 8)
                        .background {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(.ultraThinMaterial)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                                        .strokeBorder(Color.white.opacity(isLight ? 0.65 : 0.20), lineWidth: 0.5)
                                }
                                .shadow(color: Color.black.opacity(isLight ? 0.08 : 0.25), radius: 14, x: 0, y: 4)
                        }
                        .padding(.horizontal, DSTheme.Spacing.md)
                        .padding(.top, isPiP ? 8 : (effectiveTopSafe + 4))
                        
                        Spacer()
                        
                        // 2. 底部控制栏正上方区域：全文搜索结果卡片 + 居中搜索放大药丸 + 控制栏右上方亮度调节椭圆
                        VStack(spacing: 10) {
                            // 2A. 搜索结果卡片浮层（展开搜索且有检索状态时，悬浮在放大后的搜索栏正上方）
                            if isSearchActive && (hasSearched || isSearching || !searchResults.isEmpty) {
                                VStack(alignment: .leading, spacing: 0) {
                                    HStack {
                                        if isSearching {
                                            Text("正在全书精确检索...")
                                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                                .foregroundStyle(DSTheme.Colors.secondaryText)
                                        } else if searchResults.isEmpty {
                                            Text("未找到包含“\(searchKeyword)”的内容")
                                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                                .foregroundStyle(DSTheme.Colors.secondaryText)
                                        } else {
                                            Text("找到 \(searchResults.count) 处匹配")
                                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                                .foregroundStyle(DSTheme.Colors.primaryText)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    
                                    if !searchResults.isEmpty {
                                        Divider().opacity(0.15)
                                        
                                        ScrollView(showsIndicators: false) {
                                            LazyVStack(spacing: 4) {
                                                ForEach(searchResults) { result in
                                                    Button {
                                                        selectSearchResult(result)
                                                    } label: {
                                                        VStack(alignment: .leading, spacing: 4) {
                                                            Text(result.chapterTitle)
                                                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                                                .foregroundStyle(DSTheme.Colors.primaryText)
                                                                .lineLimit(1)
                                                            
                                                            (
                                                                Text("…\(result.prefix)")
                                                                    .foregroundStyle(DSTheme.Colors.primaryText.opacity(0.75))
                                                                + Text(result.matchedText)
                                                                    .fontWeight(.bold)
                                                                    .foregroundColor(DSTheme.Colors.novelAccent)
                                                                + Text("\(result.suffix)…")
                                                                    .foregroundStyle(DSTheme.Colors.primaryText.opacity(0.75))
                                                            )
                                                            .font(.system(size: 12, design: .serif))
                                                            .lineLimit(2)
                                                            .lineSpacing(3)
                                                            .multilineTextAlignment(.leading)
                                                        }
                                                        .frame(maxWidth: .infinity, alignment: .leading)
                                                        .padding(.horizontal, 14)
                                                        .padding(.vertical, 8)
                                                        .contentShape(Rectangle())
                                                    }
                                                    .buttonStyle(SearchResultRowButtonStyle())
                                                }
                                            }
                                            .padding(.vertical, 4)
                                        }
                                        .scrollIndicators(.hidden)
                                        .frame(maxHeight: min(geo.size.height * (readerKeyboardLiftOffset > 0 ? 0.30 : 0.42), readerKeyboardLiftOffset > 0 ? 220 : 300))
                                    }
                                }
                                .background {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .fill(.ultraThinMaterial)
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                .strokeBorder(Color.white.opacity(isLight ? 0.65 : 0.20), lineWidth: 0.5)
                                        }
                                        .shadow(color: Color.black.opacity(isLight ? 0.10 : 0.28), radius: 18, x: 0, y: 8)
                                }
                                .padding(.horizontal, DSTheme.Spacing.md)
                                .transition(.scale(scale: 0.96, anchor: .bottom).combined(with: .opacity))
                            }
                            
                            // 2B. 控制栏上方：正中间搜索药丸（点击原地放大为搜索栏）+ 右侧白天/黑夜切换按钮与亮度调节椭圆（点击控制栏内亮度按钮时在控制栏上方弹出）
                            ZStack(alignment: .bottom) {
                                // 苹果侧边音量/亮度 HUD 风格竖向椭圆滑杆 + 顶部白天/黑夜切换按钮（在底部控制栏上方右侧显示）
                                if isBrightnessSliderVisible && !isSearchActive {
                                    HStack {
                                        Spacer()
                                        VStack(spacing: 10) {
                                            // 白天/黑夜切换按钮（位于亮度调节胶囊正上方）
                                            Button {
                                                #if canImport(UIKit)
                                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                #endif
                                                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                                    viewModel.toggleDayNightMode()
                                                }
                                            } label: {
                                                Image(systemName: viewModel.readerTheme == 3 ? "sun.max.fill" : "moon.fill")
                                                    .font(.system(size: 16, weight: .semibold))
                                                    .foregroundStyle(
                                                        viewModel.readerTheme == 3
                                                            ? Color.orange
                                                            : (isLight ? Color.black.opacity(0.78) : Color.white.opacity(0.92))
                                                    )
                                                    .frame(width: 40, height: 40)
                                                    .background {
                                                        LiquidGlassCapsuleSurface(isLight: isLight, isExpanded: true)
                                                    }
                                                    .clipShape(Circle())
                                                    .contentShape(Circle())
                                            }
                                            .buttonStyle(.plain)
                                            
                                            // 竖向亮度调节胶囊
                                            GeometryReader { sliderGeo in
                                                let h = max(sliderGeo.size.height, 1)
                                                let fillHeight = CGFloat(min(max(viewModel.pageBrightness, 0.05), 1.0)) * h
                                                ZStack(alignment: .bottom) {
                                                    LiquidGlassCapsuleSurface(isLight: isLight, isExpanded: true)
                                                    
                                                    VStack(spacing: 0) {
                                                        Spacer(minLength: 0)
                                                        Rectangle()
                                                            .fill(
                                                                LinearGradient(
                                                                    colors: isLight ? [
                                                                        Color.white.opacity(0.95),
                                                                        Color.white.opacity(0.80)
                                                                    ] : [
                                                                        Color.white.opacity(0.88),
                                                                        Color.white.opacity(0.68)
                                                                    ],
                                                                    startPoint: .top,
                                                                    endPoint: .bottom
                                                                )
                                                            )
                                                            .frame(height: fillHeight)
                                                    }
                                                    .clipShape(Capsule(style: .continuous))
                                                    
                                                    VStack {
                                                        Text("\(Int(round(viewModel.pageBrightness * 100)))%")
                                                            .font(.system(size: 10, weight: .bold, design: .rounded))
                                                            .foregroundStyle(isLight ? Color.black.opacity(0.62) : Color.white.opacity(0.85))
                                                            .padding(.top, 11)
                                                        
                                                        Spacer()
                                                        
                                                        Image(systemName: viewModel.pageBrightness > 0.5 ? "sun.max.fill" : "sun.min.fill")
                                                            .font(.system(size: 15, weight: .semibold))
                                                            .foregroundStyle(
                                                                viewModel.pageBrightness > 0.22
                                                                    ? Color.black.opacity(0.75)
                                                                    : (isLight ? Color.black.opacity(0.70) : Color.white.opacity(0.88))
                                                            )
                                                            .padding(.bottom, 12)
                                                    }
                                                }
                                                .clipShape(Capsule(style: .continuous))
                                                .contentShape(Capsule(style: .continuous))
                                                .gesture(
                                                    DragGesture(minimumDistance: 0)
                                                        .onChanged { value in
                                                            let ratio = 1.0 - Double(value.location.y / h)
                                                            let clamped = min(max(ratio, 0.05), 1.0)
                                                            viewModel.pageBrightness = clamped
                                                        }
                                                )
                                            }
                                            .frame(width: 40, height: 152)
                                        }
                                    }
                                    .padding(.trailing, DSTheme.Spacing.md - 2)
                                    .transition(.scale(scale: 0.82, anchor: .bottomTrailing).combined(with: .opacity))
                                }
                                
                                // 正中间：原地从药丸丝滑放大为搜索栏的液态玻璃胶囊
                                ZStack {
                                    // 1. 紧凑药丸态 ("🔍 搜索")
                                    HStack(spacing: 5) {
                                        Image(systemName: "magnifyingglass")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(isLight ? Color.black.opacity(0.72) : Color.white.opacity(0.88))
                                        
                                        Text("搜索")
                                            .font(.system(size: 13, weight: .medium, design: .rounded))
                                            .foregroundStyle(isLight ? Color.black.opacity(0.78) : Color.white.opacity(0.92))
                                    }
                                    .fixedSize()
                                    .opacity(isSearchActive ? 0 : 1)
                                    .scaleEffect(isSearchActive ? 1.12 : 1.0)
                                    .allowsHitTesting(!isSearchActive)
                                    
                                    // 2. 放大展开态搜索栏内容
                                    //    左侧放大镜与右侧「取消」按钮随胶囊宽度同步向两侧丝滑展开；
                                    //    中间 TextField 保持恒定宽度 fixedInputWidth 并由容器裁剪，彻底消除动画期间 UITextField 逐帧 layoutSubviews 引起的掉帧！
                                    HStack(spacing: 8) {
                                        Image(systemName: "magnifyingglass")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(isLight ? Color.black.opacity(0.52) : Color.white.opacity(0.72))
                                        
                                        ZStack(alignment: .leading) {
                                            if searchKeyword.isEmpty {
                                                Text("输入文字进行全书精确检索...")
                                                    .font(.system(size: 15, weight: .regular, design: .rounded))
                                                    .foregroundStyle(isLight ? Color.black.opacity(0.42) : Color.white.opacity(0.46))
                                                    .lineLimit(1)
                                                    .fixedSize(horizontal: true, vertical: false)
                                                    .allowsHitTesting(false)
                                            }
                                            
                                            TextField("", text: $searchKeyword)
                                                .focused($isSearchFieldFocused)
                                                .disabled(!isSearchActive)
                                                .textFieldStyle(.plain)
                                                .font(.system(size: 15, weight: .regular, design: .rounded))
                                                .foregroundStyle(isLight ? Color.black.opacity(0.90) : Color.white.opacity(0.95))
                                                .textInputAutocapitalization(.never)
                                                .disableAutocorrection(true)
                                                .submitLabel(.search)
                                                .onSubmit {
                                                    dismissReaderKeyboard()
                                                    triggerSearchImmediately()
                                                }
                                                .frame(width: fixedInputWidth, height: expandedBarHeight)
                                        }
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                        .clipped()
                                        
                                        if !searchKeyword.isEmpty {
                                            Button {
                                                searchKeyword = ""
                                                searchResults = []
                                                isSearching = false
                                                hasSearched = false
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.system(size: 15))
                                                    .foregroundStyle(isLight ? Color.black.opacity(0.38) : Color.white.opacity(0.48))
                                            }
                                            .buttonStyle(.plain)
                                            .transition(.scale.combined(with: .opacity))
                                        }
                                        
                                        if isSearching {
                                            ProgressView()
                                                .controlSize(.small)
                                        }
                                        
                                        Rectangle()
                                            .fill(isLight ? Color.black.opacity(0.14) : Color.white.opacity(0.20))
                                            .frame(width: 0.8, height: 15)
                                        
                                        Button {
                                            dismissReaderKeyboard()
                                            withAnimation(.spring(response: 0.44, dampingFraction: 0.85)) {
                                                isSearchPillPressed = false
                                                isSearchActive = false
                                                readerKeyboardLiftOffset = 0
                                                cancelSearch()
                                            }
                                        } label: {
                                            Text("取消")
                                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                                .foregroundStyle(isLight ? Color.black.opacity(0.68) : Color.white.opacity(0.84))
                                                .padding(.vertical, 6)
                                                .padding(.horizontal, 4)
                                                .fixedSize()
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 15)
                                    .frame(width: currentPillWidth, height: currentPillHeight)
                                    .opacity(isSearchActive ? 1 : 0)
                                    .scaleEffect(isSearchActive ? 1.0 : 0.92)
                                    .allowsHitTesting(isSearchActive)
                                }
                                .frame(width: currentPillWidth, height: currentPillHeight)
                                .clipShape(Capsule(style: .continuous))
                                // NOVEL-SEARCH-GLASS-V1: One system glass surface morphs with the existing frame.
                                .nativeReaderSearchGlass()
                                .contentShape(Capsule(style: .continuous))
                                    .onTapGesture {
                                        guard !isSearchActive else { return }
                                        withAnimation(.spring(response: 0.46, dampingFraction: 0.84)) {
                                            isSearchPillPressed = false
                                            isBrightnessSliderVisible = false
                                            isPageModePillExpanded = false
                                            isTypographyPillExpanded = false
                                            isSearchActive = true
                                        }
                                    }
                                }
                                .frame(width: rowWidth)
                                .padding(.horizontal, DSTheme.Spacing.md)
                            }
                            .padding(.bottom, 12)
                            .offset(y: -readerKeyboardLiftOffset)
                            .zIndex(20)
                            
                            // 3. 原生液态玻璃悬浮底栏（包含：1.章节进度滑杆行；2.字号+排版与背景色行；3.左右对称的快捷功能按钮行）
                            VStack(spacing: DSTheme.Spacing.md) {
                                // 第 1 行：章节快捷切换行
                                HStack(spacing: 16) {
                                    Button("上一章") {
                                        jumpChapter(to: currentChapterIndex - 1)
                                    }
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(currentChapterIndex > 0 ? DSTheme.Colors.novelAccent : .secondary)
                                    .disabled(currentChapterIndex == 0)
                                    
                                    if chapters.count > 1 {
                                        Slider(
                                            value: Binding(
                                                get: { Double(currentChapterIndex) },
                                                set: { jumpChapter(to: Int($0)) }
                                            ),
                                            in: 0...Double(chapters.count - 1),
                                            step: 1
                                        )
                                        .tint(DSTheme.Colors.novelAccent)
                                    } else {
                                        Spacer()
                                    }
                                    
                                    Button("下一章") {
                                        jumpChapter(to: currentChapterIndex + 1)
                                    }
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(currentChapterIndex < chapters.count - 1 ? DSTheme.Colors.novelAccent : .secondary)
                                    .disabled(currentChapterIndex >= chapters.count - 1)
                                }
                                
                                Divider().opacity(0.2)
                                
                                // 第 2 行：左侧「字号调节 + 预设排版（点击展开覆盖字号区域展示三档选项，选择后自动缩回）」与右侧「背景主题设置」
                                HStack(spacing: DSTheme.Spacing.sm) {
                                    // 默认态：字号调节胶囊 + 紧邻右侧的排版按钮（同款胶囊 UI 风格，严格统一 30pt 高度）
                                    HStack(spacing: 8) {
                                        // 字号 (步长为 1，连续线性增减)
                                        HStack(spacing: 14) {
                                            Button("A-") {
                                                if viewModel.fontSize > 12 {
                                                    viewModel.fontSize = max(12, round(viewModel.fontSize) - 1)
                                                    recalculatePages(preservingOffset: true)
                                                }
                                            }
                                            .font(.system(size: 14, weight: .bold))
                                            
                                            Text("\(Int(round(viewModel.fontSize)))")
                                                .font(.system(size: 14, weight: .bold, design: .monospaced))
                                            
                                            Button("A+") {
                                                if viewModel.fontSize < 36 {
                                                    viewModel.fontSize = min(36, round(viewModel.fontSize) + 1)
                                                    recalculatePages(preservingOffset: true)
                                                }
                                            }
                                            .font(.system(size: 16, weight: .bold))
                                        }
                                        .padding(.horizontal, 10)
                                        .frame(height: 30)
                                        .background(
                                            Capsule()
                                                .fill(isLight ? Color.white.opacity(0.55) : Color.white.opacity(0.14))
                                        )
                                        .overlay(Capsule().strokeBorder(Color.white.opacity(isLight ? 0.65 : 0.22), lineWidth: 0.5))
                                        .opacity(isTypographyPillExpanded ? 0 : 1)
                                        .scaleEffect(isTypographyPillExpanded ? 0.92 : 1.0, anchor: .leading)
                                        .allowsHitTesting(!isTypographyPillExpanded)
                                        
                                        // 排版按钮（采用与字体大小调节完全一致的胶囊 UI 风格与 30pt 高度）
                                        Button {
                                            #if canImport(UIKit)
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            #endif
                                            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                                                isPageModePillExpanded = false
                                                isBrightnessSliderVisible = false
                                                isTypographyPillExpanded = true
                                            }
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: "text.alignleft")
                                                    .font(.system(size: 12, weight: .bold))
                                                Text(viewModel.typographyPreset.title)
                                                    .font(.system(size: 13, weight: .bold))
                                            }
                                            .padding(.horizontal, 10)
                                            .frame(height: 30)
                                            .background(
                                                Capsule()
                                                    .fill(isLight ? Color.white.opacity(0.55) : Color.white.opacity(0.14))
                                            )
                                            .overlay(Capsule().strokeBorder(Color.white.opacity(isLight ? 0.65 : 0.22), lineWidth: 0.5))
                                            .contentShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                        .opacity(isTypographyPillExpanded ? 0 : 1)
                                        .allowsHitTesting(!isTypographyPillExpanded)
                                    }
                                    .overlay(alignment: .trailing) {
                                        // 展开态：覆盖左侧字号调节与排版按钮区域，展示「紧凑 | 标准 | 舒朗」三档选项，点击任一选项后自动缩回还原字号显示
                                        if isTypographyPillExpanded {
                                            HStack(spacing: 0) {
                                                ForEach(Array(NovelTypographyPreset.allCases.enumerated()), id: \.element.rawValue) { idx, preset in
                                                    if idx > 0 {
                                                        Rectangle()
                                                            .fill(isLight ? Color.black.opacity(0.15) : Color.white.opacity(0.22))
                                                            .frame(width: 0.8, height: 14)
                                                    }
                                                    
                                                    let isSelected = viewModel.typographyPreset == preset
                                                    Button {
                                                        #if canImport(UIKit)
                                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                        #endif
                                                        if viewModel.typographyPreset != preset {
                                                            viewModel.typographyPreset = preset
                                                            recalculatePages(preservingOffset: true)
                                                        }
                                                        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                                                            isTypographyPillExpanded = false
                                                        }
                                                    } label: {
                                                        Text(preset.title)
                                                            .font(.system(size: 13, weight: .bold))
                                                            .foregroundStyle(
                                                                isSelected
                                                                    ? DSTheme.Colors.novelAccent
                                                                    : (isLight ? Color.black.opacity(0.82) : Color.white.opacity(0.92))
                                                            )
                                                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                                                            .background {
                                                                if isSelected {
                                                                    Capsule()
                                                                        .fill(DSTheme.Colors.novelAccent.opacity(isLight ? 0.14 : 0.24))
                                                                        .padding(.horizontal, 3)
                                                                        .padding(.vertical, 3)
                                                                }
                                                            }
                                                            .contentShape(Rectangle())
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                            }
                                            .padding(.horizontal, 4)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 30)
                                            .background(
                                                Capsule()
                                                    .fill(isLight ? Color.white.opacity(0.55) : Color.white.opacity(0.14))
                                            )
                                            .overlay(Capsule().strokeBorder(Color.white.opacity(isLight ? 0.65 : 0.22), lineWidth: 0.5))
                                            .transition(.scale(scale: 0.82, anchor: .trailing).combined(with: .opacity))
                                        }
                                    }
                                    .fixedSize(horizontal: true, vertical: false)
                                    .layoutPriority(1)
                                    .animation(.spring(response: 0.34, dampingFraction: 0.82), value: isTypographyPillExpanded)

                                    // READER-BACKGROUND-CONTROLS-V3: Only this bounded viewport scrolls.
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: DSTheme.Spacing.sm) {
                                        ThemeColorDot(color: Color(red: 0.96, green: 0.93, blue: 0.86), isSelected: viewModel.readerTheme == 0) {
                                            viewModel.readerTheme = 0
                                        }
                                        ThemeColorDot(color: Color(red: 0.89, green: 0.94, blue: 0.89), isSelected: viewModel.readerTheme == 1) {
                                            viewModel.readerTheme = 1
                                        }
                                        ThemeColorDot(color: Color.white, isSelected: viewModel.readerTheme == 2) {
                                            viewModel.readerTheme = 2
                                        }
                                        ThemeColorDot(color: Color(red: 0.12, green: 0.12, blue: 0.13), isSelected: viewModel.readerTheme == 3) {
                                            viewModel.readerTheme = 3
                                        }
                                        NovelCustomBackgroundButton(isSelected: viewModel.readerTheme == 4) {
                                            selectionSession.clearSelection()
                                            activeSelectedText = nil
                                            activeSelectionRange = nil
                                            backgroundSamplingImage = NovelBackgroundSnapshot.capture()
                                            isCustomBackgroundPresented = true
                                        }
                                        }
                                        .padding(.horizontal, DSTheme.NovelBackground.scrollInset)
                                        .padding(.vertical, DSTheme.NovelBackground.scrollInset)
                                    }
                                    .frame(minWidth: 0, maxWidth: .infinity)
                                    .frame(height: DSTheme.NovelBackground.scrollHeight)
                                    .contentShape(Rectangle())
                                    .clipped()
                                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                                }
                                
                                Divider().opacity(0.2)
                                
                                // 第 3 行（字号控制下一行）：
                                // 左侧：章节列表按钮 + 翻页方式椭圆气泡栏；右侧：亮度调节按钮
                                let expandedPageModeWidth = min(max(rowWidth - DSTheme.Spacing.md * 2 - 110, 172), 204)
                                let pageModePillWidth: CGFloat = isPageModePillExpanded ? expandedPageModeWidth : 36
                                HStack(spacing: 0) {
                                    // 左侧两个按钮：目录 + 翻页方式
                                    HStack(spacing: 10) {
                                        // 1. 章节列表按钮
                                        Button {
                                            #if canImport(UIKit)
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            #endif
                                            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                                isPageModePillExpanded = false
                                                isTypographyPillExpanded = false
                                                isBrightnessSliderVisible = false
                                            }
                                            showDirectorySheet = true
                                        } label: {
                                            Image(systemName: "list.bullet")
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(isLight ? Color.black.opacity(0.78) : Color.white.opacity(0.92))
                                                .frame(width: 36, height: 36)
                                                .background {
                                                    LiquidGlassCapsuleSurface(isLight: isLight, isExpanded: false, useMaterialBlur: false)
                                                }
                                                .contentShape(Circle())
                                        }
                                        .buttonStyle(.plain)
                                        
                                        // 2. 横竖翻页模式按钮 <-> 放大后的双切换按钮椭圆气泡选择栏
                                        ZStack {
                                            // 收起态圆形图标
                                            Image(systemName: viewModel.isVerticalScroll ? "scroll.fill" : "book.closed")
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(isLight ? Color.black.opacity(0.78) : Color.white.opacity(0.92))
                                                .opacity(isPageModePillExpanded ? 0 : 1)
                                                .scaleEffect(isPageModePillExpanded ? 1.15 : 1.0)
                                                .allowsHitTesting(!isPageModePillExpanded)
                                            
                                            // 展开态大药丸内容（1: 左右翻页/上下翻页 切换；2: 仿真翻页/无翻页效果 切换）
                                            HStack(spacing: 0) {
                                                Button {
                                                    #if canImport(UIKit)
                                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                    #endif
                                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                                        viewModel.isVerticalScroll.toggle()
                                                        if viewModel.isVerticalScroll {
                                                            verticalLoadedChapters = [currentChapterIndex]
                                                            verticalScrollResetID = UUID()
                                                        } else {
                                                            recalculatePages()
                                                        }
                                                    }
                                                } label: {
                                                    HStack(spacing: 4) {
                                                        Image(systemName: viewModel.isVerticalScroll ? "arrow.up.and.down.text.horizontal" : "book.pages")
                                                            .font(.system(size: 11.5, weight: .semibold))
                                                        Text(viewModel.isVerticalScroll ? "上下翻页" : "左右翻页")
                                                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                                            .lineLimit(1)
                                                            .minimumScaleFactor(0.85)
                                                    }
                                                    .foregroundStyle(isLight ? Color.black.opacity(0.84) : Color.white.opacity(0.94))
                                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                                    .contentShape(Rectangle())
                                                }
                                                .buttonStyle(.plain)
                                                
                                                Rectangle()
                                                    .fill(isLight ? Color.black.opacity(0.15) : Color.white.opacity(0.22))
                                                    .frame(width: 0.8, height: 15)
                                                
                                                Button {
                                                    #if canImport(UIKit)
                                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                    #endif
                                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                                        viewModel.isPageCurlEnabled.toggle()
                                                    }
                                                } label: {
                                                    HStack(spacing: 4) {
                                                        Image(systemName: viewModel.isPageCurlEnabled ? "doc.text.fill" : "rectangle.portrait")
                                                            .font(.system(size: 11.5, weight: .semibold))
                                                        Text(viewModel.isPageCurlEnabled ? "仿真翻页" : "无翻页效果")
                                                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                                            .lineLimit(1)
                                                            .minimumScaleFactor(0.85)
                                                    }
                                                    .foregroundStyle(isLight ? Color.black.opacity(0.84) : Color.white.opacity(0.94))
                                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                                    .contentShape(Rectangle())
                                                }
                                                .buttonStyle(.plain)
                                            }
                                            .padding(.horizontal, 6)
                                            .frame(width: expandedPageModeWidth, height: 36)
                                            .opacity(isPageModePillExpanded ? 1 : 0)
                                            .scaleEffect(isPageModePillExpanded ? 1.0 : 0.88)
                                            .allowsHitTesting(isPageModePillExpanded)
                                        }
                                        .frame(width: pageModePillWidth, height: 36)
                                        .clipShape(Capsule(style: .continuous))
                                        .background {
                                            LiquidGlassCapsuleSurface(isLight: isLight, isExpanded: isPageModePillExpanded, useMaterialBlur: false)
                                        }
                                        .contentShape(Capsule(style: .continuous))
                                        .onTapGesture {
                                            guard !isPageModePillExpanded else { return }
                                            #if canImport(UIKit)
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            #endif
                                            withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
                                                isBrightnessSliderVisible = false
                                                isTypographyPillExpanded = false
                                                isPageModePillExpanded = true
                                            }
                                        }
                                    }
                                    
                                    Spacer(minLength: 8)
                                    
                                    // 右侧按钮：亮度调整（点击后在底部控制栏上方弹出「白天/黑夜切换 + 竖向亮度调节胶囊」）
                                    Button {
                                        #if canImport(UIKit)
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        #endif
                                        dismissReaderKeyboard()
                                        viewModel.refreshBrightnessFromScreen()
                                        withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                                            if isSearchActive {
                                                isSearchActive = false
                                                readerKeyboardLiftOffset = 0
                                                cancelSearch()
                                            }
                                            isPageModePillExpanded = false
                                            isTypographyPillExpanded = false
                                            isBrightnessSliderVisible.toggle()
                                        }
                                    } label: {
                                        Image(systemName: isBrightnessSliderVisible ? "sun.max.fill" : "sun.max")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(
                                                isBrightnessSliderVisible
                                                    ? DSTheme.Colors.novelAccent
                                                    : (isLight ? Color.black.opacity(0.78) : Color.white.opacity(0.92))
                                            )
                                            .frame(width: 36, height: 36)
                                            .background {
                                                LiquidGlassCapsuleSurface(isLight: isLight, isExpanded: false, useMaterialBlur: false)
                                            }
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                                .animation(.spring(response: 0.36, dampingFraction: 0.80), value: isPageModePillExpanded)
                            }
                            .padding(DSTheme.Spacing.md)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if isPageModePillExpanded || isTypographyPillExpanded || isBrightnessSliderVisible {
                                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                                        isPageModePillExpanded = false
                                        isTypographyPillExpanded = false
                                        isBrightnessSliderVisible = false
                                    }
                                }
                            }
                            .background {
                                GeometryReader { barGeo in
                                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                                        .fill(.ultraThinMaterial)
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                                .strokeBorder(Color.white.opacity(isLight ? 0.65 : 0.20), lineWidth: 0.5)
                                        }
                                        .shadow(color: Color.black.opacity(isLight ? 0.10 : 0.28), radius: 16, x: 0, y: 6)
                                        .onAppear {
                                            let barTopY = barGeo.frame(in: .global).minY
                                            if barTopY > 100 {
                                                readerSearchRestingMaxY = barTopY - 12
                                            }
                                        }
                                }
                            }
                            .padding(.horizontal, DSTheme.Spacing.md)
                            .padding(.bottom, max(effectiveBottomSafe, 16) + 8)
                        }
                        .transition(.opacity)
                    }
                }
                .onAppear {
                    updateContainerSize(geoSize: geo.size, effectiveTopSafe: effectiveTopSafe, effectiveBottomSafe: effectiveBottomSafe)
                }
                .onChange(of: geo.size) { _, newSize in
                    // 搜索激活/键盘弹出或非前台激活态（后台多任务快照）期间禁止触发全章 CoreText 重分页，避免后台重置 UIPageViewController
                    guard scenePhase == .active, !isSearchActive else { return }
                    updateContainerSize(geoSize: newSize, effectiveTopSafe: effectiveTopSafe, effectiveBottomSafe: effectiveBottomSafe)
                }
                .onChange(of: videoEngine.isPiPActive) { _, _ in
                    updateContainerSize(geoSize: geo.size, effectiveTopSafe: effectiveTopSafe, effectiveBottomSafe: effectiveBottomSafe)
                }
                // [IPHONE-LAYOUT-V4] 首次窗口测量及安全区更新后，保持字符位置并重新核对分页高度。
                .onChange(of: phoneLayout) { _, _ in
                    guard scenePhase == .active, !isSearchActive else { return }
                    updateContainerSize(geoSize: geo.size, effectiveTopSafe: effectiveTopSafe, effectiveBottomSafe: effectiveBottomSafe)
                }
                .onChange(of: isSearchActive) { _, active in
                    if !active {
                        dismissReaderKeyboard()
                    }
                }
                .onChange(of: showControls) { _, visible in
                    if !visible {
                        isPageModePillExpanded = false
                        isTypographyPillExpanded = false
                        isBrightnessSliderVisible = false
                        if isSearchActive {
                            dismissReaderKeyboard()
                            isSearchActive = false
                            readerKeyboardLiftOffset = 0
                            cancelSearch()
                        }
                    } else {
                        viewModel.refreshBrightnessFromScreen()
                    }
                }
            #if canImport(UIKit)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notif in
                guard isSearchActive,
                      let endFrame = notif.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
                    return
                }
                let screenHeight = UIScreen.main.bounds.height
                if endFrame.minY >= screenHeight - 10 {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        readerKeyboardLiftOffset = 0
                    }
                } else {
                    let baseMaxY = readerSearchRestingMaxY > 0 ? readerSearchRestingMaxY : (screenHeight - 165)
                    let neededLift = max(0, baseMaxY - endFrame.minY + 12)
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        readerKeyboardLiftOffset = neededLift
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    readerKeyboardLiftOffset = 0
                }
            }
            #endif
            .animation(.easeInOut(duration: 0.25), value: showControls)
            .ignoresSafeArea(edges: !videoEngine.isPiPActive ? .all : .bottom)
        }
        .ignoresSafeArea(.keyboard)
        // READER-STATUS-V1: System time, signal and battery follow the control overlay.
        .statusBarHidden(!showControls)
        .preference(key: NovelReaderBookmarkPreference.self, value: currentPageHasBookmark)
        .preferredColorScheme(videoEngine.isPiPActive ? .dark : textControlColorScheme)
        .alert("无法完成修正", isPresented: Binding(get: { correctionError != nil }, set: { if !$0 { correctionError = nil } })) {
            Button("确定", role: .cancel) { correctionError = nil }
        } message: {
            Text(correctionError ?? "")
        }
        .overlay(alignment: .top) {
            if let bookmarkFeedback {
                NovelBookmarkToastView(message: bookmarkFeedback)
                    .padding(.top, windowSafeAreaTop + DSTheme.Spacing.md)
                    .allowsHitTesting(false)
            }
        }
        .task(id: bookmarkFeedback) {
            guard bookmarkFeedback != nil else { return }
            do { try await Task.sleep(for: .seconds(DSTheme.NovelReadingRecords.bookmarkFeedbackSeconds)) }
            catch { return }
            bookmarkFeedback = nil
        }
        .alert("书签提示", isPresented: Binding(get: { readingRecords.errorMessage != nil && !showDirectorySheet },
                                             set: { if !$0 { readingRecords.errorMessage = nil } })) {
            Button("确定", role: .cancel) { readingRecords.errorMessage = nil }
        } message: { Text(readingRecords.errorMessage ?? "") }
        // [END CUSTOM-STATUSBAR]
        .onAppear {
            sessionStartDate = Date()
            isFavorite = novel.isFavorite
            loadBookContent()
            scheduleHuskyEyeCareReminder()
            #if canImport(UIKit)
            AppBrightnessManager.shared.applyAppBrightnessIfNeeded()
            viewModel.refreshBrightnessFromScreen()
            #endif
        }
        .onChange(of: isBookLoading) { _, loading in
            if !loading {
                scheduleHuskyEyeCareReminder()
            }
        }
        .onChange(of: activeSelectedText) { _, text in
            if text == nil && !selectionSession.isDragging && selectionSession.hasSelection {
                selectionSession.clearSelection()
            }
        }
        .onDisappear {
            speechReader.stop()
            isSpeechSettingsPresented = false
            huskyReminderTask?.cancel()
            huskyReminderTask = nil
            huskyReminderStartDate = nil
            progressSaveTask?.cancel()
            saveCurrentProgress()
            let elapsed = Date().timeIntervalSince(sessionStartDate)
            if elapsed >= 3 {
                StorageCoordinator.shared.recordUsage(seconds: elapsed, for: .novel)
            }
        }
        .onChange(of: currentChapterIndex) { _, _ in
            scheduleSaveProgress()
        }
        .onChange(of: currentPageIndex) { _, _ in
            scheduleSaveProgress()
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            switch newPhase {
            case .active:
                sessionStartDate = Date()
                scheduleHuskyEyeCareReminder()
                viewModel.refreshBrightnessFromScreen()
            case .inactive:
                bookmarkPullState.distance = 0
                bookmarkPullState.isEligible = false
                bookmarkPullStarted = false
                bookmarkPullLocation = nil
                bookmarkPullTargets = []
                if oldPhase == .active {
                    huskyReminderTask?.cancel()
                    huskyReminderTask = nil
                    huskyReminderStartDate = nil
                    progressSaveTask?.cancel()
                    saveCurrentProgress()
                    let elapsed = Date().timeIntervalSince(sessionStartDate)
                    if elapsed >= 3 {
                        StorageCoordinator.shared.recordUsage(seconds: elapsed, for: .novel)
                    }
                    sessionStartDate = Date()
                }
            case .background:
                huskyReminderTask?.cancel()
                huskyReminderTask = nil
                huskyReminderStartDate = nil
                progressSaveTask?.cancel()
            @unknown default:
                break
            }
        }
        .onChange(of: searchKeyword) { _, newValue in
            searchTask?.cancel()
            let query = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else {
                searchResults = []
                isSearching = false
                hasSearched = false
                return
            }
            isSearching = true
            hasSearched = false
            searchTask = Task {
                try? await Task.sleep(nanoseconds: 1_000_000_000) // 1 秒无新输入自动检索全文精确匹配
                guard !Task.isCancelled else { return }
                await performFullTextSearch(query: query)
            }
        }
        // READER-SPEECH-SHEET-V3: Native presentation isolates controls from reader gestures.
        .sheet(isPresented: $isSpeechSettingsPresented, onDismiss: {
            selectionSession.suppressPageInteraction()
        }) {
            NovelSpeechSettingsWindow(model: speechReader, restartTitle: viewModel.isVerticalScroll ? "从本章朗读" : "从当前页朗读", onRestart: startReadingAloud, onDismiss: {
                isSpeechSettingsPresented = false
            })
            .environment(\.colorScheme, textControlColorScheme)
            .enableGlobalAdaptiveHighRefresh()
        }
        .overlay {
            if let underline = editingSelectionNote {
                selectionNoteEditor(for: underline)
            }
        }
        .fullScreenCover(item: $activeRecordContext) { context in
            NovelRecordContextPage(context: context) { location in
                activeRecordContext = nil
                navigateToReadingRecord(location)
            }
            .environment(\.colorScheme, textControlColorScheme)
        }
        .sheet(isPresented: $showDirectorySheet, onDismiss: {
            underlineRefreshTrigger = UUID()
            // Present only after the directory has finished dismissing.
            if let context = pendingRecordContext {
                activeRecordContext = context
                pendingRecordContext = nil
            }
        }) {
            NovelChapterDirectorySheet(
                model: readingRecords,
                chapters: chapters,
                currentChapterIndex: currentChapterIndex,
                currentLocation: currentDirectoryLocation,
                isVerticalReading: viewModel.isVerticalScroll,
                onSelectLocation: navigateToReadingRecord,
                onPreviewContext: { pendingRecordContext = $0 }
            )
            .environment(\.colorScheme, textControlColorScheme)
            .enableGlobalAdaptiveHighRefresh()
        }
        .sheet(isPresented: $isCustomBackgroundPresented, onDismiss: { backgroundSamplingImage = nil }) {
            NovelCustomBackgroundSheet(samplingImage: backgroundSamplingImage) {
                viewModel.readerTheme = 4
            }
            .environment(\.colorScheme, textControlColorScheme)
        }
        .sheet(isPresented: $isShareCardPresented, onDismiss: {
            // Start the scene only after the native sharing sheet has finished closing.
            if let item = pendingPaperPlaneCastItem {
                pendingPaperPlaneCastItem = nil
                paperPlaneCastItem = item
            }
        }) {
            NovelShareCardSheet(
                chapterTitle: shareCardChapterTitle,
                quoteText: shareCardQuoteText,
                novelTitle: novel.title,
                onShareToPool: { item in
                    pendingPaperPlaneCastItem = item
                }
            )
            .environment(\.colorScheme, textControlColorScheme)
            .enableGlobalAdaptiveHighRefresh()
        }
        .overlay {
            if let item = paperPlaneCastItem {
                NovelSharePoolPaperPlaneView(item: item) {
                    withAnimation(.easeOut(duration: 0.3)) {
                        paperPlaneCastItem = nil
                    }
                }
                .id(item.id)
                .environment(\.colorScheme, textControlColorScheme)
                .transition(.opacity)
                .zIndex(999)
            }
        }
        .overlay {
            if isCorrectionSheetPresented {
                NovelCorrectionSheet(
                    originalText: correctionOriginalText,
                    chapterTitle: currentChapter?.title ?? novel.title,
                    onConfirm: { replacement, scope in
                        if applyCorrection(original: correctionOriginalText, replacement: replacement, scope: scope) {
                            isCorrectionSheetPresented = false
                        }
                    },
                    onDismiss: {
                        isCorrectionSheetPresented = false
                    }
                )
                .environment(\.colorScheme, textControlColorScheme)
            }
        }
        .overlay {
            if isRubySheetPresented {
                NovelRubyEditSheet(
                    character: rubyTargetCharacter,
                    existingRuby: activeTappedRuby?.rubyText,
                    onSave: { rubyText in
                        applyRuby(character: rubyTargetCharacter, charIndex: rubyTargetCharIndex, rubyText: rubyText)
                        selectionSession.suppressPageInteraction()
                        isRubySheetPresented = false
                        activeTappedRuby = nil
                    },
                    onDismiss: {
                        selectionSession.suppressPageInteraction()
                        isRubySheetPresented = false
                        activeTappedRuby = nil
                    }
                )
                .environment(\.colorScheme, textControlColorScheme)
            }
        }
    }
    
    // MARK: - 正文纠错修正与批量替换 (仅修改 / 修改本章 / 修改全文)
    @discardableResult
    private func applyCorrection(original: String, replacement: String, scope: NovelCorrectionScope) -> Bool {
        guard !original.isEmpty, !replacement.isEmpty, original != replacement,
              let targetRange = correctionTargetRange ?? activeSelectionRange else { return false }
        let offset = currentChapter.flatMap {
            NovelCorrectionManager.shared.pageOffset(in: $0.content, pages: currentPages, index: currentPageIndex)
        }
        let chapterRange = offset.map { NSRange(location: $0 + targetRange.location, length: targetRange.length) }
        let correction = NovelTextCorrection(
            bookID: novel.id, originalText: original, replacementText: replacement, scope: scope,
            chapterIndex: currentChapterIndex, pageIndex: currentPageIndex, range: targetRange
        )
        guard let updated = NovelCorrectionManager.shared.applyCorrection(correction, chapterRange: chapterRange, chapters: chapters) else {
            correctionError = "选中位置已变化，请重新选中文字后修正。"
            return false
        }
        chapters = updated
        refreshCorrectedPages()
        return true
    }

    private func revertCorrection(_ correction: NovelTextCorrection) {
        guard let updated = NovelCorrectionManager.shared.revertCorrection(correction, chapters: chapters) else {
            correctionError = "这条修正缺少有效定位，或文字已再次修改，无法安全撤销。"
            return
        }
        chapters = updated
        refreshCorrectedPages()
    }

    private func refreshCorrectedPages() {
        NovelParserEngine.shared.storeCachedChapters(chapters, for: novel.id)
        NovelParserEngine.shared.invalidatePaginationCache(for: novel.id)
        recalculatePages(preservingOffset: true)
        underlineRefreshTrigger = UUID()
    }

    // MARK: - 汉字注音添加逻辑
    private func applyRuby(character: String, charIndex: Int, rubyText: String) {
        let ruby = NovelRubyAnnotation(
            bookID: novel.id,
            chapterIndex: currentChapterIndex,
            pageIndex: currentPageIndex,
            charIndex: charIndex,
            character: character,
            rubyText: rubyText
        )
        NovelCorrectionManager.shared.addRuby(ruby)
        underlineRefreshTrigger = UUID()
    }
    
    private var currentChapter: NovelChapter? {
        guard currentChapterIndex < chapters.count else { return nil }
        return chapters[currentChapterIndex]
    }
    
    private var currentPageContent: String {
        if currentPageIndex < currentPages.count {
            return currentPages[currentPageIndex]
        }
        return ""
    }
    
    private func scheduleHuskyEyeCareReminder() {
        guard !isBookLoading, huskyReminderTask == nil else { return }
        huskyReminderTask = Task { @MainActor in
            while !Task.isCancelled {
                // 连续阅读满 1 小时（3600 秒）后触发哈士奇探头护眼提醒
                try? await Task.sleep(nanoseconds: 3_600_000_000_000)
                guard !Task.isCancelled else { return }
                huskyReminderStartDate = Date()
                try? await Task.sleep(nanoseconds: 8_800_000_000) // 动画完整播放结束后自动清理
                guard !Task.isCancelled else { return }
                huskyReminderStartDate = nil
            }
        }
    }
    
    private func appendNextVerticalChapterIfNeeded(after chapterIdx: Int) {
        let nextIdx = chapterIdx + 1
        guard nextIdx < chapters.count else { return }
        if verticalLoadedChapters.isEmpty {
            verticalLoadedChapters = [chapterIdx, nextIdx]
        } else if !verticalLoadedChapters.contains(nextIdx) {
            verticalLoadedChapters.append(nextIdx)
        }
    }
    
    private func handlePageChanged(newChapter: Int, newPage: Int) {
        activeSelectedText = nil
        activeSelectionRange = nil
        activeTappedUnderline = nil
        if newChapter != currentChapterIndex {
            currentChapterIndex = newChapter
            recalculatePages()
        }
        let targetPage = min(newPage, max(currentPages.count - 1, 0))
        if currentPageIndex != targetPage {
            currentPageIndex = targetPage
        }
        scheduleSaveProgress()
    }
    
    private func toggleFavorite() {
        isFavorite.toggle()
        if let idx = StorageCoordinator.shared.novelItems.firstIndex(where: { $0.id == novel.id }) {
            StorageCoordinator.shared.novelItems[idx].isFavorite = isFavorite
            StorageCoordinator.shared.saveData()
        }
    }
    
    private func updateContainerSize(geoSize: CGSize, effectiveTopSafe: CGFloat, effectiveBottomSafe: CGFloat) {
        let isPiP = videoEngine.isPiPActive
        let topHeaderPad: CGFloat = isPiP ? 8 : (effectiveTopSafe + 4)
        let bottomFooterPad: CGFloat = effectiveBottomSafe > 0 ? (effectiveBottomSafe - 6) : 16
        let headerHeight: CGFloat = topHeaderPad + 22
        let footerHeight: CGFloat = bottomFooterPad + 18
        let w = max(geoSize.width, 100)
        let h = max(geoSize.height - headerHeight - footerHeight, 60)
        if abs(self.containerSize.width - w) > 0.5 || abs(self.containerSize.height - h) > 0.5 {
            let preservedCharOffset: Int? = (hasRestoredProgress && !currentPages.isEmpty)
                ? currentPages.prefix(currentPageIndex).reduce(0) { $0 + $1.count }
                : nil
            self.containerSize = CGSize(width: w, height: h)
            self.recalculatePages()
            if let offset = preservedCharOffset, offset > 0, !currentPages.isEmpty {
                var accumulated = 0
                var matchedPage = 0
                for (idx, pageStr) in currentPages.enumerated() {
                    if offset < accumulated + pageStr.count {
                        matchedPage = idx
                        break
                    }
                    accumulated += pageStr.count
                }
                self.currentPageIndex = min(matchedPage, max(currentPages.count - 1, 0))
            }
        }
    }
    
    private func startReadingAloud() {
        guard !isBookLoading, let chapter = currentChapter else { return }
        let pageOffset = viewModel.isVerticalScroll ? 0 : (NovelCorrectionManager.shared.pageOffset(
            in: chapter.content, pages: currentPages, index: currentPageIndex
        ) ?? 0)
        speechReader.start(chapters: chapters, chapterIndex: currentChapterIndex, offset: pageOffset)
    }

    // NOVEL-NOTE-COMPACT-V2: Explicit dismissal keeps the reader open and consumes the closing touch.
    private func selectionNoteEditor(for underline: NovelUnderline) -> some View {
        NovelReadingNoteEditor(underline: underline, onSave: { text in
                let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
                let exists = NovelUnderlineManager.shared.loadUnderlines(for: novel.id).contains { $0.id == underline.id }
                guard exists || !note.isEmpty else { return }
                let updated = underline.withNote(note.isEmpty ? nil : note)
                if exists, note.isEmpty, underline.isStandaloneNote == true {
                    NovelUnderlineManager.shared.removeUnderline(id: underline.id, bookID: novel.id)
                } else if exists { NovelUnderlineManager.shared.updateUnderline(updated) }
                else { NovelUnderlineManager.shared.addUnderline(updated) }
                readingRecords.refreshNotes()
                underlineRefreshTrigger = UUID()
        }, onDismiss: {
            selectionSession.suppressPageInteraction()
            editingSelectionNote = nil
            underlineRefreshTrigger = UUID()
        })
        .id(underline.id)
        .environment(\.colorScheme, textControlColorScheme)
        .enableGlobalAdaptiveHighRefresh()
    }

    private func handleSavedAnnotationTap(_ annotation: NovelUnderline, rect: CGRect) {
        selectionSession.suppressPageInteraction()
        showControls = false
        activeSelectedText = nil
        activeSelectionRange = nil
        activeTappedCorrection = nil
        activeTappedRuby = nil
        activeTappedUnderline = nil
        activeTappedNote = nil
        if annotation.isNoteAnnotation {
            activeNoteAnchorRect = rect
            activeTappedNote = annotation
        } else {
            activeUnderlineAnchorRect = rect
            activeTappedUnderline = annotation
        }
    }

    private func handleReaderPageTap(location: CGPoint, fromCanvas: Bool = false) {
        guard !isTextOperationPresented else { return }
        if !fromCanvas && (selectionSession.ignoresOuterTap || selectionSession.consumePageInteraction()) { return }
        guard !isSelectingText else { return }
        if activeSelectedText != nil || activeTappedUnderline != nil {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                activeSelectedText = nil
                activeSelectionRange = nil
                activeTappedUnderline = nil
            }
            return
        }
        if isSearchActive {
            dismissReaderKeyboard()
            withAnimation(.spring(response: 0.44, dampingFraction: 0.85)) {
                isSearchActive = false
                readerKeyboardLiftOffset = 0
                cancelSearch()
            }
        } else if isPageModePillExpanded || isTypographyPillExpanded || isBrightnessSliderVisible {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                isPageModePillExpanded = false
                isTypographyPillExpanded = false
                isBrightnessSliderVisible = false
            }
        } else {
            handleTapGesture(location: location, fromCanvas: fromCanvas)
        }
    }

    private func handleTapGesture(location: CGPoint, fromCanvas: Bool = false) {
        guard !isTextOperationPresented, !isSelectingText, !isBookLoading else { return }
        if !fromCanvas && (selectionSession.ignoresOuterTap || selectionSession.consumePageInteraction()) { return }
        if viewModel.isVerticalScroll {
            withAnimation(.easeInOut(duration: 0.25)) {
                showControls.toggle()
            }
            return
        }
        let screenWidth = UIScreen.main.bounds.width
        let centerAreaLeft = screenWidth * 0.28
        let centerAreaRight = screenWidth * 0.72

        if location.x > centerAreaLeft && location.x < centerAreaRight {
            withAnimation(.easeInOut(duration: 0.25)) {
                showControls.toggle()
            }
        } else if location.x <= centerAreaLeft {
            if currentChapterIndex > 0 || currentPageIndex > 0 {
                if viewModel.isPageCurlEnabled {
                    pageTurnDirection = .backward
                    pageTurnRequestID += 1
                } else {
                    previousPage()
                }
            }
        } else if location.x >= centerAreaRight {
            if currentChapterIndex < chapters.count - 1 || currentPageIndex < currentPages.count - 1 {
                if viewModel.isPageCurlEnabled {
                    pageTurnDirection = .forward
                    pageTurnRequestID += 1
                } else {
                    nextPage()
                }
            }
        }
    }

    private func previousPage() {
        activeSelectedText = nil
        activeSelectionRange = nil
        activeTappedUnderline = nil
        if currentPageIndex > 0 {
            currentPageIndex -= 1
        } else if currentChapterIndex > 0 {
            jumpChapter(to: currentChapterIndex - 1, toLastPage: true)
        }
    }
    
    private func nextPage() {
        activeSelectedText = nil
        activeSelectionRange = nil
        activeTappedUnderline = nil
        if currentPageIndex < currentPages.count - 1 {
            currentPageIndex += 1
        } else if currentChapterIndex < chapters.count - 1 {
            jumpChapter(to: currentChapterIndex + 1, toLastPage: false)
        }
    }
    
    private func jumpChapter(to chapterIndex: Int, toLastPage: Bool = false) {
        guard chapterIndex >= 0 && chapterIndex < chapters.count else { return }
        activeSelectedText = nil
        activeSelectionRange = nil
        activeTappedUnderline = nil
        currentChapterIndex = chapterIndex
        verticalLoadedChapters = [chapterIndex]
        verticalScrollResetID = UUID()
        recalculatePages()
        if toLastPage && !currentPages.isEmpty {
            currentPageIndex = currentPages.count - 1
        } else {
            currentPageIndex = 0
        }
    }
    
    private var currentPageHasBookmark: Bool { !currentPageBookmarks.isEmpty }

    private var currentPageBookmarks: [NovelReadingBookmark] {
        guard !readingRecords.bookmarks.isEmpty else { return [] }
        let location = currentDirectoryLocation
        let length = (currentPageContent as NSString).length
        return readingRecords.bookmarks.filter { bookmark in
            guard bookmark.location.chapterIndex == currentChapterIndex else { return false }
            if viewModel.isVerticalScroll {
                // Vertical pulls bookmark the chapter opening; don't delete other page bookmarks in the chapter.
                return bookmark.location.utf16Offset == location.utf16Offset ||
                    (bookmark.location.utf16Offset == nil && bookmark.location.pageIndex == 0)
            }
            if let start = location.utf16Offset, let offset = bookmark.location.utf16Offset {
                return offset >= start && offset < start + max(length, 1)
            }
            return bookmark.location.pageIndex == currentPageIndex
        }
    }

    private func togglePulledBookmark(at location: NovelReadingLocation, existing: [NovelReadingBookmark]) {
        guard chapters.indices.contains(location.chapterIndex) else { return }
        if existing.isEmpty {
            readingRecords.addBookmark(at: location)
        } else {
            readingRecords.deleteBookmarks(ids: Set(existing.map(\.id)))
        }
        guard readingRecords.errorMessage == nil else { return }
        bookmarkFeedback = existing.isEmpty ? "已添加书签" : "已删除书签"
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        selectionSession.suppressPageInteraction()
    }

    // READER-NAVIGATION-V1: Bookmarks use chapter text offsets, independent of font size.
    private var currentDirectoryLocation: NovelReadingLocation {
        let page = viewModel.isVerticalScroll ? 0 : currentPageIndex
        let offset = currentChapter.flatMap {
            NovelCorrectionManager.shared.pageOffset(in: $0.content, pages: currentPages, index: page)
        }
        let excerpt = viewModel.isVerticalScroll ? (currentChapter?.content ?? "") : currentPageContent
        return NovelReadingLocation(chapterIndex: currentChapterIndex, pageIndex: page,
                                    utf16Offset: offset, pageRangeOffset: 0,
                                    excerpt: String(excerpt.prefix(DSTheme.NovelReadingRecords.excerptCharacterLimit)))
    }

    private func navigateToReadingRecord(_ location: NovelReadingLocation) {
        guard chapters.indices.contains(location.chapterIndex) else { return }
        selectionSession.clearSelection()
        activeTappedRuby = nil
        activeTappedCorrection = nil
        showControls = false
        jumpChapter(to: location.chapterIndex)
        let source = chapters[location.chapterIndex].content as NSString
        let fallbackPage = min(max(location.pageIndex, 0), max(currentPages.count - 1, 0))
        let fallback = NovelCorrectionManager.shared.pageOffset(in: chapters[location.chapterIndex].content,
                                                               pages: currentPages, index: fallbackPage) ?? 0
        var offset = min(max(location.utf16Offset ?? (fallback + location.pageRangeOffset), 0), source.length)
        // Resolve changed text by the nearest matching excerpt instead of blindly using an old page number.
        if !location.excerpt.isEmpty {
            var cursor = 0
            var nearest: Int?
            while cursor < source.length {
                let match = source.range(of: location.excerpt, options: .literal,
                                         range: NSRange(location: cursor, length: source.length - cursor))
                guard match.location != NSNotFound else { break }
                if nearest == nil || abs(match.location - offset) < abs(nearest! - offset) { nearest = match.location }
                cursor = NSMaxRange(match)
            }
            if let nearest { offset = nearest }
        }
        var cursor = 0
        for (index, page) in currentPages.enumerated() where !page.isEmpty {
            let match = source.range(of: page, options: .literal, range: NSRange(location: cursor, length: source.length - cursor))
            guard match.location != NSNotFound else { continue }
            if match.location > offset { break }
            currentPageIndex = index
            if offset < NSMaxRange(match) { break }
            cursor = NSMaxRange(match)
        }
    }

    // MARK: - 全文精确搜索与智能跳转
    @MainActor
    private func performFullTextSearch(query: String) async {
        guard !query.isEmpty else {
            self.searchResults = []
            self.isSearching = false
            self.hasSearched = false
            return
        }
        
        let allChapters = self.chapters
        let results = await Task.detached(priority: .userInitiated) {
            var found: [NovelSearchResult] = []
            for (chapterIdx, chapter) in allChapters.enumerated() {
                guard !Task.isCancelled else { break }
                let text = chapter.content
                var searchStart = text.startIndex
                while searchStart < text.endIndex,
                      let range = text.range(of: query, options: .literal, range: searchStart..<text.endIndex) {
                    guard !Task.isCancelled else { break }
                    
                    let prefixStart = text.index(range.lowerBound, offsetBy: -18, limitedBy: text.startIndex) ?? text.startIndex
                    let suffixEnd = text.index(range.upperBound, offsetBy: 22, limitedBy: text.endIndex) ?? text.endIndex
                    
                    let prefix = String(text[prefixStart..<range.lowerBound])
                    let matched = String(text[range])
                    let suffix = String(text[range.upperBound..<suffixEnd])
                    let charOffset = text.distance(from: text.startIndex, to: range.lowerBound)
                    
                    found.append(NovelSearchResult(
                        chapterIndex: chapterIdx,
                        chapterTitle: chapter.title,
                        prefix: prefix,
                        matchedText: matched,
                        suffix: suffix,
                        charOffset: charOffset
                    ))
                    
                    if found.count >= 200 { break }
                    searchStart = range.upperBound
                }
                if found.count >= 200 { break }
            }
            return found
        }.value
        
        guard !Task.isCancelled else { return }
        self.searchResults = results
        self.isSearching = false
        self.hasSearched = true
    }
    
    private func triggerSearchImmediately() {
        searchTask?.cancel()
        let query = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearching = true
        hasSearched = false
        searchTask = Task {
            await performFullTextSearch(query: query)
        }
    }
    
    private func dismissReaderKeyboard() {
        isSearchFieldFocused = false
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .forEach { $0.endEditing(true) }
        #endif
    }
    
    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchKeyword = ""
        searchResults = []
        isSearching = false
        hasSearched = false
    }
    
    private func selectSearchResult(_ result: NovelSearchResult) {
        dismissReaderKeyboard()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
            isSearchActive = false
            readerKeyboardLiftOffset = 0
            showControls = false
        }
        jumpToChapterAndOffset(chapterIndex: result.chapterIndex, charOffset: result.charOffset)
    }
    
    private func jumpToChapterAndOffset(chapterIndex: Int, charOffset: Int) {
        guard chapterIndex >= 0 && chapterIndex < chapters.count else { return }
        currentChapterIndex = chapterIndex
        verticalLoadedChapters = [chapterIndex]
        verticalScrollResetID = UUID()
        recalculatePages()
        
        var accumulated = 0
        var targetPage = 0
        for (idx, pageStr) in currentPages.enumerated() {
            accumulated += pageStr.count
            if charOffset < accumulated {
                targetPage = idx
                break
            }
        }
        currentPageIndex = min(targetPage, max(currentPages.count - 1, 0))
    }
    
    private func recalculatePages(preservingOffset: Bool = false) {
        guard let chapter = currentChapter else { return }
        let preservedCharOffset: Int? = (preservingOffset && !currentPages.isEmpty)
            ? currentPages.prefix(currentPageIndex).reduce(0) { $0 + $1.count }
            : nil
        let isPiP = videoEngine.isPiPActive
        let fallbackTopPad: CGFloat = isPiP ? 8 : (windowSafeAreaTop + 4)
        let fallbackBottomPad: CGFloat = windowSafeAreaBottom > 0 ? (windowSafeAreaBottom - 6) : 16
        let fallbackHeaderFooter: CGFloat = (fallbackTopPad + 22) + (fallbackBottomPad + 18)
        let currentWidth = containerSize.width > 50 ? containerSize.width : UIScreen.main.bounds.width
        let currentHeight = containerSize.height > 50 ? containerSize.height : max(UIScreen.main.bounds.height - fallbackHeaderFooter, 60)
        let lineSpacing = viewModel.fontSize * viewModel.lineSpacingRatio
        let printableSize = CGSize(
            width: floor(max(currentWidth - 48, 80)),
            height: floor(max(currentHeight - 34, 60))
        )
        self.currentPages = NovelParserEngine.shared.paginate(
            chapter: chapter,
            bookID: novel.id,
            containerSize: printableSize,
            fontSize: viewModel.fontSize,
            lineSpacing: lineSpacing,
            typographyPreset: viewModel.typographyPreset
        )
        if let offset = preservedCharOffset, offset > 0, !currentPages.isEmpty {
            var accumulated = 0
            var matchedPage = 0
            for (idx, pageStr) in currentPages.enumerated() {
                if offset < accumulated + pageStr.count {
                    matchedPage = idx
                    break
                }
                accumulated += pageStr.count
            }
            self.currentPageIndex = min(matchedPage, max(currentPages.count - 1, 0))
        } else if currentPageIndex >= currentPages.count {
            currentPageIndex = max(currentPages.count - 1, 0)
        }
    }
    
    private func calculateTotalProgressPercentage() -> Int {
        guard !chapters.isEmpty else { return 0 }
        let chapterRatio = Double(currentChapterIndex) / Double(chapters.count)
        let pageRatio = currentPages.isEmpty ? 0 : (Double(currentPageIndex) / Double(currentPages.count)) / Double(chapters.count)
        return min(Int((chapterRatio + pageRatio) * 100), 100)
    }
    
    private func restoreReadingProgress() {
        guard !chapters.isEmpty else { return }
        
        var targetChapter = 0
        var targetPage = 0
        var targetOffset = 0
        
        if let saved = StorageCoordinator.shared.getNovelProgress(for: novel.id) {
            targetChapter = saved.chapterIndex
            targetPage = saved.pageIndex
            targetOffset = saved.characterOffset
        } else if novel.progress > 0 {
            // 兼容旧数据或演示书籍：由 progress 比例反算章节
            let est = Int(round(novel.progress * Double(chapters.count - 1)))
            targetChapter = min(max(est, 0), chapters.count - 1)
        }
        
        let validChapter = min(max(targetChapter, 0), chapters.count - 1)
        self.currentChapterIndex = validChapter
        self.verticalLoadedChapters = [validChapter]
        self.verticalScrollResetID = UUID()
        
        recalculatePages()
        
        if targetOffset > 0 && !currentPages.isEmpty {
            var accumulated = 0
            var foundPage = 0
            for (idx, pageStr) in currentPages.enumerated() {
                if targetOffset < accumulated + pageStr.count {
                    foundPage = idx
                    break
                }
                accumulated += pageStr.count
            }
            self.currentPageIndex = min(foundPage, max(currentPages.count - 1, 0))
        } else if !currentPages.isEmpty {
            self.currentPageIndex = min(max(targetPage, 0), currentPages.count - 1)
        } else {
            self.currentPageIndex = 0
        }
    }
    
    private func saveCurrentProgress() {
        guard hasRestoredProgress, !chapters.isEmpty, currentChapterIndex < chapters.count else { return }
        
        let chapter = chapters[currentChapterIndex]
        let offset = currentPages.prefix(currentPageIndex).reduce(0) { $0 + $1.count }
        
        StorageCoordinator.shared.updateNovelProgress(
            id: novel.id,
            chapterIndex: currentChapterIndex,
            pageIndex: currentPageIndex,
            characterOffset: offset,
            totalChapters: chapters.count,
            totalPagesInChapter: max(currentPages.count, 1),
            chapterTitle: chapter.title
        )
    }
    
    private func scheduleSaveProgress() {
        guard hasRestoredProgress else { return }
        progressSaveTask?.cancel()
        progressSaveTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000) // 0.5s 防抖，避免翻页手势中的高频重复 IO
            guard !Task.isCancelled else { return }
            saveCurrentProgress()
        }
    }
    
    private func applySavedCorrectionsToLoadedChapters(_ rawChapters: [NovelChapter]) -> [NovelChapter] {
        let saved = NovelCorrectionManager.shared.loadCorrections(for: novel.id)
        guard !saved.isEmpty else { return rawChapters }
        var result = rawChapters
        for c in saved {
            switch c.scope {
            case .entireBook:
                for i in 0..<result.count {
                    let updated = result[i].content.replacingOccurrences(of: c.originalText, with: c.replacementText)
                    result[i] = NovelChapter(id: result[i].id, title: result[i].title, content: updated)
                }
            case .currentChapter, .currentSelection:
                if c.chapterIndex < result.count {
                    let updated = result[c.chapterIndex].content.replacingOccurrences(of: c.originalText, with: c.replacementText)
                    result[c.chapterIndex] = NovelChapter(id: result[c.chapterIndex].id, title: result[c.chapterIndex].title, content: updated)
                }
            }
        }
        return result
    }
    
    private func loadBookContent() {
        // 0. 若已在 init 中通过持久化缓存同步恢复完毕，直接跳过
        if !chapters.isEmpty && hasRestoredProgress && !isBookLoading {
            return
        }
        
        // 1. 优先命中内存或磁盘持久化章节缓存：0ms 瞬时打开，零主线程阻塞
        if let cached = NovelParserEngine.shared.cachedChapters(for: novel.id), !cached.isEmpty {
            self.chapters = applySavedCorrectionsToLoadedChapters(cached)
            self.restoreReadingProgress()
            self.isBookLoading = false
            self.hasRestoredProgress = true
            return
        }
        
        isBookLoading = true
        let bookID = novel.id
        let bookTitle = novel.title
        let resolvedURL = novel.resolvedFileURL
        
        // 2. 首次解析：使用 Task.detached 将磁盘/远程流读取、编码识别与多正则分章彻底移出主线程，保证进入阅读器的 120Hz 过渡动画丝滑不掉帧
        Task.detached(priority: .userInitiated) {
            if let resolvedURL = resolvedURL {
                var loadedData: Data? = nil
                if resolvedURL.isFileURL, FileManager.default.fileExists(atPath: resolvedURL.path) {
                    loadedData = try? Data(contentsOf: resolvedURL)
                } else if let scheme = resolvedURL.scheme?.lowercased(), (scheme == "http" || scheme == "https") {
                    if let (remoteData, _) = try? await URLSession.shared.data(from: resolvedURL), !remoteData.isEmpty {
                        loadedData = remoteData
                    }
                }
                if let data = loadedData, !data.isEmpty {
                    let decodedText = NovelParserEngine.shared.decodeText(from: data)
                    let totalWords = decodedText.count
                    let parsedChapters = NovelParserEngine.shared.parseChapters(from: decodedText)
                    NovelParserEngine.shared.storeCachedChapters(parsedChapters, for: bookID)
                    await MainActor.run {
                        self.chapters = self.applySavedCorrectionsToLoadedChapters(parsedChapters)
                        self.restoreReadingProgress()
                        self.isBookLoading = false
                        self.hasRestoredProgress = true
                        StorageCoordinator.shared.updateNovelMetadataAfterParse(
                            id: bookID,
                            totalChapters: parsedChapters.count,
                            totalWords: totalWords
                        )
                    }
                    return
                }
            }
            
            // [AUDIT-FIX-S13: 真实书籍文件加载失败严禁覆写为公版样例并持久化缓存，杜绝污染用户书籍]
            let isUserFile = (resolvedURL != nil || novel.localRelativePath != nil) && !StorageCoordinator.isBuiltInDefaultDemoItem(novel)
            if isUserFile {
                print("[NovelReaderView] 用户真实书籍读取失败或数据为空: \(bookTitle)")
                await MainActor.run {
                    self.bookLoadErrorMessage = "未能读取到书籍内容（文件不存在、损坏或格式不受支持）。"
                    self.isBookLoading = false
                }
                return
            }
            
            // 仅对无本地实体文件的内置公版文学名篇演示条目，生成内置全文供功能体验
            let sampleFullText = await self.generateSampleNovelText(title: bookTitle)
            let parsed = NovelParserEngine.shared.parseChapters(from: sampleFullText)
            NovelParserEngine.shared.storeCachedChapters(parsed, for: bookID)
            await MainActor.run {
                self.chapters = parsed
                self.restoreReadingProgress()
                self.isBookLoading = false
                self.hasRestoredProgress = true
            }
            // [END AUDIT-FIX-S13]
        }
    }
    
    private func generateSampleNovelText(title: String) -> String {
        if title.contains("鲁迅") || title.contains("呐喊") {
            return """
            《鲁迅经典短篇集：呐喊选篇（公版文学典藏）》
            著者：鲁迅
            【公版说明】本作品已进入公共版权领域（Public Domain），仅供阅读器排版、目录分章、字号调节与全文搜索功能演示。
            
            第1章 故乡
            我冒了严寒，回到相隔二千余里，别了二十余年的故乡去。
            时候既然是深冬；渐近故乡时，天气又阴晦了，冷风吹进船舱中，呜呜的响，从蓬隙向外一望，苍黄的天底下，远近横着几个萧索的荒村，没有一些活气。我的心禁不住悲凉起来了。阿！这不是我二十年来时时记得的故乡？
            我所记得的故乡全不如此。我的故乡好得多了。但要我记起他的美丽，说出他的佳处来，却又没有影像，也没有言辞了。仿佛也就如此。于是我自己解释说：故乡本也如此，——虽然没有进步，也未必有如我所感的悲凉，这只是我自己心情的改变罢了，因为我这次回乡，本没有什么好心绪。
            第二天我起得很迟，午饭之后，出去看了几个本家和朋友；第三天也照样。他们也都没有什么大改变，单是老了些；家中却一律忙，都在准备着“送灶”。
            这时候，我的脑里忽然闪出一幅神异的图画来：深蓝的天空中挂着一轮金黄的圆月，下面是海边的沙地，都种着一望无际的碧绿的西瓜，其间有一个十一二岁的少年，项带银圈，手捏一柄钢叉，向一匹碴尽力的刺去，那猹却将身一扭，反从他的胯下逃走了。这少年便是闰土。
            我在朦胧中，眼前展开一片海边碧绿的沙地来，上面深蓝的天空中挂着一轮金黄的圆月。我想：希望是本无所谓有，无所谓无的。这正如地上的路；其实地上本没有路，走的人多了，也便成了路。
            
            第2章 社戏
            我在倒数上去的二十年中，只看过两回中国戏，前十年是绝不看，因为没有看戏的意思和机会，那两回全在后十年，然而都没有看出什么来就走了。
            至于我看好戏的时候，却实在已经是“远哉遥遥”的了，其时恐怕我还不过十一二岁。我们鲁镇的习惯，本来是温文尔雅的，到了夏天，母亲便带我到外祖母家去住，那是临河的小村庄，名叫平桥村。
            两岸的豆麦和河底的水草所发散出来的清香，夹杂在水气中扑面的吹来；月色便朦胧在这水气里。淡黑的起伏的连山，仿佛是踊跃的铁的兽脊似的，都远远地向船尾跑去了，但我却还以为船慢。
            不多久，松柏林早在船后了，船行也并不慢，但周围的黑暗只是浓，可知已经到了深夜。他们一面议论着戏子，或笑骂，一面加紧的摇船。这一次船头的激水声更其响亮了，那航船，就像一条大白鱼背着一群孩子在浪花里蹿，连夜渔的几个老渔父，也停了艇子看着喝采起来。
            真的，一直到现在，我实在再没有吃到那夜似的好豆，——也不再看到那夜似的好戏了。
            
            第3章 孔乙己
            鲁镇的酒店的格局，是和别处不同的：都是当街一个曲尺形的大柜台，柜里面预备着热水，可以随时温酒。做工的人，傍午傍晚散了工，每每花四文铜钱，买一碗酒，——这是二十多年前的事，现在每碗要涨到十文，——靠柜外站着，热热的喝了休息；倘肯多花一文，便可以买一碟盐煮笋，或者茴香豆，做下酒物了，如果出到十几文，那就能买一样荤菜，但这些顾客，多是短衣帮，大抵没有这样阔绰。只有穿长衫的，才踱进店面隔壁的房子里，要酒要菜，慢慢地坐喝。
            孔乙己是站着喝酒而穿长衫的唯一的人。他身材很高大；青白脸色，皱纹间时常夹些伤痕；一部乱蓬蓬的花白的胡子。穿的虽然是长衫，可是又脏又破，似乎十多年没有补，也没有洗。他对人说话，总是满口之乎者也，教人半懂不懂的。因为他姓孔，别人便从描红纸上的“上大人孔乙己”这半懂不懂的话里，替他取下一个绰号，叫作孔乙己。
            孔乙己喝过半碗酒，涨红的脸色渐渐复了原，旁人便又问道，“孔乙己，你当真认识字么？”孔乙己看着问他的人，显出不屑置辩的神气。他们便接着说道，“你怎的连半个秀才也捞不到呢？”孔乙己立刻显出颓唐不安模样，脸上笼上了一层灰色，嘴里说些话；这回可是全是之乎者也之类，一些不懂了。在这时候，众人也都哄笑起来：店内外充满了快活的空气。
            
            第4章 一件小事
            我从乡下跑进京城里，一转眼已经六年了。其间耳闻目睹的所谓国家大事，算起来也很不少；但在我心里，都不留什么痕迹，倘要我寻出这些事的影响来说，便只是增长了我的坏脾气，——老实说，便是教我一天比一天的看不起人。
            但有一件小事，却于我有意义，将我从坏脾气里拖开，使我至今忘记不得。
            这是民国六年的冬天，大北风刮得正猛，我因为生计关系，不得不一早在路上走。一路几乎遇不见人，好容易才雇定了一辆人力车，教他拉到S门去。不一会，北风小了，路上浮尘早已刮净，剩下一条洁白的大道来，车夫也跑得更快。刚近S门，忽而车把上带着一个人，慢慢地倒了。
            车夫便毫不踌躇地搀着伊的臂膊，一步一步的向前走。我有些诧异，忙看前面，是一所巡警分驻所，大风之后，外面也不见人。这车夫扶着那老女人，便正是向那大门走去。
            我这时突然感到一种异样的感觉，觉得他满身灰尘的后影，刹时高大了，而且愈走愈大，须仰视才见。而且他对于我，渐渐的又几乎变成一种威压，甚而至于要榨出皮袍下面藏着的“小”来。
            这事到了现在，还是时时记起。我因此也时时熬了苦痛，努力的要想到我自己。几年来的文治武力，在我早如幼小时候所读过的“子曰诗云”一般，背不上半句了。独有这一件小事，却总是浮在我眼前，有时反更分明，教我惭愧，催我自新，并且增长我的勇气和希望。
            """
        } else if title.contains("世界经典") || title.contains("欧·亨利") {
            return """
            《世界经典短篇小说选（公版译本典藏）》
            著者：欧·亨利 / 莫泊桑 / 王尔德
            【公版说明】本合集收录的作品均属世界公版文学经典（Public Domain），供阅读器多章节分章、书签与排版功能演示。
            
            第1章 麦琪的礼物（欧·亨利）
            一元八角七分。全都在这儿了，其中六角是一分一分的铜板。这些铜板是跟杂货店老板、菜贩子和肉店老板那儿软磨硬泡，甚至每次讨价还价省下一两分钱，直弄得自己面红耳赤才积攒下来的。德拉数了三遍，还是一元八角七分，而第二天就是圣诞节了。
            威灵顿夫妇有两样东西特别引以为傲：一样是吉姆那块从祖父传给父亲、又从父亲传给他的金表；另一样就是德拉的一头秀发。如果示巴女王住在气井对面的公寓里，德拉总有一天会把头发垂到窗外去晾干，让女王的珠宝和礼物相形见绌。
            德拉瀑布般的秀发垂落下来，波光粼粼，宛如褐色的流水。她迅速把头发重新挽起，披上旧褐色的外套，戴上旧褐色的帽子，裙角一甩，眼里闪着晶莹的泪花，穿过门厅奔下楼去。
            当吉姆晚上推门走进屋里时，他们才发现彼此都为了给对方买最珍贵的圣诞礼物，而卖掉了自己最宝贵的东西：德拉卖掉了长发，为吉姆买了一条白金表链；而吉姆卖掉了金表，为德拉买了一套梦寐以求的玳瑁发梳。
            但在所有送礼和受礼的人当中，像他们这样的人是最聪明的。无论在什么地方，他们都是最聪明的——他们就是带来圣诞礼物的麦琪。
            
            第2章 最后一片藤叶（欧·亨利）
            在华盛顿广场西边的小街区里，街道横七竖八地交错着，分成了许多叫做“胡同”的小块。苏艾和琼珊的画室就设在一座三层砖房的顶楼上。
            到了十一月，一个冷酷无情、肉眼看不见、医生们称之为“肺炎”的不速之客，在艺术区里蹑手蹑脚地游荡起来。琼珊病倒在铁床上，一动不动地望着窗外隔壁砖墙上的常春藤。
            “十二，”她低声数着，过了一会儿又是“十一”，接着是“十”和“九”。
            “当最后一片叶子掉下来的时候，我也该走了。”琼珊轻声对苏艾说。
            楼下住着年迈失意的老画家贝尔曼，他画了四十年画，始终梦想着能画出一幅传世杰作。那天夜里，风雨交加，寒雪夹着冰雹猛烈拍打着窗户。然而第二天清晨，当窗帘拉起时，砖墙上依然顽强地留着最后一片深绿色的常春藤叶。
            琼珊终于重获求生的希望并康复了。直到下午，苏艾才含泪告诉她：老贝尔曼因为在那场暴风雨的寒夜里梯子登高，在冷雨中于砖墙上画下那片永不凋落的“最后一片藤叶”，染上重症肺炎去世了。那片永远不会在风中飘落的叶子，正是贝尔曼一生真正的传世杰作。
            
            第3章 项链（莫泊桑）
            她是一个美丽动人的姑娘，仿佛由于命运的差错，生在一个小职员的家里。她没有陪嫁的资产，也没有什么希望，无法结识一位有钱又体面的男子，最后只得嫁给教育部的一个小书记。
            有一天傍晚，丈夫手里拿着一个大信封得意洋洋地回到家里，那是一张教育部部长夫妇夜会的请柬。为了在舞会上光彩照人，玛蒂尔德向她的富有朋友佛来思节夫人借了一串镶在黑缎盒里的璀璨钻石项链。
            舞会之夜，她成了全场的焦点，沉浸在虚荣与快乐的云端。然而回到家中脱下披肩时，她对着镜子发出一声惊叫——脖子上的钻石项链不见了！
            为了赔偿这串价值三万六千法郎的项链，夫妇俩倾家荡产，搬进阁楼，辞退女佣，用整整十年的青春与艰辛劳动才还清所有高利贷债务。十年后的一个星期天，满脸沧桑的玛蒂尔德在香榭丽舍大道偶遇依然年轻的佛来思节夫人，自豪地告诉了她实情。佛来思节夫人却握住她的双手，大为震惊地说道：“哎呀，我可怜的玛蒂尔德！我那串项链是假钻石做的，至多只值五百法郎啊！”
            
            第4章 快乐王子（王尔德）
            高耸在城市上空的圆柱顶上，屹立着快乐王子的雕像。他浑身上下镶满了薄薄的纯金叶片，一对明亮的蓝宝石做成他的双眸，剑柄上还嵌着一颗硕大无比的灿烂红宝石。
            深秋的夜晚，一只掉队的小燕子飞到雕像脚下过夜。忽然，一滴水珠落在燕子身上。燕子抬起头，惊讶地看到快乐王子的眼睛里噙满了泪水，泪珠顺着他金色的脸颊滑落下来。
            “我活着的时候，住在无忧宫里，不知道眼泪是什么，”快乐王子低声说，“可现在我站得这么高，能看见这座城市里所有的苦难与贫穷。小燕子，请把我剑柄上的红宝石啄下来，送给那位孩子正在发烧的女裁缝吧。”
            一个又一个寒夜过去，小燕子没有飞往温暖的埃及，而是留下来帮快乐王子摘下双眼的两颗蓝宝石，又一片一片啄下王子身上的纯金叶片，送给饥寒交迫的剧作家、卖火柴的小女孩和穷苦的孩子们。当快乐王子变得灰暗失明、小燕子也在冬雪中安详地倒在王子脚下时，天使将这颗铅做的破碎之心与小燕子带到了天国——因为那是这座城市里最珍贵的两样东西。
            """
        }
        
        return """
        《朱自清散文精选（公版名篇典藏）》
        著者：朱自清
        【公版说明】朱自清先生（1898—1948）之经典散文作品已进入公共版权领域（Public Domain），本文本专供 WatchAndRead 阅读器演示多章节目录、字号行距排版、主题切换与护眼阅读功能。
        
        第1章 荷塘月色
        这几天心里颇不宁静。今晚在院子里坐着乘凉，忽然想起日日走过的荷塘，在这满月的光里，总该另有一番样子吧。月亮渐渐地升高了，墙外马路上孩子们的欢笑，已经听不见了；妻在屋里拍着闰儿，迷迷糊糊地哼着眠歌。我悄悄地披了大衫，带上门出去。
        沿着荷塘，是一条曲折的小煤屑路。这是一条幽僻的路；白天也少人走，夜晚更加寂寞。荷塘四面，长着许多树，蓊蓊郁郁的。路的一旁，是些杨柳，和一些不知道名字的树。没有月光的晚上，这路上阴森森的，有些怕人。今晚却很好，虽然月光也还是淡淡的。
        路上只我一个人，背着手踱着。这一片天地好像是我的；我也像超出了平常的自己，到了另一世界里。我爱热闹，也爱冷静；爱群居，也爱独处。像今晚上，一个人在这苍茫的月下，什么都可以想，什么都可以不想，便觉是个自由的人。白天里一定要做的事，一定要说的话，现在都可不理。这是独处的妙处，我且受用这无边的荷香月色好了。
        曲曲折折的荷塘上面，弥望的是田田的叶子。叶子出水很高，像亭亭的舞女的裙。层层的叶子中间，零星地点缀着些白花，有袅娜地开着的，有羞涩地打着朵儿的；正如一粒粒的明珠，又如碧天里的星星，又如刚出浴的美人。微风过处，送来缕缕清香，仿佛远处高楼上渺茫的歌声似的。这时候叶子与花也有一丝的颤动，像闪电般，霎时传过荷塘的那边去了。叶子本是肩并肩密密地挨着，这便宛然有了一道凝碧的波痕。叶子底下是脉脉的流水，遮住了，不能见一些颜色；而叶子却更见风致了。
        月光如流水一般，静静地泻在这一片叶子和花上。薄薄的青雾浮起在荷塘里。叶子和花仿佛在牛乳中洗过一样；又像笼着轻纱的梦。虽然是满月，天上却有一层淡淡的云，所以不能朗照；但我以为这恰是到了好处——酣眠固不可少，小睡也别有风味。月光是隔了树照过来的，高处丛生的灌木，落下参差的斑驳的黑影，峭楞楞如鬼一般；弯弯的杨柳的稀疏的倩影，却又像是画在荷叶上。塘中的月色并不均匀；但光与影有着和谐的旋律，如梵婀玲上奏着的名曲。
        
        第2章 背影
        我与父亲不相见已二年余了，我最不能忘记的是他的背影。
        那年冬天，祖母死了，父亲的差使也交卸了，正是祸不单行的日子。我从北京到徐州，打算跟着父亲奔丧回家。到徐州见着父亲，看见满院狼藉的东西，又想起祖母，不禁簌簌地流下眼泪。父亲说：“事已如此，不必难过，好在天无绝人之路！”
        回家变卖典质，父亲还了亏空；又借钱办了丧事。这些日子，家中光景很是惨淡，一半为了丧事，一半为了父亲赋闲。丧事完毕，父亲要到南京谋事，我也要回北京念书，我们便同行。
        到南京时，有朋友约去游逛，勾留了一日；第二日上午便须渡江到浦口，下午上车北去。父亲因为事忙，本已说定不送我，叫旅馆里一个熟识的茶房陪我同去。他再三嘱咐茶房，甚是仔细。但他终于不放心，怕茶房不妥帖；颇踌躇了一会。其实我那年已二十岁，北京已来往过两三次，是没有什么要紧的了。他踌躇了一会，终于决定还是自己送我去。我再三劝他不必去；他只说：“不要紧，他们去不好！”
        我说道：“爸爸，你走吧。”他往车外看了看说：“我买几个橘子去。你就在此地，不要走动。”我看那边月台的栅栏外有几个卖东西的等着顾客。走到那边月台，须穿过铁道，须跳下去又爬上去。父亲是一个胖子，走过去自然要费事些。我本来要去的，他不肯，只好让他去。我看见他戴着黑布小帽，穿着黑布大马褂，深青布棉袍，蹒跚地走到铁道边，慢慢探身下去，尚不大难。可是他穿过铁道，要爬上那边月台，就不容易了。他用两手攀着上面，两脚再向上缩；他肥胖的身子向左微倾，显出努力的样子。这时我看见他的背影，我的泪很快地流下来了。我赶紧拭干了泪。怕他看见，也怕别人看见。我再向外看时，他已抱了朱红的橘子往回走了。过铁道时，他先将橘子散放在地上，自己慢慢爬下，再抱起橘子走。到这边时，我赶紧去搀他。他和我走到车上，将橘子一股脑儿放在我的皮大衣上。于是扑扑衣上的泥土，心里很轻松似的。过一会说：“我走了，到那边来信！”我望着他走出去。他走了几步，回过头看见我，说：“进去吧，里边没人。”等他的背影混入来来往往的人里，再找不着了，我便进来坐下，我的眼泪又来了。
        
        第3章 春
        盼望着，盼望着，东风来了，春天的脚步近了。
        一切都像刚睡醒的样子，欣欣然张开了眼。山朗润起来了，水涨起来了，太阳的脸红起来了。
        小草偷偷地从土里钻出来，嫩嫩的，绿绿的。园子里，田野里，瞧去，一大片一大片满是的。坐着，躺着，打两个滚，踢几脚球，赛几趟跑，捉几回迷藏。风轻悄悄的，草软绵绵的。
        桃树、杏树、梨树，你不让我，我不让你，都开满了花赶趟儿。红的像火，粉的像霞，白的像雪。花里带着甜味儿；闭了眼，树上仿佛已经满是桃儿、杏儿、梨儿。花下成千成百的蜜蜂嗡嗡地闹着，大小的蝴蝶飞来飞去。野花遍地是：杂样儿，有名字的，没名字的，散在草丛里，像眼睛，像星星，还眨呀眨的。
        “吹面不寒杨柳风”，不错的，像母亲的手抚摸着你。风里带来些新翻的泥土的气息，混着青草味儿，还有各种花的香，都在微微润湿的空气里酝酿。鸟儿将窠巢安在繁花嫩叶当中，高兴起来了，呼朋引伴地卖弄清脆的喉咙，唱出宛转的曲子，与轻风流水应和着。牛背上牧童的短笛，这时候也成天嘹亮地响着。
        春天像刚落地的娃娃，从头到脚都是新的，它生长着。
        春天像小姑娘，花枝招展的，笑着，走着。
        春天像健壮的青年，有铁一般的胳膊和腰脚，他领着我们上前去。
        
        第4章 匆匆
        燕子去了，有再来的时候；杨柳枯了，有再青的时候；桃花谢了，有再开的时候。但是，聪明的，你告诉我，我们的日子为什么一去不复返呢？——是有人偷了他们罢：那是谁？又藏在何处呢？是他们自己逃走了罢：现在又到了哪里呢？
        我不知道他们给了我多少日子；但我的手确乎是渐渐空虚了。在默默里算着，八千多日子已经从我手中溜去；像针尖上一滴水滴在大海里，我的日子滴在时间的流里，没有声音，也没有影子。我不禁头涔涔而泪潸潸了。
        去的尽管去了，来的尽管来着；去来的中间，又怎样地匆匆呢？早上我起来的时候，小屋里射进两三方斜斜的太阳。太阳他有脚啊，轻轻悄悄地挪移了；我也茫茫然跟着旋转。于是——洗手的时候，日子从水盆里过去；吃饭的时候，日子从饭碗里过去；默默时，便从凝然的双眼前过去。我觉察他去的匆匆了，伸出手遮挽时，他又从遮挽着的手边过去，天黑时，我躺在床上，他便伶伶俐俐地从我身上跨过，从我脚边飞去了。等我睁开眼和太阳再见，这算又溜走了一日。我掩着面叹息。但是新来的日子的影儿又开始在叹息里闪过了。
        你聪明的，告诉我，我们的日子为什么一去不复返呢？
        """
    }
}

// MARK: - 主题颜色选择圆点
struct ThemeColorDot: View {
    let color: Color
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .frame(width: 24, height: 24)
                .overlay {
                    Circle()
                        .stroke(isSelected ? DSTheme.Colors.novelAccent : Color.gray.opacity(0.3), lineWidth: isSelected ? 2.5 : 1)
                }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 小说全文精确搜索结果模型
public struct NovelSearchResult: Identifiable, Sendable {
    public let id = UUID()
    public let chapterIndex: Int
    public let chapterTitle: String
    public let prefix: String
    public let matchedText: String
    public let suffix: String
    public let charOffset: Int
}

// MARK: - 目录章节项整行点击反馈样式
struct ChapterRowButtonStyle: ButtonStyle {
    let isSelected: Bool
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(
                        configuration.isPressed
                            ? DSTheme.Colors.novelAccent.opacity(0.18)
                            : (isSelected ? DSTheme.Colors.novelAccent.opacity(0.10) : Color.clear)
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeInOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 搜索结果项点击反馈样式
struct SearchResultRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(configuration.isPressed ? DSTheme.Colors.novelAccent.opacity(0.15) : Color.clear)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}

// MARK: - 液态玻璃章节目录抽屉 (NovelChapterDirectorySheet)
struct NovelChapterList: View {
    let chapters: [NovelChapter]
    let currentChapterIndex: Int
    @Binding var isAscending: Bool
    let onSelectChapter: (Int) -> Void
    private var displayChapters: [NovelChapter] {
        isAscending ? chapters : chapters.reversed()
    }
    
    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                // 顶部章节统计与快捷排序栏
                HStack {
                    Text("共 \(chapters.count) 章")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                    
                    Spacer()
                    
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color(uiColor: .secondarySystemBackground).opacity(0.35))
                
                Divider().opacity(0.25)
                
                List(displayChapters) { chapter in
                    Button {
                        onSelectChapter(chapter.id)
                    } label: {
                        HStack {
                            Text(chapter.title)
                                .font(.system(.body, design: .rounded, weight: chapter.id == currentChapterIndex ? .bold : .regular))
                                .foregroundStyle(chapter.id == currentChapterIndex ? DSTheme.Colors.novelAccent : DSTheme.Colors.primaryText)
                                .lineLimit(1)
                            
                            Spacer()
                            
                            if chapter.id == currentChapterIndex {
                                HStack(spacing: 4) {
                                    Text("当前")
                                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                }
                                .foregroundStyle(DSTheme.Colors.novelAccent)
                            } else {
                                Text("\(chapter.characterCount) 字")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(DSTheme.Colors.secondaryText)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(ChapterRowButtonStyle(isSelected: chapter.id == currentChapterIndex))
                    .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .id(chapter.id)
                }
                .listStyle(.plain)
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        proxy.scrollTo(currentChapterIndex, anchor: .center)
                    }
                }
            }
        }
    }
}

// MARK: - 哈士奇探头微笑哈气与流式生长气泡护眼提醒组件

private struct HuskyEyeCareReminderOverlay: View {
    let startDate: Date
    let topOffset: CGFloat
    let isLightMode: Bool
    
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(startDate)
            if elapsed >= 0 && elapsed <= 8.35 {
                let rig = HuskyAnimationRigState(elapsed: elapsed)
                ZStack(alignment: .topLeading) {
                    HStack(alignment: .center, spacing: -4) {
                        // 1. 左侧多关节分层骨骼驱动的日系萌宠哈士奇
                        RiggedHuskyMascotView(rig: rig, isLightMode: isLightMode)
                            .frame(width: 98, height: 106)
                        
                        // 2. 狗嘴右侧有机生长的液态玻璃护眼提醒气泡（1.5s 流式生成文字 + 5s 停留 + 柔和坍缩收起）
                        if rig.bubbleScale > 0.01 {
                            HuskyStreamingBubbleView(
                                rig: rig,
                                elapsed: elapsed,
                                isLightMode: isLightMode
                            )
                            .scaleEffect(rig.bubbleScale, anchor: UnitPoint(x: 0.0, y: 0.58))
                            .opacity(rig.bubbleOpacity)
                            .blur(radius: rig.bubbleBlur)
                            .offset(x: rig.bubbleOffsetX, y: rig.bubbleFloatY)
                        }
                    }
                    .padding(.top, topOffset)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .ignoresSafeArea()
            }
        }
    }
}

/// 哈士奇多关节物理运动解算器（无生硬线性平移，采用弧线支点摆动 + 欠阻尼弹簧 + 二级惯性滞后 + 预备蓄力动作）
private struct HuskyAnimationRigState {
    // 前爪关节
    var pawOffsetX: CGFloat = -48
    var pawOffsetY: CGFloat = 10
    var pawRotation: Double = -30
    var pawScaleX: CGFloat = 0.85
    var pawScaleY: CGFloat = 0.85
    
    // 头部与脖颈主关节（围绕屏幕左边缘下方支点做弧线歪头探出）
    var headOffsetX: CGFloat = -94
    var headOffsetY: CGFloat = 28
    var headRotation: Double = -44
    var headScaleX: CGFloat = 0.78
    var headScaleY: CGFloat = 0.78
    
    // 双耳二级物理跟随（惯性滞后 + 灵动抖耳）
    var leftEarExtraAngle: Double = 0
    var rightEarExtraAngle: Double = 0
    
    // 面部表情与高频喘气（眯眼微笑 + 下巴开合 + 粉舌贝塞尔摆动 + 哈气水雾）
    var smileProgress: CGFloat = 0
    var mouthOpenProgress: CGFloat = 0
    var tongueExtendProgress: CGFloat = 0
    var pantWave: CGFloat = 0          // sin(ωt) 主喘气相位 (-1 ~ +1)
    var pantCosWave: CGFloat = 0       // cos(ωt) 舌尖卷曲正交相位
    var chestBreathScale: CGFloat = 1.0
    var breathPuffTime: Double = 0
    
    // 液态玻璃气泡生长与收拢状态
    var bubbleScale: CGFloat = 0
    var bubbleOpacity: Double = 0
    var bubbleBlur: CGFloat = 0
    var bubbleOffsetX: CGFloat = -8
    var bubbleFloatY: CGFloat = 0
    
    init(elapsed t: Double) {
        // ----------------------------------------------------
        // 1. 前爪扒边动作 (0.00s ~ 0.30s 扒住左边框，7.82s ~ 8.20s 松爪收回)
        // ----------------------------------------------------
        if t < 7.82 {
            let u = Self.clamp(t / 0.28, 0, 1)
            let s = Self.dampedSpring(u, damping: 0.56, freq: 14.0)
            pawOffsetX = -46.0 * (1.0 - s) - 2.0
            pawOffsetY = 12.0 * (1.0 - s)
            pawRotation = -32.0 * Double(1.0 - s)
            // 扒住边框瞬间的挤压果冻形变
            let impact = exp(-pow((t - 0.16) / 0.065, 2.0))
            pawScaleX = 1.0 + CGFloat(0.16 * impact)
            pawScaleY = 1.0 - CGFloat(0.12 * impact)
        } else {
            let u = Self.clamp((t - 7.82) / 0.36, 0, 1)
            let ease = u * u * (2.6 * u - 1.6)
            pawOffsetX = -2.0 - 48.0 * CGFloat(ease)
            pawOffsetY = 14.0 * CGFloat(ease)
            pawRotation = -30.0 * ease
            pawScaleX = 1.0 - 0.15 * CGFloat(u)
            pawScaleY = 1.0 - 0.15 * CGFloat(u)
        }
        
        // ----------------------------------------------------
        // 2. 头部弧线歪头探出 + 呼吸起伏 + 预备蓄力缩回
        // ----------------------------------------------------
        if t < 0.12 {
            headOffsetX = -94
            headOffsetY = 28
            headRotation = -44
            headScaleX = 0.78
            headScaleY = 0.78
        } else if t < 7.36 {
            // 0.12s ~ 0.86s: 沿屏幕左边框支点弧线探出并歪头定格在 +13.5°
            let u = Self.clamp((t - 0.12) / 0.74, 0, 1)
            let s = Self.dampedSpring(u, damping: 0.54, freq: 12.8)
            
            // 呼吸与吐舌哈气的轻快节奏带动头部微小摆动
            let activeBreath = Self.clamp((t - 0.75) / 0.35, 0, 1)
            let slowBob = sin((t - 0.75) * 3.2) * Double(activeBreath)
            let fastPant = sin((t - 0.70) * 23.5) * Double(activeBreath)
            
            // 弧线轨迹：探出中途略微下沉再昂起头
            let arcDip = sin(Double(u) * .pi) * 9.0 * (1.0 - Double(u) * 0.5)
            headOffsetX = -92.0 * (1.0 - s) - 6.0 + CGFloat(slowBob * 1.4)
            headOffsetY = 26.0 * (1.0 - s) + CGFloat(arcDip) + CGFloat(cos((t - 0.75) * 3.2) * Double(activeBreath) * 1.6 + fastPant * 0.7)
            headRotation = -44.0 + (13.5 - (-44.0)) * Double(s) + slowBob * 2.1 + fastPant * 0.55
            
            let stretch = exp(-pow((t - 0.30) / 0.11, 2.0))
            headScaleX = (0.78 + 0.22 * s) + CGFloat(0.05 * stretch)
            headScaleY = (0.78 + 0.22 * s) - CGFloat(0.04 * stretch)
        } else {
            // 7.36s ~ 7.53s: Anticipation 预备动作（脑袋先往屏幕右上方微缩蓄力）
            // 7.53s ~ 8.08s: 顺着圆弧平滑缩回屏幕左边框外
            if t < 7.53 {
                let p = Self.clamp((t - 7.36) / 0.17, 0, 1)
                let easeP = sin(p * .pi * 0.5)
                headOffsetX = -6.0 + 6.5 * CGFloat(easeP)
                headOffsetY = -5.5 * CGFloat(easeP)
                headRotation = 13.5 + 8.5 * easeP
                headScaleX = 1.0 - 0.05 * CGFloat(easeP)
                headScaleY = 1.0 + 0.05 * CGFloat(easeP)
            } else {
                let u = Self.clamp((t - 7.53) / 0.54, 0, 1)
                let cubicIn = u * u * (2.2 - 1.2 * u)
                let arcLift = sin(u * .pi) * 8.0
                headOffsetX = 0.5 - 98.0 * CGFloat(cubicIn)
                headOffsetY = -5.5 + 34.0 * CGFloat(cubicIn) - CGFloat(arcLift)
                headRotation = 22.0 - 68.0 * cubicIn
                headScaleX = 0.95 - 0.18 * CGFloat(cubicIn)
                headScaleY = 1.05 - 0.25 * CGFloat(cubicIn)
            }
        }
        
        // ----------------------------------------------------
        // 3. 双耳二级物理跟随（比头部慢 0.085s 的弹性惯性 + 停留期间俏皮抖耳）
        // ----------------------------------------------------
        let earLagU = Self.clamp((t - 0.20) / 0.78, 0, 1)
        let earSpring = Double(Self.dampedSpring(earLagU, damping: 0.38, freq: 15.0))
        let headBaseU = Self.clamp((t - 0.12) / 0.74, 0, 1)
        let headBaseSpring = Double(Self.dampedSpring(headBaseU, damping: 0.54, freq: 12.8))
        let inertiaWhip = (earSpring - headBaseSpring) * 32.0
        
        // 在 2.3s、4.2s、6.0s 触发双耳俏皮抖动
        let twitch1 = exp(-pow((t - 2.35) / 0.09, 2.0)) * sin((t - 2.35) * 42.0) * 11.0
        let twitch2 = exp(-pow((t - 4.30) / 0.09, 2.0)) * sin((t - 4.30) * 42.0) * 10.0
        let twitch3 = exp(-pow((t - 6.05) / 0.09, 2.0)) * sin((t - 6.05) * 42.0) * 11.0
        
        // 缩回时的耳朵拖尾滞后
        let retractDrag: Double
        if t > 7.50 {
            let ru = Self.clamp((t - 7.50) / 0.45, 0, 1)
            retractDrag = sin(ru * .pi) * 18.0
        } else {
            retractDrag = 0
        }
        
        leftEarExtraAngle = inertiaWhip * 0.85 + (twitch1 + twitch3) * 0.6 + retractDrag
        rightEarExtraAngle = inertiaWhip * 1.15 + twitch1 + twitch2 + twitch3 + retractDrag * 1.2
        
        // ----------------------------------------------------
        // 4. 微笑眯眼、张嘴吐舌与 ~3.75Hz 高频哈气解算
        // ----------------------------------------------------
        if t < 7.32 {
            smileProgress = CGFloat(Self.smoothStep(0.58, 0.80, t))
            mouthOpenProgress = CGFloat(Self.smoothStep(0.62, 0.85, t))
            let tongueU = Self.clamp((t - 0.66) / 0.32, 0, 1)
            tongueExtendProgress = Self.dampedSpring(tongueU, damping: 0.52, freq: 14.0)
        } else {
            smileProgress = CGFloat(1.0 - Self.smoothStep(7.42, 7.68, t))
            mouthOpenProgress = CGFloat(1.0 - Self.smoothStep(7.30, 7.50, t))
            tongueExtendProgress = CGFloat(1.0 - Self.smoothStep(7.26, 7.45, t))
        }
        
        let omega = 23.5 // ~3.74 Hz 欢快喘气频率
        pantWave = CGFloat(sin(t * omega)) * mouthOpenProgress
        pantCosWave = CGFloat(cos(t * omega)) * mouthOpenProgress
        chestBreathScale = 1.0 + 0.028 * pantWave
        breathPuffTime = max(0, t - 0.75)
        
        // ----------------------------------------------------
        // 5. 嘴边液态玻璃气泡生长 (0.86s ~ 1.36s) + 停留 5s + 收拢消失 (7.30s ~ 7.62s)
        // ----------------------------------------------------
        if t >= 0.86 && t < 7.30 {
            let bu = Self.clamp((t - 0.86) / 0.48, 0, 1)
            bubbleScale = Self.dampedSpring(bu, damping: 0.64, freq: 11.5)
            bubbleOpacity = Self.smoothStep(0.86, 1.08, t)
            bubbleBlur = CGFloat((1.0 - Self.smoothStep(0.86, 1.15, t)) * 5.0)
            bubbleOffsetX = -10.0 * (1.0 - CGFloat(Self.smoothStep(0.86, 1.18, t)))
            bubbleFloatY = CGFloat(sin((t - 0.86) * 2.8) * 2.4)
        } else if t >= 7.30 && t <= 7.66 {
            let ru = Self.clamp((t - 7.30) / 0.34, 0, 1)
            let easeIn = ru * ru
            bubbleScale = max(0.01, 1.0 - 0.92 * CGFloat(easeIn))
            bubbleOpacity = 1.0 - Self.smoothStep(7.30, 7.62, t)
            bubbleBlur = CGFloat(easeIn * 6.0)
            bubbleOffsetX = -12.0 * CGFloat(easeIn)
            bubbleFloatY = 0
        } else {
            bubbleScale = 0
            bubbleOpacity = 0
            bubbleBlur = 0
        }
    }
    
    static func clamp(_ v: Double, _ minV: Double, _ maxV: Double) -> Double {
        min(max(v, minV), maxV)
    }
    
    static func smoothStep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let t = clamp((x - edge0) / max(edge1 - edge0, 0.0001), 0, 1)
        return t * t * (3.0 - 2.0 * t)
    }
    
    static func dampedSpring(_ u: Double, damping: Double, freq: Double) -> CGFloat {
        guard u > 0 else { return 0 }
        guard u < 1 else { return 1 }
        let decay = exp(-damping * freq * u)
        let dampedFreq = freq * sqrt(max(1.0 - damping * damping, 0.01))
        let val = 1.0 - decay * (cos(dampedFreq * u) + (damping * freq / dampedFreq) * sin(dampedFreq * u))
        return CGFloat(val)
    }
}

/// 分层矢量骨骼哈士奇视图（包含：前爪扒边、脖颈胸毛、独立旋转双耳、经典三把火脸谱、月牙笑眼、高频微喘粉舌、哈气水雾粒子）
private struct RiggedHuskyMascotView: View {
    let rig: HuskyAnimationRigState
    let isLightMode: Bool
    
    // 日系萌宠哈士奇配色方案
    private let furDark = Color(red: 0.20, green: 0.23, blue: 0.29)
    private let furDarkHighlight = Color(red: 0.28, green: 0.32, blue: 0.40)
    private let furCream = Color(red: 0.99, green: 0.98, blue: 0.96)
    private let furShadow = Color(red: 0.86, green: 0.89, blue: 0.93)
    private let earPink = Color(red: 0.97, green: 0.72, blue: 0.76)
    private let blushPink = Color(red: 1.0, green: 0.56, blue: 0.64)
    private let tonguePink = Color(red: 1.0, green: 0.47, blue: 0.57)
    private let tongueDeep = Color(red: 0.84, green: 0.29, blue: 0.40)
    private let mouthDark = Color(red: 0.40, green: 0.15, blue: 0.21)
    private let noseDark = Color(red: 0.13, green: 0.14, blue: 0.17)
    
    var body: some View {
        ZStack(alignment: .topLeading) {
            // 1. 头部 + 脖颈 + 双耳 + 五官 + 吐舌哈气主体（围绕屏幕左边缘下方支点做弧线歪头旋转）
            ZStack {
                // 1A. 延伸至屏幕左侧边缘的脖颈与蓬松白色胸毛（随呼吸起伏）
                huskyNeckAndChestRuff
                    .scaleEffect(x: 1.0, y: rig.chestBreathScale, anchor: .leading)
                
                // 1B. 左耳（独立骨骼支点旋转 + 惯性跟随）
                huskyEarView(isLeft: true)
                    .rotationEffect(.degrees(-18 + rig.leftEarExtraAngle), anchor: UnitPoint(x: 0.65, y: 0.88))
                    .offset(x: -17, y: -26)
                
                // 1C. 右耳（独立骨骼支点旋转 + 惯性跟随 + 俏皮抖耳）
                huskyEarView(isLeft: false)
                    .rotationEffect(.degrees(16 + rig.rightEarExtraAngle), anchor: UnitPoint(x: 0.35, y: 0.88))
                    .offset(x: 19, y: -25)
                
                // 1D. 头部轮廓、脸颊绒毛与经典哈士奇「三把火」黑白脸谱
                huskyHeadAndFlameMask
                
                // 1E. 眉毛点、冰蓝好奇眼 <-> 弯弯月牙笑眼 + 粉嫩腮红
                huskyExpressiveEyesAndBlush
                
                // 1F. 吻部、微笑猫嘴唇、张合下巴与动态贝塞尔喘气粉舌
                huskyMuzzleAndPantingTongue
                
                // 1G. 嘴边周期性飘出的「哈气水雾」半透明云朵粒子
                if rig.mouthOpenProgress > 0.45 {
                    huskyBreathVaporParticles
                }
            }
            .frame(width: 86, height: 88)
            .scaleEffect(x: rig.headScaleX, y: rig.headScaleY, anchor: UnitPoint(x: 0.05, y: 0.85))
            .rotationEffect(.degrees(rig.headRotation), anchor: UnitPoint(x: 0.05, y: 0.85))
            .offset(x: rig.headOffsetX, y: rig.headOffsetY + 6)
            .shadow(color: Color.black.opacity(isLightMode ? 0.14 : 0.36), radius: 8, x: 3, y: 4)
            
            // 2. 扒在屏幕最左边框上的毛茸茸前爪（先于头部扒住边缘，最后松开）
            huskyGrippingPaw
                .scaleEffect(x: rig.pawScaleX, y: rig.pawScaleY, anchor: .leading)
                .rotationEffect(.degrees(rig.pawRotation), anchor: .leading)
                .offset(x: rig.pawOffsetX, y: 68 + rig.pawOffsetY)
                .shadow(color: Color.black.opacity(isLightMode ? 0.12 : 0.30), radius: 4, x: 2, y: 2)
        }
    }
    
    // MARK: 脖颈与胸口蓬松毛领
    private var huskyNeckAndChestRuff: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            
            // 深灰背颈毛延伸进屏幕左边缘
            var backNeck = Path()
            backNeck.move(to: CGPoint(x: -18, y: h * 0.25))
            backNeck.addQuadCurve(to: CGPoint(x: w * 0.36, y: h * 0.30), control: CGPoint(x: w * 0.10, y: h * 0.20))
            backNeck.addLine(to: CGPoint(x: w * 0.45, y: h * 0.88))
            backNeck.addLine(to: CGPoint(x: -18, y: h * 0.96))
            backNeck.closeSubpath()
            context.fill(backNeck, with: .color(furDark))
            
            // 胸前蓬松白毛领
            var chestFur = Path()
            chestFur.move(to: CGPoint(x: -10, y: h * 0.56))
            chestFur.addQuadCurve(to: CGPoint(x: w * 0.58, y: h * 0.64), control: CGPoint(x: w * 0.25, y: h * 0.52))
            chestFur.addQuadCurve(to: CGPoint(x: w * 0.66, y: h * 0.78), control: CGPoint(x: w * 0.68, y: h * 0.70))
            chestFur.addQuadCurve(to: CGPoint(x: w * 0.52, y: h * 0.84), control: CGPoint(x: w * 0.61, y: h * 0.83))
            chestFur.addQuadCurve(to: CGPoint(x: w * 0.57, y: h * 0.95), control: CGPoint(x: w * 0.59, y: h * 0.90))
            chestFur.addQuadCurve(to: CGPoint(x: -10, y: h * 0.98), control: CGPoint(x: w * 0.22, y: h * 0.99))
            chestFur.closeSubpath()
            context.fill(chestFur, with: .color(furCream))
        }
        .frame(width: 86, height: 88)
    }
    
    // MARK: 独立立耳（外层深炭灰 + 内耳珊瑚粉 + 耳根绒毛）
    private func huskyEarView(isLeft: Bool) -> some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            
            // 外耳廓（圆润三角形）
            var outer = Path()
            outer.move(to: CGPoint(x: w * 0.14, y: h * 0.90))
            outer.addQuadCurve(to: CGPoint(x: w * 0.48, y: h * 0.06), control: CGPoint(x: w * 0.12, y: h * 0.34))
            outer.addQuadCurve(to: CGPoint(x: w * 0.56, y: h * 0.06), control: CGPoint(x: w * 0.52, y: h * 0.01))
            outer.addQuadCurve(to: CGPoint(x: w * 0.88, y: h * 0.90), control: CGPoint(x: w * 0.88, y: h * 0.36))
            outer.closeSubpath()
            context.fill(outer, with: .color(furDark))
            
            // 内耳粉色三角
            var inner = Path()
            inner.move(to: CGPoint(x: w * 0.28, y: h * 0.84))
            inner.addQuadCurve(to: CGPoint(x: w * 0.51, y: h * 0.22), control: CGPoint(x: w * 0.28, y: h * 0.44))
            inner.addQuadCurve(to: CGPoint(x: w * 0.74, y: h * 0.84), control: CGPoint(x: w * 0.72, y: h * 0.44))
            inner.closeSubpath()
            context.fill(inner, with: .color(earPink))
            
            // 耳道口奶油白绒毛簇
            var fluff = Path()
            fluff.move(to: CGPoint(x: w * 0.24, y: h * 0.86))
            fluff.addQuadCurve(to: CGPoint(x: w * 0.44, y: h * 0.70), control: CGPoint(x: w * 0.34, y: h * 0.72))
            fluff.addQuadCurve(to: CGPoint(x: w * 0.52, y: h * 0.79), control: CGPoint(x: w * 0.49, y: h * 0.78))
            fluff.addQuadCurve(to: CGPoint(x: w * 0.64, y: h * 0.71), control: CGPoint(x: w * 0.58, y: h * 0.71))
            fluff.addQuadCurve(to: CGPoint(x: w * 0.78, y: h * 0.86), control: CGPoint(x: w * 0.72, y: h * 0.76))
            fluff.closeSubpath()
            context.fill(fluff, with: .color(furCream))
        }
        .frame(width: 34, height: 38)
        .scaleEffect(x: isLeft ? 0.95 : 1.0, y: 1.0)
    }
    
    // MARK: 头部轮廓、脸颊绒毛与经典「三把火」黑白脸谱
    private var huskyHeadAndFlameMask: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let cx = w * 0.52
            let cy = h * 0.49
            
            // 1. 底层全头奶油白毛发基底（带左右两侧蓬松炸毛腮帮）
            var headBase = Path()
            headBase.move(to: CGPoint(x: cx, y: cy - 30))
            // 右上头顶至右脸颊两簇绒毛
            headBase.addQuadCurve(to: CGPoint(x: cx + 31, y: cy - 4), control: CGPoint(x: cx + 26, y: cy - 28))
            headBase.addQuadCurve(to: CGPoint(x: cx + 38, y: cy + 5), control: CGPoint(x: cx + 36, y: cy - 1))
            headBase.addQuadCurve(to: CGPoint(x: cx + 32, y: cy + 10), control: CGPoint(x: cx + 35, y: cy + 9))
            headBase.addQuadCurve(to: CGPoint(x: cx + 37, y: cy + 17), control: CGPoint(x: cx + 36, y: cy + 13))
            // 右下颌至下巴
            headBase.addQuadCurve(to: CGPoint(x: cx + 2, y: cy + 31), control: CGPoint(x: cx + 26, y: cy + 30))
            // 左下颌至左脸颊两簇绒毛
            headBase.addQuadCurve(to: CGPoint(x: cx - 35, y: cy + 16), control: CGPoint(x: cx - 24, y: cy + 30))
            headBase.addQuadCurve(to: CGPoint(x: cx - 30, y: cy + 9), control: CGPoint(x: cx - 33, y: cy + 12))
            headBase.addQuadCurve(to: CGPoint(x: cx - 36, y: cy + 3), control: CGPoint(x: cx - 35, y: cy + 6))
            headBase.addQuadCurve(to: CGPoint(x: cx - 29, y: cy - 5), control: CGPoint(x: cx - 34, y: cy - 2))
            headBase.addQuadCurve(to: CGPoint(x: cx, y: cy - 30), control: CGPoint(x: cx - 25, y: cy - 28))
            headBase.closeSubpath()
            context.fill(headBase, with: .color(furCream))
            
            // 2. 哈士奇深炭灰头套与面具（包裹头顶、两侧鬓角，并在眉心形成经典 M 字美人尖）
            var darkCap = Path()
            darkCap.move(to: CGPoint(x: cx, y: cy - 30))
            darkCap.addQuadCurve(to: CGPoint(x: cx + 31, y: cy - 3), control: CGPoint(x: cx + 26, y: cy - 28))
            darkCap.addQuadCurve(to: CGPoint(x: cx + 36, y: cy + 5), control: CGPoint(x: cx + 35, y: cy))
            darkCap.addQuadCurve(to: CGPoint(x: cx + 25, y: cy + 11), control: CGPoint(x: cx + 31, y: cy + 10))
            // 右眼框上方弧线（勾勒白色心形面具）
            darkCap.addQuadCurve(to: CGPoint(x: cx + 5, y: cy - 1), control: CGPoint(x: cx + 21, y: cy - 17))
            // 鼻梁美人尖中线
            darkCap.addQuadCurve(to: CGPoint(x: cx, y: cy + 5), control: CGPoint(x: cx + 2, y: cy + 3))
            darkCap.addQuadCurve(to: CGPoint(x: cx - 5, y: cy - 1), control: CGPoint(x: cx - 2, y: cy + 3))
            // 左眼框上方弧线
            darkCap.addQuadCurve(to: CGPoint(x: cx - 25, y: cy + 11), control: CGPoint(x: cx - 21, y: cy - 17))
            darkCap.addQuadCurve(to: CGPoint(x: cx - 35, y: cy + 4), control: CGPoint(x: cx - 31, y: cy + 10))
            darkCap.addQuadCurve(to: CGPoint(x: cx - 29, y: cy - 4), control: CGPoint(x: cx - 34, y: cy - 1))
            darkCap.addQuadCurve(to: CGPoint(x: cx, y: cy - 30), control: CGPoint(x: cx - 25, y: cy - 28))
            darkCap.closeSubpath()
            context.fill(darkCap, with: .color(furDark))
            
            // 3. 额头经典「三把火」白色火焰纹 + 两侧「四眼」奶油白小圆眉点
            var centerFlame = Path()
            centerFlame.move(to: CGPoint(x: cx - 3.2, y: cy - 3))
            centerFlame.addQuadCurve(to: CGPoint(x: cx, y: cy - 21), control: CGPoint(x: cx - 2.5, y: cy - 13))
            centerFlame.addQuadCurve(to: CGPoint(x: cx + 3.2, y: cy - 3), control: CGPoint(x: cx + 2.5, y: cy - 13))
            centerFlame.closeSubpath()
            context.fill(centerFlame, with: .color(furCream))
            
            // 左右两道小火苗眉点
            var leftBrow = Path()
            leftBrow.addRoundedRect(in: CGRect(x: cx - 15, y: cy - 16, width: 6.5, height: 4.2), cornerSize: CGSize(width: 3, height: 2))
            context.fill(leftBrow, with: .color(furCream))
            
            var rightBrow = Path()
            rightBrow.addRoundedRect(in: CGRect(x: cx + 8.5, y: cy - 16, width: 6.5, height: 4.2), cornerSize: CGSize(width: 3, height: 2))
            context.fill(rightBrow, with: .color(furCream))
            
            // 下巴底部浅灰立体阴影边
            var chinShadow = Path()
            chinShadow.move(to: CGPoint(x: cx - 22, y: cy + 22))
            chinShadow.addQuadCurve(to: CGPoint(x: cx + 22, y: cy + 22), control: CGPoint(x: cx, y: cy + 31))
            context.stroke(chinShadow, with: .color(furShadow), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
        }
        .frame(width: 86, height: 88)
    }
    
    // MARK: 冰蓝圆眼 <-> 弯弯月牙笑眼 + 粉嫩腮红
    private var huskyExpressiveEyesAndBlush: some View {
        Canvas { context, size in
            let cx = size.width * 0.52
            let cy = size.height * 0.49
            let leftEyeCenter = CGPoint(x: cx - 13.5, y: cy - 1.5)
            let rightEyeCenter = CGPoint(x: cx + 13.5, y: cy - 1.5)
            
            // 1. 双颊粉嫩腮红
            let blushAlpha = 0.32 + 0.25 * Double(rig.smileProgress)
            let leftBlush = CGRect(x: leftEyeCenter.x - 8, y: leftEyeCenter.y + 6.5, width: 11, height: 6)
            let rightBlush = CGRect(x: rightEyeCenter.x - 3, y: rightEyeCenter.y + 6.5, width: 11, height: 6)
            context.fill(Path(ellipseIn: leftBlush), with: .color(blushPink.opacity(blushAlpha)))
            context.fill(Path(ellipseIn: rightBlush), with: .color(blushPink.opacity(blushAlpha)))
            
            // 2. 眼睛绘制（刚探出头时为冰蓝清澈圆眼，随后变成弯弯微笑月牙眼 ^ ^）
            if rig.smileProgress < 0.45 {
                for center in [leftEyeCenter, rightEyeCenter] {
                    let eyeRect = CGRect(x: center.x - 5.2, y: center.y - 5.5, width: 10.4, height: 11.0)
                    context.fill(Path(ellipseIn: eyeRect), with: .color(noseDark))
                    // 哈士奇冰蓝虹膜下半环
                    let irisRect = CGRect(x: center.x - 4.0, y: center.y - 3.5, width: 8.0, height: 7.8)
                    context.fill(Path(ellipseIn: irisRect), with: .color(Color(red: 0.36, green: 0.74, blue: 0.98)))
                    // 瞳孔
                    let pupilRect = CGRect(x: center.x - 2.6, y: center.y - 2.6, width: 5.2, height: 5.2)
                    context.fill(Path(ellipseIn: pupilRect), with: .color(noseDark))
                    // 双高光点
                    let hi1 = CGRect(x: center.x - 2.8, y: center.y - 3.8, width: 3.0, height: 3.0)
                    let hi2 = CGRect(x: center.x + 1.0, y: center.y + 0.8, width: 1.6, height: 1.6)
                    context.fill(Path(ellipseIn: hi1), with: .color(.white))
                    context.fill(Path(ellipseIn: hi2), with: .color(.white.opacity(0.85)))
                }
            } else {
                // 弯弯微笑月牙眼 (^  ^)
                for (idx, center) in [leftEyeCenter, rightEyeCenter].enumerated() {
                    var arc = Path()
                    let isLeft = (idx == 0)
                    arc.move(to: CGPoint(x: center.x - 5.5, y: center.y + 1.8))
                    arc.addQuadCurve(
                        to: CGPoint(x: center.x + 5.5, y: center.y + 1.8),
                        control: CGPoint(x: center.x, y: center.y - 5.8)
                    )
                    context.stroke(
                        arc,
                        with: .color(noseDark),
                        style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)
                    )
                    // 眼尾俏皮小睫毛
                    var lash = Path()
                    if isLeft {
                        lash.move(to: CGPoint(x: center.x - 4.8, y: center.y + 1.2))
                        lash.addLine(to: CGPoint(x: center.x - 6.8, y: center.y - 0.3))
                    } else {
                        lash.move(to: CGPoint(x: center.x + 4.8, y: center.y + 1.2))
                        lash.addLine(to: CGPoint(x: center.x + 6.8, y: center.y - 0.3))
                    }
                    context.stroke(lash, with: .color(noseDark), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
                }
            }
        }
        .frame(width: 86, height: 88)
    }
    
    // MARK: 吻部、鼻头、微笑上唇与高频喘气粉舌
    private var huskyMuzzleAndPantingTongue: some View {
        Canvas { context, size in
            let cx = size.width * 0.52
            let cy = size.height * 0.49
            let mouthY = cy + 11.5
            let open = rig.mouthOpenProgress
            
            // 1. 嘴巴内部深色口腔（随喘气微张合）
            if open > 0.05 {
                let jawBounce = rig.pantWave * 1.6
                let cavityH = (9.5 * open) + max(0, jawBounce)
                var cavity = Path()
                cavity.move(to: CGPoint(x: cx - 7.5 * open, y: mouthY - 0.5))
                cavity.addQuadCurve(
                    to: CGPoint(x: cx + 7.5 * open, y: mouthY - 0.5),
                    control: CGPoint(x: cx, y: mouthY + 1.5)
                )
                cavity.addQuadCurve(
                    to: CGPoint(x: cx, y: mouthY + cavityH),
                    control: CGPoint(x: cx + 7.2 * open, y: mouthY + cavityH * 0.85)
                )
                cavity.addQuadCurve(
                    to: CGPoint(x: cx - 7.5 * open, y: mouthY - 0.5),
                    control: CGPoint(x: cx - 7.2 * open, y: mouthY + cavityH * 0.85)
                )
                cavity.closeSubpath()
                context.fill(cavity, with: .color(mouthDark))
            }
            
            // 2. 动态贝塞尔粉红小舌头（随 3.75Hz 正弦波上下轻快ハァハァ喘动 + 舌尖摆动）
            if rig.tongueExtendProgress > 0.05 {
                let ext = rig.tongueExtendProgress
                let tongueLen = (13.5 * ext) + (rig.pantWave * 3.4)
                let tipSwingX = rig.pantCosWave * 2.4 + 1.2 // 略微偏向右侧气泡方向
                let topY = mouthY + 1.0
                let bottomY = topY + max(2.0, tongueLen)
                
                var tongue = Path()
                tongue.move(to: CGPoint(x: cx - 5.2 * ext, y: topY))
                tongue.addCurve(
                    to: CGPoint(x: cx + tipSwingX, y: bottomY),
                    control1: CGPoint(x: cx - 6.0 * ext, y: topY + tongueLen * 0.55),
                    control2: CGPoint(x: cx - 3.8 * ext + tipSwingX, y: bottomY)
                )
                tongue.addCurve(
                    to: CGPoint(x: cx + 5.2 * ext, y: topY),
                    control1: CGPoint(x: cx + 3.8 * ext + tipSwingX, y: bottomY),
                    control2: CGPoint(x: cx + 6.0 * ext, y: topY + tongueLen * 0.55)
                )
                tongue.closeSubpath()
                context.fill(tongue, with: .color(tonguePink))
                
                // 舌头中线凹槽
                var groove = Path()
                groove.move(to: CGPoint(x: cx, y: topY + 1.0))
                groove.addQuadCurve(
                    to: CGPoint(x: cx + tipSwingX * 0.65, y: bottomY - 3.2),
                    control: CGPoint(x: cx + tipSwingX * 0.3, y: (topY + bottomY) * 0.5)
                )
                context.stroke(groove, with: .color(tongueDeep), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                
                // 舌尖水润高光
                let hiRect = CGRect(x: cx + tipSwingX * 0.5 - 2.2, y: bottomY - 5.2, width: 3.2, height: 2.2)
                context.fill(Path(ellipseIn: hiRect), with: .color(.white.opacity(0.55)))
            }
            
            // 3. 微笑 ω 上唇线（遮盖在舌头根部上方，确保图层关系自然）
            var upperLipBg = Path()
            upperLipBg.move(to: CGPoint(x: cx - 9, y: mouthY - 3))
            upperLipBg.addQuadCurve(to: CGPoint(x: cx, y: mouthY + 0.5), control: CGPoint(x: cx - 4.5, y: mouthY + 2.8))
            upperLipBg.addQuadCurve(to: CGPoint(x: cx + 9, y: mouthY - 3), control: CGPoint(x: cx + 4.5, y: mouthY + 2.8))
            upperLipBg.addLine(to: CGPoint(x: cx + 9, y: mouthY - 6))
            upperLipBg.addLine(to: CGPoint(x: cx - 9, y: mouthY - 6))
            upperLipBg.closeSubpath()
            context.fill(upperLipBg, with: .color(furCream))
            
            var lipStroke = Path()
            lipStroke.move(to: CGPoint(x: cx - 8.5, y: mouthY - 1.2))
            lipStroke.addQuadCurve(to: CGPoint(x: cx, y: mouthY - 0.2), control: CGPoint(x: cx - 4.2, y: mouthY + 3.0))
            lipStroke.addQuadCurve(to: CGPoint(x: cx + 8.5, y: mouthY - 1.2), control: CGPoint(x: cx + 4.2, y: mouthY + 3.0))
            context.stroke(lipStroke, with: .color(noseDark), style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
            
            // 4. 湿润黑鼻头（倒圆角三角形 + 高光）
            var nose = Path()
            nose.move(to: CGPoint(x: cx - 5.2, y: cy + 3.5))
            nose.addQuadCurve(to: CGPoint(x: cx + 5.2, y: cy + 3.5), control: CGPoint(x: cx, y: cy + 2.2))
            nose.addQuadCurve(to: CGPoint(x: cx, y: cy + 8.8), control: CGPoint(x: cx + 4.2, y: cy + 7.2))
            nose.addQuadCurve(to: CGPoint(x: cx - 5.2, y: cy + 3.5), control: CGPoint(x: cx - 4.2, y: cy + 7.2))
            nose.closeSubpath()
            context.fill(nose, with: .color(noseDark))
            
            let noseHi = CGRect(x: cx - 2.6, y: cy + 3.8, width: 3.4, height: 1.5)
            context.fill(Path(ellipseIn: noseHi), with: .color(.white.opacity(0.78)))
        }
        .frame(width: 86, height: 88)
    }
    
    // MARK: 哈气水雾粒子（嘴角飘出的柔和白雾团）
    private var huskyBreathVaporParticles: some View {
        Canvas { context, size in
            let baseX = size.width * 0.72
            let baseY = size.height * 0.68
            let period = 0.65
            
            for i in 0..<3 {
                let phase = (rig.breathPuffTime + Double(i) * (period / 3.0)).truncatingRemainder(dividingBy: period) / period
                let alpha = sin(phase * .pi) * 0.62 * Double(rig.mouthOpenProgress)
                let driftX = CGFloat(phase * 18.0)
                let driftY = -CGFloat(pow(phase, 1.3) * 14.0) + CGFloat(sin(phase * 6.0 + Double(i)) * 2.0)
                let r = CGFloat(2.6 + phase * 4.2)
                
                let p1 = CGRect(x: baseX + driftX - r, y: baseY + driftY - r, width: r * 2, height: r * 1.7)
                let p2 = CGRect(x: baseX + driftX - r * 0.4, y: baseY + driftY - r * 1.3, width: r * 1.5, height: r * 1.5)
                let puffColor = isLightMode ? Color.white.opacity(alpha * 0.95) : Color.white.opacity(alpha * 0.75)
                context.fill(Path(ellipseIn: p1), with: .color(puffColor))
                context.fill(Path(ellipseIn: p2), with: .color(puffColor))
            }
        }
        .frame(width: 86, height: 88)
    }
    
    // MARK: 扒在屏幕左边缘的毛茸茸哈士奇前爪
    private var huskyGrippingPaw: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            
            // 手腕深灰毛袖
            var wrist = Path()
            wrist.addRoundedRect(in: CGRect(x: -10, y: 2, width: w * 0.58, height: h - 4), cornerSize: CGSize(width: 8, height: 8))
            context.fill(wrist, with: .color(furDark))
            
            // 奶油白圆润狗爪主体
            var paw = Path()
            paw.addRoundedRect(in: CGRect(x: w * 0.22, y: 1, width: w * 0.72, height: h - 2), cornerSize: CGSize(width: 11, height: 11))
            context.fill(paw, with: .color(furCream))
            context.stroke(paw, with: .color(furShadow), lineWidth: 1.2)
            
            // 三道脚趾缝与粉色小肉垫点缀
            let toeY1 = h * 0.34
            let toeY2 = h * 0.66
            for ty in [toeY1, toeY2] {
                var line = Path()
                line.move(to: CGPoint(x: w * 0.58, y: ty))
                line.addLine(to: CGPoint(x: w * 0.90, y: ty))
                context.stroke(line, with: .color(furShadow), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            }
            
            for padY in [h * 0.22, h * 0.50, h * 0.78] {
                let padRect = CGRect(x: w * 0.70, y: padY - 2.0, width: 4.2, height: 4.0)
                context.fill(Path(ellipseIn: padRect), with: .color(earPink.opacity(0.85)))
            }
        }
        .frame(width: 34, height: 24)
    }
}

/// 狗嘴右侧流式生长的液态玻璃护眼提醒气泡（1.5s 逐字柔光生出 + 5s 呼吸停留）
private struct HuskyStreamingBubbleView: View {
    let rig: HuskyAnimationRigState
    let elapsed: Double
    let isLightMode: Bool
    
    private let characters: [String] = Array("主人，您用眼时间过长，注意休息呀～🐾").map { String($0) }
    
    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            // 指向哈士奇嘴边的液态玻璃气泡小尾巴
            HuskyBubbleTailShape()
                .fill(.ultraThinMaterial)
                .frame(width: 10, height: 18)
                .overlay {
                    HuskyBubbleTailShape()
                        .stroke(Color.white.opacity(isLightMode ? 0.68 : 0.22), lineWidth: 0.6)
                }
                .offset(x: 1, y: 4)
                .zIndex(1)
            
            // 气泡主体：宽度与内容随 1.5s 文字生成流式舒展
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color(red: 1.0, green: 0.47, blue: 0.57))
                        .frame(width: 6, height: 6)
                    Text("二哈护眼提醒")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(DSTheme.Colors.novelAccent)
                }
                .opacity(HuskyAnimationRigState.smoothStep(0.90, 1.18, elapsed))
                
                // 约 1.5s (0.95s ~ 2.45s) 逐字柔光流式生成动画
                HStack(spacing: 0) {
                    ForEach(characters.indices, id: \.self) { idx in
                        let charStart = 0.94 + Double(idx) * 0.072 // 18 个字符共耗时约 1.50s 完成生长
                        let p = HuskyAnimationRigState.clamp((elapsed - charStart) / 0.26, 0, 1)
                        let easeOut = 1.0 - pow(1.0 - p, 3.0)
                        let springScale = 0.45 + 0.55 * HuskyAnimationRigState.dampedSpring(p, damping: 0.58, freq: 11.0)
                        
                        Text(characters[idx])
                            .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(isLightMode ? Color.black.opacity(0.84) : Color.white.opacity(0.94))
                            .scaleEffect(springScale)
                            .opacity(easeOut)
                            .blur(radius: CGFloat((1.0 - easeOut) * 3.2))
                            .offset(y: CGFloat((1.0 - easeOut) * 6.5))
                    }
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: isLightMode ? [
                                        Color.white.opacity(0.58),
                                        Color.white.opacity(0.24)
                                    ] : [
                                        Color.white.opacity(0.14),
                                        Color.white.opacity(0.04)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(isLightMode ? 0.75 : 0.24), lineWidth: 0.7)
                    }
                    .shadow(color: Color.black.opacity(isLightMode ? 0.10 : 0.32), radius: 12, x: 0, y: 5)
            }
        }
    }
}

private struct HuskyBubbleTailShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY + 2))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.midY + 2),
            control: CGPoint(x: rect.midX * 0.6, y: rect.minY + 4)
        )
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY - 2),
            control: CGPoint(x: rect.midX * 0.8, y: rect.maxY - 1)
        )
        path.closeSubpath()
        return path
    }
}

// MARK: - [DYNAMIC-ISLAND-PROGRESS: START 灵动岛画中画视频进度条组件]
/// 围绕灵动岛硬件开孔贴合的顺时针胶囊路径
/// 起点位于灵动岛上边框正中间 (12点钟方向)，顺时针环绕一整圈回到起点
public struct DynamicIslandCapsuleShape: Shape {
    public init() {}
    
    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let midX = rect.midX
        let topY = rect.minY
        let botY = rect.maxY
        let r = rect.height / 2.0
        let leftCenter = CGPoint(x: rect.minX + r, y: rect.midY)
        let rightCenter = CGPoint(x: rect.maxX - r, y: rect.midY)
        
        // 1. 起点：灵动岛上边框中心点 (12点钟方向)
        path.move(to: CGPoint(x: midX, y: topY))
        
        // 2. 向右水平延伸至右上圆弧切点
        path.addLine(to: CGPoint(x: rightCenter.x, y: topY))
        
        // 3. 右半圆弧：顺时针从 -90° 转至 +90°
        path.addArc(
            center: rightCenter,
            radius: r,
            startAngle: .degrees(-90),
            endAngle: .degrees(90),
            clockwise: false
        )
        
        // 4. 底部水平线：向左延伸至左下圆弧切点
        path.addLine(to: CGPoint(x: leftCenter.x, y: botY))
        
        // 5. 左半圆弧：顺时针从 +90° 转至 +270°
        path.addArc(
            center: leftCenter,
            radius: r,
            startAngle: .degrees(90),
            endAngle: .degrees(270),
            clockwise: false
        )
        
        // 6. 顶部左半水平线：向右延伸闭合回到起点 (12点钟方向)
        path.addLine(to: CGPoint(x: midX, y: topY))
        
        return path
    }
}

/// 紧贴灵动岛外框的画中画视频播放进度条浮层（支持左耳选集、右耳切歌退出画中画交互）
public struct DynamicIslandVideoProgressBar: View {
    @Environment(\.phoneLayout) private var phoneLayout // [IPHONE-LAYOUT-V4]
    @Environment(\.colorScheme) private var systemColorScheme
    public var progress: Double
    public var isDarkMode: Bool? = nil
    // [DYNAMIC-ISLAND-ACTIONS: START 左右耳交互回调]
    // [READER-MEDIA-ACTIONS-V2] 菜单状态只属于按钮，系统弹出层不参与正文布局。
    @State private var isVideoMenuPresented = false
    public var onSelectVideo: ((MediaItem) -> Void)? = nil
    public var onPlayMusicTap: (() -> Void)? = nil
    // [DYNAMIC-ISLAND-ACTIONS: END 左右耳交互回调]
    
    public init(
        progress: Double,
        isDarkMode: Bool? = nil,
        onSelectVideo: ((MediaItem) -> Void)? = nil,
        onPlayMusicTap: (() -> Void)? = nil
    ) {
        self.progress = progress
        self.isDarkMode = isDarkMode
        self.onSelectVideo = onSelectVideo
        self.onPlayMusicTap = onPlayMusicTap
    }
    
    private var effectiveDarkMode: Bool {
        if let isDarkMode {
            return isDarkMode
        }
        return systemColorScheme == .dark
    }
    
    private var windowSafeAreaTop: CGFloat { phoneLayout.safeTop }
    
    public var body: some View {
        let topSafeArea = windowSafeAreaTop
        // [IPHONE-LAYOUT-V4] 刘海/新开孔也保留两侧操作；只给已校准的传统灵动岛绘制贴边环。
        if phoneLayout.isPhone && topSafeArea > 0 {
            GeometryReader { geometry in
                let strokeWidth: CGFloat = 2.5
                let islandWidth = phoneLayout.topExclusionWidth
                let islandHeight = phoneLayout.calibratedIslandSize?.height ?? 36.67
                let ringWidth: CGFloat = islandWidth + strokeWidth
                let ringHeight: CGFloat = islandHeight + strokeWidth
                
                // [ISLAND-15PRO-POSITION-V1: START]
                // [IPHONE-LAYOUT-V4] 按实际安全区和已校准开孔选择高度，保留 V1 的全局转局部坐标修复。
                let overlayFrame = geometry.frame(in: .global)
                let centerY = phoneLayout.topAccessoryCenterY - overlayFrame.minY
                let centerX: CGFloat = geometry.size.width / 2.0
                // [ISLAND-15PRO-POSITION-V1: END]
                let clampedProgress = min(max(progress, 0.0), 1.0)
                
                // [DYNAMIC-ISLAND-ACTIONS: START 左右耳中心坐标计算]
                // 灵动岛开孔左边缘 X = centerX - ringWidth / 2.0，左耳区域为 [0, islandLeft]，中心为 (islandLeft / 2.0)
                let islandLeftX = centerX - (ringWidth / 2.0)
                let leftEarCenterX = max(islandLeftX / 2.0, 36.0)
                // 右耳区域为 [islandRight, screenWidth]，与左耳水平严格对称
                let rightEarCenterX = geometry.size.width - leftEarCenterX
                // [DYNAMIC-ISLAND-ACTIONS: END 左右耳中心坐标计算]
                
                // [DYNAMIC-ISLAND-ACTIONS: START 左耳选集视频按钮 - 方案一：极光流体液态玻璃胶囊]
                Button {
                    isVideoMenuPresented.toggle()
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "film.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color(red: 0.16, green: 0.75, blue: 0.72))
                        Text("选集")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(effectiveDarkMode ? .white : Color(white: 0.12))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background {
                        if effectiveDarkMode {
                            Capsule()
                                .fill(Color(white: 0.15).opacity(0.70))
                                .background(
                                    Capsule()
                                        .fill(.ultraThinMaterial)
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(
                                            LinearGradient(
                                                colors: [Color.white.opacity(0.28), Color.white.opacity(0.08)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            ),
                                            lineWidth: 0.75
                                        )
                                )
                                .shadow(color: Color.black.opacity(0.35), radius: 3, y: 1.5)
                        } else {
                            Capsule()
                                .fill(Color.white.opacity(0.85))
                                .background(
                                    Capsule()
                                        .fill(.ultraThinMaterial)
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(
                                            LinearGradient(
                                                colors: [Color.white, Color.black.opacity(0.08)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            ),
                                            lineWidth: 0.75
                                        )
                                )
                                .shadow(color: Color.black.opacity(0.08), radius: 3.5, y: 1.5)
                        }
                    }
                }
                .buttonStyle(IslandEarButtonStyle())
                .contentShape(Rectangle())
                // [READER-MEDIA-ACTIONS-V2] 锚点是按钮自身；紧凑宽度下也保持气泡菜单，不降级为底部 sheet。
                .popover(
                    isPresented: $isVideoMenuPresented,
                    attachmentAnchor: .rect(.bounds),
                    arrowEdge: .top
                ) {
                    PiPVideoSwitchMenu { video in
                        isVideoMenuPresented = false
                        onSelectVideo?(video)
                    }
                    .presentationCompactAdaptation(.popover)
                    .presentationBackground(.regularMaterial)
                }
                .position(x: leftEarCenterX, y: centerY)
                // [DYNAMIC-ISLAND-ACTIONS: END 左耳选集视频按钮 - 方案一：极光流体液态玻璃胶囊]
                
                // 中央灵动岛紧贴环形进度条
                ZStack {
                    // 1. 底层微光静轨：勾勒灵动岛胶囊轮廓，半透明白光轨道
                    DynamicIslandCapsuleShape()
                        .stroke(
                            effectiveDarkMode ? Color.white.opacity(0.18) : Color.black.opacity(0.12),
                            style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round)
                        )
                    
                    // 2. 动轨进度：起点为灵动岛上边框正中心点 (12点钟)，顺时针贴边环绕，视频播完时闭合成整圈
                    if clampedProgress > 0.001 {
                        DynamicIslandCapsuleShape()
                            .trim(from: 0.0, to: CGFloat(clampedProgress))
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        DSTheme.Colors.videoAccent,
                                        Color(red: 0.20, green: 0.85, blue: 0.95),
                                        DSTheme.Colors.videoAccent
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
                            )
                            .shadow(color: DSTheme.Colors.videoAccent.opacity(0.8), radius: 3.5, x: 0, y: 0)
                            .animation(.linear(duration: 0.25), value: clampedProgress)
                    }
                }
                .frame(width: ringWidth, height: ringHeight)
                .position(x: centerX, y: centerY)
                .opacity(phoneLayout.calibratedIslandSize == nil ? 0 : 1)
                // [DYNAMIC-ISLAND-ACTIONS: 进度环触摸穿透，防止阻挡灵动岛原生交互手势]
                .allowsHitTesting(false)
                
                // [DYNAMIC-ISLAND-ACTIONS: START 右耳播放音乐按钮 - 方案一：极光流体液态玻璃胶囊]
                Button {
                    onPlayMusicTap?()
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "music.note")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.98, green: 0.38, blue: 0.55))
                        Text("音乐")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(effectiveDarkMode ? .white : Color(white: 0.12))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background {
                        if effectiveDarkMode {
                            Capsule()
                                .fill(Color(white: 0.15).opacity(0.70))
                                .background(
                                    Capsule()
                                        .fill(.ultraThinMaterial)
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(
                                            LinearGradient(
                                                colors: [Color.white.opacity(0.28), Color.white.opacity(0.08)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            ),
                                            lineWidth: 0.75
                                        )
                                )
                                .shadow(color: Color.black.opacity(0.35), radius: 3, y: 1.5)
                        } else {
                            Capsule()
                                .fill(Color.white.opacity(0.85))
                                .background(
                                    Capsule()
                                        .fill(.ultraThinMaterial)
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(
                                            LinearGradient(
                                                colors: [Color.white, Color.black.opacity(0.08)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            ),
                                            lineWidth: 0.75
                                        )
                                )
                                .shadow(color: Color.black.opacity(0.08), radius: 3.5, y: 1.5)
                        }
                    }
                }
                .buttonStyle(IslandEarButtonStyle())
                .contentShape(Rectangle())
                .position(x: rightEarCenterX, y: centerY)
                // [DYNAMIC-ISLAND-ACTIONS: END 右耳播放音乐按钮 - 方案一：极光流体液态玻璃胶囊]
            }
            // [ISLAND-15PRO-POSITION-V1] 安全区忽略作用于浮层容器。
            .ignoresSafeArea(.container, edges: .top)
        }
    }
}
// MARK: - [DYNAMIC-ISLAND-PROGRESS: END 灵动岛画中画视频进度条组件]

// MARK: - [DYNAMIC-ISLAND-ACTIONS: 灵动岛耳朵操作按钮微按压动效]
struct IslandEarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .opacity(configuration.isPressed ? 0.8 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
// [END DYNAMIC-ISLAND-ACTIONS: 灵动岛耳朵操作按钮微按压动效]

// MARK: - [READER-MEDIA-ACTIONS-V2: START] 从换片按钮下方展开的视频菜单
private struct PiPVideoSwitchMenu: View {
    @Environment(\.phoneLayout) private var phoneLayout // [IPHONE-LAYOUT-V4]
    private var storage = StorageCoordinator.shared
    private var videoEngine = VideoPlayerEngine.shared
    let onSelectVideo: (MediaItem) -> Void

    init(onSelectVideo: @escaping (MediaItem) -> Void) {
        self.onSelectVideo = onSelectVideo
    }

    var body: some View {
        let videos = storage.videoItems
        VStack(alignment: .leading, spacing: DSTheme.Spacing.xs) {
            Text("选集播放")
                .font(.headline)
                .padding(.horizontal, DSTheme.Spacing.md)
                .padding(.top, DSTheme.Spacing.sm)

            if videos.isEmpty {
                Text("暂无视频，请先在视频列表中导入。")
                    .font(.subheadline)
                    .foregroundStyle(DSTheme.Colors.secondaryText)
                    .padding(DSTheme.Spacing.md)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(videos) { video in
                            videoRow(video)
                        }
                    }
                }
                .frame(height: min(
                    CGFloat(videos.count) * DSTheme.ReaderVideoMenu.rowHeight,
                    phoneLayout.videoMenuHeight
                ))
            }
        }
        .padding(.bottom, DSTheme.Spacing.xs)
        .frame(width: phoneLayout.videoMenuWidth)
    }

    private func videoRow(_ video: MediaItem) -> some View {
        let isCurrent = videoEngine.currentVideo?.id == video.id
        return Button {
            onSelectVideo(video)
        } label: {
            HStack(spacing: DSTheme.Spacing.sm) {
                Image(systemName: isCurrent ? "checkmark.circle.fill" : "play.circle")
                    .foregroundStyle(isCurrent ? DSTheme.Colors.videoAccent : DSTheme.Colors.secondaryText)
                VStack(alignment: .leading, spacing: DSTheme.Spacing.xxs) {
                    Text(video.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(DSTheme.Colors.primaryText)
                        .lineLimit(2)
                    Text(isCurrent ? "当前视频 · \(video.fileFormat)" : video.fileFormat)
                        .font(.caption)
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, DSTheme.Spacing.md)
            .frame(maxWidth: .infinity)
            .frame(height: DSTheme.ReaderVideoMenu.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCurrent ? "\(video.title)，当前视频" : video.title)
    }
}
// [READER-MEDIA-ACTIONS-V2: END]




