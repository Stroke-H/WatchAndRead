import SwiftUI
import CoreDesignSystem
import CoreStorage
import AVFoundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 悬浮式画中画窗口 (用于视频列表界面与音乐播放界面)
public struct FloatingVideoPiPView: View {
    @Environment(\.phoneLayout) private var phoneLayout // [IPHONE-LAYOUT-V4]
    private var engine = VideoPlayerEngine.shared
    public var onRestoreFullScreen: (() -> Void)?
    
    @State private var dragOffset: CGSize = .zero
    @State private var position = CGPoint.zero
    @State private var hasInitialPosition = false
    @State private var containerFrame = CGRect.zero
    @State private var showControls: Bool = true
    
    public init(onRestoreFullScreen: (() -> Void)? = nil) {
        self.onRestoreFullScreen = onRestoreFullScreen
    }
    
    private var pipWidth: CGFloat { phoneLayout.floatingVideoWidth }
    private var pipHeight: CGFloat { phoneLayout.floatingVideoHeight }
    private var containerWidth: CGFloat { containerFrame.width > 0 ? containerFrame.width : phoneLayout.size.width }
    private var minimumY: CGFloat {
        pipHeight / 2 + max(phoneLayout.safeTop - containerFrame.minY, 0) + 12
    }
    private var maximumY: CGFloat {
        let bottomInContainer = phoneLayout.size.height - phoneLayout.safeBottom - phoneLayout.tabHeight - 8 - containerFrame.minY
        let availableHeight = containerFrame.height > 0 ? min(containerFrame.height, bottomInContainer) : bottomInContainer
        return max(minimumY, availableHeight - pipHeight / 2)
    }
    
