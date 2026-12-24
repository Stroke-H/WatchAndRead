import SwiftUI
import Observation
import CoreDesignSystem
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 实体书签丝带造型 (下凹 V 槽剪裁)
public struct NovelRibbonTailShape: Shape {
    public var notchDepth: CGFloat = 6
    public init(notchDepth: CGFloat = 6) {
        self.notchDepth = notchDepth
    }
    public func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - notchDepth))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// Keep per-frame pull motion out of the large reader's observation dependencies.
@Observable @MainActor
final class NovelBookmarkPullState {
    var distance: CGFloat = 0
    var isEligible = false
    var isRemoving = false
    var hasFiredHaptic = false
}

struct NovelBookmarkPullOffset: ViewModifier {
    let state: NovelBookmarkPullState
    let topInset: CGFloat
    
    private var isCommitted: Bool {
        state.distance >= DSTheme.NovelReadingRecords.bookmarkPullDistance
    }
    private var progress: CGFloat {
        min(state.distance / DSTheme.NovelReadingRecords.bookmarkPullDistance, 1.0)
    }

    func body(content: Content) -> some View {
        content
            // READER-PULL-STATIONARY-V1: Only feedback animates; the reading page stays fixed.
            .overlay(alignment: .top) {
                if state.isEligible, state.distance >= DSTheme.NovelPageGesture.swipeRecognitionDistance {
                    VStack(spacing: 6) {
                        HStack(spacing: 7) {
                            Image(systemName: isCommitted
                                  ? (state.isRemoving ? "bookmark.slash.fill" : "bookmark.fill")
                                  : "arrow.down")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(isCommitted ? (state.isRemoving ? Color.red : DSTheme.Colors.novelAccent) : DSTheme.Colors.secondaryText)
                                .rotationEffect(.degrees(isCommitted ? 180 : 0))
                                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isCommitted)
                            
                            Text(isCommitted
                                 ? (state.isRemoving ? "松开即可删除书签" : "松开即可添加书签")
                                 : (state.isRemoving ? "继续下拉删除书签" : "继续下拉添加书签"))
                                .font(.system(size: 13, weight: isCommitted ? .semibold : .medium, design: .rounded))
                                .foregroundStyle(isCommitted ? (state.isRemoving ? Color.red : DSTheme.Colors.novelAccent) : DSTheme.Colors.secondaryText)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            Capsule()
                                .fill(.ultraThinMaterial)
                                .shadow(color: Color.black.opacity(0.09), radius: 10, x: 0, y: 3)
                        )
                        .overlay(
                            Capsule()
                                .stroke(isCommitted
                                        ? (state.isRemoving ? Color.red.opacity(0.4) : DSTheme.Colors.novelAccent.opacity(0.45))
                                        : Color.white.opacity(0.2),
                                        lineWidth: 0.8)
                        )
                        .scaleEffect(isCommitted ? 1.05 : 0.95 + progress * 0.05)
                        .animation(.spring(response: 0.28, dampingFraction: 0.75), value: isCommitted)
                    }
                    .padding(.top, topInset + DSTheme.Spacing.xs)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topTrailing) {
                // 下拉时从屏幕顶端滑落的仿真丝带书签
                if state.isEligible && state.distance > 8 {
                    let ribbonLength = min(
                        state.distance * DSTheme.NovelReadingRecords.bookmarkPullResistance + DSTheme.NovelReadingRecords.ribbonMinimumLength,
                        DSTheme.NovelReadingRecords.ribbonMaximumLength
                    )
                    NovelRibbonTailShape(notchDepth: 6)
                        .fill(
                            LinearGradient(
                                colors: state.isRemoving
                                    ? [Color.red.opacity(0.7), Color.red.opacity(0.92)]
                                    : [DSTheme.Colors.novelAccent.opacity(0.85), DSTheme.Colors.novelAccent],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 16, height: ribbonLength)
                        .overlay(
                            VStack {
                                Spacer()
                                Image(systemName: state.isRemoving ? "xmark" : (isCommitted ? "checkmark" : "bookmark.fill"))
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.bottom, 7)
                            }
                        )
                        .shadow(color: Color.black.opacity(0.2), radius: 4, x: 0, y: 3)
                        .padding(.trailing, DSTheme.NovelReadingRecords.bookmarkMarkerTrailing)
                        .allowsHitTesting(false)
                }
            }
    }
}

