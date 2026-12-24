import Foundation
import CoreGraphics
import CoreFileIO
#if canImport(CoreText)
import CoreText
#endif
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

// MARK: - 章节模型 (NovelChapter)
public struct NovelChapter: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let title: String
    public let content: String
    public let characterCount: Int
    
    public init(id: Int, title: String, content: String) {
        self.id = id
        self.title = title
        self.content = content
        self.characterCount = content.count
    }
}

// MARK: - 小说黄金排版预设 (对标主流阅读器行业标杆)
public enum NovelTypographyPreset: Int, CaseIterable, Codable, Sendable {
    /// 紧凑（对标多看 / Apple 图书出版精排：1.50x 行高 + 0.48x 段距 + 0.03em 字距）
    case compact = 0
    /// 标准（对标微信读书现代适中：1.63x 行高 + 0.65x 段距 + 0.04em 字距，默认推荐）
    case standard = 1
    /// 舒朗（对标起点 / 番茄长篇网文：1.78x 行高 + 0.82x 段距 + 0.045em 字距）
    case relaxed = 2
    
    public var title: String {
        switch self {
        case .compact: return "紧凑"
        case .standard: return "标准"
        case .relaxed: return "舒朗"
        }
    }
    
    /// 单行基准行高倍数 (minimumLineHeight / maximumLineHeight)
    public var lineHeightMultiple: CGFloat {
        1.25
    }
    
    /// 段内附加行距占字号比例（段内总行高倍数分别为：紧凑 1.50x、标准 1.63x、舒朗 1.78x）
    public var lineSpacingRatio: CGFloat {
        switch self {
        case .compact: return 0.25
        case .standard: return 0.38
        case .relaxed: return 0.53
        }
    }
    
    /// 段后额外段间距占字号比例（严格遵循“段距 > 行距 > 字距”三级阶梯法则）
    public var paragraphSpacingRatio: CGFloat {
        switch self {
        case .compact: return 0.48
        case .standard: return 0.65
        case .relaxed: return 0.82
        }
    }
    
    /// 汉字微字距占字号比例（让衬线体汉字横向呼吸舒展）
    public var kernRatio: CGFloat {
        switch self {
        case .compact: return 0.03
        case .standard: return 0.04
        case .relaxed: return 0.045
        }
    }
}

// MARK: - 本地分章规则模型 (TxtChapterRule - 严格参考开源“阅读” Legado 规则架构)
public struct TxtChapterRule: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let pattern: String
    public let priority: Int
    
    public init(id: String, name: String, pattern: String, priority: Int) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.priority = priority
    }
}

// MARK: - 文本智能编码检测与章节解析排版引擎 (NovelParserEngine)
public final class NovelParserEngine: @unchecked Sendable {
    public static let shared = NovelParserEngine()
    
    /// 内置开源阅读 (Legado) 标准多模式章节识别正则库
    public let defaultRules: [TxtChapterRule] = [
        // 规则 1：标准中文章节与非编号序跋（覆盖 90% 以上正统中文网络小说、戏剧体小说如龙族与传统名著）
        // 涵盖：第X章/回/节/卷/集/部/篇/话/折/幕/曲/场/辑/更/题/分/段、序章/序言/前言/自序/楔子/引子/尾声/后记/结语/终章/附录/番外
        TxtChapterRule(
            id: "standard_chinese",
            name: "标准中文章节 (第X章/回/节/幕/序跋)",
            pattern: #"(?m)^[ \t]{0,6}(?:[\[【（(]?第[ \t]{0,4}[\d〇零一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟]+[ \t]{0,4}[章节回卷集部篇话折幕曲场辑更题分节段][\]】）)]?|[\[【（(]?(?:序章|序言|前言|自序|楔子|引子|尾声|后记|结语|终章|附录|番外(?:篇|\d+)?|完结感言)[\]】）)]?)[ \t]*[^\n]{0,70}$"#,
            priority: 100
        ),
        
        // 规则 2：分卷与大部结构（分卷阅读、第一卷、Volume 等）
        TxtChapterRule(
            id: "volumes_parts",
            name: "分卷与大部标识 (分卷阅读/第X卷/Volume)",
            pattern: #"(?m)^[ \t]{0,6}(?:分卷阅读[0-9]*|卷[ \t]{0,4}[\d〇零一二两三四五六七八九十百千万]+|第[ \t]{0,4}[\d〇零一二两三四五六七八九十百千万]+[ \t]{0,4}卷|Volume\s+[0-9IVXLCDM]+)[ \t]*[^\n]{0,70}$"#,
            priority: 90
        ),
        
        // 规则 3：纯阿拉伯数字序号标头（001 章节名、1. 章节名、1、章节名、第1话/第1幕）
        TxtChapterRule(
            id: "numbered_prefix",
            name: "纯数字序号标头 (001/1./1、/第1话/第1幕)",
            pattern: #"(?m)^[ \t]{0,4}(?:0*[1-9]\d{0,3}[、.：:\s\-—]+|第\d{1,4}[话幕节]\s*)[^\n]{1,60}$"#,
            priority: 80
        ),
        
        // 规则 4：纯中文数字序号（一、章节名、（一）章节名、【一】章节名）
        TxtChapterRule(
            id: "chinese_numbered_prefix",
            name: "纯中文数字序号 (一、/（一）/【一】)",
            pattern: #"(?m)^[ \t]{0,4}[（(【]?[〇零一二两三四五六七八九十百千]+[)）】]?[、.：:\s\-—][^\n]{1,60}$"#,
            priority: 75
        ),
        
        // 规则 5：英文与外文出版章节（Chapter 1、CHAPTER I、Section 2、Part 3、Act I）
        TxtChapterRule(
            id: "english_chapter",
            name: "英文章节 (Chapter/Section/Part/Act)",
            pattern: #"(?m)^[ \t]{0,6}(?:Chapter|CHAPTER|Section|SECTION|Part|PART|Act|ACT)\s+[0-9IVXLCDMivxlcdm]+[^\n]{0,70}$"#,
            priority: 70
        ),
        
        // 规则 6：特殊装饰符号章节（☆、第1章、★、标题、◆、标题）
        TxtChapterRule(
            id: "special_symbol",
            name: "特殊符号标题 (☆、/★、/◆、)",
            pattern: #"(?m)^[ \t]{0,4}[★☆◆◇▲△●○][、.\s\-—]*[^\n]{1,60}$"#,
            priority: 60
        )
    ]
    
