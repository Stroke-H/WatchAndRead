import SwiftUI
import CoreDesignSystem
#if canImport(UIKit)
import UIKit
#endif

// NOVEL-WAVY-ICON-V1: Preview a uniform underline rather than an audio waveform.
private struct NovelUnderlineStyleIcon: View {
    let style: NovelUnderlineStyle

    var body: some View {
        Group {
            if style == .wavy {
                NovelWavyUnderlineShape()
                    .stroke(style: StrokeStyle(
                        lineWidth: DSTheme.NovelUnderlineIcon.lineWidth,
                        lineCap: .round,
                        lineJoin: .round
                    ))
                    .frame(width: DSTheme.NovelUnderlineIcon.width, height: DSTheme.NovelUnderlineIcon.height)
            } else {
                Image(systemName: style.iconName)
            }
        }
        .accessibilityLabel(style.rawValue)
    }
}

private struct NovelWavyUnderlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let inset = DSTheme.NovelUnderlineIcon.lineWidth / 2
        let startX = rect.minX + inset
        let endX = rect.maxX - inset
        guard endX > startX else { return path }
        let halfWave = DSTheme.NovelUnderlineIcon.wavelength / 2
        var x = startX
        var step = 0
        path.move(to: CGPoint(x: x, y: rect.midY))
        while x < endX {
            let nextX = min(x + halfWave, endX)
            let amplitude = DSTheme.NovelUnderlineIcon.controlAmplitude * (nextX - x) / halfWave
            path.addQuadCurve(
                to: CGPoint(x: nextX, y: rect.midY),
                control: CGPoint(x: (x + nextX) / 2, y: rect.midY + (step.isMultiple(of: 2) ? -amplitude : amplitude))
            )
            x = nextX
            step += 1
        }
        return path
    }
}

// MARK: - 选中文本浮动快捷菜单 (NovelSelectionToolbar)
public struct NovelSelectionToolbar: View {
    @Environment(\.colorScheme) private var colorScheme
    public let selectedText: String
    public let anchorRect: CGRect
    public var onSelectStyle: (NovelUnderlineStyle, String) -> Void
    public var onShare: () -> Void
    public var onCopy: () -> Void
    public var onCorrect: () -> Void
    public var onNote: (() -> Void)? = nil
    public var onRuby: (() -> Void)? = nil
    public var onDismiss: () -> Void
    
    @State private var isUnderlineExpanded: Bool = false
    @State private var selectedColorHex: String = "#00D2C4" // 默认极光青
    @State private var showColorPicker: Bool = false

    private var showsRuby: Bool {
        (1...2).contains(selectedText.trimmingCharacters(in: .whitespacesAndNewlines).count) && onRuby != nil
    }
    private var usesCompactActions: Bool { showsRuby || onNote != nil }
    private var actionFontSize: CGFloat {
        usesCompactActions ? DSTheme.NovelSelectionMenu.compactFontSize : DSTheme.NovelSelectionMenu.fontSize
    }
    private var actionLabelSpacing: CGFloat {
        usesCompactActions ? DSTheme.NovelSelectionMenu.compactLabelSpacing : DSTheme.NovelSelectionMenu.labelSpacing
    }
    private var actionHorizontalInset: CGFloat {
        usesCompactActions ? DSTheme.NovelSelectionMenu.compactButtonHorizontalInset : DSTheme.NovelSelectionMenu.buttonHorizontalInset
    }
    
    public init(
        selectedText: String,
        anchorRect: CGRect,
        onSelectStyle: @escaping (NovelUnderlineStyle, String) -> Void,
        onShare: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onCorrect: @escaping () -> Void,
        onNote: (() -> Void)? = nil,
        onRuby: (() -> Void)? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.selectedText = selectedText
        self.anchorRect = anchorRect
        self.onSelectStyle = onSelectStyle
        self.onShare = onShare
        self.onCopy = onCopy
        self.onCorrect = onCorrect
        self.onNote = onNote
        self.onRuby = onRuby
        self.onDismiss = onDismiss
    }
    
