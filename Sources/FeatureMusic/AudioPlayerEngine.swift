import SwiftUI
import Observation
import AVFoundation
import MediaPlayer
import CoreStorage
import CoreDesignSystem

public enum PlaybackMode: String, CaseIterable, Sendable {
    case sequence = "顺序播放"
    case loopOne = "单曲循环"
    case shuffle = "随机播放"
    
    public var iconName: String {
        switch self {
        case .sequence: return "repeat"
        case .loopOne: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }
}

@Observable
@MainActor
public final class AudioPlayerEngine {
    public static let shared = AudioPlayerEngine()
    
    // 播放器状态
    public var currentTrack: MediaItem?
    public var isPlaying: Bool = false
    public var currentTime: Double = 0.0
    /// 整秒级播放时间（仅在跨越整秒时更新，供 MiniPlayerBar 与列表行订阅，将 UI 刷新频率从 10Hz 降至 1Hz）
    public var elapsedWholeSeconds: Int = 0
    public var duration: Double = 0.0
    public var progress: Double = 0.0 // 0.0 ... 1.0
    public var playbackMode: PlaybackMode = .sequence
    public private(set) var playlist: [MediaItem] = []
    
    // 底层音频播放器
    private nonisolated(unsafe) var avPlayer: AVPlayer?
    private nonisolated(unsafe) var timeObserverToken: Any?
    private nonisolated(unsafe) var itemEndObserver: Any?
    // [MEDIA-EXCLUSION-V3] 播放意图与延迟播放器回调分离，交接后禁止旧 item 自行续播。
    private var wantsPlayback = false
    private nonisolated(unsafe) var timeControlObservation: NSKeyValueObservation?
    // [AUDIT-FIX-S14: 增加播放错误信息与状态监听观察者，支持异常时进入错误状态]
    public var errorMessage: String?
    private nonisolated(unsafe) var itemStatusObservation: NSKeyValueObservation?
    private nonisolated(unsafe) var itemFailedObserver: Any?
    // [END AUDIT-FIX-S14]
    private var accumulatedMusicSeconds: Double = 0.0
    private var lastNowPlayingSyncSecond: Int = -1
    #if os(iOS)
    private var cachedArtworkTrackID: UUID?
    private var cachedArtwork: MPMediaItemArtwork?
    #endif
    
    private init() {
        MediaPlaybackCoordinator.shared.register(
            .music,
            pause: { [weak self] in self?.pause(deactivateAudioSession: false) },
            command: { [weak self] command in self?.handleRemoteCommand(command) },
            refreshInfo: { [weak self] in self?.updateNowPlayingInfo() }
        )
    }

    // [MEDIA-EXCLUSION-V3] 播放器与观察者释放
    deinit {
        if let token = timeObserverToken {
            avPlayer?.removeTimeObserver(token)
        }
        if let observer = itemEndObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        timeControlObservation?.invalidate()
        // [AUDIT-FIX-S14: 释放状态监听与失败通知观察者]
        itemStatusObservation?.invalidate()
        if let failObserver = itemFailedObserver {
            NotificationCenter.default.removeObserver(failObserver)
        }
        // [END AUDIT-FIX-S14]
    }
    
    // MARK: - [MEDIA-EXCLUSION-V3] 音频会话和锁屏操作统一由共享播放权路由
    public func activateAudioSession() {
        MediaPlaybackCoordinator.shared.claim(.music)
    }

    public func deactivateAudioSession() {
        MediaPlaybackCoordinator.shared.release(.music)
    }

    private func handleRemoteCommand(_ command: MediaPlaybackCommand) {
        switch command {
        case .play: play()
        case .pause: pause()
        case .toggle: togglePlayPause()
        case .next: playNext()
        case .previous: playPrevious()
        case .seek(let seconds): seek(toSeconds: seconds)
        case .skip(let seconds): seek(toSeconds: currentTime + seconds)
        case .rate(let rate):
            if rate > 0 { play(); avPlayer?.rate = rate } else { pause() }
        }
    }

