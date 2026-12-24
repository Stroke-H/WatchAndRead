// APPLE-PLAYER-V1: Direct AVPlayer backend; no third-party playback implementation.
import SwiftUI
import Observation
import AVFoundation
import MediaPlayer
import CoreStorage
import CoreDesignSystem
#if canImport(UIKit)
import UIKit
#endif

public enum VideoAspectRatio: String, CaseIterable, Sendable {
    case fit = "自适应 16:9"
    case fill = "铺满全屏"
    
    #if canImport(UIKit)
    public var gravity: AVLayerVideoGravity {
        switch self {
        case .fit: return .resizeAspect
        case .fill: return .resizeAspectFill
        }
    }
    #endif
}

/// 播放主控按钮的三态枚举：播放中（显示暂停）、已暂停（显示播放）、已播完（显示重播）
public enum VideoPlayButtonState: String, Sendable, Equatable {
    case playing
    case paused
    case replay
    
    public var iconName: String {
        switch self {
        case .playing:
            return "pause.fill"
        case .paused:
            return "play.fill"
        case .replay:
            return "arrow.counterclockwise"
        }
    }
}

@Observable
@MainActor
public final class VideoPlayerEngine {
    public static let shared = VideoPlayerEngine()
    public private(set) var avPlayer: AVPlayer?
    public private(set) var currentFileURL: URL?
    public private(set) var playerToken = UUID()
    public private(set) var decodeMode: InfuseDecodeMode = .systemNative
    public var mediaSpecs: InfuseMediaSpecs?
    public let activeDecoderName = "Apple AVPlayer"
    // Compatibility field for existing controls; no hardware-decoder claim is made in UI.
    public let isUsingHardwareDecode = true
    public private(set) var liveDisplayFPS = 0.0
    public private(set) var liveVideoBitrateText = "-- Mbps"
    public private(set) var liveDroppedFrames = 0
    public private(set) var availableAudioTracks: [InfuseAudioTrackInfo] = []
    public private(set) var availableSubtitleTracks: [InfuseSubtitleTrackInfo] = []
    public private(set) var isSubtitlesEnabled = true
    public private(set) var selectedSubtitleID: String?
    public private(set) var externalSubtitleText = ""
    public var subtitleImportError: String?
    public var currentVideo: MediaItem?
    public private(set) var isPlaying = false
    public private(set) var isPlaybackEnded = false
    public var currentTime = 0.0
    public var duration = 0.0
    public var progress = 0.0
    public private(set) var playbackRate: Float = 1
    public var playButtonState: VideoPlayButtonState {
        isPlaybackEnded ? .replay : (isPlaying ? .playing : .paused)
    }
    public var aspectRatio: VideoAspectRatio = .fit
    public var isLocked = false
    public var errorMessage: String?
    public private(set) var isBuffering = false
    public private(set) var networkSpeedText = "等待系统缓冲"
    public var isAdjustingBrightness = false
    public var brightnessLevel = 0.5
    public var isAdjustingVolume = false
    public var volumeLevel = 0.75
    public var isAdjustingProgress = false
    public var targetProgressSeconds = 0.0
    public var progressDeltaSeconds = 0.0
    public private(set) var isFastForwarding = false
    private var rateBeforeFastForward: Float = 1
    public var isPiPActive = false { didSet { syncSurface() } }
    public var isFullScreenPresented = false { didSet { syncSurface() } }
    public var activeTabIndex = 0 { didSet { syncSurface() } }
    // Reader ownership belongs to the reader, not to a player item lifecycle.
    public var isReaderActive = false
    public var activeSurfaceSlot: VideoSurfaceSlot {
        if isFullScreenPresented && !isPiPActive { return .fullScreen }
        switch activeTabIndex {
        case 0: return .dockedNovel
        case 1: return .dockedComic
        default: return .floatingPiP
        }
    }
    public var topBarDecodeSummary: String {
        mediaSpecs?.topBarSummaryBadge ?? "Apple AVPlayer · \(currentVideo?.fileFormat ?? "VIDEO")"
    }
    private var wantsPlayback = false
    var shouldAutoplayVideo: Bool { wantsPlayback && MediaPlaybackCoordinator.shared.ownsPlayback(.video) }
    private var loadGeneration = 0
    // VIDEO-RESUME-V1: Do not autoplay or publish zero until the initial seek settles.
    private var initialPositionResolved = true
    private var isRestoringPosition = false
    private var pendingResumeSeconds = 0.0
    private var seekGeneration = 0
    private var loadTask: Task<Void, Never>?
    private var activeSecurityScopedURL: URL?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var notificationTokens: [NSObjectProtocol] = []
    @ObservationIgnored private var timeToken: Any?
    private var lastRecordedTime = 0.0
    private var accumulatedPlayedSeconds = 0.0
    @ObservationIgnored private var progressSaveTask: Task<Void, Never>?
    private var lastLibraryProgressSecond = -1
    private var hasObservedPlaybackPosition = false
    private var lastNowPlayingSecond = -1
    private var audioGroup: AVMediaSelectionGroup?
    private var subtitleGroup: AVMediaSelectionGroup?
    private var audioOptions: [Int32: AVMediaSelectionOption] = [:]
    private var subtitleOptions: [String: AVMediaSelectionOption] = [:]
    private struct CaptionCue {
        let start: Double
        let end: Double
        let text: String
    }
    private struct ExternalCaption {
        let id: String
        let name: String
        let cues: [CaptionCue]
    }
    private var externalCaptions: [ExternalCaption] = []

