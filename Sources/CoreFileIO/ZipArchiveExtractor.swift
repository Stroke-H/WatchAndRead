import Foundation
import Compression
import zlib

public struct ZipEntryInfo: Sendable, Identifiable {
    public var id: String { filename }
    public let filename: String
    public let compressionMethod: UInt16 // 0 = Store, 8 = Deflate
    public let compressedSize: Int
    public let uncompressedSize: Int
    public let localHeaderOffset: Int
    
    public var isDirectory: Bool {
        filename.hasSuffix("/") || filename.hasSuffix("\\")
    }
    
    public var isImage: Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "jfif", "avif"].contains(ext)
    }
    
    public var isHiddenOrSystem: Bool {
        let name = (filename as NSString).lastPathComponent
        return name.hasPrefix(".") || filename.contains("__MACOSX") || name.hasPrefix("._")
    }
}

public enum ZipError: LocalizedError {
    case fileNotFound
    case invalidZipFormat(String)
    case decompressionFailed(String)
    case ioError(String)
    
    public var errorDescription: String? {
        switch self {
        case .fileNotFound: return "未找到 ZIP/CBZ 压缩包文件"
        case .invalidZipFormat(let msg): return "压缩包格式解析失败: \(msg)"
        case .decompressionFailed(let msg): return "解压缩失败: \(msg)"
        case .ioError(let msg): return "文件读写失败: \(msg)"
        }
    }
}

public final class ZipArchiveExtractor: @unchecked Sendable {
    public static let shared = ZipArchiveExtractor()
    
    private init() {}
    
