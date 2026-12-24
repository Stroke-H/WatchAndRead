// APPLE-PLAYER-V1: AVPlayerLayer host, shared player with exclusive active rendering slot.
import SwiftUI
import AVFoundation
import CoreStorage
import CoreDesignSystem
#if canImport(UIKit)
import UIKit
#endif

public enum VideoSurfaceSlot: String, Equatable, Sendable {
    case fullScreen, dockedNovel, dockedComic, floatingPiP
}

#if canImport(UIKit)
@MainActor
final class NativePlayerContainerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private struct WeakBox { weak var view: NativePlayerContainerView? }
    private static var containers: [VideoSurfaceSlot: WeakBox] = [:]
    var slot: VideoSurfaceSlot = .fullScreen
    var gravity: AVLayerVideoGravity = .resizeAspect

    static func syncActiveSlotAttachment() {
        let engine = VideoPlayerEngine.shared
        for (slot, box) in containers {
            box.view?.bind(player: slot == engine.activeSurfaceSlot && box.view?.window != nil ? engine.avPlayer : nil)
        }
    }
    private func bind(player: AVPlayer?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if playerLayer.player !== player { playerLayer.player = player }
        playerLayer.videoGravity = gravity
        CATransaction.commit()
    }
    func register() {
        if let old = Self.containers[slot]?.view, old !== self { old.bind(player: nil) }
        Self.containers[slot] = WeakBox(view: self)
        Self.syncActiveSlotAttachment()
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { register() } else { bind(player: nil) }
    }
    func detach() {
        bind(player: nil)
        if Self.containers[slot]?.view === self { Self.containers.removeValue(forKey: slot) }
        Self.syncActiveSlotAttachment()
    }
}

private struct NativePlayerSurface: UIViewRepresentable {
    let player: AVPlayer?
    let slot: VideoSurfaceSlot
    let activeSlot: VideoSurfaceSlot
    let gravity: AVLayerVideoGravity
    func makeUIView(context: Context) -> NativePlayerContainerView {
        let view = NativePlayerContainerView()
        view.slot = slot; view.gravity = gravity
        view.backgroundColor = .black
        view.clipsToBounds = true
        return view
    }
    func updateUIView(_ view: NativePlayerContainerView, context: Context) {
        view.slot = slot; view.gravity = gravity
        if view.window != nil { view.register() }
    }
    static func dismantleUIView(_ view: NativePlayerContainerView, coordinator: ()) {
        // Rendering hosts never own playback or audio-session teardown.
        view.detach()
    }
}
#endif

public struct VideoSurfaceView: View {
    @Bindable private var engine = VideoPlayerEngine.shared
    public let gravity: AVLayerVideoGravity
    public let isPiPMode: Bool
    public let slot: VideoSurfaceSlot
    public init(player: Any? = nil, gravity: AVLayerVideoGravity = .resizeAspect,
                isPiPMode: Bool = false, slot: VideoSurfaceSlot = .fullScreen) {
        self.gravity = gravity; self.isPiPMode = isPiPMode; self.slot = slot
    }
    public var body: some View {
        ZStack {
            Color.black
            #if canImport(UIKit)
            NativePlayerSurface(player: engine.avPlayer, slot: slot, activeSlot: engine.activeSurfaceSlot,
                                gravity: !isPiPMode && engine.aspectRatio == .fill ? .resizeAspectFill : gravity)
            #endif
            if slot == engine.activeSurfaceSlot && !engine.externalSubtitleText.isEmpty {
                VStack {
                    Spacer()
                    Text(engine.externalSubtitleText)
                        .font(.system(size: DSTheme.NativeVideo.captionFontSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(DSTheme.NativeVideo.captionPadding)
                        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: DSTheme.NativeVideo.captionPadding))
                        .padding(.bottom, DSTheme.NativeVideo.captionBottomInset)
                }
                .allowsHitTesting(false)
            }
        }
        .alert("字幕无法导入", isPresented: Binding(get: { slot == engine.activeSurfaceSlot && engine.subtitleImportError != nil },
                                               set: { if !$0 { engine.subtitleImportError = nil } })) {
            Button("确定", role: .cancel) { engine.subtitleImportError = nil }
        } message: { Text(engine.subtitleImportError ?? "") }
    }
}