    private init() {
        MediaPlaybackCoordinator.shared.register(
            .video,
            pause: { [weak self] in self?.pause(deactivateAudioSession: false) },
            command: { [weak self] command in self?.handleRemoteCommand(command) },
            refreshInfo: { [weak self] in self?.updateNowPlayingInfo() }
        )
    }

    private func syncSurface() {
        #if canImport(UIKit)
        NativePlayerContainerView.syncActiveSlotAttachment()
        #endif
    }

    public func loadVideo(_ video: MediaItem, presentFullScreenOnReuse: Bool = true) {
        if currentVideo?.id == video.id,
           avPlayer?.currentItem != nil || (!initialPositionResolved && loadTask != nil),
           errorMessage == nil {
            if presentFullScreenOnReuse { isFullScreenPresented = true }
            play()
            return
        }
        cleanup(deactivateAudioSession: false)
        let savedVideo = StorageCoordinator.shared.videoItems.first(where: { $0.id == video.id }) ?? video
        currentVideo = savedVideo
        pendingResumeSeconds = resumePosition(for: savedVideo)
        initialPositionResolved = false
        isRestoringPosition = false
        currentTime = pendingResumeSeconds
        duration = savedVideo.duration.isFinite ? max(savedVideo.duration, 0) : 0
        progress = duration > 0 ? min(currentTime / duration, 1) : 0
        lastLibraryProgressSecond = -1
        hasObservedPlaybackPosition = false
        mediaSpecs = nil; playbackRate = 1; lastRecordedTime = 0
        errorMessage = nil; subtitleImportError = nil
        let generation = loadGeneration
        // VIDEO-STARTUP-V1: Return to SwiftUI before resolving files or activating audio.
        // A pause/another load during preparation must not start playback later.
        wantsPlayback = true
        isBuffering = true
        networkSpeedText = "正在加载"
        loadTask = Task { [weak self] in
            guard let self else { return }
            let url = await Task.detached(priority: .userInitiated) {
                savedVideo.resolvedPlaybackURL
            }.value
            guard self.loadGeneration == generation, !Task.isCancelled else { return }
            guard let url else {
                self.failPlayback("未找到视频文件，请重新关联片源。")
                return
            }
            guard InfuseSupportedFormats.canPlayURL(url) else {
                self.failPlayback("纯苹果播放器仅支持本地视频与 HTTP/HTTPS 媒体地址。此网络协议暂不支持。")
                return
            }
            if savedVideo.bookmarkData != nil, url.startAccessingSecurityScopedResource() {
                self.activeSecurityScopedURL = url
            }
            if url.isFileURL {
                let readable = await Task.detached(priority: .userInitiated) {
                    FileManager.default.isReadableFile(atPath: url.path) &&
                        ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 0
                }.value
                guard self.loadGeneration == generation, !Task.isCancelled else { return }
                guard readable else {
                    self.failPlayback("视频文件不存在、无法访问或尚未下载完成，请先下载到本机并重新关联片源。")
                    return
                }
            }
            self.currentFileURL = url
            let asset = AVURLAsset(url: url)
            do {
                let playable = try await asset.load(.isPlayable)
                guard self.loadGeneration == generation, !Task.isCancelled else { return }
                guard playable else { self.failPlayback("Apple 原生播放器无法播放此容器或编码。请使用兼容的 MOV/MP4 视频。原文件未被转码或删除。"); return }
                let item = AVPlayerItem(asset: asset)
                let player = AVPlayer(playerItem: item)
                player.volume = Float(self.volumeLevel)
                player.automaticallyWaitsToMinimizeStalling = true
                self.avPlayer = player
                self.playerToken = UUID()
                self.installObservers(player: player, item: item, generation: generation)
                if self.wantsPlayback { self.beginVideoPlayback() }
                self.restorePositionAndPlayIfReady()
                // Track menus and diagnostic metadata do not gate first-frame playback.
                await self.loadSelections(item: item, generation: generation)
                guard self.isCurrent(item, generation), !Task.isCancelled else { return }
                let specs = await InfuseMediaProbe.probe(url: url, using: asset)
                guard self.isCurrent(item, generation), !Task.isCancelled else { return }
                self.mediaSpecs = specs
                if let seconds = specs?.durationSeconds, seconds > 0 { self.duration = seconds }
            } catch {
                guard self.loadGeneration == generation, !Task.isCancelled else { return }
                self.failPlayback("视频加载失败：\(error.localizedDescription)")
            }
        }
        #if canImport(UIKit)
        brightnessLevel = Double(UIScreen.main.brightness)
        #endif
    }

