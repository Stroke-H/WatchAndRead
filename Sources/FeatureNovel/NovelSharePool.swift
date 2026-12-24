import SwiftUI
@preconcurrency import SceneKit
import simd
import CoreDesignSystem
import CoreStorage
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 1. 分享池数据模型 (SharePoolItem)
public struct SharePoolItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var author: String
    public var quoteText: String
    public var chapterTitle: String
    public var userReflection: String
    public var timestamp: Date
    public var likesCount: Int
    public var isLiked: Bool
    public var isBookmarked: Bool
    public var themeName: String
    public var userName: String?
    public var remoteID: Int?
    
    public init(
        id: UUID = UUID(),
        title: String,
        author: String = "佚名",
        quoteText: String,
        chapterTitle: String = "精选书摘",
        userReflection: String = "",
        timestamp: Date = Date(),
        likesCount: Int = 0,
        isLiked: Bool = false,
        isBookmarked: Bool = false,
        themeName: String = "水墨青绿",
        userName: String? = nil,
        remoteID: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.quoteText = quoteText
        self.chapterTitle = chapterTitle
        self.userReflection = userReflection
        self.timestamp = timestamp
        self.likesCount = likesCount
        self.isLiked = isLiked
        self.isBookmarked = isBookmarked
        self.themeName = themeName
        self.userName = userName
        self.remoteID = remoteID
    }
}

// MARK: - 2. 分享池持久化存储器 (NovelSharePoolStorage)
@MainActor
public final class NovelSharePoolStorage: ObservableObject {
    public static let shared = NovelSharePoolStorage()
    private let storageKey = "novel_share_pool_items_storage_v1"
    
    @Published public private(set) var items: [SharePoolItem] = []
    @Published public private(set) var isRefreshing = false
    @Published public private(set) var errorMessage: String?
    
    private init() {
        loadItems()
    }
    
    public func loadItems() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([SharePoolItem].self, from: data) {
            // Keep old local cards in storage; only server-backed cards enter the public pool.
            items = decoded
        }
    }

    public func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            var remote = try await NovelSharePoolAPI.shared.shares()
            let previous = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for index in remote.indices {
                if let old = previous[remote[index].id] {
                    remote[index].isBookmarked = old.isBookmarked
                }
            }
            items = remote + items.filter { $0.remoteID == nil }
            saveItems()
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    public func publish(_ item: SharePoolItem, userName: String) async throws -> SharePoolItem {
        let remote = try await NovelSharePoolAPI.shared.publish(item, userName: userName)
        items.removeAll { $0.id == remote.id }
        items.insert(remote, at: 0)
        saveItems()
        return remote
    }

    public func saveItems() {
        if let encoded = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(encoded, forKey: storageKey)
        }
    }
    
    public func addItem(_ item: SharePoolItem) {
        items.insert(item, at: 0)
        saveItems()
    }
    
    func applyLike(_ state: SharePoolLikeState, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isLiked = state.isLiked
        items[index].likesCount = state.likesCount
        saveItems()
    }

    public func toggleBookmark(for id: UUID) {
        if let index = items.firstIndex(where: { $0.id == id }) {
            items[index].isBookmarked.toggle()
            saveItems()
        }
    }
    
    public func getRandomItem(excluding id: UUID? = nil) -> SharePoolItem? {
        items.filter { $0.remoteID != nil && $0.id != id }.randomElement()
    }

}

// POND-V10: One decoded, display-sized copy per asset; reuse across scene openings.
@MainActor
private enum PondPaintings {
    private static var images: [String: UIImage] = [:]
    static func image(named name: String) -> UIImage? { images[name] ?? UIImage(named: name) }
    static func preload() async {
        let names = ["PondWaterWashV4", "PondLotusLeafV3", "PondLotusBloomV3", "PondFrogV3",
                     "PondFishRedV4", "PondFishBlackV4", "PondFishGoldV4", "PondFishWhiteV4",
                     "PondFishCalicoV4", "PondDragonflyV4"]
        let side = DSTheme.InkPond.pondTextureSide
        for name in names where images[name] == nil {
            if let image = UIImage(named: name) {
                images[name] = await image.byPreparingThumbnail(ofSize: CGSize(width: side, height: side)) ?? image
            }
        }
    }
    static func purge() { images.removeAll() }
}

// MARK: - 3. 水墨画风格程序化纹理生成器 (LotusProceduralTextures)
@MainActor
public enum LotusProceduralTextures {
    private static var textureCache: [String: UIImage] = [:]
    
    // MARK: 3.1 泼墨工笔荷叶高清贴图 (大写意泼墨渐变 + 焦墨飞白二歧叶脉 + 矿物石绿与花青晕染)
    public static func makeInkLotusLeafTexture() -> UIImage {
        let cacheKey = "leaf"
        if let image = textureCache[cacheKey] { return image }
        let size = CGSize(width: 512, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = size.width / 2
            
            // 1. 宣纸生宣底色微晕与泼墨层次 (浓墨、花青、石绿融汇)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let inkColors = [
                UIColor(red: 0.16, green: 0.22, blue: 0.18, alpha: 1.0).cgColor, // 中心叶脐浓墨
                UIColor(red: 0.12, green: 0.28, blue: 0.22, alpha: 0.98).cgColor, // 深石绿与焦墨
                UIColor(red: 0.18, green: 0.38, blue: 0.29, alpha: 0.95).cgColor, // 矿物绿润墨
                UIColor(red: 0.28, green: 0.48, blue: 0.38, alpha: 0.90).cgColor, // 淡绿水墨
                UIColor(red: 0.38, green: 0.54, blue: 0.44, alpha: 0.82).cgColor  // 边缘水墨晕散
            ] as CFArray
            let locations: [CGFloat] = [0.0, 0.22, 0.55, 0.85, 1.0]
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: inkColors, locations: locations) {
                cg.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: .drawsAfterEndLocation)
            }
            
            // 2. 焦墨飞白 24 根放射状主叶脉与多级二歧分叉
            let primaryVeinCount = 24
            for i in 0..<primaryVeinCount {
                let baseAngle = (CGFloat(i) / CGFloat(primaryVeinCount)) * CGFloat.pi * 2.0
                let path = UIBezierPath()
                path.move(to: center)
                
                let midDist = radius * 0.52
                let curveOffset = CGFloat.pi * 0.035 * (i % 2 == 0 ? 1.0 : -1.0)
                let midPt = CGPoint(
                    x: center.x + cos(baseAngle + curveOffset) * midDist,
                    y: center.y + sin(baseAngle + curveOffset) * midDist
                )
                let endPt = CGPoint(
                    x: center.x + cos(baseAngle) * radius * 0.98,
                    y: center.y + sin(baseAngle) * radius * 0.98
                )
                path.addQuadCurve(to: endPt, controlPoint: midPt)
                
                // 浓墨主叶脉
                UIColor(red: 0.08, green: 0.14, blue: 0.11, alpha: 0.72).setStroke()
                path.lineWidth = 2.4
                path.stroke()
                
                // 辅支分叉 1 (淡墨游丝)
                let fork1 = UIBezierPath()
                fork1.move(to: midPt)
                let f1End = CGPoint(
                    x: center.x + cos(baseAngle + 0.10) * radius * 0.92,
                    y: center.y + sin(baseAngle + 0.10) * radius * 0.92
                )
                fork1.addLine(to: f1End)
                UIColor(red: 0.10, green: 0.16, blue: 0.12, alpha: 0.45).setStroke()
                fork1.lineWidth = 1.1
                fork1.stroke()
                
                // 辅支分叉 2
                let fork2 = UIBezierPath()
                fork2.move(to: midPt)
                let f2End = CGPoint(
                    x: center.x + cos(baseAngle - 0.10) * radius * 0.92,
                    y: center.y + sin(baseAngle - 0.10) * radius * 0.92
                )
                fork2.addLine(to: f2End)
                fork2.lineWidth = 1.1
                fork2.stroke()
            }
            
            // 3. 中心叶脐水墨螺纹与微黄墨韵 (藤黄点染)
            let navelHalo = UIBezierPath(arcCenter: center, radius: 18, startAngle: 0, endAngle: CGFloat.pi * 2, clockwise: true)
            UIColor(red: 0.75, green: 0.70, blue: 0.35, alpha: 0.35).setFill()
            navelHalo.fill()
            
            let navel = UIBezierPath(arcCenter: center, radius: 9, startAngle: 0, endAngle: CGFloat.pi * 2, clockwise: true)
            UIColor(red: 0.08, green: 0.12, blue: 0.09, alpha: 0.85).setFill()
            navel.fill()
        }
        textureCache[cacheKey] = image
        return image
    }
    
    // MARK: 3.2 工笔淡彩荷花瓣贴图 (焦墨铁线勾边 + 宣纸素白 + 尖端淡胭脂/朱砂水墨晕染 + 纵向细腻花脉)
    public static func makeInkPetalTexture() -> UIImage {
        let cacheKey = "petal"
        if let image = textureCache[cacheKey] { return image }
        let size = CGSize(width: 256, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            
            // 1. 底色渐变：花瓣基部宣纸玉白，向尖端渐变为典雅朱砂淡胭脂 (工笔分染)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let petalColors = [
                UIColor(red: 0.99, green: 0.98, blue: 0.95, alpha: 1.0).cgColor, // 基部生宣玉白
                UIColor(red: 0.98, green: 0.95, blue: 0.92, alpha: 1.0).cgColor, // 柔和米白
                UIColor(red: 0.97, green: 0.82, blue: 0.86, alpha: 1.0).cgColor, // 淡粉晕染
                UIColor(red: 0.90, green: 0.42, blue: 0.54, alpha: 1.0).cgColor, // 胭脂渐浓
                UIColor(red: 0.78, green: 0.18, blue: 0.32, alpha: 1.0).cgColor  // 瓣尖朱砂提色
            ] as CFArray
            let locations: [CGFloat] = [0.0, 0.28, 0.65, 0.88, 1.0]
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: petalColors, locations: locations) {
                cg.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: size.width / 2, y: 0),
                    end: CGPoint(x: size.width / 2, y: size.height),
                    options: []
                )
            }
            
            // 2. 纵向细润工笔花脉 (淡胭脂丝缕)
            let veinCount = 18
            for i in 0..<veinCount {
                let ratio = CGFloat(i) / CGFloat(veinCount)
                let startX = size.width * (0.35 + (ratio - 0.5) * 0.3)
                let endX = size.width * (0.15 + ratio * 0.7)
                
                let path = UIBezierPath()
                path.move(to: CGPoint(x: startX, y: 15))
                path.addQuadCurve(
                    to: CGPoint(x: endX, y: size.height - 12),
                    controlPoint: CGPoint(x: endX * 0.85 + size.width * 0.08, y: size.height * 0.55)
                )
                
                UIColor(red: 0.75, green: 0.20, blue: 0.32, alpha: 0.22).setStroke()
                path.lineWidth = 0.9
                path.stroke()
            }
            
            // 3. 焦墨铁线描外轮廓 (工笔勾勒轮廓线)
            let contour = UIBezierPath()
            contour.move(to: CGPoint(x: size.width * 0.45, y: 5))
            contour.addQuadCurve(
                to: CGPoint(x: 10, y: size.height * 0.6),
                controlPoint: CGPoint(x: 15, y: size.height * 0.2)
            )
            contour.addQuadCurve(
                to: CGPoint(x: size.width * 0.5, y: size.height - 4),
                controlPoint: CGPoint(x: 25, y: size.height * 0.88)
            )
            contour.addQuadCurve(
                to: CGPoint(x: size.width - 10, y: size.height * 0.6),
                controlPoint: CGPoint(x: size.width - 25, y: size.height * 0.88)
            )
            contour.addQuadCurve(
                to: CGPoint(x: size.width * 0.55, y: 5),
                controlPoint: CGPoint(x: size.width - 15, y: size.height * 0.2)
            )
            contour.close()
            
            UIColor(red: 0.22, green: 0.12, blue: 0.15, alpha: 0.55).setStroke()
            contour.lineWidth = 1.4
            contour.stroke()
        }
        textureCache[cacheKey] = image
        return image
    }
    
    // MARK: 3.3 水墨莲蓬贴图 (嫩绿带黄、焦墨点莲子心)
    public static func makeInkReceptacleTexture() -> UIImage {
        let cacheKey = "receptacle"
        if let image = textureCache[cacheKey] { return image }
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let colors = [
                UIColor(red: 0.88, green: 0.82, blue: 0.35, alpha: 1.0).cgColor, // 藤黄与嫩绿
                UIColor(red: 0.45, green: 0.58, blue: 0.28, alpha: 1.0).cgColor  // 莲蓬青绿
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
                cg.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: size.width / 2, options: [])
            }
            
            let carpelCount = 8
            let ringRadius: CGFloat = size.width * 0.28
            for i in 0..<carpelCount {
                let angle = (CGFloat(i) / CGFloat(carpelCount)) * CGFloat.pi * 2.0
                let cx = center.x + cos(angle) * ringRadius
                let cy = center.y + sin(angle) * ringRadius
                
                // 焦墨莲子眼圈
                let outer = UIBezierPath(arcCenter: CGPoint(x: cx, y: cy), radius: 10, startAngle: 0, endAngle: CGFloat.pi * 2, clockwise: true)
                UIColor(red: 0.14, green: 0.18, blue: 0.12, alpha: 0.85).setFill()
                outer.fill()
                
                // 莲子嫩心
                let inner = UIBezierPath(arcCenter: CGPoint(x: cx, y: cy), radius: 5.5, startAngle: 0, endAngle: CGFloat.pi * 2, clockwise: true)
                UIColor(red: 0.72, green: 0.82, blue: 0.32, alpha: 1.0).setFill()
                inner.fill()
            }
            
            // 中心一粒主莲子
            let cOuter = UIBezierPath(arcCenter: center, radius: 11, startAngle: 0, endAngle: CGFloat.pi * 2, clockwise: true)
            UIColor(red: 0.14, green: 0.18, blue: 0.12, alpha: 0.85).setFill()
            cOuter.fill()
            let cInner = UIBezierPath(arcCenter: center, radius: 6, startAngle: 0, endAngle: CGFloat.pi * 2, clockwise: true)
            UIColor(red: 0.72, green: 0.82, blue: 0.32, alpha: 1.0).setFill()
            cInner.fill()
        }
        textureCache[cacheKey] = image
        return image
    }
    
    // MARK: 3.4 水墨金鱼身体贴图风格
    public enum InkGoldfishStyle: Int, CaseIterable {
        case cinnabarCrown  // 丹顶墨鲤：浓墨重彩鱼身，玉白鱼腹，头顶一点鲜明朱砂红（鸿运当头）
        case calicoInk      // 三色水墨：宣纸白底，泼墨游鱼，点缀红墨与赭石斑纹
        case pureBlackSumi  // 齐白石水墨龙睛：焦墨脊背，淡墨晕染，墨色分明
        case goldenOchre
        case pearlWhite
        case carmineRouge   // 淡彩胭脂锦鲤：白描玉鳞，薄红透雪，温润典雅
    }
    
    // 生成水墨金鱼身体专属贴图 (泼墨、五色墨韵、鱼鳞微晕、朱砂点额)
    public static func makeInkGoldfishBodyTexture(style: InkGoldfishStyle) -> UIImage {
        let cacheKey = "fish-\(style.rawValue)"
        if let image = textureCache[cacheKey] { return image }
        let size = CGSize(width: 512, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            
            switch style {
            case .cinnabarCrown:
                // 浓墨脊背渐变至玉白鱼腹
                let colors = [
                    UIColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 1.0).cgColor, // 焦墨背脊
                    UIColor(red: 0.28, green: 0.28, blue: 0.30, alpha: 0.95).cgColor, // 浓墨侧身
                    UIColor(red: 0.75, green: 0.74, blue: 0.72, alpha: 0.90).cgColor, // 淡墨过渡
                    UIColor(red: 0.96, green: 0.95, blue: 0.92, alpha: 1.0).cgColor  // 生宣玉白鱼腹
                ] as CFArray
                if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.35, 0.70, 1.0]) {
                    cg.drawRadialGradient(gradient, startCenter: center, startRadius: 20, endCenter: center, endRadius: size.width * 0.5, options: .drawsAfterEndLocation)
                }
                
                // 额顶朱砂点印 (鸿运当头)
                let crownCenter = CGPoint(x: size.width * 0.5, y: size.height * 0.22)
                let crownGradientColors = [
                    UIColor(red: 0.88, green: 0.16, blue: 0.18, alpha: 1.0).cgColor,
                    UIColor(red: 0.78, green: 0.12, blue: 0.15, alpha: 0.95).cgColor,
                    UIColor(red: 0.78, green: 0.12, blue: 0.15, alpha: 0.0).cgColor
                ] as CFArray
                if let crownGrad = CGGradient(colorsSpace: colorSpace, colors: crownGradientColors, locations: [0.0, 0.75, 1.0]) {
                    cg.drawRadialGradient(crownGrad, startCenter: crownCenter, startRadius: 0, endCenter: crownCenter, endRadius: 52, options: [])
                }
                
            case .calicoInk:
                // 宣纸底色 + 泼墨花斑 + 朱砂墨块
                let bgColors = [
                    UIColor(red: 0.96, green: 0.94, blue: 0.90, alpha: 1.0).cgColor,
                    UIColor(red: 0.91, green: 0.88, blue: 0.84, alpha: 1.0).cgColor
                ] as CFArray
                if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
                    cg.drawRadialGradient(bgGrad, startCenter: center, startRadius: 0, endCenter: center, endRadius: size.width * 0.5, options: .drawsAfterEndLocation)
                }
                
                // 泼墨大斑点
                let inkSpots: [(CGPoint, CGFloat, UIColor)] = [
                    (CGPoint(x: size.width * 0.42, y: size.height * 0.35), 65, UIColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 0.92)),
                    (CGPoint(x: size.width * 0.62, y: size.height * 0.55), 78, UIColor(red: 0.85, green: 0.20, blue: 0.15, alpha: 0.90)),
                    (CGPoint(x: size.width * 0.35, y: size.height * 0.68), 50, UIColor(red: 0.15, green: 0.15, blue: 0.16, alpha: 0.85)),
                    (CGPoint(x: size.width * 0.50, y: size.height * 0.18), 42, UIColor(red: 0.88, green: 0.52, blue: 0.18, alpha: 0.88))
                ]
                for (index, spot) in inkSpots.enumerated() {
                    let patch = UIBezierPath()
                    for spoke in 0..<32 {
                        let angle = CGFloat(spoke) / 32 * .pi * 2
                        let radius = spot.1 * (0.80 + 0.12 * sin(angle * 3 + CGFloat(index)) + 0.08 * cos(angle * 7))
                        let point = CGPoint(x: spot.0.x + cos(angle) * radius, y: spot.0.y + sin(angle) * radius)
                        if spoke == 0 { patch.move(to: point) } else { patch.addLine(to: point) }
                    }
                    patch.close()
                    cg.saveGState()
                    cg.setShadow(offset: .zero, blur: 9, color: spot.2.withAlphaComponent(0.35).cgColor)
                    spot.2.withAlphaComponent(0.82).setFill()
                    patch.fill()
                    cg.restoreGState()
                }
                
            case .pureBlackSumi:
                // 齐白石经典水墨龙睛风格 (焦墨背脊、浓淡相间)
                let colors = [
                    UIColor(red: 0.06, green: 0.06, blue: 0.07, alpha: 1.0).cgColor,
                    UIColor(red: 0.18, green: 0.18, blue: 0.20, alpha: 0.96).cgColor,
                    UIColor(red: 0.13, green: 0.15, blue: 0.16, alpha: 1.0).cgColor,
                    UIColor(red: 0.22, green: 0.24, blue: 0.23, alpha: 1.0).cgColor
                ] as CFArray
                if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.30, 0.70, 1.0]) {
                    cg.drawRadialGradient(gradient, startCenter: center, startRadius: 15, endCenter: center, endRadius: size.width * 0.5, options: .drawsAfterEndLocation)
                }
                
            case .goldenOchre, .pearlWhite:
                let colors = style == .goldenOchre
                    ? [DSTheme.InkPond.goldShade.cgColor, DSTheme.InkPond.gold.cgColor, DSTheme.InkPond.goldLight.cgColor]
                    : [DSTheme.InkPond.pearlShade.cgColor, DSTheme.InkPond.pearl.cgColor, UIColor.white.cgColor]
                if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: [0, 0.55, 1]) {
                    cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }

            case .carmineRouge:
                // 淡彩胭脂白描锦鲤
                let colors = [
                    UIColor(red: 0.88, green: 0.26, blue: 0.34, alpha: 0.95).cgColor,
                    UIColor(red: 0.96, green: 0.65, blue: 0.70, alpha: 0.92).cgColor,
                    UIColor(red: 0.98, green: 0.92, blue: 0.92, alpha: 0.95).cgColor,
                    UIColor(red: 0.99, green: 0.98, blue: 0.96, alpha: 1.0).cgColor
                ] as CFArray
                if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.32, 0.68, 1.0]) {
                    cg.drawRadialGradient(gradient, startCenter: center, startRadius: 18, endCenter: center, endRadius: size.width * 0.5, options: .drawsAfterEndLocation)
                }
            }
            
            // 细腻水墨鱼鳞暗纹 (白描半圆细线)
            for row in 0..<8 {
                let y = size.height * (0.28 + CGFloat(row) * 0.065)
                let scaleCount = 7
                for col in 0..<scaleCount {
                    let xOffset = (row % 2 == 0 ? 0.0 : 18.0)
                    let x = size.width * 0.28 + CGFloat(col) * 32.0 + xOffset
                    let scalePath = UIBezierPath(arcCenter: CGPoint(x: x, y: y), radius: 14, startAngle: 0, endAngle: CGFloat.pi, clockwise: true)
                    UIColor(red: 0.15, green: 0.15, blue: 0.18, alpha: 0.16).setStroke()
                    scalePath.lineWidth = 1.0
                    scalePath.stroke()
                }
            }
        }
        textureCache[cacheKey] = image
        return image
    }
    
    // MARK: 3.5 水墨飘逸大蝶尾与广袖纱鳍贴图 (薄如蝉翼、如丝如雾的白描游丝水墨勾线)
    public static func makeInkGoldfishFinTexture(isCinnabar: Bool = false, style: InkGoldfishStyle? = nil) -> UIImage {
        let cacheKey = "fin-\(style?.rawValue ?? -1)-\(isCinnabar)"
        if let image = textureCache[cacheKey] { return image }
        let size = CGSize(width: 512, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            
            // 1. 基部至尾梢柔和半透明水墨雾化
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let baseColor = style == .goldenOchre ? DSTheme.InkPond.gold.withAlphaComponent(0.78).cgColor : style == .pearlWhite ? DSTheme.InkPond.pearlShade.withAlphaComponent(0.65).cgColor : isCinnabar ?
                UIColor(red: 0.85, green: 0.22, blue: 0.26, alpha: 0.75).cgColor :
                UIColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 0.78).cgColor
            let midColor = style == .goldenOchre ? DSTheme.InkPond.goldLight.withAlphaComponent(0.45).cgColor : style == .pearlWhite ? DSTheme.InkPond.pearl.withAlphaComponent(0.40).cgColor : isCinnabar ?
                UIColor(red: 0.92, green: 0.55, blue: 0.58, alpha: 0.35).cgColor :
                UIColor(red: 0.35, green: 0.35, blue: 0.38, alpha: 0.32).cgColor
            let tipColor = UIColor(white: 1.0, alpha: 0.02).cgColor
            
            let finColors = [baseColor, midColor, tipColor] as CFArray
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: finColors, locations: [0.0, 0.45, 1.0]) {
                cg.drawLinearGradient(gradient, start: CGPoint(x: 10, y: size.height / 2), end: CGPoint(x: size.width - 20, y: size.height / 2), options: [])
            }
            
            // 2. 36 根白描游丝般的辐射状鳍条 (丝绢纹理)
            let rayCount = 38
            for i in 0..<rayCount {
                let progress = CGFloat(i) / CGFloat(rayCount)
                let startY = size.height * (0.42 + (progress - 0.5) * 0.3)
                let endY = size.height * (0.12 + progress * 0.76)
                
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 12, y: startY))
                let ctrlX = size.width * 0.5
                let waveCtrlY = endY + sin(progress * CGFloat.pi * 3.0) * 16.0
                path.addQuadCurve(
                    to: CGPoint(x: size.width - 22, y: endY),
                    controlPoint: CGPoint(x: ctrlX, y: waveCtrlY)
                )
                
                let strokeColor = isCinnabar ?
                    UIColor(red: 0.78, green: 0.18, blue: 0.22, alpha: 0.42) :
                    UIColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 0.46)
                strokeColor.setStroke()
                path.lineWidth = 1.0
                path.stroke()
            }
            
            // 3. 纱鳍波浪外边缘 (如流云水袖)
            let edgePath = UIBezierPath()
            edgePath.move(to: CGPoint(x: size.width - 25, y: 15))
            for y in stride(from: 15, to: Int(size.height - 15), by: 12) {
                let cy = CGFloat(y) + 6
                let cx = size.width - 20 + sin(CGFloat(y) * 0.2) * 8
                edgePath.addQuadCurve(to: CGPoint(x: size.width - 25, y: CGFloat(y + 12)), controlPoint: CGPoint(x: cx, y: cy))
            }
            UIColor(white: 1.0, alpha: 0.5).setStroke()
            edgePath.lineWidth = 1.2
            edgePath.stroke()
        }
        textureCache[cacheKey] = image
        return image
    }
    
    // MARK: 3.6 水墨飞蜻蜓透明翅膀贴图 (焦墨细脉 + 朱砂翼痣)
    public static func makeInkDragonflyWingTexture(isForewing: Bool) -> UIImage {
        let cacheKey = "wing-\(isForewing)"
        if let image = textureCache[cacheKey] { return image }
        let size = CGSize(width: 512, height: 160)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            
            // 1. 蝉翼薄雾半透明底色
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let colors = [
                UIColor(white: 1.0, alpha: 0.36).cgColor,
                UIColor(red: 0.20, green: 0.35, blue: 0.38, alpha: 0.46).cgColor,
                UIColor(white: 1.0, alpha: 0.32).cgColor
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.5, 1.0]) {
                cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: size.width, y: size.height), options: [])
            }
            
            // 2. 焦墨前缘主脉
            let costaPath = UIBezierPath()
            costaPath.move(to: CGPoint(x: 10, y: size.height * 0.82))
            costaPath.addQuadCurve(
                to: CGPoint(x: size.width - 20, y: size.height * 0.5),
                controlPoint: CGPoint(x: size.width * 0.45, y: size.height * 0.92)
            )
            UIColor(red: 0.12, green: 0.14, blue: 0.16, alpha: 0.92).setStroke()
            costaPath.lineWidth = 2.2
            costaPath.stroke()
            
            // 3. 亚前缘脉与中脉 (墨笔勾线)
            for yOffset in [0.70, 0.55, 0.40] as [CGFloat] {
                let vein = UIBezierPath()
                vein.move(to: CGPoint(x: 12, y: size.height * 0.80))
                vein.addQuadCurve(
                    to: CGPoint(x: size.width - 40, y: size.height * (yOffset - 0.1)),
                    controlPoint: CGPoint(x: size.width * 0.48, y: size.height * yOffset)
                )
                UIColor(red: 0.15, green: 0.18, blue: 0.20, alpha: 0.65).setStroke()
                vein.lineWidth = 1.1
                vein.stroke()
            }
            
            // 4. 横向细密铁线小交脉
            let crossCount = 36
            for i in 1...crossCount {
                let x = CGFloat(i) * (size.width / CGFloat(crossCount + 2))
                let vPath = UIBezierPath()
                vPath.move(to: CGPoint(x: x, y: size.height * 0.26))
                vPath.addLine(to: CGPoint(x: x + CGFloat.random(in: -2...2), y: size.height * 0.84))
                UIColor(red: 0.18, green: 0.20, blue: 0.22, alpha: 0.55).setStroke()
                vPath.lineWidth = 0.7
                vPath.stroke()
            }
            
            // 5. 朱砂印泥般精致翼痣 (Pterostigma)
            let ptRect = CGRect(x: size.width * 0.76, y: size.height * 0.68, width: 32, height: 9)
            let ptPath = UIBezierPath(roundedRect: ptRect, cornerRadius: 1.5)
            UIColor(red: 0.82, green: 0.18, blue: 0.20, alpha: 0.95).setFill()
            ptPath.fill()
            UIColor(red: 0.22, green: 0.08, blue: 0.10, alpha: 0.6).setStroke()
            ptPath.lineWidth = 0.8
            ptPath.stroke()
        }
        textureCache[cacheKey] = image
        return image
    }
    
    // MARK: 3.7 水墨晕散微澜贴图 (淡墨入水、层叠羽化扩散光环)
    public static func makeInkRippleWaveTexture() -> UIImage {
        let cacheKey = "ripple-v4"
        if let image = textureCache[cacheKey] { return image }
        if let image = PondPaintings.image(named: "PondRippleV4") {
            textureCache[cacheKey] = image
            return image
        }
        let size = CGSize(width: 512, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let waveRadii: [CGFloat] = [size.width * 0.44, size.width * 0.32, size.width * 0.18]
            let inkAlphas: [CGFloat] = [0.38, 0.65, 0.88]
            
            for (idx, r) in waveRadii.enumerated() {
                // 淡墨晕染波峰
                let crest = UIBezierPath(arcCenter: center, radius: r, startAngle: 0, endAngle: CGFloat.pi * 2, clockwise: true)
                UIColor(red: 0.15, green: 0.25, blue: 0.28, alpha: inkAlphas[idx]).setStroke()
                crest.lineWidth = 3.6 - CGFloat(idx) * 0.6
                crest.stroke()
                
                // 柔和羽化内晕
                let inner = UIBezierPath(arcCenter: center, radius: r - 5, startAngle: 0, endAngle: CGFloat.pi * 2, clockwise: true)
                UIColor(red: 0.35, green: 0.50, blue: 0.52, alpha: inkAlphas[idx] * 0.45).setStroke()
                inner.lineWidth = 2.2
                inner.stroke()
            }
        }
        textureCache[cacheKey] = image
        return image
    }
}