    /// 最近一次成功解析匹配的规则名称 (便于调试与界面呈现)
    public private(set) var lastMatchedRuleName: String? = nil
    
    /// 章节解析与分页排版双重持久化缓存（内存 + 沙盒 Application Support 二进制 Plist 持久化）
    /// 确保 App 冷启动后进入已打开/已导入过的小说正文页时 0ms 直接命中缓存，不再重新出现「正在排版页面...」
    private let cacheLock = NSLock()
    private var chapterCache: [UUID: [NovelChapter]] = [:]
    /// 内存分页缓存：Key = "\(bookID_or_hash)_\(layoutKey)" -> [chapterIndex: [pageStrings]]
    private var paginationCache: [String: [Int: [String]]] = [:]
    private var loadedDiskPaginationKeys: Set<String> = []
    // NOVEL-CORRECTION-V2: After edits, disk snapshots remain unavailable until rebuilt in memory.
    private var editedPaginationBooks: Set<UUID> = []
    private let diskCacheQueue = DispatchQueue(label: "com.watchandread.novel.typography.cache", qos: .utility)
    private let cacheDirectoryURL: URL
    
    private init() {
        let fm = FileManager.default
        let baseDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        var dir = baseDir.appendingPathComponent("NovelTypographyCache", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? dir.setResourceValues(resourceValues)
        self.cacheDirectoryURL = dir
    }
    
    private func chaptersCacheFileURL(for bookID: UUID) -> URL {
        cacheDirectoryURL.appendingPathComponent("chapters_\(bookID.uuidString).plist")
    }
    
    private func pagesCacheFileURL(for bookScopeKey: String) -> URL {
        cacheDirectoryURL.appendingPathComponent("pages_\(bookScopeKey).plist")
    }
    
    // [FIX-PAGINATION: 升级分页缓存版本至 v4，彻底淘汰旧版切半与漏字排版缓存并以新算法重建]
    public func paginationLayoutKey(
        containerSize: CGSize,
        fontSize: CGFloat,
        lineSpacing: CGFloat,
        typographyPreset: NovelTypographyPreset = .standard
    ) -> String {
        let w = Int(floor(max(containerSize.width, 60)))
        let h = Int(floor(max(containerSize.height, 40)))
        let fs = Int(round(fontSize * 10))
        let ls = Int(round(lineSpacing * 10))
        return "v4_\(w)x\(h)_\(fs)_\(ls)_p\(typographyPreset.rawValue)"
    }
    // [END FIX-PAGINATION]
    
    /// 获取已缓存的章节列表（优先命中内存，冷启动未在内存时直接同步读取沙盒持久化二进制缓存）
    public func cachedChapters(for bookID: UUID) -> [NovelChapter]? {
        cacheLock.lock()
        if let inMemory = chapterCache[bookID], !inMemory.isEmpty {
            cacheLock.unlock()
            return inMemory
        }
        cacheLock.unlock()
        
        let fileURL = chaptersCacheFileURL(for: bookID)
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              !data.isEmpty,
              let decoded = try? PropertyListDecoder().decode([NovelChapter].self, from: data),
              !decoded.isEmpty else {
            return nil
        }
        
        cacheLock.lock()
        chapterCache[bookID] = decoded
        cacheLock.unlock()
        return decoded
    }
    
    /// 存储章节列表至内存并异步持久化到沙盒磁盘（冷启动永久保留）
    public func storeCachedChapters(_ chapters: [NovelChapter], for bookID: UUID) {
        guard !chapters.isEmpty else { return }
        cacheLock.lock()
        chapterCache[bookID] = chapters
        cacheLock.unlock()
        
        let fileURL = chaptersCacheFileURL(for: bookID)
        diskCacheQueue.async {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            if let data = try? encoder.encode(chapters) {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }
    
    /// 后台预热书架上小说的章节缓存（App 启动进入书架时静默将磁盘缓存预热至内存）
    public func prewarmCache(for bookIDs: [UUID]) {
        guard !bookIDs.isEmpty else { return }
        diskCacheQueue.async { [weak self] in
            guard let self else { return }
            for id in bookIDs {
                _ = self.cachedChapters(for: id)
            }
        }
    }
    
    /// 删除某本小说时清理其对应的内存与磁盘排版缓存
    public func removeCache(for bookID: UUID) {
        let prefix = bookID.uuidString
        cacheLock.lock()
        chapterCache.removeValue(forKey: bookID)
        let keysToRemove = paginationCache.keys.filter { $0.hasPrefix(prefix) }
        for k in keysToRemove {
            paginationCache.removeValue(forKey: k)
            loadedDiskPaginationKeys.remove(k)
        }
        cacheLock.unlock()
        
        let chapterFile = chaptersCacheFileURL(for: bookID)
        let dirURL = cacheDirectoryURL
        diskCacheQueue.async {
            let fm = FileManager.default
            try? fm.removeItem(at: chapterFile)
            if let files = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil) {
                for file in files where file.lastPathComponent.hasPrefix("pages_\(prefix)_") {
                    try? fm.removeItem(at: file)
                }
            }
        }
    }
    
    /// 清除某本书的分页排版缓存（例如正文进行了修正替换后）
    public func invalidatePaginationCache(for bookID: UUID) {
        let prefix = bookID.uuidString
        cacheLock.lock()
        editedPaginationBooks.insert(bookID)
        let keysToRemove = paginationCache.keys.filter { $0.hasPrefix(prefix) }
        for k in keysToRemove {
            paginationCache.removeValue(forKey: k)
            loadedDiskPaginationKeys.remove(k)
        }
        cacheLock.unlock()
        
        let dirURL = cacheDirectoryURL
        diskCacheQueue.async {
            let fm = FileManager.default
            if let files = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil) {
                for file in files where file.lastPathComponent.hasPrefix("pages_\(prefix)_") {
                    try? fm.removeItem(at: file)
                }
            }
        }
    }
    
    // MARK: - 1. 智能编码检测与解码
    /// 智能检测本地文本或 EPUB/ZIP 容器编码并解析为字符串 (支持 EPUB, UTF-8, GB18030/GBK, Big5, UTF-16, ISO-Latin-1)
    // [AUDIT-FIX-S17: 归档文件损坏或提取失败时明确报错，严禁回退二进制数据至 Latin-1 产生乱码]
    /// 智能检测本地文本或 EPUB/ZIP 容器编码并解析为字符串 (支持 EPUB, UTF-8, GB18030/GBK, Big5, UTF-16, ISO-Latin-1)
    public func decodeText(from data: Data) -> String {
        // 0. 检测是否为 EPUB / ZIP 压缩归档容器 (PK\x03\x04)
        if data.count >= 4,
           data[0] == 0x50, data[1] == 0x4B, data[2] == 0x03, data[3] == 0x04 {
            if let epubText = extractEpubOrZipText(from: data), !epubText.isEmpty {
                return epubText
            }
            return "【EPUB/ZIP 解析失败】该归档文件已损坏或未包含可读的文本/XHTML章节，请核对文件完整性。"
        }
        return decodeRawText(from: data)
    }
    // [END AUDIT-FIX-S17]
    
    private func decodeRawText(from data: Data) -> String {
        // 1. 尝试 UTF-8
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        
        // 2. 尝试 GB18030 (包含 GBK 与 GB2312，覆盖 99% 的中文网络小说 TXT)
        let gb18030Encoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        )
        if let text = String(data: data, encoding: gb18030Encoding) {
            return text
        }
        
        // 3. 尝试 Big5 (繁体中文)
        let big5Encoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))
        )
        if let text = String(data: data, encoding: big5Encoding) {
            return text
        }
        
        // 4. 尝试 UTF-16
        if let text = String(data: data, encoding: .utf16) {
            return text
        }
        if let text = String(data: data, encoding: .utf16LittleEndian) {
            return text
        }
        if let text = String(data: data, encoding: .utf16BigEndian) {
            return text
        }
        
        // 5. 兜底 ISO Latin 1
        if let text = String(data: data, encoding: .isoLatin1) {
            return text
        }
        
        return "【解码警告】无法识别该文件的编码格式，请转换为标准 UTF-8 编码文本重试。"
    }
    
    /// 提取 EPUB 或 ZIP 压缩包中的 XHTML / HTML / TXT 章节正文并净化为纯文本
    private func extractEpubOrZipText(from data: Data) -> String? {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("epub_\(UUID().uuidString).epub")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        do {
            try data.write(to: tempURL, options: .atomic)
            let entries = try ZipArchiveExtractor.listEntries(from: tempURL)
            let validExts: Set<String> = ["xhtml", "html", "htm", "txt", "md", "xml"]
            let rawContentEntries = entries
                .filter { entry in
                    guard !entry.isDirectory && !entry.isHiddenOrSystem else { return false }
                    let lowerName = entry.filename.lowercased()
                    if lowerName.contains("meta-inf") || lowerName.hasSuffix("toc.ncx") || lowerName.hasSuffix("content.opf") || lowerName.hasSuffix("nav.xhtml") {
                        return false
                    }
                    let ext = (lowerName as NSString).pathExtension
                    return validExts.contains(ext)
                }
            
            // [AUDIT-FIX-S17: 依据 EPUB OPF package/spine 顺序重排内容章节，未定义 spine 时降级为文件名排序]
            let contentEntries = resolveSpineOrderedEntries(from: rawContentEntries, allEntries: entries, tempURL: tempURL)
            // [END AUDIT-FIX-S17]
            
            guard !contentEntries.isEmpty else { return nil }
            var sections: [String] = []
            for (idx, entry) in contentEntries.enumerated() {
                guard let entryData = try? ZipArchiveExtractor.extractData(for: entry, from: tempURL),
                      !entryData.isEmpty else { continue }
                let rawStr = decodeRawText(from: entryData)
                let ext = (entry.filename as NSString).pathExtension.lowercased()
                if ext == "txt" || ext == "md" {
                    sections.append(rawStr)
                } else {
                    let stripped = stripHTMLToPlainText(rawStr, fallbackIndex: idx + 1)
                    if !stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        sections.append(stripped)
                    }
                }
            }
            let combined = sections.joined(separator: "\n\n")
            return combined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : combined
        } catch {
            return nil
        }
    }
    
    // [AUDIT-FIX-S17: 解析 EPUB content.opf 中的 spine 与 manifest 顺序，保证按原书阅读顺序排版章节]
    private func resolveSpineOrderedEntries(
        from contentEntries: [ZipEntryInfo],
        allEntries: [ZipEntryInfo],
        tempURL: URL
    ) -> [ZipEntryInfo] {
        guard let opfEntry = allEntries.first(where: { $0.filename.lowercased().hasSuffix(".opf") }),
              let opfData = try? ZipArchiveExtractor.extractData(for: opfEntry, from: tempURL),
              let opfString = String(data: opfData, encoding: .utf8) ?? String(data: opfData, encoding: .isoLatin1) else {
            return contentEntries.sorted { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
        }
        
        // 1. 解析 manifest 中的 id -> href 映射
        var idToHref: [String: String] = [:]
        let itemPattern = #"<item\s+[^>]*id=["']([^"']+)["'][^>]*href=["']([^"']+)["']|href=["']([^"']+)["'][^>]*id=["']([^"']+)["']"#
        if let regex = try? NSRegularExpression(pattern: itemPattern, options: .caseInsensitive) {
            let nsStr = opfString as NSString
            let matches = regex.matches(in: opfString, range: NSRange(location: 0, length: nsStr.length))
            for match in matches {
                var itemId = ""
                var itemHref = ""
                if match.range(at: 1).location != NSNotFound && match.range(at: 2).location != NSNotFound {
                    itemId = nsStr.substring(with: match.range(at: 1))
                    itemHref = nsStr.substring(with: match.range(at: 2))
                } else if match.range(at: 3).location != NSNotFound && match.range(at: 4).location != NSNotFound {
                    itemHref = nsStr.substring(with: match.range(at: 3))
                    itemId = nsStr.substring(with: match.range(at: 4))
                }
                if !itemId.isEmpty && !itemHref.isEmpty {
                    idToHref[itemId] = URL(fileURLWithPath: itemHref).lastPathComponent.lowercased()
                }
            }
        }
        
        // 2. 解析 spine 中的 itemref 顺序
        var spineOrderHrefs: [String] = []
        let spinePattern = #"<itemref\s+[^>]*idref=["']([^"']+)["']"#
        if let regex = try? NSRegularExpression(pattern: spinePattern, options: .caseInsensitive) {
            let nsStr = opfString as NSString
            let matches = regex.matches(in: opfString, range: NSRange(location: 0, length: nsStr.length))
            for match in matches {
                if match.range(at: 1).location != NSNotFound {
                    let idref = nsStr.substring(with: match.range(at: 1))
                    if let href = idToHref[idref] {
                        spineOrderHrefs.append(href)
                    }
                }
            }
        }
        
        guard !spineOrderHrefs.isEmpty else {
            return contentEntries.sorted { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
        }
        
        // 3. 按照 spine 顺序排列 entries，未在 spine 中的条目置于末尾按文件名排列
        var ordered: [ZipEntryInfo] = []
        var remaining = contentEntries
        
        for href in spineOrderHrefs {
            if let idx = remaining.firstIndex(where: { URL(fileURLWithPath: $0.filename).lastPathComponent.lowercased() == href }) {
                ordered.append(remaining.remove(at: idx))
            }
        }
        remaining.sort { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
        ordered.append(contentsOf: remaining)
        return ordered
    }
    // [END AUDIT-FIX-S17]
    
    private func stripHTMLToPlainText(_ html: String, fallbackIndex: Int) -> String {
        var working = html
        // 提取 <title> 或 <h1>/<h2> 作为章节标题（若正文尚未包含）
        var extractedHeading: String? = nil
        if let hMatch = working.range(of: #"<h[1-3][^>]*>(.*?)</h[1-3]>"#, options: [.regularExpression, .caseInsensitive]) {
            let rawH = String(working[hMatch]).replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawH.isEmpty { extractedHeading = rawH }
        }
        // 移除 <head>、<style>、<script> 块
        working = working.replacingOccurrences(of: #"(?is)<(head|style|script)[^>]*>.*?</\1>"#, with: "", options: .regularExpression)
        // 将块级结束标签转换为换行
        working = working.replacingOccurrences(of: #"(?i)</(p|div|h1|h2|h3|h4|li|tr|blockquote)>"#, with: "\n", options: .regularExpression)
        working = working.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        // 移除剩余 HTML 标签
        working = working.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        // 还原常见 HTML 实体
        working = working
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#160;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&ldquo;", with: "“")
            .replacingOccurrences(of: "&rdquo;", with: "”")
            .replacingOccurrences(of: "&mdash;", with: "——")
            .replacingOccurrences(of: "&hellip;", with: "……")
        let trimmed = working.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let heading = extractedHeading, !heading.isEmpty {
            if !trimmed.hasPrefix(heading) {
                return "第\(fallbackIndex)章 \(heading)\n\(trimmed)"
            }
        }
        return trimmed
    }
    
    // MARK: - 2. 开源阅读 (Legado) 智能多规则自适应分章引擎
    /// 参考开源阅读 (Legado) 的多规则打分与自动优选算法，拆分全本小说为结构化章节
    public func parseChapters(from fullText: String) -> [NovelChapter] {
        guard !fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return fallbackSingleChapter(fullText: fullText)
        }
        
        let cleanedFullText = normalizeLineBreaks(fullText)
        let nsString = cleanedFullText as NSString
        let totalLength = nsString.length
        
        // 针对每条规则进行扫描与打分，选出最契合该小说的最佳正则规则
        var bestRule: TxtChapterRule?
        var bestMatches: [NSTextCheckingResult] = []
        var highestScore: Double = -1.0
        
        for rule in defaultRules {
            guard let regex = try? NSRegularExpression(pattern: rule.pattern, options: []) else {
                continue
            }
            
            let matches = regex.matches(in: cleanedFullText, options: [], range: NSRange(location: 0, length: totalLength))
            guard matches.count >= 2 else {
                // 如果只匹配到 0 或 1 处，说明无法构成整书目录，直接跳过
                continue
            }
            
            let score = evaluateRuleScore(matches: matches, totalLength: totalLength, rulePriority: rule.priority)
            if score > highestScore {
                highestScore = score
                bestRule = rule
                bestMatches = matches
            }
        }
        
        // 如果打分达标（阈值 45 分），采用优选规则拆分；否则进入智能段落分卷兜底
        if highestScore >= 45.0, !bestMatches.isEmpty {
            self.lastMatchedRuleName = bestRule?.name
            return buildChaptersFromMatches(bestMatches, nsString: nsString)
        }
        
        self.lastMatchedRuleName = "智能段落分卷"
        
        return fallbackSmartChunkChapters(fullText: cleanedFullText)
    }
    
    /// Legado 启发式多维度规则打分器：综合章节数量、平均篇幅、方差平稳度及密度防误触
    private func evaluateRuleScore(matches: [NSTextCheckingResult], totalLength: Int, rulePriority: Int) -> Double {
        let count = matches.count
        guard count >= 2 else { return 0 }
        
        let avgLength = Double(totalLength) / Double(count)
        
        // 防误触：若平均每章不足 30 字，极大概率是误触了列表清单或短对话编号
        if avgLength < 30.0 {
            return 0.0
        }
        
        var score = Double(rulePriority)
        
        // 黄金篇幅奖励（中文小说每章字数普遍在 1200 ~ 9000 字之间，短篇小说在 200 ~ 1200 字之间）
        if avgLength >= 1000.0 && avgLength <= 10000.0 {
            score += 40.0
        } else if avgLength >= 400.0 && avgLength < 1000.0 {
            score += 25.0
        } else if avgLength >= 100.0 && avgLength < 400.0 {
            score += 15.0
        } else if avgLength > 30000.0 && count < 4 {
            score -= 15.0
        }
        
        // 章节总数平滑奖励（章节数越充足，置信度越高）
        score += min(Double(count) * 0.5, 30.0)
        
        // 篇幅方差平稳度检测（真实作者章节字数相对均匀，方差过大说明有误匹配）
        let sampleCount = min(count, 30)
        var lengths: [Double] = []
        for i in 0..<sampleCount {
            let start = matches[i].range.location + matches[i].range.length
            let end = (i + 1 < count) ? matches[i + 1].range.location : totalLength
            lengths.append(Double(max(end - start, 0)))
        }
        
        let mean = lengths.reduce(0, +) / Double(lengths.count)
        if mean > 0 {
            let variance = lengths.map { pow($0 - mean, 2) }.reduce(0, +) / Double(lengths.count)
            let stdDev = sqrt(variance)
            let cv = stdDev / mean // 变异系数
            if cv < 1.2 {
                score += 20.0 // 篇幅非常均匀，高置信度
            } else if cv > 3.0 {
                score -= 15.0 // 篇幅畸形不均，可能是零星误触
            }
        }
        
        return max(score, 0)
    }
    
    /// 将匹配区间切片为规范章节列表，并做排版净化与序言归纳
    private func buildChaptersFromMatches(_ matches: [NSTextCheckingResult], nsString: NSString) -> [NovelChapter] {
        var chapters: [NovelChapter] = []
        
        // 1. 处理序章/前言（第一章之前存在的文字，如作者感言、作品简介）
        let firstMatch = matches[0]
        if firstMatch.range.location > 0 {
            let preContent = nsString.substring(with: NSRange(location: 0, length: firstMatch.range.location))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if preContent.count >= 15 {
                let normalizedPre = normalizeContent(preContent)
                chapters.append(NovelChapter(id: 0, title: "序言 / 简介", content: normalizedPre))
            }
        }
        
        // 2. 依次切出每一个正规章节
        for index in 0..<matches.count {
            let match = matches[index]
            var rawTitle = nsString.substring(with: match.range).trimmingCharacters(in: .whitespacesAndNewlines)
            // 过滤标题行内部的多余换行与连续空格
            rawTitle = rawTitle.replacingOccurrences(of: #"[\r\n]+"#, with: " ", options: .regularExpression)
            rawTitle = rawTitle.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
            
            let contentStart = match.range.location + match.range.length
            let contentEnd = (index + 1 < matches.count) ? matches[index + 1].range.location : nsString.length
            
            let contentRange = NSRange(location: contentStart, length: max(contentEnd - contentStart, 0))
            let rawContent = nsString.substring(with: contentRange)
            
            // 净化排版：自动首行缩进两全角空格、移除首行重复标题、压缩多余空行
            let cleanContent = normalizeContent(rawContent, chapterTitle: rawTitle)
            
            chapters.append(NovelChapter(id: chapters.count, title: rawTitle, content: cleanContent))
        }
        
        return chapters.isEmpty ? fallbackSingleChapter(fullText: nsString as String) : chapters
    }
    
    // MARK: - 3. 正文排版净化与规范化 (Legado 净化与首行缩进准则)
    /// 对正文文本进行标准化排版清洗：
    /// - 自动补齐中文字体标准首行缩进两个全角空格（　　）
    /// - 消除正文首行重复打印章节标题的常见 TXT 瑕疵
    /// - 压缩多余的连续空白行
    public func normalizeContent(_ text: String, chapterTitle: String? = nil) -> String {
        let lines = text.components(separatedBy: "\n")
        var cleanedLines: [String] = []
        var hasSkippedTitleDuplicate = false
        
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                continue
            }
            
            // 检查首行是否与章节标题重复
            if !hasSkippedTitleDuplicate, let title = chapterTitle {
                if trimmed == title || trimmed.replacingOccurrences(of: " ", with: "") == title.replacingOccurrences(of: " ", with: "") {
                    hasSkippedTitleDuplicate = true
                    continue
                }
                hasSkippedTitleDuplicate = true
            }
            
            // 中文段落标准双全角空格首行缩进
            let indentedLine: String
            if trimmed.hasPrefix("\u{3000}\u{3000}") {
                indentedLine = trimmed
            } else if trimmed.hasPrefix("\u{3000}") {
                indentedLine = "\u{3000}" + trimmed
            } else {
                indentedLine = "\u{3000}\u{3000}" + trimmed
            }
            
            cleanedLines.append(indentedLine)
        }
        
        // 段落间以单换行分隔，由 CoreText/SwiftUI paragraphSpacing 控制垂直段间距
        return cleanedLines.joined(separator: "\n")
    }
    
    private func normalizeLineBreaks(_ text: String) -> String {
        return text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }
    
    private func fallbackSingleChapter(fullText: String) -> [NovelChapter] {
        let clean = normalizeContent(fullText)
        return [NovelChapter(id: 0, title: "全文", content: clean)]
    }
    
    // MARK: - 4. 智能段落感知分卷 (无正则匹配时的无损平滑分卷)
    /// 绝不截断正文中文字句与段落，按自然段落边界优雅分割为逻辑分卷
    private func fallbackSmartChunkChapters(fullText: String) -> [NovelChapter] {
        var chapters: [NovelChapter] = []
        let targetChunkSize = 6000
        let paragraphs = fullText.components(separatedBy: "\n")
        
        var currentChunk: [String] = []
        var currentLength = 0
        var volumeIndex = 1
        
        for p in paragraphs {
            let trimmed = p.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            
            currentChunk.append(trimmed)
            currentLength += trimmed.count
            
            if currentLength >= targetChunkSize {
                let chunkText = normalizeContent(currentChunk.joined(separator: "\n"))
                chapters.append(NovelChapter(id: volumeIndex - 1, title: "第 \(volumeIndex) 卷", content: chunkText))
                currentChunk = []
                currentLength = 0
                volumeIndex += 1
            }
        }
        
        if !currentChunk.isEmpty {
            let chunkText = normalizeContent(currentChunk.joined(separator: "\n"))
            chapters.append(NovelChapter(id: volumeIndex - 1, title: "第 \(volumeIndex) 卷", content: chunkText))
        }
        
        return chapters.isEmpty ? fallbackSingleChapter(fullText: fullText) : chapters
    }
    
    // MARK: - 5. 开源阅读 (Legado) 级精准自适应分页排版引擎
    /// 根据当前容器尺寸、字号与行距，将一段章节文本精确分割为无截断、无掉字的连续页面数组。
    /// 测量属性与渲染视图 100% 绝对一致，且自带内存 + 磁盘双层排版缓存，排版一次后永久缓存。
    public func paginate(
        chapter: NovelChapter,
        bookID: UUID? = nil,
        containerSize: CGSize,
        fontSize: CGFloat,
        lineSpacing: CGFloat,
        typographyPreset: NovelTypographyPreset = .standard
    ) -> [String] {
        guard containerSize.width > 50 && containerSize.height > 50 && !chapter.content.isEmpty else {
            return [chapter.content]
        }
        
        let layoutKey = paginationLayoutKey(
            containerSize: containerSize,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            typographyPreset: typographyPreset
        )
        
        if let bookID {
            let scopeKey = "\(bookID.uuidString)_\(layoutKey)"
            
            // 1. 优先命中内存分页缓存
            cacheLock.lock()
            if let bookMap = paginationCache[scopeKey], let cachedPages = bookMap[chapter.id], !cachedPages.isEmpty {
                cacheLock.unlock()
                return cachedPages
            }
            let needsDiskLoad = !editedPaginationBooks.contains(bookID) && !loadedDiskPaginationKeys.contains(scopeKey)
            cacheLock.unlock()
            
            // 2. 冷启动首次查询该排版规格时，从沙盒持久化二进制缓存中读取
            if needsDiskLoad {
                let fileURL = pagesCacheFileURL(for: scopeKey)
                var loadedMap: [Int: [String]] = [:]
                if FileManager.default.fileExists(atPath: fileURL.path),
                   let data = try? Data(contentsOf: fileURL),
                   !data.isEmpty,
                   let decoded = try? PropertyListDecoder().decode([Int: [String]].self, from: data) {
                    loadedMap = decoded
                }
                cacheLock.lock()
                loadedDiskPaginationKeys.insert(scopeKey)
                var currentMap = paginationCache[scopeKey] ?? [:]
                for (k, v) in loadedMap where !editedPaginationBooks.contains(bookID) && currentMap[k] == nil {
                    currentMap[k] = v
                }
                paginationCache[scopeKey] = currentMap
                if let diskHit = currentMap[chapter.id], !diskHit.isEmpty {
                    cacheLock.unlock()
                    return diskHit
                }
                cacheLock.unlock()
            }
            
            // 3. 首次排版该章节：执行 CoreText 精准分页并写入内存 + 磁盘持久化缓存
            let computed = paginate(
                text: chapter.content,
                containerSize: containerSize,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                typographyPreset: typographyPreset
            )
            
            cacheLock.lock()
            var updatedMap = paginationCache[scopeKey] ?? [:]
            updatedMap[chapter.id] = computed
            // 磁盘最多保留当前阅读章节附近的 40 个章节分页快照，兼顾 0ms 秒开与轻量磁盘体积
            if updatedMap.count > 40 {
                let targetID = chapter.id
                let keepKeys = updatedMap.keys.sorted { abs($0 - targetID) < abs($1 - targetID) }.prefix(32)
                let keepSet = Set(keepKeys)
                updatedMap = updatedMap.filter { keepSet.contains($0.key) }
            }
            paginationCache[scopeKey] = updatedMap
            let snapshotToSave = updatedMap
            cacheLock.unlock()
            
            let fileURL = pagesCacheFileURL(for: scopeKey)
            diskCacheQueue.async {
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                if let data = try? encoder.encode(snapshotToSave) {
                    try? data.write(to: fileURL, options: .atomic)
                }
            }
            return computed
        }
        
        return paginate(
            text: chapter.content,
            containerSize: containerSize,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            typographyPreset: typographyPreset
        )
    }
    
    public func paginate(
        text: String,
        chapterTitle: String?,
        containerSize: CGSize,
        fontSize: CGFloat,
        lineSpacing: CGFloat,
        typographyPreset: NovelTypographyPreset = .standard
    ) -> [String] {
        return paginate(
            text: text,
            containerSize: containerSize,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            typographyPreset: typographyPreset
        )
    }
    
    #if canImport(UIKit)
    // [FIX-PAGINATION: 适配三大排版预设，行高对齐字体自然高度，移除引发 CoreText 长短文本分词排版宽度漂移的 NSKern]
    /// 统一生成分页测量与页面绘制共用的 NSAttributedString，确保测量与绘制 100% 同一套字体、行高、段距与对齐规则
    public func makePageAttributedString(
        text: String,
        fontSize: CGFloat,
        lineSpacing: CGFloat,
        typographyPreset: NovelTypographyPreset = .standard,
        textColor: UIColor = .black
    ) -> NSAttributedString {
        let baseFont = UIFont.systemFont(ofSize: fontSize, weight: .regular)
        let serifDescriptor = baseFont.fontDescriptor.withDesign(.serif) ?? baseFont.fontDescriptor
        let bodyFont = UIFont(descriptor: serifDescriptor, size: fontSize)
        
        let fontNaturalHeight = ceil(bodyFont.lineHeight)
        let exactLineHeight = max(ceil(fontSize * typographyPreset.lineHeightMultiple), fontNaturalHeight)
        let exactLineSpacing = round(fontSize * typographyPreset.lineSpacingRatio * 10) / 10
        let exactParagraphSpacing = round(fontSize * typographyPreset.paragraphSpacingRatio * 10) / 10
        
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.minimumLineHeight = exactLineHeight
        paragraphStyle.maximumLineHeight = exactLineHeight
        paragraphStyle.lineSpacing = exactLineSpacing
        paragraphStyle.paragraphSpacing = exactParagraphSpacing
        paragraphStyle.alignment = .justified
        paragraphStyle.lineBreakMode = .byWordWrapping
        
        return NSAttributedString(string: text, attributes: [
            .font: bodyFont,
            .paragraphStyle: paragraphStyle,
            .foregroundColor: textColor
        ])
    }
    // [END FIX-PAGINATION]
    #endif

    public func paginate(
        text: String,
        containerSize: CGSize,
        fontSize: CGFloat,
        lineSpacing: CGFloat,
        typographyPreset: NovelTypographyPreset = .standard
    ) -> [String] {
        guard containerSize.width > 50 && containerSize.height > 50 && !text.isEmpty else {
            return [text]
        }
        
        #if canImport(CoreText) && canImport(UIKit)
        // 向下取整可打印宽高，杜绝浮点数亚像素舍入误差
        let printWidth = floor(max(containerSize.width, 60))
        let printHeight = floor(max(containerSize.height, 40))
        let path = CGMutablePath()
        path.addRect(CGRect(x: 0, y: 0, width: printWidth, height: printHeight))
        
        var pages: [String] = []
        var textPos = 0
        let fullNSString = text as NSString
        let totalLength = fullNSString.length
        
        // [FIX-PAGINATION: 基于局部页面视口分块排版 (Chunk-based Framing)，彻底根除跨页漏字与末行切半]
        // 每次取当前游标起最多 3000 字符的独立文本块排版单页，使分页测量状态与单页绘制状态从 location 0 起 100% 绝对一致，
        // 彻底根除因长章节排版状态与单页排版状态不一致导致的末行折行溢出和两页间漏字问题。
        while textPos < totalLength {
            // 跳过分页边界处紧邻的换行符，避免新页第一行被空换行占据且保证跨页字数 100% 严丝合缝
            while textPos < totalLength {
                let ch = fullNSString.character(at: textPos)
                if ch == 10 || ch == 13 {
                    textPos += 1
                } else {
                    break
                }
            }
            if textPos >= totalLength {
                break
            }
            
            let chunkLength = min(3000, totalLength - textPos)
            let chunkStr = fullNSString.substring(with: NSRange(location: textPos, length: chunkLength))
            let chunkAttr = makePageAttributedString(
                text: chunkStr,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                typographyPreset: typographyPreset
            )
            let chunkFramesetter = CTFramesetterCreateWithAttributedString(chunkAttr as CFAttributedString)
            let chunkFrame = CTFramesetterCreateFrame(chunkFramesetter, CFRange(location: 0, length: 0), path, nil)
            let chunkLines = CTFrameGetLines(chunkFrame) as! [CTLine]
            
            guard !chunkLines.isEmpty else {
                let remainingSub = fullNSString.substring(from: textPos).trimmingCharacters(in: .whitespacesAndNewlines)
                if !remainingSub.isEmpty {
                    pages.append(remainingSub)
                }
                break
            }
            
            var origins = [CGPoint](repeating: .zero, count: chunkLines.count)
            CTFrameGetLineOrigins(chunkFrame, CFRange(location: 0, length: 0), &origins)
            
            // CoreText 坐标系下，origin.y 为基线距离容器底部的距离，行底最低点为 origin.y - descent。
            // 若 origin.y - descent < 2.0，说明该行下部超出 printHeight 容器，会被 UIKit 纵向截断为半行。
            // 此时必须将该行移入下一页作为首行展示，确保本页所有展示行 100% 完整无截断。
            var validLineCount = chunkLines.count
            while validLineCount > 1 {
                let lastIdx = validLineCount - 1
                let line = chunkLines[lastIdx]
                let origin = origins[lastIdx]
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                var leading: CGFloat = 0
                CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
                
                if origin.y - descent < 2.0 {
                    validLineCount -= 1
                } else {
                    break
                }
            }
            
            let lastLine = chunkLines[validLineCount - 1]
            let lastLineRange = CTLineGetStringRange(lastLine)
            let pageEndInChunk = lastLineRange.location + lastLineRange.length
            
            guard pageEndInChunk > 0 else {
                let visibleRange = CTFrameGetVisibleStringRange(chunkFrame)
                let advance = max(visibleRange.length, 1)
                let sub = fullNSString.substring(with: NSRange(location: textPos, length: min(advance, totalLength - textPos)))
                pages.append(sub)
                textPos += advance
                continue
            }
            
            let pageRange = NSRange(location: textPos, length: pageEndInChunk)
            var pageStr = fullNSString.substring(with: pageRange)
            while pageStr.hasSuffix("\n") || pageStr.hasSuffix("\r") {
                pageStr.removeLast()
            }
            if !pageStr.isEmpty {
                pages.append(pageStr)
            }
            
            textPos += pageEndInChunk
        }
        // [END FIX-PAGINATION]
        
        return pages.isEmpty ? [text] : pages
        #else
        // 非 UIKit 环境下启发式字符估算兜底
        let charsPerPage = max(Int((containerSize.width * containerSize.height) / (fontSize * (fontSize + lineSpacing) * 1.2)), 120)
        var pages: [String] = []
        var remaining = text
        while !remaining.isEmpty {
            if remaining.count <= charsPerPage {
                pages.append(remaining)
                break
            }
            let endIdx = remaining.index(remaining.startIndex, offsetBy: min(charsPerPage, remaining.count))
            pages.append(String(remaining[remaining.startIndex..<endIdx]))
            remaining = String(remaining[endIdx...])
        }
        return pages.isEmpty ? [text] : pages
        #endif
    }
}