    private func resumePosition(for video: MediaItem) -> Double {
        let legacyCompleted = video.progress >= 1 ||
            (video.progress <= 0 && StorageCoordinator.shared.completedItemIDs[.video]?.contains(video.id) == true)
        if video.videoPlaybackCompleted ?? legacyCompleted { return 0 }
        let seconds = video.videoPlaybackPosition ?? (video.progress * video.duration)
        return seconds.isFinite && seconds > 0 && seconds < Double(Int.max) ? seconds : 0
    }

    private func restorePositionAndPlayIfReady() {
        guard let player = avPlayer, let item = player.currentItem,
              item.status == .readyToPlay, errorMessage == nil else { return }
        if initialPositionResolved {
            if shouldAutoplayVideo { player.playImmediately(atRate: playbackRate) }
            return
        }
        guard !isRestoringPosition else { return }
        let total = item.duration.seconds
        if total.isFinite && total > 0 { duration = total }
        // An expired position (e.g. a replaced shorter file) starts a fresh viewing.
        let target = duration > 0 && pendingResumeSeconds >= duration ? 0 : pendingResumeSeconds
        if target <= 0 {
            initialPositionResolved = true
            currentTime = 0; progress = 0; lastRecordedTime = 0
            if shouldAutoplayVideo { player.playImmediately(atRate: playbackRate) }
            return
        }
        isRestoringPosition = true
        let generation = loadGeneration
        let requested = pendingResumeSeconds
        // Permit a quarter-second decoding window instead of forcing an exact-frame startup seek.
        let tolerance = CMTime(seconds: 0.25, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrent(item, generation) else { return }
                self.isRestoringPosition = false
                // A manual scrub during loading takes precedence over the saved position.
                if self.pendingResumeSeconds != requested {
                    self.restorePositionAndPlayIfReady()
                    return
                }
                self.initialPositionResolved = true
                let actual = player.currentTime().seconds
                self.currentTime = actual.isFinite && actual >= 0 ? actual : 0
                self.lastRecordedTime = self.currentTime
                self.progress = self.duration > 0 ? min(self.currentTime / self.duration, 1) : 0
                self.hasObservedPlaybackPosition = finished && self.currentTime > 0
                if self.shouldAutoplayVideo { player.playImmediately(atRate: self.playbackRate) }
                self.refreshPlaybackState()
            }
        }
    }

    private func isCurrent(_ item: AVPlayerItem, _ generation: Int) -> Bool {
        loadGeneration == generation && avPlayer?.currentItem === item
    }

    private func installObservers(player: AVPlayer, item: AVPlayerItem, generation: Int) {
        observations.append(item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrent(observed, generation) else { return }
                switch observed.status {
                case .readyToPlay:
                    let seconds = observed.duration.seconds
                    if seconds.isFinite && seconds > 0 { self.duration = seconds }
                    self.restorePositionAndPlayIfReady()
                    self.refreshPlaybackState()
                case .failed:
                    self.failPlayback("Apple 原生播放器无法播放此视频：\(observed.error?.localizedDescription ?? "容器或编码不受支持")")
                default: break
                }
            }
        })
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrent(item, generation) else { return }
                self.refreshPlaybackState()
            }
        })
        observations.append(item.observe(\.isPlaybackBufferEmpty, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrent(item, generation) else { return }
                self.refreshPlaybackState()
            }
        })
        let center = NotificationCenter.default
        notificationTokens.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrent(item, generation), self.shouldAutoplayVideo else { return }
                self.currentTime = self.duration
                self.progress = self.duration > 0 ? 1 : 0
                self.isPlaybackEnded = true
                self.hasObservedPlaybackPosition = true
                self.externalSubtitleText = ""
                self.pause()
                if let id = self.currentVideo?.id { StorageCoordinator.shared.markItemCompleted(id: id, type: .video) }
            }
        })
        notificationTokens.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] notification in
            let reason = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, self.isCurrent(item, generation) else { return }
                self.failPlayback(reason ?? "视频播放异常中断。")
            }
        })
        #if os(iOS)
        notificationTokens.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrent(item, generation) else { return }
                self.flushUsage()
            }
        })
        notificationTokens.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor [weak self] in
                guard let self, self.isCurrent(item, generation), type == AVAudioSession.InterruptionType.began.rawValue else { return }
                self.pause()
            }
        })
        notificationTokens.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in
                guard let self, self.isCurrent(item, generation), reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
                self.pause()
            }
        })
        #endif
        timeToken = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.15, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrent(item, generation) else { return }
                self.updateProgress(time.seconds, item: item)
            }
        }
    }

    private func refreshPlaybackState() {
        guard let player = avPlayer else { return }
        if !shouldAutoplayVideo {
            player.pause()
            isPlaying = false; isBuffering = false
        } else {
            isPlaying = player.timeControlStatus != .paused
            isBuffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate || player.currentItem?.status == .unknown
        }
        networkSpeedText = isBuffering ? "系统缓冲中" : "已缓冲"
        updateNowPlayingInfo()
    }

    private func updateProgress(_ seconds: Double, item: AVPlayerItem) {
        guard initialPositionResolved, seconds.isFinite && seconds >= 0, !isPlaybackEnded else { return }
        if !shouldAutoplayVideo, avPlayer?.rate != 0 { avPlayer?.pause() }
        if avPlayer?.timeControlStatus == .playing && !isAdjustingProgress {
            let delta = seconds - lastRecordedTime
            if delta > 0 && delta < 2 {
                accumulatedPlayedSeconds += delta
            }
        }
        lastRecordedTime = seconds
        if !isAdjustingProgress {
            currentTime = seconds
            if seconds > 0 { hasObservedPlaybackPosition = true }
            let total = item.duration.seconds
            if total.isFinite && total > 0 { duration = total }
            if duration > 0 { progress = min(max(seconds / duration, 0), 1) }
        }
        syncLibraryProgress()
        if accumulatedPlayedSeconds >= 10 { flushUsage() }
        updateCaptionText()
        if let event = item.accessLog()?.events.last {
            let rate = event.observedBitrate
            liveVideoBitrateText = rate > 0 ? String(format: "%.1f Mbps", rate / 1_000_000) : "未提供"
            liveDroppedFrames = event.numberOfDroppedVideoFrames
            // AVPlayer does not expose live display FPS; never substitute source FPS.
        }
        let whole = Int(seconds)
        if whole != lastNowPlayingSecond { lastNowPlayingSecond = whole; updateNowPlayingInfo() }
    }

    private func failPlayback(_ message: String) {
        errorMessage = message
        pause()
    }

    public func play() {
        if avPlayer == nil, currentVideo != nil, loadTask != nil, errorMessage == nil {
            wantsPlayback = true
            isBuffering = true
            return
        }
        guard let player = avPlayer, let item = player.currentItem, errorMessage == nil else { return }
        if item.status == .failed { failPlayback("视频不可播放，请重新关联兼容的片源。"); return }
        if isPlaybackEnded { replay(); return }
        beginVideoPlayback()
        restorePositionAndPlayIfReady()
        refreshPlaybackState()
    }
    public func pause(deactivateAudioSession: Bool = true) {
        wantsPlayback = false
        seekGeneration += 1
        avPlayer?.pause()
        isPlaying = false; isBuffering = false
        if isFastForwarding { stopFastForward() }
        flushUsage()
        MediaPlaybackCoordinator.shared.release(.video, deactivateAudioSession: deactivateAudioSession)
        updateNowPlayingInfo()
    }
    public func replay() {
        guard avPlayer?.currentItem != nil, errorMessage == nil else { return }
        isPlaybackEnded = false
        beginVideoPlayback()
        seek(toSeconds: 0)
    }
    public func togglePlayPause() {
        if avPlayer == nil, loadTask != nil, wantsPlayback { pause(); return }
        if isPlaybackEnded { replay() } else if shouldAutoplayVideo { pause() } else { play() }
    }
    private func beginVideoPlayback() {
        wantsPlayback = true
        MediaPlaybackCoordinator.shared.claim(.video)
        NotificationCenter.default.post(name: .videoDidStartPlaying, object: nil)
    }
    public func seek(toSeconds requested: Double) {
        guard requested.isFinite, let player = avPlayer, let item = player.currentItem else { return }
        let seconds = min(max(requested, 0), duration > 0 ? duration : max(requested, 0))
        if !initialPositionResolved {
            pendingResumeSeconds = seconds
            restorePositionAndPlayIfReady()
            return
        }
        let generation = loadGeneration
        seekGeneration += 1
        let seekID = seekGeneration
        let resume = shouldAutoplayVideo
        currentTime = seconds; lastRecordedTime = seconds
        if duration > 0 { progress = seconds / duration }
        if duration <= 0 || seconds < duration - 0.1 { isPlaybackEnded = false }
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, finished, self.isCurrent(item, generation), self.seekGeneration == seekID else { return }
                self.hasObservedPlaybackPosition = true
                self.syncLibraryProgress(force: true)
                self.scheduleProgressSave()
                if resume && self.shouldAutoplayVideo { player.playImmediately(atRate: self.playbackRate) }
                self.updateCaptionText()
                self.updateNowPlayingInfo()
            }
        }
    }
    public func seek(to ratio: Double) { guard ratio.isFinite, duration > 0 else { return }; seek(toSeconds: ratio * duration) }
    public func skip(seconds: Double) { seek(toSeconds: currentTime + seconds) }
    public func setRate(_ rate: Float) {
        guard rate.isFinite, rate > 0 else { return }
        playbackRate = min(max(rate, 0.25), 3)
        if initialPositionResolved, shouldAutoplayVideo, avPlayer?.currentItem?.status == .readyToPlay { avPlayer?.rate = playbackRate }
        updateNowPlayingInfo()
    }
    public func setVolume(_ value: Double) {
        guard value.isFinite else { return }
        volumeLevel = min(max(value, 0), 1)
        avPlayer?.volume = Float(volumeLevel)
    }
    public func startFastForward(rate: Float = 2) {
        guard !isFastForwarding else { return }
        rateBeforeFastForward = playbackRate; isFastForwarding = true; setRate(rate)
    }
    public func stopFastForward() {
        guard isFastForwarding else { return }
        isFastForwarding = false; setRate(rateBeforeFastForward)
    }
    public func switchDecodeMode(_ mode: InfuseDecodeMode) { decodeMode = .systemNative }

    public func startPiP() {
        activeTabIndex = 2; isPiPActive = true; isFullScreenPresented = false
        NotificationCenter.default.post(name: .videoDidStartPiP, object: currentVideo)
    }
    // VIDEO-MENU-PREVIEW-V1: Start directly in the existing in-app PiP, without a fullscreen transition.
    public func playInPictureInPicture(_ video: MediaItem) {
        loadVideo(video, presentFullScreenOnReuse: false)
        guard currentVideo?.id == video.id, errorMessage == nil else { return }
        startPiP()
    }
    public func stopPiP(deactivateAudioSession: Bool = true) {
        let video = currentVideo
        isPiPActive = false; isFullScreenPresented = false
        cleanup(deactivateAudioSession: deactivateAudioSession)
        NotificationCenter.default.post(name: .videoStopPiP, object: video)
    }
    public func restoreFullScreen() {
        activeTabIndex = 2; isPiPActive = false; isFullScreenPresented = true
        NotificationCenter.default.post(name: .videoRestoreFullScreen, object: currentVideo)
    }
    public func cleanup(deactivateAudioSession: Bool = true) {
        loadGeneration += 1; seekGeneration += 1
        loadTask?.cancel(); loadTask = nil; wantsPlayback = false
        avPlayer?.pause()
        if let timeToken { avPlayer?.removeTimeObserver(timeToken) }
        timeToken = nil
        observations.forEach { $0.invalidate() }; observations.removeAll()
        notificationTokens.forEach { NotificationCenter.default.removeObserver($0) }; notificationTokens.removeAll()
        flushUsage()
        avPlayer?.replaceCurrentItem(with: nil); avPlayer = nil
        activeSecurityScopedURL?.stopAccessingSecurityScopedResource(); activeSecurityScopedURL = nil
        initialPositionResolved = true; isRestoringPosition = false; pendingResumeSeconds = 0
        currentFileURL = nil; currentVideo = nil
        isPlaying = false; isBuffering = false; isPlaybackEnded = false; isFastForwarding = false
        isFullScreenPresented = false
        audioGroup = nil; subtitleGroup = nil; audioOptions.removeAll(); subtitleOptions.removeAll()
        availableAudioTracks = []; availableSubtitleTracks = []; externalCaptions = []
        selectedSubtitleID = nil; externalSubtitleText = ""; isSubtitlesEnabled = true
        lastNowPlayingSecond = -1; lastRecordedTime = 0
        liveDisplayFPS = 0; liveDroppedFrames = 0; liveVideoBitrateText = "-- Mbps"
        MediaPlaybackCoordinator.shared.release(.video, deactivateAudioSession: deactivateAudioSession)
        MediaPlaybackCoordinator.shared.refreshNowPlayingInfo()
    }
    // VIDEO-LIBRARY-PROGRESS-V1: Publish once per playback second; reuse the usage flush for disk writes.
    @discardableResult
    private func syncLibraryProgress(force: Bool = false) -> Bool {
        guard initialPositionResolved, hasObservedPlaybackPosition, let video = currentVideo,
              currentTime.isFinite, currentTime >= 0, currentTime < Double(Int.max),
              duration.isFinite, duration > 0 else { return false }
        let second = Int(currentTime)
        guard force || second != lastLibraryProgressSecond else { return false }
        lastLibraryProgressSecond = second
        return StorageCoordinator.shared.updateVideoProgress(
            id: video.id,
            progress: isPlaybackEnded ? 1 : min(max(currentTime / duration, 0), 1),
            description: "\(formatTime(currentTime)) / \(formatTime(duration))",
            duration: duration,
            position: currentTime,
            completed: isPlaybackEnded
        )
    }

    private func scheduleProgressSave() {
        progressSaveTask?.cancel()
        let generation = loadGeneration
        progressSaveTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) }
            catch { return }
            guard let self, loadGeneration == generation else { return }
            if syncLibraryProgress(force: true) { StorageCoordinator.shared.saveData() }
            progressSaveTask = nil
        }
    }

    private func flushUsage() {
        progressSaveTask?.cancel()
        progressSaveTask = nil
        let updatedProgress = syncLibraryProgress(force: true)
        if accumulatedPlayedSeconds > 0 {
            // recordUsage persists the same shared snapshot, so one write saves both usage and progress.
            StorageCoordinator.shared.recordUsage(seconds: accumulatedPlayedSeconds, for: .video)
        } else if updatedProgress {
            StorageCoordinator.shared.saveData()
        }
        accumulatedPlayedSeconds = 0
    }

    private func loadSelections(item: AVPlayerItem, generation: Int) async {
        do {
            let audio = try await item.asset.loadMediaSelectionGroup(for: .audible)
            let subtitles = try await item.asset.loadMediaSelectionGroup(for: .legible)
            guard isCurrent(item, generation), !Task.isCancelled else { return }
            audioGroup = audio; subtitleGroup = subtitles
            audioOptions = [:]; subtitleOptions = [:]
            availableAudioTracks = audio?.options.enumerated().map { index, option in
                let id = Int32(index)
                audioOptions[id] = option
                return InfuseAudioTrackInfo(id: id, name: option.displayName, codecName: "", language: option.extendedLanguageTag,
                                            channelsDescription: "", sampleRate: 0, bitRate: 0,
                                            isSelected: item.currentMediaSelection.selectedMediaOption(in: audio!) == option)
            } ?? []
            for (index, option) in (subtitles?.options ?? []).enumerated() { subtitleOptions["native-\(index)"] = option }
            if let subtitles, let selected = item.currentMediaSelection.selectedMediaOption(in: subtitles) {
                selectedSubtitleID = subtitleOptions.first(where: { $0.value == selected })?.key
            }
            syncSubtitleTrackList()
        } catch {
            // Missing optional selection groups must not turn a playable video into an error.
        }
    }
    public func selectAudioTrack(_ trackID: Int32) {
        guard let group = audioGroup, let option = audioOptions[trackID], let item = avPlayer?.currentItem else { return }
        item.select(option, in: group)
        for index in availableAudioTracks.indices { availableAudioTracks[index].isSelected = availableAudioTracks[index].id == trackID }
    }
    public func syncSubtitleTrackList() {
        let native = subtitleOptions.keys.sorted().compactMap { id -> InfuseSubtitleTrackInfo? in
            guard let option = subtitleOptions[id] else { return nil }
            return InfuseSubtitleTrackInfo(id: id, trackIndex: nil, name: option.displayName, codecName: "系统字幕",
                                           language: option.extendedLanguageTag, isExternal: false, isImageSubtitle: false,
                                           isSelected: selectedSubtitleID == id && isSubtitlesEnabled)
        }
        availableSubtitleTracks = native + externalCaptions.map {
            InfuseSubtitleTrackInfo(id: $0.id, trackIndex: nil, name: $0.name, codecName: "文本", language: nil,
                                   isExternal: true, isImageSubtitle: false, isSelected: selectedSubtitleID == $0.id && isSubtitlesEnabled)
        }
    }
    public func selectSubtitleTrack(_ subtitleID: String?) {
        guard let item = avPlayer?.currentItem else { return }
        guard subtitleID == nil || subtitleOptions[subtitleID!] != nil || externalCaptions.contains(where: { $0.id == subtitleID }) else { return }
        selectedSubtitleID = subtitleID
        isSubtitlesEnabled = subtitleID != nil
        if let group = subtitleGroup {
            item.select(subtitleID.flatMap { subtitleOptions[$0] }, in: group)
        }
        syncSubtitleTrackList(); updateCaptionText()
    }
    public func loadExternalSubtitle(from url: URL) {
        guard avPlayer?.currentItem != nil else { return }
        guard InfuseSupportedFormats.isSupportedSubtitle(extension: url.pathExtension) else {
            subtitleImportError = "纯苹果版本的外挂字幕支持 SRT / WebVTT 文本，不支持 ASS 特效或图形字幕。"
            return
        }
        let generation = loadGeneration
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> String? in
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 5 * 1024 * 1024,
                      let data = try? Data(contentsOf: url) else { return nil }
                return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
            }.value
            guard let self, self.loadGeneration == generation else { return }
            guard let result else { self.subtitleImportError = "无法读取字幕，请使用小于 5MB 的 UTF-8 或 UTF-16 文本字幕。"; return }
            let cues = Self.parseCaptions(result)
            guard !cues.isEmpty else { self.subtitleImportError = "未找到有效的 SRT/WebVTT 时间轴。"; return }
            let caption = ExternalCaption(id: UUID().uuidString, name: url.lastPathComponent, cues: cues)
            self.externalCaptions.append(caption)
            self.selectSubtitleTrack(caption.id)
        }
    }
    private static func parseCaptions(_ source: String) -> [CaptionCue] {
        func timestamp(_ text: Substring) -> Double? {
            let token = text.trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? ""
            let values = token.replacingOccurrences(of: ",", with: ".").split(separator: ":").compactMap { Double($0) }
            guard values.count == 2 || values.count == 3 else { return nil }
            return values.reduce(0) { $0 * 60 + $1 }
        }
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var cues: [CaptionCue] = []
        var index = 0
        while index < lines.count {
            let parts = lines[index].components(separatedBy: "-->")
            guard parts.count == 2, let start = timestamp(Substring(parts[0])), let end = timestamp(Substring(parts[1])),
                  start.isFinite, end.isFinite, end > start, start >= 0 else { index += 1; continue }
            index += 1
            var body: [String] = []
            while index < lines.count && !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                body.append(lines[index]); index += 1
            }
            let text = body.joined(separator: "\n").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            if !text.isEmpty { cues.append(CaptionCue(start: start, end: end, text: text)) }
        }
        return cues.sorted { $0.start < $1.start }
    }
    private func updateCaptionText() {
        let text: String
        if isSubtitlesEnabled, let caption = externalCaptions.first(where: { $0.id == selectedSubtitleID }) {
            text = caption.cues.filter { $0.start <= currentTime && $0.end > currentTime }.map(\.text).joined(separator: "\n")
        } else { text = "" }
        if externalSubtitleText != text { externalSubtitleText = text }
    }
    private func handleRemoteCommand(_ command: MediaPlaybackCommand) {
        switch command {
        case .play: play()
        case .pause: pause()
        case .toggle: togglePlayPause()
        case .seek(let seconds): seek(toSeconds: seconds)
        case .skip(let seconds): skip(seconds: seconds)
        case .rate(let rate): if rate > 0 { setRate(rate); play() } else { pause() }
        case .next, .previous: break
        }
    }
    private func updateNowPlayingInfo() {
        guard MediaPlaybackCoordinator.shared.preferredSource == .video else { return }
        guard let video = currentVideo else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: video.title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: shouldAutoplayVideo && !isPlaybackEnded ? playbackRate : 0
        ]
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }
    public func playURL(_ url: URL, title: String = "在线流媒体") {
        loadVideo(MediaItem(type: .video, title: title, subtitle: "Apple 原生播放", fileFormat: url.pathExtension.uppercased(),
                            fileSizeDescription: "在线媒体", localRelativePath: url.absoluteString, isStreamMedia: true))
    }
    public static func probeMediaSpecs(from url: URL) async -> InfuseMediaSpecs? { await InfuseMediaProbe.probe(url: url) }
    public static func extractThumbnail(from url: URL, at seconds: Double = 2) async -> Data? {
        await InfuseThumbnailExtractor.extractThumbnail(from: url, at: seconds)
    }
    public func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "00:00" }
        let total = Int(seconds)
        return total >= 3600 ? String(format: "%02d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
                             : String(format: "%02d:%02d", total / 60, total % 60)
    }
    public var currentTimeString: String { formatTime(currentTime) }
    public var durationString: String { formatTime(duration) }
}