// POND-WAVES-V5: A damped, fixed-step height field. Waves superpose; solid stems reflect them.
// One SceneKit action drives it only while the scene is active; no timer/display-link is added.
private final class PondWaveField: @unchecked Sendable {
    // Only this serial worker mutates the simulation arrays. UI/render calls exchange
    // tiny batches through the mailbox instead of waiting for a full simulation step.
    private let lock = NSLock()
    private let worker = DispatchQueue(label: "WatchAndRead.PondWaves", qos: .userInitiated)
    private var isComputing = false
    private var hasActivity = false
    private var readyTexture: CGImage?
    private var pendingStems: [SCNVector3]?
    private var pendingPigment: SIMD3<Float>?
    private var inkColor = SIMD3<Float>.zero

    func setPigment(_ color: SIMD3<Float>) {
        lock.lock(); defer { lock.unlock() }
        pendingPigment = color
    }
    private let count = 160
    private let width: Float = 14
    private let depth: Float = 12
    private var current = [Float](repeating: 0, count: 160 * 160)
    private var previous = [Float](repeating: 0, count: 160 * 160)
    private var next = [Float](repeating: 0, count: 160 * 160)
    private var solid = [Bool](repeating: false, count: 160 * 160)
    private var impulses: [(x: Float, z: Float, strength: Float, radius: Float)] = []
    private var lastTime: Double?
    private var accumulator = 0.0
    private var remaining = 0.0

    func setStems(_ positions: [SCNVector3]) {
        lock.lock(); defer { lock.unlock() }
        pendingStems = positions
    }

    private func applyStems(_ positions: [SCNVector3]) {
        solid = [Bool](repeating: false, count: count * count)
        for p in positions {
            let x = min(max(Int((p.x / width + 0.5) * Float(count - 1)), 1), count - 2)
            let z = min(max(Int((p.z / depth + 0.5) * Float(count - 1)), 1), count - 2)
            solid[z * count + x] = true
        }
    }

    func disturb(at position: SCNVector3, strength: Float, radius: Float) {
        lock.lock(); defer { lock.unlock() }
        guard abs(position.x) < width * 0.48, abs(position.z) < depth * 0.48 else { return }
        impulses.append((position.x, position.z, strength, radius))
        // Bound bursts of repeated taps/wind to a small amount of work.
        if impulses.count > 48 { impulses.removeFirst(impulses.count - 48) }
        hasActivity = true
    }

    func texture(at time: Double) -> CGImage? {
        lock.lock()
        let completed = readyTexture
        readyTexture = nil
        let schedule = hasActivity && !isComputing
        if schedule { isComputing = true }
        lock.unlock()
        if schedule {
            worker.async { [self] in
                let image = advanceTexture(at: time)
                lock.lock()
                if let image { readyTexture = image }
                isComputing = false
                if remaining <= 0 && impulses.isEmpty { hasActivity = false }
                lock.unlock()
            }
        }
        return completed
    }

    private func advanceTexture(at time: Double) -> CGImage? {
        lock.lock()
        let stems = pendingStems
        pendingStems = nil
        let color = pendingPigment
        pendingPigment = nil
        let queued = impulses
        impulses.removeAll(keepingCapacity: true)
        lock.unlock()
        if let stems { applyStems(stems) }
        if let color { inkColor = color }
        if !queued.isEmpty {
            remaining = 9
            applyImpulses(queued)
        }
        let delta = lastTime.map { time >= $0 ? min(time - $0, 0.1) : 1.0 / 60 } ?? 0
        lastTime = time
        guard remaining > 0 else { return nil }
        accumulator += delta
        guard accumulator >= 1.0 / 30 else { return nil }
        let steps = min(4, Int(accumulator * 60))
        accumulator -= Double(steps) / 60
        for _ in 0..<steps { integrate() }
        remaining -= Double(steps) / 60
        if remaining <= 0 {
            current = [Float](repeating: 0, count: count * count)
            previous = current
        }
        return renderInk()
    }

    private func applyImpulses(_ batch: [(x: Float, z: Float, strength: Float, radius: Float)]) {
        let dx = width / Float(count - 1), dz = depth / Float(count - 1)
        for impulse in batch {
            let cx = (impulse.x / width + 0.5) * Float(count - 1)
            let cz = (impulse.z / depth + 0.5) * Float(count - 1)
            let reachX = Int(ceil(impulse.radius * 3 / dx)), reachZ = Int(ceil(impulse.radius * 3 / dz))
            let x0 = max(1, Int(cx) - reachX), x1 = min(count - 2, Int(cx) + reachX)
            let z0 = max(1, Int(cz) - reachZ), z1 = min(count - 2, Int(cz) + reachZ)
            guard x0 <= x1, z0 <= z1 else { continue }
            for z in z0...z1 {
                for x in x0...x1 {
                    let i = z * count + x
                    guard !solid[i] else { continue }
                    let px = (Float(x) - cx) * dx, pz = (Float(z) - cz) * dz
                    let q = (px * px + pz * pz) / max(impulse.radius * impulse.radius, 0.0001)
                    let offset = exp(-q * 1.5) * impulse.strength
                    current[i] += offset
                    previous[i] += offset * 0.92
                }
            }
        }
    }

    private func integrate() {
        let dt: Float = 1 / 60
        let speed: Float = 1.15
        let dx = width / Float(count - 1), dz = depth / Float(count - 1)
        let ax = speed * speed * dt * dt / (dx * dx), az = speed * speed * dt * dt / (dz * dz)
        for z in 1..<(count - 1) {
            for x in 1..<(count - 1) {
                let i = z * count + x, c = current[i]
                if solid[i] { next[i] = 0; continue }
                // Zero normal derivative at a stem: the incoming disturbance reflects there.
                let left = solid[i - 1] ? c : current[i - 1]
                let right = solid[i + 1] ? c : current[i + 1]
                let up = solid[i - count] ? c : current[i - count]
                let down = solid[i + count] ? c : current[i + count]
                // An absorbing outer margin avoids an artificial rectangular pond wall on screen.
                let edge = min(min(x, count - 1 - x), min(z, count - 1 - z))
                let border = edge < 9 ? Float(9 - edge) / 9 : 0
                let damping: Float = 0.005 + border * border * 0.12
                next[i] = (2 - damping) * c - (1 - damping) * previous[i]
                    + ax * (left + right - 2 * c) + az * (up + down - 2 * c)
            }
        }
        swap(&previous, &current)
        swap(&current, &next)
    }

    private func renderInk() -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: count * count * 4)
        for z in 1..<(count - 1) {
            for x in 1..<(count - 1) {
                let i = z * count + x
                guard !solid[i] else { continue }
                // Signed heights cancel before rasterization; only surviving crests leave ink.
                let pigment = max(0, current[i] - 0.0005) * 16
                let grain = 0.88 + Float((x * 31 + z * 17) % 19) / 19 * 0.12
                let alpha = UInt8(min(max(pigment * grain, 0), 0.46) * 0.45 * 255)
                let p = i * 4
                // Bake premultiplied ink into the texture instead of tinting a white mask.
                pixels[p] = UInt8(Float(alpha) * inkColor.x)
                pixels[p + 1] = UInt8(Float(alpha) * inkColor.y)
                pixels[p + 2] = UInt8(Float(alpha) * inkColor.z)
                pixels[p + 3] = alpha
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: count, height: count, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: count * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

// POND-V6: Continuous yaw and a curved spine, rather than swapping a mirrored card.
private final class PondFishTurnState: @unchecked Sendable {
    private var lastElapsed: Double?
    private var clock = 0.0
    private var facingRight = false
    private var targetRight = false
    private var start: Double?
    private var startYaw: Float = 0
    private var direction: Float = 1
    private let duration: Double

    init(duration: Double) { self.duration = duration }

    func advance(elapsed: Double, horizontal: Float, anticipatedHorizontal: Float,
                 turnDirection: Float) -> (yaw: Float, bend: Float, finished: Bool) {
        if let previous = lastElapsed {
            clock += elapsed >= previous ? min(elapsed - previous, 0.1) : 1.0 / 60
        } else {
            facingRight = horizontal > 0
        }
        lastElapsed = elapsed
        let desiredRight = anticipatedHorizontal > 0
        if start == nil, abs(anticipatedHorizontal) > 0.04, desiredRight != facingRight {
            targetRight = desiredRight
            startYaw = facingRight ? .pi : 0
            direction = turnDirection >= 0 ? 1 : -1
            start = clock
        }
        guard let began = start else { return (facingRight ? .pi : 0, 0, false) }
        let t = Float(min((clock - began) / duration, 1))
        if t >= 1 {
            facingRight = targetRight
            start = nil
            return (facingRight ? .pi : 0, 0, true)
        }
        let eased = t * t * (3 - 2 * t)
        return (startYaw + direction * .pi * eased, direction * sin(t * .pi), false)
    }
}

// MARK: - 4. 3D 水墨荷塘 SceneKit 场景核心 (LotusPond3DScene)
@MainActor
public final class LotusPond3DScene: NSObject, SCNSceneRendererDelegate {
    public let scene: SCNScene = SCNScene()
    
    // 场景节点
    private var cameraNode: SCNNode!
    private var waterNode: SCNNode!
    private var pondBedNode: SCNNode!
    private var lotusPlants: [SCNNode] = []
    private var leafDroplets: [SCNNode] = []
    private var dewRestPositions: [SCNVector3] = []
    private var plantHeights: [Float] = []
    private struct StemPath { let rig: SCNNode; let points: [SCNVector3] }
    private var stemPaths: [StemPath] = []
    private var flowerWindRigs: [SCNNode] = []
    private var leafWindRigs: [SCNNode] = []
    private var paintedFishTails: [ObjectIdentifier: SCNVector3] = [:]
    private let waveField = PondWaveField()
    private var waveNode: SCNNode!
    private var perchAnchors: [SCNNode] = []
    private var paintedMaterials: [SCNMaterial] = []
    private var inkRippleMaterial: SCNMaterial?
    private var isDarkAppearance = false
    private var hasAppliedAppearance = false
    private var goldfishList: [SCNNode] = []
    private var dragonflyNode: SCNNode!
    private var dragonflyForewings: [SCNNode] = []
    private var dragonflyHindwings: [SCNNode] = []
    
    // 蜻蜓行为状态
    private enum DragonflyState {
        case flying
        case landing
        case perching
        case startled
    }
    private var dragonflyState: DragonflyState = .flying
    nonisolated(unsafe) private var dragonflyFlightTimer: Timer?
    nonisolated(unsafe) private var windTimer: Timer?
    
    // 水面互动与书页浮出
    private var isActive = true
    public var onAnimationActivity: ((TimeInterval) -> Void)?
    private var isPageRising: Bool = false
    public var onPageSurfaced: ((SharePoolItem) -> Void)?
    public var onPoolUnavailable: (() -> Void)?
    private var onDeliveryStage: ((String) -> Void)?
    private var onDeliveryFinished: (() -> Void)?
    private var preparedDeliveryPage: SCNNode?
    
    public override init() {
        super.init()
        buildSceneEnvironment()
        buildWaterAndBed()
        buildLotusVegetation()
        installWaveSurface()
        buildSwimmingInkGoldfish()
        buildInkDragonfly()
        applyForegroundLayer(to: dragonflyNode, order: DSTheme.InkPond.insectRenderOrder)
        startDragonflyBehaviorLoop()
        startPeriodicWindCycle()
    }
    
    private init(deferredConstruction: Void) { super.init() }

    fileprivate static func prepareForPresentation() async -> LotusPond3DScene {
        await PondPaintings.preload()
        let pond = LotusPond3DScene(deferredConstruction: ())
        pond.buildSceneEnvironment()
        pond.buildWaterAndBed()
        await Task.yield()
        pond.buildLotusVegetation()
        await Task.yield()
        pond.installWaveSurface()
        pond.buildSwimmingInkGoldfish()
        await Task.yield()
        pond.buildInkDragonfly()
        pond.applyForegroundLayer(to: pond.dragonflyNode, order: DSTheme.InkPond.insectRenderOrder)
        pond.setActive(false)
        return pond
    }

    fileprivate func endPresentation() {
        setActive(false)
        for node in scene.rootNode.childNodes where node.name == "floatingBookPage" || node.name == "pageWaveEmitter" {
            node.removeAllActions()
            node.removeFromParentNode()
        }
        isPageRising = false
        onPageSurfaced = nil
        onPoolUnavailable = nil
        onDeliveryStage = nil
        onDeliveryFinished = nil
        preparedDeliveryPage = nil
    }

    deinit {
        dragonflyFlightTimer?.invalidate()
        windTimer?.invalidate()
    }
    
    // MARK: - 环境灯光与古朴宣纸意境
    private func buildSceneEnvironment() {
        // 东方长焦透视摄像机
        cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = 50
        cameraNode.camera?.zNear = 0.1
        cameraNode.camera?.zFar = 100.0
        cameraNode.position = SCNVector3(0, 9.6, 8.4)
        cameraNode.eulerAngles = SCNVector3(-0.84, 0, 0)
        scene.rootNode.addChildNode(cameraNode)
        
        // 柔和晨雾漫射光 (古法生宣纸暖白色调)
        let ambientLight = SCNLight()
        ambientLight.type = .ambient
        ambientLight.color = UIColor(red: 0.94, green: 0.92, blue: 0.88, alpha: 1.0)
        ambientLight.intensity = 700
        let ambientNode = SCNNode()
        ambientNode.light = ambientLight
        scene.rootNode.addChildNode(ambientNode)
        
        // 斜射柔光 (如晨曦穿透水榭回廊)
        let sunlight = SCNLight()
        sunlight.type = .directional
        sunlight.color = UIColor(red: 1.0, green: 0.98, blue: 0.92, alpha: 1.0)
        sunlight.intensity = 500
        sunlight.castsShadow = false
        sunlight.shadowMode = .deferred
        sunlight.shadowSampleCount = 8
        sunlight.shadowRadius = 4.5
        let sunNode = SCNNode()
        sunNode.light = sunlight
        sunNode.position = SCNVector3(6, 12, 6)
        sunNode.eulerAngles = SCNVector3(-1.0, 0.6, 0)
        scene.rootNode.addChildNode(sunNode)
        
        // 水底青瓷温润泛光
        let subLight = SCNLight()
        subLight.type = .omni
        subLight.color = UIColor(red: 0.55, green: 0.75, blue: 0.70, alpha: 0.5)
        subLight.intensity = 350
        let subLightNode = SCNNode()
        subLightNode.light = subLight
        subLightNode.position = SCNVector3(0, -0.6, 0)
        scene.rootNode.addChildNode(subLightNode)
    }
    
    // MARK: - 水墨清溪与湖底宣纸基底
    // INK-WATER-V4: Paper and mineral wash, without a specular 3D mirror surface.
    private func buildWaterAndBed() {
        let wash = PondPaintings.image(named: "PondWaterWashV4")
        let bedGeometry = SCNPlane(width: 32, height: 32)
        let bedMaterial = SCNMaterial()
        bedMaterial.lightingModel = .constant
        bedMaterial.diffuse.contents = wash ?? DSTheme.InkPond.bedDay
        bedMaterial.diffuse.wrapS = .repeat
        bedMaterial.diffuse.wrapT = .repeat
        bedMaterial.diffuse.contentsTransform = SCNMatrix4MakeScale(4, 4, 1)
        bedGeometry.materials = [bedMaterial]
        pondBedNode = SCNNode(geometry: bedGeometry)
        pondBedNode.eulerAngles.x = -Float.pi / 2
        pondBedNode.position.y = -1.45
        scene.rootNode.addChildNode(pondBedNode)

        let geometry = SCNPlane(width: 32, height: 32)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = wash ?? DSTheme.InkPond.paperWater
        material.diffuse.wrapS = .repeat
        material.diffuse.wrapT = .repeat
        material.diffuse.contentsTransform = SCNMatrix4MakeScale(2, 2, 1)
        material.transparency = DSTheme.InkPond.waterWashOpacity
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        material.shaderModifiers = [.surface: """
        #pragma arguments
        float gustStrength;
        #pragma body
        float3 world = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        float drift = sin(world.x * 1.6 + world.z * 2.7 - scn_frame.time * 0.35);
        float brokenWash = sin(world.z * 3.4 + sin(world.x * 0.8) - scn_frame.time * 0.22);
        float pigment = (drift * 0.35 + brokenWash * 0.65) * (0.008 + gustStrength * 0.028);
        _surface.diffuse.rgb = clamp(_surface.diffuse.rgb - pigment, 0.0, 1.0);
        """]
        material.setValue(NSNumber(value: Float(0)), forKey: "gustStrength")
        geometry.materials = [material]
        waterNode = SCNNode(geometry: geometry)
        waterNode.name = "waterPlane"
        waterNode.renderingOrder = 30
        waterNode.eulerAngles.x = -Float.pi / 2
        scene.rootNode.addChildNode(waterNode)
    }


    // MARK: - 泼墨荷叶与工笔淡彩荷花群落构建
    // PAINTED-POND-V3: Original transparent paintings; geometry only supplies placement and water depth.
    private func makePaintedLeafGeometry(radius: CGFloat, image: UIImage) -> SCNGeometry {
        let steps = 20
        var points: [SCNVector3] = [], uv: [CGPoint] = [], indices: [Int32] = []
        for row in 0...steps {
            for column in 0...steps {
                let u = CGFloat(column) / CGFloat(steps), v = CGFloat(row) / CGFloat(steps)
                let x = (u * 2 - 1) * radius, z = (v * 2 - 1) * radius
                points.append(SCNVector3(Float(x), Self.leafHeight(radius: radius, x: x, z: z), Float(z)))
                uv.append(CGPoint(x: u, y: v))
            }
        }
        for row in 0..<steps {
            for column in 0..<steps {
                let a = Int32(row * (steps + 1) + column), b = a + Int32(steps + 1)
                indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        let geometry = SCNGeometry(sources: [.init(vertices: points), .init(normals: Array(repeating: SCNVector3(0, 1, 0), count: points.count)), .init(textureCoordinates: uv)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let material = makePaintedMaterial(image)
        material.shaderModifiers = [.surface: Self.wetSurfaceShader, .fragment: Self.paintAlphaClip]
        geometry.materials = [material]
        return geometry
    }

    private static let paintAlphaClip = """
    #pragma transparent
    #pragma body
    if (_output.color.a < 0.025) { discard_fragment(); }
    """

    private func makePaintedMaterial(_ image: UIImage) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = image
        material.isDoubleSided = true
        material.blendMode = .alpha
        material.transparencyMode = .aOne
        material.shaderModifiers = [.fragment: Self.paintAlphaClip]
        paintedMaterials.append(material)
        return material
    }

    private func makePaintedSprite(image: UIImage, width: CGFloat, baseline: CGFloat) -> SCNNode {
        let height = width * image.size.height / image.size.width
        let plane = SCNPlane(width: width, height: height)
        plane.materials = [makePaintedMaterial(image)]
        let sprite = SCNNode()
        // An explicit child offset keeps geometry and contact anchors in the same image coordinates.
        let painting = SCNNode(geometry: plane)
        painting.name = "painting"
        painting.position.y = Float(height * baseline)
        let windRig = SCNNode(); windRig.name = "paintWindRig"
        let breathRig = SCNNode(); breathRig.name = "paintBreathRig"
        sprite.addChildNode(windRig); windRig.addChildNode(breathRig); breathRig.addChildNode(painting)
        let facing = SCNBillboardConstraint()
        facing.freeAxes = .all
        sprite.constraints = [facing]
        return sprite
    }

    private func createPaintedLotus(image: UIImage, stage: LotusBloomStage) -> SCNNode {
        let crown = SCNNode()
        let width: CGFloat = stage == .fullBloom ? 1.28 : (stage == .halfBloom ? 1.02 : 0.80)
        let sprite = makePaintedSprite(image: image, width: width, baseline: DSTheme.InkPond.lotusBaseline)
        sprite.name = "paintedLotus"
        if let rig = sprite.childNode(withName: "paintWindRig", recursively: false) { flowerWindRigs.append(rig) }
        if let rig = sprite.childNode(withName: "paintBreathRig", recursively: true) {
            let phase = Float(flowerWindRigs.count) * 1.4
            rig.runAction(.repeatForever(.customAction(duration: 8) { node, elapsed in
                node.eulerAngles.z = sin(Float(elapsed) * .pi / 4 + phase) * 0.036
            }), forKey: "petalBreathe")
        }
        crown.addChildNode(sprite)
        // Attach to the highest painted petal. The anchor inherits the facing plane, not a guessed world Y.
        let contact = SCNNode()
        contact.position = SCNVector3(0.07 * Float(width), Float(width * 0.46), 0.012)
        (sprite.childNode(withName: "painting", recursively: true) ?? sprite).addChildNode(contact)
        perchAnchors.append(contact)
        return crown
    }

    private func addPaintedFrog(to leaf: SCNNode, radius: CGFloat) {
        guard let image = PondPaintings.image(named: "PondFrogV3") else { return }
        let x = radius * -0.15, z = radius * -0.40
        let frog = makePaintedSprite(image: image, width: DSTheme.InkPond.frogWidth, baseline: DSTheme.InkPond.frogBaseline)
        frog.name = "paintedFrog"
        frog.position = SCNVector3(Float(x), Self.leafHeight(radius: radius, x: x, z: z) + 0.012, Float(z))
        leaf.addChildNode(frog)
        frog.runAction(.repeatForever(.customAction(duration: 4) { node, elapsed in
            node.scale.y = 1 + sin(Float(elapsed) * .pi / 2) * 0.012
        }), forKey: "frogBreath")
    }

    // INK-POND-V2: The fixed root, wind rig, idle rig, stem, and crown share one plant hierarchy.
    private func buildLotusVegetation() {
        let leaves: [(Float, Float, Float, CGFloat, Float)] = [
            (-2.5, 0.035, -1.0, 1.35, 0.10), (2.0, 0.045, -0.7, 1.45, -0.10),
            (-1.1, 0.025, 2.0, 1.12, 0.12), (2.6, 0.62, 1.5, 1.02, -0.16),
            (0.1, 1.08, -2.6, 1.18, 0.18), (-2.9, 0.48, 1.2, 0.90, -0.12)
        ]
        for (index, config) in leaves.enumerated() {
            let crown = createInkLotusLeafNode(radius: config.3, tilt: config.4)
            installPlant(crown, at: SCNVector3(config.0, config.1, config.2), phase: Double(index))
            if let leaf = crown.childNode(withName: "leafDisk", recursively: true) {
                if index == 2 { addPaintedFrog(to: leaf, radius: config.3) }
                for drop in leaf.childNodes where drop.name == "leafDroplet" {
                    if drop.convertPosition(SCNVector3Zero, to: scene.rootNode).y > 0.04 {
                        leafDroplets.append(drop)
                        dewRestPositions.append(drop.position)
                    } else { drop.removeFromParentNode() }
                }
                if config.1 > 0.3 {
                    let contact = SCNNode()
                    contact.position = SCNVector3(0, -0.035, 0)
                    leaf.addChildNode(contact)
                    perchAnchors.append(contact)
                }
            }
        }
        let flowers: [(SCNVector3, LotusBloomStage)] = [
            (SCNVector3(-1.8, 0.88, -0.65), .fullBloom),
            (SCNVector3(0.65, 1.68, -1.9), .halfBloom),
            (SCNVector3(2.25, 1.20, -0.2), .bud)
        ]
        for (index, config) in flowers.enumerated() {
            let flower = createInkLotusFlowerNode(bloomStage: config.1)
            installPlant(flower, at: config.0, phase: Double(index + leaves.count))
        }
        for plant in lotusPlants {
            if let crown = plant.childNode(withName: "plantCrown", recursively: true) {
                applyForegroundLayer(to: crown, order: DSTheme.InkPond.foliageRenderOrder)
            }
        }
    }

    // Draw foliage after the water field, including leaf portions dipping below y = 0.
    // Keep depth reads so nearby floating book pages can still occlude the plants.
    private func applyForegroundLayer(to node: SCNNode, order: Int) {
        let layer = node.name == "leafDroplet" || node.name == "paintedFrog"
            ? DSTheme.InkPond.foliageDetailRenderOrder : order
        if let geometry = node.geometry {
            node.renderingOrder = layer
            for material in geometry.materials {
                material.writesToDepthBuffer = false
                material.readsFromDepthBuffer = true
            }
        }
        for child in node.childNodes { applyForegroundLayer(to: child, order: layer) }
    }

    private func installPlant(_ crown: SCNNode, at tip: SCNVector3, phase: Double) {
        let root = SCNNode()
        root.position = SCNVector3(tip.x, DSTheme.InkPond.rootDepth, tip.z)
        let idle = SCNNode()
        root.addChildNode(idle)
        let height = tip.y - DSTheme.InkPond.rootDepth
        crown.name = "plantCrown"
        crown.position = SCNVector3(0, height, 0)
        idle.addChildNode(crown)
        let stemMaterial = SCNMaterial()
        stemMaterial.lightingModel = .lambert
        stemMaterial.diffuse.contents = DSTheme.InkPond.stem
        stemMaterial.shaderModifiers = [.surface: Self.wetSurfaceShader]
        var stemPoints: [SCNVector3] = []
        let stemHeight = height - (crown.childNode(withName: "leafDisk", recursively: true) == nil ? 0 : (PondPaintings.image(named: "PondLotusLeafV3") == nil ? 0.038 : 0.008))
        let bend = Float(sin(phase * 1.7)) * 0.075
        for segment in 0..<12 {
            let t0 = Float(segment) / 12, t1 = Float(segment + 1) / 12
            let a = SCNVector3(bend * sin(t0 * .pi), stemHeight * t0, bend * 0.4 * sin(t0 * .pi))
            let b = SCNVector3(bend * sin(t1 * .pi), stemHeight * t1, bend * 0.4 * sin(t1 * .pi))
            if segment == 0 { stemPoints.append(a) }
            stemPoints.append(b)
            idle.addChildNode(makeSegment(from: a, to: b, radius: 0.021 - CGFloat(t0) * 0.004, material: stemMaterial))
        }
        scene.rootNode.addChildNode(root)
        lotusPlants.append(root)
        stemPaths.append(StemPath(rig: idle, points: stemPoints))
        plantHeights.append(tip.y)
        let amplitude: Float = tip.y < 0.1 ? 0.012 : 0.027
        idle.runAction(.repeatForever(.customAction(duration: 8) { node, elapsed in
            let t = Float(elapsed) * .pi / 4
            node.eulerAngles = SCNVector3(sin(t + Float(phase)) * amplitude, 0,
                                          sin(t + Float(phase) + 0.8) * amplitude * 0.7)
        }), forKey: "plantBreathe")

    }

    private func createInkLotusLeafNode(radius: CGFloat, tilt: Float) -> SCNNode {
        let crown = SCNNode()
        let leaf = SCNNode(geometry: createInkLotusLeafGeometry(radius: radius))
        leaf.name = "leafDisk"
        leaf.eulerAngles = SCNVector3(tilt, 0, tilt * 0.5)
        crown.addChildNode(leaf)
        if PondPaintings.image(named: "PondLotusLeafV3") != nil {
            // The hand-painted veins meet off-center. Align the stalk with that painted navel.
            let x = radius * DSTheme.InkPond.leafNavelX, z = radius * DSTheme.InkPond.leafNavelZ
            let offset = leaf.convertVector(SCNVector3(Float(x), Self.leafHeight(radius: radius, x: x, z: z), Float(z)), to: crown)
            leaf.position = SCNVector3(-offset.x, -offset.y, -offset.z)
        }
        let material = SCNMaterial()
        material.lightingModel = .blinn
        material.diffuse.contents = DSTheme.InkPond.dew
        material.specular.contents = UIColor.white
        material.shininess = 80
        material.transparency = 0.65
        material.writesToDepthBuffer = false
        let sphere = SCNSphere(radius: 0.038)
        sphere.segmentCount = 12
        sphere.materials = [material]
        for index in 0..<7 {
            let angle = CGFloat(index) * 2.399
            let r = radius * (0.24 + CGFloat(index % 3) * 0.20)
            let x = cos(angle) * r, z = sin(angle) * r
            let drop = SCNNode(geometry: sphere)
            drop.name = "leafDroplet"
            let scale = Float(0.48 + Double(index % 4) * 0.19)
            drop.scale = SCNVector3(scale, scale * 0.75, scale)
            drop.position = SCNVector3(Float(x), Self.leafHeight(radius: radius, x: x, z: z) + 0.025 * scale, Float(z))
            leaf.addChildNode(drop)
            let glintGeometry = SCNSphere(radius: 0.008)
            glintGeometry.segmentCount = 6
            let glint = SCNNode(geometry: glintGeometry)
            glint.geometry?.firstMaterial?.diffuse.contents = UIColor.white.withAlphaComponent(0.85)
            glint.geometry?.firstMaterial?.lightingModel = .constant
            glint.position = SCNVector3(-0.011, 0.025, 0.008)
            drop.addChildNode(glint)
        }
        let hinge = SCNNode()
        let windRig = SCNNode()
        leaf.removeFromParentNode(); hinge.addChildNode(leaf)
        windRig.addChildNode(hinge); crown.addChildNode(windRig)
        leafWindRigs.append(windRig)
        let phase = Float(leafWindRigs.count) * 1.1
        hinge.runAction(.repeatForever(.customAction(duration: 7) { node, elapsed in
            let t = Float(elapsed) * .pi * 2 / 7
            node.eulerAngles = SCNVector3(sin(t + phase) * 0.024, 0, sin(t + phase + 0.8) * 0.020)
        }), forKey: "leafBreathe")
        return crown
    }

    private nonisolated static func leafHeight(radius: CGFloat, x: CGFloat, z: CGFloat) -> Float {
        let fraction = min(sqrt(x * x + z * z) / radius, 1)
        let angle = atan2(z, x)
        return Float(-0.035 * (1 - fraction * fraction)
                     + sin(angle * 6) * 0.025 * pow(fraction, 2.5)
                     + cos(angle * 9) * 0.015 * pow(fraction, 3))
    }

    private func makeSegment(from a: SCNVector3, to b: SCNVector3, radius: CGFloat, material: SCNMaterial) -> SCNNode {
        let delta = SIMD3<Float>(b.x - a.x, b.y - a.y, b.z - a.z)
        let length = simd_length(delta)
        let geometry = SCNCylinder(radius: radius, height: CGFloat(length))
        geometry.radialSegmentCount = 7
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.position = SCNVector3((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2)
        if length > 0.0001 { node.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: delta / length) }
        return node
    }

    // SCNShadable's documented view-space surface position is converted to the actual water plane.
    private static let wetSurfaceShader = """
    #pragma transparent
    #pragma body
    float3 world = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
    float wet = 1.0 - smoothstep(-0.035, 0.025, world.y);
    float depth = clamp(-world.y * 0.7, 0.0, 0.45);
    float3 washedInk = _surface.diffuse.rgb * 0.64 + float3(0.10, 0.17, 0.15);
    _surface.diffuse.rgb = mix(_surface.diffuse.rgb, washedInk, wet);
    _surface.diffuse.a *= 1.0 - wet * (0.10 + depth);
    float edge = 1.0 - smoothstep(0.0, 0.018, abs(world.y));
    _surface.specular.rgb = mix(_surface.specular.rgb, float3(0.24), edge * 0.7);
    """

    // 构建曲面泼墨荷叶几何体
    private func createInkLotusLeafGeometry(radius: CGFloat) -> SCNGeometry {
        if let image = PondPaintings.image(named: "PondLotusLeafV3") { return makePaintedLeafGeometry(radius: radius, image: image) }
        let rings = 8
        let spokes = 36
        
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var uvs: [CGPoint] = []
        var indices: [Int32] = []
        
        vertices.append(SCNVector3(0, -0.035, 0))
        normals.append(SCNVector3(0, 1, 0))
        uvs.append(CGPoint(x: 0.5, y: 0.5))
        
        for r in 1...rings {
            let rFrac = CGFloat(r) / CGFloat(rings)
            let currentRadius = radius * rFrac
            
            for s in 0..<spokes {
                let angle = (CGFloat(s) / CGFloat(spokes)) * CGFloat.pi * 2.0
                let depth = CGFloat(Self.leafHeight(radius: radius, x: cos(angle) * currentRadius, z: sin(angle) * currentRadius))
                
                let x = cos(angle) * currentRadius
                let z = sin(angle) * currentRadius
                
                vertices.append(SCNVector3(Float(x), Float(depth), Float(z)))
                let nx = -Float(x / radius * 0.2)
                let nz = -Float(z / radius * 0.2)
                normals.append(SCNVector3(nx, 1.0, nz))
                
                let u = 0.5 + 0.5 * (x / radius)
                let v = 0.5 + 0.5 * (z / radius)
                uvs.append(CGPoint(x: u, y: v))
            }
        }
        
        for s in 0..<spokes {
            let nextS = (s + 1) % spokes
            indices.append(0)
            indices.append(Int32(1 + s))
            indices.append(Int32(1 + nextS))
        }
        
        for r in 1..<rings {
            let innerBase = 1 + (r - 1) * spokes
            let outerBase = 1 + r * spokes
            for s in 0..<spokes {
                let nextS = (s + 1) % spokes
                let i0 = Int32(innerBase + s)
                let i1 = Int32(innerBase + nextS)
                let i2 = Int32(outerBase + s)
                let i3 = Int32(outerBase + nextS)
                
                indices.append(i0)
                indices.append(i2)
                indices.append(i1)
                
                indices.append(i1)
                indices.append(i2)
                indices.append(i3)
            }
        }
        
        let vertexSource = SCNGeometrySource(vertices: vertices)
        let normalSource = SCNGeometrySource(normals: normals)
        let uvSource = SCNGeometrySource(textureCoordinates: uvs)
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        
        let geo = SCNGeometry(sources: [vertexSource, normalSource, uvSource], elements: [element])
        
        let mat = SCNMaterial()
        mat.diffuse.contents = LotusProceduralTextures.makeInkLotusLeafTexture()
        mat.lightingModel = .lambert
        mat.shaderModifiers = [.surface: Self.wetSurfaceShader]
        mat.roughness.contents = 0.9
        mat.specular.contents = UIColor(white: 0.35, alpha: 0.25)
        mat.isDoubleSided = true
        geo.materials = [mat]
        
        return geo
    }
    
    private enum LotusBloomStage {
        case fullBloom
        case halfBloom
        case bud
    }
    
    // 构建工笔淡彩多层荷花模型 (倒圆台青绿莲蓬 + 36 根藤黄花蕊 + 4 层勺形内凹工笔花瓣)
    private func createInkLotusFlowerNode(bloomStage: LotusBloomStage) -> SCNNode {
        if let image = PondPaintings.image(named: "PondLotusBloomV3") { return createPaintedLotus(image: image, stage: bloomStage) }
        let parentNode = SCNNode()
        
        // 水墨莲蓬
        let receptacleGeo = SCNCylinder(radius: 0.15, height: 0.13)
        let topMat = SCNMaterial()
        topMat.diffuse.contents = LotusProceduralTextures.makeInkReceptacleTexture()
        let sideMat = SCNMaterial()
        sideMat.diffuse.contents = UIColor(red: 0.55, green: 0.62, blue: 0.32, alpha: 1.0)
        receptacleGeo.materials = [sideMat, topMat, sideMat]
        let receptacleNode = SCNNode(geometry: receptacleGeo)
        receptacleNode.position = SCNVector3(0, 0.07, 0)
        parentNode.addChildNode(receptacleNode)
        
        // 36 根藤黄花蕊与焦墨尖花粉囊
        let stamenCount = 36
        let stamenMat = SCNMaterial()
        stamenMat.diffuse.contents = UIColor(red: 0.95, green: 0.85, blue: 0.20, alpha: 1.0)
        stamenMat.specular.contents = UIColor.white
        
        for i in 0..<stamenCount {
            let angle = (CGFloat(i) / CGFloat(stamenCount)) * CGFloat.pi * 2.0
            let r: CGFloat = 0.15
            let filamentGeo = SCNCylinder(radius: 0.007, height: 0.14)
            filamentGeo.materials = [stamenMat]
            let filamentNode = SCNNode(geometry: filamentGeo)
            filamentNode.position = SCNVector3(cos(angle) * r, 0.11, sin(angle) * r)
            filamentNode.eulerAngles = SCNVector3(cos(angle) * 0.25, 0, -sin(angle) * 0.25)
            
            let antherGeo = SCNSphere(radius: 0.012)
            antherGeo.materials = [stamenMat]
            let antherNode = SCNNode(geometry: antherGeo)
            antherNode.position = SCNVector3(0, 0, 0.07)
            filamentNode.addChildNode(antherNode)
            
            parentNode.addChildNode(filamentNode)
        }
        
        switch bloomStage {
        case .fullBloom:
            addPetalLayer(to: parentNode, count: 5, length: 0.38, width: 0.18, tilt: 0.35, yOffset: 0.10)
            addPetalLayer(to: parentNode, count: 7, length: 0.48, width: 0.22, tilt: 0.65, yOffset: 0.08)
            addPetalLayer(to: parentNode, count: 9, length: 0.58, width: 0.26, tilt: 1.05, yOffset: 0.05)
            addPetalLayer(to: parentNode, count: 10, length: 0.66, width: 0.28, tilt: 1.35, yOffset: 0.02)
            
        case .halfBloom:
            addPetalLayer(to: parentNode, count: 5, length: 0.36, width: 0.16, tilt: 0.25, yOffset: 0.10)
            addPetalLayer(to: parentNode, count: 7, length: 0.44, width: 0.20, tilt: 0.45, yOffset: 0.08)
            addPetalLayer(to: parentNode, count: 8, length: 0.52, width: 0.24, tilt: 0.68, yOffset: 0.05)
            
        case .bud:
            addPetalLayer(to: parentNode, count: 5, length: 0.42, width: 0.18, tilt: 0.18, yOffset: 0.08)
            addPetalLayer(to: parentNode, count: 6, length: 0.50, width: 0.22, tilt: 0.28, yOffset: 0.05)
        }
        
        // The highest petal tip supplies a real contact point instead of a guessed world height.
        if bloomStage != .bud {
            let contact = SCNNode()
            var highest = SCNVector3(0, 0.14, 0)
            for petal in parentNode.childNodes where petal.name == "lotusPetal" {
                let length = petal.boundingBox.max.y
                let t: Float = 0.96
                let tip = petal.convertPosition(SCNVector3(0, length * t, -0.045 * sin(t * .pi)), to: parentNode)
                if tip.y > highest.y { highest = tip }
            }
            contact.position = highest
            parentNode.addChildNode(contact)
            perchAnchors.append(contact)
        }

        return parentNode
    }
    
    private func addPetalLayer(to parent: SCNNode, count: Int, length: CGFloat, width: CGFloat, tilt: CGFloat, yOffset: CGFloat) {
        let petalGeo = createInkPetalGeometry(length: length, width: width)
        let phaseOffset = CGFloat.random(in: 0...0.5)
        
        for i in 0..<count {
            let angle = (CGFloat(i) / CGFloat(count)) * CGFloat.pi * 2.0 + phaseOffset
            let petalNode = SCNNode(geometry: petalGeo)
            petalNode.name = "lotusPetal"
            let px = Float(cos(angle) * 0.11)
            let py = Float(yOffset)
            let pz = Float(sin(angle) * 0.11)
            petalNode.position = SCNVector3(px, py, pz)
            
            let rx = Float(cos(angle)) * Float(tilt)
            let ry = Float(-angle + CGFloat.pi / 2.0)
            let rz = Float(-sin(angle)) * Float(tilt)
            petalNode.eulerAngles = SCNVector3(rx, ry, rz)
            parent.addChildNode(petalNode)
        }
    }
    
    private func createInkPetalGeometry(length: CGFloat, width: CGFloat) -> SCNGeometry {
        let vSteps = 10
        let uSteps = 6
        
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var uvs: [CGPoint] = []
        var indices: [Int32] = []
        
        for v in 0...vSteps {
            let t = CGFloat(v) / CGFloat(vSteps)
            let currentWidth = width * sin(t * CGFloat.pi * 0.9) * 1.15
            let y = length * t + 0.05 * (t - pow(t, 3.0))
            
            for u in 0...uSteps {
                let s = (CGFloat(u) / CGFloat(uSteps)) * 2.0 - 1.0
                let x = s * (currentWidth * 0.5)
                let cup = -0.045 * sin(t * CGFloat.pi) * (1.0 - s * s)
                
                vertices.append(SCNVector3(Float(x), Float(y), Float(cup)))
                normals.append(SCNVector3(0, 0.3, 1.0))
                uvs.append(CGPoint(x: (s + 1.0) * 0.5, y: t))
            }
        }
        
        let rowStride = uSteps + 1
        for v in 0..<vSteps {
            for u in 0..<uSteps {
                let i0 = Int32(v * rowStride + u)
                let i1 = Int32(v * rowStride + (u + 1))
                let i2 = Int32((v + 1) * rowStride + u)
                let i3 = Int32((v + 1) * rowStride + (u + 1))
                
                indices.append(i0)
                indices.append(i2)
                indices.append(i1)
                
                indices.append(i1)
                indices.append(i2)
                indices.append(i3)
            }
        }
        
        let vertexSource = SCNGeometrySource(vertices: vertices)
        let normalSource = SCNGeometrySource(normals: normals)
        let uvSource = SCNGeometrySource(textureCoordinates: uvs)
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        
        let geo = SCNGeometry(sources: [vertexSource, normalSource, uvSource], elements: [element])
        
        let mat = SCNMaterial()
        mat.diffuse.contents = LotusProceduralTextures.makeInkPetalTexture()
        mat.lightingModel = .lambert
        mat.roughness.contents = 0.90
        mat.specular.contents = DSTheme.InkPond.softHighlight
        mat.isDoubleSided = true
        geo.materials = [mat]
        
        return geo
    }
    
    // MARK: - 东方灵动水墨金鱼群落 (齐白石笔意：圆润水墨龙睛 + 鸿运丹顶 + 飘逸双叶大蝶尾凤翅 + 多次谐波摆动)
    // POND-WAVES-V5: Derive contacts from the actual bent stem, including current wind transforms.
    private func stemWaterContact(_ index: Int) -> SCNVector3? {
        guard stemPaths.indices.contains(index) else { return nil }
        let stem = stemPaths[index]
        for pair in zip(stem.points, stem.points.dropFirst()) {
            let a = stem.rig.presentation.convertPosition(pair.0, to: scene.rootNode)
            let b = stem.rig.presentation.convertPosition(pair.1, to: scene.rootNode)
            guard (a.y <= 0 && b.y >= 0) || (a.y >= 0 && b.y <= 0), abs(b.y - a.y) > 0.0001 else { continue }
            let t = -a.y / (b.y - a.y)
            return SCNVector3(a.x + (b.x - a.x) * t, 0, a.z + (b.z - a.z) * t)
        }
        return nil
    }

    private func refreshWaveObstacles() {
        waveField.setStems(stemPaths.indices.compactMap { stemWaterContact($0) })
    }

    private func installWaveSurface() {
        waveField.setPigment(DSTheme.InkPond.rippleDayPigment)
        let geometry = SCNPlane(width: 14, height: 12)
        let material = makeInkRippleMaterial()
        // A single shared field replaces independently scaled ring sprites.
        material.diffuse.contents = UIColor.clear
        material.diffuse.magnificationFilter = .linear
        material.diffuse.minificationFilter = .linear
        material.diffuse.mipFilter = .none
        material.diffuse.wrapS = .clamp
        material.diffuse.wrapT = .clamp
        geometry.materials = [material]
        waveNode = SCNNode(geometry: geometry)
        waveNode.position.y = 0.014
        waveNode.eulerAngles.x = -Float.pi / 2
        waveNode.renderingOrder = 35
        scene.rootNode.addChildNode(waveNode)
        let field = waveField
        waveNode.runAction(.repeatForever(.customAction(duration: 3600) { node, elapsed in
            if let texture = field.texture(at: Double(elapsed)) { node.geometry?.firstMaterial?.diffuse.contents = texture }
        }), forKey: "waterWaveField")
        refreshWaveObstacles()
    }

    private func emitStemWave(_ index: Int, strength: Float) {
        guard isActive, let contact = stemWaterContact(index) else { return }
        refreshWaveObstacles()
        waveField.disturb(at: contact, strength: strength, radius: 0.14)
    }

    private func emitFishTailWave(_ tail: SCNVector3) {
        guard isActive else { return }
        // A submerged tail makes a weaker surface disturbance than a stem crossing the surface.
        let attenuation = exp(-max(0, -tail.y) * 1.2)
        refreshWaveObstacles()
        waveField.disturb(at: SCNVector3(tail.x, 0, tail.z), strength: DSTheme.InkPond.fishTailWaveStrength * attenuation, radius: 0.10)
    }

    // Find an opaque point on the actual longest tail lobe, not the transparent gap between lobes.
    private func paintedTailPoint(image: UIImage, width: Float) -> SCNVector3 {
        guard let source = image.cgImage else { return SCNVector3(width * 0.5, 0, 0) }
        let w = source.width, h = source.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { data -> Bool in
            guard let context = CGContext(data: data.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return SCNVector3(width * 0.5, 0, 0) }
        for x in stride(from: w - 1, through: w * 2 / 3, by: -1) {
            var start = 0, longestStart = 0, longest = 0, run = 0
            for y in 0..<h {
                if pixels[(y * w + x) * 4 + 3] > 96 {
                    if run == 0 { start = y }
                    run += 1
                    if run > longest { longest = run; longestStart = start }
                } else { run = 0 }
            }
            if longest >= 3 {
                let u = (Float(x) + 0.5) / Float(w)
                let v = (Float(longestStart) + Float(longest) * 0.5) / Float(h)
                return SCNVector3((u - 0.40) * width, (0.5 - v) * width * Float(h) / Float(w), 0)
            }
        }
        return SCNVector3(width * 0.5, 0, 0)
    }

    // INK-ANIMALS-V4: Use a subdivided painting so fin/wing motion deforms the ink itself.
    private func makeAnimalPainting(image: UIImage, width: Float, fish: Bool) -> SCNNode {
        let columns = fish ? 56 : 28, rows = fish ? 36 : 20
        let height = width * Float(image.size.height / image.size.width)
        var vertices: [SCNVector3] = [], normals: [SCNVector3] = []
        var uv: [CGPoint] = [], indices: [Int32] = []
        // POND-V7: Two inflated surfaces give the head/belly actual volume at oblique angles.
        // The tail and fins retain a thin, flexible silhouette from the reference painting.
        for side in 0..<(fish ? 2 : 1) {
            let sign: Float = side == 0 ? 1 : -1
            let base = Int32(vertices.count)
            for row in 0...rows {
                for column in 0...columns {
                    let u = Float(column) / Float(columns), v = Float(row) / Float(rows)
                    if fish {
                        let x = (u - 0.25) / 0.22, y = (v - 0.49) / 0.20
                        let envelope = max(0, 1 - x * x - y * y)
                        let thickness = DSTheme.InkPond.fishBodyThickness * width
                        let z = thickness * sqrt(envelope) + width * 0.001
                        vertices.append(SCNVector3((u - 0.40) * width, (0.5 - v) * height, sign * z))
                        let normal = simd_normalize(SIMD3<Float>(x * thickness / (0.22 * width),
                            -y * thickness / (0.20 * height), sign * max(sqrt(envelope), 0.03)))
                        normals.append(SCNVector3(normal.x, normal.y, normal.z))
                    } else {
                        vertices.append(SCNVector3((u - 0.5) * width, 0, (0.5 - v) * height))
                        normals.append(SCNVector3(0, 1, 0))
                    }
                    uv.append(CGPoint(x: CGFloat(u), y: CGFloat(v)))
                }
            }
            for row in 0..<rows {
                for column in 0..<columns {
                    let a = base + Int32(row * (columns + 1) + column), b = a + Int32(columns + 1)
                    indices += side == 0 ? [a, b, a + 1, a + 1, b, b + 1]
                        : [a, a + 1, b, a + 1, b + 1, b]
                }
            }
        }
        let geometry = SCNGeometry(sources: [.init(vertices: vertices), .init(normals: normals), .init(textureCoordinates: uv)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let material = makePaintedMaterial(image)
        material.writesToDepthBuffer = fish
        material.isDoubleSided = !fish
        var modifiers: [SCNShaderModifierEntryPoint: String] = [.fragment: Self.paintAlphaClip]
        if fish {
            modifiers[.geometry] = """
            #pragma arguments
            float swimPhase;
            float swimEffort;
            float turnBend;
            #pragma body
            float sourceX = _geometry.position.x;
            float tail = smoothstep(0.025, 0.46, sourceX);
            float curvature = turnBend * 2.1;
            if (abs(curvature) > 0.0001) {
                _geometry.position.x = sin(curvature * sourceX) / curvature;
                _geometry.position.z += (1.0 - cos(curvature * sourceX)) / curvature;
            }
            _geometry.position.y += turnBend * sourceX * sourceX * 0.68;
            float spineAngle = curvature * sourceX;
            float3 originalNormal = _geometry.normal;
            _geometry.normal.x = cos(spineAngle) * originalNormal.x - sin(spineAngle) * originalNormal.z;
            _geometry.normal.z = sin(spineAngle) * originalNormal.x + cos(spineAngle) * originalNormal.z;
            float flutter = sin(swimPhase + sourceX * 4.2);
            float effort = min(swimEffort + abs(turnBend) * 0.35, 1.0);
            _geometry.position.y += flutter * tail * tail * (0.045 + effort * 0.065);
            _geometry.position.z += cos(swimPhase - tail * 1.5) * tail * 0.009;
            """
        } else {
            modifiers[.geometry] = """
            #pragma arguments
            float wingPhase;
            float wingAmplitude;
            #pragma body
            float wing = smoothstep(0.04, 0.21, abs(_geometry.position.x));
            float side = _geometry.position.x < 0.0 ? -1.0 : 1.0;
            _geometry.position.y += sin(wingPhase + side * 0.35) * wing * wingAmplitude;
            """
        }
        if fish {
            modifiers[.surface] = """
            #pragma body
            // Restrained matte shading preserves the ink pigment while revealing rounded sides.
            float rounding = abs(normalize(_surface.normal).z);
            _surface.diffuse.rgb *= 0.78 + 0.22 * rounding;
            """
        }
        material.shaderModifiers = modifiers
        if fish {
            material.setValue(NSNumber(value: Float(0)), forKey: "swimPhase")
            material.setValue(NSNumber(value: Float(0.5)), forKey: "swimEffort")
            material.setValue(NSNumber(value: Float(0)), forKey: "turnBend")
        } else {
            material.setValue(NSNumber(value: Float(0)), forKey: "wingPhase")
            material.setValue(NSNumber(value: Float(0.04)), forKey: "wingAmplitude")
        }
        geometry.materials = [material]
        let painting = SCNNode(geometry: geometry)
        painting.name = fish ? "paintedFish" : "paintedDragonfly"
        painting.renderingOrder = fish ? 5 : 40
        return painting
    }

    private func createPaintedGoldfish(style: LotusProceduralTextures.InkGoldfishStyle) -> SCNNode? {
        let name: String
        switch style {
        case .pureBlackSumi: name = "PondFishBlackV4"
        case .goldenOchre: name = "PondFishGoldV4"
        case .pearlWhite: name = "PondFishWhiteV4"
        case .calicoInk: name = "PondFishCalicoV4"
        case .cinnabarCrown, .carmineRouge: name = "PondFishRedV4"
        }
        guard let image = PondPaintings.image(named: name) ?? PondPaintings.image(named: "PondFishRedV4") else { return nil }
        let fish = SCNNode()
        let width = Float(DSTheme.InkPond.paintedFishWidth)
        let rig = SCNNode()
        let facing = SCNBillboardConstraint(); facing.freeAxes = .all
        rig.constraints = [facing]
        rig.addChildNode(makeAnimalPainting(image: image, width: width, fish: true))
        fish.addChildNode(rig)
        paintedFishTails[ObjectIdentifier(fish)] = paintedTailPoint(image: image, width: width)
        return fish
    }

    private func buildPaintedDragonfly(image: UIImage) {
        dragonflyNode = SCNNode()
        dragonflyNode.addChildNode(makeAnimalPainting(image: image, width: Float(DSTheme.InkPond.paintedDragonflyWidth), fish: false))
        // Discreet physical contact legs support the painting when it perches on the flower.
        let ink = SCNMaterial()
        ink.lightingModel = .constant
        ink.diffuse.contents = DSTheme.InkPond.ink
        for side in [-1.0, 1.0] as [Float] {
            for z in [0.03, 0.08, 0.13] as [Float] {
                let knee = SCNVector3(side * 0.055, -0.045, z + 0.015)
                dragonflyNode.addChildNode(makeSegment(from: SCNVector3(side * 0.025, -0.006, z), to: knee, radius: 0.0025, material: ink))
                dragonflyNode.addChildNode(makeSegment(from: knee, to: SCNVector3(side * 0.045, -0.085, z - 0.008), radius: 0.002, material: ink))
            }
        }
        dragonflyNode.position = SCNVector3(0, 2.1, 0)
        scene.rootNode.addChildNode(dragonflyNode)
        setWingFlappingSpeed(fast: true)
    }

    private func makeInkRippleMaterial() -> SCNMaterial {
        if let inkRippleMaterial { return inkRippleMaterial }
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor.clear
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        material.blendMode = .alpha
        material.transparencyMode = .aOne
        // The wave texture already contains day/night pigment and alpha.
        material.shaderModifiers = [.fragment: Self.paintAlphaClip]
        inkRippleMaterial = material
        return material
    }

    // INK-POND-V2: Rounded bodies, small lateral eyes, a narrow peduncle and split fan tails.
    private func buildSwimmingInkGoldfish() {
        let styles: [LotusProceduralTextures.InkGoldfishStyle] = [.pureBlackSumi, .goldenOchre, .pearlWhite, .calicoInk, .cinnabarCrown]
        for (index, style) in styles.enumerated() {
            let fish = createInkGoldfishNode(style: style, isCinnabarFin: style == .calicoInk || style == .cinnabarCrown)
            let pose = Self.fishPosition(phase: 0, index: index)
            fish.position = pose
            scene.rootNode.addChildNode(fish)
            goldfishList.append(fish)
            animateInkGoldfishSwimming(fishNode: fish, index: index)
        }
    }

    private func createInkGoldfishNode(style: LotusProceduralTextures.InkGoldfishStyle, isCinnabarFin: Bool) -> SCNNode {
        if let painting = createPaintedGoldfish(style: style) { return painting }
        let fish = SCNNode()
        let bodyMaterial = SCNMaterial()
        bodyMaterial.lightingModel = .lambert
        bodyMaterial.diffuse.contents = LotusProceduralTextures.makeInkGoldfishBodyTexture(style: style)
        bodyMaterial.specular.contents = DSTheme.InkPond.softHighlight
        let body = SCNNode(geometry: makeFishBodyGeometry())
        body.geometry?.materials = [bodyMaterial]
        body.name = "fishBody"
        fish.addChildNode(body)
        let ink = SCNMaterial()
        ink.diffuse.contents = DSTheme.InkPond.ink
        ink.lightingModel = .lambert
        for side in [-1.0, 1.0] as [Float] {
            let eye = SCNNode(geometry: SCNSphere(radius: 0.022))
            eye.geometry?.materials = [ink]
            eye.position = SCNVector3(side * 0.115, 0.051, 0.225)
            fish.addChildNode(eye)
            let glint = SCNNode(geometry: SCNSphere(radius: 0.005))
            glint.geometry?.firstMaterial?.diffuse.contents = DSTheme.InkPond.pearl
            glint.position = SCNVector3(side * 0.013, 0.009, 0.010)
            eye.addChildNode(glint)
        }
        let mouth = SCNNode(geometry: SCNTorus(ringRadius: 0.024, pipeRadius: 0.005))
        mouth.geometry?.materials = [ink]
        mouth.position = SCNVector3(0, -0.012, 0.325)
        mouth.eulerAngles.x = .pi / 2
        fish.addChildNode(mouth)
        let finMaterial = SCNMaterial()
        finMaterial.diffuse.contents = LotusProceduralTextures.makeInkGoldfishFinTexture(isCinnabar: isCinnabarFin, style: style)
        finMaterial.isDoubleSided = true
        finMaterial.lightingModel = .lambert
        finMaterial.transparency = 0.90
        finMaterial.writesToDepthBuffer = false
        finMaterial.shaderModifiers = [.geometry: """
        #pragma body
        float distanceFromRoot = clamp(-_geometry.position.z / 0.45, 0.0, 1.0);
        _geometry.position.y += sin(scn_frame.time * 5.0 + distanceFromRoot * 5.5) * 0.018 * distanceFromRoot * distanceFromRoot;
        """]
        let tail = SCNNode()
        tail.name = "tailPeduncle"
        tail.position = SCNVector3(0, 0, -0.25)
        fish.addChildNode(tail)
        for side in [-1.0, 1.0] as [Float] {
            let lobe = SCNNode(geometry: makeFishFin(length: 0.43, width: 0.31, side: side))
            lobe.geometry?.materials = [finMaterial]
            lobe.name = side < 0 ? "leftTailFin" : "rightTailFin"
            tail.addChildNode(lobe)
            let pectoral = SCNNode(geometry: makeFishFin(length: 0.18, width: 0.14, side: side))
            pectoral.geometry?.materials = [finMaterial]
            pectoral.name = side < 0 ? "pecFin_left" : "pecFin_right"
            pectoral.position = SCNVector3(side * 0.13, -0.065, 0.11)
            fish.addChildNode(pectoral)
        }
        let dorsal = SCNNode(geometry: makeFishFin(length: 0.27, width: 0.13, side: 1, vertical: true))
        dorsal.geometry?.materials = [finMaterial]
        dorsal.position = SCNVector3(0, 0.10, 0.10)
        fish.addChildNode(dorsal)
        return fish
    }

    private func makeFishBodyGeometry() -> SCNGeometry {
        let profile: [(Float, Float)] = [(-0.28, 0.025), (-0.22, 0.065), (-0.12, 0.14), (0.02, 0.175), (0.15, 0.16), (0.25, 0.10), (0.32, 0.028)]
        let spokes = 24
        var positions: [SCNVector3] = [], normals: [SCNVector3] = []
        var uv: [CGPoint] = [], indices: [Int32] = []
        for (index, ring) in profile.enumerated() {
            for spoke in 0...spokes {
                let a = Float(spoke) / Float(spokes) * .pi * 2
                positions.append(SCNVector3(cos(a) * ring.1, sin(a) * ring.1 * 0.78, ring.0))
                let previous = profile[max(0, index - 1)], next = profile[min(profile.count - 1, index + 1)]
                let slope = (next.1 - previous.1) / max(next.0 - previous.0, 0.001)
                let normal = simd_normalize(SIMD3<Float>(cos(a), sin(a) / 0.78, -slope))
                normals.append(SCNVector3(normal.x, normal.y, normal.z))
                uv.append(CGPoint(x: CGFloat(spoke) / CGFloat(spokes), y: CGFloat(index) / CGFloat(profile.count - 1)))
            }
        }
        for ring in 0..<(profile.count - 1) {
            for spoke in 0..<spokes {
                let a = Int32(ring * (spokes + 1) + spoke), b = a + Int32(spokes + 1)
                indices += [a, a + 1, b, a + 1, b + 1, b]
            }
        }
        // Small end caps prevent the mouth and tail root from exposing a hollow tube.
        for (ring, reverse) in [(0, true), (profile.count - 1, false)] {
            let center = Int32(positions.count)
            positions.append(SCNVector3(0, 0, profile[ring].0))
            normals.append(SCNVector3(0, 0, reverse ? -1 : 1)); uv.append(CGPoint(x: 0.5, y: 0.5))
            for spoke in 0..<spokes {
                let a = Int32(ring * (spokes + 1) + spoke)
                indices += reverse ? [center, a + 1, a] : [center, a, a + 1]
            }
        }
        return SCNGeometry(sources: [.init(vertices: positions), .init(normals: normals), .init(textureCoordinates: uv)],
                           elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
    }

    private func makeFishFin(length: Float, width: Float, side: Float, vertical: Bool = false) -> SCNGeometry {
        let rows = 12, columns = 10
        var positions: [SCNVector3] = [], normals: [SCNVector3] = []
        var uv: [CGPoint] = [], indices: [Int32] = []
        for row in 0...rows {
            let t = Float(row) / Float(rows)
            for column in 0...columns {
                let s = Float(column) / Float(columns)
                let spread = width * sin(t * .pi * 0.73) * s
                let z = -length * t * (0.78 + 0.22 * sin(s * .pi))
                positions.append(vertical ? SCNVector3(0, spread, z) : SCNVector3(side * spread, sin(s * .pi) * t * 0.018, z))
                normals.append(vertical ? SCNVector3(1, 0, 0) : SCNVector3(0, 1, 0))
                uv.append(CGPoint(x: CGFloat(t), y: CGFloat(s)))
            }
        }
        for row in 0..<rows {
            for column in 0..<columns {
                let a = Int32(row * (columns + 1) + column), b = a + Int32(columns + 1)
                indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        return SCNGeometry(sources: [.init(vertices: positions), .init(normals: normals), .init(textureCoordinates: uv)],
                           elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
    }

    private nonisolated static func fishPosition(phase: Float, index: Int) -> SCNVector3 {
        let direction: Float = index.isMultiple(of: 2) ? 1 : -1
        let angle = direction * (phase + sin(phase * 2) * 0.11) + Float(index) * 1.23
        let radius = 1.35 + Float(index) * 0.45
        return SCNVector3(cos(angle) * radius + sin(angle * 2) * 0.22,
                          -0.48 - Float(index % 3) * 0.12 + sin(phase * 2 + Float(index)) * 0.045,
                          sin(angle) * radius * 0.78 + cos(angle * 3) * 0.14)
    }

    private func animateInkGoldfishSwimming(fishNode: SCNNode, index: Int) {
        let duration = 25.0 + Double(index) * 4
        let painting = fishNode.childNode(withName: "paintedFish", recursively: true)
        let paintedMaterial = painting?.geometry?.firstMaterial
        let tailRest = paintedFishTails[ObjectIdentifier(fishNode)] ?? SCNVector3(0.6, 0, 0)
        let turnDuration = DSTheme.InkPond.fishTurnDuration
        let turn = PondFishTurnState(duration: turnDuration)
        let camera = cameraNode.simdWorldTransform
        let rightAxis = simd_normalize(SIMD3<Float>(camera.columns.0.x, camera.columns.0.y, camera.columns.0.z))
        let upAxis = simd_normalize(SIMD3<Float>(camera.columns.1.x, camera.columns.1.y, camera.columns.1.z))
        let root = scene.rootNode
        let tail = fishNode.childNode(withName: "tailPeduncle", recursively: true)
        let left = tail?.childNode(withName: "leftTailFin", recursively: false)
        let right = tail?.childNode(withName: "rightTailFin", recursively: false)
        let pecLeft = fishNode.childNode(withName: "pecFin_left", recursively: false)
        let pecRight = fishNode.childNode(withName: "pecFin_right", recursively: false)
        let action = SCNAction.customAction(duration: duration) { [weak self] fish, elapsed in
            let phase = Float(Double(elapsed) / duration) * .pi * 2
            let p = Self.fishPosition(phase: phase, index: index)
            let before = Self.fishPosition(phase: phase - 0.004, index: index)
            let after = Self.fishPosition(phase: phase + 0.004, index: index)
            let velocity = SIMD3<Float>(after.x - before.x, after.y - before.y, after.z - before.z)
            let horizontal = max(sqrt(velocity.x * velocity.x + velocity.z * velocity.z), 0.0001)
            let stroke = phase * Float(42 + index * 6) + Float(index)
            let effort = 0.45 + 0.55 * pow(max(0, sin(phase * 3 + Float(index))), 2)
            fish.position = p
            if let painting {
                // Anticipate the path reversal; turn the head while the spine and long tail follow.
                fish.eulerAngles = SCNVector3Zero
                let vx = simd_dot(velocity, rightAxis), vy = simd_dot(velocity, upAxis)
                let ahead = phase + Float(turnDuration * 0.5 / duration) * .pi * 2
                let futureBefore = Self.fishPosition(phase: ahead - 0.004, index: index)
                let futureAfter = Self.fishPosition(phase: ahead + 0.004, index: index)
                let futureVelocity = SIMD3<Float>(futureAfter.x - futureBefore.x,
                    futureAfter.y - futureBefore.y, futureAfter.z - futureBefore.z)
                let facing = turn.advance(elapsed: Double(elapsed), horizontal: vx / horizontal,
                    anticipatedHorizontal: simd_dot(futureVelocity, rightAxis) / max(simd_length(futureVelocity), 0.0001),
                    turnDirection: vy)
                painting.scale = SCNVector3(1, 1, 1)
                painting.eulerAngles.y = facing.yaw
                let pitch = min(max(atan2(vy, max(abs(vx), 0.0001)), -0.48), 0.48)
                painting.eulerAngles.z = -pitch * cos(facing.yaw)
                paintedMaterial?.setValue(NSNumber(value: facing.bend), forKey: "turnBend")
                if facing.finished {
                    let t = min(max((tailRest.x - 0.025) / 0.435, 0), 1)
                    let weight = t * t * (3 - 2 * t)
                    let displaced = SCNVector3(tailRest.x,
                        tailRest.y + sin(stroke + tailRest.x * 4.2) * weight * weight * (0.045 + effort * 0.065),
                        cos(stroke - weight * 1.5) * weight * 0.009)
                    let point = painting.presentation.convertPosition(displaced, to: root)
                    Task { @MainActor [weak self] in self?.emitFishTailWave(point) }
                }
            } else {
                fish.eulerAngles = SCNVector3(-atan2(velocity.y, horizontal), atan2(velocity.x, velocity.z), 0)
            }
            paintedMaterial?.setValue(NSNumber(value: stroke), forKey: "swimPhase")
            paintedMaterial?.setValue(NSNumber(value: effort), forKey: "swimEffort")
            tail?.eulerAngles.y = sin(stroke) * (0.13 + effort * 0.24)
            left?.eulerAngles = SCNVector3(sin(stroke - 0.65) * 0.12, sin(stroke - 0.5) * 0.13, 0)
            right?.eulerAngles = SCNVector3(-sin(stroke - 0.65) * 0.12, sin(stroke - 0.5) * 0.13, 0)
            pecLeft?.eulerAngles = SCNVector3(0, -0.20 + sin(stroke * 0.5) * 0.22, -0.12)
            pecRight?.eulerAngles = SCNVector3(0, 0.20 - sin(stroke * 0.5 + 0.3) * 0.22, 0.12)
        }
        fishNode.runAction(.repeatForever(action), forKey: "fishCruise")
    }

    // MARK: - 水墨工笔飞蜻蜓 (焦墨竹节腹、六爪、墨眼、白描双翅振翼)
    private func buildInkDragonfly() {
        if let image = PondPaintings.image(named: "PondDragonflyV4") {
            buildPaintedDragonfly(image: image)
            return
        }
        dragonflyNode = SCNNode()
        
        let headNode = SCNNode()
        headNode.position = SCNVector3(0, 0, 0.24)
        
        let eyeMat = SCNMaterial()
        eyeMat.diffuse.contents = UIColor(red: 0.12, green: 0.28, blue: 0.24, alpha: 1.0)
        eyeMat.specular.contents = UIColor.white
        eyeMat.shininess = 90.0
        
        for side in [-1.0, 1.0] as [Float] {
            let eyeGeo = SCNSphere(radius: 0.032)
            eyeGeo.materials = [eyeMat]
            let eye = SCNNode(geometry: eyeGeo)
            eye.position = SCNVector3(side * 0.026, 0.015, 0.02)
            eye.scale = SCNVector3(1.1, 1.0, 1.2)
            headNode.addChildNode(eye)
        }
        dragonflyNode.addChildNode(headNode)
        
        // 焦墨胸节
        let thoraxGeo = SCNCapsule(capRadius: 0.042, height: 0.18)
        let thoraxMat = SCNMaterial()
        thoraxMat.diffuse.contents = UIColor(red: 0.16, green: 0.24, blue: 0.20, alpha: 1.0)
        thoraxGeo.materials = [thoraxMat]
        let thoraxNode = SCNNode(geometry: thoraxGeo)
        thoraxNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        thoraxNode.position = SCNVector3(0, 0, 0.10)
        dragonflyNode.addChildNode(thoraxNode)
        
        // INK-POND-V2: Three pairs of jointed legs. Their feet end at the actual perch plane.
        let legMat = SCNMaterial()
        legMat.diffuse.contents = DSTheme.InkPond.ink
        legMat.lightingModel = .lambert
        for side in [-1.0, 1.0] as [Float] {
            for (index, z) in ([0.14, 0.09, 0.04] as [Float]).enumerated() {
                let hip = SCNVector3(side * 0.026, -0.005, z)
                let knee = SCNVector3(side * (0.052 + Float(index) * 0.007), -0.042, z + 0.022)
                let foot = SCNVector3(side * 0.072, -0.085, z - 0.012)
                dragonflyNode.addChildNode(makeSegment(from: hip, to: knee, radius: 0.003, material: legMat))
                dragonflyNode.addChildNode(makeSegment(from: knee, to: foot, radius: 0.0025, material: legMat))
            }
        }

        // 9 节渐细水墨竹节腹
        let abdomenBase = SCNNode()
        let segMat = SCNMaterial()
        segMat.diffuse.contents = UIColor(red: 0.18, green: 0.38, blue: 0.32, alpha: 1.0)
        
        let segCount = 9
        for s in 0..<segCount {
            let progress = Float(s) / Float(segCount)
            let r = 0.026 * (1.0 - progress * 0.45)
            let segGeo = SCNCylinder(radius: CGFloat(r), height: 0.055)
            segGeo.materials = [segMat]
            let segNode = SCNNode(geometry: segGeo)
            segNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            segNode.position = SCNVector3(0, 0, -Float(s) * 0.055 - 0.03)
            abdomenBase.addChildNode(segNode)
        }
        dragonflyNode.addChildNode(abdomenBase)
        
        // 蝉翼双翅 (前翅与后翅)
        let forewingMat = SCNMaterial()
        forewingMat.diffuse.contents = LotusProceduralTextures.makeInkDragonflyWingTexture(isForewing: true)
        forewingMat.specular.contents = UIColor.white
        forewingMat.shininess = 85.0
        forewingMat.isDoubleSided = true
        
        let hindwingMat = SCNMaterial()
        hindwingMat.diffuse.contents = LotusProceduralTextures.makeInkDragonflyWingTexture(isForewing: false)
        hindwingMat.specular.contents = UIColor.white
        hindwingMat.shininess = 85.0
        hindwingMat.isDoubleSided = true
        
        let lf = createShapedWingNode(width: 0.38, height: 0.10, material: forewingMat, isLeft: true)
        lf.position = SCNVector3(-0.03, 0.03, 0.14)
        dragonflyNode.addChildNode(lf)
        dragonflyForewings.append(lf)
        
        let rf = createShapedWingNode(width: 0.38, height: 0.10, material: forewingMat, isLeft: false)
        rf.position = SCNVector3(0.03, 0.03, 0.14)
        dragonflyNode.addChildNode(rf)
        dragonflyForewings.append(rf)
        
        let lh = createShapedWingNode(width: 0.34, height: 0.12, material: hindwingMat, isLeft: true)
        lh.position = SCNVector3(-0.03, 0.02, 0.06)
        dragonflyNode.addChildNode(lh)
        dragonflyHindwings.append(lh)
        
        let rh = createShapedWingNode(width: 0.34, height: 0.12, material: hindwingMat, isLeft: false)
        rh.position = SCNVector3(0.03, 0.02, 0.06)
        dragonflyNode.addChildNode(rh)
        dragonflyHindwings.append(rh)
        
        dragonflyNode.position = SCNVector3(0, 1.2, 0)
        scene.rootNode.addChildNode(dragonflyNode)
        
        setWingFlappingSpeed(fast: true)
    }
    
    private func createShapedWingNode(width: CGFloat, height: CGFloat, material: SCNMaterial, isLeft: Bool) -> SCNNode {
        // A tapered membrane rooted at the thorax, not a rectangular billboard.
        let steps = 18
        var vertices: [SCNVector3] = [], uv: [CGPoint] = [], indices: [Int32] = []
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let halfWidth = height * pow(max(0, sin(t * .pi)), 0.65) * 0.5
            let x = Float(width * t) * (isLeft ? -1 : 1)
            for side in [-1.0, 1.0] as [CGFloat] {
                vertices.append(SCNVector3(x, 0, Float(halfWidth * side - t * height * 0.18)))
                uv.append(CGPoint(x: t, y: (side + 1) / 2))
            }
        }
        for i in 0..<steps {
            let a = Int32(i * 2)
            indices += [a, a + 2, a + 1, a + 1, a + 2, a + 3]
        }
        let geometry = SCNGeometry(sources: [.init(vertices: vertices), .init(normals: Array(repeating: SCNVector3(0, 1, 0), count: vertices.count)), .init(textureCoordinates: uv)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.blendMode = .alpha
        material.transparencyMode = .aOne
        material.writesToDepthBuffer = false
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.renderingOrder = 40
        return node
    }

    private func setWingFlappingSpeed(fast: Bool) {
        if let painting = dragonflyNode.childNode(withName: "paintedDragonfly", recursively: false) {
            painting.removeAction(forKey: "paintedWingBeat")
            painting.opacity = 1
            painting.geometry?.firstMaterial?.setValue(NSNumber(value: Float(fast ? 0.045 : 0.002)), forKey: "wingAmplitude")
            painting.runAction(.repeatForever(.customAction(duration: 2) { node, elapsed in
                let phase = Float(elapsed) * .pi * (fast ? 42 : 1)
                node.geometry?.firstMaterial?.setValue(NSNumber(value: phase), forKey: "wingPhase")
            }), forKey: "paintedWingBeat")
        }
        for (index, wing) in (dragonflyForewings + dragonflyHindwings).enumerated() {
            wing.removeAllActions()
            wing.eulerAngles = SCNVector3Zero
            wing.opacity = fast ? 0.92 : 1.0
            let side: Float = index.isMultiple(of: 2) ? -1 : 1
            let phase: Float = index >= 2 ? .pi * 0.6 : 0
            wing.runAction(.repeatForever(.customAction(duration: 2) { node, elapsed in
                let cycle = Float(elapsed) * .pi * (fast ? 42 : 1)
                node.eulerAngles.z = side * sin(cycle + phase) * (fast ? 0.28 : 0.012)
            }), forKey: "wingBeat")
        }
    }

    private func detachDragonflyToWorld() {
        let transform = dragonflyNode.presentation.worldTransform
        dragonflyNode.removeFromParentNode()
        scene.rootNode.addChildNode(dragonflyNode)
        dragonflyNode.transform = transform
    }

    private func startDragonflyBehaviorLoop() { startDragonflyFlyingState() }

    private func startDragonflyFlyingState() {
        guard isActive else { return }
        dragonflyFlightTimer?.invalidate()
        if dragonflyNode.parent !== scene.rootNode { detachDragonflyToWorld() }
        dragonflyNode.removeAllActions()
        dragonflyState = .flying
        setWingFlappingSpeed(fast: true)
        let height = max(2.1, dragonflyNode.position.y)
        let points = [SCNVector3(-1.6, height, -0.5), SCNVector3(0.7, height + 0.20, 1.1),
                      SCNVector3(1.8, height - 0.15, -0.8), SCNVector3(-0.5, height + 0.1, 1.6)]
        var actions: [SCNAction] = []
        var previous = dragonflyNode.position
        for point in points {
            let yaw = atan2(point.x - previous.x, point.z - previous.z)
            let move = SCNAction.move(to: point, duration: 2.5)
            move.timingMode = .easeInEaseOut
            let turn = SCNAction.rotateTo(x: 0, y: CGFloat(yaw), z: 0, duration: 0.5, usesShortestUnitArc: true)
            actions.append(.group([move, turn]))
            previous = point
        }
        dragonflyNode.runAction(.repeatForever(.sequence(actions)), forKey: "flightPath")
        dragonflyFlightTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in self?.perchDragonflyOnFlowerOrLeaf() }
        }
    }

    private func perchDragonflyOnFlowerOrLeaf() {
        guard isActive, dragonflyState == .flying, let anchor = perchAnchors.randomElement() else { return }
        dragonflyState = .landing
        dragonflyNode.removeAction(forKey: "flightPath")
        let from = dragonflyNode.presentation.position
        // Feet end 0.085 units below the thorax; the body/wings remain above the highest petal.
        let root = scene.rootNode
        let localRest = anchor.presentation.convertVector(SCNVector3(0, 0.085, -0.09), from: root)
        let approach = SCNAction.customAction(duration: 2.4) { node, elapsed in
            let t = min(Float(elapsed) / 2.4, 1)
            let eased = t * t * (3 - 2 * t)
            let target = anchor.presentation.convertPosition(localRest, to: root)
            node.position = SCNVector3(from.x + (target.x - from.x) * eased,
                                       from.y + (target.y - from.y) * eased + sin(t * .pi) * 0.24,
                                       from.z + (target.z - from.z) * eased)
            node.eulerAngles.x = -0.06 * sin(t * .pi)
        }
        dragonflyNode.runAction(approach, forKey: "landing") { [weak self, weak anchor] in
            Task { @MainActor [weak self, weak anchor] in
                guard let self, let anchor, self.isActive, self.dragonflyState == .landing else { return }
                self.dragonflyNode.removeFromParentNode()
                anchor.addChildNode(self.dragonflyNode)
                self.dragonflyNode.position = localRest
                self.dragonflyNode.simdOrientation = simd_inverse(anchor.presentation.simdWorldOrientation)
                self.dragonflyState = .perching
                self.setWingFlappingSpeed(fast: false)
                self.dragonflyFlightTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.startleDragonfly() }
                }
            }
        }
    }

    private func startPeriodicWindCycle() {
        windTimer?.invalidate()
        windTimer = Timer.scheduledTimer(withTimeInterval: 32, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.triggerWindGust() }
        }
    }

    // INK-POND-V2: A traveling gust bends anchored stems, then decays back to neutral without drift.
    public func triggerWindGust() {
        guard isActive else { return }
        onAnimationActivity?(5)
        for (index, plant) in lotusPlants.enumerated() {
            let height = plantHeights[index]
            let delay = max(0, Double((plant.position.x + 3.5) * 0.13 + plant.position.z * 0.05))
            let amplitude: Float = height < 0.1 ? 0.022 : 0.080 + min(height, 1.7) * 0.050
            let initial = plant.presentation.eulerAngles
            plant.removeAction(forKey: "windGust")
            let bend = SCNAction.customAction(duration: 3.8) { node, elapsed in
                let t = Float(elapsed)
                let envelope = sin(t * 5.1) * exp(-t * 0.95) * min(t * 5, 1)
                let recovery = max(0, 1 - t / 0.4)
                node.eulerAngles = SCNVector3(initial.x * recovery + envelope * amplitude * 0.4, 0,
                                              initial.z * recovery - envelope * amplitude)
            }
            plant.runAction(.sequence([.wait(duration: delay), bend, .rotateTo(x: 0, y: 0, z: 0, duration: 0.15)]), forKey: "windGust")
        }
        for (index, rig) in (flowerWindRigs + leafWindRigs).enumerated() {
            let initial = rig.presentation.eulerAngles
            rig.removeAction(forKey: "crownWind")
            let amplitude: Float = index < flowerWindRigs.count ? 0.12 : 0.055
            rig.runAction(.sequence([.wait(duration: Double(index % 4) * 0.13),
                .customAction(duration: 3.8) { node, elapsed in
                    let t = Float(elapsed)
                    let motion = sin(t * 4.8) * exp(-t * 0.8) * min(t * 5, 1)
                    node.eulerAngles.z = initial.z * max(0, 1 - t / 0.4) + motion * amplitude
                }, .rotateTo(x: 0, y: 0, z: 0, duration: 0.15)]), forKey: "crownWind")
        }
        for (index, drop) in leafDroplets.enumerated() {
            let home = dewRestPositions[index]
            let initial = drop.presentation.position
            drop.removeAction(forKey: "dewWind")
            drop.runAction(.sequence([.wait(duration: Double(index % 7) * 0.05), .customAction(duration: 3.2) { node, elapsed in
                let t = Float(elapsed)
                let shift = sin(t * 4.3) * exp(-t) * 0.025
                let recovery = max(0, 1 - t / 0.3)
                node.position = SCNVector3(home.x + shift + (initial.x - home.x) * recovery,
                                          home.y + (initial.y - home.y) * recovery,
                                          home.z - shift * 0.4 + (initial.z - home.z) * recovery)
            }, .move(to: home, duration: 0.1)]), forKey: "dewWind")
        }
        waterNode.runAction(.customAction(duration: 4.8) { node, elapsed in
            let t = Float(elapsed) / 4.8
            node.geometry?.firstMaterial?.setValue(NSNumber(value: max(0, sin(t * .pi))), forKey: "gustStrength")
        }, forKey: "waterGust")
        spawnWindWaterRipples()
        if dragonflyState == .perching || dragonflyState == .landing { startleDragonfly() }
    }

    private func startleDragonfly() {
        guard isActive, dragonflyState != .startled else { return }
        dragonflyFlightTimer?.invalidate()
        dragonflyState = .startled
        detachDragonflyToWorld()
        dragonflyNode.removeAllActions()
        setWingFlappingSpeed(fast: true)
        let p = dragonflyNode.position
        let takeOff = SCNAction.move(to: SCNVector3(p.x + 0.35, max(p.y + 0.6, 2.1), p.z - 0.3), duration: 0.85)
        takeOff.timingMode = .easeInEaseOut
        dragonflyNode.runAction(takeOff, forKey: "takeOff") { [weak self] in
            Task { @MainActor [weak self] in self?.startDragonflyFlyingState() }
        }
    }

    private func spawnWindWaterRipples() {
        for index in stemPaths.indices {
            let root = lotusPlants[index]
            let delay = max(0, Double((root.position.x + 3.5) * 0.13 + root.position.z * 0.05))
            let emitter = SCNNode()
            scene.rootNode.addChildNode(emitter)
            let pulse = SCNAction.run { [weak self] _ in
                Task { @MainActor [weak self] in self?.emitStemWave(index, strength: 0.055) }
            }
            let rebound = SCNAction.run { [weak self] _ in
                Task { @MainActor [weak self] in self?.emitStemWave(index, strength: -0.028) }
            }
            let settle = SCNAction.run { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshWaveObstacles() }
            }
            emitter.runAction(.sequence([.wait(duration: delay + 0.18), pulse, .wait(duration: 0.45), rebound,
                                        .wait(duration: 3.2), settle, .removeFromParentNode()]))
        }
    }

    public func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        scene.isPaused = !active
        if active {
            startDragonflyFlyingState()
            startPeriodicWindCycle()
        } else {
            dragonflyFlightTimer?.invalidate()
            windTimer?.invalidate()
        }
    }

    public func updateAppearance(isDark: Bool) {
        guard !hasAppliedAppearance || isDarkAppearance != isDark else { return }
        hasAppliedAppearance = true
        isDarkAppearance = isDark
        waveField.setPigment(isDark ? DSTheme.InkPond.rippleNightPigment : DSTheme.InkPond.rippleDayPigment)
        for material in paintedMaterials {
            material.multiply.contents = isDark ? DSTheme.InkPond.paintNightMultiplier : UIColor.white
        }
        pondBedNode.geometry?.firstMaterial?.multiply.contents = isDark ? DSTheme.InkPond.bedNight : DSTheme.InkPond.bedDay
        waterNode.geometry?.firstMaterial?.multiply.contents = isDark ? DSTheme.InkPond.bedNight : UIColor.white
        scene.background.contents = isDark ? DSTheme.InkPond.bedNight : DSTheme.InkPond.bedDay
        for page in scene.rootNode.childNodes where page.name == "floatingBookPage" {
            page.geometry?.firstMaterial?.multiply.contents = isDark ? DSTheme.InkPond.paintNightMultiplier : UIColor.white
        }
    }

    // MARK: - 水面点击交互：水墨晕散微澜 + 晶莹露珠 + 湖底金句书页浮出
    public func handleWaterTap(at point: CGPoint, in scnView: SCNView) {
        guard !isPageRising else { return }
        onAnimationActivity?(6)
        // Every water tap retrieves at the pond center; tap position never relocates the page/wave.
        triggerPageSurfacingSequence(at: SCNVector3(0, 0.01, 0))
    }

    private func triggerPageSurfacingSequence(at tapPos: SCNVector3) {
        guard let item = NovelSharePoolStorage.shared.getRandomItem() else {
            onPoolUnavailable?()
            return
        }
        isPageRising = true
        
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
        
        let pageNode = createFloatingBookPageNode()
        pageNode.position = SCNVector3(tapPos.x, -1.3, tapPos.z)
        let submergedScale = DSTheme.InkPond.paintedFishWidth / DSTheme.InkPond.floatingPageHeight
        pageNode.scale = SCNVector3(Float(submergedScale), Float(submergedScale), Float(submergedScale))
        pageNode.eulerAngles.x = -.pi / 2
        pageNode.opacity = 0.0
        scene.rootNode.addChildNode(pageNode)
        
        // POND-V9: Reach the surface as a small, nearly horizontal sheet, then drift in place.
        let surfaceHeight = DSTheme.InkPond.floatingPageClearance
        let riseDuration = DSTheme.InkPond.pageRiseDuration
        let floatDuration = DSTheme.InkPond.pageFloatDuration / 2
        let flightDuration = DSTheme.InkPond.pageFlightDuration
        let m1 = SCNAction.move(to: SCNVector3(tapPos.x, surfaceHeight, tapPos.z), duration: riseDuration)
        let f1 = SCNAction.fadeIn(duration: 0.45)
        let floatUpToSurface = SCNAction.group([m1, f1])
        floatUpToSurface.timingMode = .easeInEaseOut

        let drifting = SCNAction.customAction(duration: floatDuration) { node, elapsed in
            let t = Float(Double(elapsed) / floatDuration)
            let envelope = sin(t * .pi)
            node.position = SCNVector3(tapPos.x + sin(t * .pi * 2) * 0.025 * envelope,
                surfaceHeight + sin(t * .pi * 4) * 0.005 * envelope,
                tapPos.z + sin(t * .pi) * 0.018)
            node.eulerAngles = SCNVector3(-.pi / 2 + sin(t * .pi * 4) * 0.012 * envelope,
                sin(t * .pi * 2) * 0.025 * envelope, sin(t * .pi * 2) * 0.008 * envelope)
        }
        schedulePageRipples(at: tapPos, scale: submergedScale, delay: riseDuration)

        let m2 = SCNAction.move(to: SCNVector3(0, 3.8, 3.6), duration: flightDuration)
        let r2 = SCNAction.rotateTo(x: CGFloat(-0.84), y: 0, z: 0, duration: flightDuration)
        let s2 = SCNAction.scale(to: CGFloat(1.3), duration: flightDuration)
        let riseToScreenCenter = SCNAction.group([m2, r2, s2])
        riseToScreenCenter.timingMode = .easeInEaseOut
        
        let sequence = SCNAction.sequence([
            floatUpToSurface,
            drifting,
            riseToScreenCenter
        ])
        
        pageNode.runAction(sequence) { [weak self, weak pageNode] in
            Task { @MainActor [weak self, weak pageNode] in
                guard let self, let pageNode, self.isActive else { return }
                self.onPageSurfaced?(item)
                let fo = SCNAction.fadeOut(duration: 0.4)
                let rm = SCNAction.removeFromParentNode()
                pageNode.runAction(SCNAction.sequence([fo, rm]))
                self.isPageRising = false
            }
        }
    }
    
    // POND-V11: One footprint / one shared wave field for both arriving and departing paper.
    private func schedulePageRipples(at point: SCNVector3, scale: CGFloat, delay: TimeInterval) {
        refreshWaveObstacles()
        let field = waveField
        let w = Float(DSTheme.InkPond.floatingPageWidth * scale / 2)
        let h = Float(DSTheme.InkPond.floatingPageHeight * scale / 2)
        let contacts = [SCNVector3(point.x - w, 0, point.z), SCNVector3(point.x + w, 0, point.z),
                        SCNVector3(point.x, 0, point.z - h), SCNVector3(point.x, 0, point.z + h)]
        let emitter = SCNNode()
        emitter.name = "pageWaveEmitter"
        scene.rootNode.addChildNode(emitter)
        emitter.runAction(.sequence([.wait(duration: delay), .run { _ in
            for p in contacts { field.disturb(at: p, strength: 0.055, radius: 0.14) }
        }, .wait(duration: 0.45), .run { _ in
            for p in contacts { field.disturb(at: p, strength: -0.028, radius: 0.14) }
        }, .removeFromParentNode()]))
    }

    fileprivate func prepareDeliveryPage(_ item: SharePoolItem) {
        let page = createFloatingBookPageNode(item: item)
        page.opacity = 0
        scene.rootNode.addChildNode(page)
        preparedDeliveryPage = page
    }

    fileprivate func deliverPage(_ item: SharePoolItem, reduceMotion: Bool,
        onStage: @escaping (String) -> Void, onFinished: @escaping () -> Void) {
        guard !isPageRising else { return }
        isPageRising = true
        onDeliveryStage = onStage
        onDeliveryFinished = onFinished
        let paper = preparedDeliveryPage ?? createFloatingBookPageNode(item: item)
        preparedDeliveryPage = nil
        let radius = DSTheme.InkPond.crumpledPaperRadius
        let smallScale: Float = 0.7
        let surfaceY = radius * smallScale + 0.015
        let landing = SCNVector3(0, surfaceY, 0.35)
        let hold = reduceMotion ? 0.15 : DSTheme.InkPond.deliveryHoldDuration
        let crumpling = reduceMotion ? 0.1 : DSTheme.InkPond.deliveryCrumpleDuration
        let flight = reduceMotion ? 0.15 : DSTheme.InkPond.deliveryFlightDuration
        let floating = reduceMotion ? 0.15 : DSTheme.InkPond.deliveryFloatDuration
        let sinking = reduceMotion ? 0.35 : DSTheme.InkPond.deliverySinkDuration
        paper.position = reduceMotion ? landing : SCNVector3(0, 3.5, 3.0)
        paper.scale = reduceMotion ? SCNVector3(smallScale, smallScale, smallScale) : SCNVector3(1, 1, 1)
        paper.eulerAngles.x = reduceMotion ? 0 : -0.84
        paper.opacity = 0
        if paper.parent == nil { scene.rootNode.addChildNode(paper) }
        onStage("将书页揉成纸团")
        onAnimationActivity?(hold + crumpling + flight + floating + sinking)
        let material = paper.geometry?.firstMaterial
        if reduceMotion { material?.setValue(NSNumber(value: Float(1)), forKey: "paperCrumple") }
        let crumple = SCNAction.customAction(duration: crumpling) { node, elapsed in
            let t = Float(min(Double(elapsed) / crumpling, 1))
            let eased = t * t * (3 - 2 * t)
            material?.setValue(NSNumber(value: reduceMotion ? Float(1) : eased), forKey: "paperCrumple")
            material?.setValue(NSNumber(value: reduceMotion ? Float(0) : sin(t * .pi) * 0.06), forKey: "paperBend")
            material?.setValue(NSNumber(value: t * .pi * 3), forKey: "paperPhase")
            if !reduceMotion {
                node.eulerAngles = SCNVector3(-0.84 * (1 - eased), sin(t * .pi) * 0.12, sin(t * .pi * 4) * 0.035)
            }
        }
        let toss = SCNAction.customAction(duration: flight) { node, elapsed in
            let t = Float(min(Double(elapsed) / flight, 1))
            if !reduceMotion {
                // A quick release, short upward arc and accelerating fall; the paper stays balled.
                let x: Float = sin(t * .pi) * (1 - t) * 0.9
                let y: Float = 3.5 + 2.3 * t - (3.5 + 2.3 - surfaceY) * t * t
                let z: Float = 3 + (landing.z - 3) * t
                node.position = SCNVector3(x, y, z)
                let scale = 1 + (smallScale - 1) * t
                node.scale = SCNVector3(scale, scale, scale)
                node.eulerAngles = SCNVector3(t * .pi * 2.4, t * .pi * 1.8, t * .pi * 0.8)
            }
        }
        let settle = SCNAction.customAction(duration: floating) { node, elapsed in
            let t = Float(min(Double(elapsed) / floating, 1))
            let bob: Float = reduceMotion ? 0 : sin(t * .pi) * 0.045
            node.position = SCNVector3(landing.x, surfaceY + bob, landing.z)
        }
        let sink = SCNAction.customAction(duration: sinking) { node, elapsed in
            let t = Float(min(Double(elapsed) / sinking, 1))
            let eased = t * t * (3 - 2 * t)
            node.position = SCNVector3(sin(t * .pi) * (reduceMotion ? 0 : 0.035),
                surfaceY - eased * 1.2, landing.z + eased * 0.08)
            let scale = smallScale * (1 - eased * 0.12)
            node.scale = SCNVector3(scale, scale, scale)
            node.opacity = CGFloat(1 - eased)
        }
        func stage(_ text: String) -> SCNAction {
            .run { [weak self] _ in
                Task { @MainActor [weak self] in self?.onDeliveryStage?(text) }
            }
        }
        schedulePageRipples(at: landing, scale: CGFloat(radius * smallScale), delay: hold + crumpling + flight)
        paper.runAction(.sequence([.fadeIn(duration: hold), crumple, stage("将纸团抛入荷塘"), toss,
            stage("纸团落水，泛起微澜"), settle, stage("随水沉入，静候拾取"), sink, .removeFromParentNode()])) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isActive else { return }
                self.isPageRising = false
                self.onDeliveryStage?("已分享，静候有缘人拾取")
                let completion = self.onDeliveryFinished
                self.onDeliveryFinished = nil
                self.onDeliveryStage = nil
                completion?()
            }
        }
    }

    // 生成水墨晕散微澜
    private func createInkWaterRipple(at center: SCNVector3, maxRadius: CGFloat, duration: TimeInterval) {
        refreshWaveObstacles()
        waveField.disturb(at: SCNVector3(center.x, 0, center.z), strength: 0.045, radius: 0.16)
    }

    // 破水瞬间向上腾起的晶莹水珠
    private func spawnSplashDroplets(at center: SCNVector3) {
        let dropCount = 4
        let dropMat = SCNMaterial()
        dropMat.diffuse.contents = DSTheme.InkPond.ink.withAlphaComponent(0.4)
        dropMat.lightingModel = .constant
        dropMat.specular.contents = UIColor.white
        dropMat.shininess = 90.0
        
        for i in 0..<dropCount {
            let angle = (Double(i) / Double(dropCount)) * Double.pi * 2.0
            let dropGeo = SCNSphere(radius: 0.018)
            dropGeo.materials = [dropMat]
            let drop = SCNNode(geometry: dropGeo)
            drop.position = center
            scene.rootNode.addChildNode(drop)
            
            let dx = cos(angle) * 0.16
            let dz = sin(angle) * 0.16
            
            let leapUp = SCNAction.moveBy(x: CGFloat(dx), y: CGFloat(0.24 + Double.random(in: 0...0.08)), z: CGFloat(dz), duration: 0.28)
            leapUp.timingMode = .easeOut
            let fallDown = SCNAction.moveBy(x: CGFloat(dx * 0.8), y: CGFloat(-0.25), z: CGFloat(dz * 0.8), duration: 0.32)
            fallDown.timingMode = .easeIn
            
            let life = SCNAction.sequence([
                leapUp,
                fallDown,
                SCNAction.removeFromParentNode()
            ])
            drop.runAction(life)
        }
    }
    
    // Draw once per scene; fictional lines suggest a real page without adding a border.
    private lazy var floatingPageTexture: UIImage = {
        let size = DSTheme.InkPond.pageTextureSize
        let inset = DSTheme.InkPond.pageTextureInset
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            DSTheme.InkPond.floatingPagePaper.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let title = "一页清风" as NSString
            title.draw(at: CGPoint(x: inset, y: inset), withAttributes: [
                .font: UIFont.systemFont(ofSize: DSTheme.InkPond.pageTextureTitleFont, weight: .medium),
                .foregroundColor: DSTheme.InkPond.ink
            ])
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = DSTheme.InkPond.pageTextureFont * 0.6
            let lines = "风从水面轻轻走过，荷影便摇落在书页之间。\n\n远处的山色渐渐淡了，眼前的字句仍然清晰。\n\n我们在安静的午后读书，也把片刻的心事留给清风。\n\n翻过这一页，故事还会继续。" as NSString
            lines.draw(in: CGRect(x: inset, y: inset * 2.4, width: size.width - inset * 2,
                height: size.height - inset * 3.4), withAttributes: [
                    .font: UIFont.systemFont(ofSize: DSTheme.InkPond.pageTextureFont),
                    .foregroundColor: DSTheme.InkPond.ink.withAlphaComponent(0.85),
                    .paragraphStyle: paragraph
                ])
        }
    }()

    private func makeFloatingPageTexture() -> UIImage { floatingPageTexture }

    private func makeDeliveryPageTexture(_ item: SharePoolItem) -> UIImage {
        let size = DSTheme.InkPond.pageTextureSize
        let inset = DSTheme.InkPond.pageTextureInset
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            DSTheme.InkPond.floatingPagePaper.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let title = "《\(item.title)》" as NSString
            title.draw(in: CGRect(x: inset, y: inset, width: size.width - inset * 2, height: inset * 1.6), withAttributes: [
                .font: UIFont.systemFont(ofSize: DSTheme.InkPond.pageTextureTitleFont, weight: .medium),
                .foregroundColor: DSTheme.InkPond.ink])
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = DSTheme.InkPond.pageTextureFont * 0.5
            paragraph.lineBreakMode = .byWordWrapping
            let text = String((item.quoteText.isEmpty ? item.userReflection : item.quoteText).prefix(480)) as NSString
            text.draw(in: CGRect(x: inset, y: inset * 2.8, width: size.width - inset * 2, height: size.height - inset * 4.5), withAttributes: [
                .font: UIFont.systemFont(ofSize: DSTheme.InkPond.pageTextureFont),
                .foregroundColor: DSTheme.InkPond.ink.withAlphaComponent(0.85), .paragraphStyle: paragraph])
            let footer = (item.userName ?? "读者") + " · " + item.chapterTitle
            (footer as NSString).draw(in: CGRect(x: inset, y: size.height - inset * 1.5,
                width: size.width - inset * 2, height: inset), withAttributes: [
                    .font: UIFont.systemFont(ofSize: DSTheme.InkPond.pageTextureFont * 0.65),
                    .foregroundColor: DSTheme.InkPond.ink.withAlphaComponent(0.65)])
        }
    }

    // POND-V8: A single borderless sheet; no beveled box or oversized tinted backing plane.
    private func createFloatingBookPageNode(item: SharePoolItem? = nil) -> SCNNode {
        let page = SCNPlane(width: DSTheme.InkPond.floatingPageWidth,
                            height: DSTheme.InkPond.floatingPageHeight)
        page.widthSegmentCount = 32
        page.heightSegmentCount = 40
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = item.map(makeDeliveryPageTexture) ?? makeFloatingPageTexture()
        material.shaderModifiers = [.geometry: """
        #pragma arguments
        float paperBend;
        float paperPhase;
        float paperCrumple;
        float crumpleRadius;
        #pragma varyings
        float paperShade;
        #pragma body
        float tip = abs(_geometry.position.y) / 1.2;
        float3 flat = _geometry.position.xyz;
        flat.z += sin(flat.y * 2.4 + paperPhase) * paperBend * (0.3 + tip * tip);
        float u = _geometry.texcoords[0].x;
        float v = 1.0 - _geometry.texcoords[0].y;
        float longitude = (u - 0.5) * 6.2831853;
        float latitude = (v - 0.5) * 3.1415927;
        float crease = sin(longitude * 7.0 + latitude * 2.0) * sin(latitude * 9.0 - longitude * 2.0);
        float roughness = 1.0 + crease * 0.15 + sin(longitude * 13.0 + latitude * 7.0) * 0.05;
        float3 direction = float3(cos(latitude) * sin(longitude), sin(latitude), cos(latitude) * cos(longitude));
        float3 ball = direction * crumpleRadius * roughness;
        float fold = clamp(paperCrumple, 0.0, 1.0);
        flat.z += crease * sin(fold * 3.1415927) * 0.10;
        _geometry.position.xyz = mix(flat, ball, fold);
        float light = max(0.0, dot(direction, normalize(float3(-0.4, 0.7, 1.0))));
        float facets = floor(crease * 4.0) * 0.025;
        out.paperShade = mix(1.0, clamp(0.65 + light * 0.30 + facets, 0.52, 1.0), fold);
        """, .fragment: """
        #pragma varyings
        float paperShade;
        #pragma body
        _output.color.rgb *= in.paperShade;
        """]
        material.setValue(NSNumber(value: Float(0)), forKey: "paperBend")
        material.setValue(NSNumber(value: Float(0)), forKey: "paperPhase")
        material.setValue(NSNumber(value: Float(0)), forKey: "paperCrumple")
        material.setValue(NSNumber(value: DSTheme.InkPond.crumpledPaperRadius), forKey: "crumpleRadius")
        material.isDoubleSided = true
        material.multiply.contents = isDarkAppearance ? DSTheme.InkPond.paintNightMultiplier : UIColor.white
        page.materials = [material]
        let node = SCNNode(geometry: page)
        node.name = "floatingBookPage"
        let w = Float(DSTheme.InkPond.floatingPageWidth / 2)
        let h = Float(DSTheme.InkPond.floatingPageHeight / 2)
        let depth = DSTheme.InkPond.crumpledPaperRadius * 1.5
        node.boundingBox = (SCNVector3(-w, -h, -depth), SCNVector3(w, h, depth))
        return node
    }

}

// MARK: - 5. 荷塘 3D 场景 UIViewRepresentable (LotusPondSceneView)
public struct LotusPondSceneView: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    public let pondScene: LotusPond3DScene
    public var onReady: (() -> Void)?
    public var allowsWaterInteraction: Bool

    public init(pondScene: LotusPond3DScene, allowsWaterInteraction: Bool = true, onReady: (() -> Void)? = nil) {
        self.pondScene = pondScene
        self.onReady = onReady
        self.allowsWaterInteraction = allowsWaterInteraction
    }

    public func makeUIView(context: Context) -> SCNView {
        let scnView = SCNView()
        scnView.scene = pondScene.scene
        scnView.allowsCameraControl = false
        scnView.autoenablesDefaultLighting = false
        scnView.antialiasingMode = .multisampling4X
        scnView.isPlaying = false
        scnView.alpha = 0
        pondScene.setActive(false)
        pondScene.updateAppearance(isDark: colorScheme == .dark)
        // 古法宣纸与墨池背景
        scnView.backgroundColor = UIColor(red: 0.08, green: 0.12, blue: 0.11, alpha: 1.0)
        
        let tapGesture = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        scnView.addGestureRecognizer(tapGesture)
        context.coordinator.isForeground = scenePhase == .active
        context.coordinator.onReady = onReady
        context.coordinator.allowsWaterInteraction = allowsWaterInteraction
        context.coordinator.connect(scnView)
        context.coordinator.prepare()
        
        return scnView
    }
    
    public func updateUIView(_ uiView: SCNView, context: Context) {
        context.coordinator.isForeground = scenePhase == .active
        context.coordinator.allowsWaterInteraction = allowsWaterInteraction
        uiView.isPlaying = context.coordinator.isPrepared && scenePhase == .active
        pondScene.setActive(uiView.isPlaying)
        pondScene.updateAppearance(isDark: colorScheme == .dark)
        context.coordinator.applyFrameRate()
    }
    
    public func makeCoordinator() -> Coordinator {
        Coordinator(pondScene: pondScene)
    }
    
    public static func dismantleUIView(_ uiView: SCNView, coordinator: Coordinator) {
        uiView.isPlaying = false
        coordinator.stop()
    }

    @MainActor
    public final class Coordinator: NSObject {
        let pondScene: LotusPond3DScene
        weak var scnView: SCNView?
        private var refreshTask: Task<Void, Never>?
        private var powerObserver: NSObjectProtocol?
        fileprivate var allowsWaterInteraction = true
        fileprivate var isPrepared = false
        fileprivate var isForeground = true
        fileprivate var onReady: (() -> Void)?
        private var stopped = false

        init(pondScene: LotusPond3DScene) { self.pondScene = pondScene }

        func connect(_ view: SCNView) {
            scnView = view
            pondScene.onAnimationActivity = { [weak self] duration in self?.boostFrames(for: duration) }
            powerObserver = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.applyFrameRate() }
            }
            applyFrameRate()
        }

        func prepare() {
            guard let view = scnView else { return }
            view.prepare([pondScene.scene]) { [weak self] success in
                Task { @MainActor [weak self] in
                    guard let self, !self.stopped, let view = self.scnView else { return }
                    // On preparation failure SceneKit can still retry resources during rendering.
                    self.isPrepared = true
                    view.alpha = 1
                    view.isPlaying = self.isForeground
                    self.pondScene.setActive(self.isForeground)
                    self.boostFrames(for: DSTheme.InkPond.pondRevealDuration)
                    self.onReady?()
                }
            }
        }

        func applyFrameRate() {
            guard let view = scnView else { return }
            let ceiling = view.window?.screen.maximumFramesPerSecond ?? UIScreen.main.maximumFramesPerSecond
            view.preferredFramesPerSecond = ProcessInfo.processInfo.isLowPowerModeEnabled ? 30 : (refreshTask == nil ? min(60, ceiling) : ceiling)
        }

        private func boostFrames(for duration: TimeInterval) {
            refreshTask?.cancel()
            AdaptiveHighRefreshManager.shared.boost(duration: duration)
            refreshTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(duration)) } catch { return }
                guard let self else { return }
                self.refreshTask = nil
                self.applyFrameRate()
            }
            applyFrameRate()
        }

        func stop() {
            stopped = true
            onReady = nil
            refreshTask?.cancel(); refreshTask = nil
            if let powerObserver { NotificationCenter.default.removeObserver(powerObserver) }
            powerObserver = nil
            pondScene.onAnimationActivity = nil
            pondScene.setActive(false)
        }

        @objc @MainActor func handleTap(_ gesture: UITapGestureRecognizer) {
            guard allowsWaterInteraction, let scnView else { return }
            pondScene.handleWaterTap(at: gesture.location(in: scnView), in: scnView)
        }
    }
}

// MARK: - 6. 浮出书页中心展开水墨卷轴卡片 (NovelSharePoolCardView)
public struct NovelSharePoolCardView: View {
    public let item: SharePoolItem
    public let onDismiss: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.phoneLayout) private var phoneLayout
    @StateObject private var deck: NovelSharePoolDeckModel
    @State private var showsComments = false
    @State private var dragOffset: CGFloat = 0
    @State private var dragAxis: Axis?
    @State private var pendingSwipe: PageSwipe?
    @State private var isExiting = false
    @State private var pageHeight: CGFloat = 0
    @State private var paperContentHeight: CGFloat = 0
    @State private var revealsComments = false
    @State private var noComments = false
    @State private var contentBottom: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0

    private enum PageSwipe: Hashable { case like, next }

    public init(item: SharePoolItem, onDismiss: @escaping () -> Void) {
        self.init(item: item, fixturePool: nil, onDismiss: onDismiss)
    }

    init(item: SharePoolItem, fixturePool: [SharePoolItem]?, onDismiss: @escaping () -> Void) {
        self.item = item
        self.onDismiss = onDismiss
        _deck = StateObject(wrappedValue: NovelSharePoolDeckModel(initial: item, fixturePool: fixturePool))
    }

    private var displayed: SharePoolItem { deck.current ?? item }
    private var canSwipe: Bool { deck.current != nil && !deck.isUpdatingLike && pendingSwipe == nil && !showsComments && deck.errorMessage == nil }

    private var ink: Color { colorScheme == .dark ? DSTheme.NovelAncientPage.nightInk : DSTheme.NovelAncientPage.dayInk }
    private var paper: Color { colorScheme == .dark ? DSTheme.NovelAncientPage.nightPaper : DSTheme.NovelAncientPage.dayPaper }
    private var seal: Color { colorScheme == .dark ? DSTheme.NovelAncientPage.nightSeal : DSTheme.NovelAncientPage.daySeal }
    private var bookTitle: String {
        let title = displayed.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.contains("《") && title.contains("》") ? title : "《\(title)》"
    }

    public var body: some View {
        GeometryReader { geometry in
            let width = min(DSTheme.NovelAncientPage.maxWidth,
                max(geometry.size.width - DSTheme.NovelAncientPage.margin * 2, 1))
            ZStack {
                Color.black.opacity(DSTheme.NovelAncientPage.backdropOpacity)
                    .ignoresSafeArea()
                    .onTapGesture(perform: onDismiss)
                VStack(spacing: DSTheme.NovelAncientPage.spacing) {
                    HStack {
                        Text("荷塘拾页").font(.caption.weight(.medium)).foregroundStyle(DSTheme.Colors.primaryText)
                        Spacer()
                        Button(action: onDismiss) {
                            Image(systemName: "xmark")
                                .frame(width: DSTheme.NovelSpeech.toolbarSide, height: DSTheme.NovelSpeech.toolbarSide)
                                .nativeHeaderControlGlass(in: Circle())
                        }
                        .buttonStyle(HeaderGlassPressButtonStyle())
                        .accessibilityLabel("关闭书页")
                    }
                    if deck.current != nil {
                        paperStack(width: width, maximumHeight: max(1,
                            geometry.size.height - phoneLayout.safeTop - phoneLayout.safeBottom
                            - DSTheme.NovelAncientPage.margin * 2 - DSTheme.NovelShareDeck.controlsHeight))
                        Text(deck.isLoading ? "正在准备下一页…" : "左滑喜欢 · 右滑下一页 · 上滑评论")
                            .font(.caption).foregroundStyle(DSTheme.Colors.secondaryText)
                        actions
                    } else {
                        VStack(spacing: DSTheme.Spacing.md) {
                            Text("本轮已看完").font(.title3.weight(.medium))
                            Text("这次浏览没有重复书页，可返回荷塘再次打捞。")
                                .font(.subheadline).multilineTextAlignment(.center)
                            Button("返回荷塘", action: onDismiss).buttonStyle(.bordered)
                        }
                        .padding(DSTheme.NovelAncientPage.inset)
                        .foregroundStyle(ink)
                        .background(AncientSharePaperShape().fill(paper))
                    }
                }
                .frame(width: width)
                .frame(maxHeight: max(1, geometry.size.height - phoneLayout.safeTop - phoneLayout.safeBottom - DSTheme.NovelAncientPage.margin * 2))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .clipped()
            .task(id: pendingSwipe) {
                guard let direction = pendingSwipe else { return }
                if direction == .like, !(await deck.likeCurrent()) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { dragOffset = 0 }
                    pendingSwipe = nil
                    return
                }
                guard !Task.isCancelled else { return }
                withAnimation(.easeIn(duration: DSTheme.NovelShareDeck.exitDuration)) {
                    dragOffset = width * (direction == .like ? -1.4 : 1.4)
                    isExiting = true
                }
                do { try await Task.sleep(for: .seconds(DSTheme.NovelShareDeck.exitDuration)) }
                catch { return }
                withTransaction(Transaction(animation: nil)) {
                    deck.advance()
                    revealsComments = false
                    noComments = false
                    dragOffset = 0
                    isExiting = false
                    pendingSwipe = nil
                }
            }
        }
        .task { deck.resume() }
        .onDisappear { deck.stop() }
        .alert("书页操作未完成", isPresented: Binding(get: { deck.errorMessage != nil },
            set: { if !$0 { deck.errorMessage = nil } })) {
            Button("重试加载") { deck.errorMessage = nil; deck.start() }
            Button("知道了", role: .cancel) { deck.errorMessage = nil }
        } message: { Text(deck.errorMessage ?? "请稍后重试") }
        .sheet(isPresented: $showsComments) {
            NovelSharePoolCommentsView(item: displayed)
                .id(displayed.id)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .enableGlobalAdaptiveHighRefresh()
    }

    private var ancientPage: some View {
        VStack(alignment: .leading, spacing: DSTheme.NovelAncientPage.spacing) {
            HStack(alignment: .top) {
                Text(displayed.chapterTitle.isEmpty ? "书中一页" : displayed.chapterTitle)
                    .font(.system(size: DSTheme.NovelAncientPage.titleSize, weight: .medium, design: .serif))
                Spacer(minLength: DSTheme.Spacing.sm)
                Text("拾遗")
                    .font(.system(size: DSTheme.NovelAncientPage.captionSize, weight: .medium, design: .serif))
                    .foregroundStyle(seal)
                    .padding(DSTheme.Spacing.sm)
                    .overlay(Rectangle().strokeBorder(seal.opacity(0.6), lineWidth: 0.6))
            }
            Rectangle().fill(ink.opacity(0.18)).frame(height: 0.5)
            Text(displayed.quoteText)
                .font(.system(size: DSTheme.NovelAncientPage.textSize, design: .serif))
                .lineSpacing(DSTheme.NovelAncientPage.lineSpacing)
                .textSelection(.disabled)
            if !displayed.userReflection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: DSTheme.Spacing.sm) {
                    Text("读者感言 · \(displayed.userName ?? "读者")")
                        .font(.system(size: DSTheme.NovelAncientPage.captionSize, design: .serif))
                        .foregroundStyle(ink.opacity(0.65))
                    Text(displayed.userReflection)
                        .font(.system(size: DSTheme.NovelAncientPage.noteSize, design: .serif))
                        .lineSpacing(DSTheme.Spacing.sm)
                }
                .padding(.vertical, DSTheme.Spacing.sm)
            }
            VStack(alignment: .leading, spacing: DSTheme.Spacing.sm) {
                Text(bookTitle).font(.system(size: DSTheme.NovelAncientPage.noteSize, weight: .medium, design: .serif))
                Text([displayed.author, displayed.chapterTitle].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: DSTheme.NovelAncientPage.captionSize, design: .serif))
                    .foregroundStyle(ink.opacity(0.65))
            }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DSTheme.NovelAncientPage.inset)
        .background {
            AncientSharePaperShape().fill(paper)
                .overlay {
                    Canvas { context, size in
                        for index in 0..<56 {
                            let y = size.height * CGFloat(index) / 56
                            let x = CGFloat((index * 47) % 71)
                            var fiber = Path()
                            fiber.move(to: CGPoint(x: x, y: y))
                            fiber.addLine(to: CGPoint(x: size.width - x * 0.4, y: y + 0.5))
                            context.stroke(fiber, with: .color(ink.opacity(0.035)), lineWidth: 0.35)
                        }
                    }
                    .clipShape(AncientSharePaperShape())
                    .allowsHitTesting(false)
                }
        }
        .clipShape(AncientSharePaperShape())
        .shadow(color: DSTheme.NovelTextControls.shadow, radius: DSTheme.NovelAncientPage.shadowRadius)
    }

    private func paperStack(width: CGFloat, maximumHeight: CGFloat) -> some View {
        ZStack {
            ForEach(Array((1...min(2, max(1, deck.remainingCount))).reversed()), id: \.self) { depth in
                if deck.remainingCount > 0 && pageHeight > 0 {
                    AncientSharePaperShape().fill(paper)
                        .overlay(alignment: .topLeading) {
                            if let next = deck.next {
                                Text(next.title).font(.caption).foregroundStyle(ink.opacity(0.15))
                                    .padding(DSTheme.NovelAncientPage.inset)
                            }
                        }
                        .frame(height: min(pageHeight, paperContentHeight > 0 ? paperContentHeight : pageHeight, maximumHeight))
                        .scaleEffect(1 - CGFloat(depth) * 0.025)
                        .rotationEffect(.degrees(Double(depth) * DSTheme.NovelShareDeck.stackAngle))
                        .offset(y: CGFloat(depth) * DSTheme.NovelShareDeck.stackOffset)
                        .shadow(color: DSTheme.NovelTextControls.shadow.opacity(0.5), radius: DSTheme.Spacing.sm)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(spacing: DSTheme.Spacing.md) {
                    ancientPage.fixedSize(horizontal: false, vertical: true)
                        .background {
                            GeometryReader { proxy in
                                Color.clear
                                    .onAppear { paperContentHeight = proxy.size.height }
                                    .onChange(of: proxy.size.height) { _, height in paperContentHeight = height }
                            }
                        }
                    if revealsComments {
                        NovelSharePoolCommentsView(item: displayed, embedded: true) {
                            withAnimation(.snappy) { revealsComments = false; noComments = true }
                        }
                        .id("inlineComments")
                    }
                    if noComments {
                        Text("暂无评论 · 已到底")
                            .font(.caption).foregroundStyle(DSTheme.Colors.secondaryText)
                    }
                    GeometryReader { proxy in
                        Color.clear.preference(key: ShareDeckBottomPreference.self,
                            value: proxy.frame(in: .named("sharePageViewport")).maxY)
                    }
                    .frame(height: DSTheme.Spacing.xs)
                }
            }
            .task(id: revealsComments) {
                guard revealsComments else { return }
                await Task.yield()
                withAnimation(.snappy) { scrollProxy.scrollTo("inlineComments", anchor: .top) }
            }
            }
            .frame(height: revealsComments ? maximumHeight
                : min(paperContentHeight > 0 ? paperContentHeight : maximumHeight, maximumHeight))
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.always)
            .coordinateSpace(name: "sharePageViewport")
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: ShareDeckViewportPreference.self, value: proxy.size.height)
                }
            }
            .onPreferenceChange(ShareDeckBottomPreference.self) { contentBottom = $0 }
            .onPreferenceChange(ShareDeckViewportPreference.self) { viewportHeight = $0 }
            .id(displayed.id)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: ShareDeckHeightPreference.self, value: proxy.size.height)
                }
            }
            .overlay(alignment: .topTrailing) {
                let progress = min(1, max(0, -dragOffset / (width * DSTheme.NovelShareDeck.swipeFraction)))
                Text("喜欢")
                    .font(.system(size: DSTheme.NovelShareDeck.stampSize, weight: .bold, design: .serif))
                    .foregroundStyle(seal)
                    .padding(DSTheme.Spacing.sm)
                    .overlay(Rectangle().strokeBorder(seal, lineWidth: DSTheme.NovelShareDeck.stampBorder))
                    .rotationEffect(.degrees(-12))
                    .scaleEffect(1.25 - progress * 0.25)
                    .opacity(progress)
                    .padding(DSTheme.NovelShareDeck.stampInset)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .offset(x: dragOffset)
            .rotationEffect(.degrees(Double(dragOffset / width) * DSTheme.NovelShareDeck.rotation))
            .opacity(isExiting ? 0 : 1)
            .simultaneousGesture(DragGesture(minimumDistance: DSTheme.NovelShareDeck.dragDistance, coordinateSpace: .named("shareDeckGesture"))
                .onChanged { value in
                    guard canSwipe else { return }
                    if dragAxis == nil {
                        if abs(value.translation.width) > abs(value.translation.height) * DSTheme.NovelShareDeck.directionRatio { dragAxis = .horizontal }
                        else if abs(value.translation.height) > abs(value.translation.width) * DSTheme.NovelShareDeck.directionRatio { dragAxis = .vertical }
                    }
                    if dragAxis == .horizontal {
                        var transaction = Transaction(animation: nil)
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { dragOffset = value.translation.width }
                    }
                }
                .onEnded { value in
                    let horizontal = dragAxis == .horizontal
                    let upward = dragAxis == .vertical && value.translation.height < -DSTheme.NovelShareDeck.commentPull
                    dragAxis = nil
                    if upward && pendingSwipe == nil && !revealsComments && displayed.remoteID != nil
                        && contentBottom <= viewportHeight + DSTheme.NovelShareDeck.commentPull {
                        withAnimation(.snappy) { noComments = false; revealsComments = true }
                    }
                    guard canSwipe, horizontal else {
                        if pendingSwipe == nil {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { dragOffset = 0 }
                        }
                        return
                    }
                    let dx = value.translation.width
                    let predicted = dx + (value.predictedEndTranslation.width - dx) * DSTheme.NovelShareDeck.predictionWeight
                    let threshold = width * DSTheme.NovelShareDeck.swipeFraction
                    if deck.canAdvance && (abs(dx) >= threshold || (dx * predicted > 0 && abs(predicted) >= threshold)) {
                        pendingSwipe = dx < 0 ? .like : .next
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { dragOffset = 0 }
                    }
                })
            .zIndex(10)
        }
        .coordinateSpace(name: "shareDeckGesture")
        .padding(.bottom, CGFloat(min(2, deck.remainingCount)) * DSTheme.NovelShareDeck.stackOffset)
        .onPreferenceChange(ShareDeckHeightPreference.self) { height in
            if abs(pageHeight - height) > 0.5 { pageHeight = height }
        }
    }

    private var actions: some View {
        HStack(spacing: DSTheme.Spacing.md) {
            Button {
                let pageID = displayed.id
                let liked = !displayed.isLiked
                Task {
                    guard deck.current?.id == pageID else { return }
                    _ = await deck.setLiked(liked)
                }
            } label: {
                if deck.isUpdatingLike { ProgressView() }
                else { Label("\(displayed.likesCount)", systemImage: displayed.isLiked ? "heart.fill" : "heart") }
            }
            Button { showsComments = true } label: { Label("评论", systemImage: "bubble.left") }
                .disabled(displayed.remoteID == nil)
            Spacer(minLength: 0)
            Button("放回", action: onDismiss)
        }
        .font(.system(size: DSTheme.NovelAncientPage.actionSize, weight: .medium))
        .foregroundStyle(DSTheme.Colors.primaryText)
        .padding(DSTheme.Spacing.md)
        .background(.regularMaterial, in: Capsule())
        .buttonStyle(.plain)
        .disabled(pendingSwipe != nil || deck.isUpdatingLike)
    }
}

