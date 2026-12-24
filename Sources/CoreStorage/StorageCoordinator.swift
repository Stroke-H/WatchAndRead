import SwiftUI
import Observation
import Foundation
import CoreDesignSystem
#if canImport(UIKit)
import UIKit
#endif

@Observable
public final class StorageCoordinator: @unchecked Sendable {
    public static let shared = StorageCoordinator()
    
    public var novelItems: [MediaItem] = []
    public var comicItems: [MediaItem] = []
    public var videoItems: [MediaItem] = []
    public var musicItems: [MediaItem] = []
    public var videoGroups: [VideoGroup] = []
    
    /// 最近阅读的小说 ID（用于小说首页置顶与角标显示）
    public var lastReadNovelID: UUID? = nil
    
    /// 近7天真实每日使用时长（小时），对应当前周的周一至周日（新的一周无数据时全为 0.0）
    public var weeklyStats: [MediaType: [Double]] = [
        .novel: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        .comic: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        .video: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        .music: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
    ]
    
    /// 按自然日 ("yyyy-MM-dd") 持久化的每日真实时长账本（小时），驱动整月热力图与跨周自动归零
    public var dailyStats: [String: [MediaType: Double]] = [:]
    
    /// 已读完/看完/听完的条目 ID 集合
    public var completedItemIDs: [MediaType: Set<UUID>] = [
        .novel: [],
        .comic: [],
        .video: [],
        .music: []
    ]
    
