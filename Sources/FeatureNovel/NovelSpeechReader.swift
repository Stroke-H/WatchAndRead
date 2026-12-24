import SwiftUI
import Combine
import AVFoundation
import CoreDesignSystem
import CoreStorage
#if os(iOS)
import MediaPlayer
import UIKit
#endif

// READER-SPEECH-DEFAULT-V4: Resolve the installed Premium voice by identity and quality.
private enum NovelSpeechDefaultVoice {
    static func matches(_ voice: AVSpeechSynthesisVoice) -> Bool {
        guard voice.quality == .premium, voice.language.hasPrefix("zh") else { return false }
        let name = voice.name.lowercased().split(whereSeparator: { $0 == " " || $0 == "(" || $0 == "（" }).first
        return voice.identifier.lowercased().hasSuffix(".yue") || name == "yue"
    }
}

struct NovelSpeechVoiceOption: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let language: String
    let name: String
    let isPreferredDefault: Bool
}

private enum NovelSpeechEvent: Sendable {
    case started(UUID)
    case progress(UUID, Int)
    case finished(UUID)
    case cancelled(UUID)
    case voices(UUID, [NovelSpeechVoiceOption])
}

// READER-SPEECH-FREEZE-V2: All AVSpeech objects belong exclusively to this serial queue.
// Only UUIDs, text and value-type events cross queues. The lock invalidates queued starts immediately.
private final class NovelSpeechWorker: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.watchandread.novel.speech", qos: .userInitiated)
    private let requestLock = NSLock()
    private var acceptedRequest: UUID?
    private var synthesizer: AVSpeechSynthesizer?
    private var utteranceID: ObjectIdentifier?
    private var currentRequest: UUID?
    private var cachedVoiceID: String?
    private var cachedVoice: AVSpeechSynthesisVoice?
    private var voiceCatalog: [AVSpeechSynthesisVoice]?
    private let onEvent: @Sendable (NovelSpeechEvent) -> Void

    init(onEvent: @escaping @Sendable (NovelSpeechEvent) -> Void) {
        self.onEvent = onEvent
        super.init()
    }

    private func accepts(_ request: UUID) -> Bool {
        requestLock.withLock { acceptedRequest == request }
    }

    func speak(_ text: String, voiceID: String, speed: Double, request: UUID) {
        requestLock.withLock { acceptedRequest = request }
        queue.async { [self] in
            guard accepts(request) else { return }
            if synthesizer == nil {
                let engine = AVSpeechSynthesizer()
                #if os(iOS)
                // Let AVSpeech handle its own session, keeping cold audio-service calls off the UI thread.
                engine.usesApplicationAudioSession = false
                #endif
                engine.delegate = self
                synthesizer = engine
            }
            guard accepts(request), let synthesizer else { return }
            requestLock.withLock { utteranceID = nil }
            // A naturally finished utterance needs no stop/reset before the next chapter.
            if synthesizer.isSpeaking || synthesizer.isPaused {
                synthesizer.stopSpeaking(at: .immediate)
            }
            if cachedVoiceID != voiceID {
                if voiceID.isEmpty {
                    if voiceCatalog == nil { voiceCatalog = AVSpeechSynthesisVoice.speechVoices() }
                    cachedVoice = voiceCatalog?.first(where: NovelSpeechDefaultVoice.matches)
                        ?? AVSpeechSynthesisVoice(language: "zh-CN")
                } else {
                    cachedVoice = AVSpeechSynthesisVoice(identifier: voiceID) ?? AVSpeechSynthesisVoice(language: "zh-CN")
                }
                cachedVoiceID = voiceID
            }
            guard accepts(request) else { return }
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = cachedVoice
            utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * Float(speed)))
            requestLock.withLock {
                utteranceID = ObjectIdentifier(utterance)
                currentRequest = request
            }
            guard accepts(request) else { return }
            synthesizer.speak(utterance)
        }
    }

    func cancel() {
        requestLock.withLock { acceptedRequest = nil }
        queue.async { [self] in
            requestLock.withLock {
                utteranceID = nil
                currentRequest = nil
            }
            synthesizer?.stopSpeaking(at: .immediate)
        }
    }

    func loadVoices(request: UUID, force: Bool) {
        queue.async { [self] in
            if force || voiceCatalog == nil { voiceCatalog = AVSpeechSynthesisVoice.speechVoices() }
            let voices = (voiceCatalog ?? []).map { voice in
                let language = Locale.current.localizedString(forIdentifier: voice.language) ?? voice.language
                let quality = voice.quality == .premium ? " · 高品质" : voice.quality == .enhanced ? " · 增强" : ""
                return NovelSpeechVoiceOption(id: voice.identifier, title: "\(voice.name)\(quality) · \(language)", language: voice.language, name: voice.name, isPreferredDefault: NovelSpeechDefaultVoice.matches(voice))
            }.sorted {
                let leftChinese = $0.language.hasPrefix("zh")
                let rightChinese = $1.language.hasPrefix("zh")
                if leftChinese != rightChinese { return leftChinese }
                if $0.language != $1.language { return $0.language < $1.language }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            cachedVoiceID = nil
            onEvent(.voices(request, voices))
        }
    }

    private func deliver(for id: ObjectIdentifier, event: @escaping @Sendable (UUID) -> NovelSpeechEvent) {
        let request: UUID? = requestLock.withLock {
            guard utteranceID == id, currentRequest == acceptedRequest else { return nil }
            return currentRequest
        }
        if let request { onEvent(event(request)) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        deliver(for: ObjectIdentifier(utterance)) { .started($0) }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        deliver(for: ObjectIdentifier(utterance)) { .finished($0) }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        deliver(for: ObjectIdentifier(utterance)) { .cancelled($0) }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        // Observe speech's own interruption, not the music/video session it may interrupt.
        deliver(for: ObjectIdentifier(utterance)) { .cancelled($0) }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let location = characterRange.location
        deliver(for: ObjectIdentifier(utterance)) { .progress($0, location) }
    }
}

@MainActor
final class NovelSpeechViewModel: ObservableObject {
    @Published private(set) var isReading = false
    @Published private(set) var isPreparing = false
    @Published private(set) var hasSession = false
    @Published private(set) var isLoadingVoices = false
    @Published private(set) var voiceLoadFailed = false
    @Published private(set) var chapterTitle = ""
    @Published private(set) var voices: [NovelSpeechVoiceOption] = []
    @Published private(set) var errorMessage: String?
    @Published private(set) var voiceID = UserDefaults.standard.string(forKey: "novel_speech_voice") ?? ""
    @Published private(set) var speed: Double = {
        let stored = UserDefaults.standard.double(forKey: "novel_speech_speed")
        return DSTheme.NovelSpeech.speedRange.contains(stored) ? stored : DSTheme.NovelSpeech.defaultSpeed
    }()
    @Published private(set) var sleepTimerMinutes: Int? = nil
    @Published private(set) var sleepTimerRemainingSeconds: Int = 0
    private var sleepTimerTask: Task<Void, Never>?

    private lazy var worker = NovelSpeechWorker { [weak self] event in
        Task { @MainActor in self?.handle(event) }
    }
    private var chapters: [NovelChapter] = []
    private var chapterIndex = 0
    private var offset = 0
    private var spokenOffset = 0
    private var segmentEnd = 0
    private var wantsPlayback = false
    private var requestID: UUID?
    private var voiceLoadID: UUID?
    private var loadedVoices = false
    private var continuationID = UUID()
    private var continuationTask: Task<Void, Never>?
    private var registered = false
    private var startupTask: Task<Void, Never>?
    private var voiceTimeoutTask: Task<Void, Never>?
    private var observations = Set<AnyCancellable>()

    init() {
        NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)
            .sink { [weak self] _ in
                Task { @MainActor in self?.refreshVoices(force: true) }
            }
            .store(in: &observations)
        #if os(iOS)
        NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .sink { [weak self] notification in
                let disconnected = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                if disconnected { Task { @MainActor in self?.pause() } }
            }
            .store(in: &observations)
        #endif
    }

    var defaultVoiceTitle: String {
        if loadedVoices, !voices.contains(where: \.isPreferredDefault) {
            return "系统普通话（Yue 未安装）"
        }
        return "Yue（Premium）"
    }

    var defaultVoiceHint: String {
        if loadedVoices, !voices.contains(where: \.isPreferredDefault) {
            return "请在系统设置下载 Yue 高品质音色；当前使用普通话。"
        }
        return "默认使用 Yue 高品质音色"
    }

    func refreshVoices(force: Bool = false) {
        guard !isLoadingVoices, force || !loadedVoices else { return }
        isLoadingVoices = true
        voiceLoadFailed = false
        let id = UUID()
        voiceLoadID = id
        worker.loadVoices(request: id, force: force)
        voiceTimeoutTask?.cancel()
        voiceTimeoutTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(DSTheme.NovelSpeech.voiceLoadTimeoutSeconds)) }
            catch { return }
            guard let self, voiceLoadID == id else { return }
            isLoadingVoices = false
            // Keep the request ID: a late response can still populate the cached choices.
            voiceLoadFailed = true
        }
    }

    func start(chapters: [NovelChapter], chapterIndex: Int, offset: Int) {
        stop()
        guard chapters.indices.contains(chapterIndex) else { return }
        self.chapters = chapters
        self.chapterIndex = chapterIndex
        self.offset = max(0, min(offset, (chapters[chapterIndex].content as NSString).length))
        spokenOffset = self.offset
        hasSession = true
        resume()
    }

    func resume() {
        guard hasSession, !wantsPlayback else { return }
        errorMessage = nil
        wantsPlayback = true
        isPreparing = true
        registerPlayback()
        MediaPlaybackCoordinator.shared.claim(.narration)
        speakNextSegment()
    }

    func pause(deactivateAudioSession: Bool = true) {
        guard wantsPlayback else { return }
        wantsPlayback = false
        isPreparing = false
        isReading = false
        cancelUtterance()
        offset = spokenOffset
        MediaPlaybackCoordinator.shared.release(.narration, deactivateAudioSession: deactivateAudioSession)
        updateNowPlaying()
    }

    func stop() {
        wantsPlayback = false
        isReading = false
        isPreparing = false
        hasSession = false
        errorMessage = nil
        cancelUtterance()
        chapters = []
        sleepTimerTask?.cancel()
        sleepTimerMinutes = nil
        sleepTimerRemainingSeconds = 0
        if registered {
            MediaPlaybackCoordinator.shared.unregister(.narration)
            registered = false
        }
    }

    func setSleepTimer(minutes: Int?) {
        sleepTimerTask?.cancel()
        sleepTimerMinutes = minutes
        guard let minutes, minutes > 0 else {
            sleepTimerRemainingSeconds = 0
            return
        }
        sleepTimerRemainingSeconds = minutes * 60
        sleepTimerTask = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
                guard let self, let _ = self.sleepTimerMinutes else { return }
                if self.sleepTimerRemainingSeconds > 1 {
                    self.sleepTimerRemainingSeconds -= 1
                } else {
                    self.sleepTimerRemainingSeconds = 0
                    self.sleepTimerMinutes = nil
                    self.pause()
                    return
                }
            }
        }
    }

    func selectVoice(_ identifier: String) {
        guard voiceID != identifier else { return }
        voiceID = identifier
        UserDefaults.standard.set(identifier, forKey: "novel_speech_voice")
        restartWithSettings()
    }

    func setSpeed(_ value: Double) {
        let clamped = min(max(value, DSTheme.NovelSpeech.speedRange.lowerBound), DSTheme.NovelSpeech.speedRange.upperBound)
        guard speed != clamped else { return }
        speed = clamped
        UserDefaults.standard.set(speed, forKey: "novel_speech_speed")
        restartWithSettings()
    }

    private func registerPlayback() {
        guard !registered else { return }
        registered = true
        MediaPlaybackCoordinator.shared.register(.narration, pause: { [weak self] in
            self?.pause(deactivateAudioSession: false)
        }, command: { [weak self] command in
            guard let self else { return }
            switch command {
            case .play: resume()
            case .pause: pause()
            case .toggle: wantsPlayback ? pause() : resume()
            case .rate(let value): setSpeed(Double(value))
            default: break
            }
        }, refreshInfo: { [weak self] in self?.updateNowPlaying() })
    }

    private func updateNowPlaying() {
        #if os(iOS)
        guard MediaPlaybackCoordinator.shared.preferredSource == .narration else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: chapterTitle,
            MPMediaItemPropertyArtist: "小说朗读",
            MPNowPlayingInfoPropertyPlaybackRate: isReading ? speed : 0
        ]
        #endif
    }

    private func cancelUtterance() {
        startupTask?.cancel()
        startupTask = nil
        requestID = nil
        continuationID = UUID()
        continuationTask?.cancel()
        continuationTask = nil
        worker.cancel()
    }

    private func restartWithSettings() {
        errorMessage = nil
        guard hasSession else { return }
        cancelUtterance()
        offset = spokenOffset
        isReading = false
        if wantsPlayback { speakNextSegment() }
    }

    private func handle(_ event: NovelSpeechEvent) {
        switch event {
        case .voices(let id, let options):
            guard voiceLoadID == id else { return }
            voiceTimeoutTask?.cancel()
            voiceTimeoutTask = nil
            voiceLoadID = nil
            loadedVoices = true
            voiceLoadFailed = false
            isLoadingVoices = false
            if voices != options { voices = options }
        case .started(let id):
            guard requestID == id, wantsPlayback else { return }
            startupTask?.cancel()
            startupTask = nil
            isPreparing = false
            isReading = true
            errorMessage = nil
            updateNowPlaying()
        case .progress(let id, let location):
            guard requestID == id, wantsPlayback else { return }
            spokenOffset = offset + location
        case .finished(let id):
            guard requestID == id, wantsPlayback else { return }
            startupTask?.cancel()
            requestID = nil
            offset = segmentEnd
            spokenOffset = offset
            // READER-SPEECH-CONTINUE-V4: Chapter boundaries are not playback boundaries.
            if chapters.indices.contains(chapterIndex), offset >= (chapters[chapterIndex].content as NSString).length {
                advanceChapter()
            }
            scheduleNextSegment()
        case .cancelled(let id):
            guard requestID == id else { return }
            pause()
            errorMessage = "系统中断了朗读，请重试。"
        }
    }

    private func awaitStart(of id: UUID) {
        startupTask?.cancel()
        startupTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(DSTheme.NovelSpeech.startupTimeoutSeconds)) }
            catch { return }
            guard let self, requestID == id else { return }
            pause()
            errorMessage = "系统朗读启动超时，请重试或切换音色。"
        }
    }

    private func advanceChapter() {
        chapterIndex += 1
        offset = 0
        spokenOffset = 0
        segmentEnd = 0
    }

    private func scheduleNextSegment() {
        continuationTask?.cancel()
        let continuation = continuationID
        continuationTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self,
                  continuationID == continuation, wantsPlayback else { return }
            continuationTask = nil
            speakNextSegment()
        }
    }

    // One bounded segment at a time; no synchronous whole-book scan on the UI thread.
    private func speakNextSegment() {
        guard wantsPlayback else { return }
        guard chapters.indices.contains(chapterIndex) else { stop(); return }
        let source = chapters[chapterIndex].content as NSString
        guard offset < source.length else {
            advanceChapter()
            // Skip empty chapters without releasing playback ownership or resetting the sleep timer.
            scheduleNextSegment()
            return
        }
        let safeRange = source.rangeOfComposedCharacterSequences(for: NSRange(
            location: offset, length: min(DSTheme.NovelSpeech.utteranceLength, source.length - offset)
        ))
        let candidate = source.substring(with: safeRange) as NSString
        let boundary = candidate.rangeOfCharacter(from: CharacterSet(charactersIn: "。！？；\n.!?;"), options: .backwards)
        let length = boundary.location == NSNotFound ? safeRange.length : NSMaxRange(boundary)
        let range = NSRange(location: safeRange.location, length: length)
        let text = source.substring(with: range)
        segmentEnd = NSMaxRange(range)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            offset = segmentEnd
            scheduleNextSegment()
            return
        }
        offset = range.location
        spokenOffset = offset
        let title = chapters[chapterIndex].title
        if chapterTitle != title { chapterTitle = title }
        isPreparing = !isReading
        let id = UUID()
        requestID = id
        awaitStart(of: id)
        worker.speak(text, voiceID: voiceID, speed: speed, request: id)
    }
}
// MARK: - 动态音频波形律动组件
struct NovelSpeechWaveformView: View {
    let isPlaying: Bool
    @State private var phase: CGFloat = 0

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<5) { index in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(DSTheme.Colors.novelAccent)
                    .frame(width: 3, height: isPlaying ? barHeight(for: index) : 5)
                    .animation(
                        isPlaying
                            ? .easeInOut(duration: 0.45).repeatForever().delay(Double(index) * 0.08)
                            : .easeOut(duration: 0.25),
                        value: isPlaying ? phase : 0
                    )
            }
        }
        .frame(height: 22)
        .onAppear {
            if isPlaying { phase = 1 }
        }
        .onChange(of: isPlaying) { _, playing in
            phase = playing ? 1 : 0
        }
    }

    private func barHeight(for index: Int) -> CGFloat {
        let heights: [CGFloat] = [10, 18, 14, 22, 12]
        return heights[index % heights.count]
    }
}