private struct ShareDeckBottomPreference: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct ShareDeckViewportPreference: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct ShareDeckHeightPreference: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct AncientSharePaperShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + 1, y: rect.minY + 2))
        for index in 1...18 {
            path.addLine(to: CGPoint(x: rect.width * CGFloat(index) / 18,
                y: rect.minY + CGFloat((index * 7) % 4) * 0.6))
        }
        for index in 1...24 {
            path.addLine(to: CGPoint(x: rect.maxX - CGFloat((index * 5) % 4) * 0.5,
                y: rect.height * CGFloat(index) / 24))
        }
        for index in stride(from: 17, through: 0, by: -1) {
            path.addLine(to: CGPoint(x: rect.width * CGFloat(index) / 18,
                y: rect.maxY - CGFloat((index * 11) % 4) * 0.6))
        }
        for index in stride(from: 23, through: 0, by: -1) {
            path.addLine(to: CGPoint(x: rect.minX + CGFloat((index * 3) % 4) * 0.5,
                y: rect.height * CGFloat(index) / 24))
        }
        path.closeSubpath()
        return path
    }
}

@MainActor
private final class PondSceneCache: ObservableObject {
    static let shared = PondSceneCache()
    @Published private(set) var pondScene: LotusPond3DScene?
    var isVisible = false
    private var loadingTask: Task<LotusPond3DScene, Never>?
    private var memoryObserver: NSObjectProtocol?

