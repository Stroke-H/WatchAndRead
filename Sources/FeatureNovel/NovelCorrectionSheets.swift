import SwiftUI
import CoreDesignSystem
#if canImport(UIKit)
import UIKit
#endif

// NOVEL-CORRECTION-V2: Centered square editor, isolated from reader gestures and keyboard layout.
public struct NovelCorrectionSheet: View {
    public let originalText: String
    public let chapterTitle: String
    public var onConfirm: (String, NovelCorrectionScope) -> Void
    public var onDismiss: () -> Void

    @State private var replacementText = ""
    @State private var selectedScope: NovelCorrectionScope = .currentSelection

    public init(
        originalText: String,
        chapterTitle: String,
        onConfirm: @escaping (String, NovelCorrectionScope) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.originalText = originalText
        self.chapterTitle = chapterTitle
        self.onConfirm = onConfirm
        self.onDismiss = onDismiss
    }

    public var body: some View {
        NovelCenteredEditWindow(onDismiss: onDismiss) { editor }
    }

    private var editor: some View {
        VStack(spacing: DSTheme.NovelEditWindow.spacing) {
            Picker("修改范围", selection: $selectedScope) {
                Text("选中处").tag(NovelCorrectionScope.currentSelection)
                Text("本章").tag(NovelCorrectionScope.currentChapter)
                Text("全文").tag(NovelCorrectionScope.entireBook)
            }
            .pickerStyle(.segmented)

            ScrollView {
                VStack(alignment: .leading, spacing: DSTheme.NovelEditWindow.spacing) {
                    Text("原文")
                        .font(.system(size: DSTheme.NovelEditWindow.captionFontSize))
                        .foregroundStyle(.secondary)
                    Text(originalText)
                        .font(.system(size: DSTheme.NovelEditWindow.fontSize))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(alignment: .center, spacing: DSTheme.NovelEditWindow.smallSpacing) {
                        TextField("输入修正后的文字", text: $replacementText, axis: .vertical)
                            .lineLimit(1...3)
                            .font(.system(size: DSTheme.NovelEditWindow.fontSize))
                            .accessibilityLabel("输入修正后的文字")
                        if !replacementText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("保存") { onConfirm(replacementText, selectedScope) }
                                .font(.system(size: DSTheme.NovelEditWindow.captionFontSize, weight: .semibold))
                                .fixedSize()
                                .frame(minHeight: DSTheme.NovelEditWindow.actionHeight)
                        }
                    }
                    .padding(.horizontal, DSTheme.NovelEditWindow.fieldInset)
                    .padding(.vertical, DSTheme.NovelEditWindow.smallSpacing)
                    .background(DSTheme.Colors.secondaryBackground, in: RoundedRectangle(cornerRadius: DSTheme.NovelEditWindow.fieldRadius))

                    if selectedScope != .currentSelection {
                        Text(selectedScope == .currentChapter ? "替换本章所有相同内容" : "替换全书所有相同内容")
                            .font(.system(size: DSTheme.NovelEditWindow.captionFontSize))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .padding(DSTheme.NovelEditWindow.contentInset)
    }
}

public struct NovelRubyEditSheet: View {
    public let character: String
    public let existingRuby: String?
    public var onSave: (String) -> Void
    public var onDelete: (() -> Void)?
    public var onDismiss: () -> Void

    @State private var rubyInput: String

    public init(
        character: String,
        existingRuby: String? = nil,
        onSave: @escaping (String) -> Void,
        onDelete: (() -> Void)? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.character = character
        self.existingRuby = existingRuby
        self.onSave = onSave
        self.onDelete = onDelete
        self.onDismiss = onDismiss
        self._rubyInput = State(initialValue: existingRuby ?? NovelCorrectionManager.shared.pinyinSuggestion(for: character))
    }

    private var canDelete: Bool { existingRuby != nil && onDelete != nil }

    public var body: some View {
        NovelCenteredEditWindow(
            preferredSize: CGSize(width: DSTheme.NovelEditWindow.rubyWidth, height: canDelete ? DSTheme.NovelEditWindow.rubyExistingHeight : DSTheme.NovelEditWindow.rubyCompactHeight),
            onDismiss: onDismiss
        ) {
            VStack(spacing: DSTheme.NovelEditWindow.spacing) {
                // NOVEL-RUBY-COMPACT-V1: Character and input share one row.
                HStack(spacing: DSTheme.NovelEditWindow.smallSpacing) {
                    Text(character)
                        .font(.system(size: DSTheme.NovelEditWindow.rubyCharacterFont, design: .serif))
                        .frame(width: DSTheme.NovelEditWindow.rubyCharacterSide * CGFloat(max(character.count, 1)))
                    HStack(spacing: DSTheme.NovelEditWindow.smallSpacing) {
                        TextField(character.count > 1 ? "注音用空格分隔" : "输入注音，如 chán", text: $rubyInput)
                            .font(.system(size: DSTheme.NovelEditWindow.fontSize))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .accessibilityLabel("输入注音")
                        if !rubyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("保存") { onSave(rubyInput.trimmingCharacters(in: .whitespacesAndNewlines)) }
                                .font(.system(size: DSTheme.NovelEditWindow.captionFontSize, weight: .semibold))
                                .fixedSize()
                                .frame(minHeight: DSTheme.NovelEditWindow.rubyActionHeight)
                        }
                    }
                    .padding(.horizontal, DSTheme.NovelEditWindow.fieldInset)
                    .padding(.vertical, DSTheme.NovelEditWindow.rubyFieldVerticalInset)
                    .background(DSTheme.Colors.secondaryBackground, in: RoundedRectangle(cornerRadius: DSTheme.NovelEditWindow.fieldRadius))
                }
                if canDelete {
                    HStack {
                        Spacer()
                        Button("删除注音", role: .destructive) { onDelete?() }
                            .font(.system(size: DSTheme.NovelEditWindow.captionFontSize))
                            .frame(minHeight: DSTheme.NovelEditWindow.rubyActionHeight)
                    }
                }
            }
            .padding(DSTheme.NovelEditWindow.rubyInset)
        }
    }
}

// NOVEL-TEXT-WINDOW-V3: Editors share keyboard avoidance, material and refresh integration with independent sizes.
struct NovelCenteredEditWindow<Content: View>: View {
    var preferredSize = CGSize(width: DSTheme.NovelEditWindow.correctionSide, height: DSTheme.NovelEditWindow.correctionSide)
    let onDismiss: () -> Void
    @ViewBuilder let content: Content
    @State private var keyboardFrame: CGRect = .null
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            let bounds = geometry.frame(in: .global)
            let keyboardOverlap = bounds.intersection(keyboardFrame)
            let availableHeight = keyboardOverlap.isNull ? geometry.size.height : max(keyboardOverlap.minY - bounds.minY, 0)
            let inset = DSTheme.NovelEditWindow.screenInset
            let scale = max(0, min(1, (geometry.size.width - inset * 2) / preferredSize.width, (availableHeight - inset * 2) / preferredSize.height))
            ZStack(alignment: .top) {
                DSTheme.NovelEditWindow.backdrop(colorScheme)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onDismiss)
                    .accessibilityHidden(true)
                content
                    .frame(width: preferredSize.width * scale, height: preferredSize.height * scale)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DSTheme.NovelEditWindow.cornerRadius))
                    .position(x: geometry.size.width / 2, y: availableHeight / 2)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityAction(.escape, onDismiss)
                    .foregroundStyle(.primary)
                    .enableGlobalAdaptiveHighRefresh()
                    .onAppear { AdaptiveHighRefreshManager.shared.boost() }
            }
            #if canImport(UIKit)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                keyboardFrame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .null
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardFrame = .null
            }
            #endif
        }
    }

}

// NOVEL-CORRECTION-V2: Dense correction details with explicit dismissal and undo.
public struct NovelCorrectionDetailPopover: View {
    public let correction: NovelTextCorrection
    public var onRevert: () -> Void
    public var onDismiss: () -> Void

    public init(correction: NovelTextCorrection, onRevert: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        self.correction = correction
        self.onRevert = onRevert
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DSTheme.NovelEditWindow.detailSpacing) {
            HStack {
                Text("已修正 · \(correction.scope.shortTitle)")
                    .foregroundStyle(.secondary)
                Spacer(minLength: DSTheme.NovelEditWindow.smallSpacing)
                Button("关闭", action: onDismiss)
            }
            HStack(alignment: .top, spacing: DSTheme.NovelEditWindow.detailSpacing) {
                Text(correction.originalText)
                    .strikethrough()
                    .foregroundStyle(.secondary)
                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)
                Text(correction.replacementText)
                    .fontWeight(.medium)
            }
            .lineLimit(2)
            HStack {
                Spacer()
                Button("撤销修正", role: .destructive, action: onRevert)
            }
        }
        .font(.system(size: DSTheme.NovelEditWindow.captionFontSize))
        .foregroundStyle(.primary)
        .padding(DSTheme.NovelEditWindow.detailInset)
        .frame(width: DSTheme.NovelEditWindow.detailWidth, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DSTheme.NovelEditWindow.detailRadius))
    }
}

// NOVEL-RUBY-TOUCH-V2: Compact, dismissible annotation details rather than a delete editor.
public struct NovelRubyDetailPopover: View {
    public let ruby: NovelRubyAnnotation
    public var onEdit: () -> Void
    public var onDelete: () -> Void
    public var onDismiss: () -> Void

    public init(ruby: NovelRubyAnnotation, onEdit: @escaping () -> Void, onDelete: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        self.ruby = ruby
        self.onEdit = onEdit
        self.onDelete = onDelete
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DSTheme.NovelEditWindow.detailSpacing) {
            HStack {
                Text("\(ruby.character) · \(ruby.rubyText)")
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: DSTheme.NovelEditWindow.smallSpacing)
                Button("关闭", action: onDismiss)
            }
            HStack {
                Button("编辑", action: onEdit)
                Spacer()
                Button("删除注音", role: .destructive, action: onDelete)
            }
        }
        .font(.system(size: DSTheme.NovelEditWindow.captionFontSize))
        .foregroundStyle(.primary)
        .padding(DSTheme.NovelEditWindow.detailInset)
        .frame(width: DSTheme.NovelEditWindow.rubyDetailWidth)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DSTheme.NovelEditWindow.detailRadius))
    }
}