    public var body: some View {
        ZStack {
            // 1. 底层真实视频渲染画面
            #if canImport(UIKit)
            VideoSurfaceView(player: engine.avPlayer, gravity: .resizeAspect, isPiPMode: true, slot: .floatingPiP)
                .id(engine.playerToken)
                .frame(width: pipWidth, height: pipHeight)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            #else
            Color.black
                .frame(width: pipWidth, height: pipHeight)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            #endif
            
            // 2. 悬浮控制按钮层
            if showControls {
                ZStack {
                    // 半透暗色保护蒙层
                    Color.black.opacity(0.35)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    
                    VStack(spacing: 0) {
                        // 顶部操作栏：最大化与关闭
                        HStack {
                            // 最大化还原全屏播放
                            Button(action: {
                                handleRestoreFullScreen()
                            }) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: DSTheme.VideoControls.compactActionFont, weight: .semibold))
                                    .frame(width: DSTheme.VideoControls.compactActionSide, height: DSTheme.VideoControls.compactActionSide)
                                    .foregroundStyle(.white)
                                    .nativeVideoControlGlass(in: Circle())
                            }
                            
                            Spacer()
                            
                            // 关闭画中画
                            Button(action: {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    engine.stopPiP()
                                }
                            }) {
                                Image(systemName: "xmark")
                                    .font(.system(size: DSTheme.VideoControls.compactActionFont, weight: .semibold))
                                    .frame(width: DSTheme.VideoControls.compactActionSide, height: DSTheme.VideoControls.compactActionSide)
                                    .foregroundStyle(.white.opacity(0.9))
                                    .nativeVideoControlGlass(in: Circle())
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, 6)
                        
                        Spacer()
                        
                        // 中间播放/暂停按钮或缓冲指示器
                        if engine.isBuffering && engine.errorMessage == nil {
                            Image(systemName: "waveform")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(Color.white)
                                .symbolEffect(.variableColor.iterative.reversing)
                                .frame(width: 38, height: 38)
                                .nativeVideoControlGlass(in: Circle())
                        } else {
                            Button(action: {
                                engine.togglePlayPause()
                            }) {
                                Image(systemName: engine.playButtonState.iconName)
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundStyle(Color.white)
                                    .frame(width: 38, height: 38)
                                    .nativeVideoControlGlass(in: Circle())
                            }
                        }
                        
                        Spacer()
                        
                        // 底部迷你进度细条
                        GeometryReader { barGeo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.3))
                                    .frame(height: 2.5)
                                Capsule()
                                    .fill(Color.white)
                                    .frame(width: barGeo.size.width * max(min(engine.progress, 1.0), 0.0), height: 2.5)
                            }
                        }
                        .frame(height: 2.5)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 6)
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(width: pipWidth, height: pipHeight)
        // 液态高光微光边框与景深阴影
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.65),
                            Color.white.opacity(0.15),
                            Color.white.opacity(0.4)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
        }
        .shadow(color: Color.black.opacity(0.45), radius: 14, x: 0, y: 6)
        .shadow(color: Color.white.opacity(0.25), radius: 8, x: 0, y: 2)
        // 点击画中画面切换控制显隐
        .onTapGesture {
            showControls.toggle()
        }
        // 自由拖拽定位
        .position(
            x: position.x + dragOffset.width,
            y: position.y + dragOffset.height
        )
        .gesture(
            DragGesture()
                .onChanged { value in
                    if dragOffset == .zero {
                        AdaptiveHighRefreshManager.shared.beginInteraction("pip_window_drag")
                    }
                    dragOffset = value.translation
                }
                .onEnded { value in
                    AdaptiveHighRefreshManager.shared.endInteraction("pip_window_drag", tailDuration: 0.55)
                    let screen = CGSize(width: containerWidth, height: phoneLayout.size.height)
                    var newX = position.x + value.translation.width
                    var newY = position.y + value.translation.height
                    
                    // 边缘安全内嵌保护（始终基于竖屏宽高边界计算，防止横竖屏切换瞬间越界）
                    newX = min(max(newX, pipWidth / 2 + 12), screen.width - pipWidth / 2 - 12)
                    newY = min(max(newY, minimumY), maximumY)
                    
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        position = CGPoint(x: newX, y: newY)
                        dragOffset = .zero
                    }
                }
        )
        // [IPHONE-LAYOUT-V4] position 使用父视图局部坐标，不能直接拿窗口高度当拖拽边界。
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { updateContainerFrame(geometry.frame(in: .global)) }
                    .onChange(of: geometry.frame(in: .global)) { _, frame in updateContainerFrame(frame) }
            }
            .allowsHitTesting(false)
        }
        .onAppear {
            if !hasInitialPosition {
                position = CGPoint(x: containerWidth - pipWidth / 2 - 14, y: max(160, minimumY))
                hasInitialPosition = true
            }
            clampPositionToPortraitBounds()
        }
        .onChange(of: phoneLayout) { _, _ in
            clampPositionToPortraitBounds()
        }
        .onReceive(NotificationCenter.default.publisher(for: .videoDidStartPiP)) { _ in
            clampPositionToPortraitBounds()
        }
    }
    
    private func updateContainerFrame(_ frame: CGRect) {
        guard frame.width > 0, frame.height > 0, frame != containerFrame else { return }
        containerFrame = frame
        clampPositionToPortraitBounds()
    }

    private func clampPositionToPortraitBounds() {
        let screen = CGSize(width: containerWidth, height: phoneLayout.size.height)
        let clampedX = min(max(position.x, pipWidth / 2 + 12), screen.width - pipWidth / 2 - 12)
        let clampedY = min(max(position.y, minimumY), maximumY)
        if abs(clampedX - position.x) > 1 || abs(clampedY - position.y) > 1 {
            position = CGPoint(x: clampedX, y: clampedY)
        }
    }
    
    private func handleRestoreFullScreen() {
        if let onRestore = onRestoreFullScreen {
            onRestore()
        } else {
            engine.restoreFullScreen()
        }
    }
}

// MARK: - 顶部固定嵌入式画中画视图 (用于小说与漫画界面的顶部固定协同播放)
public struct DockedVideoPiPView: View {
    @Environment(\.phoneLayout) private var phoneLayout // [IPHONE-LAYOUT-V4]
    private var engine = VideoPlayerEngine.shared
    public var slot: VideoSurfaceSlot
    public var onRestoreFullScreen: (() -> Void)?
    
    @State private var showControls: Bool = true
    @State private var hideTask: Task<Void, Never>? = nil
    
    public init(slot: VideoSurfaceSlot = .dockedNovel, onRestoreFullScreen: (() -> Void)? = nil) {
        self.slot = slot
        self.onRestoreFullScreen = onRestoreFullScreen
    }
    
    // 16:9 标准宽屏高度，确保完整展示视频画面不裁切
    private var dockedHeight: CGFloat { phoneLayout.dockedVideoHeight }
    
    public var body: some View {
        ZStack {
            // 1. 底层视频画面渲染 (等比完整展示，不裁切四周内容)
            #if canImport(UIKit)
            VideoSurfaceView(player: engine.avPlayer, gravity: .resizeAspect, isPiPMode: true, slot: slot)
                .id(engine.playerToken)
                .frame(maxWidth: .infinity)
                .frame(height: dockedHeight)
                .clipped()
            #else
            Color.black
                .frame(maxWidth: .infinity)
                .frame(height: dockedHeight)
            #endif
            
            // 2. 悬浮控制层 (最大化、关闭、快进、快退、播放等所有控件同步显示，沉浸时一同完全隐藏)
            if showControls {
                ZStack {
                    // 柔和暗色高质感渐变蒙层
                    LinearGradient(
                        colors: [
                            Color.black.opacity(0.70),
                            Color.black.opacity(0.18),
                            Color.black.opacity(0.70)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    
                    VStack(spacing: 0) {
                        // 顶栏操作项：标题 + 最大化全屏还原 + 关闭退出画中画
                        HStack(spacing: 10) {
                            HStack(spacing: 6) {
                                Image(systemName: "tv.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Color.white)
                                
                                Text(engine.currentVideo?.title ?? "视频画中画")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                            
                            Spacer()
                            
                            // 最大化还原全屏播放按钮
                            Button(action: {
                                handleRestoreFullScreen()
                            }) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 32, height: 32)
                                    .nativeVideoControlGlass(in: Circle())
                            }
                            
                            // 关闭退出画中画按钮
                            Button(action: {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                                    engine.stopPiP()
                                }
                            }) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .frame(width: 32, height: 32)
                                    .nativeVideoControlGlass(in: Circle())
                            }
                        }
                        .padding(.horizontal, DSTheme.Spacing.md)
                        .padding(.top, 12)
                        
                        Spacer()
                        
                        // 中部主控按钮栏：快退 10 秒 + 播放/暂停/重播 + 快进 10 秒
                        HStack(spacing: 36) {
                            Button(action: {
                                engine.skip(seconds: -10)
                                resetAutoHideTimer()
                            }) {
                                Image(systemName: "gobackward.10")
                                    .font(.system(size: 18))
                                    .foregroundStyle(.white)
                                    .frame(width: 40, height: 40)
                                    .nativeVideoControlGlass(in: Circle())
                            }
                            
                            if engine.isBuffering && engine.errorMessage == nil {
                                Image(systemName: "waveform")
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(Color.white)
                                    .symbolEffect(.variableColor.iterative.reversing)
                                    .frame(width: 48, height: 48)
                                    .nativeVideoControlGlass(in: Circle())
                            } else {
                                Button(action: {
                                    engine.togglePlayPause()
                                    if engine.isPlaying {
                                        resetAutoHideTimer()
                                    } else {
                                        hideTask?.cancel()
                                    }
                                }) {
                                    Image(systemName: engine.playButtonState.iconName)
                                        .font(.system(size: 22, weight: .bold))
                                        .foregroundStyle(Color.white)
                                        .frame(width: 48, height: 48)
                                        .nativeVideoControlGlass(in: Circle())
                                }
                            }
                            
                            Button(action: {
                                engine.skip(seconds: 10)
                                resetAutoHideTimer()
                            }) {
                                Image(systemName: "goforward.10")
                                    .font(.system(size: 18))
                                    .foregroundStyle(.white)
                                    .frame(width: 40, height: 40)
                                    .nativeVideoControlGlass(in: Circle())
                            }
                        }
                        
                        Spacer()
                        
                        // 底部进度条与时间显示
                        HStack(spacing: 8) {
                            Text(engine.currentTimeString)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.9))
                            
                            GeometryReader { barGeo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.white.opacity(0.3))
                                        .frame(height: 3)
                                    Capsule()
                                        .fill(Color.white)
                                        .frame(width: barGeo.size.width * max(min(engine.progress, 1.0), 0.0), height: 3)
                                }
                            }
                            .frame(height: 3)
                            
                            Text(engine.durationString)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                        .padding(.horizontal, DSTheme.Spacing.md)
                        .padding(.bottom, 10)
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(height: dockedHeight)
        // 底部平滑微光分割边框
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.2),
                            Color.white.opacity(0.5),
                            Color.white.opacity(0.2)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                showControls.toggle()
            }
            if showControls && engine.isPlaying {
                resetAutoHideTimer()
            }
        }
        .onAppear {
            if engine.isPlaying {
                resetAutoHideTimer()
            }
        }
        .onDisappear {
            hideTask?.cancel()
        }
    }
    
    private func resetAutoHideTimer() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled {
                await MainActor.run {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        showControls = false
                    }
                }
            }
        }
    }
    
    private func handleRestoreFullScreen() {
        if let onRestore = onRestoreFullScreen {
            onRestore()
        } else {
            engine.restoreFullScreen()
        }
    }
}