    public var body: some View {
        VStack(spacing: 8) {
            // 色板展开栏 (仅在展开划线菜单且点击了调色盘时显示)
            if isUnderlineExpanded && showColorPicker {
                HStack(spacing: 14) {
                    ForEach(NovelUnderlineColor.presets) { preset in
                        Circle()
                            .fill(preset.color)
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle()
                                    .stroke(DSTheme.NovelTextControls.foreground, lineWidth: selectedColorHex == preset.hex ? 2.5 : 0)
                            )
                            .shadow(color: DSTheme.NovelTextControls.shadow, radius: 3)
                            .onTapGesture {
                                #if canImport(UIKit)
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                #endif
                                selectedColorHex = preset.hex
                            }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(.regularMaterial)
                )
                .shadow(color: DSTheme.NovelTextControls.shadow, radius: 10, y: 4)
                .transition(.scale.combined(with: .opacity))
            }
            
            // 主浮动工具栏胶囊
            Group {
                if !isUnderlineExpanded {
                    // NOVEL-SELECTION-MENU-V2: All actions share the copy action’s clear background.
                    // 1. 默认收拢态：紧凑大方多联键 [划线] [修正] [注音(单字)] [分享] [复制]
                    HStack(spacing: usesCompactActions ? DSTheme.NovelSelectionMenu.compactItemSpacing : DSTheme.NovelSelectionMenu.itemSpacing) {
                        // 划线主入口按钮 (点击展开 5 种样式与配色)
                        Button {
                            #if canImport(UIKit)
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            #endif
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.80)) {
                                isUnderlineExpanded = true
                            }
                        } label: {
                            HStack(spacing: actionLabelSpacing) {
                                Image(systemName: "highlighter")
                                    .font(.system(size: actionFontSize, weight: .bold))
                                Text("划线")
                                    .font(.system(size: actionFontSize, weight: .medium, design: .rounded))
                            }
                            .foregroundStyle(DSTheme.NovelTextControls.foreground)
                            .padding(.horizontal, actionHorizontalInset)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        
                        // 细分隔线
                        Rectangle()
                            .fill(DSTheme.NovelTextControls.separator)
                            .frame(width: 1, height: 16)
                        
                        // 修正按钮 (纠错替换：当前/本章/全文)
                        Button {
                            #if canImport(UIKit)
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            #endif
                            onCorrect()
                        } label: {
                            HStack(spacing: actionLabelSpacing) {
                                Image(systemName: "pencil.line")
                                    .font(.system(size: actionFontSize, weight: .bold))
                                Text("修正")
                                    .font(.system(size: actionFontSize, weight: .medium, design: .rounded))
                            }
                            .foregroundStyle(DSTheme.NovelTextControls.foreground)
                            .padding(.horizontal, actionHorizontalInset)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        
                        if let onNote {
                            Rectangle()
                                .fill(DSTheme.NovelTextControls.separator)
                                .frame(width: DSTheme.NovelBackground.border, height: DSTheme.Spacing.md)
                            Button(action: onNote) {
                                HStack(spacing: actionLabelSpacing) {
                                    Image(systemName: "square.and.pencil")
                                        .font(.system(size: actionFontSize, weight: .bold))
                                    Text("笔记")
                                        .font(.system(size: actionFontSize, weight: .medium, design: .rounded))
                                }
                                .foregroundStyle(DSTheme.NovelTextControls.foreground)
                                .padding(.horizontal, actionHorizontalInset)
                                .padding(.vertical, DSTheme.Spacing.sm)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        // 注音按钮 (选中 1～2 个字且提供 onRuby 时出现)
                        if showsRuby, let onRuby = onRuby {
                            Rectangle()
                                .fill(DSTheme.NovelTextControls.separator)
                                .frame(width: 1, height: 16)
                            
                            Button {
                                #if canImport(UIKit)
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                #endif
                                onRuby()
                            } label: {
                                HStack(spacing: actionLabelSpacing) {
                                    Image(systemName: "textformat.abc")
                                        .font(.system(size: actionFontSize, weight: .bold))
                                    Text("注音")
                                        .font(.system(size: actionFontSize, weight: .medium, design: .rounded))
                                }
                                .foregroundStyle(DSTheme.NovelTextControls.foreground)
                                .padding(.horizontal, actionHorizontalInset)
                                .padding(.vertical, 7)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        
                        // 细分隔线
                        Rectangle()
                            .fill(DSTheme.NovelTextControls.separator)
                            .frame(width: 1, height: 16)
                        
                        // 分享按钮
                        Button {
                            #if canImport(UIKit)
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            #endif
                            onShare()
                        } label: {
                            HStack(spacing: actionLabelSpacing) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: actionFontSize, weight: .bold))
                                Text("分享")
                                    .font(.system(size: actionFontSize, weight: .medium, design: .rounded))
                            }
                            .foregroundStyle(DSTheme.NovelTextControls.foreground)
                            .padding(.horizontal, actionHorizontalInset)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        
                        // 细分隔线
                        Rectangle()
                            .fill(DSTheme.NovelTextControls.separator)
                            .frame(width: 1, height: 16)
                        
                        // 复制按钮
                        Button {
                            #if canImport(UIKit)
                            UIPasteboard.general.string = selectedText
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            #endif
                            onCopy()
                        } label: {
                            HStack(spacing: actionLabelSpacing) {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: actionFontSize, weight: .bold))
                                Text("复制")
                                    .font(.system(size: actionFontSize, weight: .medium, design: .rounded))
                            }
                            .foregroundStyle(DSTheme.NovelTextControls.foreground)
                            .padding(.horizontal, usesCompactActions ? DSTheme.NovelSelectionMenu.compactHorizontalInset : DSTheme.NovelSelectionMenu.horizontalInset)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, usesCompactActions ? DSTheme.NovelSelectionMenu.compactHorizontalInset : DSTheme.NovelSelectionMenu.horizontalInset)
                    .padding(.vertical, 5)
                    // NOVEL-SELECTION-MENU-V1: Labels retain their intrinsic single-line width.
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: true)
                } else {
                    // 2. 展开态：返回键 + 5种划线样式 + 调色盘
                    HStack(spacing: 10) {
                        // 返回收起按钮
                        Button {
                            #if canImport(UIKit)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.80)) {
                                isUnderlineExpanded = false
                                showColorPicker = false
                            }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(DSTheme.NovelTextControls.foreground.opacity(0.85))
                                .frame(width: 30, height: 36)
                        }
                        .buttonStyle(.plain)
                        
                        Rectangle()
                            .fill(DSTheme.NovelTextControls.separator)
                            .frame(width: 1, height: 20)
                        
                        // 5 种划线样式选择 (单线、双线、虚线、波浪线、背景色)
                        ForEach(NovelUnderlineStyle.allCases, id: \.self) { style in
                            Button {
                                #if canImport(UIKit)
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                #endif
                                onSelectStyle(style, selectedColorHex)
                            } label: {
                                VStack(spacing: 3) {
                                    NovelUnderlineStyleIcon(style: style)
                                        .font(.system(size: 13, weight: .bold))
                                    Text(style.rawValue)
                                        .font(.system(size: 10, weight: .medium, design: .rounded))
                                }
                                .foregroundStyle(DSTheme.NovelTextControls.foreground)
                                .frame(width: 36, height: 36)
                                .background(DSTheme.NovelTextControls.buttonFill)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        
                        // 选色调色板触发圆点
                        Button {
                            #if canImport(UIKit)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.75)) {
                                showColorPicker.toggle()
                            }
                        } label: {
                            Circle()
                                .fill(Color(hex: selectedColorHex))
                                .frame(width: 22, height: 22)
                                .overlay(Circle().stroke(DSTheme.NovelTextControls.foreground, lineWidth: 1.5))
                                .padding(.horizontal, 2)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                }
            }
            .background(
                Capsule()
                    .fill(.regularMaterial)
            )
            .overlay(
                Capsule()
                    .stroke(DSTheme.NovelTextControls.border, lineWidth: 1)
            )
            .shadow(color: DSTheme.NovelTextControls.shadow, radius: 16, x: 0, y: 6)
            .animation(.spring(response: 0.32, dampingFraction: 0.82), value: isUnderlineExpanded)
        }
    }
}

// MARK: - 点击已有划线的弹出管理浮层 (NovelUnderlineDetailPopover)
public struct NovelUnderlineDetailPopover: View {
    @Environment(\.colorScheme) private var colorScheme
    public let underline: NovelUnderline
    public var onUpdateStyle: (NovelUnderlineStyle) -> Void
    public var onUpdateColor: (String) -> Void
    public var onShare: () -> Void
    public var onDelete: () -> Void
    public var onDismiss: () -> Void
    
    public init(
        underline: NovelUnderline,
        onUpdateStyle: @escaping (NovelUnderlineStyle) -> Void,
        onUpdateColor: @escaping (String) -> Void,
        onShare: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.underline = underline
        self.onUpdateStyle = onUpdateStyle
        self.onUpdateColor = onUpdateColor
        self.onShare = onShare
        self.onDelete = onDelete
        self.onDismiss = onDismiss
    }
    
    public var body: some View {
        VStack(spacing: 12) {
            // 样式与颜色切换行
            HStack(spacing: 10) {
                // 样式快捷切换
                ForEach(NovelUnderlineStyle.allCases, id: \.self) { style in
                    Button {
                        #if canImport(UIKit)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        onUpdateStyle(style)
                    } label: {
                        NovelUnderlineStyleIcon(style: style)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(underline.style == style ? Color(hex: underline.colorHex) : DSTheme.NovelTextControls.foreground.opacity(0.7))
                            .frame(width: 30, height: 30)
                            .background(underline.style == style ? DSTheme.NovelTextControls.border : Color.clear)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                
                Divider()
                    .frame(height: 18)
                    .background(DSTheme.NovelTextControls.foreground.opacity(0.2))
                
                // 颜色选择
                ForEach(NovelUnderlineColor.presets) { preset in
                    Circle()
                        .fill(preset.color)
                        .frame(width: 16, height: 16)
                        .overlay(
                            Circle()
                                .stroke(DSTheme.NovelTextControls.foreground, lineWidth: underline.colorHex == preset.hex ? 2 : 0)
                        )
                        .onTapGesture {
                            #if canImport(UIKit)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            onUpdateColor(preset.hex)
                        }
                }
            }
            
            // 操作功能行：分享、删除
            HStack(spacing: 16) {
                Button {
                    onShare()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.up")
                        Text("分享卡片")
                    }
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(DSTheme.NovelTextControls.share(colorScheme))
                }
                .buttonStyle(.plain)
                
                Button {
                    #if canImport(UIKit)
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    #endif
                    onDelete()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "trash")
                        Text("删除划线")
                    }
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(DSTheme.NovelTextControls.destructive)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(DSTheme.NovelTextControls.border, lineWidth: 1)
        )
        .shadow(color: DSTheme.NovelTextControls.shadow, radius: 14, y: 5)
    }
}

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

// NOVEL-NOTE-MENU-V1: Note actions are independent of underline style/color controls.
struct NovelNoteDetailPopover: View {
    let annotation: NovelUnderline
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DSTheme.Spacing.sm) {
            HStack {
                Label("笔记", systemImage: "square.and.pencil")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DSTheme.Colors.secondaryText)
                Spacer()
                Button("关闭", action: onDismiss).font(.caption)
            }
            if let note = annotation.note, !note.isEmpty {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(DSTheme.Colors.primaryText)
                    .lineLimit(DSTheme.NovelReadingRecords.notePopoverLineLimit)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer(minLength: DSTheme.Spacing.sm)
                Button("编辑", action: onEdit)
                Button("删除笔记", role: .destructive, action: onDelete)
            }
            .font(.caption.weight(.medium))
            .buttonStyle(.plain)
        }
        .foregroundStyle(DSTheme.Colors.primaryText)
        .padding(DSTheme.Spacing.md)
        .frame(width: DSTheme.NovelReadingRecords.notePopoverWidth)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.card))
    }
}