struct NovelReaderBookmarkPreference: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

// MARK: - 书页顶部精致实体绸带角标
struct NovelReaderBookmarkMarker: View {
    @Environment(\.phoneLayout) private var phoneLayout
    var body: some View {
        GeometryReader { geometry in
            let frame = geometry.frame(in: .global)
            ZStack(alignment: .top) {
                NovelRibbonTailShape(notchDepth: 6)
                    .fill(
                        LinearGradient(
                            colors: [
                                DSTheme.Colors.novelAccent,
                                DSTheme.Colors.novelAccent.opacity(0.88)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: DSTheme.NovelReadingRecords.bookmarkMarkerWidth,
                           height: DSTheme.NovelReadingRecords.bookmarkMarkerHeight)
                    .overlay(
                        VStack(spacing: 0) {
                            Spacer()
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.bottom, 7)
                        }
                    )
                    .overlay(
                        NovelRibbonTailShape(notchDepth: 6)
                            .stroke(Color.white.opacity(0.25), lineWidth: 0.6)
                    )
                    .shadow(color: Color.black.opacity(0.22), radius: 3.5, x: 0, y: 2)
            }
            .position(
                x: geometry.size.width - DSTheme.NovelReadingRecords.bookmarkMarkerTrailing - DSTheme.NovelReadingRecords.bookmarkMarkerWidth / 2,
                y: max(frame.minY, 0) + DSTheme.NovelReadingRecords.bookmarkMarkerHeight / 2
            )
            .accessibilityLabel("当前位置有书签")
        }
        .ignoresSafeArea(.container, edges: .top)
        .allowsHitTesting(false)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - 超轻拟态液态玻璃书签反馈浮层 Toast
public struct NovelBookmarkToastView: View {
    public let message: String
    public init(message: String) {
        self.message = message
    }
    private var isRemoving: Bool { message.contains("删除") || message.contains("移除") }
    
    public var body: some View {
        HStack(spacing: 11) {
            ZStack {
                Circle()
                    .fill(
                        isRemoving
                            ? LinearGradient(colors: [Color.red.opacity(0.85), Color.red], startPoint: .top, endPoint: .bottom)
                            : LinearGradient(colors: [DSTheme.Colors.novelAccent, DSTheme.Colors.novelAccent.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                    )
                    .frame(width: 28, height: 28)
                    .shadow(color: (isRemoving ? Color.red : DSTheme.Colors.novelAccent).opacity(0.35), radius: 4, x: 0, y: 2)
                
                Image(systemName: isRemoving ? "bookmark.slash.fill" : "bookmark.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(message)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(DSTheme.Colors.primaryText)
                
                Text(isRemoving ? "已从书签列表中移除" : "已记录当前章节与阅读位置")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(DSTheme.Colors.secondaryText)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 16)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
        )
        .overlay(
            Capsule()
                .stroke(Color.white.opacity(0.2), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 16, x: 0, y: 6)
        .transition(.asymmetric(
            insertion: .scale(scale: 0.88).combined(with: .opacity).combined(with: .move(edge: .top)),
            removal: .opacity.combined(with: .scale(scale: 0.95))
        ))
    }
}

// MARK: - 章节列表正序/倒序精致胶囊按钮
public struct NovelChapterSortButton: View {
    @Binding public var isAscending: Bool
    public init(isAscending: Binding<Bool>) {
        self._isAscending = isAscending
    }
    public var body: some View {
        Button {
            #if canImport(UIKit)
            UISelectionFeedbackGenerator().selectionChanged()
            #endif
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                isAscending.toggle()
            }
        } label: {
            Text(isAscending ? "正序" : "倒序")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DSTheme.Colors.primaryText)
                .padding(.horizontal, DSTheme.Spacing.md)
                .frame(minWidth: DSTheme.NovelReadingRecords.sortButtonWidth)
                .frame(height: DSTheme.NovelReadingRecords.sortButtonHeight)
                .nativeHeaderControlGlass(in: Capsule())
        }
        .buttonStyle(HeaderGlassPressButtonStyle())
    }
}

// READER-NAVIGATION-V1: UTF-16 anchors survive font and pagination changes.
struct NovelReadingLocation: Codable, Sendable {
    let chapterIndex: Int
    let pageIndex: Int
    let utf16Offset: Int?
    let pageRangeOffset: Int
    let excerpt: String
}

struct NovelReadingBookmark: Identifiable, Codable, Sendable {
    let id: UUID
    let location: NovelReadingLocation
    let createdAt: Date
}

@MainActor
final class NovelReadingRecordsViewModel: ObservableObject {
    @Published private(set) var bookmarks: [NovelReadingBookmark] = []
    @Published private(set) var underlines: [NovelUnderline] = []
    @Published var errorMessage: String?
    let bookID: UUID

    private var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WatchAndRead/novel_bookmarks/\(bookID.uuidString).json")
    }
    init(bookID: UUID) {
        self.bookID = bookID
        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                bookmarks = try JSONDecoder().decode([NovelReadingBookmark].self, from: Data(contentsOf: fileURL))
            } catch { errorMessage = "书签读取失败，请稍后重试。" }
        }
        refreshNotes()
    }
    func refreshNotes() {
        underlines = NovelUnderlineManager.shared.loadUnderlines(for: bookID).sorted { $0.createdAt > $1.createdAt }
    }
    func hasBookmark(at location: NovelReadingLocation) -> Bool {
        bookmarks.contains {
            guard $0.location.chapterIndex == location.chapterIndex else { return false }
            if let saved = $0.location.utf16Offset, let current = location.utf16Offset { return saved == current }
            return $0.location.pageIndex == location.pageIndex && $0.location.pageRangeOffset == location.pageRangeOffset
        }
    }
    func addBookmark(at location: NovelReadingLocation) {
        guard !hasBookmark(at: location) else { return }
        persist([NovelReadingBookmark(id: UUID(), location: location, createdAt: Date())] + bookmarks)
    }
    func deleteBookmark(_ bookmark: NovelReadingBookmark) {
        deleteBookmarks(ids: [bookmark.id])
    }
    func deleteBookmarks(ids: Set<UUID>) {
        persist(bookmarks.filter { !ids.contains($0.id) })
    }
    private func persist(_ items: [NovelReadingBookmark]) {
        do {
            let data = try JSONEncoder().encode(items)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            bookmarks = items
        } catch { errorMessage = "书签保存失败，请检查设备可用空间后重试。" }
    }
    func saveNote(_ text: String, for underline: NovelUnderline) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty, underline.isStandaloneNote == true {
            NovelUnderlineManager.shared.removeUnderline(id: underline.id, bookID: bookID)
        } else {
            NovelUnderlineManager.shared.updateUnderline(underline.withNote(value.isEmpty ? nil : value))
        }
        refreshNotes()
    }
    func deleteUnderline(_ underline: NovelUnderline) {
        NovelUnderlineManager.shared.removeUnderline(id: underline.id, bookID: bookID)
        refreshNotes()
    }
}

struct NovelChapterDirectorySheet: View {
    let chapters: [NovelChapter]
    let currentChapterIndex: Int
    let currentLocation: NovelReadingLocation
    let isVerticalReading: Bool
    let onSelectLocation: (NovelReadingLocation) -> Void
    let onPreviewContext: (NovelRecordContext) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var model: NovelReadingRecordsViewModel
    @State private var selectedTab: NavigationTab = .chapters
    @State private var isAscending = true
    @State private var editingUnderline: NovelUnderline?

