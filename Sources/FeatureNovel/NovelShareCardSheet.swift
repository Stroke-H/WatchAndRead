import SwiftUI
import CoreDesignSystem
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 分享卡片主题风格
public enum NovelShareCardTheme: String, CaseIterable, Identifiable {
    case ceramicWhite = "白瓷雅致"
    case amberTwilight = "暮光暖金"
    case inkGreen = "水墨青绿"
    case obsidianDark = "黑曜星夜"
    
    public var id: String { rawValue }
    
    public var backgroundGradient: LinearGradient {
        switch self {
        case .ceramicWhite:
            return LinearGradient(
                colors: [
                    Color(red: 0.99, green: 0.99, blue: 1.00),
                    Color(red: 0.94, green: 0.95, blue: 0.97)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .amberTwilight:
            return LinearGradient(
                colors: [
                    Color(red: 0.98, green: 0.94, blue: 0.88),
                    Color(red: 0.96, green: 0.88, blue: 0.78)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .inkGreen:
            return LinearGradient(
                colors: [
                    Color(red: 0.90, green: 0.95, blue: 0.91),
                    Color(red: 0.82, green: 0.91, blue: 0.84)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .obsidianDark:
            return LinearGradient(
                colors: [
                    Color(red: 0.14, green: 0.15, blue: 0.18),
                    Color(red: 0.07, green: 0.08, blue: 0.10)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
    
    public var textColor: Color {
        switch self {
        case .obsidianDark:
            return Color.white.opacity(0.92)
        default:
            return Color(red: 0.14, green: 0.15, blue: 0.18)
        }
    }
    
    public var secondaryTextColor: Color {
        switch self {
        case .obsidianDark:
            return Color.white.opacity(0.55)
        default:
            return Color(red: 0.45, green: 0.48, blue: 0.54)
        }
    }
    
    public var noteCardBackground: Color {
        switch self {
        case .obsidianDark:
            return Color.white.opacity(0.08)
        default:
            return Color.black.opacity(0.04)
        }
    }
    
    public var borderColor: Color {
        switch self {
        case .obsidianDark:
            return Color.white.opacity(0.12)
        default:
            return Color.black.opacity(0.08)
        }
    }
}

// MARK: - 渲染用的纯分享卡片 View (用于截图与预览)
public struct NovelShareCardCanvasView: View {
    public let chapterTitle: String
    public let quoteText: String
    public let userReflection: String
    public let novelTitle: String
    public let theme: NovelShareCardTheme
    private let reflectionBinding: Binding<String>?
    @State private var isEditingReflection = false
    @FocusState private var reflectionFocused: Bool
    
    public init(
        chapterTitle: String,
        quoteText: String,
        userReflection: String,
        novelTitle: String,
        theme: NovelShareCardTheme,
        reflectionBinding: Binding<String>? = nil
    ) {
        self.chapterTitle = chapterTitle
        self.quoteText = quoteText
        self.userReflection = userReflection
        self.novelTitle = novelTitle
        self.theme = theme
        self.reflectionBinding = reflectionBinding
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 1. 卡片顶部头部：应用极简徽标 + 日期印记
            HStack(alignment: .center) {
                HStack(spacing: 6) {
                    Image(systemName: "book.pages.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color(red: 0.05, green: 0.72, blue: 0.98))
                    Text("Watch & Read")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(theme.textColor)
                }
                
                Spacer()
                
                Text(formattedCurrentDate())
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.secondaryTextColor)
            }
            .padding(.bottom, 16)
            
            // 2. 章节名与精致分割线
            VStack(alignment: .leading, spacing: 6) {
                Text(chapterTitle)
                    .font(.system(size: 13, weight: .semibold, design: .serif))
                    .foregroundStyle(theme.secondaryTextColor)
                    .lineLimit(1)
                
                Rectangle()
                    .fill(theme.borderColor)
                    .frame(height: 1)
            }
            .padding(.bottom, 22)
            
            // 3. 选中金句内容 (Quote)
            VStack(alignment: .leading, spacing: 10) {
                // 开篇引号
                Text("“")
                    .font(.system(size: 32, weight: .bold, design: .serif))
                    .foregroundStyle(Color(red: 0.05, green: 0.72, blue: 0.98).opacity(0.75))
                    .frame(height: 16, alignment: .bottomLeading)
                
                // 正文
                Text(quoteText)
                    .font(.system(size: 16, weight: .regular, design: .serif))
                    .lineSpacing(8)
                    .foregroundStyle(theme.textColor)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                
                // 收篇引号
                HStack {
                    Spacer()
                    Text("”")
                        .font(.system(size: 32, weight: .bold, design: .serif))
                        .foregroundStyle(Color(red: 0.05, green: 0.72, blue: 0.98).opacity(0.75))
                        .frame(height: 16, alignment: .topTrailing)
                }
            }
            .padding(.bottom, userReflection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 16 : 20)
            
            // 4. 自定义感言 (如果用户输入了感言)
            if !userReflection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isEditingReflection {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "quote.bubble.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(red: 0.05, green: 0.72, blue: 0.98))
                        Text("读者感言")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                    
                    if isEditingReflection, let reflectionBinding {
                        TextField("写下感言…", text: reflectionBinding, axis: .vertical)
                            .font(.system(size: DSTheme.NovelShareActions.fontSize, design: .serif))
                            .lineLimit(1...5)
                            .foregroundStyle(theme.textColor)
                            .tint(theme.textColor)
                            .focused($reflectionFocused)
                            .onAppear { reflectionFocused = true }
                            .accessibilityLabel("读者感言")
                    } else {
                        Text("「 \(userReflection) 」")
                            .font(.system(size: 13, weight: .medium, design: .serif))
                            .italic()
                            .lineSpacing(5)
                            .foregroundStyle(theme.textColor.opacity(0.9))
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(theme.noteCardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(theme.borderColor, lineWidth: 0.8)
                )
                .padding(.bottom, 22)
            }
            
            if reflectionBinding != nil {
                HStack {
                    Button {
                        isEditingReflection = true
                        reflectionFocused = true
                    } label: {
                        Label("添加感言", systemImage: "square.and.pencil")
                            .font(.system(size: DSTheme.NovelShareActions.fontSize, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.secondaryTextColor)
                    Spacer()
                }
                .padding(.bottom, DSTheme.Spacing.sm)
            }

            // 5. 末尾来源作品出处与印章
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("节选自作品")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(theme.secondaryTextColor)
                    
                    Text(displayNovelTitle)
                        .font(.system(size: 14, weight: .bold, design: .serif))
                        .foregroundStyle(theme.textColor)
                }
                
                Spacer()
                
                // 典雅书摘微印章
                HStack(spacing: 4) {
                    Image(systemName: "seal.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(red: 0.88, green: 0.20, blue: 0.25))
                    Text("精选书摘")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color(red: 0.88, green: 0.20, blue: 0.25))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color(red: 0.88, green: 0.20, blue: 0.25).opacity(0.12))
                )
                .overlay(
                    Capsule()
                        .stroke(Color(red: 0.88, green: 0.20, blue: 0.25).opacity(0.35), lineWidth: 0.8)
                )
            }
        }
        .padding(26)
        .frame(width: 340)
        .background(theme.backgroundGradient)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(theme.borderColor, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.15), radius: 20, x: 0, y: 8)
        .onChange(of: reflectionFocused) { _, focused in
            if !focused { isEditingReflection = false }
        }
        .toolbar {
            if reflectionBinding != nil {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { reflectionFocused = false }
                }
            }
        }
    }
    
    private var displayNovelTitle: String {
        let title = novelTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.contains("《") && title.contains("》") ? title : "《\(title)》"
    }

    private func formattedCurrentDate() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy.MM.dd"
        return formatter.string(from: Date())
    }
}

// MARK: - 完整分享弹窗交互面板 (NovelShareCardSheet)
public struct NovelShareCardSheet: View {
    public let chapterTitle: String
    public let quoteText: String
    public let novelTitle: String
    public var onShareToPool: ((SharePoolItem) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    
    @AppStorage("novel_share_pool_user_name_v1") private var poolUserName = ""
    @StateObject private var poolPublisher = SharePoolPublishModel()
    @State private var poolRequestID = UUID()
    @State private var userReflection: String = ""
    @State private var currentTheme: NovelShareCardTheme = .ceramicWhite
    @State private var isSaving: Bool = false
    @State private var showSaveSuccessToast: Bool = false
    @State private var toastMessage: String = ""
    @State private var shareSheetItem: ShareItem? = nil
    
    public init(
        chapterTitle: String,
        quoteText: String,
        novelTitle: String,
        initialReflection: String = "",
        onShareToPool: ((SharePoolItem) -> Void)? = nil
    ) {
        self.chapterTitle = chapterTitle
        self.quoteText = quoteText
        self.novelTitle = novelTitle
        self._userReflection = State(initialValue: initialReflection)
        self.onShareToPool = onShareToPool
    }
    
    public var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 24) {
                    // 1. 卡片实时预览区
                    NovelShareCardCanvasView(
                        chapterTitle: chapterTitle,
                        quoteText: quoteText,
                        userReflection: userReflection,
                        novelTitle: novelTitle,
                        theme: currentTheme,
                        reflectionBinding: $userReflection
                    )
                    .padding(.top, 16)
                    
                    // 2. 主题切换选择器
                    HStack(spacing: 12) {
                        ForEach(NovelShareCardTheme.allCases) { theme in
                            Button {
                                #if canImport(UIKit)
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                #endif
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                                    currentTheme = theme
                                }
                            } label: {
                                Text(theme.rawValue)
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule()
                                            .fill(currentTheme == theme ? Color(red: 0.05, green: 0.72, blue: 0.98) : DSTheme.NovelTextControls.buttonFill)
                                    )
                                    .foregroundStyle(currentTheme == theme ? Color.white : Color.primary.opacity(0.7))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    
                    TextField("分享昵称（填写后自动记住）", text: $poolUserName)
                        .textContentType(.nickname)
                        .padding(DSTheme.Spacing.md)
                        .background(DSTheme.NovelTextControls.buttonFill, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.card))
                        .padding(.horizontal, DSTheme.Spacing.md)
                        .disabled(poolPublisher.isPublishing)

                    shareActions
                        .padding(.horizontal, DSTheme.NovelShareActions.inset)
                        .padding(.bottom, DSTheme.NovelShareActions.bottomInset)
                }
            }
            .disabled(poolPublisher.isPublishing)
            .navigationTitle("分享")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .disabled(poolPublisher.isPublishing)
                }
            }
            .onChange(of: userReflection) { _, _ in poolRequestID = UUID() }
            .onChange(of: poolUserName) { _, _ in poolRequestID = UUID() }
            .onChange(of: currentTheme) { _, _ in poolRequestID = UUID() }
            .interactiveDismissDisabled(poolPublisher.isPublishing)
            .alert("投递未完成", isPresented: Binding(
                get: { poolPublisher.errorMessage != nil },
                set: { if !$0 { poolPublisher.errorMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { poolPublisher.errorMessage = nil }
            } message: { Text(poolPublisher.errorMessage ?? "请稍后重试") }
            .overlay(alignment: .top) {
                if showSaveSuccessToast {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.green)
                        Text(toastMessage)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.white)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        Capsule()
                            .fill(Color.black.opacity(0.85))
                    )
                    .shadow(color: Color.black.opacity(0.2), radius: 10, y: 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .padding(.top, 10)
                }
            }
            .sheet(item: $shareSheetItem) { item in
                #if canImport(UIKit)
                ActivityViewWrapper(activityItems: item.items)
                #else
                EmptyView()
                #endif
            }
        }
        .enableGlobalAdaptiveHighRefresh()
        .task { await NovelSharePoolPaperPlaneView.prewarmScene() }
    }

    private var shareActions: some View {
        HStack(spacing: DSTheme.NovelShareActions.gap) {
            // The paper animation still starts only after the server confirms the share.
            Button {
                let item = SharePoolItem(id: poolRequestID,
                    title: novelTitle, quoteText: quoteText, chapterTitle: chapterTitle,
                    userReflection: userReflection, themeName: currentTheme.rawValue)
                Task {
                    if let saved = await poolPublisher.publish(item, name: poolUserName) {
                        dismiss()
                        onShareToPool?(saved)
                    }
                }
            } label: {
                HStack(spacing: DSTheme.NovelShareActions.labelGap) {
                    if poolPublisher.isPublishing { ProgressView().tint(DSTheme.NovelShareActions.poolForeground) }
                    else { Image(systemName: "paperplane.fill") }
                    Text(poolPublisher.isPublishing ? "分享中…" : "分享到荷塘")
                }
                .foregroundStyle(DSTheme.NovelShareActions.poolForeground)
                .frame(maxWidth: .infinity)
                .frame(height: DSTheme.NovelShareActions.height)
                .background(LinearGradient(colors: [DSTheme.NovelShareActions.poolStart, DSTheme.NovelShareActions.poolEnd],
                    startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: DSTheme.NovelShareActions.cornerRadius))
            }

            Button(action: triggerSystemShare) {
                HStack(spacing: DSTheme.NovelShareActions.labelGap) {
                    Image(systemName: "square.and.arrow.up")
                    Text("分享到外部")
                }
                .frame(maxWidth: .infinity)
                .frame(height: DSTheme.NovelShareActions.height)
                .background(DSTheme.Colors.secondaryBackground,
                    in: RoundedRectangle(cornerRadius: DSTheme.NovelShareActions.cornerRadius))
                .overlay(RoundedRectangle(cornerRadius: DSTheme.NovelShareActions.cornerRadius)
                    .strokeBorder(DSTheme.NovelTextControls.border, lineWidth: DSTheme.NovelShareActions.borderWidth))
            }

            Button(action: saveCardToPhotoAlbum) {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: DSTheme.NovelShareActions.iconSize, weight: .semibold))
                    .frame(width: DSTheme.NovelShareActions.iconSide, height: DSTheme.NovelShareActions.height)
                    .background(DSTheme.Colors.secondaryBackground,
                        in: RoundedRectangle(cornerRadius: DSTheme.NovelShareActions.cornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: DSTheme.NovelShareActions.cornerRadius)
                        .strokeBorder(DSTheme.NovelTextControls.border, lineWidth: DSTheme.NovelShareActions.borderWidth))
            }
            .accessibilityLabel("保存卡片到相册")
        }
        .font(.system(size: DSTheme.NovelShareActions.fontSize, weight: .semibold, design: .rounded))
        .foregroundStyle(DSTheme.Colors.primaryText)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .buttonStyle(HeaderGlassPressButtonStyle())
    }

    // MARK: - 渲染为高清图片并保存到相册
    @MainActor
    private func renderCardImage() -> UIImage? {
        let card = NovelShareCardCanvasView(
            chapterTitle: chapterTitle,
            quoteText: quoteText,
            userReflection: userReflection,
            novelTitle: novelTitle,
            theme: currentTheme
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3.0 // 3x 超高清 Retina
        return renderer.uiImage
    }
    
    private func saveCardToPhotoAlbum() {
        guard let img = renderCardImage() else { return }
        #if canImport(UIKit)
        UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showToast(message: "已成功保存到系统相册！")
        #endif
    }
    
    private func triggerSystemShare() {
        guard let img = renderCardImage() else { return }
        shareSheetItem = ShareItem(items: [img])
    }
    
    private func showToast(message: String) {
        toastMessage = message
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            showSaveSuccessToast = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation(.easeOut(duration: 0.3)) {
                showSaveSuccessToast = false
            }
        }
    }
}

// MARK: - 系统分享容器
private struct ShareItem: Identifiable {
    let id = UUID()
    let items: [Any]
}

#if canImport(UIKit)
private struct ActivityViewWrapper: UIViewControllerRepresentable {
    let activityItems: [Any]
    
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }
    
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif
