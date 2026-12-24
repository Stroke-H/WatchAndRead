import SwiftUI
#if canImport(UIKit)
import UIKit
import QuartzCore
#endif

// MARK: - 全局 ProMotion 自适应高刷引擎 (AdaptiveHighRefreshManager)
/// 核心原理：
/// 1. 在支持 ProMotion (120Hz) 的设备上，通过挂载于 `.common` RunLoop 模式的 `CADisplayLink`
///    动态请求 `CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)`，使 SwiftUI 弹簧动画、
///    Tab 切换、阅读器翻页、视频横竖屏切换、画中画拖拽、列表惯性滚动全程跑满 120Hz；
/// 2. 采用「按需唤醒 + 静止自动休眠」自适应策略：当触摸/手势/过渡动画结束且惯性衰减完成后，
///    自动将 `CADisplayLink.isPaused` 设为 `true`，使屏幕在静止阅读时自然回落至系统自适应低帧率（10Hz~24Hz），兼顾极致丝滑与低功耗。
@MainActor
public final class AdaptiveHighRefreshManager {
    public static let shared = AdaptiveHighRefreshManager()
    
    #if canImport(UIKit)
    private var displayLink: CADisplayLink?
    private var proxy: DisplayLinkTargetProxy?
    #endif
    private var boostDeadline: TimeInterval = 0
    private var activeInteractionTokens: Set<String> = []
    
    /// 当前设备硬件支持的最大刷新率 (ProMotion 设备为 120Hz，标准设备为 60Hz)
    public var maximumDeviceFPS: Int {
        #if canImport(UIKit)
        return max(UIScreen.main.maximumFramesPerSecond, 60)
        #else
        return 60
        #endif
    }
    
    /// 当前是否支持 ProMotion 自适应高刷 (>60Hz)
    public var isProMotionAvailable: Bool {
        maximumDeviceFPS > 60
    }
    
    private init() {
        #if canImport(UIKit)
        setupDisplayLinkIfNeeded()
        setupLifecycleNotifications()
        #endif
    }
    
    /// 触发指定时长的自适应高刷窗口（默认 0.65s，覆盖完整弹簧过渡动画周期）
    public func boost(duration: TimeInterval = 0.65) {
        #if canImport(UIKit)
        setupDisplayLinkIfNeeded()
        let now = CACurrentMediaTime()
        let targetDeadline = now + max(duration, 0.16)
        if targetDeadline > boostDeadline {
            boostDeadline = targetDeadline
        }
        if displayLink?.isPaused == true {
            displayLink?.isPaused = false
        }
        #endif
    }
    
    /// 开始持续交互（如手指按住滑动、拖拽画中画、拖动进度条/亮度/音量、翻页手势）
    public func beginInteraction(_ token: String = "default") {
        #if canImport(UIKit)
        activeInteractionTokens.insert(token)
        boost(duration: 0.5)
        #endif
    }
    
    /// 结束持续交互，并保留一段惯性减速/回弹高刷尾迹（默认 0.85s）
    public func endInteraction(_ token: String = "default", tailDuration: TimeInterval = 0.85) {
        #if canImport(UIKit)
        activeInteractionTokens.remove(token)
        boost(duration: tailDuration)
        #endif
    }
    
    #if canImport(UIKit)
    private func setupDisplayLinkIfNeeded() {
        guard displayLink == nil else { return }
        let targetProxy = DisplayLinkTargetProxy { [weak self] in
            self?.handleDisplayLinkTick()
        }
        self.proxy = targetProxy
        let link = CADisplayLink(target: targetProxy, selector: #selector(DisplayLinkTargetProxy.tick(_:)))
        let maxFPS = Float(max(UIScreen.main.maximumFramesPerSecond, 60))
        if #available(iOS 15.0, *) {
            if maxFPS > 60 {
                link.preferredFrameRateRange = CAFrameRateRange(
                    minimum: 80,
                    maximum: maxFPS,
                    preferred: maxFPS
                )
            } else {
                link.preferredFrameRateRange = CAFrameRateRange(
                    minimum: 60,
                    maximum: 60,
                    preferred: 60
                )
            }
        } else {
            link.preferredFramesPerSecond = Int(maxFPS)
        }
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }
    
    private func handleDisplayLinkTick() {
        guard activeInteractionTokens.isEmpty else { return }
        let now = CACurrentMediaTime()
        if now >= boostDeadline {
            displayLink?.isPaused = true
        }
    }
    
