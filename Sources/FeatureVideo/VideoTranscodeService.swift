// APPLE-PLAYER-V1: System export only. No cross-format FFmpeg remux or implicit import transcoding.
import Foundation
import AVFoundation

public final class VideoTranscodeService: Sendable {
    public static let shared = VideoTranscodeService()
    private init() {}
    public func transcodeToCompatibleFormat(sourceURL: URL,
                                           presetName: String = AVAssetExportPresetPassthrough) async throws -> (outputURL: URL, newFileSizeDescription: String) {
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessing { sourceURL.stopAccessingSecurityScopedResource() } }
        guard sourceURL.isFileURL else { throw ExportFailure.unsupported }
        let asset = AVURLAsset(url: sourceURL)
        guard try await asset.load(.isPlayable) else { throw ExportFailure.unsupported }
        // Passthrough does not re-encode or silently reduce resolution / frame rate.
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
              session.supportedFileTypes.contains(.mp4) else { throw ExportFailure.unsupported }
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Videos", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let output = directory.appendingPathComponent("native_export_\(UUID().uuidString).mp4")
        session.outputURL = output
        session.outputFileType = .mp4
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at: output) } }
        // iOS 17 export session is not Sendable; only its cancellation method is used concurrently.
        nonisolated(unsafe) let cancellationSession = session
        await withTaskCancellationHandler { await session.export() } onCancel: { cancellationSession.cancelExport() }
        try Task.checkCancellation()
        guard session.status == .completed else { throw session.error ?? ExportFailure.failed }
        guard let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0,
              try await AVURLAsset(url: output).load(.isPlayable) else { throw ExportFailure.failed }
        committed = true
        return (output, ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
    }
    private enum ExportFailure: LocalizedError {
        case unsupported, failed
        var errorDescription: String? {
            switch self {
            case .unsupported: return "系统无法直接读取此资源或无损导出为 MP4。纯苹果版本不提供跨编码修复，请重新导入兼容片源。"
            case .failed: return "系统导出未完成，原视频保持不变。"
            }
        }
    }
}