// MARK: - 语音音色选择抽屉
struct NovelSpeechVoicePickerSheet: View {
    @ObservedObject var model: NovelSpeechViewModel
    let onDismiss: () -> Void
    @State private var searchText = ""

    private var filteredVoices: [NovelSpeechVoiceOption] {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return model.voices
        }
        return model.voices.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            $0.name.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        #if canImport(UIKit)
                        UISelectionFeedbackGenerator().selectionChanged()
                        #endif
                        model.selectVoice("")
                        onDismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(model.defaultVoiceTitle)
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .foregroundStyle(DSTheme.Colors.primaryText)
                                Text(model.defaultVoiceHint)
                                    .font(.system(size: 12))
                                    .foregroundStyle(DSTheme.Colors.secondaryText)
                            }
                            Spacer()
                            if model.voiceID.isEmpty {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(DSTheme.Colors.novelAccent)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text("默认推荐")
                }

                Section {
                    if model.isLoadingVoices && model.voices.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView("正在加载可用音色…")
                                .padding(.vertical, 12)
                            Spacer()
                        }
                    } else if filteredVoices.isEmpty {
                        Text("未找到匹配的音色")
                            .font(.subheadline)
                            .foregroundStyle(DSTheme.Colors.secondaryText)
                    } else {
                        ForEach(filteredVoices) { voice in
                            Button {
                                #if canImport(UIKit)
                                UISelectionFeedbackGenerator().selectionChanged()
                                #endif
                                model.selectVoice(voice.id)
                                onDismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(voice.name)
                                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                                .foregroundStyle(DSTheme.Colors.primaryText)
                                            if voice.title.contains("高品质") {
                                                Text("高品质")
                                                    .font(.system(size: 10, weight: .bold))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Color.orange.opacity(0.16), in: Capsule())
                                                    .foregroundStyle(Color.orange)
                                            } else if voice.title.contains("增强") {
                                                Text("增强")
                                                    .font(.system(size: 10, weight: .bold))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(DSTheme.Colors.novelAccent.opacity(0.16), in: Capsule())
                                                    .foregroundStyle(DSTheme.Colors.novelAccent)
                                            }
                                        }

                                        Text(voice.language)
                                            .font(.system(size: 12))
                                            .foregroundStyle(DSTheme.Colors.secondaryText)
                                    }

                                    Spacer()

                                    if model.voiceID == voice.id {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(DSTheme.Colors.novelAccent)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("系统安装音色 · 共 \(model.voices.count) 款")
                } footer: {
                    Text("音色由 iOS 系统语音引擎提供。可在「系统设置 > 辅助功能 > 朗读内容 > 声音」中下载更多免费的高品质与超高品质音色。")
                        .font(.caption2)
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                }
            }
            .searchable(text: $searchText, prompt: "搜索音色或方言")
            .navigationTitle("选择朗读音色")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", action: onDismiss)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 全新超轻拟态液态玻璃语音朗读控制面板