    private func setupLifecycleNotifications() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.activeInteractionTokens.removeAll()
                self?.displayLink?.isPaused = true
            }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.activeInteractionTokens.removeAll()
                self?.displayLink?.isPaused = true
            }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard UIApplication.shared.applicationState == .active else { return }
                    self?.boost(duration: 0.45)
                }
            }
        }
    }
    
    private final class DisplayLinkTargetProxy: NSObject {
        private let onTick: @MainActor () -> Void
        init(onTick: @escaping @MainActor () -> Void) {
            self.onTick = onTick
        }
        @objc @MainActor func tick(_ link: CADisplayLink) {
            onTick()
        }
    }
    #endif
}

// MARK: - 全局零拷贝内存解码图片缓存池 (MediaImageCache)
/// 解决列表滚动、Tab 切换、迷你播放条刷新时在 SwiftUI `body` 内同步调用 `UIImage(data:)` / `UIImage(contentsOfFile:)` 造成的主线程解码掉帧
public final class MediaImageCache: @unchecked Sendable {
    public static let shared = MediaImageCache()
    
    #if canImport(UIKit)
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 180
        c.totalCostLimit = 64 * 1024 * 1024 // 64 MB 缓存上限，系统内存紧张时自动回收
        return c
    }()
    #endif
    
    private init() {}
    
    #if canImport(UIKit)
    /// 根据媒体条目 ID 与封面二进制数据获取已缓存的 UIImage（避免每次视图刷新重复解码 JPEG/PNG）
    public func image(for id: UUID, data: Data?) -> UIImage? {
        guard let data = data, !data.isEmpty else { return nil }
        let key = "\(id.uuidString)_\(data.count)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let decoded = UIImage(data: data) else { return nil }
        cache.setObject(decoded, forKey: key, cost: data.count)
        return decoded
    }
    
    /// 根据本地图片文件 URL 获取已缓存的 UIImage（用于漫画画页与封面秒级复用）
    public func image(forFileURL url: URL) -> UIImage? {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let decoded = UIImage(contentsOfFile: url.path) else { return nil }
        let cost = Int(decoded.size.width * decoded.size.height * decoded.scale * decoded.scale * 4)
        cache.setObject(decoded, forKey: key, cost: max(cost, 1024))
        return decoded
    }
    #endif
}

#if canImport(UIKit)
/// 挂载于根 UIWindow 的全透明零侵入触控嗅探器：
/// 任何手指触摸、列表滑动、拖拽或点击均在第一帧立即唤醒 120Hz 高刷，并在抬手后維持 0.9s 覆盖惯性滚动与弹簧收尾
private final class WindowHighRefreshTouchSniffer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private var activeTouchCount: Int = 0
    private var touchStartLocation: CGPoint?
    private var didDismissMenuForCurrentTouch = false
    
    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        requiresExclusiveTouchType = false
        delegate = self
    }
    
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if activeTouchCount == 0 {
            touchStartLocation = touches.first?.location(in: view)
            didDismissMenuForCurrentTouch = false
        }
        activeTouchCount += touches.count
        Task { @MainActor in
            AdaptiveHighRefreshManager.shared.beginInteraction("global_window_touch")
        }
    }
    
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if !didDismissMenuForCurrentTouch,
           let start = touchStartLocation,
           let touch = touches.first,
           let view {
            let current = touch.location(in: view)
            let delta = CGPoint(x: current.x - start.x, y: current.y - start.y)
            if abs(delta.y) > 12, abs(delta.y) > abs(delta.x) * 1.1 {
                didDismissMenuForCurrentTouch = true
                let win = view as? UIWindow ?? view.window
                ContextMenuStateTracker.shared.dismissMenuForOutsideInteraction(in: win)
            }
        }
        Task { @MainActor in
            AdaptiveHighRefreshManager.shared.beginInteraction("global_window_touch")
        }
    }
    
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        activeTouchCount = max(0, activeTouchCount - touches.count)
        let shouldEnd = (activeTouchCount == 0)
        let win = view as? UIWindow ?? view?.window
        if shouldEnd {
            touchStartLocation = nil
            didDismissMenuForCurrentTouch = false
            state = .failed
            DispatchQueue.main.async {
                ContextMenuStateTracker.shared.markMenuReadyIfPresent(in: win)
            }
        }
        Task { @MainActor in
            if shouldEnd {
                AdaptiveHighRefreshManager.shared.endInteraction("global_window_touch", tailDuration: 0.95)
            } else {
                AdaptiveHighRefreshManager.shared.boost(duration: 0.65)
            }
        }
    }
    
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        activeTouchCount = max(0, activeTouchCount - touches.count)
        let shouldEnd = (activeTouchCount == 0)
        let win = view as? UIWindow ?? view?.window
        if shouldEnd {
            touchStartLocation = nil
            didDismissMenuForCurrentTouch = false
            state = .failed
            DispatchQueue.main.async {
                ContextMenuStateTracker.shared.markMenuReadyIfPresent(in: win)
            }
        }
        Task { @MainActor in
            if shouldEnd {
                AdaptiveHighRefreshManager.shared.endInteraction("global_window_touch", tailDuration: 0.75)
            }
        }
    }
    
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}

