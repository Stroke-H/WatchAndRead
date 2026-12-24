import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 正文修正生效范围 (Correction Scope)
public enum NovelCorrectionScope: String, CaseIterable, Codable, Sendable {
    case currentSelection = "仅修改"
    case currentChapter = "修改本章"
    case entireBook = "修改全文"
    
    public var title: String { rawValue }
    
    public var shortTitle: String { rawValue }
    
    public var subtitle: String {
        switch self {
        case .currentSelection: return "仅替换本次选中的特定位置文本"
        case .currentChapter: return "自动查找并替换当前章节中所有匹配字词"
        case .entireBook: return "全局批量替换整部小说中所有匹配字词"
        }
    }
    
    public var iconName: String {
        switch self {
        case .currentSelection: return "character.cursor.ibeam"
        case .currentChapter: return "doc.text"
        case .entireBook: return "books.vertical"
        }
    }
}

// NOVEL-CORRECTION-SCOPE-V3: Persist exact UTF-16 locations in the current chapter text.
public struct NovelCorrectionOccurrence: Codable, Sendable, Equatable {
    public var chapterIndex: Int
    public var location: Int
    public var length: Int
    public var range: NSRange { NSRange(location: location, length: length) }
}

// MARK: - 正文修正记录模型 (NovelTextCorrection)
public struct NovelTextCorrection: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var bookID: UUID
    public var originalText: String
    public var replacementText: String
    public var scope: NovelCorrectionScope
    public var chapterIndex: Int
    public var pageIndex: Int
    public var pageRangeLocation: Int
    public var pageRangeLength: Int
    public var createdAt: Date
    public var occurrences: [NovelCorrectionOccurrence]? = nil
    // Populated only on page-local copies, never used to change book text.
    public var renderRanges: [NSRange]? = nil

    public func ranges(in pageText: String) -> [NSRange] {
        if let renderRanges { return renderRanges }
        let text = pageText as NSString
        let length = (replacementText as NSString).length
        if scope == .currentSelection {
            let range = NSRange(location: pageRangeLocation, length: length)
            return range.location >= 0 && NSMaxRange(range) <= text.length && text.substring(with: range) == replacementText ? [range] : []
        }
        var result: [NSRange] = []
        var offset = 0
        while length > 0 && offset < text.length {
            let range = text.range(of: replacementText, options: .literal, range: NSRange(location: offset, length: text.length - offset))
            if range.location == NSNotFound { break }
            result.append(range)
            offset = NSMaxRange(range)
        }
        return result
    }

    public var range: NSRange {
        get { NSRange(location: pageRangeLocation, length: pageRangeLength) }
        set {
            pageRangeLocation = newValue.location
            pageRangeLength = newValue.length
        }
    }
    
    public init(
        id: UUID = UUID(),
        bookID: UUID,
        originalText: String,
        replacementText: String,
        scope: NovelCorrectionScope,
        chapterIndex: Int,
        pageIndex: Int,
        range: NSRange,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.bookID = bookID
        self.originalText = originalText
        self.replacementText = replacementText
        self.scope = scope
        self.chapterIndex = chapterIndex
        self.pageIndex = pageIndex
        self.pageRangeLocation = range.location
        self.pageRangeLength = range.length
        self.createdAt = createdAt
    }
}

// MARK: - 汉字注音记录模型 (NovelRubyAnnotation)
public struct NovelRubyAnnotation: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var bookID: UUID
    public var chapterIndex: Int
    public var pageIndex: Int
    public var charIndex: Int // 在当前页文本内的字符偏移
    public var character: String // 1～2 个目标字；范围长度按 UTF-16 计算
    public var rubyText: String // 注音/拼音内容，如 "chán"
    public var createdAt: Date

    public var textRange: NSRange {
        NSRange(location: charIndex, length: (character as NSString).length)
    }

    
    public init(
        id: UUID = UUID(),
        bookID: UUID,
        chapterIndex: Int,
        pageIndex: Int,
        charIndex: Int,
        character: String,
        rubyText: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.bookID = bookID
        self.chapterIndex = chapterIndex
        self.pageIndex = pageIndex
        self.charIndex = charIndex
        self.character = character
        self.rubyText = rubyText
        self.createdAt = createdAt
    }
}

