import SwiftUI
import CoreDesignSystem

@MainActor
final class SharePoolPublishModel: ObservableObject {
    @Published var isPublishing = false
    @Published var errorMessage: String?

    func publish(_ item: SharePoolItem, name: String) async -> SharePoolItem? {
        guard !isPublishing else { return nil }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...30).contains(name.unicodeScalars.count) else {
            errorMessage = "请输入 1～30 个字的昵称。"; return nil
        }
        let reflection = item.userReflection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...5000).contains(reflection.unicodeScalars.count) else {
            errorMessage = "请填写章节感言（最多 5000 字）。"; return nil
        }
        isPublishing = true
        defer { isPublishing = false }
        do { return try await NovelSharePoolStorage.shared.publish(item, userName: name) }
        catch { errorMessage = error.localizedDescription; return nil }
    }
}

@MainActor
final class SharePoolCommentsModel: ObservableObject {
    @Published private(set) var items: [SharePoolComment] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isSending = false
    @Published private(set) var nextBefore: Int?
    @Published private(set) var deletingIDs: Set<Int> = []
    @Published var errorMessage: String?
    @Published var draft = "" { didSet { if draft != oldValue { requestID = UUID() } } }
    @Published var replyTo: SharePoolComment? { didSet { requestID = UUID() } }
    private var requestID = UUID()
    private let shareID: UUID

    init(shareID: UUID) { self.shareID = shareID }