private struct HighRefreshWindowInstallerView: UIViewRepresentable {
    func makeUIView(context: Context) -> InstallerAttachmentView {
        let view = InstallerAttachmentView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        return view
    }
    
    func updateUIView(_ uiView: InstallerAttachmentView, context: Context) {
        uiView.installSnifferIfNeeded()
    }
    
    final class InstallerAttachmentView: UIView {
        private static var installedWindows = NSHashTable<UIWindow>.weakObjects()
        
        override func didMoveToWindow() {
            super.didMoveToWindow()
            installSnifferIfNeeded()
        }
        
        func installSnifferIfNeeded() {
            guard let win = window else { return }
            if !Self.installedWindows.contains(win) {
                Self.installedWindows.add(win)
                let sniffer = WindowHighRefreshTouchSniffer()
                win.addGestureRecognizer(sniffer)
            }
            Task { @MainActor in
                AdaptiveHighRefreshManager.shared.boost(duration: 0.75)
            }
        }
    }
}
#endif

// MARK: - 液态玻璃效果 ViewModifier (Liquid Glass)
public struct LiquidGlassModifier: ViewModifier {
    public var cornerRadius: CGFloat
    public var material: Material
    public var borderOpacity: Double
    public var shadowRadius: CGFloat
    
    public init(
        cornerRadius: CGFloat = DSTheme.CornerRadius.card,
        material: Material = .ultraThinMaterial,
        borderOpacity: Double = 0.22,
        shadowRadius: CGFloat = 8
    ) {
        self.cornerRadius = cornerRadius
        self.material = material
        self.borderOpacity = borderOpacity
        self.shadowRadius = shadowRadius
    }
    
    @Environment(\.colorScheme) private var colorScheme
    
    public func body(content: Content) -> some View {
        let isLight = colorScheme == .light
        return content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(material)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        isLight ? Color.primary.opacity(0.12) : Color.white.opacity(borderOpacity),
                                        isLight ? Color.primary.opacity(0.04) : Color.white.opacity(borderOpacity * 0.35),
                                        Color.clear
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.0
                            )
                    }
                    .shadow(color: Color.black.opacity(isLight ? 0.05 : 0.12), radius: shadowRadius, x: 0, y: 4)
            }
    }
}

public struct LiquidGlassBarModifier: ViewModifier {
    public var material: Material
    
    public init(material: Material = .ultraThinMaterial) {
        self.material = material
    }
    
    public func body(content: Content) -> some View {
        content
            .background {
                Rectangle()
                    .fill(material)
                    .overlay(alignment: .bottom) {
                        Divider()
                            .opacity(0.4)
                    }
            }
    }
}

// HOME-GLASS-PRESS-V1: Button/Menu owns its press state; no competing gesture recognizer.
public struct HeaderGlassPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? DSTheme.GlassPress.scale : 1)
            .brightness(configuration.isPressed ? DSTheme.GlassPress.brightness : 0)
            .animation(
                reduceMotion ? nil : .spring(response: DSTheme.GlassPress.response, dampingFraction: DSTheme.GlassPress.damping),
                value: configuration.isPressed
            )
    }
}

