import SwiftUI
import CoreDesignSystem
#if canImport(UIKit)
import UIKit
#endif

/// 高性能无级缩放与拖拽漫画单页视图 (支持双指捏合缩放、双击倍率放大与分镜渲染)
public struct ZoomableComicPageView: View {
    let page: ComicPage
    let onSingleTap: () -> Void
    
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    
    public init(page: ComicPage, onSingleTap: @escaping () -> Void) {
        self.page = page
        self.onSingleTap = onSingleTap
    }
    
    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.ignoresSafeArea()
                
                // 页面核心图元内容
                pageContent(size: proxy.size)
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(
                        SimultaneousGesture(
                            // 双指缩放
                            MagnificationGesture()
                                .onChanged { value in
                                    AdaptiveHighRefreshManager.shared.beginInteraction("comic_zoom")
                                    let delta = value / lastScale
                                    lastScale = value
                                    let newScale = scale * delta
                                    scale = min(max(newScale, 1.0), 4.0)
                                }
                                .onEnded { _ in
                                    AdaptiveHighRefreshManager.shared.endInteraction("comic_zoom", tailDuration: 0.45)
                                    lastScale = 1.0
                                    if scale <= 1.0 {
                                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                            scale = 1.0
                                            offset = .zero
                                            lastOffset = .zero
                                        }
                                    }
                                },
                            // 放大状态下的平移拖拽
                            DragGesture()
                                .onChanged { value in
                                    guard scale > 1.05 else { return }
                                    AdaptiveHighRefreshManager.shared.beginInteraction("comic_pan")
                                    let maxOffsetX = (proxy.size.width * (scale - 1)) / 2
                                    let maxOffsetY = (proxy.size.height * (scale - 1)) / 2
                                    
                                    let proposedX = lastOffset.width + value.translation.width
                                    let proposedY = lastOffset.height + value.translation.height
                                    
                                    offset = CGSize(
                                        width: min(max(proposedX, -maxOffsetX), maxOffsetX),
                                        height: min(max(proposedY, -maxOffsetY), maxOffsetY)
                                    )
                                }
                                .onEnded { _ in
                                    AdaptiveHighRefreshManager.shared.endInteraction("comic_pan", tailDuration: 0.4)
                                    lastOffset = offset
                                }
                        )
                    )
                    .onTapGesture(count: 2) {
                        // 双击智能放大 2.5 倍或还原
                        AdaptiveHighRefreshManager.shared.boost(duration: 0.6)
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                            if scale > 1.2 {
                                scale = 1.0
                                offset = .zero
                                lastOffset = .zero
                            } else {
                                scale = 2.5
                            }
                        }
                    }
                    .onTapGesture(count: 1) {
                        onSingleTap()
                    }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
    
    // MARK: - 页面渲染
    @ViewBuilder
    private func pageContent(size: CGSize) -> some View {
        // [AUDIT-FIX-S13: 真实漫画页面加载失败时展示占位破损提示，严禁回退至演示分镜伪装成功]
        if let fileURL = page.fileURL {
            if let uiImage = MediaImageCache.shared.image(forFileURL: fileURL) {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: size.width, maxHeight: size.height)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("第 \(page.id) 页图像损坏或无法加载")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: size.width, maxHeight: size.height)
                .background(Color.black.opacity(0.08))
            }
        } else {
            // 仅对无本地文件的内置示例漫画页，展示风格化分镜
            StylizedMangaPanelView(page: page, size: size)
        }
        // [END AUDIT-FIX-S13]
    }
}

// MARK: - 风格化黑白/彩色日漫连载分镜页 (用于示例漫画高画质展示)
struct StylizedMangaPanelView: View {
    let page: ComicPage
    let size: CGSize
    
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                // 纸张底色与细密网点
                page.panelColor
                
                VStack(spacing: 12) {
                    // 漫画顶部信息条
                    HStack {
                        Text(page.sceneTitle)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.85))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.4), in: Capsule())
                        
                        Spacer()
                        
                        Text("PAGE \(page.id)")
                            .font(.system(size: 11, weight: .black, design: .monospaced))
                            .foregroundStyle(DSTheme.Colors.comicAccent)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    
                    // 分镜格子 1 (顶部大跨镜)
                    ZStack {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.white.opacity(0.8), lineWidth: 2)
                            .background(Color.black.opacity(0.4))
                        
                        VStack(spacing: 8) {
                            Text(page.sfxText)
                                .font(.system(size: 48, weight: .black, design: .serif))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [DSTheme.Colors.comicAccent, Color.white],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .shadow(color: DSTheme.Colors.comicAccent.opacity(0.6), radius: 8, x: 0, y: 3)
                            
                            Text(page.fallbackText)
                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.9))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 12)
                        }
                    }
                    .frame(height: size.height * 0.42)
                    .padding(.horizontal, 16)
                    
                    // 分镜格子 2 & 3 (双拼下层分镜)
                    HStack(spacing: 10) {
                        // 左分镜
                        ZStack(alignment: .bottomLeading) {
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.white.opacity(0.7), lineWidth: 1.5)
                                .background(Color.black.opacity(0.5))
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Image(systemName: "quote.opening")
                                    .font(.system(size: 14))
                                    .foregroundStyle(DSTheme.Colors.comicAccent)
                                Text("「局势瞬息万变...！」")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                            .padding(10)
                        }
                        
                        // 右分镜
                        ZStack(alignment: .center) {
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.white.opacity(0.7), lineWidth: 1.5)
                                .background(Color.black.opacity(0.5))
                            
                            VStack(spacing: 6) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 26))
                                    .foregroundStyle(Color.yellow.opacity(0.9))
                                Text("疾风突刺")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .frame(height: size.height * 0.32)
                    .padding(.horizontal, 16)
                    
                    Spacer()
                    
                    // 底部装订线与版权标号
                    Text("WatchAndRead Comic Engine · High-Res Canvas · P\(page.id)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.35))
                        .padding(.bottom, 12)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .shadow(color: Color.black.opacity(0.5), radius: 10, x: 0, y: 5)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: size.width, maxHeight: size.height)
    }
}
