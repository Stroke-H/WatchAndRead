import SwiftUI
import Observation
import CoreDesignSystem

// NOVEL-SELECTION-V1: Synchronous ownership bridges UIKit recognizers and SwiftUI page gestures.
@Observable @MainActor
public final class NovelSelectionSession {
    public private(set) var hasSelection = false
    public private(set) var isDragging = false
    public private(set) var isConsumingTouch = false
    private var blockedUntil: TimeInterval = 0
    private var outerTapBlockedUntil: TimeInterval = 0
    // READER-SWIPE-V1: A pending canvas tap only owns taps, never horizontal pans.
    private var isTrackingCanvasTap = false
    public var ignoresOuterTap: Bool {
        isTrackingCanvasTap || Date.timeIntervalSinceReferenceDate < outerTapBlockedUntil
    }
    public func finishBackgroundTap() {
        isTrackingCanvasTap = false
        isConsumingTouch = false
        blockedUntil = 0
        outerTapBlockedUntil = Date.timeIntervalSinceReferenceDate + DSTheme.NovelSelection.releaseSuppression
    }
    #if canImport(UIKit)
    private weak var canvas: NovelCoreTextPageView.CoreTextCanvasView?
    #endif

    public init() {}
    public var blocksPageTurn: Bool {
        hasSelection || isDragging || isConsumingTouch || Date.timeIntervalSinceReferenceDate < blockedUntil
    }
    public func consumePageInteraction() -> Bool {
        guard blocksPageTurn else { return false }
        if hasSelection && !isDragging { clearSelection() }
        return true
    }
    public func beginDismissalTouch() {
        isConsumingTouch = true
        clearSelection()
    }
    public func endDismissalTouch() {
        isConsumingTouch = false
        suppressRelease()
    }
    // NOVEL-RUBY-TOUCH-V2: Own annotation contacts before parent tap-to-turn can recognize.
    public func beginAnnotationTouch() { isTrackingCanvasTap = true }
    public func endAnnotationTouch() {
        isTrackingCanvasTap = false
        // Prevent a duplicate outer tap without delaying a swipe or disabling the pager.
        outerTapBlockedUntil = Date.timeIntervalSinceReferenceDate + DSTheme.NovelSelection.releaseSuppression
    }
    public func suppressPageInteraction() { suppressRelease() }
    private func suppressRelease() {
        blockedUntil = Date.timeIntervalSinceReferenceDate + DSTheme.NovelSelection.releaseSuppression
    }
    public func clearSelection() {
        #if canImport(UIKit)
        let previous = canvas
        canvas = nil
        previous?.clearSelection()
        previous?.onSelectionCleared?()
        #endif
        hasSelection = false
        suppressRelease()
    }
    #if canImport(UIKit)
    func beginDragging(in view: NovelCoreTextPageView.CoreTextCanvasView) {
        if canvas !== view { clearSelection() }
        canvas = view
        isDragging = true
    }
    func finishDragging(in view: NovelCoreTextPageView.CoreTextCanvasView, hasSelection: Bool) {
        guard canvas === view else { return }
        self.hasSelection = hasSelection
        isDragging = false
        if !hasSelection { canvas = nil }
        suppressRelease()
    }
    #endif
}
#if canImport(UIKit)
import UIKit
import CoreText

// Track coalesced points even before the long press recognizes; returning to the origin is still a drag.
private final class SelectionLongPressGesture: UILongPressGestureRecognizer {
    private(set) var initialLocation: CGPoint?
    private(set) var hasMoved = false
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        initialLocation = touches.first?.location(in: view)
        hasMoved = false
        super.touchesBegan(touches, with: event)
    }
    private func track(_ touches: Set<UITouch>, event: UIEvent) {
        guard let origin = initialLocation else { return }
        for touch in touches {
            for sample in event.coalescedTouches(for: touch) ?? [touch] {
                let point = sample.location(in: view)
                if hypot(point.x - origin.x, point.y - origin.y) > DSTheme.NovelSelection.movementTolerance {
                    hasMoved = true
                }
            }
        }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        track(touches, event: event)
        super.touchesMoved(touches, with: event)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        track(touches, event: event)
        super.touchesEnded(touches, with: event)
    }
}

// Only receives touches while a selection exists; owns the entire handle/dismissal contact.
private final class SelectionContactGesture: UIGestureRecognizer {
    private var point = CGPoint.zero
    override func location(in view: UIView?) -> CGPoint { self.view?.convert(point, to: view) ?? point }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first else { return }
        point = touch.location(in: view)
        state = .began
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        point = touches.first?.location(in: view) ?? point
        state = .changed
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        point = touches.first?.location(in: view) ?? point
        state = .ended
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .cancelled }
}

private final class AnnotationAwareTapGesture: UITapGestureRecognizer {
    var onTouchFinished: (() -> Void)?
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        onTouchFinished?()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        onTouchFinished?()
    }
    override func reset() {
        super.reset()
        onTouchFinished?()
    }
}
#endif

#if canImport(UIKit)
/// 基于 CoreText 原生绘制并支持手指长按拖拽选中与划线渲染的单页正文画布
public struct NovelCoreTextPageView: UIViewRepresentable {
    public let text: String
    public let fontSize: CGFloat
    public let lineSpacing: CGFloat
    public let typographyPreset: NovelTypographyPreset
    public let textColor: Color
    public let printWidth: CGFloat
    public let underlines: [NovelUnderline]
    public let corrections: [NovelTextCorrection]
    public let rubies: [NovelRubyAnnotation]
    public var selectionSession: NovelSelectionSession?
    public var onBackgroundTap: ((CGPoint) -> Void)? = nil
    public var onSelectionCompleted: ((String, NSRange, CGRect) -> Void)? = nil
    public var onSelectionCleared: (() -> Void)? = nil
    public var onSelectionDragStateChanged: ((Bool) -> Void)? = nil
    public var onUnderlineTapped: ((NovelUnderline, CGRect) -> Void)? = nil
    public var onCorrectionTapped: ((NovelTextCorrection, CGRect) -> Void)? = nil
    public var onRubyTapped: ((NovelRubyAnnotation, CGRect) -> Void)? = nil
    
