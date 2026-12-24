import Foundation
import CoreStorage
import AVFoundation

public enum FileIOError: LocalizedError {
    case unsupportedFormat(String)
    case fileNotFound
    case securityScopedAccessFailed
    case cloudFileNotDownloaded(String)
    case helperCommunicationFailed(String)
    case sandboxCopyFailed(String)
    
    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            return "不支持的文件格式: .\(ext)"
        case .fileNotFound:
            return "文件未找到"
        case .securityScopedAccessFailed:
            return "无法获取系统文件访问权限"
        case .cloudFileNotDownloaded(let message):
            return message.contains("【") ? message : "云端文件尚未下载到本地：\n「\(message)」当前仅保存在 iCloud Drive 或云端目录，尚未下载到设备本地。\n\n【解决方法】\n请在系统的「文件」App 中长按该文件点击「立即下载」，下载完成后重新导入即可。"
        case .helperCommunicationFailed(let detail):
            return "无法与文件提供程序通信：\n\(detail)\n\n【原因与解决方法】\n后台文件扩展进程在传输大文件时中断或超时。\n请先在系统的「文件」App 中将该文件完整下载到设备本地，再通过文件选择器导入即可正常打开。"
        case .sandboxCopyFailed(let reason):
            return "文件拷贝到沙盒失败: \(reason)"
        }
    }
}

public final class FileImportService: @unchecked Sendable {
    public static let shared = FileImportService()
    
    private init() {}
    
    /// 获取沙盒对应模块的专属存储目录
    public func targetDirectory(for type: MediaType) -> URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let subfolder: String
        switch type {
        case .novel: subfolder = "Novels"
        case .comic: subfolder = "Comics"
        case .video: subfolder = "Videos"
        case .music: subfolder = "Musics"
        }
        let dir = base.appendingPathComponent(subfolder)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    /// 支持的文件扩展名列表
    public func allowedExtensions(for type: MediaType) -> [String] {
        switch type {
        case .novel: return ["txt", "epub"]
        case .comic: return ["zip", "cbz", "pdf", "png", "jpg", "jpeg", "webp"]
        case .video: return ["mp4", "mov", "mkv", "avi"]
        case .music: return ["mp3", "flac", "wav", "m4a", "aac", "alac"]
        }
    }
    
    /// 借助流式分块传输安全拷贝大文件，不占用巨额内存，避免大视频 OOM 崩溃
    private func copyViaStream(from sourceURL: URL, to destinationURL: URL) -> Bool {
        guard let inputStream = InputStream(url: sourceURL),
              let outputStream = OutputStream(url: destinationURL, append: false) else {
            return false
        }
        
        inputStream.open()
        outputStream.open()
        defer {
            inputStream.close()
            outputStream.close()
        }
        
        let bufferSize = 1024 * 256 // 256 KB 内存安全缓冲
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        var totalBytesWritten: Int64 = 0
        
        while inputStream.hasBytesAvailable {
            let bytesRead = inputStream.read(&buffer, maxLength: bufferSize)
            if bytesRead < 0 {
                return false
            }
            if bytesRead == 0 {
                break
            }
            
            var bytesWritten = 0
            while bytesWritten < bytesRead {
                let writeResult = buffer.withUnsafeBytes { rawBuffer in
                    let pointer = rawBuffer.baseAddress!.advanced(by: bytesWritten).assumingMemoryBound(to: UInt8.self)
                    return outputStream.write(pointer, maxLength: bytesRead - bytesWritten)
                }
                if writeResult <= 0 {
                    return false
                }
                bytesWritten += writeResult
            }
            totalBytesWritten += Int64(bytesRead)
        }
        
        return totalBytesWritten > 0
    }
    
    /// 检测选中的文件是否已在本地完整就绪，防止盲目拷贝云端 0 字节文件触发 XPC 超时中断
    public func checkFileReadiness(at sourceURL: URL) -> (isReady: Bool, fileSize: Int64, reason: String?) {
        let hasSecurityAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if hasSecurityAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }
        
