import SwiftUI
import Observation
import UniformTypeIdentifiers
import CoreStorage
import CoreDesignSystem

// VIDEO-GROUP-DRAG-V1: An app-local ID payload; dragging never exports the video file.
enum VideoGroupingDragTransfer {
    static let type = UTType(exportedAs: "com.watchandread.video-library-item", conformingTo: .data)

    static func provider(for id: UUID) -> NSItemProvider {
        let provider = NSItemProvider()
        let data = Data(id.uuidString.utf8)
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }
}

enum VideoGroupingDropTarget: Equatable, Sendable {
    case video(UUID)
    case group(UUID)

    var id: UUID {
        switch self {
        case .video(let id), .group(let id): return id
        }
    }
}

struct VideoDragGroupRequest: Identifiable {
    let id = UUID()
    let videoIDs: [UUID]
    let suggestedName: String
}

@Observable @MainActor
final class VideoGroupingDragModel {
    var isNamingPresented = false
    var draftName = ""
    var hoveredTarget: VideoGroupingDropTarget?
    private(set) var pendingCreation: VideoDragGroupRequest?
    private var draggedVideoID: UUID?
    private var generation = UUID()
    private var isResolvingDrop = false
    @ObservationIgnored private var presentationTask: Task<Void, Never>?
    private let storage = StorageCoordinator.shared

    func beginDragging(_ id: UUID) -> NSItemProvider {
        generation = UUID()
        isResolvingDrop = false
        presentationTask?.cancel()
        presentationTask = nil
        draggedVideoID = id
        hoveredTarget = nil
        return VideoGroupingDragTransfer.provider(for: id)
    }

    func canDrop(on target: VideoGroupingDropTarget) -> Bool {
        guard let source = draggedVideoID, !isResolvingDrop, pendingCreation == nil else { return false }
        if case .video(let targetID) = target { return source != targetID }
        return true
    }

    func accept(_ providers: [NSItemProvider], on target: VideoGroupingDropTarget) -> Bool {
        guard canDrop(on: target), let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(VideoGroupingDragTransfer.type.identifier)
        }) else { return false }
        let expectedGeneration = generation
        isResolvingDrop = true
        hoveredTarget = nil
        provider.loadDataRepresentation(forTypeIdentifier: VideoGroupingDragTransfer.type.identifier) { [weak self] data, _ in
            let source = data.flatMap { String(data: $0, encoding: .utf8) }.flatMap(UUID.init(uuidString:))
            Task { @MainActor in
                guard let self, self.generation == expectedGeneration else { return }
                self.isResolvingDrop = false
                guard let source, self.draggedVideoID == source else { return }
                self.draggedVideoID = nil
                self.receive(source, on: target)
            }
        }
        return true
    }

    private func receive(_ sourceID: UUID, on target: VideoGroupingDropTarget) {
        guard let source = storage.videoItems.first(where: { $0.id == sourceID }) else { return }
        #if canImport(UIKit)
        ContextMenuStateTracker.shared.dismissActiveMenu()
        #endif
        switch target {
        case .group(let groupID):
            guard let group = storage.videoGroups.first(where: { $0.id == groupID }),
                  !group.videoIDs.contains(sourceID) else { return }
            storage.addVideos([sourceID], to: groupID)
        case .video(let targetID):
            guard targetID != sourceID,
                  let other = storage.videoItems.first(where: { $0.id == targetID }) else { return }
            let ids = [targetID, sourceID]
            guard areUngrouped(ids) else { return }
            let request = VideoDragGroupRequest(videoIDs: ids, suggestedName: VideoGroupNameSuggestion.suggest(other.title, source.title))
            // Wait for the system drag/context-menu presentation to finish before opening the alert.
            let expectedGeneration = generation
            presentationTask?.cancel()
            presentationTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(DSTheme.VideoGroupingDrag.namingDelay)) }
                catch { return }
                guard let self, generation == expectedGeneration, areUngrouped(ids) else { return }
                draftName = ""
                pendingCreation = request
                isNamingPresented = true
            }
        }
    }

    func confirm(_ request: VideoDragGroupRequest) {
        guard pendingCreation?.id == request.id else { return }
        let entered = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = entered.isEmpty ? request.suggestedName : entered
        if areUngrouped(request.videoIDs) {
            storage.createVideoGroup(title: title, videoIDs: request.videoIDs)
        }
        cancelNaming()
    }

    func cancelNaming() {
        isNamingPresented = false
        pendingCreation = nil
        draftName = ""
    }

    func cancelInteraction() {
        generation = UUID()
        draggedVideoID = nil
        hoveredTarget = nil
        isResolvingDrop = false
        presentationTask?.cancel()
        presentationTask = nil
        cancelNaming()
    }

    private func areUngrouped(_ ids: [UUID]) -> Bool {
        let existing = Set(storage.videoItems.map(\.id))
        let grouped = Set(storage.videoGroups.flatMap(\.videoIDs))
        return ids.allSatisfy { existing.contains($0) && !grouped.contains($0) }
    }
}