    public init(
        text: String,
        fontSize: CGFloat,
        lineSpacing: CGFloat,
        typographyPreset: NovelTypographyPreset,
        textColor: Color,
        printWidth: CGFloat,
        underlines: [NovelUnderline] = [],
        corrections: [NovelTextCorrection] = [],
        rubies: [NovelRubyAnnotation] = [],
        selectionSession: NovelSelectionSession? = nil,
        onBackgroundTap: ((CGPoint) -> Void)? = nil,
        onSelectionCompleted: ((String, NSRange, CGRect) -> Void)? = nil,
        onSelectionCleared: (() -> Void)? = nil,
        onSelectionDragStateChanged: ((Bool) -> Void)? = nil,
        onUnderlineTapped: ((NovelUnderline, CGRect) -> Void)? = nil,
        onCorrectionTapped: ((NovelTextCorrection, CGRect) -> Void)? = nil,
        onRubyTapped: ((NovelRubyAnnotation, CGRect) -> Void)? = nil
    ) {
        self.text = text
        self.fontSize = fontSize
        self.lineSpacing = lineSpacing
        self.typographyPreset = typographyPreset
        self.textColor = textColor
        self.printWidth = printWidth
        self.underlines = underlines
        self.corrections = corrections
        self.rubies = rubies
        self.selectionSession = selectionSession
        self.onBackgroundTap = onBackgroundTap
        self.onSelectionCompleted = onSelectionCompleted
        self.onSelectionCleared = onSelectionCleared
        self.onSelectionDragStateChanged = onSelectionDragStateChanged
        self.onUnderlineTapped = onUnderlineTapped
        self.onCorrectionTapped = onCorrectionTapped
        self.onRubyTapped = onRubyTapped
    }
    
    public func makeUIView(context: Context) -> CoreTextCanvasView {
        let view = CoreTextCanvasView()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isUserInteractionEnabled = true
        view.clipsToBounds = false
        view.contentMode = .redraw
        view.contentScaleFactor = UIScreen.main.scale
        view.onSelectionCompleted = onSelectionCompleted
        view.onSelectionCleared = onSelectionCleared
        view.onSelectionDragStateChanged = onSelectionDragStateChanged
        view.onUnderlineTapped = onUnderlineTapped
        view.onCorrectionTapped = onCorrectionTapped
        view.onRubyTapped = onRubyTapped
        view.onBackgroundTap = onBackgroundTap
        return view
    }
    
    public func updateUIView(_ uiView: CoreTextCanvasView, context: Context) {
        uiView.onSelectionCompleted = onSelectionCompleted
        uiView.onSelectionCleared = onSelectionCleared
        uiView.onSelectionDragStateChanged = onSelectionDragStateChanged
        uiView.onUnderlineTapped = onUnderlineTapped
        uiView.onCorrectionTapped = onCorrectionTapped
        uiView.onRubyTapped = onRubyTapped
        uiView.onBackgroundTap = onBackgroundTap
        uiView.selectionSession = selectionSession
        uiView.configure(
            text: text,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            typographyPreset: typographyPreset,
            textColor: UIColor(textColor),
            printWidth: floor(printWidth),
            underlines: underlines,
            corrections: corrections,
            rubies: rubies
        )
    }
    
    // MARK: - CoreTextCanvasView
    public final class CoreTextCanvasView: UIView, UIGestureRecognizerDelegate {
        private var text: String = ""
        private var fontSize: CGFloat = 18
        private var lineSpacing: CGFloat = 10
        private var typographyPreset: NovelTypographyPreset = .standard
        private var textColor: UIColor = .black
        private var printWidth: CGFloat = 300
        private var underlines: [NovelUnderline] = []
        private var annotationLineRects: [CGRect] = []
        private var corrections: [NovelTextCorrection] = []
        private var rubies: [NovelRubyAnnotation] = []
        
        // 选中交互状态
        private var dragStartCharIndex: Int? = nil
        private var dragStartLocation: CGPoint? = nil
        private var activeSelectionRange: NSRange? = nil
        private var cachedCTFrame: CTFrame? = nil
        public var selectionSession: NovelSelectionSession?
        private var handleGesture: SelectionContactGesture!
        private enum Handle { case start, end, dismiss }
        private var draggedHandle: Handle?
        private var fixedBoundary = 0
        private var handleTouchOffset = CGPoint.zero
        private var panRestoreGeneration = 0
        
        public var onSelectionCompleted: ((String, NSRange, CGRect) -> Void)?
        public var onSelectionCleared: (() -> Void)?
        public var onSelectionDragStateChanged: ((Bool) -> Void)?
        public var onUnderlineTapped: ((NovelUnderline, CGRect) -> Void)?
        public var onCorrectionTapped: ((NovelTextCorrection, CGRect) -> Void)?
        public var onBackgroundTap: ((CGPoint) -> Void)?
        public var onRubyTapped: ((NovelRubyAnnotation, CGRect) -> Void)?
        