    private init() {
        memoryObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isVisible, self.loadingTask == nil else { return }
                self.pondScene = nil
                PondPaintings.purge()
            }
        }
    }

    func prepare() async {
        if pondScene != nil { return }
        if loadingTask == nil {
            loadingTask = Task { await LotusPond3DScene.prepareForPresentation() }
        }
        guard let loadingTask else { return }
        pondScene = await loadingTask.value
        self.loadingTask = nil
    }
}



// MARK: - 7. 水墨分享池主全屏页面 (NovelSharePoolMainView)
public struct NovelSharePoolMainView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding public var isPresented: Bool
    private let isInlineEffect: Bool
    @StateObject private var sceneHolder = PondSceneCache.shared
    @State private var isSceneReady = false
    @State private var activeSurfacedItem: SharePoolItem? = nil
    @ObservedObject private var poolStorage = NovelSharePoolStorage.shared
    @State private var poolNotice: String?
    
    public init(isPresented: Binding<Bool>, isInlineEffect: Bool = false) {
        self._isPresented = isPresented
        self.isInlineEffect = isInlineEffect
    }
    
    private var pondInk: Color {
        Color(uiColor: colorScheme == .dark ? DSTheme.InkPond.pearl : DSTheme.InkPond.ink)
    }

    public var body: some View {
        ZStack {
            // 1. 3D 水墨荷塘全景视图
            if let pond = sceneHolder.pondScene {
            LotusPondSceneView(pondScene: pond) {
                withAnimation(.easeOut(duration: DSTheme.InkPond.pondRevealDuration)) { isSceneReady = true }
                if isInlineEffect { pond.triggerWindGust() }
            }
                .opacity(isSceneReady ? 1 : 0)
                .ignoresSafeArea(edges: isInlineEffect ? [] : .all)
                .mask {
                    if isInlineEffect {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: DSTheme.InkPond.inlinePondFadeFraction),
                            .init(color: .black, location: 1 - DSTheme.InkPond.inlinePondFadeFraction),
                            .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    } else { Rectangle() }
                }
                .clipped()
            } else {
                ProgressView("荷塘正在展开…")
                    .foregroundStyle(DSTheme.Colors.primaryText)
            }

            if !isInlineEffect {
            // 2. 顶部微透水墨导航栏
            VStack {
                HStack(alignment: .center) {
                    Button {
                        isPresented = false
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 14, weight: .bold))
                            Text("返回")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .background(Capsule().fill(Color.black.opacity(0.42)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    
                    Spacer()
                    
                    VStack(spacing: 2) {
                        Text("水墨分享池")
                            .font(.system(size: 17, weight: .bold, design: .serif))
                            .foregroundStyle(pondInk)
                        Text("荷风竹露 · 锦鳞游墨")
                            .font(.system(size: 10, weight: .medium, design: .serif))
                            .foregroundStyle(pondInk.opacity(0.72))
                    }

                    Spacer()
                    

                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                
                Spacer()
                
                HStack(spacing: 8) {
                    Image(systemName: "hand.tap.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(red: 0.35, green: 0.82, blue: 0.72))
                    Text("轻触水面泛起墨晕，静候书页自池底浮出 · 拾得一纸温存")
                        .font(.system(size: 12, weight: .medium, design: .serif))
                        .foregroundStyle(Color.white.opacity(0.92))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(
                    Capsule()
                        .fill(Color.black.opacity(0.48))
                        .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 0.8))
                )
                .padding(.bottom, 28)
            }
            
            }
            if isInlineEffect {
                VStack {
                    HStack(spacing: DSTheme.Spacing.sm) {
                        Spacer()

                        Button {
                            withAnimation(.easeInOut(duration: 0.45)) { isPresented = false }
                        } label: {
                            Image(systemName: "xmark")
                                .frame(width: DSTheme.NovelSpeech.toolbarSide, height: DSTheme.NovelSpeech.toolbarSide)
                                .nativeHeaderControlGlass(in: Circle())
                        }
                        .accessibilityLabel("收起分享池")
                    }
                    .font(.system(size: DSTheme.NovelSpeech.toolbarFont, weight: .semibold))
                    .foregroundStyle(DSTheme.Colors.primaryText)
                    .buttonStyle(HeaderGlassPressButtonStyle())
                    .padding(DSTheme.Spacing.md)
                    Spacer()
                }
            }
            if let item = activeSurfacedItem {
                NovelSharePoolCardView(item: item) {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        activeSurfacedItem = nil
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let notice = poolNotice {
                VStack(spacing: DSTheme.Spacing.sm) {
                    Text(notice).font(.caption).multilineTextAlignment(.center)
                    Button(poolStorage.isRefreshing ? "加载中…" : "刷新分享池") {
                        Task {
                            await poolStorage.refresh()
                            poolNotice = poolStorage.errorMessage
                        }
                    }
                    .disabled(poolStorage.isRefreshing)
                }
                .foregroundStyle(DSTheme.Colors.primaryText)
                .padding(DSTheme.Spacing.md)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.card))
                .padding(DSTheme.Spacing.md)
            }
        }
        .enableGlobalAdaptiveHighRefresh()
        .task {
            sceneHolder.isVisible = true
            await sceneHolder.prepare()
            guard !Task.isCancelled, let pond = sceneHolder.pondScene else { return }
            pond.onPoolUnavailable = {
                poolNotice = poolStorage.isRefreshing ? "正在加载分享书页…" :
                    (poolStorage.errorMessage ?? "池中还没有分享，先投递一张书页吧。")
            }
            pond.onPageSurfaced = { item in
                withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { activeSurfacedItem = item }
            }
            await poolStorage.refresh()
            guard !Task.isCancelled else { return }
            poolNotice = poolStorage.errorMessage
        }
        .onDisappear {
            sceneHolder.isVisible = false
            sceneHolder.pondScene?.endPresentation()
            isSceneReady = false
        }
    }
}