#if canImport(UIKit)
// VIDEO-LANDSCAPE-STATUS-V1: Public battery APIs only; no private status-bar inspection.
@Observable
@MainActor
final class VideoLandscapeStatusModel {
    static let shared = VideoLandscapeStatusModel()
    private init() {}
    private(set) var batteryPercent: Int?
    private(set) var isCharging = false
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []
    @ObservationIgnored private var wasBatteryMonitoringEnabled = false
    @ObservationIgnored private var subscribers = 0

    var batterySymbol: String {
        if isCharging { return "battery.100percent.bolt" }
        switch batteryPercent ?? 0 {
        case 88...: return "battery.100percent"
        case 63...: return "battery.75percent"
        case 38...: return "battery.50percent"
        case 13...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    func start() {
        subscribers += 1
        guard subscribers == 1 else { return }
        wasBatteryMonitoringEnabled = UIDevice.current.isBatteryMonitoringEnabled
        UIDevice.current.isBatteryMonitoringEnabled = true
        refresh()
        for name in [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification] {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.refresh() }
            })
        }
    }

    func stop() {
        guard subscribers > 0 else { return }
        subscribers -= 1
        guard subscribers == 0 else { return }
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        tokens.removeAll()
        if !wasBatteryMonitoringEnabled { UIDevice.current.isBatteryMonitoringEnabled = false }
    }

    private func refresh() {
        let level = UIDevice.current.batteryLevel
        batteryPercent = level.isFinite && level >= 0 ? min(max(Int((level * 100).rounded()), 0), 100) : nil
        isCharging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
    }
}
#endif
