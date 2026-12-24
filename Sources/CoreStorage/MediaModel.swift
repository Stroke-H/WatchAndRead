import Foundation
import AVFoundation
import MediaPlayer
import CoreDesignSystem
import SwiftUI

public enum MediaType: String, CaseIterable, Sendable, Codable {
    case novel = "小说"
    case comic = "漫画"
    case video = "视频"
    case music = "音乐"
    
    public var iconName: String {
        switch self {
        case .novel: return "book.closed.fill"
        case .comic: return "photo.on.rectangle.angled"
        case .video: return "play.rectangle.fill"
        case .music: return "music.note"
        }
    }
    
    public var accentColor: Color {
        switch self {
        case .novel: return DSTheme.Colors.novelAccent
        case .comic: return DSTheme.Colors.comicAccent
        case .video: return DSTheme.Colors.videoAccent
        case .music: return DSTheme.Colors.musicAccent
        }
    }
}

/// Optional per-video player override. Nil keeps the existing smart player routing.
public enum VideoPlaybackRoute: String, Codable, Hashable, Sendable {
    case systemNative
}

public struct MediaItem: Identifiable, Sendable, Hashable, Codable {
    public var id: UUID
    public var type: MediaType
    public var title: String
    public var subtitle: String
    public var fileFormat: String
    public var fileSizeDescription: String
    public var progress: Double // 0.0 - 1.0
    public var progressDescription: String
    public var coverSymbol: String
    public var dateAdded: Date
    public var isFavorite: Bool
    
    // 真实本地文件与元数据
    public var localRelativePath: String?
    public var duration: Double // 时长（秒）
    public var coverImageData: Data? // 解析出的封面图片二进制
    public var bookmarkData: Data? // 网盘/外部安全访问书签 (支持流式直读免拷贝)
    public var isStreamMedia: Bool // 是否为流媒体/网盘直读
    public var videoPlaybackRoute: VideoPlaybackRoute? // 相册视频固定走系统原生播放器；nil 使用智能路由
    
    // VIDEO-RESUME-V1: Optional fields keep existing library manifests compatible.
    // IMPORT-DUPLICATE-V1: Preserve the source name before collision-safe sandbox renaming.
    public var importFileName: String?
    public var importSourceIdentifiers: [String]?
    public var videoPlaybackPosition: Double?
    public var videoPlaybackCompleted: Bool?

    // 小说/阅读类阅读记录与进度缓存
    public var lastReadChapter: Int? // 最后阅读章节索引 (0-based)
    public var lastReadPage: Int? // 最后阅读页码索引 (0-based)
    public var lastReadOffset: Int? // 最后阅读字符偏移量 (用于自适应排版)
    public var lastReadDate: Date? // 最近一次阅读时间
    
    public init(
        id: UUID = UUID(),
        type: MediaType,
        title: String,
        subtitle: String,
        fileFormat: String,
        fileSizeDescription: String,
        progress: Double = 0.0,
        progressDescription: String = "未开始",
        coverSymbol: String = "doc.fill",
        dateAdded: Date = Date(),
        isFavorite: Bool = false,
        localRelativePath: String? = nil,
        duration: Double = 0.0,
        coverImageData: Data? = nil,
        bookmarkData: Data? = nil,
        isStreamMedia: Bool = false,
        videoPlaybackRoute: VideoPlaybackRoute? = nil,
        videoPlaybackPosition: Double? = nil,
        videoPlaybackCompleted: Bool? = nil,
        lastReadChapter: Int? = nil,
        lastReadPage: Int? = nil,
        lastReadOffset: Int? = nil,
        lastReadDate: Date? = nil,
        importFileName: String? = nil,
        importSourceIdentifiers: [String]? = nil
    ) {
        self.id = id
        self.type = type
        self.title = title
        self.subtitle = subtitle
        self.fileFormat = fileFormat
        self.fileSizeDescription = fileSizeDescription
        self.progress = progress
        self.progressDescription = progressDescription
        self.coverSymbol = coverSymbol
        self.dateAdded = dateAdded
        self.isFavorite = isFavorite
        self.localRelativePath = localRelativePath
        self.duration = duration
        self.coverImageData = coverImageData
        self.bookmarkData = bookmarkData
        self.isStreamMedia = isStreamMedia
        self.videoPlaybackRoute = videoPlaybackRoute
        self.videoPlaybackPosition = videoPlaybackPosition
        self.videoPlaybackCompleted = videoPlaybackCompleted
        self.lastReadChapter = lastReadChapter
        self.lastReadPage = lastReadPage
        self.lastReadOffset = lastReadOffset
        self.lastReadDate = lastReadDate
        self.importFileName = importFileName
        self.importSourceIdentifiers = importSourceIdentifiers
    }
    