        let filename = sourceURL.lastPathComponent
        let resources = try? sourceURL.resourceValues(forKeys: [
            .fileSizeKey,
            .fileAllocatedSizeKey,
            .ubiquitousItemDownloadingStatusKey
        ])
        let isUndownloadedICloudFile = resources?.ubiquitousItemDownloadingStatus == .notDownloaded
        
        let reportedSize = Int64(resources?.fileSize ?? 0)
        let allocatedSize = Int64(resources?.fileAllocatedSize ?? 0)
        
        // 尝试打开文件句柄读取前 1024 字节验证数据实体
        var canReadData = false
        if let handle = try? FileHandle(forReadingFrom: sourceURL) {
            let chunk = handle.readData(ofLength: 1024)
            try? handle.close()
            canReadData = !chunk.isEmpty
        }
        
        if !canReadData {
            let reason: String
            if isUndownloadedICloudFile {
                reason = "文件「\(filename)」当前仅保存在 iCloud，尚未下载到设备本地。\n\n【解决方案】\n请在系统的「文件」App 中将此文件下载到本地，下载完成后再导入。"
            } else {
                reason = "无法读取文件「\(filename)」。请确认文件仍可访问，并在原应用中完成下载后重试。"
            }
            return (false, reportedSize, reason)
        }
        