    private static let dayFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt
    }()
    
    /// 获取当前周（周一至周日）对应的 7 个日期 Key ("yyyy-MM-dd")
    public static func currentWeekDateKeys(referenceDate: Date = Date()) -> [String] {
        let cal = Calendar(identifier: .gregorian)
        let weekday = cal.component(.weekday, from: referenceDate)
        let daysFromMonday = (weekday + 5) % 7 // 周一=0 ... 周日=6
        let startOfToday = cal.startOfDay(for: referenceDate)
        guard let monday = cal.date(byAdding: .day, value: -daysFromMonday, to: startOfToday) else {
            return []
        }
        return (0..<7).compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: offset, to: monday) else { return nil }
            return dayFormatter.string(from: date)
        }
    }
    
    /// 获取当月每一天（1日 ~ 月末）的每日时长数组（小时），用于整月热力图展示
    public func currentMonthDailyHours(for type: MediaType, referenceDate: Date = Date()) -> [Double] {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month], from: referenceDate)
        guard let firstOfMonth = cal.date(from: comps),
              let range = cal.range(of: .day, in: .month, for: firstOfMonth) else {
            return []
        }
        return range.map { day -> Double in
            var dayComps = comps
            dayComps.day = day
            guard let date = cal.date(from: dayComps) else { return 0.0 }
            let key = Self.dayFormatter.string(from: date)
            return dailyStats[key]?[type] ?? 0.0
        }
    }
    
    /// 获取某个模块已读完/看完/听完的条目总数（合并历史完成记录与当前进度 >= 95% 的条目）
    public func completedCount(for type: MediaType) -> Int {
        var ids = completedItemIDs[type] ?? []
        let items: [MediaItem]
        switch type {
        case .novel: items = novelItems
        case .comic: items = comicItems
        case .video: items = videoItems
        case .music: items = musicItems
        }
        for item in items where item.progress >= 0.95 {
            ids.insert(item.id)
        }
        return ids.count
    }
    
    /// 标记某个条目已读完/看完/听完
    public func markItemCompleted(id: UUID, type: MediaType) {
        var set = completedItemIDs[type] ?? []
        if !set.contains(id) {
            set.insert(id)
            completedItemIDs[type] = set
            saveData()
        }
    }
    
    /// 获取某个模块的累计总专注时长（小时）
    public func totalDurationHours(for type: MediaType) -> Double {
        let dailySum = dailyStats.values.reduce(0.0) { partial, map in
            partial + (map[type] ?? 0.0)
        }
        return max(dailySum, weeklyTotalHours(for: type))
    }
    
    public func weeklyTotalHours(for type: MediaType) -> Double {
        weeklyStats[type]?.reduce(0, +) ?? 0.0
    }
    
    public func weeklyHoursString(for type: MediaType) -> String {
        let total = weeklyTotalHours(for: type)
        if total < 0.1 && total > 0 {
            return "<0.1h"
        }
        return String(format: "%.1fh", total)
    }
    
    /// 根据 dailyStats 刷新当前周（周一～周日）的 weeklyStats，确保新的一周无数据时全为 0.0
    private func refreshCurrentWeekStatsFromLedger() {
        let weekKeys = Self.currentWeekDateKeys()
        guard weekKeys.count == 7 else { return }
        for type in MediaType.allCases {
            weeklyStats[type] = weekKeys.map { key in
                dailyStats[key]?[type] ?? 0.0
            }
        }
        syncStatsSnapshotsToUserDefaults()
    }
    
    private func syncStatsSnapshotsToUserDefaults() {
        let defaults = UserDefaults.standard
        for type in MediaType.allCases {
            defaults.set(completedCount(for: type), forKey: "stats_completed_\(type.rawValue)")
            defaults.set(totalDurationHours(for: type), forKey: "stats_total_hours_\(type.rawValue)")
            defaults.set(currentMonthDailyHours(for: type), forKey: "stats_monthly_hours_\(type.rawValue)")
        }
    }
    
    /// 记录真实使用时长（秒数）到今日日期与当前星期几（周一=0 ... 周日=6）
    public func recordUsage(seconds: Double, for type: MediaType) {
        guard seconds > 0 else { return }
        let now = Date()
        let todayKey = Self.dayFormatter.string(from: now)
        let additionalHours = seconds / 3600.0
        
        var dayMap = dailyStats[todayKey] ?? [:]
        dayMap[type, default: 0.0] += additionalHours
        dailyStats[todayKey] = dayMap
        
        refreshCurrentWeekStatsFromLedger()
        saveData()
    }
    
    private let manifestFileName = "watchandread_manifest.json"
    private let ioQueue = DispatchQueue(label: "com.watchandread.storage.io", qos: .utility)
    
    public init() {
        loadData()
    }
    
    /// 内部持久化清单存放于 Application Support 目录（不暴露给系统「文件」App，彻底避免切后台打开「文件」App 时 fileproviderd 扫描 Documents 目录引发的文件锁冲突）
    private var manifestURL: URL {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        if !fm.fileExists(atPath: appSupport.path) {
            try? fm.createDirectory(at: appSupport, withIntermediateDirectories: true)
        }
        return appSupport.appendingPathComponent(manifestFileName)
    }
    
    /// 旧版存放在 Documents 根目录下的清单路径（启动时自动迁移至 Application Support 并清理旧文件）
    private var legacyDocumentsManifestURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return documents.appendingPathComponent(manifestFileName)
    }
    
    /// 判断是否为内置默认演示条目（用于彻底清除工具内的默认小说、漫画、视频、音乐数据）
    public static func isBuiltInDefaultDemoItem(_ item: MediaItem) -> Bool {
        // [AUDIT-FIX-S03: 优先检查本地真实文件实体是否存在，若磁盘文件真实存在则绝不误判为演示条目]
        if let localPath = item.localRelativePath, !localPath.isEmpty {
            let docURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            if let fullURL = docURL?.appendingPathComponent(localPath), FileManager.default.fileExists(atPath: fullURL.path) {
                // 用户真实导入了同名或本地文件，不属于演示数据
                return false
            }
        }
        // [END AUDIT-FIX-S03]
        
        if item.fileSizeDescription.hasPrefix("内置") ||
           item.fileSizeDescription == "自适应流" ||
           item.fileSizeDescription == "官方流媒体" ||
           item.fileSizeDescription == "15.3 MB 流" {
            return true
        }
        let defaultTitles: Set<String> = [
            "朱自清散文精选 (公版名篇)",
            "鲁迅经典短篇集：呐喊选篇 (公版)",
            "世界经典短篇小说选 (公版译本)",
            "星际漫游：深空航行日志 (原创演示画册)",
            "水墨江南：四季风物志 (国风条漫演示)",
            "几何光影：视觉构图测试卷 (高清画册)",
            "大雄兔 Big Buck Bunny (CC-BY 开源动画)",
            "Apple 官方演示 (BipBop HLS)",
            "Sintel 开源动画短片 (W3C MP4)",
            "巴赫：C大调前奏曲 BWV 846 (古典公版)",
            "贝多芬：月光奏鸣曲 第一乐章 (古典公版)",
            "德彪西：月光 Clair de Lune (古典公版)"
        ]
        if defaultTitles.contains(item.title) {
            return true
        }
        let defaultStreamURLs: Set<String> = [
            "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
            "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8",
            "https://media.w3.org/2010/05/sintel/trailer.mp4"
        ]
        if let path = item.localRelativePath, defaultStreamURLs.contains(path) {
            return true
        }
        if item.localRelativePath == nil && item.bookmarkData == nil {
            return true
        }
        return false
    }
    
    // [AUDIT-FIX-S02: 建立本地数据清单灾备镜像，防止主清单损坏时空数据覆盖]
    private var manifestBackupURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("media_items.backup.json")
    }
    // [END AUDIT-FIX-S02]
    
    public func loadData() {
        let fm = FileManager.default
        let targetURL = manifestURL
        let legacyURL = legacyDocumentsManifestURL
        
        // 若旧版 Documents 下存在 manifest 文件，优先安全迁移至 Application Support 并移除 Documents 下的旧文件
        if !fm.fileExists(atPath: targetURL.path), fm.fileExists(atPath: legacyURL.path) {
            try? fm.moveItem(at: legacyURL, to: targetURL)
        } else if fm.fileExists(atPath: targetURL.path), fm.fileExists(atPath: legacyURL.path) {
            try? fm.removeItem(at: legacyURL)
        }
        
        let activeLoadURL = fm.fileExists(atPath: targetURL.path) ? targetURL : legacyURL
        var loadedManifest: ManifestDTO? = nil
        var didMigrate = (activeLoadURL == legacyURL)
        
        if fm.fileExists(atPath: activeLoadURL.path) {
            do {
                let data = try Data(contentsOf: activeLoadURL)
                loadedManifest = try JSONDecoder().decode(ManifestDTO.self, from: data)
            } catch {
                // [AUDIT-FIX-S02: 读取或解码失败时，绝不调用 loadMockData() 覆盖清空，保留原件并尝试从备份恢复]
                print("[StorageCoordinator] 主清单损坏或解码失败: \(error)，保留现场并尝试从备份镜像恢复...")
                let corruptURL = activeLoadURL.deletingPathExtension().appendingPathExtension("corrupt_\(Int(Date().timeIntervalSince1970)).json")
                try? fm.copyItem(at: activeLoadURL, to: corruptURL)
                
                if fm.fileExists(atPath: manifestBackupURL.path),
                   let backupData = try? Data(contentsOf: manifestBackupURL),
                   let backupManifest = try? JSONDecoder().decode(ManifestDTO.self, from: backupData) {
                    loadedManifest = backupManifest
                    print("[StorageCoordinator] 成功从本地只读灾备镜像恢复数据清单")
                } else {
                    print("[StorageCoordinator] 未找到有效备份镜像，中止数据覆盖，绝不写回空清单！")
                    return
                }
                // [END AUDIT-FIX-S02]
            }
        } else {
            // 首次安装启动，文件不存在
            loadMockData()
            refreshCurrentWeekStatsFromLedger()
            saveData()
            return
        }
        
        guard let manifest = loadedManifest else { return }
        
        let filteredNovels = manifest.novels.filter { !Self.isBuiltInDefaultDemoItem($0) }
        if filteredNovels.count != manifest.novels.count { didMigrate = true }
        self.novelItems = filteredNovels
        
        let filteredComics = manifest.comics.filter { !Self.isBuiltInDefaultDemoItem($0) }
        if filteredComics.count != manifest.comics.count { didMigrate = true }
        self.comicItems = filteredComics
        
        let filteredVideos = manifest.videos.filter { !Self.isBuiltInDefaultDemoItem($0) }
        if filteredVideos.count != manifest.videos.count { didMigrate = true }
        self.videoItems = filteredVideos
        
        // 读取视频分组
        let validVideoIDs = Set(filteredVideos.map { $0.id })
        var loadedGroups = manifest.videoGroups ?? []
        for i in 0..<loadedGroups.count {
            loadedGroups[i].videoIDs.removeAll { !validVideoIDs.contains($0) }
        }
        self.videoGroups = loadedGroups
        
        let filteredMusics = manifest.musics.filter { !Self.isBuiltInDefaultDemoItem($0) }
        if filteredMusics.count != manifest.musics.count { didMigrate = true }
        self.musicItems = filteredMusics
        
        // 读取每日真实时长账本与完成集合
        if let savedDaily = manifest.dailyStats {
            self.dailyStats = savedDaily
        } else if let savedWeekly = manifest.weeklyStats {
            // 平滑迁移当前周已产生的真实时长到 dailyStats
            let weekKeys = Self.currentWeekDateKeys()
            for (idx, key) in weekKeys.enumerated() {
                var dayMap: [MediaType: Double] = [:]
                for type in MediaType.allCases {
                    if let arr = savedWeekly[type], idx < arr.count, arr[idx] > 0 {
                        dayMap[type] = arr[idx]
                    }
                }
                if !dayMap.isEmpty {
                    self.dailyStats[key] = dayMap
                }
            }
            didMigrate = true
        }
        
        if let savedCompleted = manifest.completedItemIDs {
            self.completedItemIDs = savedCompleted
        }
        
        // 读取最近阅读小说记录
        if let savedLastReadID = UserDefaults.standard.string(forKey: "last_read_novel_id"),
           let uid = UUID(uuidString: savedLastReadID),
           novelItems.contains(where: { $0.id == uid }) {
            self.lastReadNovelID = uid
        } else {
            self.lastReadNovelID = novelItems.first(where: { $0.lastReadDate != nil })?.id
                ?? novelItems.first(where: { ($0.lastReadChapter ?? 0) > 0 || $0.progress > 0 })?.id
                ?? novelItems.first?.id
        }
        
        refreshCurrentWeekStatsFromLedger()
        
        if didMigrate {
            saveData()
            if fm.fileExists(atPath: legacyURL.path) {
                try? fm.removeItem(at: legacyURL)
            }
        }
    }
    
    public func saveData() {
        if let lastReadNovelID {
            UserDefaults.standard.set(lastReadNovelID.uuidString, forKey: "last_read_novel_id")
        } else {
            UserDefaults.standard.removeObject(forKey: "last_read_novel_id")
        }
        syncStatsSnapshotsToUserDefaults()
        
        // 主线程仅捕获轻量值类型数组快照，将耗时的 JSON 编码（含封面二进制）与原子写盘异步投递到后台队列
        let manifest = ManifestDTO(
            novels: novelItems,
            comics: comicItems,
            videos: videoItems,
            musics: musicItems,
            videoGroups: videoGroups,
            weeklyStats: weeklyStats,
            dailyStats: dailyStats,
            completedItemIDs: completedItemIDs
        )
        let targetURL = manifestURL
        let backupURL = manifestBackupURL
        ioQueue.async {
            do {
                let data = try JSONEncoder().encode(manifest)
                try data.write(to: targetURL, options: .atomic)
                // [AUDIT-FIX-S02: 同步持久化一份灾备镜像]
                try? data.write(to: backupURL, options: .atomic)
                // [END AUDIT-FIX-S02]
            } catch {
                print("[StorageCoordinator] 数据清单持久化失败: \(error)")
            }
        }
    }
    
    public static let defaultPublicDomainNovels: [MediaItem] = []
    public static let defaultPublicDomainComics: [MediaItem] = []
    public static let defaultStreamVideos: [MediaItem] = []
    public static let defaultPublicDomainMusics: [MediaItem] = []
    
    public func loadMockData() {
        self.novelItems = []
        self.comicItems = []
        self.videoItems = []
        self.musicItems = []
        self.lastReadNovelID = nil
    }
    
    // IMPORT-DUPLICATE-V1: All user import channels await the same admission decision.
    @MainActor @discardableResult
    public func importItem(_ item: MediaItem, discardFileIfDeclined: Bool = false) async -> Bool {
        if let existing = similarImportedItem(to: item) {
            let approved = await ImportDuplicateConfirmation.ask(
                fileName: item.importFileName ?? importDisplayName(item), existingTitle: existing.title
            )
            guard approved else {
                if discardFileIfDeclined { discardUnregisteredImport(item) }
                return false
            }
        }
        guard !Task.isCancelled else {
            if discardFileIfDeclined { discardUnregisteredImport(item) }
            return false
        }
        addItem(item)
        return true
    }

    @MainActor @discardableResult
    public func importItems(_ items: [MediaItem], discardFileIfDeclined: Bool = false,
                            stagedCopyIDs: Set<UUID> = []) async -> [MediaItem] {
        var accepted: [MediaItem] = []
        for item in items {
            var approved = !Task.isCancelled
            if approved, let existing = similarImportedItem(to: item, additional: accepted) {
                approved = await ImportDuplicateConfirmation.ask(
                    fileName: item.importFileName ?? importDisplayName(item), existingTitle: existing.title
                )
            }
            if approved && !Task.isCancelled {
                accepted.append(item)
            } else if discardFileIfDeclined || stagedCopyIDs.contains(item.id) {
                discardUnregisteredImport(item, protecting: accepted)
            }
        }
        addItems(accepted)
        return accepted
    }

    private func importDisplayName(_ item: MediaItem) -> String {
        if item.fileFormat.uppercased() == "ALBUM" { return item.title }
        guard let path = item.localRelativePath, !path.isEmpty else { return item.title }
        if path.contains("://"), let url = URL(string: path) {
            return url.lastPathComponent.isEmpty ? item.title : url.lastPathComponent
        }
        return (path as NSString).lastPathComponent
    }

    private func importNameKey(_ item: MediaItem) -> String {
        // Photo albums have generated titles, not source filenames; compare picker identities below.
        if item.fileFormat.uppercased() == "ALBUM" && item.importFileName == nil { return "" }
        var name = item.importFileName ?? importDisplayName(item)
        name = (name as NSString).deletingPathExtension
        // Sandbox collision copies use “name (1)”; photo exports append a five-digit random ID.
        name = name.replacingOccurrences(of: #"\s*\([0-9]+\)$"#, with: "", options: .regularExpression)
        if item.type == .video && item.videoPlaybackRoute == .systemNative && item.importFileName == nil {
            name = name.replacingOccurrences(of: #"_[0-9a-fA-F]{5}$"#, with: "", options: .regularExpression)
        }
        return name.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .precomposedStringWithCanonicalMapping
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private func similarImportedItem(to item: MediaItem, additional: [MediaItem] = []) -> MediaItem? {
        let items: [MediaItem]
        switch item.type {
        case .novel: items = novelItems
        case .comic: items = comicItems
        case .video: items = videoItems
        case .music: items = musicItems
        }
        let candidates = items + additional.filter { $0.type == item.type }
        if let identifiers = item.importSourceIdentifiers, !identifiers.isEmpty,
           let match = candidates.first(where: {
               $0.id != item.id && $0.importSourceIdentifiers.map { Set($0) == Set(identifiers) } == true
           }) { return match }
        let key = importNameKey(item)
        guard !key.isEmpty else { return nil }
        return candidates.first { $0.id != item.id && importNameKey($0) == key }
    }

    // Only newly staged, unreferenced files may be removed on cancellation. Shared/scanned sources opt out.
    private func discardUnregisteredImport(_ item: MediaItem, protecting stagedItems: [MediaItem] = []) {
        guard !item.isStreamMedia, item.bookmarkData == nil,
              let path = item.localRelativePath, !path.contains("://"), !path.hasPrefix("/") else { return }
        let allItems = novelItems + comicItems + videoItems + musicItems + stagedItems
        guard !allItems.contains(where: { $0.localRelativePath == path }) else { return }
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = docs.appendingPathComponent(path).standardizedFileURL
        guard url.path.hasPrefix(docs.standardizedFileURL.path + "/"), url != docs else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func addItem(_ item: MediaItem) {
        switch item.type {
        case .novel: novelItems.insert(item, at: 0)
        case .comic: comicItems.insert(item, at: 0)
        case .video: videoItems.insert(item, at: 0)
        case .music: musicItems.insert(item, at: 0)
        }
        saveData()
    }
    
    /// 批量入库（合并为单次状态变更与单次磁盘持久化，避免多文件导入时高频触发列表重绘与写盘）
    private func addItems(_ items: [MediaItem]) {
        guard !items.isEmpty else { return }
        for item in items.reversed() {
            switch item.type {
            case .novel: novelItems.insert(item, at: 0)
            case .comic: comicItems.insert(item, at: 0)
            case .video: videoItems.insert(item, at: 0)
            case .music: musicItems.insert(item, at: 0)
            }
        }
        saveData()
    }
    
    /// 首次点开小说完成分章后，回写精确的章节数与字数到书架副标题
    public func updateNovelMetadataAfterParse(id: UUID, totalChapters: Int, totalWords: Int) {
        guard let idx = novelItems.firstIndex(where: { $0.id == id }) else { return }
        let wordsDesc = totalWords > 10000 ? "\(totalWords / 10000) 万字" : "\(totalWords) 字"
        let parsedDesc = "共 \(max(totalChapters, 1)) 章 · \(wordsDesc)"
        let currentSub = novelItems[idx].subtitle
        let prefix: String
        if let dotRange = currentSub.range(of: " · ") {
            prefix = String(currentSub[..<dotRange.lowerBound])
        } else {
            prefix = "本地导入"
        }
        let updatedSubtitle = "\(prefix) · \(parsedDesc)"
        if novelItems[idx].subtitle != updatedSubtitle {
            novelItems[idx].subtitle = updatedSubtitle
            saveData()
        }
    }
    
    public func removeItem(_ item: MediaItem) {
        if item.type == .novel && lastReadNovelID == item.id {
            lastReadNovelID = nil
        }
        switch item.type {
        case .novel: novelItems.removeAll { $0.id == item.id }
        case .comic: comicItems.removeAll { $0.id == item.id }
        case .video:
            videoItems.removeAll { $0.id == item.id }
            for idx in 0..<videoGroups.count {
                videoGroups[idx].videoIDs.removeAll { $0 == item.id }
            }
        case .music: musicItems.removeAll { $0.id == item.id }
        }
        // [AUDIT-FIX-S01: 检查是否还有其他媒体条目引用同一本地物理文件，避免关联共享时误删底层数据]
        let allRemaining = novelItems + comicItems + videoItems + musicItems
        let hasOtherReferences = allRemaining.contains { other in
            guard other.id != item.id else { return false }
            return other.localRelativePath != nil && other.localRelativePath == item.localRelativePath
        }
        
        // 如果为本地沙盒缓存文件且无其他条目引用，安全清理（网盘流媒体与外部书签不删除原文件）
        if !hasOtherReferences && !item.isStreamMedia, item.bookmarkData == nil, let localURL = item.resolvedFileURL, FileManager.default.fileExists(atPath: localURL.path) {
            let docURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            if let docPath = docURL?.path, localURL.path.hasPrefix(docPath) {
                try? FileManager.default.removeItem(at: localURL)
            }
        }
        // [END AUDIT-FIX-S01]
        
        // [AUDIT-FIX-S19: 漫画删除时同步安全清理按条目 ID 派生解压的目录缓存]
        if item.type == .comic {
            let docURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            if let extractedDir = docURL?.appendingPathComponent("Comics/Extracted/\(item.id.uuidString)") {
                if FileManager.default.fileExists(atPath: extractedDir.path) {
                    try? FileManager.default.removeItem(at: extractedDir)
                }
            }
        }
        // [END AUDIT-FIX-S19]
        saveData()
    }
    
    /// 记录最近阅读的小说，用于首页列表置顶第一行与显示角标
    public func recordNovelLastRead(id: UUID) {
        self.lastReadNovelID = id
        if let idx = novelItems.firstIndex(where: { $0.id == id }) {
            novelItems[idx].lastReadDate = Date()
        }
        saveData()
    }
    
    // MARK: - 小说观看/阅读进度持久化与双重缓存
    public func updateNovelProgress(
        id: UUID,
        chapterIndex: Int,
        pageIndex: Int,
        characterOffset: Int = 0,
        totalChapters: Int,
        totalPagesInChapter: Int,
        chapterTitle: String? = nil
    ) {
        guard let idx = novelItems.firstIndex(where: { $0.id == id }) else { return }
        
        let totalCh = max(totalChapters, 1)
        let totalPg = max(totalPagesInChapter, 1)
        let chapterRatio = Double(chapterIndex) / Double(totalCh)
        let pageRatio = (Double(pageIndex) / Double(totalPg)) / Double(totalCh)
        let isLastPageOfBook = (chapterIndex >= totalCh - 1) && (pageIndex >= totalPg - 1)
        let progress = isLastPageOfBook ? 1.0 : min(max(chapterRatio + pageRatio, 0.0), 1.0)
        let percent = min(Int(progress * 100), 100)
        
        let desc: String
        let cleanTitle = chapterTitle?
            .replacingOccurrences(of: #"[\r\n]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let title = cleanTitle, !title.isEmpty {
            desc = "\(title) · \(percent)%"
        } else {
            desc = "第 \(chapterIndex + 1) 章 · \(percent)%"
        }
        
        novelItems[idx].progress = progress
        novelItems[idx].progressDescription = desc
        novelItems[idx].lastReadChapter = chapterIndex
        novelItems[idx].lastReadPage = pageIndex
        novelItems[idx].lastReadOffset = characterOffset
        novelItems[idx].lastReadDate = Date()
        self.lastReadNovelID = id
        
        if progress >= 0.95 || isLastPageOfBook {
            var set = completedItemIDs[.novel] ?? []
            set.insert(id)
            completedItemIDs[.novel] = set
        }
        
        saveData()
        
        // 双重保险：使用 UserDefaults 同步高速缓存
        let key = "novel_progress_\(id.uuidString)"
        UserDefaults.standard.set([
            "chapterIndex": chapterIndex,
            "pageIndex": pageIndex,
            "characterOffset": characterOffset,
            "progress": progress,
            "description": desc,
            "updatedAt": Date().timeIntervalSince1970
        ], forKey: key)
    }
    
    public func getNovelProgress(for id: UUID) -> (chapterIndex: Int, pageIndex: Int, characterOffset: Int)? {
        // 1. 优先从内存列表查找
        if let item = novelItems.first(where: { $0.id == id }),
           let ch = item.lastReadChapter {
            let pg = item.lastReadPage ?? 0
            let off = item.lastReadOffset ?? 0
            return (ch, pg, off)
        }
        
        // 2. 从 UserDefaults 缓存中读取
        let key = "novel_progress_\(id.uuidString)"
        if let dict = UserDefaults.standard.dictionary(forKey: key),
           let ch = dict["chapterIndex"] as? Int {
            let pg = dict["pageIndex"] as? Int ?? 0
            let off = dict["characterOffset"] as? Int ?? 0
            return (ch, pg, off)
        }
        
        return nil
    }
    
    // MARK: - 视频分组与文件夹业务逻辑
    // VIDEO-LIBRARY-PROGRESS-V1: The player updates the shared record; callers batch persistence.
    @discardableResult
    public func updateVideoProgress(id: UUID, progress: Double, description: String, duration: Double, position: Double, completed: Bool) -> Bool {
        guard progress.isFinite, position.isFinite, position >= 0, duration.isFinite, duration > 0,
              let index = videoItems.firstIndex(where: { $0.id == id }) else { return false }
        var updated = videoItems[index]
        updated.progress = min(max(progress, 0), 1)
        updated.progressDescription = description
        updated.duration = duration
        updated.videoPlaybackPosition = min(position, duration)
        updated.videoPlaybackCompleted = completed
        if updated != videoItems[index] { videoItems[index] = updated }
        return true
    }

    @discardableResult
    public func createVideoGroup(title: String, videoIDs: [UUID] = []) -> VideoGroup {
        let group = VideoGroup(title: title, videoIDs: videoIDs)
        videoGroups.insert(group, at: 0)
        saveData()
        return group
    }
    
    public func updateVideoGroup(_ group: VideoGroup) {
        guard let idx = videoGroups.firstIndex(where: { $0.id == group.id }) else { return }
        videoGroups[idx] = group
        saveData()
    }
    
    public func removeVideoGroup(id: UUID) {
        videoGroups.removeAll { $0.id == id }
        saveData()
    }
    
    public func addVideos(_ ids: [UUID], to groupID: UUID) {
        guard let idx = videoGroups.firstIndex(where: { $0.id == groupID }) else { return }
        var current = videoGroups[idx].videoIDs
        for id in ids where !current.contains(id) {
            current.append(id)
        }
        videoGroups[idx].videoIDs = current
        saveData()
    }
    
    public func removeVideo(_ videoID: UUID, from groupID: UUID) {
        guard let idx = videoGroups.firstIndex(where: { $0.id == groupID }) else { return }
        videoGroups[idx].videoIDs.removeAll { $0 == videoID }
        saveData()
    }
    
    public func reorderVideos(in groupID: UUID, newVideoIDs: [UUID]) {
        guard let idx = videoGroups.firstIndex(where: { $0.id == groupID }) else { return }
        videoGroups[idx].videoIDs = newVideoIDs
        saveData()
    }
}

// 内部数据传输对象用于持久化
private struct ManifestDTO: Codable {
    var novels: [MediaItem]
    var comics: [MediaItem]
    var videos: [MediaItem]
    var musics: [MediaItem]
    var videoGroups: [VideoGroup]?
    var weeklyStats: [MediaType: [Double]]?
    var dailyStats: [String: [MediaType: Double]]?
    var completedItemIDs: [MediaType: Set<UUID>]?
}

// MARK: - 跨模块协同与画中画联动通知
public extension Notification.Name {
    // [READER-MEDIA-ACTIONS-V2] 由 App 宿主转发伴读音乐，小说模块不直接依赖音乐模块。
    static let requestReaderMusicPlayback = Notification.Name("WatchAndRead.requestReaderMusicPlayback")
    static let musicDidStartPlaying = Notification.Name("WatchAndRead.musicDidStartPlaying")
    static let videoDidStartPlaying = Notification.Name("WatchAndRead.videoDidStartPlaying")
    static let videoDidStartPiP = Notification.Name("WatchAndRead.videoDidStartPiP")
    static let videoRestoreFullScreen = Notification.Name("WatchAndRead.videoRestoreFullScreen")
    static let videoStopPiP = Notification.Name("WatchAndRead.videoStopPiP")
    static let requestVideoReimport = Notification.Name("WatchAndRead.requestVideoReimport")
    static let requestOpenSearchBar = Notification.Name("WatchAndRead.requestOpenSearchBar")
}