// Suggestions remain TextField placeholders; the actual editing buffer always starts empty.
private enum VideoGroupNameSuggestion {
    static func suggest(_ first: String, _ second: String) -> String {
        let first = baseName(first)
        let second = baseName(second)
        let pairs = zip(first, second)
        var common = String(pairs.prefix { String($0.0).caseInsensitiveCompare(String($0.1)) == .orderedSame }.map(\.0))
        let nextFirst = first.dropFirst(common.count).first
        let nextSecond = second.dropFirst(common.count).first
        // Reject partial English words, e.g. "Marvel" / "Marvin" -> "Marv".
        if let a = nextFirst, let b = nextSecond, a.isASCII && b.isASCII, a.isLetter && b.isLetter {
            common = common.lastIndex(where: { !$0.isLetter && !$0.isNumber }).map { String(common[..<$0]) } ?? ""
        }
        common = common.replacingOccurrences(of: #"(?i)[\s._\-–—]*(?:第\s*\d*|S\d+E\d*|EP?\d+|\d+)\s*$"#, with: "", options: .regularExpression)
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "._-–—·:：|/\\"))
        common = common.trimmingCharacters(in: trim)
        // Keep balanced title brackets; discard only unfinished wrappers at the shared boundary.
        for (opening, closing) in [("[", "]"), ("(", ")"), ("【", "】"), ("（", "）"), ("《", "》")] {
            if common.hasSuffix(opening) { common.removeLast() }
            if common.hasPrefix(opening), !common.contains(closing) { common.removeFirst() }
        }
        common = common.trimmingCharacters(in: trim)
        let generic: Set<String> = ["img", "dsc", "vid", "video", "movie", "screenrecording", "屏幕录制", "未命名", "the", "episode", "season"]
        guard common.count >= 2, common.contains(where: \.isLetter), !generic.contains(common.lowercased()) else { return "新建分组" }
        return String(common.prefix(60))
    }

    private static func baseName(_ title: String) -> String {
        let title = title.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = (title as NSString).pathExtension.lowercased()
        return InfuseSupportedFormats.videoExtensions.contains(ext) ? (title as NSString).deletingPathExtension : title
    }
}

struct VideoGroupingDropModifier: ViewModifier {
    @Bindable var model: VideoGroupingDragModel
    let target: VideoGroupingDropTarget

    func body(content: Content) -> some View {
        content
            .overlay {
                if model.hoveredTarget == target, model.canDrop(on: target) {
                    RoundedRectangle(cornerRadius: DSTheme.VideoCard.cornerRadius, style: .continuous)
                        .strokeBorder(DSTheme.Colors.videoAccent, lineWidth: DSTheme.VideoGroupingDrag.targetBorder)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [VideoGroupingDragTransfer.type], isTargeted: Binding(get: {
                model.hoveredTarget == target
            }, set: { targeted in
                if targeted { model.hoveredTarget = target }
                else if model.hoveredTarget == target { model.hoveredTarget = nil }
            })) { providers in
                model.accept(providers, on: target)
            }
    }
}