        return (true, max(reportedSize, allocatedSize), nil)
    }
    
    // IMPORT-DUPLICATE-V1: Move completed uploads/shared files without replacing existing media.
    public func moveSharedImport(from source: URL, to directory: URL, fileName: String? = nil) throws -> URL {
        let manager = FileManager.default
        guard manager.fileExists(atPath: source.path) else { throw FileIOError.fileNotFound }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = ((fileName ?? source.lastPathComponent) as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var counter = 0
        while true {
            let candidateName = counter == 0 ? name : stem + " (\(counter))" + (ext.isEmpty ? "" : "." + ext)
            let destination = directory.appendingPathComponent(candidateName)
            if source.standardizedFileURL == destination.standardizedFileURL { return source }
            do {
                // moveItem fails when the destination exists, including concurrent-upload races.
                try manager.moveItem(at: source, to: destination)
                return destination
            } catch {
                guard manager.fileExists(atPath: source.path), manager.fileExists(atPath: destination.path) else { throw error }
                counter += 1
            }
        }
    }

    /// 将从系统文件选择器选中的文件安全拷贝至 App 沙盒 (支持 iCloud Drive / 本地文件极速克隆与协调读取降级)
    public func copyFileToSandbox(
        from sourceURL: URL,
        for type: MediaType
    ) throws -> (localURL: URL, relativePath: String, fileSizeDescription: String) {
        let hasSecurityAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if hasSecurityAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }
        
        let fileManager = FileManager.default
        let folder = targetDirectory(for: type)
        let filename = sourceURL.lastPathComponent
        let sourceResources = try? sourceURL.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
        let isUndownloadedICloudFile = sourceResources?.ubiquitousItemDownloadingStatus == .notDownloaded
        
        // [AUDIT-FIX-S01: 同名导入使用原子临时写入与唯一命名，避免覆盖或自删原资源]
        // 1. 若源文件路径与目标路径完全一致（如直接在沙盒目录重新关联），直接复用现有文件，严防自删
        let candidateDestURL = folder.appendingPathComponent(filename)
        if sourceURL.standardizedFileURL.path == candidateDestURL.standardizedFileURL.path &&
            fileManager.fileExists(atPath: candidateDestURL.path) {
            let attrs = try? fileManager.attributesOfItem(atPath: candidateDestURL.path)
            let existingSize = (attrs?[.size] as? Int64) ?? 0
            let sizeDesc = formatFileSize(existingSize)
            let subfolder: String
            switch type {
            case .novel: subfolder = "Novels"
            case .comic: subfolder = "Comics"
            case .video: subfolder = "Videos"
            case .music: subfolder = "Musics"
            }
            return (candidateDestURL, "\(subfolder)/\(filename)", sizeDesc)
        }
        
        // 2. 若目标目录已存在同名文件但为不同实体，生成无冲突的安全唯一文件名，绝不先删旧文件
        var destinationURL = candidateDestURL
        if fileManager.fileExists(atPath: destinationURL.path) {
            let baseName = (filename as NSString).deletingPathExtension
            let ext = (filename as NSString).pathExtension
            var counter = 1
            while fileManager.fileExists(atPath: destinationURL.path) {
                let uniqueName = ext.isEmpty ? "\(baseName) (\(counter))" : "\(baseName) (\(counter)).\(ext)"
                destinationURL = folder.appendingPathComponent(uniqueName)
                counter += 1
            }
        }
        
        // 3. 所有拷贝操作先写入专属临时文件，成功后再原子性重命名移动到最终目标路径，防止中断留下残破文件
        let tempDestinationURL = folder.appendingPathComponent(".tmp_\(UUID().uuidString)_\(destinationURL.lastPathComponent)")
        defer {
            if fileManager.fileExists(atPath: tempDestinationURL.path) {
                try? fileManager.removeItem(at: tempDestinationURL)
            }
        }
        // [END AUDIT-FIX-S01]
        
        var copySucceeded = false
        var lastError: Error?
        
        // 阶段 1：优先尝试本地 APFS 直接克隆拷贝（零额外句柄打开、零 XPC 协调开销，毫秒级直通）
        do {
            try fileManager.copyItem(at: sourceURL, to: tempDestinationURL)
            if let attrs = try? fileManager.attributesOfItem(atPath: tempDestinationURL.path),
               let size = attrs[.size] as? Int64, size > 0 {
                copySucceeded = true
            } else {
                try? fileManager.removeItem(at: tempDestinationURL)
            }
        } catch {
            lastError = error
        }
        
        // 阶段 2：若直接拷贝未成功（例如 iCloud 占位文件需系统协调下载），请求下载并启动 NSFileCoordinator 协调读取
        if !copySucceeded {
            if isUndownloadedICloudFile {
                try? fileManager.startDownloadingUbiquitousItem(at: sourceURL)
            }
            var coordinatorError: NSError?
            var innerCopyError: Error?
            let coordinator = NSFileCoordinator()
            
            coordinator.coordinate(readingItemAt: sourceURL, options: [.resolvesSymbolicLink], error: &coordinatorError) { coordinatedURL in
                do {
                    if fileManager.fileExists(atPath: tempDestinationURL.path) {
                        try? fileManager.removeItem(at: tempDestinationURL)
                    }
                    try fileManager.copyItem(at: coordinatedURL, to: tempDestinationURL)
                } catch {
                    innerCopyError = error
                }
            }
            
            if let coordErr = coordinatorError {
                lastError = coordErr
            } else if let inErr = innerCopyError {
                lastError = inErr
            } else if let attrs = try? fileManager.attributesOfItem(atPath: tempDestinationURL.path),
                      let size = attrs[.size] as? Int64, size > 0 {
                copySucceeded = true
            } else {
                try? fileManager.removeItem(at: tempDestinationURL)
            }
        }
        
        // 阶段 3：若前两阶段仍未成功，尝试流式分块管道直读（防 OOM，兜底特殊 FileProvider 句柄）
        if !copySucceeded {
            if copyViaStream(from: sourceURL, to: tempDestinationURL) {
                if let attrs = try? fileManager.attributesOfItem(atPath: tempDestinationURL.path),
                   let size = attrs[.size] as? Int64, size > 0 {
                    copySucceeded = true
                } else {
                    try? fileManager.removeItem(at: tempDestinationURL)
                }
            }
        }
        
        // [AUDIT-FIX-S01: 校验临时文件并原子性移动至正式目标位置]
        guard copySucceeded else {
            throw lastError ?? CocoaError(.fileWriteUnknown)
        }
        
        // IMPORT-DUPLICATE-V1: Parallel imports can choose the same name before either finishes.
        // Resolve the collision at commit time, without deleting another import's completed file.
        destinationURL = try moveSharedImport(from: tempDestinationURL, to: folder, fileName: filename)
        
        // 阶段 4：校验落盘有效性并格式化
        let attributes = try? fileManager.attributesOfItem(atPath: destinationURL.path)
        let fileSize = (attributes?[.size] as? Int64) ?? 0
        // [END AUDIT-FIX-S01]
        
        if copySucceeded && fileSize > 0 {
            let sizeDescription = formatFileSize(fileSize)
            let subfolder: String
            switch type {
            case .novel: subfolder = "Novels"
            case .comic: subfolder = "Comics"
            case .video: subfolder = "Videos"
            case .music: subfolder = "Musics"
            }
            let relativePath = "\(subfolder)/\(filename)"
            return (destinationURL, relativePath, sizeDescription)
        }
        
        // 拷贝失败，清理残余并进行智能错误诊断
        try? fileManager.removeItem(at: destinationURL)
        
        let errorDesc = lastError?.localizedDescription ?? ""
        let nsCode = (lastError as? NSError)?.code ?? 0
        
        if nsCode == 4097 || nsCode == 4099 ||
           errorDesc.contains("helper application") ||
           errorDesc.contains("帮助程序") ||
           errorDesc.contains("通信") {
            throw FileIOError.helperCommunicationFailed("后台文件提供程序扩展传输中断（错误码 \(nsCode)）。")
        }
        
        if fileSize == 0 && isUndownloadedICloudFile {
            throw FileIOError.cloudFileNotDownloaded(filename)
        }
        
        throw FileIOError.sandboxCopyFailed(lastError?.localizedDescription ?? "未知文件传输错误")
    }
    
    /// 诊断并格式化任意导入错误为用户友好的提示文案
    public static func friendlyErrorMessage(from error: Error) -> String {
        let nsError = error as NSError
        let desc = error.localizedDescription
        
        if nsError.code == 4097 || nsError.code == 4099 ||
           desc.contains("helper application") ||
           desc.contains("帮助程序") ||
           desc.contains("通信") {
            return "【外部云存储扩展传输中断】\n\n系统提示“无法与帮助程序通信”。这通常是因为文件较大且当前仅保存在云端目录，文件提供程序后台扩展下载超时或未响应。\n\n👉 解决方法：\n1. 在系统的「文件」App 中长按该文件点击「立即下载」将其完整缓存到本机；\n2. 下载完成后重新导入，即可秒速载入打开！"
        }
        
        if let fileIOError = error as? FileIOError {
            return fileIOError.localizedDescription
        }
        
        return desc
    }
    
    /// 解析音频的 ID3 / FLAC / M4A 元数据（歌名、歌手、时长、专辑封面）
    public func parseAudioMetadata(fileURL: URL) async -> (
        title: String,
        artist: String,
        duration: Double,
        coverImageData: Data?
    ) {
        let asset = AVURLAsset(url: fileURL)
        var title = fileURL.deletingPathExtension().lastPathComponent
        var artist = "未知歌手"
        var coverData: Data? = nil
        var duration: Double = 0.0
        
        if let durationTime = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(durationTime)
            if seconds.isFinite && seconds > 0 {
                duration = seconds
            }
        }
        
        if let metadata = try? await asset.load(.metadata) {
            for item in metadata {
                guard let commonKey = item.commonKey else { continue }
                switch commonKey {
                case .commonKeyTitle:
                    if let stringVal = try? await item.load(.stringValue), !stringVal.isEmpty {
                        title = stringVal
                    }
                case .commonKeyArtist:
                    if let stringVal = try? await item.load(.stringValue), !stringVal.isEmpty {
                        artist = stringVal
                    }
                case .commonKeyArtwork:
                    if let dataVal = try? await item.load(.dataValue) {
                        coverData = dataVal
                    }
                default:
                    break
                }
            }
        }
        
        return (title, artist, duration, coverData)
    }
    
    public func formatFileSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
