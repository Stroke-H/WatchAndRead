import Foundation
import SwiftUI

/// One picked-up stack owns one shuffled identifier snapshot and one seen set.
@MainActor
final class NovelSharePoolDeckModel: ObservableObject {
    @Published private(set) var current: SharePoolItem?
    @Published private(set) var next: SharePoolItem?
    @Published private(set) var isLoading = false
    @Published private(set) var isUpdatingLike = false
    @Published private(set) var isPrepared = false
    @Published private(set) var remainingCount = 0
    @Published var errorMessage: String?
    private var seen: Set<UUID>
    private var candidates: [UUID] = []
    private var cursor = 0
    private var buffer: [SharePoolItem] = []
    private var work: Task<Void, Never>?
    private var workID: UUID?
    private var stopped = false
    private let fixturePool: [SharePoolItem]?

    init(initial: SharePoolItem, fixturePool: [SharePoolItem]? = nil) {
        current = initial
        seen = [initial.id]
        self.fixturePool = fixturePool
    }

    var canAdvance: Bool { isPrepared && !isLoading && !isUpdatingLike && !stopped && current != nil }

    func resume() { stopped = false; start() }

    func start() {
        guard work == nil, !stopped else { return }
        if isPrepared && buffer.count >= 2 { return }
        isLoading = true
        let generation = UUID()
        workID = generation
        work = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.workID == generation {
                    self.isLoading = false; self.work = nil; self.workID = nil
                }
            }
            do {
                if !self.isPrepared {
                    let ids: [UUID]
                    if let fixturePool { ids = fixturePool.map(\.id) }
                    else { ids = try await NovelSharePoolAPI.shared.allShareIDs() }
                    try Task.checkCancellation()
                    var unique: Set<UUID> = []
                    self.candidates = ids.filter { !self.seen.contains($0) && unique.insert($0).inserted }.shuffled()
                    self.isPrepared = true
                }
                while self.buffer.count < 2 && self.cursor < self.candidates.count {
                    let id = self.candidates[self.cursor]
                    do {
                        let page: SharePoolItem
                        if let fixturePool, let sample = fixturePool.first(where: { $0.id == id }) { page = sample }
                        else { page = try await NovelSharePoolAPI.shared.page(id) }
                        try Task.checkCancellation()
                        self.cursor += 1
                        if !self.seen.contains(page.id), !self.buffer.contains(where: { $0.id == page.id }) {
                            self.buffer.append(page)
                        }
                    } catch SharePoolServiceError.http(404, _) {
                        try Task.checkCancellation()
                        self.cursor += 1
                        continue // A removed page is never substituted with an already-seen page.
                    } catch { throw error }
                }
                self.next = self.buffer.first
                self.remainingCount = self.buffer.count + self.candidates.count - self.cursor
                self.errorMessage = nil
            } catch is CancellationError { }
            catch {
                self.next = self.buffer.first
                self.remainingCount = self.buffer.count + self.candidates.count - self.cursor
                if !self.stopped { self.errorMessage = error.localizedDescription }
            }
        }
    }

    func advance() {
        guard canAdvance, errorMessage == nil else { return }
        guard !buffer.isEmpty else {
            current = nil
            next = nil
            remainingCount = 0
            return
        }
        current = buffer.removeFirst()
        if let current { seen.insert(current.id) }
        next = buffer.first
        remainingCount = buffer.count + candidates.count - cursor
        start()
    }

    /// Swiping left is an idempotent 'like', never a toggle/unlike.
    func likeCurrent() async -> Bool {
        guard let page = current else { return false }
        if page.isLiked { return true }
        return await setLiked(true)
    }

    func setLiked(_ liked: Bool) async -> Bool {
        guard let page = current, !isUpdatingLike else { return false }
        isUpdatingLike = true
        defer { isUpdatingLike = false }
        do {
            let result: SharePoolLikeState
            if fixturePool != nil {
                let delta = page.isLiked == liked ? 0 : (liked ? 1 : -1)
                result = SharePoolLikeState(likesCount: max(0, page.likesCount + delta), isLiked: liked)
            } else { result = try await NovelSharePoolAPI.shared.setLike(page.id, liked: liked) }
            try Task.checkCancellation()
            guard !stopped, current?.id == page.id else { return false }
            current?.isLiked = result.isLiked
            current?.likesCount = result.likesCount
            if fixturePool == nil { NovelSharePoolStorage.shared.applyLike(result, for: page.id) }
            errorMessage = nil
            return true
        } catch is CancellationError { return false }
        catch {
            if !stopped { errorMessage = "喜欢未保存：" + error.localizedDescription }
            return false
        }
    }

    func stop() {
        stopped = true
        work?.cancel()
        work = nil
        workID = nil
        isLoading = false
    }
}
