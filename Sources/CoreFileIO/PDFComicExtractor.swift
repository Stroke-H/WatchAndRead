import Foundation
import PDFKit
#if canImport(UIKit)
import UIKit
#endif

public final class PDFComicExtractor: @unchecked Sendable {
    public static func isPDFFile(url: URL) -> Bool {
        if url.pathExtension.lowercased() == "pdf" { return true }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 5)) ?? Data()
        return data.starts(with: [0x25, 0x50, 0x44, 0x46, 0x2D]) // %PDF-
    }
    
    public static func pageCount(from url: URL) -> Int {
        guard let doc = PDFDocument(url: url) else { return 0 }
        return doc.pageCount
    }
    
    public static func extractCoverImage(from url: URL) -> Data? {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0, let page = doc.page(at: 0) else { return nil }
        let pageRect = page.bounds(for: .mediaBox)
        let targetSize = CGSize(width: min(pageRect.width, 1080), height: min(pageRect.height, 1920))
        let image = page.thumbnail(of: targetSize, for: .mediaBox)
        #if canImport(UIKit)
        return image.jpegData(compressionQuality: 0.85)
        #else
        return nil
        #endif
    }
    
    public static func extractAllPages(from pdfURL: URL, to destinationDir: URL) -> [URL] {
        guard let doc = PDFDocument(url: pdfURL) else { return [] }
        try? FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        
        var urls: [URL] = []
        for index in 0..<doc.pageCount {
            let outURL = destinationDir.appendingPathComponent(String(format: "page_%04d.jpg", index + 1))
            if FileManager.default.fileExists(atPath: outURL.path) {
                urls.append(outURL)
                continue
            }
            guard let page = doc.page(at: index) else { continue }
            // [AUDIT-FIX-S16: 约束 PDF 页面渲染像素上限 (最长边不超过 2800px)，并仅在文件实际写盘成功后才追加记录]
            let pageRect = page.bounds(for: .mediaBox)
            let rawW = max(pageRect.width * 2.0, 800)
            let rawH = max(pageRect.height * 2.0, 1200)
            let maxDim: CGFloat = 2800.0
            let finalScale = min(maxDim / max(rawW, rawH), 1.0)
            let renderSize = CGSize(width: rawW * finalScale, height: rawH * finalScale)
            let image = page.thumbnail(of: renderSize, for: .mediaBox)
            #if canImport(UIKit)
            if let data = image.jpegData(compressionQuality: 0.88) {
                do {
                    try data.write(to: outURL, options: .atomic)
                    if FileManager.default.fileExists(atPath: outURL.path) {
                        urls.append(outURL)
                    }
                } catch {
                    print("[PDFComicExtractor] 写入第 \(index + 1) 页失败: \(error)")
                }
            }
            #endif
            // [END AUDIT-FIX-S16]
        }
        return urls
    }
}
