import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 全局屏幕旋转与横竖屏调度管理器 (AppOrientationManager)
/// 核心策略：
/// 1. 系统底层 UIWindow 始终锁定竖屏 (.portrait)，保证首页与各 Tab 列表永远处于竖屏坐标系，
///    彻底根除「从横屏返回首页或切画中画时系统黑色 Window 框旋转变形」的过渡残影；
/// 2. 视频播放器（VideoPlayerSheetView）内部通过 `isLandscape` 与 `landscapeAngle` 进行原生级容器 90° 横屏渲染，
///    同时监听设备陀螺仪物理方向（当开启视频旋转监听时支持横屏左右翻转与手动一键横竖屏切换）。
@MainActor
public final class AppOrientationManager: ObservableObject {
    public static let shared = AppOrientationManager()
    
    #if canImport(UIKit)
    /// 系统窗口方向掩码：始终固定为 .portrait，杜绝底层 UIWindow 旋转引发的黑框翻转过渡
    @Published public var supportedOrientations: UIInterfaceOrientationMask = .portrait
    #endif
    
    /// 当前视频播放器是否处于横屏状态
    @Published public var isLandscape: Bool = false
    
    /// 横屏旋转角度（默认 90° 横屏，若设备向另一侧翻转支持 -90°）
    @Published public var landscapeAngle: Double = 90.0
    
    /// 是否处于全局强制竖屏锁定态
    public private(set) var isLockedPortrait: Bool = true
    
    private init() {
        #if canImport(UIKit)
        NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isLockedPortrait else { return }
                let deviceOrientation = UIDevice.current.orientation
                switch deviceOrientation {
                case .landscapeLeft:
                    AdaptiveHighRefreshManager.shared.boost(duration: 0.75)
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                        // UIDeviceOrientation describes the side the device's top points toward;
                        // SwiftUI's positive rotation is clockwise in screen coordinates.
                        // Rotate the fixed portrait window the opposite way to keep content upright.
                        self.landscapeAngle = -90.0
                        self.isLandscape = true
                    }
                case .landscapeRight:
                    AdaptiveHighRefreshManager.shared.boost(duration: 0.75)
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                        self.landscapeAngle = 90.0
                        self.isLandscape = true
                    }
                case .portrait:
                    AdaptiveHighRefreshManager.shared.boost(duration: 0.75)
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                        self.isLandscape = false
                    }
                default:
                    break
                }
            }
        }
        #endif
    }
    
    /// 强制锁定竖屏并重置播放器横屏姿态
    public func lockPortrait() {
        AdaptiveHighRefreshManager.shared.boost(duration: 0.65)
        isLockedPortrait = true
        isLandscape = false
        landscapeAngle = 90.0
        #if canImport(UIKit)
        supportedOrientations = .portrait
        #endif
    }
    
    /// 视频播放器唤起：开放视频内横竖屏切换与重力感应
    public func allowVideoRotations() {
        isLockedPortrait = false
        #if canImport(UIKit)
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        #endif
    }
    
    /// 视频播放器：横竖屏主动一键切换
    public func toggleVideoOrientation() {
        if isLandscape {
            switchToPortrait()
        } else {
            switchToLandscape()
        }
    }
    
    /// 切换为横屏模式
    public func switchToLandscape() {
        isLockedPortrait = false
        AdaptiveHighRefreshManager.shared.boost(duration: 0.75)
        withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
            landscapeAngle = 90.0
            isLandscape = true
        }
    }
    
    /// 切换为竖屏模式
    public func switchToPortrait() {
        isLockedPortrait = false
        AdaptiveHighRefreshManager.shared.boost(duration: 0.75)
        withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
            isLandscape = false
        }
    }
    
    /// 兼容旧调用接口（内部横竖屏状态由显式切换与设备方向控制，不被外部容器几何尺寸覆盖）
    public func updateOrientation(size: CGSize) {}
}