    // MARK: - 播放控制接口
    public func playTrack(_ track: MediaItem, in tracks: [MediaItem]? = nil) {
        // [MEDIA-EXCLUSION-V3] 先停止旧 item；失败的新曲目不能留下旧声音和新标题。
        pause(deactivateAudioSession: false)
        avPlayer?.replaceCurrentItem(with: nil)
        currentTime = 0
        elapsedWholeSeconds = 0
        progress = 0
        duration = max(track.duration, 0)
        configurePlaylist(for: track, tracks: tracks)

        self.currentTrack = track
        self.errorMessage = nil
        
        // [AUDIT-FIX-S13: 用户真实音频文件缺失或无法读取时报错，严禁合成演示音频顶替]
        let isUserTrack = (track.resolvedFileURL != nil || track.localRelativePath != nil) && !StorageCoordinator.isBuiltInDefaultDemoItem(track)
        
        // 尝试加载真实沙盒本地文件或远程流媒体 URL (WebDAV / HTTP / 外部书签)
        if let resolvedURL = track.resolvedFileURL {
            if resolvedURL.isFileURL {
                if FileManager.default.fileExists(atPath: resolvedURL.path) {
                    playFromURL(resolvedURL)
                } else {
                    if isUserTrack {
                        print("[AudioPlayerEngine] 用户本地音频文件缺失: \(resolvedURL.path)")
                        self.isPlaying = false
                        self.errorMessage = "音频本地文件不存在，可能已被移动或尚未下载。"
                        updateNowPlayingInfo()
                        return
                    }
                    simulatePlayback(for: track)
                }
            } else {
                playFromURL(resolvedURL)
            }
        } else if isUserTrack {
            print("[AudioPlayerEngine] 用户音频条目缺少有效文件路径: \(track.title)")
            self.isPlaying = false
            self.errorMessage = "未找到有效的音频播放地址。"
            updateNowPlayingInfo()
            return
        } else {
            // 若为内置公版古典演示曲目，合成真实可发声的古典器乐琶音 WAV 接入 AVPlayer
            simulatePlayback(for: track)
        }
        // [END AUDIT-FIX-S13]
        
        updateNowPlayingInfo()
    }
    
    private func playFromURL(_ url: URL) {
        if let token = timeObserverToken {
            avPlayer?.removeTimeObserver(token)
            timeObserverToken = nil
        }
        if let observer = itemEndObserver {
            NotificationCenter.default.removeObserver(observer)
            itemEndObserver = nil
        }
        // [AUDIT-FIX-S14: 清理前序 item 的状态与失败通知观察者]
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        if let failObserver = itemFailedObserver {
            NotificationCenter.default.removeObserver(failObserver)
            itemFailedObserver = nil
        }
        // [END AUDIT-FIX-S14]
        
        let playerItem = AVPlayerItem(url: url)
        
        // [AUDIT-FIX-S14: 监听 AVPlayerItem status 变化与失败通知，统一驱动 UI 错误状态]
        itemStatusObservation = playerItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard let self = self else { return }
            if item.status == .failed {
                DispatchQueue.main.async {
                    guard self.avPlayer?.currentItem === item else { return }
                    self.pause()
                    self.errorMessage = item.error?.localizedDescription ?? "音频播放失败，格式不支持或文件损坏"
                    print("[AudioPlayerEngine] AVPlayerItem 状态错误: \(self.errorMessage ?? "")")
                }
            }
        }
        itemFailedObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self] notif in
            guard let self = self else { return }
            guard let failedItem = notif.object as? AVPlayerItem,
                  self.avPlayer?.currentItem === failedItem else { return }
            self.pause()
            let reason = (notif.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            self.errorMessage = reason ?? "音频播放异常中断"
            print("[AudioPlayerEngine] 播放中途失败通知: \(self.errorMessage ?? "")")
        }
        // [END AUDIT-FIX-S14]
        
        if avPlayer == nil {
            avPlayer = AVPlayer(playerItem: playerItem)
        } else {
            avPlayer?.replaceCurrentItem(with: playerItem)
        }
        