    /// 检查指定文件是否为有效的 ZIP / CBZ 压缩文件
    public static func isZipFile(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "zip" || ext == "cbz" { return true }
        guard let fileHandle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fileHandle.close() }
        let headerData = (try? fileHandle.read(upToCount: 1024)) ?? Data()
        guard headerData.count >= 4 else { return false }
        if headerData[0] == 0x50 && headerData[1] == 0x4B && headerData[2] == 0x03 && headerData[3] == 0x04 {
            return true
        }
        // 允许前置少量元数据字节
        for i in 0..<(headerData.count - 3) {
            if headerData[i] == 0x50 && headerData[i+1] == 0x4B && headerData[i+2] == 0x03 && headerData[i+3] == 0x04 {
                return true
            }
        }
        return false
    }
    
    /// 解析 ZIP 中央目录，获取所有条目清单 (支持 Zip64、GB18030/GBK、Big5、UTF-8 字符集)
    public static func listEntries(from url: URL) throws -> [ZipEntryInfo] {
        let fileData = try Data(contentsOf: url, options: .mappedIfSafe)
        guard fileData.count >= 22 else {
            throw ZipError.invalidZipFormat("文件过小")
        }
        
        // 1. 逆向寻找 End of Central Directory (EOCD) 签名 0x06054b50
        var eocdOffset: Int?
        let maxSearch = min(fileData.count, 65557) // 65535 (最大注释长度) + 22
        let searchStart = fileData.count - maxSearch
        
        for i in stride(from: fileData.count - 22, through: searchStart, by: -1) {
            if fileData[i] == 0x50 && fileData[i+1] == 0x4B && fileData[i+2] == 0x05 && fileData[i+3] == 0x06 {
                eocdOffset = i
                break
            }
        }
        
        guard let eocd = eocdOffset else {
            throw ZipError.invalidZipFormat("未找到 EOCD 尾部记录")
        }
        
        var totalEntries = Int(fileData.readUInt16(at: eocd + 10))
        var cdSize = Int(fileData.readUInt32(at: eocd + 12))
        var cdOffset = Int(fileData.readUInt32(at: eocd + 16))
        
        // [AUDIT-FIX-S16: 校验 Zip64 偏移与尺寸边界，严防整数溢出与恶意畸形压缩包越界访问]
        if totalEntries == 0xFFFF || cdOffset == 0xFFFFFFFF || cdSize == 0xFFFFFFFF {
            let locatorSearchStart = max(0, eocd - 20)
            if locatorSearchStart + 20 <= fileData.count && fileData.readUInt32(at: locatorSearchStart) == 0x07064b50 {
                let rawZip64Offset = fileData.readUInt64(at: locatorSearchStart + 8)
                if rawZip64Offset < UInt64(Int.max) {
                    let zip64EOCDOffset = Int(rawZip64Offset)
                    if zip64EOCDOffset + 56 <= fileData.count && fileData.readUInt32(at: zip64EOCDOffset) == 0x06064b50 {
                        let rawEntries = fileData.readUInt64(at: zip64EOCDOffset + 32)
                        let rawSize = fileData.readUInt64(at: zip64EOCDOffset + 40)
                        let rawCDOffset = fileData.readUInt64(at: zip64EOCDOffset + 48)
                        if rawEntries < UInt64(Int.max) && rawSize < UInt64(Int.max) && rawCDOffset < UInt64(Int.max) {
                            totalEntries = Int(rawEntries)
                            cdSize = Int(rawSize)
                            cdOffset = Int(rawCDOffset)
                        }
                    }
                }
            }
        }
        
        guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= fileData.count else {
            throw ZipError.invalidZipFormat("中央目录偏移量越界或存在整数溢出风险")
        }
        // [END AUDIT-FIX-S16]
        
        // 2. 编码解析准备 (优先 UTF-8，回退 GB18030/GBK、Big5、ISO-Latin-1)
        let gbkEncoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let big5Encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue)))
        
        var entries: [ZipEntryInfo] = []
        var offset = cdOffset
        
        for _ in 0..<totalEntries {
            guard offset + 46 <= fileData.count else { break }
            let sig = fileData.readUInt32(at: offset)
            guard sig == 0x02014b50 else { break } // PK\001\002
            
            let method = fileData.readUInt16(at: offset + 10)
            let compSize = Int(fileData.readUInt32(at: offset + 20))
            let uncompSize = Int(fileData.readUInt32(at: offset + 24))
            let nameLen = Int(fileData.readUInt16(at: offset + 28))
            let extraLen = Int(fileData.readUInt16(at: offset + 30))
            let commentLen = Int(fileData.readUInt16(at: offset + 32))
            let localHeaderOffset = Int(fileData.readUInt32(at: offset + 42))
            
            let nameStart = offset + 46
            guard nameStart + nameLen <= fileData.count else { break }
            let nameData = fileData.subdata(in: nameStart..<(nameStart + nameLen))
            
            // 多重字符集安全解码 (彻底解决国内网盘与 Windows WinRAR 中文漫画乱码/识别为非图片问题)
            let filename = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: gbkEncoding)
                ?? String(data: nameData, encoding: big5Encoding)
                ?? String(data: nameData, encoding: .isoLatin1)
                ?? String(data: nameData, encoding: .ascii)
                ?? "page_\(entries.count).jpg"
            
            let entry = ZipEntryInfo(
                filename: filename,
                compressionMethod: method,
                compressedSize: compSize,
                uncompressedSize: uncompSize,
                localHeaderOffset: localHeaderOffset
            )
            entries.append(entry)
            
            offset += 46 + nameLen + extraLen + commentLen
        }
        
        return entries
    }
    
    /// 从 ZIP 文件中快速提取第一张图片的数据作为封面
    public static func extractCoverImage(from url: URL) -> Data? {
        do {
            let entries = try listEntries(from: url)
            let imageEntries = entries
                .filter { $0.isImage && !$0.isHiddenOrSystem }
                .sorted { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
            
            guard let firstImage = imageEntries.first else { return nil }
            return try extractData(for: firstImage, from: url)
        } catch {
            print("[ZipArchiveExtractor] 提取封面失败: \(error)")
            return nil
        }
    }
    
    /// 将指定条目的数据解压并返回
    public static func extractData(for entry: ZipEntryInfo, from zipURL: URL) throws -> Data {
        let fileData = try Data(contentsOf: zipURL, options: .mappedIfSafe)
        let lho = entry.localHeaderOffset
        guard lho + 30 <= fileData.count else {
            throw ZipError.invalidZipFormat("本地头偏移越界")
        }
        
        let sig = fileData.readUInt32(at: lho)
        guard sig == 0x04034b50 else { // PK\003\004
            throw ZipError.invalidZipFormat("无效的本地文件头标记")
        }
        
        let nameLen = Int(fileData.readUInt16(at: lho + 26))
        let extraLen = Int(fileData.readUInt16(at: lho + 28))
        let dataStart = lho + 30 + nameLen + extraLen
        let dataEnd = dataStart + entry.compressedSize
        
        guard dataEnd <= fileData.count else {
            throw ZipError.invalidZipFormat("条目数据超出文件大小")
        }
        
        let compressedData = fileData.subdata(in: dataStart..<dataEnd)
        
        // 0 = Store (无压缩)
        if entry.compressionMethod == 0 {
            return compressedData
        }
        
        // 8 = Deflate
        if entry.compressionMethod == 8 {
            return try decompressDeflate(compressedData, expectedSize: entry.uncompressedSize)
        }
        
        throw ZipError.decompressionFailed("不支持的压缩算法代号: \(entry.compressionMethod)")
    }
    
    /// 将压缩包内的所有图片批量解压至目标专属沙盒目录，并按自然序号返回有序的文件 URL 列表
    public static func extractAllImages(from zipURL: URL, to destinationDir: URL) throws -> [URL] {
        let entries = try listEntries(from: zipURL)
        let imageEntries = entries
            .filter { $0.isImage && !$0.isHiddenOrSystem }
            .sorted { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
        
        try FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        
        var extractedURLs: [URL] = []
        for (index, entry) in imageEntries.enumerated() {
            let ext = (entry.filename as NSString).pathExtension.lowercased()
            let safeName = String(format: "page_%04d.%@", index + 1, ext.isEmpty ? "jpg" : ext)
            let outURL = destinationDir.appendingPathComponent(safeName)
            
            if FileManager.default.fileExists(atPath: outURL.path) {
                extractedURLs.append(outURL)
                continue
            }
            
            do {
                let data = try extractData(for: entry, from: zipURL)
                try data.write(to: outURL, options: .atomic)
                extractedURLs.append(outURL)
            } catch {
                print("[ZipArchiveExtractor] 解压页面 \(entry.filename) 出错: \(error)")
            }
        }
        
        return extractedURLs
    }
    
    // MARK: - Deflate 解压管线 (支持标准 Raw Deflate RFC 1951 与 Zlib 与 Gzip 包装)
    private static func decompressDeflate(_ data: Data, expectedSize: Int) throws -> Data {
        guard !data.isEmpty else { return Data() }
        
        // [AUDIT-FIX-S16: 设定单文件解压内存保护上限 (最大 128MB)，防止恶意 Zip 炸弹内存耗尽]
        let maxAllowedSize = max(expectedSize > 0 ? min(expectedSize * 2, 128 * 1024 * 1024) : 64 * 1024 * 1024, 64 * 1024 * 1024)
        let initialCapacity = min(max(expectedSize > 0 ? expectedSize : data.count * 4, 65536), 16 * 1024 * 1024)
        // [END AUDIT-FIX-S16]
        
        // 尝试多种 windowBits: -15 (Raw Deflate), 15 (zlib header), 32+15 (auto header)
        let windowBitsList: [Int32] = [-15, 15, 32 + 15]
        for wBits in windowBitsList {
            var stream = z_stream()
            let initStatus = inflateInit2_(&stream, wBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
            if initStatus == Z_OK {
                var decompressed = Data(capacity: initialCapacity)
                let chunkSize = 65536
                var chunk = [UInt8](repeating: 0, count: chunkSize)
                
                // [AUDIT-FIX-S04: 检查 inflate 状态返回码，严查 Z_STREAM_END 与错误中断，彻底消除死循环卡死]
                var streamStatus: Int32 = Z_OK
                let success: Bool = data.withUnsafeBytes { rawBuffer in
                    guard let baseAddress = rawBuffer.baseAddress else { return false }
                    stream.next_in = UnsafeMutablePointer(mutating: baseAddress.assumingMemoryBound(to: Bytef.self))
                    stream.avail_in = uInt(data.count)
                    
                    var iterations = 0
                    while streamStatus == Z_OK {
                        iterations += 1
                        if iterations > 200_000 { break } // 绝对安全熔断
                        
                        let written = chunk.withUnsafeMutableBytes { outBuf -> Int in
                            guard let outBase = outBuf.baseAddress else { return 0 }
                            stream.next_out = outBase.assumingMemoryBound(to: Bytef.self)
                            stream.avail_out = uInt(chunkSize)
                            
                            streamStatus = inflate(&stream, Z_NO_FLUSH)
                            return chunkSize - Int(stream.avail_out)
                        }
                        
                        if written > 0 {
                            chunk.withUnsafeBytes { cBuf in
                                decompressed.append(cBuf.baseAddress!.assumingMemoryBound(to: UInt8.self), count: written)
                            }
                        }
                        
                        // 正常解压到达流末尾
                        if streamStatus == Z_STREAM_END {
                            break
                        }
                        
                        // 遇到数据损坏、内存错误等非 OK 状态立即退出
                        if streamStatus != Z_OK {
                            break
                        }
                        
                        // 无新字节产生且输入已耗尽，安全退出
                        if written == 0 && stream.avail_in == 0 {
                            break
                        }
                        
                        // 超过最大解压限制防爆退出
                        if decompressed.count > maxAllowedSize {
                            break
                        }
                    }
                    return (streamStatus == Z_STREAM_END || stream.avail_in == 0) && !decompressed.isEmpty
                }
                // [END AUDIT-FIX-S04]
                
                inflateEnd(&stream)
                if success && !decompressed.isEmpty {
                    return decompressed
                }
            }
        }
        
        // 降级 1：尝试以 zlib 包装解码
        if let direct = try? (data as NSData).decompressed(using: .zlib) as Data, !direct.isEmpty {
            return direct
        }
        
        // 降级 2：Apple Compression 框架解码
        let bufferCapacity = max(expectedSize > 0 ? expectedSize : data.count * 4, 65536)
        let destinationBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferCapacity)
        defer { destinationBuffer.deallocate() }
        
        let decodedSize = data.withUnsafeBytes { (srcPtr: UnsafeRawBufferPointer) -> Int in
            guard let srcBase = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return compression_decode_buffer(
                destinationBuffer,
                bufferCapacity,
                srcBase,
                data.count,
                nil,
                COMPRESSION_ZLIB
            )
        }
        
        if decodedSize > 0 {
            return Data(bytes: destinationBuffer, count: decodedSize)
        }
        
        if expectedSize == data.count {
            return data
        }
        
        throw ZipError.decompressionFailed("Deflate 流无法解码")
    }
}

// MARK: - 二进制数据辅助读取
private extension Data {
    func readUInt16(at offset: Int) -> UInt16 {
        guard offset + 2 <= count else { return 0 }
        let b0 = UInt16(self[offset])
        let b1 = UInt16(self[offset + 1])
        return b0 | (b1 << 8)
    }
    
    func readUInt32(at offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        let b0 = UInt32(self[offset])
        let b1 = UInt32(self[offset + 1])
        let b2 = UInt32(self[offset + 2])
        let b3 = UInt32(self[offset + 3])
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }
    
    func readUInt64(at offset: Int) -> UInt64 {
        guard offset + 8 <= count else { return 0 }
        var value: UInt64 = 0
        for i in 0..<8 {
            value |= UInt64(self[offset + i]) << (i * 8)
        }
        return value
    }
}