// MARK: - 正文修正与注音管理器 (NovelCorrectionManager)
@MainActor
public final class NovelCorrectionManager: ObservableObject {
    public static let shared = NovelCorrectionManager()
    
    /// 内存缓存：bookID -> [NovelTextCorrection]
    @Published public private(set) var correctionsByBook: [UUID: [NovelTextCorrection]] = [:]
    
    /// 内存缓存：bookID -> [NovelRubyAnnotation]
    @Published public private(set) var rubiesByBook: [UUID: [NovelRubyAnnotation]] = [:]
    
    private let fileManager = FileManager.default
    
    private var correctionsDirectoryURL: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("WatchAndRead/novel_corrections", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }
    
    private var rubiesDirectoryURL: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("WatchAndRead/novel_rubies", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }
    
    private init() {}
    
    // MARK: - 修正管理
    public func loadCorrections(for bookID: UUID) -> [NovelTextCorrection] {
        if let cached = correctionsByBook[bookID] {
            return cached
        }
        let fileURL = correctionsDirectoryURL.appendingPathComponent("\(bookID.uuidString).json")
        guard let data = try? Data(contentsOf: fileURL),
              let items = try? JSONDecoder().decode([NovelTextCorrection].self, from: data) else {
            correctionsByBook[bookID] = []
            return []
        }
        correctionsByBook[bookID] = items
        return items
    }
    
    public func getCorrections(for bookID: UUID, chapterIndex: Int) -> [NovelTextCorrection] {
        let all = loadCorrections(for: bookID)
        return all.filter { correction in
            switch correction.scope {
            case .entireBook:
                return true
            case .currentChapter, .currentSelection:
                return correction.chapterIndex == chapterIndex
            }
        }
    }
    
    public func addCorrection(_ correction: NovelTextCorrection) {
        var items = loadCorrections(for: correction.bookID)
        items.append(correction)
        correctionsByBook[correction.bookID] = items
        saveCorrections(for: correction.bookID)
    }
    
    public func removeCorrection(id: UUID, bookID: UUID) {
        var items = loadCorrections(for: bookID)
        items.removeAll { $0.id == id }
        correctionsByBook[bookID] = items
        saveCorrections(for: bookID)
    }
    