// MARK: - 8. 分享完成后的宣纸入池：复用主页荷塘、纸面与水波
public struct NovelSharePoolPaperPlaneView: View {
    public let item: SharePoolItem
    public let onFinished: () -> Void
    @Environment(\.phoneLayout) private var phoneLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var sceneCache = PondSceneCache.shared
    @State private var isReady = false
    @State private var isConfigured = false
    @State private var hasStarted = false
    @State private var isComplete = false
    @State private var didFinish = false
    @State private var caption = "正在展开荷塘…"

    @MainActor
    static func prewarmScene() async {
        await PondSceneCache.shared.prepare()
    }

    public init(item: SharePoolItem, onFinished: @escaping () -> Void) {
        self.item = item
        self.onFinished = onFinished
    }

    public var body: some View {
        GeometryReader { geometry in
            ZStack {
                // A translucent vignette preserves the reader beneath the feathered scene.
                DSTheme.Colors.background.opacity(DSTheme.InkPond.deliveryBackdropOpacity)
                    .contentShape(Rectangle())
                if let pond = sceneCache.pondScene, isConfigured {
                    LotusPondSceneView(pondScene: pond, allowsWaterInteraction: false) {
                        guard !hasStarted, !didFinish else { return }
                        hasStarted = true
                        withAnimation(.easeOut(duration: DSTheme.InkPond.pondRevealDuration)) { isReady = true }
                        pond.deliverPage(item, reduceMotion: reduceMotion, onStage: { caption = $0 }) {
                            withAnimation(.easeInOut(duration: DSTheme.InkPond.pondRevealDuration)) { isComplete = true }
                        }
                    }
                    .opacity(isReady ? 1 : 0)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: DSTheme.InkPond.inlinePondFadeFraction),
                            .init(color: .black, location: 1 - DSTheme.InkPond.inlinePondFadeFraction),
                            .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                } else { ProgressView().accessibilityLabel("正在展开荷塘") }

                VStack {
                    HStack {
                        Spacer()
                        Button(action: finish) {
                            Image(systemName: "xmark")
                                .font(.system(size: DSTheme.NovelSpeech.toolbarFont, weight: .semibold))
                                .frame(width: DSTheme.NovelSpeech.toolbarSide, height: DSTheme.NovelSpeech.toolbarSide)
                                .nativeHeaderControlGlass(in: Circle())
                        }
                        .buttonStyle(HeaderGlassPressButtonStyle())
                        .accessibilityLabel("结束入池动画，分享已保存")
                    }
                    Spacer()
                    Label(caption, systemImage: isComplete ? "checkmark.circle" : "leaf")
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: DSTheme.InkPond.deliveryCaptionWidth)
                        .padding(DSTheme.Spacing.md)
                        .background(.regularMaterial, in: Capsule())
                        .accessibilityLabel(caption)
                }
                .foregroundStyle(DSTheme.Colors.primaryText)
                .padding(.horizontal, DSTheme.Spacing.md)
                .padding(.top, max(geometry.safeAreaInsets.top, phoneLayout.safeTop) + DSTheme.Spacing.md)
                .padding(.bottom, max(geometry.safeAreaInsets.bottom, phoneLayout.safeBottom) + DSTheme.Spacing.md)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
        .enableGlobalAdaptiveHighRefresh()
        .task {
            sceneCache.isVisible = true
            await sceneCache.prepare()
            guard !Task.isCancelled, !didFinish, let pond = sceneCache.pondScene else { return }
            // Include the real paper texture/shader in SceneKit's preparation before the reveal.
            pond.prepareDeliveryPage(item)
            isConfigured = true
        }
        .task(id: isComplete) {
            guard isComplete else { return }
            do { try await Task.sleep(for: .seconds(DSTheme.InkPond.deliveryResultDuration)) }
            catch { return }
            finish()
        }
        .onDisappear {
            sceneCache.isVisible = false
            sceneCache.pondScene?.endPresentation()
        }
    }

    private func finish() {
        guard !didFinish else { return }
        didFinish = true
        onFinished()
    }
}
