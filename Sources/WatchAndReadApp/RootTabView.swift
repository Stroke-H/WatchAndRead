import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
import CoreDesignSystem
import CoreStorage
import FeatureNovel
import FeatureComic
import FeatureVideo
import FeatureMusic

public struct RootTabView: View {
    @AppStorage("root_selected_tab") private var selectedTab: Int = 2
    @State private var isFullMusicPlayerPresented: Bool = false
    private var storage = StorageCoordinator.shared
    @Bindable private var videoEngine = VideoPlayerEngine.shared
    @Bindable private var searchCoordinator = FloatingSearchCoordinator.shared
    
    public init() {}
    
    private var searchPlaceholder: String {
        switch selectedTab {
        case 0:
            return "搜索书名或作者..."
        case 1:
            return "搜索漫画名、作者或分卷..."
        case 2:
            return "搜索视频或标签..."
        default:
            return "搜索歌曲、歌手或专辑..."
        }
    }
    
    public var body: some View {
        ZStack(alignment: .bottom) {
            // 主内容视图展示层（4 大模块常驻保活于 ZStack，切换 Tab 0ms 瞬时响应且不丢失滚动位置与视图树状态）
            ZStack {
                NovelMainView()
                    .opacity(selectedTab == 0 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 0)
                    .zIndex(selectedTab == 0 ? 1 : 0)
                    .accessibilityHidden(selectedTab != 0)
                
                ComicMainView()
                    .opacity(selectedTab == 1 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 1)
                    .zIndex(selectedTab == 1 ? 1 : 0)
                    .accessibilityHidden(selectedTab != 1)
                
                VideoMainView()
                    .opacity(selectedTab == 2 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 2)
                    .zIndex(selectedTab == 2 ? 1 : 0)
                    .accessibilityHidden(selectedTab != 2)
                
                MusicMainView()
                    .opacity(selectedTab == 3 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 3)
                    .zIndex(selectedTab == 3 ? 1 : 0)
                    .accessibilityHidden(selectedTab != 3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            
            // 底部悬浮控制层 (从上至下依次为：可放大液态玻璃搜索按钮/搜索栏 -> 悬浮音乐 Banner -> 液态玻璃 TabBar)
            VStack(spacing: 8) {
                // 1. 苹果原生液态玻璃「搜索」按钮 / 原地放大展开后的液态玻璃搜索栏
                //    独立子视图观察 searchCoordinator，避免滑动触发搜索胶囊显隐时引起 RootTabView 与顶栏 Menu 重绘
                if !videoEngine.isReaderActive {
                    FloatingSearchPillContainerView(placeholder: searchPlaceholder)
                }
                
                // 2. 全局悬浮音乐播放小条 (当有当前播放音轨且非阅读状态时展示，位于搜索组件下方、TabBar 上方)
                if AudioPlayerEngine.shared.currentTrack != nil && !videoEngine.isReaderActive {
                    MiniPlayerBar {
                        #if canImport(UIKit)
                        if ContextMenuStateTracker.shared.isMenuInteracting {
                            ContextMenuStateTracker.shared.dismissActiveMenu()
                            return
                        }
                        #endif
                        AdaptiveHighRefreshManager.shared.boost(duration: 0.7)
                        isFullMusicPlayerPresented = true
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                
                // 3. 原生液态玻璃悬浮 TabBar (阅读小说或漫画时智能隐藏)
                if !videoEngine.isReaderActive {
                    LiquidGlassTabBar(selectedTab: $selectedTab)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.bottom, 8)
            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: videoEngine.isReaderActive)
            
            // 3. 悬浮自由画中画窗口 (在视频 Tab 与音乐 Tab 下自由拖拽，小说与漫画则嵌入各自顶部固定)
            if videoEngine.isPiPActive && (selectedTab == 2 || selectedTab == 3) {
                FloatingVideoPiPView {
                    AdaptiveHighRefreshManager.shared.boost(duration: 0.7)
                    selectedTab = 2
                    videoEngine.activeTabIndex = 2
                    videoEngine.restoreFullScreen()
                }
                .zIndex(50)
                .transition(.scale.combined(with: .opacity))
            }
            
            // 4. 全屏视频播放器层（直接内联在根 ZStack 顶层，避免 UIKit fullScreenCover 模态控制器切换时的黑框旋转残影）
            if videoEngine.isFullScreenPresented, let video = videoEngine.currentVideo {
                VideoPlayerSheetView(video: video)
                    .ignoresSafeArea()
                    .zIndex(100)
                    .transition(.opacity)
            }
        }
        .enableGlobalAdaptiveHighRefresh()
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(isPresented: $isFullMusicPlayerPresented) {
            FullMusicPlayerView()
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            videoEngine.activeTabIndex = selectedTab
        }
        .onChange(of: selectedTab) { _, newTab in
            videoEngine.activeTabIndex = newTab
            AdaptiveHighRefreshManager.shared.boost(duration: 0.65)
            searchCoordinator.resetOnContextChange()
        }
        .onChange(of: videoEngine.isReaderActive) { _, isActive in
            AdaptiveHighRefreshManager.shared.boost(duration: 0.7)
            if isActive {
                searchCoordinator.resetOnContextChange()
            }
        }
        .onChange(of: videoEngine.isFullScreenPresented) { _, isPresented in
            AdaptiveHighRefreshManager.shared.boost(duration: 0.75)
            if isPresented {
                searchCoordinator.resetOnContextChange()
            } else {
                AppOrientationManager.shared.lockPortrait()
            }
        }
        // [READER-MEDIA-ACTIONS-V2] 只启动音乐，不切 Tab、不弹播放器，正文的沉浸状态保持生效。
        .onReceive(NotificationCenter.default.publisher(for: .requestReaderMusicPlayback)) { notification in
            guard let track = notification.object as? MediaItem else { return }
            let tracks = storage.musicItems
            AudioPlayerEngine.shared.playTrack(track, in: tracks.isEmpty ? [track] : tracks)
        }
        .onReceive(NotificationCenter.default.publisher(for: .videoDidStartPiP)) { _ in
            AdaptiveHighRefreshManager.shared.boost(duration: 0.7)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                selectedTab = 2
                videoEngine.activeTabIndex = 2
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .videoRestoreFullScreen)) { _ in
            AdaptiveHighRefreshManager.shared.boost(duration: 0.7)
            videoEngine.isReaderActive = false
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                selectedTab = 2
                videoEngine.activeTabIndex = 2
            }
        }
        // [IPHONE-LAYOUT-V4] 放在所有 sheet 外层，使弹层也继承当前设备预设。
        .adaptPhoneLayout()
    }
}

/// 独立观察 FloatingSearchCoordinator 的容器子视图，避免列表滑动唤起搜索胶囊时触发 RootTabView 与顶栏 Menu 重绘
private struct FloatingSearchPillContainerView: View {
    @Bindable private var searchCoordinator = FloatingSearchCoordinator.shared
    let placeholder: String
    
    var body: some View {
        ZStack(alignment: .bottom) {
            if searchCoordinator.isPillVisible || searchCoordinator.isExpanded {
                MorphingGlassSearchPillBar(
                    coordinator: searchCoordinator,
                    placeholder: placeholder
                )
                .transition(
                    .asymmetric(
                        insertion: .scale(scale: 0.82, anchor: .bottom).combined(with: .opacity),
                        removal: .scale(scale: 0.85, anchor: .bottom).combined(with: .opacity)
                    )
                )
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: searchCoordinator.isPillVisible)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: searchCoordinator.isExpanded)
    }
}

// MARK: - 原生 iPhone 液态玻璃悬浮导航栏 (LiquidGlassTabBar)
struct LiquidGlassTabBar: View {
    @Environment(\.phoneLayout) private var phoneLayout
    @Binding var selectedTab: Int
    @Environment(\.colorScheme) private var colorScheme
    
    struct TabItemData {
        let title: String
        let icon: String
        let activeColor: Color
    }
    
    let tabs: [TabItemData] = [
        TabItemData(title: "小说", icon: "book.closed.fill", activeColor: DSTheme.Colors.novelAccent),
        TabItemData(title: "漫画", icon: "photo.on.rectangle.angled", activeColor: DSTheme.Colors.comicAccent),
        TabItemData(title: "视频", icon: "play.rectangle.fill", activeColor: DSTheme.Colors.videoAccent),
        TabItemData(title: "音乐", icon: "music.note", activeColor: DSTheme.Colors.musicAccent)
    ]
    
    private var barHeight: CGFloat { phoneLayout.tabHeight }
    private var capsuleHeight: CGFloat { phoneLayout.tabCapsuleHeight }
    private var isLight: Bool { colorScheme == .light }
    
    var body: some View {
        GeometryReader { geo in
            let totalWidth = geo.size.width
            let itemWidth = totalWidth / CGFloat(tabs.count)
            let capsuleWidth = itemWidth - 6
            let capsuleLeadingX = (CGFloat(selectedTab) + 0.5) * itemWidth - capsuleWidth * 0.5
            
            ZStack(alignment: .leading) {
                // 1. 选中项液态玻璃滑块 (纯净原生白润微透光胶囊)
                Capsule()
                    .fill(isLight ? Color.white.opacity(0.85) : Color.white.opacity(0.20))
                    .overlay {
                        Capsule()
                            .strokeBorder(Color.white.opacity(isLight ? 0.80 : 0.25), lineWidth: 0.5)
                    }
                    .frame(width: capsuleWidth, height: capsuleHeight)
                    .shadow(color: Color.black.opacity(isLight ? 0.08 : 0.20), radius: 4, x: 0, y: 2)
                    .offset(x: capsuleLeadingX)
                    .animation(.spring(response: 0.30, dampingFraction: 0.82), value: selectedTab)
                
                // 2. 4 个 Tab 按钮（图标与文案）
                HStack(spacing: 0) {
                    ForEach(0..<tabs.count, id: \.self) { index in
                        let tab = tabs[index]
                        let isSelected = selectedTab == index
                        
                        Button {
                            guard selectedTab != index else { return }
                            #if canImport(UIKit)
                            if ContextMenuStateTracker.shared.isMenuInteracting {
                                ContextMenuStateTracker.shared.dismissActiveMenu()
                                return
                            }
                            #endif
                            AdaptiveHighRefreshManager.shared.boost(duration: 0.65)
                            VideoPlayerEngine.shared.activeTabIndex = index
                            selectedTab = index
                        } label: {
                            VStack(spacing: 3) {
                                ZStack {
                                    if isSelected {
                                        Circle()
                                            .fill(tab.activeColor)
                                            .frame(width: 28, height: 28)
                                            .shadow(color: tab.activeColor.opacity(0.35), radius: 3, x: 0, y: 1.5)
                                        
                                        Image(systemName: tab.icon)
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundColor(.white)
                                    } else {
                                        Image(systemName: tab.icon)
                                            .font(.system(size: 19, weight: .semibold))
                                            .foregroundColor(isLight ? Color(white: 0.15) : Color.white.opacity(0.85))
                                    }
                                }
                                .frame(width: 28, height: 28)
                                
                                Text(tab.title)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium, design: .rounded))
                                    .foregroundColor(
                                        isSelected
                                            ? tab.activeColor
                                            : (isLight ? Color(white: 0.20) : Color.white.opacity(0.70))
                                    )
                            }
                            .frame(width: itemWidth, height: barHeight)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: barHeight)
        }
        .frame(height: barHeight)
        // 3. 苹果原生液态玻璃 Capsule 底座 (使用系统原生 Material API)
        .background {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay {
                    Capsule()
                        .strokeBorder(Color.white.opacity(isLight ? 0.65 : 0.20), lineWidth: 0.5)
                }
                .shadow(color: Color.black.opacity(isLight ? 0.08 : 0.25), radius: 14, x: 0, y: 5)
        }
        .padding(.horizontal, phoneLayout.tabInset)
    }
}