// MARK: - View 扩展快捷调用
public extension View {
    // HOME-HEADER-GLASS-V1: Neutral native glass; Button/Menu retains ownership of touches.
    func nativeHeaderControlGlass<S: Shape>(in shape: S) -> some View {
        self.contentShape(.interaction, shape)
            .background {
                Group {
                    if #available(iOS 26.0, macOS 26.0, *) {
                        Color.clear.glassEffect(.regular, in: shape)
                    } else {
                        shape.fill(.ultraThinMaterial)
                    }
                }
                .allowsHitTesting(false)
            }
    }

    // VIDEO-CONTROL-GLASS-V2: The Button owns touches; glass is an untinted, passive background.
    func nativeVideoControlGlass<S: Shape>(in shape: S) -> some View {
        self.contentShape(.interaction, shape)
            .background {
                Group {
                    if #available(iOS 26.0, macOS 26.0, *) {
                        Color.clear.glassEffect(.regular, in: shape)
                    } else {
                        shape.fill(.ultraThinMaterial)
                    }
                }
                .allowsHitTesting(false)
                .environment(\.colorScheme, .dark)
            }
    }

    // NOVEL-SEARCH-GLASS-V1: Apply one native glass surface after the caller fixes its size.
    // No padding, frame or extra highlight layers: the reader keeps its existing geometry.
    @ViewBuilder
    func nativeReaderSearchGlass() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Capsule(style: .continuous))
        } else {
            self.background(.ultraThinMaterial, in: Capsule(style: .continuous))
        }
    }

    /// 启用全局 ProMotion 自适应高刷触控与动画调度器
    func enableGlobalAdaptiveHighRefresh() -> some View {
        #if canImport(UIKit)
        self.background(HighRefreshWindowInstallerView().frame(width: 0, height: 0))
        #else
        self
        #endif
    }
    
    /// 应用液态玻璃容器材质
    func liquidGlass(
        cornerRadius: CGFloat = DSTheme.CornerRadius.card,
        material: Material = .ultraThinMaterial,
        borderOpacity: Double = 0.22,
        shadowRadius: CGFloat = 8
    ) -> some View {
        modifier(LiquidGlassModifier(
            cornerRadius: cornerRadius,
            material: material,
            borderOpacity: borderOpacity,
            shadowRadius: shadowRadius
        ))
    }
    
    /// 应用液态玻璃卡片
    func liquidGlassCard(cornerRadius: CGFloat = DSTheme.CornerRadius.card) -> some View {
        self
            .padding(DSTheme.Spacing.md)
            .liquidGlass(cornerRadius: cornerRadius, material: .ultraThinMaterial)
    }
    
    /// 顶部/底部通栏玻璃效果
    func liquidGlassBar(material: Material = .ultraThinMaterial) -> some View {
        modifier(LiquidGlassBarModifier(material: material))
    }
    
    /// 跨平台沉浸式模态弹窗 (iOS 下使用 fullScreenCover，macOS 下使用 sheet)
    @ViewBuilder
    func immersiveModal<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        #if os(iOS)
        self.fullScreenCover(isPresented: isPresented, content: content)
        #else
        self.sheet(isPresented: isPresented, content: content)
        #endif
    }
}

// IMPORT-DUPLICATE-V1: Native alerts inherit the current sheet/window appearance and refresh installer.
@MainActor
public enum ImportDuplicateConfirmation {
    #if canImport(UIKit)
    private struct Request {
        let fileName: String
        let existingTitle: String
        let continuation: CheckedContinuation<Bool, Never>
    }
    private static var requests: [Request] = []
    private static var isPresenting = false
    #endif

    public static func ask(fileName: String, existingTitle: String) async -> Bool {
        #if canImport(UIKit)
        return await withCheckedContinuation { continuation in
            requests.append(Request(fileName: fileName, existingTitle: existingTitle, continuation: continuation))
            guard !isPresenting else { return }
            isPresenting = true
            Task { await presentRequests() }
        }
        #else
        // Never silently accept a duplicate on platforms without the iOS presenter.
        return false
        #endif
    }

    #if canImport(UIKit)
    private static func presentRequests() async {
        while !requests.isEmpty {
            // Pick the active topmost sheet, after any picker or previous alert finishes dismissal.
            guard let presenter = readyPresenter() else {
                try? await Task.sleep(for: .milliseconds(150))
                continue
            }
            let request = requests.removeFirst()
            let accepted = await withCheckedContinuation { (reply: CheckedContinuation<Bool, Never>) in
                let alert = UIAlertController(
                    title: "发现相似内容",
                    message: "“\(request.fileName)”与已导入的“\(request.existingTitle)”名称相似，是否继续导入？",
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in reply.resume(returning: false) })
                alert.addAction(UIAlertAction(title: "继续导入", style: .default) { _ in reply.resume(returning: true) })
                presenter.present(alert, animated: true)
            }
            request.continuation.resume(returning: accepted)
        }
        isPresenting = false
    }

    private static func readyPresenter() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows).first { $0.isKeyWindow }
        guard var controller = window?.rootViewController else { return nil }
        while let presented = controller.presentedViewController { controller = presented }
        guard !(controller is UIAlertController), !controller.isBeingPresented,
              !controller.isBeingDismissed, controller.transitionCoordinator == nil,
              controller.viewIfLoaded?.window != nil else { return nil }
        return controller
    }
    #endif
}