struct NovelSpeechSettingsWindow: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: NovelSpeechViewModel
    let restartTitle: String
    let onRestart: () -> Void
    let onDismiss: () -> Void
    @State private var speed: Double
    @State private var isVoicePickerPresented = false

    private let speedPresets: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]
    private let timerPresets: [(Int?, String)] = [(nil, "不定时"), (15, "15分钟"), (30, "30分钟"), (60, "60分钟")]

    init(model: NovelSpeechViewModel, restartTitle: String, onRestart: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        self.model = model
        self.restartTitle = restartTitle
        self.onRestart = onRestart
        self.onDismiss = onDismiss
        _speed = State(initialValue: model.speed)
    }

    private var currentVoiceTitle: String {
        if let voice = model.voices.first(where: { $0.id == model.voiceID }) {
            return voice.title
        }
        return model.voiceID.isEmpty ? model.defaultVoiceTitle : "已选音色（暂不可用）"
    }

    private func formatSeconds(_ seconds: Int) -> String {
        let m = seconds / 60
        let s = seconds % 60
        return String(format: "%02d:%02d", m, s)
    }

    var body: some View {
        // READER-SPEECH-SHEET-V3: Match chapter navigation's native medium/large sheet.
        VStack(spacing: 0) {
            // 1. 顶部控制栏: 状态徽标 + 标题 + 关闭按钮
            HStack {
                // 朗读状态微标
                HStack(spacing: 6) {
                    if model.isPreparing {
                        ProgressView().controlSize(.small)
                        Text("准备音频…")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(DSTheme.Colors.novelAccent)
                    } else if model.isReading {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 8, height: 8)
                        Text("正在朗读")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.green)
                    } else if model.hasSession {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 8, height: 8)
                        Text("已暂停")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.orange)
                    } else {
                        Circle()
                            .fill(Color.gray)
                            .frame(width: 8, height: 8)
                        Text("未开始")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(DSTheme.Colors.secondaryText)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color(uiColor: .tertiarySystemFill))
                )

                Spacer()

                Text("语音朗读")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(DSTheme.Colors.primaryText)

                Spacer()

                Button {
                    onDismiss()
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    // 2. 当前朗读章节卡片 + 动态波形
                    currentTrackCard

                    // 3. 核心大按键播放坞 (停止 / 播放暂停 / 重新朗读)
                    mainPlaybackControls

                    // 4. 语速调节卡片 (快捷分段胶囊 + 微调滑块)
                    speedRegulationCard

                    // 5. 音色选择卡片
                    voiceSelectionCard

                    // 6. 定时关闭卡片
                    sleepTimerCard

                    // 提示文案与错误信息
                    if let message = model.errorMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12))
                            Text(message)
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(Color.orange)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.orange.opacity(0.12), in: Capsule())
                    }

                    Text("音色由 iOS 系统 TTS 引擎驱动，可在「设置 > 辅助功能」获取更多声音")
                        .font(.system(size: 11))
                        .foregroundStyle(DSTheme.Colors.secondaryText.opacity(0.8))
                        .padding(.top, 4)
                        .padding(.bottom, 8)
                }
                .padding(.horizontal, 20)
            }
        }
        .padding(.top, DSTheme.Spacing.md)
        .padding(.bottom, DSTheme.Spacing.sm)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(.ultraThinMaterial)
        .interactiveDismissDisabled(false)
        .onAppear { model.refreshVoices() }
        .onChange(of: model.speed) { _, value in speed = value }
        .sheet(isPresented: $isVoicePickerPresented) {
            NovelSpeechVoicePickerSheet(model: model, onDismiss: { isVoicePickerPresented = false })
        }
    }

    // MARK: - 子卡片组件

    // 2. 当前朗读章节与波形卡片
    private var currentTrackCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [DSTheme.Colors.novelAccent, DSTheme.Colors.novelAccent.opacity(0.75)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 44, height: 44)
                    .shadow(color: DSTheme.Colors.novelAccent.opacity(0.35), radius: 6, x: 0, y: 3)

                Image(systemName: "headphones")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(model.chapterTitle.isEmpty ? "当前章节" : model.chapterTitle)
                    .font(.system(size: 15, weight: .bold, design: .serif))
                    .foregroundStyle(DSTheme.Colors.primaryText)
                    .lineLimit(1)

                Text(model.isReading ? "正在流畅朗读中…" : (model.hasSession ? "朗读已暂停，点击播放继续" : "点击播放开始朗读本书"))
                    .font(.system(size: 12))
                    .foregroundStyle(DSTheme.Colors.secondaryText)
                    .lineLimit(1)
            }

            Spacer()

            NovelSpeechWaveformView(isPlaying: model.isReading)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground).opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.1), lineWidth: 0.8)
        )
    }

    // 3. 核心播放控制大按键
    private var mainPlaybackControls: some View {
        HStack(spacing: 32) {
            // 停止按键
            VStack(spacing: 6) {
                Button {
                    #if canImport(UIKit)
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    #endif
                    model.stop()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color(uiColor: .tertiarySystemFill))
                            .frame(width: 46, height: 46)

                        Image(systemName: "square.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(model.hasSession ? DSTheme.Colors.primaryText : DSTheme.Colors.secondaryText.opacity(0.4))
                    }
                }
                .buttonStyle(.plain)
                .disabled(!model.hasSession)

                Text("停止")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DSTheme.Colors.secondaryText)
            }

            // 主播放/暂停圆钮
            VStack(spacing: 6) {
                Button {
                    #if canImport(UIKit)
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    #endif
                    if model.isReading || model.isPreparing {
                        model.pause()
                    } else if model.hasSession {
                        model.resume()
                    } else {
                        onRestart()
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [DSTheme.Colors.novelAccent, DSTheme.Colors.novelAccent.opacity(0.85)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 66, height: 66)
                            .shadow(color: DSTheme.Colors.novelAccent.opacity(0.4), radius: 10, x: 0, y: 4)

                        if model.isPreparing {
                            ProgressView()
                                .tint(.white)
                        } else if model.isReading {
                            Image(systemName: "pause.fill")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(.white)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: 2)
                        }
                    }
                }
                .buttonStyle(.plain)

                Text(model.isReading ? "暂停" : (model.hasSession ? "继续" : "开始朗读"))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(DSTheme.Colors.novelAccent)
            }

            // 重新朗读当前页/本章
            VStack(spacing: 6) {
                Button {
                    #if canImport(UIKit)
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    #endif
                    onRestart()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color(uiColor: .tertiarySystemFill))
                            .frame(width: 46, height: 46)

                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(DSTheme.Colors.primaryText)
                    }
                }
                .buttonStyle(.plain)

                Text(restartTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DSTheme.Colors.secondaryText)
            }
        }
        .padding(.vertical, 4)
    }

    // 4. 语速调节卡片
    private var speedRegulationCard: some View {
        VStack(spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "gauge.with.dots.needle.33percent")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(DSTheme.Colors.novelAccent)
                    Text("朗读语速")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(DSTheme.Colors.primaryText)
                }

                Spacer()

                Text("\(speed, specifier: "%.1f")×")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(DSTheme.Colors.novelAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(DSTheme.Colors.novelAccent.opacity(0.12), in: Capsule())
            }

            // 快捷分段胶囊
            HStack(spacing: 8) {
                ForEach(speedPresets, id: \.self) { preset in
                    let isSelected = abs(speed - preset) < 0.05
                    Button {
                        #if canImport(UIKit)
                        UISelectionFeedbackGenerator().selectionChanged()
                        #endif
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            speed = preset
                            model.setSpeed(preset)
                        }
                    } label: {
                        Text("\(preset, specifier: preset == 1.0 || preset == 2.0 ? "%.0f" : "%.2f")×")
                            .font(.system(size: 12, weight: isSelected ? .bold : .medium, design: .rounded))
                            .foregroundStyle(isSelected ? .white : DSTheme.Colors.secondaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(DSTheme.Colors.novelAccent)
                                        .shadow(color: DSTheme.Colors.novelAccent.opacity(0.3), radius: 4, x: 0, y: 1)
                                } else {
                                    Capsule()
                                        .fill(Color(uiColor: .tertiarySystemFill))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }

            // 连续微调滑块 (乌龟与兔子)
            HStack(spacing: 12) {
                Image(systemName: "tortoise.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(DSTheme.Colors.secondaryText)

                Slider(value: $speed, in: DSTheme.NovelSpeech.speedRange, step: DSTheme.NovelSpeech.speedStep, onEditingChanged: { editing in
                    if !editing { model.setSpeed(speed) }
                })
                .tint(DSTheme.Colors.novelAccent)
                .accessibilityLabel("朗读语速连续调节")

                Image(systemName: "hare.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(DSTheme.Colors.secondaryText)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground).opacity(0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
        )
    }

    // 5. 音色选择卡片
    private var voiceSelectionCard: some View {
        Button {
            isVoicePickerPresented = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(DSTheme.Colors.novelAccent.opacity(0.12))
                        .frame(width: 36, height: 36)

                    Image(systemName: "person.wave.2.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DSTheme.Colors.novelAccent)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("朗读音色")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DSTheme.Colors.secondaryText)

                    Text(currentVoiceTitle)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(DSTheme.Colors.primaryText)
                        .lineLimit(1)
                }

                Spacer()

                HStack(spacing: 4) {
                    Text("切换")
                        .font(.system(size: 12, weight: .medium))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(DSTheme.Colors.novelAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(DSTheme.Colors.novelAccent.opacity(0.1), in: Capsule())
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground).opacity(0.4))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    // 6. 定时关闭卡片
    private var sleepTimerCard: some View {
        VStack(spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "moon.zzz.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.orange)
                    Text("定时关闭")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(DSTheme.Colors.primaryText)
                }

                Spacer()

                if model.sleepTimerMinutes != nil && model.sleepTimerRemainingSeconds > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "timer")
                            .font(.system(size: 11))
                        Text("剩余 \(formatSeconds(model.sleepTimerRemainingSeconds))")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(Color.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.14), in: Capsule())
                } else {
                    Text("未开启")
                        .font(.system(size: 11))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                }
            }

            // 快捷定时胶囊
            HStack(spacing: 8) {
                ForEach(timerPresets, id: \.1) { (minutes, label) in
                    let isSelected = model.sleepTimerMinutes == minutes
                    Button {
                        #if canImport(UIKit)
                        UISelectionFeedbackGenerator().selectionChanged()
                        #endif
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            model.setSleepTimer(minutes: minutes)
                        }
                    } label: {
                        Text(label)
                            .font(.system(size: 12, weight: isSelected ? .bold : .medium, design: .rounded))
                            .foregroundStyle(isSelected ? .white : DSTheme.Colors.secondaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(Color.orange)
                                        .shadow(color: Color.orange.opacity(0.35), radius: 4, x: 0, y: 1)
                                } else {
                                    Capsule()
                                        .fill(Color(uiColor: .tertiarySystemFill))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground).opacity(0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
        )
    }
}