    func load(older: Bool = false) async {
        guard !isLoading else { return }
        if older && nextBefore == nil { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await NovelSharePoolAPI.shared.comments(for: shareID, before: older ? nextBefore : nil)
            if older {
                let known = Set(items.map(\.id))
                items += page.items.filter { !known.contains($0.id) }
            } else { items = page.items }
            nextBefore = page.nextBefore
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    func send(name: String) async {
        guard !isSending else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let content = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...30).contains(name.unicodeScalars.count) else {
            errorMessage = "请输入 1～30 个字的昵称。"; return
        }
        guard (1...2000).contains(content.unicodeScalars.count) else {
            errorMessage = "评论请输入 1～2000 个字。"; return
        }
        isSending = true
        defer { isSending = false }
        do {
            let comment = try await NovelSharePoolAPI.shared.comment(on: shareID, requestID: requestID,
                name: name, content: content, parentID: replyTo?.id)
            items.removeAll { $0.id == comment.id }
            items.insert(comment, at: 0)
            draft = ""
            replyTo = nil
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    func delete(_ item: SharePoolComment) async {
        guard item.isMine, !deletingIDs.contains(item.id) else { return }
        deletingIDs.insert(item.id)
        defer { deletingIDs.remove(item.id) }
        do {
            try await NovelSharePoolAPI.shared.delete(item.id, on: shareID)
            if replyTo?.id == item.id { replyTo = nil }
            if let index = items.firstIndex(where: { $0.id == item.id }) {
                items[index] = SharePoolComment(id: item.id, requestID: item.requestID,
                    parentID: item.parentID, parentUserName: item.parentUserName, parentContent: item.parentContent,
                    userName: item.userName, content: "该评论已删除",
                    timestamp: item.timestamp, isMine: true, isDeleted: true)
            }
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }
}

struct NovelSharePoolCommentsView: View {
    let item: SharePoolItem
    let embedded: Bool
    let onEmpty: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("novel_share_pool_user_name_v1") private var userName = ""
    @StateObject private var model: SharePoolCommentsModel
    @State private var deletingComment: SharePoolComment?

    init(item: SharePoolItem, embedded: Bool = false, onEmpty: (() -> Void)? = nil) {
        self.item = item
        self.embedded = embedded
        self.onEmpty = onEmpty
        _model = StateObject(wrappedValue: SharePoolCommentsModel(shareID: item.id))
    }

    var body: some View {
        Group {
            if embedded {
                VStack(alignment: .leading, spacing: DSTheme.Spacing.md) {
                    Text("评论").font(.headline)
                    if model.isLoading && model.items.isEmpty { ProgressView("加载评论…") }
                    if model.items.isEmpty && !model.isLoading && model.errorMessage == nil {
                        Text("暂无评论 · 已到底").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(model.items) { commentRow($0); Divider() }
                    if model.nextBefore != nil {
                        Button("加载更早的评论") { Task { await model.load(older: true) } }
                            .disabled(model.isLoading)
                    }
                    if let error = model.errorMessage {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                        Button("重试") { Task { await model.load() } }.disabled(model.isLoading)
                    }
                    if !model.items.isEmpty { composer }
                }
                .padding(DSTheme.Spacing.md)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DSTheme.Spacing.md))
                .task {
                    await model.load()
                    guard !Task.isCancelled else { return }
                    if model.items.isEmpty && model.errorMessage == nil { onEmpty?() }
                }
            } else {
                commentsSheet
            }
        }
        .confirmationDialog("删除这条评论？", isPresented: Binding(
            get: { deletingComment != nil }, set: { if !$0 { deletingComment = nil } }
        ), titleVisibility: .visible) {
            if let comment = deletingComment {
                Button("删除评论", role: .destructive) { Task { await model.delete(comment) } }
            }
            Button("取消", role: .cancel) { deletingComment = nil }
        }
        .enableGlobalAdaptiveHighRefresh()
    }

    private var commentsSheet: some View {
        NavigationStack {
            VStack(spacing: DSTheme.Spacing.sm) {
                List {
                    Section {
                        Text(item.userReflection.isEmpty ? item.quoteText : item.userReflection)
                            .font(.subheadline)
                            .lineLimit(3)
                        Text("《\(item.title)》 · \(item.userName ?? "读者")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Section("评论") {
                        if model.isLoading && model.items.isEmpty { ProgressView("加载评论…") }
                        else if model.items.isEmpty && model.errorMessage == nil {
                            Text("还没有评论，写下你的想法吧。")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(model.items) { comment in
                            commentRow(comment)
                        }
                        if model.nextBefore != nil {
                            Button("加载更早的评论") { Task { await model.load(older: true) } }
                                .disabled(model.isLoading)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await model.load() }
                if let error = model.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, DSTheme.Spacing.md)
                    Button("重试加载") { Task { await model.load() } }
                        .disabled(model.isLoading)
                }
                composer
            }
            .background(DSTheme.Colors.secondaryBackground)
            .navigationTitle("评论")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
            .task { await model.load() }

        }
        .enableGlobalAdaptiveHighRefresh()
    }

    private func commentRow(_ comment: SharePoolComment) -> some View {
        VStack(alignment: .leading, spacing: DSTheme.Spacing.sm) {
            HStack {
                Text(comment.userName).font(.subheadline.weight(.semibold))
                Spacer()
                Text(comment.timestamp, style: .relative).font(.caption).foregroundStyle(.secondary)
            }
            if let parent = comment.parentID {
                replyQuote(comment, parentID: parent)
            }
            Text(comment.content)
                .foregroundStyle(comment.isDeleted ? .secondary : .primary)
                .textSelection(.enabled)
            HStack {
                Text("#\(comment.id)").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                if !comment.isDeleted {
                    Button("回复") { model.replyTo = comment }
                        .disabled(model.isSending)
                    if comment.isMine {
                        Button("删除", role: .destructive) { deletingComment = comment }
                            .disabled(model.deletingIDs.contains(comment.id))
                    }
                }
            }
            .font(.caption)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, DSTheme.Spacing.sm)
    }

    private func replyQuote(_ comment: SharePoolComment, parentID: Int) -> some View {
        let loaded = model.items.first { $0.id == parentID }
        let name = loaded?.userName ?? comment.parentUserName
        let content = loaded?.content ?? comment.parentContent
        return HStack(alignment: .top, spacing: DSTheme.Spacing.sm) {
            Rectangle().fill(DSTheme.Colors.secondaryText)
                .frame(width: DSTheme.NovelShareDeck.replyBar)
            VStack(alignment: .leading, spacing: DSTheme.Spacing.xs) {
                Text(name.map { "回复 @\($0)" } ?? "回复评论 #\(parentID)")
                    .font(.caption.weight(.semibold))
                Text(content ?? "原评论暂未加载")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(DSTheme.Spacing.sm)
        .background(DSTheme.NovelTextControls.buttonFill,
            in: RoundedRectangle(cornerRadius: DSTheme.Spacing.sm))
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: DSTheme.Spacing.sm) {
            TextField("昵称（下次自动复用）", text: $userName)
                .textContentType(.nickname)
                .font(.subheadline)
            if let reply = model.replyTo {
                HStack {
                    VStack(alignment: .leading, spacing: DSTheme.Spacing.xs) {
                        Text("回复 @\(reply.userName)").font(.caption.weight(.semibold))
                        Text(reply.content).font(.caption).lineLimit(2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("取消回复") { model.replyTo = nil }.font(.caption)
                }
            }
            HStack(alignment: .bottom) {
                TextField("写下评论…", text: $model.draft, axis: .vertical)
                    .lineLimit(2...5)
                Button { Task { await model.send(name: userName) } } label: {
                    if model.isSending { ProgressView() } else { Text("发送") }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isSending || model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .disabled(model.isSending)
        .padding(DSTheme.Spacing.md)
        .background(.regularMaterial)
    }
}