    private enum NavigationTab: String, CaseIterable, Identifiable {
        case chapters = "目录", bookmarks = "书签", notes = "笔记"
        var id: Self { self }
    }
    init(model: NovelReadingRecordsViewModel, chapters: [NovelChapter], currentChapterIndex: Int,
         currentLocation: NovelReadingLocation, isVerticalReading: Bool,
         onSelectLocation: @escaping (NovelReadingLocation) -> Void,
         onPreviewContext: @escaping (NovelRecordContext) -> Void) {
        self.chapters = chapters
        self.currentChapterIndex = currentChapterIndex
        self.currentLocation = currentLocation
        self.isVerticalReading = isVerticalReading
        self.onSelectLocation = onSelectLocation
        self.onPreviewContext = onPreviewContext
        self.model = model
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Group {
                    switch selectedTab {
                    case .chapters:
                        NovelChapterList(chapters: chapters, currentChapterIndex: currentChapterIndex, isAscending: $isAscending) { chapter in
                            select(NovelReadingLocation(chapterIndex: chapter, pageIndex: 0, utf16Offset: 0, pageRangeOffset: 0, excerpt: ""))
                        }
                    case .bookmarks: bookmarkList
                    case .notes: noteList
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(DSTheme.Colors.background)
            // READER-NAVIGATION-LAYOUT-V2: Reserve bottom space so the tabs never cover list rows.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Picker("阅读导航", selection: $selectedTab) {
                    ForEach(NavigationTab.allCases) { tab in Text(tab.rawValue).tag(tab) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, DSTheme.Spacing.md)
                .padding(.top, DSTheme.NovelReadingRecords.tabTopInset)
                .padding(.bottom, DSTheme.NovelReadingRecords.tabBottomInset)
                .background(.regularMaterial)
            }
            .navigationTitle(selectedTab.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if selectedTab == .chapters {
                    if #available(iOS 26.0, macOS 26.0, *) {
                        ToolbarItem(placement: .topBarLeading) {
                            NovelChapterSortButton(isAscending: $isAscending)
                        }
                        .sharedBackgroundVisibility(.hidden)
                    } else {
                        ToolbarItem(placement: .topBarLeading) {
                            NovelChapterSortButton(isAscending: $isAscending)
                        }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear { model.refreshNotes() }
        .overlay {
            if let underline = editingUnderline {
                NovelReadingNoteEditor(underline: underline, onSave: {
                    model.saveNote($0, for: underline)
                }, onDismiss: {
                    editingUnderline = nil
                })
                .id(underline.id)
            }
        }
        .alert("阅读记录提示", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("确定", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }

    private var bookmarkList: some View {
        Group {
            if model.bookmarks.isEmpty {
                emptyState(icon: "bookmark", title: "暂无书签", subtitle: "在阅读页下滑，收藏阅读位置。")
            } else {
                List {
                    Section("书签 · \(model.bookmarks.count)") {
                        ForEach(model.bookmarks) { bookmark in
                            Button {
                                openContext(at: bookmark.location, title: "书签", note: nil, date: bookmark.createdAt, underline: nil)
                            } label: {
                                recordLabel(title: chapterTitle(bookmark.location.chapterIndex),
                                            excerpt: bookmark.location.excerpt, date: bookmark.createdAt,
                                            icon: "bookmark.fill")
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("删除书签", role: .destructive) { model.deleteBookmark(bookmark) }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private var noteList: some View {
        Group {
            if model.underlines.isEmpty {
                emptyState(icon: "square.and.pencil", title: "暂无笔记", subtitle: "选中正文后点击「笔记」，记录阅读想法。")
            } else {
                List(model.underlines) { underline in
                    VStack(alignment: .leading, spacing: DSTheme.Spacing.sm) {
                        Button {
                            openContext(at: NovelReadingLocation(chapterIndex: underline.chapterIndex, pageIndex: underline.pageIndex,
                                                                 utf16Offset: underline.chapterOffset, pageRangeOffset: underline.pageRangeLocation,
                                                                 excerpt: underline.selectedText),
                                        title: "笔记", note: underline.note, date: underline.createdAt, underline: underline)
                        } label: {
                            VStack(alignment: .leading, spacing: DSTheme.Spacing.sm) {
                                recordLabel(title: chapterTitle(underline.chapterIndex), excerpt: underline.selectedText,
                                            date: underline.createdAt, icon: "text.quote")
                                if let note = underline.note, !note.isEmpty {
                                    Text(note).font(.body).foregroundStyle(DSTheme.Colors.primaryText)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        HStack {
                            Spacer()
                            Button(underline.note?.isEmpty == false ? "编辑笔记" : "添加笔记") { editingUnderline = underline }
                                .font(.subheadline)
                        }
                    }
                    .padding(.vertical, DSTheme.Spacing.xs)
                    .swipeActions {
                        Button("删除划线与笔记", role: .destructive) { model.deleteUnderline(underline) }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func emptyState(icon: String, title: String, subtitle: String) -> some View {
        GeometryReader { proxy in
            ScrollView {
                GlassEmptyStateView(iconName: icon, title: title, subtitle: subtitle)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: proxy.size.height)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func recordLabel(title: String, excerpt: String, date: Date, icon: String) -> some View {
        VStack(alignment: .leading, spacing: DSTheme.Spacing.sm) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DSTheme.Colors.novelAccent)
                .lineLimit(1)
            if !excerpt.isEmpty {
                Text(excerpt).font(.body).foregroundStyle(DSTheme.Colors.primaryText).lineLimit(3)
            }
            Text(date, format: .dateTime.year().month().day().hour().minute())
                .font(.caption).foregroundStyle(DSTheme.Colors.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
    private func chapterTitle(_ index: Int) -> String {
        chapters.indices.contains(index) ? chapters[index].title : "原章节已不可用"
    }
    private func openContext(at location: NovelReadingLocation, title: String, note: String?, date: Date?, underline: NovelUnderline?) {
        guard chapters.indices.contains(location.chapterIndex) else {
            model.errorMessage = "原章节已变化，无法阅览这条记录。"
            return
        }
        onPreviewContext(NovelRecordContext(chapter: chapters[location.chapterIndex], location: location, title: title, note: note, date: date, underline: underline))
        dismiss()
    }

    private func select(_ location: NovelReadingLocation) {
        guard chapters.indices.contains(location.chapterIndex) else {
            model.errorMessage = "原章节已变化，暂时无法跳转到这条记录。"
            return
        }
        onSelectLocation(location)
        dismiss()
    }
}

// NOVEL-NOTE-COMPACT-V2: Match the correction window for both adding and editing notes.
struct NovelReadingNoteEditor: View {
    let underline: NovelUnderline
    let onSave: (String) -> Void
    let onDismiss: () -> Void
    @State private var text: String

    init(underline: NovelUnderline, onSave: @escaping (String) -> Void, onDismiss: @escaping () -> Void) {
        self.underline = underline
        self.onSave = onSave
        self.onDismiss = onDismiss
        _text = State(initialValue: underline.note ?? "")
    }

    private var canSave: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            != (underline.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NovelCenteredEditWindow(onDismiss: onDismiss) {
            VStack(alignment: .leading, spacing: DSTheme.NovelEditWindow.spacing) {
                HStack {
                    Text("笔记").font(.system(size: DSTheme.NovelEditWindow.fontSize, weight: .semibold))
                    Spacer()
                    Button("取消", action: onDismiss)
                        .font(.system(size: DSTheme.NovelEditWindow.captionFontSize))
                }
                Text(underline.selectedText)
                    .font(.system(size: DSTheme.NovelEditWindow.fontSize))
                    .foregroundStyle(.secondary)
                    .lineLimit(DSTheme.NovelEditWindow.noteQuoteLineLimit)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ScrollView {
                    HStack(alignment: .bottom, spacing: DSTheme.NovelEditWindow.smallSpacing) {
                        TextField("写下你的想法", text: $text, axis: .vertical)
                            .lineLimit(DSTheme.NovelEditWindow.noteInputLineRange)
                            .font(.system(size: DSTheme.NovelEditWindow.fontSize))
                            .accessibilityLabel("笔记内容")
                        if canSave {
                            Button("保存") {
                                onSave(text)
                                onDismiss()
                            }
                            .font(.system(size: DSTheme.NovelEditWindow.captionFontSize, weight: .semibold))
                            .fixedSize()
                            .frame(minHeight: DSTheme.NovelEditWindow.actionHeight)
                        }
                    }
                    .padding(.horizontal, DSTheme.NovelEditWindow.fieldInset)
                    .padding(.vertical, DSTheme.NovelEditWindow.smallSpacing)
                    .background(DSTheme.Colors.secondaryBackground, in: RoundedRectangle(cornerRadius: DSTheme.NovelEditWindow.fieldRadius))
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .padding(DSTheme.NovelEditWindow.contentInset)
        }
    }
}

// READER-RECORD-CONTEXT-V1: Independent document and scroll state; never writes reading progress.
struct NovelRecordContext: Identifiable {
    struct Paragraph: Identifiable {
        let id: Int
        let content: AttributedString
        let isFocal: Bool
    }
    let id = UUID()
    let title: String
    let chapterTitle: String
    let note: String?
    let paragraphs: [Paragraph]
    let targetID: Int
    let location: NovelReadingLocation
    let date: Date?
    let excerpt: String
    let underline: NovelUnderline?

    init(chapter: NovelChapter, location: NovelReadingLocation, title: String, note: String?, date: Date? = nil, underline: NovelUnderline? = nil) {
        self.title = title
        self.chapterTitle = chapter.title
        self.note = note
        self.location = location
        self.date = date
        self.excerpt = location.excerpt
        self.underline = underline
        
        let source = chapter.content as NSString
        var offset = min(max(location.utf16Offset ?? 0, 0), source.length)
        var target = NSRange(location: offset, length: 0)
        if !location.excerpt.isEmpty {
            var cursor = 0
            var nearest: NSRange?
            while cursor < source.length {
                let match = source.range(of: location.excerpt, options: .literal,
                                         range: NSRange(location: cursor, length: source.length - cursor))
                guard match.location != NSNotFound else { break }
                if nearest == nil || abs(match.location - offset) < abs(nearest!.location - offset) { nearest = match }
                cursor = NSMaxRange(match)
            }
            if let nearest { target = nearest; offset = nearest.location }
        }
        // Context is bounded even when an imported chapter contains the entire book.
        let start = max(0, offset - DSTheme.NovelReadingRecords.contextRadius)
        let end = min(source.length, max(NSMaxRange(target), offset) + DSTheme.NovelReadingRecords.contextRadius)
        let windowRange = source.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
        let window = source.substring(with: windowRange)
        var lines: [Paragraph] = []
        var cursor = windowRange.location
        var anchor = 0
        for (index, line) in window.components(separatedBy: "\n").enumerated() {
            let length = (line as NSString).length
            if cursor <= offset { anchor = index }
            var content = AttributedString(line.isEmpty ? " " : line)
            let intersection = NSIntersectionRange(NSRange(location: cursor, length: length), target)
            let isFocal = intersection.length > 0
            if isFocal,
               let local = Range(NSRange(location: intersection.location - cursor, length: intersection.length), in: line) {
                let start = content.characters.index(content.startIndex, offsetBy: line.distance(from: line.startIndex, to: local.lowerBound))
                let end = content.characters.index(start, offsetBy: line[local].count)
                content[start..<end].backgroundColor = DSTheme.Colors.novelAccent.opacity(0.18)
            }
            lines.append(Paragraph(id: index, content: content, isFocal: isFocal))
            cursor += length + 1
        }
        self.paragraphs = lines
        self.targetID = anchor
    }
}

// READER-CONTEXT-POLISH-V2: One reading column, a quiet header, and notes next to their source.
struct NovelRecordContextPage: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("novel_reader_font_size") private var fontSize = 18.0
    let context: NovelRecordContext
    var onJumpToLocation: ((NovelReadingLocation) -> Void)? = nil

    init(context: NovelRecordContext, onJumpToLocation: ((NovelReadingLocation) -> Void)? = nil) {
        self.context = context
        self.onJumpToLocation = onJumpToLocation
    }

    private var noteAnchor: Int {
        context.paragraphs.last(where: \.isFocal)?.id ?? context.targetID
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                chapterHeader
                Divider().overlay(DSTheme.NovelTextControls.separator)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: DSTheme.NovelReadingRecords.previewParagraphSpacing) {
                            ForEach(context.paragraphs) { paragraph in
                                paragraphView(paragraph)
                                    .id(paragraph.id)
                                if paragraph.id == noteAnchor, let note = context.note, !note.isEmpty {
                                    noteView(note)
                                }
                            }
                        }
                        .padding(.horizontal, DSTheme.NovelReadingRecords.previewHorizontalInset)
                        .padding(.vertical, DSTheme.Spacing.lg)
                    }
                    .onAppear {
                        // Position before the first visible frame instead of animating a long scroll past the note.
                        DispatchQueue.main.async {
                            proxy.scrollTo(context.targetID, anchor: .top)
                        }
                    }
                }
            }
            .background(DSTheme.Colors.background.ignoresSafeArea())
            .navigationTitle(context.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel("关闭预览")
                    .tint(DSTheme.Colors.primaryText)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let onJumpToLocation { readingAction(onJumpToLocation) }
            }
        }
        .enableGlobalAdaptiveHighRefresh()
    }

    private var chapterHeader: some View {
        VStack(alignment: .leading, spacing: DSTheme.Spacing.sm) {
            if let date = context.date {
                Text(date, format: .dateTime.year().month().day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(DSTheme.Colors.secondaryText)
            }
            Text(context.chapterTitle)
                .font(.system(.title2, design: .serif, weight: .semibold))
                .foregroundStyle(DSTheme.Colors.primaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DSTheme.NovelReadingRecords.previewHorizontalInset)
        .padding(.top, DSTheme.Spacing.sm)
        .padding(.bottom, DSTheme.Spacing.lg)
    }

    private func paragraphView(_ paragraph: NovelRecordContext.Paragraph) -> some View {
        Text(paragraph.content)
            .font(.system(size: min(max(fontSize, 12), 40), design: .serif))
            .lineSpacing(DSTheme.NovelReadingRecords.contextLineSpacing)
            .foregroundStyle(DSTheme.Colors.primaryText.opacity(paragraph.isFocal ? 1 : DSTheme.NovelReadingRecords.previewContextOpacity))
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            .padding(.vertical, paragraph.isFocal ? DSTheme.Spacing.xs : 0)
            .overlay(alignment: .leading) {
                if paragraph.isFocal {
                    Capsule()
                        .fill(DSTheme.Colors.novelAccent.opacity(DSTheme.NovelReadingRecords.previewRuleOpacity))
                        .frame(width: DSTheme.NovelReadingRecords.previewRuleWidth)
                        .offset(x: -DSTheme.Spacing.sm)
                        .allowsHitTesting(false)
                }
            }
    }

    private func noteView(_ note: String) -> some View {
        VStack(alignment: .leading, spacing: DSTheme.Spacing.sm) {
            Label("笔记", systemImage: "square.and.pencil")
                .font(.caption.weight(.semibold))
                .foregroundStyle(DSTheme.Colors.secondaryText)
            Text(note)
                .font(.body)
                .foregroundStyle(DSTheme.Colors.primaryText)
                .lineSpacing(DSTheme.Spacing.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(DSTheme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.card))
    }

    private func readingAction(_ onJump: @escaping (NovelReadingLocation) -> Void) -> some View {
        HStack(spacing: DSTheme.Spacing.md) {
            Text("上下文预览")
                .font(.caption)
                .foregroundStyle(DSTheme.Colors.secondaryText)
            Spacer(minLength: DSTheme.Spacing.sm)
            Button {
                #if canImport(UIKit)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                #endif
                onJump(context.location)
                dismiss()
            } label: {
                Label("在正文中阅读", systemImage: "book.pages")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(DSTheme.Colors.primaryText)
                    .padding(.horizontal, DSTheme.Spacing.md)
                    .padding(.vertical, DSTheme.Spacing.sm)
                    .nativeHeaderControlGlass(in: Capsule())
            }
            .buttonStyle(HeaderGlassPressButtonStyle())
        }
        .padding(.horizontal, DSTheme.NovelReadingRecords.previewHorizontalInset)
        .padding(.vertical, DSTheme.Spacing.sm)
        .background(.regularMaterial)
    }
}