        private var longPressGesture: SelectionLongPressGesture!
        private var tapGesture: UITapGestureRecognizer!
        private var ownsAnnotationTouch = false
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            setupGestures()
        }
        
        required init?(coder: NSCoder) {
            super.init(coder: coder)
            setupGestures()
        }
        
        private func setupGestures() {
            // 长按 0.22 秒触发从长按位置开始选中，并在手指移动时持续跟进
            longPressGesture = SelectionLongPressGesture(target: self, action: #selector(handleLongPress(_:)))
            longPressGesture.minimumPressDuration = 0.22
            longPressGesture.allowableMovement = DSTheme.NovelPageGesture.longPressMovement // Release ordinary swipes before a long press recognizes.
            longPressGesture.delegate = self
            addGestureRecognizer(longPressGesture)
            
            // 点击手势：检测是否点击了划线或用于清空选中态
            let annotationTap = AnnotationAwareTapGesture(target: self, action: #selector(handleTap(_:)))
            annotationTap.onTouchFinished = { [weak self] in
                guard let self, self.ownsAnnotationTouch else { return }
                self.ownsAnnotationTouch = false
                self.selectionSession?.endAnnotationTouch()
            }
            tapGesture = annotationTap
            tapGesture.delegate = self
            tapGesture.require(toFail: longPressGesture)
            addGestureRecognizer(tapGesture)

            // Handles begin on touch-down, with no second long-press delay.
            handleGesture = SelectionContactGesture(target: self, action: #selector(handleSelectionContact(_:)))
            handleGesture.delegate = self
            addGestureRecognizer(handleGesture)
            longPressGesture.require(toFail: handleGesture)
            tapGesture.require(toFail: handleGesture)
        }
        
        private func setParentPanGesturesEnabled(_ enabled: Bool) {
            panRestoreGeneration += 1
            let generation = panRestoreGeneration
            let update = { [weak self] in
                guard let self, self.panRestoreGeneration == generation else { return }
                guard !enabled || (self.activeSelectionRange == nil && self.selectionSession?.blocksPageTurn != true) else { return }
                var responder: UIResponder? = self
                while let current = responder {
                    if let pager = current as? UIPageViewController {
                        for pan in pager.gestureRecognizers where pan is UIPanGestureRecognizer {
                            pan.isEnabled = enabled
                        }
                    }
                    responder = current.next
                }
            }
            if enabled {
                DispatchQueue.main.asyncAfter(deadline: .now() + DSTheme.NovelSelection.releaseSuppression, execute: update)
            } else { update() }
        }

        public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gestureRecognizer === tapGesture, activeSelectionRange == nil {
                ownsAnnotationTouch = true
                selectionSession?.beginAnnotationTouch()
            }
            if gestureRecognizer === handleGesture {
                return (activeSelectionRange?.length ?? 0) > 0
            }
            return true
        }
        
        public func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // 严禁与任何 PanGestureRecognizer 同时识别，避免滑动选择时同时触发外层翻页
            if gestureRecognizer === handleGesture || otherGestureRecognizer === handleGesture || otherGestureRecognizer is UIPanGestureRecognizer {
                return false
            }
            return true
        }
        
        public func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // 外层的所有 UIPanGestureRecognizer (包括 UIPageViewController 卷页手势) 必须等待长按判定失败才能触发
            if gestureRecognizer == longPressGesture && otherGestureRecognizer is UIPanGestureRecognizer {
                return true
            }
            return false
        }
        
        public func clearSelection() {
            dragStartCharIndex = nil
            dragStartLocation = nil
            activeSelectionRange = nil
            setParentPanGesturesEnabled(true)
            setNeedsDisplay()
        }
        
        func configure(
            text: String,
            fontSize: CGFloat,
            lineSpacing: CGFloat,
            typographyPreset: NovelTypographyPreset,
            textColor: UIColor,
            printWidth: CGFloat,
            underlines: [NovelUnderline],
            corrections: [NovelTextCorrection],
            rubies: [NovelRubyAnnotation]
        ) {
            let needRelayout = self.text != text ||
                               abs(self.fontSize - fontSize) > 0.01 ||
                               abs(self.lineSpacing - lineSpacing) > 0.01 ||
                               self.typographyPreset != typographyPreset ||
                               self.textColor != textColor ||
                               abs(self.printWidth - printWidth) > 0.1
            
            let needRedrawUnderlines = self.underlines != underlines ||
                                      self.corrections != corrections ||
                                      self.rubies != rubies
            
            if needRelayout {
                self.text = text
                self.fontSize = fontSize
                self.lineSpacing = lineSpacing
                self.typographyPreset = typographyPreset
                self.textColor = textColor
                self.printWidth = printWidth
                self.underlines = underlines
                self.corrections = corrections
                self.rubies = rubies
                self.cachedCTFrame = nil
                self.clearSelection()
                setNeedsDisplay()
            } else if needRedrawUnderlines {
                self.underlines = underlines
                self.corrections = corrections
                self.rubies = rubies
                setNeedsDisplay()
            }
        }
        
