// APPLE-PLAYER-V1: Metadata uses Apple frameworks only. Existing model names preserve UI compatibility.
import Foundation
import AVFoundation
import CoreMedia
import CoreGraphics
import AudioToolbox
#if canImport(UIKit)
import UIKit
#endif
#if canImport(Cinematic)
import Cinematic
#endif

public enum InfuseDecodeMode: String, CaseIterable, Sendable {
    case systemNative = "Apple 原生播放"
    public var shortLabel: String { "Apple 原生" }
    public var iconName: String { "play.rectangle.fill" }
    public var subtitleDescription: String { "由 Apple AVPlayer 管理解码；不支持的格式不会自动转码或切换其他内核。" }
}

public struct InfuseAudioTrackInfo: Identifiable, Sendable, Equatable {
    public let id: Int32
    public let name: String
    public let codecName: String
    public let language: String?	
    public let channelsDescription: String
    public let sampleRate: Int
    public let bitRate: Int64
    public var isSelected: Bool
    
    public var displayTitle: String {
        var parts: [String] = []
        if !name.isEmpty {
            parts.append(name)
        } else if let lang = language, !lang.isEmpty {
            parts.append(lang)
        } else {
            parts.append("音轨 #\(id)")
        }
        parts.append(codecName.uppercased())
        if !channelsDescription.isEmpty {
            parts.append(channelsDescription)
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

public struct InfuseSubtitleTrackInfo: Identifiable, Sendable, Equatable {
    public let id: String
    public let trackIndex: Int32?
    public let name: String
    public let codecName: String
    public let language: String?
    public let isExternal: Bool
    public let isImageSubtitle: Bool
    public var isSelected: Bool
    
    public var displayTitle: String {
        var parts: [String] = []
        if !name.isEmpty {
            parts.append(name)
        } else if let lang = language, !lang.isEmpty {
            parts.append(lang)
        } else {
            parts.append("字幕轨")
        }
        if isExternal {
            parts.append("外挂")
        } else if !codecName.isEmpty {
            parts.append(codecName.uppercased())
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - Infuse 深度媒体技术规格 (InfuseMediaSpecs)
public struct InfuseMediaSpecs: Sendable, Equatable {
    public var containerFormat: String
    public var durationSeconds: Double
    public var totalBitrate: Int64
    
    // 视频流核心参数
    public var videoCodecId: UInt32
    public var videoCodecName: String
    public var videoProfileName: String
    public var width: Int
    public var height: Int
    public var nominalFPS: Double
    public var bitDepth: Int
    public var pixelFormatName: String
    public var dynamicRangeTag: String // SDR / HDR10 / HLG / Dolby Vision
    public var colorPrimariesTag: String // BT.709 / BT.2020 / P3
    public var isInterlaced: Bool
    public var rotationDegrees: Int
    public var isCinematic: Bool // iPhone 电影效果模式 (Cinematic Mode)
    
    // 智能解码路由判定结果
    public var recommendedHardwareDecode: Bool
    public var activeDecoderDescription: String
    
    // 音轨与内嵌字幕概览
    public var primaryAudioSummary: String
    public var audioTrackCount: Int
    public var subtitleTrackCount: Int
    
    public init(
        containerFormat: String = "MP4",
        durationSeconds: Double = 0,
        totalBitrate: Int64 = 0,
        videoCodecId: UInt32 = 0,
        videoCodecName: String = "未知",
        videoProfileName: String = "",
        width: Int = 0,
        height: Int = 0,
        nominalFPS: Double = 0,
        bitDepth: Int = 0,
        pixelFormatName: String = "未知",
        dynamicRangeTag: String = "未知",
        colorPrimariesTag: String = "未知",
        isInterlaced: Bool = false,
        rotationDegrees: Int = 0,
        isCinematic: Bool = false,
        recommendedHardwareDecode: Bool = true,
        activeDecoderDescription: String = "Apple AVPlayer",
        primaryAudioSummary: String = "",
        audioTrackCount: Int = 0,
        subtitleTrackCount: Int = 0
    ) {
        self.containerFormat = containerFormat
        self.durationSeconds = durationSeconds
        self.totalBitrate = totalBitrate
        self.videoCodecId = videoCodecId
        self.videoCodecName = videoCodecName
        self.videoProfileName = videoProfileName
        self.width = width
        self.height = height
        self.nominalFPS = nominalFPS
        self.bitDepth = bitDepth
        self.pixelFormatName = pixelFormatName
        self.dynamicRangeTag = dynamicRangeTag
        self.colorPrimariesTag = colorPrimariesTag
        self.isInterlaced = isInterlaced
        self.rotationDegrees = rotationDegrees
        self.isCinematic = isCinematic
        self.recommendedHardwareDecode = recommendedHardwareDecode
        self.activeDecoderDescription = activeDecoderDescription
        self.primaryAudioSummary = primaryAudioSummary
        self.audioTrackCount = audioTrackCount
        self.subtitleTrackCount = subtitleTrackCount
    }
    
    /// 是否为竖屏构图视频（针对包含 90°/270° 旋转元数据的手机拍摄视频，或原生高度大于宽度的流）
    public var isPortrait: Bool { displayHeight > displayWidth }
    public var displayWidth: Int {
        rotationDegrees == 90 || rotationDegrees == 270 ? height : width
    }
    public var displayHeight: Int {
        rotationDegrees == 90 || rotationDegrees == 270 ? width : height
    }

    /// 实际物理显示宽高比 (Display Aspect Ratio)
    public var displayAspectRatio: CGFloat {
        let dh = displayHeight
        let dw = displayWidth
        guard dh > 0 && dw > 0 else { return 16.0 / 9.0 }
        return CGFloat(dw) / CGFloat(dh)
    }
    
    /// 分辨率商业等级徽章 (8K / 4K / 2K / 1080P / 720P / SD)
    public var resolutionBadge: String {
        let maxDim = max(width, height)
        if maxDim >= 7600 { return "8K UHD" }
        if maxDim >= 3800 { return "4K UHD" }
        if maxDim >= 2500 { return "2K QHD" }
        if maxDim >= 1900 { return "1080P" }
        if maxDim >= 1200 { return "720P" }
        if maxDim > 0 { return "\(min(width, height))P" }
        return "未知分辨率"
    }
    
    /// 标准化视频编码展示名 (HEVC / H.264 / AV1 / VP9 / ProRes / MPEG-4 / RMVB)
    public var normalizedVideoCodecDisplay: String {
        let lower = videoCodecName.lowercased()
        if lower.contains("hevc") || lower.contains("h265") { return "HEVC" }
        if lower.contains("h264") || lower.contains("avc") { return "H.264" }
        if lower.contains("av1") { return "AV1" }
        if lower.contains("vp9") { return "VP9" }
        if lower.contains("prores") { return "ProRes" }
        if lower.contains("mpeg4") || lower.contains("msmpeg4") { return "MPEG-4" }
        if lower.contains("rv40") || lower.contains("rv30") { return "RealVideo" }
        if lower.contains("wmv") || lower.contains("vc1") { return "VC-1/WMV" }
        if lower.contains("mpeg2") { return "MPEG-2" }
        return videoCodecName.uppercased()
    }
    
    /// 标准化帧率徽章 (如 "120fps" / "60fps" / "30fps" / "24fps")
    public var fpsBadge: String {
        guard nominalFPS > 0 else { return "" }
        let rounded = Int(nominalFPS.rounded())
        return "\(rounded)fps"
    }
    
    /// 播放器顶栏一行式精简徽章 (如: "VideoToolbox 硬解 · 4K 60fps HEVC 10bit HDR10")
    public var topBarSummaryBadge: String {
        var tags: [String] = [activeDecoderDescription]
        var mediaTag = resolutionBadge
        if !fpsBadge.isEmpty {
            mediaTag += " \(fpsBadge)"
        }
        mediaTag += " \(normalizedVideoCodecDisplay)"
        if bitDepth > 8 {
            mediaTag += " \(bitDepth)bit"
        }
        if dynamicRangeTag != "SDR" {
            mediaTag += " \(dynamicRangeTag)"
        }
        tags.append(mediaTag)
        if !primaryAudioSummary.isEmpty {
            tags.append(primaryAudioSummary)
        }
        return tags.joined(separator: " · ")
    }
    
    /// 媒体库卡片副标题摘要 (如: "4K 60fps · HEVC · 10-bit · HDR10 · AAC 5.1")
    public var libraryCardBadge: String {
        let cinematicSuffix = isCinematic ? " 电影效果" : ""
        let resAndFPS = fpsBadge.isEmpty ? "\(resolutionBadge)\(cinematicSuffix)" : "\(resolutionBadge) \(fpsBadge)\(cinematicSuffix)"
        var parts: [String] = [resAndFPS, normalizedVideoCodecDisplay]
        if bitDepth > 8 {
            parts.append("\(bitDepth)-bit")
        }
        if dynamicRangeTag != "SDR" {
            parts.append(dynamicRangeTag)
        }
        if !primaryAudioSummary.isEmpty {
            parts.append(primaryAudioSummary)
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}


public enum InfuseSupportedFormats {
    // Conservative file picker list; actual codec support is checked by AVAsset.
    public static let videoExtensions = ["mp4", "mov", "m4v", "3gp", "3g2"]
    public static let subtitleExtensions = ["srt", "vtt"]
    public static func isSupportedVideo(extension ext: String) -> Bool {
        videoExtensions.contains(ext.lowercased())
    }
    public static func isSupportedSubtitle(extension ext: String) -> Bool {
        subtitleExtensions.contains(ext.lowercased())
    }
    public static func canPlayURL(_ url: URL) -> Bool {
        url.isFileURL || ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }
}

public enum CinematicMediaDetector {
    public static func isCinematicVideo(url: URL) async -> Bool {
        #if canImport(Cinematic)
        return await CNAssetInfo.isCinematic(asset: AVURLAsset(url: url))
        #else
        return false
        #endif
    }
}

public enum InfuseMediaProbe {
    public static func validatePlayableVideo(at url: URL) async throws {
        guard InfuseSupportedFormats.canPlayURL(url) else { throw NativeVideoError.unsupported }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let asset = AVURLAsset(url: url)
        guard try await asset.load(.isPlayable) else { throw NativeVideoError.unsupported }
        if url.isFileURL {
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard !tracks.isEmpty else { throw NativeVideoError.noVideo }
        }
        try Task.checkCancellation()
    }
    private enum NativeVideoError: LocalizedError {
        case unsupported, noVideo
        var errorDescription: String? {
            switch self {
            case .unsupported: return "Apple 原生播放器不支持此视频容器、编码或协议，请选择兼容的 MOV/MP4 视频。"
            case .noVideo: return "该资源没有可读取的视频轨道。"
            }
        }
    }

    public static func probe(url: URL, using preparedAsset: AVURLAsset? = nil) async -> InfuseMediaSpecs? {
        guard InfuseSupportedFormats.canPlayURL(url) else { return nil }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let asset = preparedAsset ?? AVURLAsset(url: url)
        do {
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard let track = tracks.first, !Task.isCancelled else { return nil }
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let fps = try await track.load(.nominalFrameRate)
            let bitrate = try await track.load(.estimatedDataRate)
            let time = try await asset.load(.duration)
            let descriptions = try await track.load(.formatDescriptions)
            var specs = InfuseMediaSpecs()
            specs.containerFormat = url.pathExtension.isEmpty ? "STREAM" : url.pathExtension.uppercased()
            specs.width = Int(abs(size.width))
            specs.height = Int(abs(size.height))
            let angle = Int((atan2(transform.b, transform.a) * 180 / .pi).rounded())
            specs.rotationDegrees = (angle % 360 + 360) % 360
            specs.nominalFPS = Double(fps)
            specs.totalBitrate = Int64(max(bitrate, 0))
            specs.durationSeconds = time.seconds.isFinite ? max(time.seconds, 0) : 0
            if let description = descriptions.first {
                specs.videoCodecId = CMFormatDescriptionGetMediaSubType(description)
                specs.videoCodecName = codecName(specs.videoCodecId)
                let transfer = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
                if transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) {
                    specs.dynamicRangeTag = "HLG"
                } else if transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) {
                    specs.dynamicRangeTag = "PQ HDR"
                } else if transfer == (kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String) {
                    specs.dynamicRangeTag = "SDR"
                }
                if specs.videoCodecName == "Dolby Vision" { specs.dynamicRangeTag = "Dolby Vision" }
                specs.colorPrimariesTag = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String ?? "未知"
                specs.bitDepth = CMFormatDescriptionGetExtension(description, extensionKey: "BitsPerComponent" as CFString) as? Int ?? 0
            }
            let audio = try await asset.loadTracks(withMediaType: .audio)
            specs.audioTrackCount = audio.count
            if let firstAudio = audio.first {
                let formats = try await firstAudio.load(.formatDescriptions)
                if let description = formats.first {
                    let codec = codecName(CMFormatDescriptionGetMediaSubType(description))
                    let channels = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee.mChannelsPerFrame ?? 0
                    specs.primaryAudioSummary = channels > 0 ? "\(codec) · \(channels) 声道" : codec
                }
            }
            let subtitles = try await asset.loadMediaSelectionGroup(for: .legible)
            specs.subtitleTrackCount = subtitles?.options.count ?? 0
            specs.isCinematic = await CinematicMediaDetector.isCinematicVideo(url: url)
            guard !Task.isCancelled else { return nil }
            return specs
        } catch { return nil }
    }

    static func codecName(_ code: FourCharCode) -> String {
        let bytes: [UInt8] = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xff) }
        let raw = String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? "未知"
        switch raw {
        case "avc1": return "H.264"
        case "hvc1", "hev1": return "HEVC"
        case "dvh1", "dvhe": return "Dolby Vision"
        case "mp4a": return "AAC"
        case "ac-3": return "AC-3"
        case "ec-3": return "E-AC-3"
        default: return raw
        }
    }
}

public enum InfuseThumbnailExtractor {
    public static func extractThumbnail(from url: URL, at seconds: Double = 2, maxWidth: Int32 = 560) async -> Data? {
        guard InfuseSupportedFormats.canPlayURL(url) else { return nil }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: Int(maxWidth), height: Int(maxWidth))
        // Only the documented cancellation method crosses into the cancellation handler.
        nonisolated(unsafe) let cancellationGenerator = generator
        return await withTaskCancellationHandler {
            do {
                let (cgImage, _) = try await generator.image(at: CMTime(seconds: max(seconds, 0), preferredTimescale: 600))
                guard !Task.isCancelled else { return nil }
                #if canImport(UIKit)
                return UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.78)
                #else
                return nil
                #endif
            } catch { return nil }
        } onCancel: { cancellationGenerator.cancelAllCGImageGeneration() }
    }
}
