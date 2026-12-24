import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 划线样式 (Underline Style)
public enum NovelUnderlineStyle: String, CaseIterable, Codable, Sendable {
    case single = "单线"
    case double = "双线"
    case dashed = "虚线"
    case wavy = "波浪线"
    case background = "背景色"
    
    public var iconName: String {
        switch self {
        case .single: return "minus"
        case .double: return "equal"
        case .dashed: return "ellipsis"
        case .wavy: return "waveform.path"
        case .background: return "highlighter"
        }
    }
}

// MARK: - 划线精选配色预设
public struct NovelUnderlineColor: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let hex: String
    
    public var color: Color {
        Color(hex: hex)
    }
    
    #if canImport(UIKit)
    public var uiColor: UIColor {
        UIColor(color)
    }
    #endif
    
    public static let presets: [NovelUnderlineColor] = [
        .init(id: "cyan", name: "极光青", hex: "#00D2C4"),
        .init(id: "amber", name: "琥珀金", hex: "#FFB800"),
        .init(id: "coral", name: "珊瑚粉", hex: "#FF6B8B"),
        .init(id: "purple", name: "薰衣草", hex: "#9D7BFF"),
        .init(id: "green", name: "墨竹绿", hex: "#48BB78")
    ]
}

// MARK: - 划线数据模型 (NovelUnderline)
public struct NovelUnderline: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var bookID: UUID
    public var chapterIndex: Int
    public var pageIndex: Int
    public var pageRangeLocation: Int
    public var pageRangeLength: Int
    public var selectedText: String
    public var style: NovelUnderlineStyle
    public var colorHex: String
    public var note: String? // 读者感言/划线笔记
    public var createdAt: Date
    public var chapterOffset: Int? // UTF-16 anchor; optional for existing saved marks.
    public var isStandaloneNote: Bool? // Optional to preserve existing saved annotations.
    public var isNoteAnnotation: Bool {
        isStandaloneNote == true || !(note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }


    
    public var range: NSRange {
        get { NSRange(location: pageRangeLocation, length: pageRangeLength) }
        set {
            pageRangeLocation = newValue.location
            pageRangeLength = newValue.length
        }
    }
    
    public var text: String {
        get { selectedText }
        set { selectedText = newValue }
    }
    
    public func withStyle(_ newStyle: NovelUnderlineStyle) -> NovelUnderline {
        var copy = self
        copy.style = newStyle
        return copy
    }
    
    public func withColor(_ newHex: String) -> NovelUnderline {
        var copy = self
        copy.colorHex = newHex
        return copy
    }
    
    public func withNote(_ newNote: String?) -> NovelUnderline {
        var copy = self
        copy.note = newNote
        return copy
    }
    
    public init(
        id: UUID = UUID(),
        bookID: UUID,
        chapterIndex: Int,
        pageIndex: Int,
        range: NSRange,
        selectedText: String,
        style: NovelUnderlineStyle = .single,
        colorHex: String = "#00D2C4",
        note: String? = nil,
        createdAt: Date = Date(),
        chapterOffset: Int? = nil,
        isStandaloneNote: Bool? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.chapterIndex = chapterIndex
        self.pageIndex = pageIndex
        self.pageRangeLocation = range.location
        self.pageRangeLength = range.length
        self.selectedText = selectedText
        self.style = style
        self.colorHex = colorHex
        self.note = note
        self.createdAt = createdAt
        self.chapterOffset = chapterOffset
        self.isStandaloneNote = isStandaloneNote
    }
}

// MARK: - 划线管理器 (NovelUnderlineManager)
@MainActor
public final class NovelUnderlineManager: ObservableObject {
    public static let shared = NovelUnderlineManager()
    
    /// 内存缓存：bookID -> [NovelUnderline]
    @Published public private(set) var underlinesByBook: [UUID: [NovelUnderline]] = [:]
    
    private let fileManager = FileManager.default
    private var baseStorageURL: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("WatchAndRead/novel_underlines", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }
    
    private init() {}
    
    /// 获取某本书的全部划线
    public func loadUnderlines(for bookID: UUID) -> [NovelUnderline] {
        if let cached = underlinesByBook[bookID] {
            return cached
        }
        let fileURL = baseStorageURL.appendingPathComponent("\(bookID.uuidString).json")
        guard let data = try? Data(contentsOf: fileURL),
              let items = try? JSONDecoder().decode([NovelUnderline].self, from: data) else {
            underlinesByBook[bookID] = []
            return []
        }
        underlinesByBook[bookID] = items
        return items
    }
    
    /// 获取某本书特定章节与页码的划线
    public func getUnderlines(for bookID: UUID, chapterIndex: Int, pageIndex: Int) -> [NovelUnderline] {
        let all = loadUnderlines(for: bookID)
        return all.filter { $0.chapterIndex == chapterIndex && $0.pageIndex == pageIndex }
    }
    
    /// 添加一条划线
    public func addUnderline(_ underline: NovelUnderline) {
        var items = loadUnderlines(for: underline.bookID)
        // 去重防重复添加相同范围
        items.removeAll { $0.chapterIndex == underline.chapterIndex && $0.pageIndex == underline.pageIndex && $0.range == underline.range }
        items.append(underline)
        underlinesByBook[underline.bookID] = items
        saveUnderlines(for: underline.bookID)
    }
    
    /// 更新一条划线（如修改样式、颜色或添加感言）
    public func updateUnderline(_ underline: NovelUnderline) {
        var items = loadUnderlines(for: underline.bookID)
        if let idx = items.firstIndex(where: { $0.id == underline.id }) {
            items[idx] = underline
            underlinesByBook[underline.bookID] = items
            saveUnderlines(for: underline.bookID)
        }
    }
    
    /// 修改划线样式
    public func updateUnderlineStyle(id: UUID, bookID: UUID, style: NovelUnderlineStyle) {
        var items = loadUnderlines(for: bookID)
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].style = style
            underlinesByBook[bookID] = items
            saveUnderlines(for: bookID)
        }
    }
    
    /// 修改划线颜色
    public func updateUnderlineColor(id: UUID, bookID: UUID, colorHex: String) {
        var items = loadUnderlines(for: bookID)
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].colorHex = colorHex
            underlinesByBook[bookID] = items
            saveUnderlines(for: bookID)
        }
    }
    
    /// 删除一条划线
    public func removeUnderline(id: UUID, bookID: UUID) {
        var items = loadUnderlines(for: bookID)
        items.removeAll { $0.id == id }
        underlinesByBook[bookID] = items
        saveUnderlines(for: bookID)
    }
    
    private func saveUnderlines(for bookID: UUID) {
        guard let items = underlinesByBook[bookID] else { return }
        let fileURL = baseStorageURL.appendingPathComponent("\(bookID.uuidString).json")
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

// MARK: - Color Hex 扩展辅助
private extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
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