        // MARK: - 绘制入口
        public override func draw(_ rect: CGRect) {
            guard !text.isEmpty, let ctx = UIGraphicsGetCurrentContext() else { return }
            
            let drawWidth = max(floor(printWidth), 60)
            let drawHeight = max(floor(bounds.height), 40)
            let path = CGMutablePath()
            path.addRect(CGRect(x: 0, y: -6, width: drawWidth, height: drawHeight + 6))
            
            let attrString = NovelParserEngine.shared.makePageAttributedString(
                text: text,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                typographyPreset: typographyPreset,
                textColor: textColor
            )
            let framesetter = CTFramesetterCreateWithAttributedString(attrString as CFAttributedString)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attrString.length), path, nil)
            self.cachedCTFrame = frame
            annotationLineRects = rectsForRange(NSRange(location: 0, length: attrString.length), in: frame)
            
            // 1. 绘制底层背景色高光 (Background Underlines)
            drawBackgroundHighlights(in: ctx, frame: frame)
            
            // 3. 绘制手指滑动过程中的实时选中高亮背景 (Active Drag Selection)
            if let activeRange = activeSelectionRange, activeRange.length > 0 {
                drawActiveSelection(in: ctx, frame: frame, range: activeRange)
            }
            
            // 4. 绘制正文文字 (CoreText CTFrameDraw)
            ctx.saveGState()
            ctx.textMatrix = .identity
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1.0, y: -1.0)
            CTFrameDraw(frame, ctx)
            ctx.restoreGState()
            
            // 5. 绘制所有已保存的线条型划线 (单线、双线、虚线、波浪线)
            drawLineUnderlines(in: ctx, frame: frame)
            drawCorrectionMarks(in: ctx, frame: frame)
            
            // 6. 绘制汉字注音 (在字的上方正中央绘制编辑的注音)
            drawRubyAnnotations(in: ctx, frame: frame)
        }
        
        // MARK: - 背景色划线绘制
        private func drawBackgroundHighlights(in ctx: CGContext, frame: CTFrame) {
            for underline in underlines where underline.style == .background && !underline.isNoteAnnotation {
                let rects = rectsForRange(underline.range, in: frame)
                let color = UIColor(Color(hex: underline.colorHex)).withAlphaComponent(0.28)
                ctx.setFillColor(color.cgColor)
                
                for r in rects {
                    let insetRect = r.insetBy(dx: -1.5, dy: 0)
                    let bezier = UIBezierPath(roundedRect: insetRect, cornerRadius: 4)
                    ctx.addPath(bezier.cgPath)
                    ctx.fillPath()
                }
            }
        }
        
        // NOVEL-ANNOTATION-WAVE-V1: Corrections and notes share a wave, with distinct trailing symbols.
        private static let noteMarkSymbol = UIImage(systemName: "bubble.right")
        private static let correctionMarkSymbol = UIImage(systemName: "pencil")

        private func drawCorrectionMarks(in ctx: CGContext, frame: CTFrame) {
            let scheme: ColorScheme = traitCollection.userInterfaceStyle == .dark ? .dark : .light
            let color = UIColor(DSTheme.NovelTextControls.correction(scheme))
            for correction in corrections {
                for range in correction.ranges(in: text) {
                    drawAnnotationMark(in: ctx, rects: rectsForRange(range, in: frame), frame: frame,
                                       color: color, symbol: Self.correctionMarkSymbol)
                }
            }
        }

        // Place the symbol below the text tail, in the actual gap before the next line.
        // This avoids inserting a character, covering following text, or changing pagination.
        private func annotationSymbolRect(for rects: [CGRect], frame: CTFrame) -> CGRect? {
            guard let last = rects.last else { return nil }
            let gap = fontSize * DSTheme.NovelAnnotationMark.gapRatio
            let nextTop = annotationLineRects.filter { $0.minY > last.maxY }.map(\.minY).min() ?? bounds.height
            let side = min(fontSize * DSTheme.NovelAnnotationMark.symbolRatio, nextTop - last.maxY - gap * 2)
            guard side > DSTheme.NovelAnnotationMark.edgeInset else { return nil }
            let rightEdge = min(printWidth, bounds.width) - DSTheme.NovelAnnotationMark.edgeInset
            let x = max(DSTheme.NovelAnnotationMark.edgeInset, min(last.maxX + gap, rightEdge - side))
            return CGRect(x: x, y: last.maxY + gap, width: side, height: side)
        }

        private func drawAnnotationMark(in ctx: CGContext, rects: [CGRect], frame: CTFrame, color: UIColor, symbol: UIImage?) {
            let badge = annotationSymbolRect(for: rects, frame: frame)
            let gap = fontSize * DSTheme.NovelAnnotationMark.gapRatio
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(fontSize * DSTheme.NovelAnnotationMark.strokeRatio)
            ctx.setLineCap(.round)
            ctx.setLineDash(phase: 0, lengths: [])
            for (index, rect) in rects.enumerated() {
                let end = index == rects.count - 1 ? min(rect.maxX, (badge?.minX ?? (rect.maxX + gap)) - gap) : rect.maxX
                let y = rect.maxY + fontSize * DSTheme.NovelAnnotationMark.waveOffsetRatio
                let halfWave = fontSize * DSTheme.NovelAnnotationMark.wavelengthRatio / 2
                var x = rect.minX
                var upward = true
                ctx.beginPath()
                ctx.move(to: CGPoint(x: x, y: y))
                while x < end {
                    let next = min(x + halfWave, end)
                    let amplitude = fontSize * DSTheme.NovelAnnotationMark.amplitudeRatio
                    ctx.addQuadCurve(to: CGPoint(x: next, y: y), control: CGPoint(x: (x + next) / 2, y: y + (upward ? -amplitude : amplitude)))
                    x = next
                    upward.toggle()
                }
                ctx.strokePath()
            }
            if let badge { symbol?.withTintColor(color, renderingMode: .alwaysOriginal).draw(in: badge) }
            ctx.restoreGState()
        }

        private func annotationSymbolHit(at point: CGPoint, rects: [CGRect], frame: CTFrame) -> Bool {
            annotationSymbolRect(for: rects, frame: frame)?
                .insetBy(dx: -DSTheme.NovelAnnotationMark.hitInset, dy: -DSTheme.NovelAnnotationMark.hitInset)
                .contains(point) == true
        }

        private func drawRubyAnnotations(in ctx: CGContext, frame: CTFrame) {
            guard !rubies.isEmpty else { return }
            let nsString = text as NSString
            
            for ruby in rubies {
                let range = ruby.textRange
                guard range.location >= 0, range.length > 0, NSMaxRange(range) <= nsString.length,
                      nsString.substring(with: range) == ruby.character else { continue }
                let tokens = ruby.rubyText.split(whereSeparator: \.isWhitespace).map(String.init)
                var segments: [(String, CGRect)] = []
                if ruby.character.count > 1, tokens.count == ruby.character.count {
                    // RUBY-TWO-CHAR-V1: Anchor each syllable to its character, including line wraps.
                    var offset = range.location
                    for (index, character) in ruby.character.enumerated() {
                        let length = String(character).utf16.count
                        if let rect = rectsForRange(NSRange(location: offset, length: length), in: frame).first {
                            segments.append((tokens[index], rect))
                        }
                        offset += length
                    }
                } else if let rect = rectsForRange(range, in: frame).first {
                    segments.append((ruby.rubyText, rect))
                }

                let rubyFontSize = max(fontSize * 0.48, 8.5)
                let rubyFont = UIFont.systemFont(ofSize: rubyFontSize, weight: .semibold)
                let rubyAttrs: [NSAttributedString.Key: Any] = [
                    .font: rubyFont,
                    .foregroundColor: textColor.withAlphaComponent(0.85)
                ]
                for (annotation, charRect) in segments {
                    let rubyStr = NSAttributedString(string: annotation, attributes: rubyAttrs)
                    let rubySize = rubyStr.size()
                    let rx = charRect.midX - rubySize.width / 2.0
                    let ry = charRect.minY - rubySize.height - 1.5
                    rubyStr.draw(at: CGPoint(x: rx, y: ry))
                }
            }
        }
        
        // MARK: - 实时选中的高亮与水滴拉手
        private func drawActiveSelection(in ctx: CGContext, frame: CTFrame, range: NSRange) {
            let rects = rectsForRange(range, in: frame)
            guard !rects.isEmpty else { return }
            
            // 选区淡蓝/品牌青半透明背景
            let selectionColor = UIColor(red: 0.10, green: 0.58, blue: 0.98, alpha: 0.24)
            ctx.setFillColor(selectionColor.cgColor)
            
            for r in rects {
                let insetRect = r.insetBy(dx: -1.0, dy: 0)
                let bezier = UIBezierPath(roundedRect: insetRect, cornerRadius: 3)
                ctx.addPath(bezier.cgPath)
                ctx.fillPath()
            }
            
            // 选区首尾水滴形指针
            if let firstRect = rects.first, let lastRect = rects.last {
                let pinColor = UIColor(red: 0.05, green: 0.52, blue: 0.98, alpha: 1.0)
                ctx.setFillColor(pinColor.cgColor)
                ctx.setStrokeColor(pinColor.cgColor)
                ctx.setLineWidth(2.0)
                
                // 起点指针 (竖线 + 顶部圆球)
                ctx.move(to: CGPoint(x: firstRect.minX, y: firstRect.minY))
                ctx.addLine(to: CGPoint(x: firstRect.minX, y: firstRect.maxY))
                ctx.strokePath()
                ctx.fillEllipse(in: CGRect(x: firstRect.minX - 4, y: firstRect.minY - 7, width: 8, height: 8))
                
                // 终点指针 (竖线 + 底部圆球)
                ctx.move(to: CGPoint(x: lastRect.maxX, y: lastRect.minY))
                ctx.addLine(to: CGPoint(x: lastRect.maxX, y: lastRect.maxY))
                ctx.strokePath()
                ctx.fillEllipse(in: CGRect(x: lastRect.maxX - 4, y: lastRect.maxY - 1, width: 8, height: 8))
            }
        }
        
        // MARK: - 划线线条绘制 (单线、双线、虚线、波浪线)
        private func drawLineUnderlines(in ctx: CGContext, frame: CTFrame) {
            for underline in underlines where underline.style != .background || underline.isNoteAnnotation {
                let rects = rectsForRange(underline.range, in: frame)
                let strokeColor = UIColor(Color(hex: underline.colorHex))
                if underline.isNoteAnnotation {
                    drawAnnotationMark(in: ctx, rects: rects, frame: frame, color: strokeColor, symbol: Self.noteMarkSymbol)
                    continue
                }
                ctx.setStrokeColor(strokeColor.cgColor)
                
                for r in rects {
                    let x1 = r.minX
                    let x2 = r.maxX
                    // 向下增加间距，使划线位于字下方留有呼吸间隙，不遮挡字底
                    let y = r.maxY + 5.0
                    
                    switch underline.style {
                    case .single:
                        ctx.setLineWidth(2.0)
                        ctx.setLineCap(.round)
                        ctx.setLineDash(phase: 0, lengths: [])
                        ctx.move(to: CGPoint(x: x1, y: y))
                        ctx.addLine(to: CGPoint(x: x2, y: y))
                        ctx.strokePath()
                        
                    case .double:
                        ctx.setLineWidth(1.2)
                        ctx.setLineCap(.round)
                        ctx.setLineDash(phase: 0, lengths: [])
                        // 第一条线
                        ctx.move(to: CGPoint(x: x1, y: y - 1.6))
                        ctx.addLine(to: CGPoint(x: x2, y: y - 1.6))
                        ctx.strokePath()
                        // 第二条线
                        ctx.move(to: CGPoint(x: x1, y: y + 2.0))
                        ctx.addLine(to: CGPoint(x: x2, y: y + 2.0))
                        ctx.strokePath()
                        
                    case .dashed:
                        ctx.setLineWidth(2.0)
                        ctx.setLineCap(.round)
                        let dashes: [CGFloat] = [4.0, 3.5]
                        ctx.setLineDash(phase: 0, lengths: dashes)
                        ctx.move(to: CGPoint(x: x1, y: y))
                        ctx.addLine(to: CGPoint(x: x2, y: y))
                        ctx.strokePath()
                        ctx.setLineDash(phase: 0, lengths: []) // 还原
                        
                    case .wavy:
                        ctx.setLineWidth(1.6)
                        ctx.setLineCap(.round)
                        ctx.setLineDash(phase: 0, lengths: [])
                        let waveLength: CGFloat = 7.0
                        let amplitude: CGFloat = 1.6
                        let waveY = y + 0.5
                        var curX = x1
                        ctx.beginPath()
                        ctx.move(to: CGPoint(x: curX, y: waveY))
                        var step = 0
                        while curX < x2 {
                            let nextX = min(curX + waveLength / 2, x2)
                            let midX = (curX + nextX) / 2
                            let controlY = (step % 2 == 0) ? (waveY - amplitude) : (waveY + amplitude)
                            ctx.addQuadCurve(to: CGPoint(x: nextX, y: waveY), control: CGPoint(x: midX, y: controlY))
                            curX = nextX
                            step += 1
                        }
                        ctx.strokePath()
                        
                    case .background:
                        break
                    }
                }
            }
        }
        
        // MARK: - 坐标与文字几何换算 (CoreText -> UIKit)
        private func characterIndex(at point: CGPoint, frame: CTFrame) -> Int {
            let frameOrigin = CTFrameGetPath(frame).boundingBoxOfPath.origin
            let lines = CTFrameGetLines(frame) as! [CTLine]
            guard !lines.isEmpty else { return 0 }
            
            var origins = [CGPoint](repeating: .zero, count: lines.count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
            
            var targetLineIdx = 0
            var minDistance: CGFloat = .greatestFiniteMagnitude
            
            for i in 0..<lines.count {
                let baselineY = bounds.height - (origins[i].y + frameOrigin.y)
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                var leading: CGFloat = 0
                CTLineGetTypographicBounds(lines[i], &ascent, &descent, &leading)
                
                let lineTop = baselineY - ascent
                let lineBottom = baselineY + descent
                
                if point.y >= lineTop && point.y <= lineBottom {
                    targetLineIdx = i
                    break
                }
                
                let dist = point.y < lineTop ? (lineTop - point.y) : (point.y - lineBottom)
                if dist < minDistance {
                    minDistance = dist
                    targetLineIdx = i
                }
            }
            
            let targetLine = lines[targetLineIdx]
            let originX = origins[targetLineIdx].x + frameOrigin.x
            let relativeX = point.x - originX
            
            let charIndex = CTLineGetStringIndexForPosition(targetLine, CGPoint(x: relativeX, y: 0))
            let lineRange = CTLineGetStringRange(targetLine)
            if charIndex == kCFNotFound {
                return relativeX <= 0 ? lineRange.location : lineRange.location + lineRange.length
            }
            return min(max(charIndex, lineRange.location), lineRange.location + lineRange.length)
        }
        
        private func rectsForRange(_ range: NSRange, in frame: CTFrame) -> [CGRect] {
            // CTFrame line origins are relative to its path. The drawing path starts at y = -6.
            // Omitting that origin shifts both the glow and finger hit-testing upward by 6pt.
            let frameOrigin = CTFrameGetPath(frame).boundingBoxOfPath.origin
            guard range.length > 0 else { return [] }
            let lines = CTFrameGetLines(frame) as! [CTLine]
            guard !lines.isEmpty else { return [] }
            
            var origins = [CGPoint](repeating: .zero, count: lines.count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
            
            var rects: [CGRect] = []
            let rangeEnd = range.location + range.length
            
            for i in 0..<lines.count {
                let line = lines[i]
                let lineRange = CTLineGetStringRange(line)
                let lineEnd = lineRange.location + lineRange.length
                
                let subStart = max(range.location, lineRange.location)
                let subEnd = min(rangeEnd, lineEnd)
                
                if subStart < subEnd {
                    var ascent: CGFloat = 0
                    var descent: CGFloat = 0
                    var leading: CGFloat = 0
                    CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
                    
                    let baselineY = bounds.height - (origins[i].y + frameOrigin.y)
                    let originX = origins[i].x + frameOrigin.x
                    
                    let startOffset = CTLineGetOffsetForStringIndex(line, subStart, nil)
                    let endOffset = CTLineGetOffsetForStringIndex(line, subEnd, nil)
                    
                    let rx = originX + min(startOffset, endOffset)
                    let rw = abs(endOffset - startOffset)
                    
                    // Use the actual glyph path, not guessed font-size offsets or paragraph line height.
                    let glyphBounds = CTLineGetImageBounds(line, nil)
                    let glyphTop = glyphBounds.isEmpty ? ascent : glyphBounds.maxY
                    let glyphBottom = glyphBounds.isEmpty ? -descent : glyphBounds.minY
                    let scale = max(contentScaleFactor, 1)
                    let ry = floor((baselineY - glyphTop) * scale) / scale
                    let rh = ceil((baselineY - glyphBottom) * scale) / scale - ry
                    
                    rects.append(CGRect(x: rx, y: ry, width: max(rw, 4), height: rh))
                }
            }
            return rects
        }
        
        // MARK: - 智能完整句子识别 (长按不拖动或立即松开时选中当前整句)
        private func sentenceRange(containing index: Int, in string: String) -> NSRange {
            let nsString = string as NSString
            guard nsString.length > 0 else { return NSRange(location: 0, length: 0) }
            let safeIndex = min(max(index, 0), nsString.length - 1)
            
            // 句子终结标点符号集
            let endPunctuations = CharacterSet(charactersIn: "。！？!?\n\r")
            
            // 1. 向前寻找句子起点 (前一个句子的结束符之后，或文本开头)
            var sentenceStart = safeIndex
            while sentenceStart > 0 {
                let prevChar = nsString.character(at: sentenceStart - 1)
                if let scalar = UnicodeScalar(prevChar), endPunctuations.contains(scalar) {
                    break
                }
                sentenceStart -= 1
            }
            
            // 跳过开头的空白字符与换行
            while sentenceStart < safeIndex {
                let char = nsString.character(at: sentenceStart)
                if let scalar = UnicodeScalar(char), CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    sentenceStart += 1
                } else {
                    break
                }
            }
            
            // 2. 向后寻找句子终点 (本句的结束符，包含跟随的闭引号”'》）等)
            var sentenceEnd = safeIndex
            while sentenceEnd < nsString.length {
                let char = nsString.character(at: sentenceEnd)
                sentenceEnd += 1
                if let scalar = UnicodeScalar(char), endPunctuations.contains(scalar) {
                    // 如果标点后面紧跟着闭引号或闭括号（如 ！” 或 。”），将其一同包含在句中
                    while sentenceEnd < nsString.length {
                        let nextChar = nsString.character(at: sentenceEnd)
                        let followingQuotes = CharacterSet(charactersIn: "”’\"')）》】")
                        if let nextScalar = UnicodeScalar(nextChar), followingQuotes.contains(nextScalar) {
                            sentenceEnd += 1
                        } else {
                            break
                        }
                    }
                    break
                }
            }
            
            let length = max(sentenceEnd - sentenceStart, 0)
            guard length > 0 else {
                return NSRange(location: safeIndex, length: 1)
            }
            return NSRange(location: sentenceStart, length: length)
        }
        
        // NOVEL-SELECTION-V1: Preserve the whole trajectory, including movement back to the origin.
        @objc private func handleLongPress(_ gesture: SelectionLongPressGesture) {
            guard let frame = cachedCTFrame else { return }
            let location = gesture.location(in: self)
            switch gesture.state {
            case .began:
                selectionSession?.beginDragging(in: self)
                setParentPanGesturesEnabled(false)
                onSelectionDragStateChanged?(true)
                let origin = gesture.initialLocation ?? location
                dragStartCharIndex = characterIndex(at: origin, frame: frame)
                dragStartLocation = origin
                activeSelectionRange = NSRange(location: dragStartCharIndex ?? 0, length: 0)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                setNeedsDisplay()
            case .changed:
                guard let start = dragStartCharIndex else { return }
                let end = characterIndex(at: location, frame: frame)
                activeSelectionRange = NSRange(location: min(start, end), length: abs(end - start))
                setNeedsDisplay()
            case .ended:
                guard let start = dragStartCharIndex else {
                    finishSelection(nil, frame: frame)
                    return
                }
                let end = characterIndex(at: location, frame: frame)
                let range = gesture.hasMoved
                    ? NSRange(location: min(start, end), length: abs(end - start))
                    : sentenceRange(containing: start, in: text)
                finishSelection(range, frame: frame)
            case .cancelled, .failed:
                // A failed short touch must not erase a selection owned by another recognizer.
                if dragStartCharIndex != nil { finishSelection(nil, frame: frame) }
            default: break
            }
        }

        private func finishSelection(_ proposed: NSRange?, frame: CTFrame) {
            let nsText = text as NSString
            var range: NSRange?
            if let proposed, proposed.location >= 0, proposed.length > 0,
               NSMaxRange(proposed) <= nsText.length {
                range = nsText.rangeOfComposedCharacterSequences(for: proposed)
            }
            activeSelectionRange = range
            dragStartCharIndex = nil
            dragStartLocation = nil
            draggedHandle = nil
            // Publish ownership before clearing the drag flag, so there is no page-turn gap.
            selectionSession?.finishDragging(in: self, hasSelection: range != nil)
            if let range {
                let rect = rectsForRange(range, in: frame).reduce(CGRect.null) { $0.union($1) }
                onSelectionCompleted?(nsText.substring(with: range), range, rect)
            } else {
                onSelectionCleared?()
            }
            onSelectionDragStateChanged?(false)
            setParentPanGesturesEnabled(range == nil)
            setNeedsDisplay()
        }

        private func handleHit(at point: CGPoint, frame: CTFrame) -> (Handle, CGPoint)? {
            guard let range = activeSelectionRange, range.length > 0 else { return nil }
            let rects = rectsForRange(range, in: frame)
            guard let first = rects.first, let last = rects.last else { return nil }
            let start = CGPoint(x: first.minX, y: first.minY - 3)
            let end = CGPoint(x: last.maxX, y: last.maxY + 3)
            let startDistance = hypot(point.x - start.x, point.y - start.y)
            let endDistance = hypot(point.x - end.x, point.y - end.y)
            guard min(startDistance, endDistance) <= DSTheme.NovelSelection.handleHitRadius else { return nil }
            return startDistance <= endDistance
                ? (.start, CGPoint(x: first.minX, y: first.midY))
                : (.end, CGPoint(x: last.maxX, y: last.midY))
        }

        @objc private func handleSelectionContact(_ gesture: SelectionContactGesture) {
            guard let frame = cachedCTFrame else { return }
            let point = gesture.location(in: self)
            switch gesture.state {
            case .began:
                guard let range = activeSelectionRange else { return }
                if let (handle, anchor) = handleHit(at: point, frame: frame) {
                    draggedHandle = handle
                    fixedBoundary = handle == .start ? NSMaxRange(range) : range.location
                    // Keep the grab offset: touching the handle ball must not jump to the line above/below.
                    handleTouchOffset = CGPoint(x: point.x - anchor.x, y: point.y - anchor.y)
                    selectionSession?.beginDragging(in: self)
                    onSelectionDragStateChanged?(true)
                } else {
                    draggedHandle = .dismiss
                    selectionSession?.beginDismissalTouch()
                    clearSelection()
                    onSelectionCleared?()
                }
                setParentPanGesturesEnabled(false)
            case .changed:
                guard let handle = draggedHandle, handle != .dismiss else { return }
                let target = CGPoint(x: point.x - handleTouchOffset.x, y: point.y - handleTouchOffset.y)
                let index = characterIndex(at: target, frame: frame)
                activeSelectionRange = NSRange(location: min(index, fixedBoundary), length: abs(index - fixedBoundary))
                setNeedsDisplay()
            case .ended, .cancelled:
                if draggedHandle == .dismiss {
                    draggedHandle = nil
                    selectionSession?.endDismissalTouch()
                    setParentPanGesturesEnabled(true)
                } else if draggedHandle != nil {
                    if gesture.state == .ended {
                        let target = CGPoint(x: point.x - handleTouchOffset.x, y: point.y - handleTouchOffset.y)
                        let index = characterIndex(at: target, frame: frame)
                        activeSelectionRange = NSRange(location: min(index, fixedBoundary), length: abs(index - fixedBoundary))
                    }
                    finishSelection(activeSelectionRange, frame: frame)
                }
            default: break
            }
        }

        private func correctionHit(at point: CGPoint, frame: CTFrame) -> (NovelTextCorrection, CGRect)? {
            for correction in corrections {
                for range in correction.ranges(in: text) {
                    let rects = rectsForRange(range, in: frame)
                    if rects.contains(where: { $0.insetBy(dx: -DSTheme.NovelAnnotationMark.hitInset, dy: -fontSize * DSTheme.NovelAnnotationMark.waveOffsetRatio).contains(point) }) ||
                        annotationSymbolHit(at: point, rects: rects, frame: frame) {
                        return (correction, rects.reduce(CGRect.null) { $0.union($1) })
                    }
                }
            }
            return nil
        }

        private func rubyHit(at point: CGPoint, frame: CTFrame) -> (NovelRubyAnnotation, CGRect)? {
            let nsText = text as NSString
            for ruby in rubies {
                let range = ruby.textRange
                guard range.location >= 0, range.length > 0, NSMaxRange(range) <= nsText.length,
                      nsText.substring(with: range) == ruby.character else { continue }
                for rect in rectsForRange(range, in: frame) {
                    if CGRect(x: rect.minX - 4, y: rect.minY - 18, width: rect.width + 8, height: rect.height + 22).contains(point) {
                        return (ruby, rect)
                    }
                }
            }
            return nil
        }

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            let point = gesture.location(in: self)
            guard let frame = cachedCTFrame else { return }
            if activeSelectionRange != nil {
                selectionSession?.beginDismissalTouch()
                clearSelection()
                onSelectionCleared?()
                selectionSession?.endDismissalTouch()
                return
            }
            
            // 1. 优先检查是否点击了注音或对应汉字 (弹出注音编辑/删除)
            if let (ruby, rect) = rubyHit(at: point, frame: frame) {
                selectionSession?.suppressPageInteraction()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onRubyTapped?(ruby, rect)
                return
            }
            
            // 2. 检查是否点击了已有的划线 (扩展上下命中热区，方便点按)
            let hitAnnotations = underlines.sorted {
                if $0.isNoteAnnotation != $1.isNoteAnnotation { return $0.isNoteAnnotation }
                return $0.createdAt > $1.createdAt
            }
            for underline in hitAnnotations {
                let rects = rectsForRange(underline.range, in: frame)
                if underline.isNoteAnnotation, annotationSymbolHit(at: point, rects: rects, frame: frame) {
                    selectionSession?.suppressPageInteraction()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onUnderlineTapped?(underline, rects.reduce(CGRect.null) { $0.union($1) })
                    return
                }
                for r in rects {
                    let hitRect = CGRect(x: r.minX - 4, y: r.minY, width: r.width + 8, height: r.height + 14)
                    if hitRect.contains(point) {
                        var unionRect = CGRect.null
                        for ur in rects { unionRect = unionRect.union(ur) }
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onUnderlineTapped?(underline, unionRect)
                        return
                    }
                }
            }
            
            // 3. Only actual corrected occurrences are interactive.
            if let (correction, rect) = correctionHit(at: point, frame: frame) {
                selectionSession?.suppressPageInteraction()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onCorrectionTapped?(correction, rect)
                return
            }

            // READER-TEXT-TAP-V3: One dispatcher decides annotation vs. background actions.
            ownsAnnotationTouch = false
            selectionSession?.finishBackgroundTap()
            onBackgroundTap?(convert(point, to: nil))
        }
    }
}
#endif

// MARK: - Color Hex 扩展
private extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}