    private func saveCorrections(for bookID: UUID) {
        guard let items = correctionsByBook[bookID] else { return }
        let fileURL = correctionsDirectoryURL.appendingPathComponent("\(bookID.uuidString).json")
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
    
    /// Resolve page origins against chapter text, including newlines trimmed by pagination.
    public func pageOffset(in chapter: String, pages: [String], index: Int) -> Int? {
        guard index >= 0, index < pages.count else { return nil }
        let text = chapter as NSString
        var cursor = 0
        for i in 0...index {
            let found = text.range(of: pages[i], options: .literal, range: NSRange(location: cursor, length: text.length - cursor))
            guard found.location != NSNotFound, found.length > 0 else { return nil }
            if i == index { return found.location }
            cursor = NSMaxRange(found)
        }
        return nil
    }

    public func correctionsForPage(bookID: UUID, chapterIndex: Int, chapter: String, pages: [String], pageIndex: Int) -> [NovelTextCorrection] {
        guard let offset = pageOffset(in: chapter, pages: pages, index: pageIndex) else { return [] }
        return correctionsForPage(bookID: bookID, chapterIndex: chapterIndex, pageText: pages[pageIndex], pageOffset: offset, pageIndex: pageIndex)
    }

    public func correctionsForPage(bookID: UUID, chapterIndex: Int, pageText: String, pageOffset: Int?, pageIndex: Int) -> [NovelTextCorrection] {
        guard let offset = pageOffset else { return [] }
        let page = pageText as NSString
        let pageRange = NSRange(location: offset, length: page.length)
        return getCorrections(for: bookID, chapterIndex: chapterIndex).compactMap { item in
            var copy = item
            if let occurrences = item.occurrences {
                copy.renderRanges = occurrences.filter { $0.chapterIndex == chapterIndex }.compactMap { occurrence in
                    let overlap = NSIntersectionRange(occurrence.range, pageRange)
                    guard overlap.length > 0 else { return nil }
                    let local = NSRange(location: overlap.location - offset, length: overlap.length)
                    let fragment = NSRange(location: overlap.location - occurrence.location, length: overlap.length)
                    let replacement = item.replacementText as NSString
                    guard NSMaxRange(fragment) <= replacement.length,
                          page.substring(with: local) == replacement.substring(with: fragment) else { return nil }
                    return local
                }
            } else {
                copy.renderRanges = item.scope == .currentSelection && item.pageIndex != pageIndex ? [] : item.ranges(in: page as String)
            }
            return copy.renderRanges?.isEmpty == false ? copy : nil
        }
    }

    private func rebase(_ items: [NovelTextCorrection], edits: [NovelCorrectionOccurrence], newLength: Int) -> [NovelTextCorrection] {
        items.map { item in
            var copy = item
            if let anchors = item.occurrences {
                copy.occurrences = anchors.compactMap { anchor in
                    var moved = anchor
                    var delta = 0
                    for edit in edits where edit.chapterIndex == anchor.chapterIndex {
                        if NSIntersectionRange(anchor.range, edit.range).length > 0 { return nil }
                        if NSMaxRange(edit.range) <= anchor.location { delta += newLength - edit.length }
                    }
                    moved.location += delta
                    return moved
                }
            }
            return copy
        }
    }

    /// A selected occurrence must validate exactly; never fall back to chapter-wide replacement.
    public func applyCorrection(_ correction: NovelTextCorrection, chapterRange: NSRange?, chapters: [NovelChapter]) -> [NovelChapter]? {
        var edits: [NovelCorrectionOccurrence] = []
        for (index, chapter) in chapters.enumerated() {
            guard correction.scope == .entireBook || index == correction.chapterIndex else { continue }
            let text = chapter.content as NSString
            if correction.scope == .currentSelection {
                guard let range = chapterRange, range.location >= 0, range.length > 0,
                      NSMaxRange(range) <= text.length, text.substring(with: range) == correction.originalText else { return nil }
                edits.append(NovelCorrectionOccurrence(chapterIndex: index, location: range.location, length: range.length))
            } else {
                var offset = 0
                while offset < text.length {
                    let range = text.range(of: correction.originalText, options: .literal, range: NSRange(location: offset, length: text.length - offset))
                    if range.location == NSNotFound || range.length == 0 { break }
                    edits.append(NovelCorrectionOccurrence(chapterIndex: index, location: range.location, length: range.length))
                    offset = NSMaxRange(range)
                }
            }
        }
        guard !edits.isEmpty else { return nil }
        let length = (correction.replacementText as NSString).length
        var result = chapters
        var anchors: [NovelCorrectionOccurrence] = []
        for index in chapters.indices {
            let chapterEdits = edits.filter { $0.chapterIndex == index }.sorted { $0.location < $1.location }
            guard !chapterEdits.isEmpty else { continue }
            let text = NSMutableString(string: chapters[index].content)
            for edit in chapterEdits.reversed() { text.replaceCharacters(in: edit.range, with: correction.replacementText) }
            var delta = 0
            for edit in chapterEdits {
                anchors.append(NovelCorrectionOccurrence(chapterIndex: index, location: edit.location + delta, length: length))
                delta += length - edit.length
            }
            result[index] = NovelChapter(id: chapters[index].id, title: chapters[index].title, content: text as String)
        }
        var saved = correction
        saved.occurrences = anchors
        var items = rebase(loadCorrections(for: correction.bookID), edits: edits, newLength: length)
        items.append(saved)
        correctionsByBook[correction.bookID] = items
        saveCorrections(for: correction.bookID)
        return result
    }

    public func revertCorrection(_ correction: NovelTextCorrection, chapters: [NovelChapter]) -> [NovelChapter]? {
        guard let saved = loadCorrections(for: correction.bookID).first(where: { $0.id == correction.id }),
              let anchors = saved.occurrences, !anchors.isEmpty else { return nil }
        for anchor in anchors {
            guard chapters.indices.contains(anchor.chapterIndex) else { return nil }
            let text = chapters[anchor.chapterIndex].content as NSString
            guard anchor.location >= 0, NSMaxRange(anchor.range) <= text.length,
                  text.substring(with: anchor.range) == saved.replacementText else { return nil }
        }
        var result = chapters
        for index in chapters.indices {
            let edits = anchors.filter { $0.chapterIndex == index }.sorted { $0.location > $1.location }
            guard !edits.isEmpty else { continue }
            let text = NSMutableString(string: chapters[index].content)
            for edit in edits { text.replaceCharacters(in: edit.range, with: saved.originalText) }
            result[index] = NovelChapter(id: chapters[index].id, title: chapters[index].title, content: text as String)
        }
        let remaining = loadCorrections(for: saved.bookID).filter { $0.id != saved.id }
        correctionsByBook[saved.bookID] = rebase(remaining, edits: anchors, newLength: (saved.originalText as NSString).length)
        saveCorrections(for: saved.bookID)
        return result
    }

    // MARK: - 注音管理
    public func loadRubies(for bookID: UUID) -> [NovelRubyAnnotation] {
        if let cached = rubiesByBook[bookID] {
            return cached
        }
        let fileURL = rubiesDirectoryURL.appendingPathComponent("\(bookID.uuidString).json")
        guard let data = try? Data(contentsOf: fileURL),
              let items = try? JSONDecoder().decode([NovelRubyAnnotation].self, from: data) else {
            rubiesByBook[bookID] = []
            return []
        }
        rubiesByBook[bookID] = items
        return items
    }
    
    public func getRubies(for bookID: UUID, chapterIndex: Int, pageIndex: Int) -> [NovelRubyAnnotation] {
        let all = loadRubies(for: bookID)
        return all.filter { $0.chapterIndex == chapterIndex && $0.pageIndex == pageIndex }
    }
    
    public func addRuby(_ ruby: NovelRubyAnnotation) {
        var items = loadRubies(for: ruby.bookID)
        // 移除同章节同页同位置的原有注音
        items.removeAll { $0.chapterIndex == ruby.chapterIndex && $0.pageIndex == ruby.pageIndex && $0.charIndex == ruby.charIndex }
        items.append(ruby)
        rubiesByBook[ruby.bookID] = items
        saveRubies(for: ruby.bookID)
    }
    
    public func removeRuby(id: UUID, bookID: UUID) {
        var items = loadRubies(for: bookID)
        items.removeAll { $0.id == id }
        rubiesByBook[bookID] = items
        saveRubies(for: bookID)
    }
    
    private func saveRubies(for bookID: UUID) {
        guard let items = rubiesByBook[bookID] else { return }
        let fileURL = rubiesDirectoryURL.appendingPathComponent("\(bookID.uuidString).json")
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
    
    // MARK: - 智能汉字拼音建议生成
    public func pinyinSuggestion(for character: String) -> String {
        let str = NSMutableString(string: character) as CFMutableString
        CFStringTransform(str, nil, kCFStringTransformMandarinLatin, false)
        let result = (str as String).trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? character : result
    }
}