        // [MEDIA-EXCLUSION-V3] 系统暂停/恢复也要同步所有音乐按钮；失去播放权时拒绝迟到的续播。
        timeControlObservation?.invalidate()
        timeControlObservation = avPlayer?.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            let item = player.currentItem
            DispatchQueue.main.async { [weak self, weak player] in
                guard let self, let player, self.avPlayer === player,
                      player.currentItem === item, player.timeControlStatus == status else { return }
                let mayPlay = self.wantsPlayback && MediaPlaybackCoordinator.shared.ownsPlayback(.music)
                if !mayPlay {
                    if player.rate != 0 { player.pause() }
                    self.isPlaying = false
                } else {
                    self.isPlaying = status != .paused
                }
                self.updateNowPlayingInfo()
            }
        }

        // 监听播放结束通知
        itemEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self] notification in
            guard let self, let endedItem = notification.object as? AVPlayerItem,
                  self.avPlayer?.currentItem === endedItem,
                  self.wantsPlayback, MediaPlaybackCoordinator.shared.ownsPlayback(.music) else { return }
            self.handleTrackEnded()
        }
        
        // 周期性监听播放进度 (每 0.1 秒刷新一次)
        let interval = CMTime(seconds: 0.1, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        timeObserverToken = avPlayer?.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self = self else { return }
            let current = CMTimeGetSeconds(time)
            guard current.isFinite && current >= 0 else { return }
            
            // 累计播放时长
            if self.isPlaying {
                let diff = current - self.currentTime
                if diff > 0 && diff < 1.0 {
                    self.accumulatedMusicSeconds += diff
                    if self.accumulatedMusicSeconds >= 10.0 {
                        StorageCoordinator.shared.recordUsage(seconds: self.accumulatedMusicSeconds, for: .music)
                        self.accumulatedMusicSeconds = 0.0
                    }
                }
            }
            self.currentTime = current
            let wholeSec = Int(current)
            if wholeSec != self.elapsedWholeSeconds {
                self.elapsedWholeSeconds = wholeSec
            }
            if let durationTime = self.avPlayer?.currentItem?.duration {
                let total = CMTimeGetSeconds(durationTime)
                if total.isFinite && total > 0 {
                    if abs(self.duration - total) > 0.05 {
                        self.duration = total
                    }
                    self.progress = min(max(current / total, 0.0), 1.0)
                }
            }
            // 锁屏中心自带根据 PlaybackRate 自动推算进度能力，仅需每 5 秒校准一次，避免 10Hz 跨进程 IPC 与图片重复解码
            if abs(wholeSec - self.lastNowPlayingSyncSecond) >= 5 {
                self.lastNowPlayingSyncSecond = wholeSec
                self.updateNowPlayingInfo()
            }
        }
        
        self.lastNowPlayingSyncSecond = 0
        play()
    }
    
    // 内置公版古典曲目合成播放（通过泛音包络合成真实悦耳的巴赫/贝多芬/德彪西公版古典琶音 WAV，保证审核员与用户可直接听歌并测试进度拖拽、后台与锁屏控制）
    private func simulatePlayback(for track: MediaItem) {
        let targetDuration = track.duration > 0 ? track.duration : 120.0
        self.duration = targetDuration
        self.currentTime = 0
        self.elapsedWholeSeconds = 0
        self.progress = 0
        
        let demoURL = getOrCreateClassicalDemoAudioURL(for: track, duration: targetDuration)
        playFromURL(demoURL)
    }
    
    private func getOrCreateClassicalDemoAudioURL(for track: MediaItem, duration: Double) -> URL {
        let targetDuration = min(max(duration, 30.0), 180.0)
        let sampleRate: Int32 = 22050
        let numChannels: Int16 = 1
        let bitsPerSample: Int16 = 16
        let blockAlign: Int16 = numChannels * (bitsPerSample / 8)
        let byteRate: Int32 = sampleRate * Int32(blockAlign)
        let totalSamples = Int(Double(sampleRate) * targetDuration)
        let dataSize = Int32(totalSamples * Int(blockAlign))
        let chunkSize = 36 + dataSize
        
        let styleKey: String
        if track.title.contains("贝多芬") || track.title.contains("月光奏鸣曲") {
            styleKey = "beethoven_moonlight"
        } else if track.title.contains("德彪西") || track.title.contains("Clair") {
            styleKey = "debussy_clair"
        } else {
            styleKey = "bach_prelude"
        }
        
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent("classical_demo_\(styleKey)_\(Int(targetDuration)).wav")
        
        if FileManager.default.fileExists(atPath: fileURL.path),
           let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
           (attrs[.size] as? Int64 ?? 0) >= Int64(chunkSize) {
            return fileURL
        }
        
        // 三组公版古典名曲分解和弦频率表 (Hz)
        let notes: [Double]
        let noteStepDuration: Double
        if styleKey == "beethoven_moonlight" {
            // 升c小调月光奏鸣曲三连音分解和弦: G#3, C#4, E4 / A3, C#4, F#4 / G#3, C4, F#4 / G#3, C#4, E4
            notes = [
                207.65, 277.18, 329.63, 207.65, 277.18, 329.63,
                220.00, 277.18, 369.99, 220.00, 277.18, 369.99,
                207.65, 261.63, 369.99, 207.65, 277.18, 329.63
            ]
            noteStepDuration = 0.42
        } else if styleKey == "debussy_clair" {
            // 德彪西《月光》柔美和弦琶音: F4, A4, C5, D5, A4, F4, D4, C4
            notes = [
                349.23, 440.00, 523.25, 587.33, 659.25, 587.33, 523.25, 440.00,
                392.00, 493.88, 587.33, 493.88, 349.23, 293.66, 261.63, 349.23
            ]
            noteStepDuration = 0.48
        } else {
            // 巴赫《C大调前奏曲 BWV 846》经典八音分解和弦: C Major -> D Minor 7 -> G7 -> C Major
            notes = [
                261.63, 329.63, 392.00, 523.25, 659.25, 392.00, 523.25, 659.25,
                261.63, 293.66, 440.00, 587.33, 698.46, 440.00, 587.33, 698.46,
                246.94, 293.66, 392.00, 587.33, 698.46, 392.00, 587.33, 698.46,
                261.63, 329.63, 392.00, 523.25, 659.25, 392.00, 523.25, 659.25
            ]
            noteStepDuration = 0.28
        }
        
        var data = Data(capacity: 44 + Int(dataSize))
        data.append(contentsOf: "RIFF".utf8)
        data.append(contentsOf: withUnsafeBytes(of: chunkSize.littleEndian) { Array($0) })
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        let subchunk1Size: Int32 = 16
        data.append(contentsOf: withUnsafeBytes(of: subchunk1Size.littleEndian) { Array($0) })
        let audioFormat: Int16 = 1 // PCM
        data.append(contentsOf: withUnsafeBytes(of: audioFormat.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: numChannels.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: sampleRate.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: byteRate.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: blockAlign.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: bitsPerSample.littleEndian) { Array($0) })
        data.append(contentsOf: "data".utf8)
        data.append(contentsOf: withUnsafeBytes(of: dataSize.littleEndian) { Array($0) })
        
        // 先预合成一个完整乐句循环周期的 PCM 缓冲，然后快速铺满目标时长，兼顾优美音色与毫秒级生成速度
        let loopDuration = Double(notes.count) * noteStepDuration
        let loopSamplesCount = max(1, Int(loopDuration * Double(sampleRate)))
        var loopBuffer = [Int16](repeating: 0, count: loopSamplesCount)
        let twoPi = 2.0 * Double.pi
        let sr = Double(sampleRate)
        
        for i in 0..<loopSamplesCount {
            let t = Double(i) / sr
            let noteIdx = Int(t / noteStepDuration) % notes.count
            let localT = t - Double(Int(t / noteStepDuration)) * noteStepDuration
            let freq = notes[noteIdx]
            let bassFreq = notes[(noteIdx / 4 * 4) % notes.count] * 0.5
            
            // 柔和钢琴包络：快速起音 + 自然指数衰减
            let attack = min(localT / 0.018, 1.0)
            let decay = exp(-3.2 * localT / noteStepDuration)
            let env = attack * decay
            
            // 基音 + 二倍/三倍泛音 + 低音踏板根音共鸣
            let fundamental = sin(twoPi * freq * localT)
            let harmonic2 = 0.32 * sin(twoPi * (freq * 2.0) * localT)
            let harmonic3 = 0.12 * sin(twoPi * (freq * 3.0) * localT)
            let bassPedal = 0.22 * sin(twoPi * bassFreq * t)
            
            let mixed = (fundamental + harmonic2 + harmonic3) * env * 0.55 + bassPedal * 0.35
            let clamped = max(-0.95, min(0.95, mixed))
            loopBuffer[i] = Int16(clamped * 14000.0)
        }
        
        var pcmBytes = Data(count: Int(dataSize))
        pcmBytes.withUnsafeMutableBytes { rawPtr in
            guard let outSamples = rawPtr.bindMemory(to: Int16.self).baseAddress else { return }
            for i in 0..<totalSamples {
                outSamples[i] = loopBuffer[i % loopSamplesCount].littleEndian
            }
        }
        data.append(pcmBytes)
        
        try? data.write(to: fileURL, options: .atomic)
        return fileURL
    }
    
    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }
    
    public func play() {
        guard let avPlayer, let item = avPlayer.currentItem,
              currentTrack != nil, item.status != .failed else {
            pause()
            return
        }
        wantsPlayback = true
        activateAudioSession()
        avPlayer.play()
        isPlaying = true
        NotificationCenter.default.post(name: .musicDidStartPlaying, object: nil)
        updateNowPlayingInfo()
    }

    public func pause(deactivateAudioSession: Bool = true) {
        wantsPlayback = false
        avPlayer?.pause()
        isPlaying = false
        MediaPlaybackCoordinator.shared.release(.music, deactivateAudioSession: deactivateAudioSession)
        updateNowPlayingInfo()
    }

    public func seek(to progressRatio: Double) {
        let clamped = min(max(progressRatio, 0.0), 1.0)
        let targetSeconds = clamped * duration
        seek(toSeconds: targetSeconds)
    }
    
    public func seek(toSeconds requestedSeconds: Double) {
        guard requestedSeconds.isFinite else { return }
        let seconds = min(max(requestedSeconds, 0), duration > 0 ? duration : max(requestedSeconds, 0))
        let targetTime = CMTime(seconds: seconds, preferredTimescale: 600)
        avPlayer?.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero)
        self.currentTime = seconds
        self.elapsedWholeSeconds = Int(seconds)
        self.lastNowPlayingSyncSecond = Int(seconds)
        if duration > 0 {
            self.progress = seconds / duration
        }
        updateNowPlayingInfo()
    }
    
    // MUSIC-QUEUE-V1: Keep the visible queue and the engine's navigation source identical.
    private func configurePlaylist(for track: MediaItem, tracks: [MediaItem]?) {
        var seen = Set<UUID>()
        var queue = (tracks ?? playlist).filter { $0.type == .music && seen.insert($0.id).inserted }
        if !queue.contains(where: { $0.id == track.id }) { queue.insert(track, at: 0) }
        playlist = queue
    }

    public func selectPlaylistTrack(id: UUID) {
        guard let track = playlist.first(where: { $0.id == id }) else { return }
        if currentTrack?.id == id && errorMessage == nil {
            togglePlayPause()
        } else {
            playTrack(track)
        }
    }

    public func movePlaylistTracks(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        guard offsets.allSatisfy({ playlist.indices.contains($0) }),
              destination >= 0, destination <= playlist.count else { return }
        // Reordering changes future navigation without restarting the current item.
        playlist.move(fromOffsets: offsets, toOffset: destination)
    }

    public func playNext() {
        guard !playlist.isEmpty else { return }
        
        if playbackMode == .shuffle {
            let alternatives = playlist.filter { $0.id != currentTrack?.id }
            if let next = (alternatives.isEmpty ? playlist : alternatives).randomElement() { playTrack(next) }
            return
        }
        
        if let current = currentTrack, let idx = playlist.firstIndex(where: { $0.id == current.id }) {
            let nextIndex = (idx + 1) % playlist.count
            playTrack(playlist[nextIndex])
        } else if let first = playlist.first {
            playTrack(first)
        }
    }
    
    public func playPrevious() {
        guard !playlist.isEmpty else { return }
        if let current = currentTrack, let idx = playlist.firstIndex(where: { $0.id == current.id }) {
            let prevIndex = (idx - 1 + playlist.count) % playlist.count
            playTrack(playlist[prevIndex])
        } else if let last = playlist.last {
            playTrack(last)
        }
    }
    
    public func togglePlaybackMode() {
        switch playbackMode {
        case .sequence: playbackMode = .loopOne
        case .loopOne: playbackMode = .shuffle
        case .shuffle: playbackMode = .sequence
        }
    }
    
    private func handleTrackEnded() {
        wantsPlayback = false
        isPlaying = false
        MediaPlaybackCoordinator.shared.release(.music, deactivateAudioSession: false)
        updateNowPlayingInfo()
        if let trackID = currentTrack?.id {
            StorageCoordinator.shared.markItemCompleted(id: trackID, type: .music)
        }
        switch playbackMode {
        case .loopOne:
            seek(toSeconds: 0)
            play()
        case .sequence, .shuffle:
            playNext()
        }
    }
    
    // MARK: - 锁屏中心信息同步
    private func updateNowPlayingInfo() {
        #if os(iOS)
        guard MediaPlaybackCoordinator.shared.preferredSource == .music else { return }
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.subtitle,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        
        if cachedArtworkTrackID != track.id {
            cachedArtworkTrackID = track.id
            if let uiImage = MediaImageCache.shared.image(for: track.id, data: track.coverImageData) {
                cachedArtwork = MPMediaItemArtwork(boundsSize: uiImage.size) { _ in uiImage }
            } else {
                cachedArtwork = nil
            }
        }
        if let artwork = cachedArtwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        #endif
    }
    
    // MARK: - 格式化时间辅助函数 (03:45)
    public func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && !seconds.isNaN else { return "00:00" }
        let total = Int(seconds)
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }
    
    public var currentTimeString: String {
        formatTime(Double(elapsedWholeSeconds))
    }
    
    public var durationString: String {
        formatTime(duration)
    }
}
