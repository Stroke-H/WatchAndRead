import SwiftUI
#if canImport(UIKit)
import UIKit

// MARK: - 视频全屏原生手势控制器 (解耦 SwiftUI 手势冲突，保障单机、双击、长按、滑动 100% 灵敏稳定)
public struct VideoGestureControllerView: UIViewRepresentable {
    public var onSingleTap: () -> Void
    public var onDoubleTap: (CGPoint, CGSize) -> Void
    public var onLongPressChanged: (Bool) -> Void
    public var onPanChanged: (CGPoint, CGPoint, CGSize) -> Void // translation, startLocation, viewSize
    public var onPanEnded: (CGPoint, CGSize) -> Void
    
    public init(
        onSingleTap: @escaping () -> Void,
        onDoubleTap: @escaping (CGPoint, CGSize) -> Void,
        onLongPressChanged: @escaping (Bool) -> Void,
        onPanChanged: @escaping (CGPoint, CGPoint, CGSize) -> Void,
        onPanEnded: @escaping (CGPoint, CGSize) -> Void
    ) {
        self.onSingleTap = onSingleTap
        self.onDoubleTap = onDoubleTap
        self.onLongPressChanged = onLongPressChanged
        self.onPanChanged = onPanChanged
        self.onPanEnded = onPanEnded
    }
    
    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }
    
    public func makeUIView(context: Context) -> UIView {
        let view = TouchForwardingView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = true
        
        // 1. 单击手势 (呼出 / 隐藏控制栏)
        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        
        // 2. 双击手势 (左侧快退 / 中间暂停播放 / 右侧快进)
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        
        // 核心冲突解耦：单击严格等待双击判定失败后触发，防止双击被截断为两次单击
        singleTap.require(toFail: doubleTap)
        
        // 3. 长按手势 (2.0x 倍速播放)
        let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.45
        
        // 4. 滑动手势 (进度、亮度、音量连续调节)
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        
        singleTap.delegate = context.coordinator
        doubleTap.delegate = context.coordinator
        longPress.delegate = context.coordinator
        pan.delegate = context.coordinator
        
        view.addGestureRecognizer(singleTap)
        view.addGestureRecognizer(doubleTap)
        view.addGestureRecognizer(longPress)
        view.addGestureRecognizer(pan)
        
        return view
    }
    
    public func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }
    
    public class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: VideoGestureControllerView
        private var panStartLocation: CGPoint = .zero
        private var isLongPressing: Bool = false
        
        init(parent: VideoGestureControllerView) {
            self.parent = parent
        }
        
        @objc func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
            parent.onSingleTap()
        }
        
        @objc func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let loc = recognizer.location(in: view)
            parent.onDoubleTap(loc, view.bounds.size)
        }
        
        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            switch recognizer.state {
            case .began:
                isLongPressing = true
                parent.onLongPressChanged(true)
            case .ended, .cancelled, .failed:
                if isLongPressing {
                    isLongPressing = false
                    parent.onLongPressChanged(false)
                }
            default:
                break
            }
        }
        
        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard !isLongPressing, let view = recognizer.view else { return }
            let translation = recognizer.translation(in: view)
            let viewSize = view.bounds.size
            
            switch recognizer.state {
            case .began:
                panStartLocation = recognizer.location(in: view)
            case .changed:
                parent.onPanChanged(translation, panStartLocation, viewSize)
            case .ended, .cancelled, .failed:
                parent.onPanEnded(translation, viewSize)
            default:
                break
            }
        }
        
        public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            return false
        }
    }
}

// 辅助透明响应视图
private final class TouchForwardingView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
#endif