    /// 解析实际播放的物理文件 URL 或远程流媒体 URL (http/https/rtmp/rtsp/srt/网盘安全书签)
    // [AUDIT-FIX-S12: 统一扩展远程流媒体与网络共享协议支持，严防将网络协议当作本地 Documents 路径拼接]
    public var resolvedPlaybackURL: URL? {
        // 1. 若持有网盘安全访问书签，直接通过书签解出真实流媒体 URL
        if let bookmarkData {
            var isStale = false
            if let bookmarkedURL = (try? URL(resolvingBookmarkData: bookmarkData, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &isStale)) ??
                                   (try? URL(resolvingBookmarkData: bookmarkData, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale)) {
                return bookmarkedURL
            }
        }
        
        guard let localRelativePath else { return nil }
        
        // 2. 检测所有已支持的远程网络与串流协议 (http/https/rtmp/rtmps/rtsp/srt/ftp/sftp/smb/webdav/dav)
        if let parsedURL = URL(string: localRelativePath),
           let scheme = parsedURL.scheme?.lowercased(),
           !scheme.isEmpty, scheme != "file" {
            let supportedSchemes: Set<String> = [
                "http", "https", "rtmp", "rtmps", "rtsp", "srt",
                "ftp", "sftp", "smb", "webdav", "dav"
            ]
            if supportedSchemes.contains(scheme) || isStreamMedia {
                return parsedURL
            }
        }
        // [END AUDIT-FIX-S12]
        
        // 3. 本地沙盒相对路径
        let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        if let docURL = documentsURL?.appendingPathComponent(localRelativePath) {
            if FileManager.default.fileExists(atPath: docURL.path) {
                return docURL
            }
            // 容错：尝试在 Documents 根目录匹配同名文件
            let filename = URL(fileURLWithPath: localRelativePath).lastPathComponent
            if let fallbackURL = documentsURL?.appendingPathComponent(filename),
               FileManager.default.fileExists(atPath: fallbackURL.path) {
                return fallbackURL
            }
            return docURL
        }
        return nil
    }
    
    /// 兼容旧属性访问
    public var resolvedFileURL: URL? {
        resolvedPlaybackURL
    }
}

// MARK: - [MEDIA-EXCLUSION-V3: START] 音乐与视频的统一播放权和系统媒体控制
public enum MediaPlaybackSource: Sendable, Equatable {
    case music
    case video
    case narration
}

public enum MediaPlaybackCommand: Sendable {
    case play, pause, toggle, next, previous
    case seek(Double)
    case skip(Double)
    case rate(Float)
}

@MainActor
public final class MediaPlaybackCoordinator {
    public static let shared = MediaPlaybackCoordinator()
    public private(set) var activeSource: MediaPlaybackSource?
    public private(set) var preferredSource: MediaPlaybackSource?

    private struct Handlers {
        let pause: () -> Void
        let command: (MediaPlaybackCommand) -> Void
        let refreshInfo: () -> Void
    }
    private var music: Handlers?
    private var video: Handlers?
    private var narration: Handlers?
    private var applicationAudioSessionActive = false

    private init() {}

    public func register(
        _ source: MediaPlaybackSource,
        pause: @escaping () -> Void,
        command: @escaping (MediaPlaybackCommand) -> Void,
        refreshInfo: @escaping () -> Void
    ) {
        let handlers = Handlers(pause: pause, command: command, refreshInfo: refreshInfo)
        switch source {
        case .music: music = handlers
        case .video: video = handlers
        case .narration: narration = handlers
        }
        refreshRemoteCommands()
    }

    // READER-SPEECH-V1: A reader-scoped source must leave no stale remote handlers.
    public func unregister(_ source: MediaPlaybackSource) {
        release(source)
        switch source {
        case .music: music = nil
        case .video: video = nil
        case .narration: narration = nil
        }
        if preferredSource == source {
            preferredSource = nil
            #if os(iOS)
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            #endif
        }
        refreshRemoteCommands()
    }

