import SwiftUI
import Observation
import AVFoundation
import CoreStorage
import CoreDesignSystem
#if canImport(UIKit)
import UIKit
#endif

// VIDEO-MENU-PREVIEW-V1: Preview never claims audio, publishes Now Playing, or records viewing progress.
@Observable
@MainActor
final class VideoMenuPreviewModel {
    private(set) var player: AVPlayer?
    private(set) var videoID: UUID?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var securityScopedURL: URL?
    private var generation = UUID()

    func start(_ video: MediaItem) {
        stop()
        videoID = video.id
        guard let url = video.resolvedPlaybackURL, InfuseSupportedFormats.canPlayURL(url) else {
            errorMessage = "此片源暂时无法预览"
            return
        }
        if video.bookmarkData != nil, url.startAccessingSecurityScopedResource() {
            securityScopedURL = url
        }
        if url.isFileURL && !FileManager.default.isReadableFile(atPath: url.path) {
            errorMessage = "文件不可用，请检查片源"
            return
        }

        let item = AVPlayerItem(url: url)
        let previewPlayer = AVPlayer(playerItem: item)
        previewPlayer.isMuted = true
        previewPlayer.allowsExternalPlayback = false
        player = previewPlayer
        isLoading = true
        let expectedGeneration = generation
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item, self.generation == expectedGeneration,
                      self.player?.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.isLoading = false
                    // A new item always starts at zero; never seek the main playback session.
                    self.player?.play()
                case .failed:
                    self.isLoading = false
                    self.errorMessage = "此视频暂时无法预览"
                    self.player?.pause()
                default:
                    break
                }
            }
        }
    }

    func stop(ifPreviewing id: UUID? = nil) {
        if let id, videoID != id { return }
        generation = UUID()
        statusObservation?.invalidate()
        statusObservation = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        securityScopedURL?.stopAccessingSecurityScopedResource()
        securityScopedURL = nil
        videoID = nil
        isLoading = false
        errorMessage = nil
    }
}

// VIDEO-MENU-PREVIEW-V2: Use an exact copy of the selected card at its measured size.
// Only the thumbnail is replaced with live video; metadata and card geometry stay the same.
struct VideoCardContextMenu<MenuItems: View>: View {
    let video: MediaItem
    let isAligned: Bool
    let model: VideoMenuPreviewModel
    let onSelect: () -> Void
    @ViewBuilder let menuItems: () -> MenuItems
    @State private var cardSize: CGSize = .zero

    var body: some View {
        VideoGridItemCard(item: video, isAligned: isAligned, action: onSelect)
            .background {
                GeometryReader { geometry in
                    Color.clear
                        .onAppear { cardSize = geometry.size }
                        .onChange(of: geometry.size) { _, size in cardSize = size }
                }
                .allowsHitTesting(false)
            }
            .contentShape(.contextMenuPreview,
                          RoundedRectangle(cornerRadius: DSTheme.VideoCard.cornerRadius, style: .continuous))
            .contextMenu {
                menuItems()
            } preview: {
                VideoGridItemCard(item: video, isAligned: isAligned, previewModel: model, action: {})
                    // VIDEO-MENU-PREVIEW-V3: Match source width before measuring natural height.
                    // A fixed outer height alone lets VStack compress/reposition the thumbnail.
                    .frame(width: cardSize.width)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: cardSize.height, alignment: .top)
                    // VIDEO-MENU-PREVIEW-V4: Explicitly match the background and video corner geometry.
                    // Inner radius = outer radius - existing inset; content size stays unchanged.
                    .clipShape(RoundedRectangle(cornerRadius: DSTheme.VideoCard.previewCornerRadius,
                                                style: .continuous))
                    .allowsHitTesting(false)
            }
    }
}

struct VideoMenuPreview: View {
    let video: MediaItem
    let model: VideoMenuPreviewModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color.clear
            #if canImport(UIKit)
            if model.videoID == video.id {
                MenuPreviewPlayerSurface(player: model.player)
                    .opacity(!model.isLoading && model.errorMessage == nil ? 1 : 0)
            }
            #endif
            if let error = model.errorMessage {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.white)
                    .padding(DSTheme.Spacing.md)
            } else if model.isLoading {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .accessibilityLabel("\(video.title)，静音视频预览")
        .onAppear { model.start(video) }
        .onDisappear { model.stop(ifPreviewing: video.id) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.start(video)
            } else {
                model.stop(ifPreviewing: video.id)
            }
        }
    }
}

#if canImport(UIKit)
// Kept separate from NativePlayerContainerView so the preview cannot steal the main rendering slot.
private struct MenuPreviewPlayerSurface: UIViewRepresentable {
    let player: AVPlayer?

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.backgroundColor = .black
        // VIDEO-MENU-PREVIEW-V3: Aspect-fill video must not paint outside the UIView bounds.
        view.clipsToBounds = true
        view.playerLayer.masksToBounds = true
        view.playerLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        CATransaction.commit()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PlayerView, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }

    static func dismantleUIView(_ view: PlayerView, coordinator: ()) {
        view.playerLayer.player = nil
    }
}
#endif