    /// 先标记新主人，再同步暂停另一方；旧播放器不能关闭新主人的音频会话。
    public func claim(_ source: MediaPlaybackSource) {
        let changed = preferredSource != source
        activeSource = source
        preferredSource = source
        if source != .music { music?.pause() }
        if source != .video { video?.pause() }
        if source != .narration { narration?.pause() }
        #if os(iOS)
        if changed { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
        // READER-SPEECH-FREEZE-V2: Speech manages its own session on its worker queue.
        if source != .narration {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: source == .video ? .moviePlayback : .default)
                try session.setActive(true)
                applicationAudioSessionActive = true
            } catch {
                print("[MediaPlaybackCoordinator] 激活音频会话失败: \(error)")
            }
        }
        #endif
        refreshRemoteCommands()
    }

    public func release(_ source: MediaPlaybackSource, deactivateAudioSession: Bool = true) {
        guard activeSource == source else { return }
        activeSource = nil
        #if os(iOS)
        // A prior music/video session may still be active after handing playback to speech.
        // Release that existing session, but never initialize one just to stop narration.
        if deactivateAudioSession, applicationAudioSessionActive {
            do {
                try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                applicationAudioSessionActive = false
            } catch {
                print("[MediaPlaybackCoordinator] 释放音频会话失败: \(error)")
            }
        }
        #endif
    }

    public func ownsPlayback(_ source: MediaPlaybackSource) -> Bool {
        activeSource == source
    }

    /// 安装音乐与视频共用的唯一系统媒体命令路由。
    public func refreshRemoteCommands() {
        #if os(iOS)
        let center = MPRemoteCommandCenter.shared()
        let commands: [MPRemoteCommand] = [
            center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
            center.stopCommand, center.nextTrackCommand, center.previousTrackCommand,
            center.changePlaybackPositionCommand, center.skipForwardCommand,
            center.skipBackwardCommand, center.changePlaybackRateCommand
        ]
        for command in commands { command.removeTarget(nil) }
        let hasTarget = preferredSource == .music ? music != nil : preferredSource == .video ? video != nil : preferredSource == .narration && narration != nil
        for command in commands { command.isEnabled = hasTarget }
        center.changePlaybackRateCommand.isEnabled = hasTarget && preferredSource == .video
        center.nextTrackCommand.isEnabled = hasTarget && preferredSource == .music
        center.previousTrackCommand.isEnabled = hasTarget && preferredSource == .music
        center.changePlaybackPositionCommand.isEnabled = hasTarget && preferredSource != .narration
        center.skipForwardCommand.isEnabled = hasTarget && preferredSource != .narration
        center.skipBackwardCommand.isEnabled = hasTarget && preferredSource != .narration
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]
        center.changePlaybackRateCommand.supportedPlaybackRates = [0.5, 1, 1.5, 2]
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.dispatch(.play) }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.dispatch(.pause) }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.dispatch(.toggle) }
            return .success
        }
        center.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.dispatch(.pause) }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.dispatch(.next) }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.dispatch(.previous) }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let seconds = event.positionTime
            Task { @MainActor in self?.dispatch(.seek(seconds)) }
            return .success
        }
        center.skipForwardCommand.addTarget { [weak self] event in
            guard let event = event as? MPSkipIntervalCommandEvent else { return .commandFailed }
            let seconds = event.interval
            Task { @MainActor in self?.dispatch(.skip(seconds)) }
            return .success
        }
        center.skipBackwardCommand.addTarget { [weak self] event in
            guard let event = event as? MPSkipIntervalCommandEvent else { return .commandFailed }
            let seconds = event.interval
            Task { @MainActor in self?.dispatch(.skip(-seconds)) }
            return .success
        }
        center.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            let rate = event.playbackRate
            Task { @MainActor in self?.dispatch(.rate(rate)) }
            return .success
        }
        #endif
    }

    public func refreshNowPlayingInfo() {
        if preferredSource == .music { music?.refreshInfo() }
        if preferredSource == .video { video?.refreshInfo() }
        if preferredSource == .narration { narration?.refreshInfo() }
    }

    private func dispatch(_ command: MediaPlaybackCommand) {
        if preferredSource == .music { music?.command(command) }
        if preferredSource == .video { video?.command(command) }
        if preferredSource == .narration { narration?.command(command) }
    }
}
// [MEDIA-EXCLUSION-V3: END]

// MARK: - 视频分组与文件夹模型 (VideoGroup)
public struct VideoGroup: Identifiable, Sendable, Hashable, Codable {
    public var id: UUID
    public var title: String
    public var dateCreated: Date
    public var videoIDs: [UUID]
    
    public init(
        id: UUID = UUID(),
        title: String,
        dateCreated: Date = Date(),
        videoIDs: [UUID] = []
    ) {
        self.id = id
        self.title = title
        self.dateCreated = dateCreated
        self.videoIDs = videoIDs
    }
}

