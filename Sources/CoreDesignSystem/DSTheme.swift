import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// 全局设计系统规范：颜色、间距、圆角与排版
public enum DSTheme {
    // HOME-GLASS-PRESS-V1: Visual press feedback never changes the control's layout bounds.
    public enum GlassPress {
        public static let scale: CGFloat = 0.96
        public static let brightness: Double = 0.045
        public static let response: Double = 0.24
        public static let damping: Double = 0.76
    }
    // NOVEL-SELECTION-V1: Selection interaction tolerances, in points/seconds.
    public enum NovelSelection {
        public static let canvasTopInset: CGFloat = 18
        public static let movementTolerance: CGFloat = 0.5
        public static let handleHitRadius: CGFloat = 24
        public static let releaseSuppression: TimeInterval = 0.12
    }
    // READER-SWIPE-V1: Full-page swipes; keep vertical motion and selection intentional.
    public enum NovelPageGesture {
        public static let longPressMovement: CGFloat = 10
        public static let swipeRecognitionDistance: CGFloat = 12
        public static let swipeCommitDistance: CGFloat = 20
        public static let horizontalDominance: CGFloat = 1.2
    }
    public enum NovelReadingRecords {
        public static let sortButtonWidth: CGFloat = 64
        public static let sortButtonHeight: CGFloat = 32
        public static let notePopoverWidth: CGFloat = 260
        public static let notePopoverHalfHeight: CGFloat = 88
        public static let notePopoverLineLimit = 3
        public static let tabTopInset: CGFloat = 18
        public static let tabBottomInset: CGFloat = 6
        public static let noteLineRange = 4...8
        public static let excerptCharacterLimit = 80
        public static let bookmarkPullResistance: CGFloat = 0.65
        public static let ribbonMinimumLength: CGFloat = 22
        public static let ribbonMaximumLength: CGFloat = 70
        public static let previewHorizontalInset: CGFloat = 24
        public static let previewParagraphSpacing: CGFloat = 20
        public static let previewContextOpacity: Double = 0.86
        public static let previewRuleOpacity: Double = 0.55
        public static let previewRuleWidth: CGFloat = 2
        public static let bookmarkMarkerWidth: CGFloat = 16
        public static let bookmarkMarkerHeight: CGFloat = 34
        public static let bookmarkMarkerTrailing: CGFloat = 16
        public static let contextRadius = 1200
        public static let contextLineSpacing: CGFloat = 8
        public static let contextNoteHeight: CGFloat = 140
        public static let bookmarkPullDistance: CGFloat = 72
        public static let bookmarkPullDominance: CGFloat = 1.5
        public static let bookmarkFeedbackSeconds: Double = 1.6
    }
    public enum NovelBackground {
        public static let dotSide: CGFloat = 24
        public static let iconSize: CGFloat = 14
        public static let spectrumHeight: CGFloat = 210
        public static let gridColumns = 12
        public static let gridRows = 9
        public static let loupeSide: CGFloat = 64
        public static let loupeOffset: CGFloat = 80
        public static let samplerBorder: CGFloat = 3
        public static let sliderSide: CGFloat = 32
        public static let sliderTrackHeight: CGFloat = 10
        public static let channelFieldWidth: CGFloat = 52
        public static let paletteIconSide: CGFloat = 18
        public static let scrollInset: CGFloat = 3
        public static let scrollHeight: CGFloat = 30
        public static let paintColors: [Color] = [
            Color(red: 0.98, green: 0.30, blue: 0.33),
            Color(red: 1, green: 0.72, blue: 0.16),
            Color(red: 0.25, green: 0.78, blue: 0.44),
            Color(red: 0.23, green: 0.63, blue: 1),
            Color(red: 0.68, green: 0.38, blue: 0.95)
        ]
        public static let selectedBorder: CGFloat = 2.5
        public static let border: CGFloat = 1
        public static let paletteHeight: CGFloat = 580
        public static let imageMaxPixels = 2048
        public static let imageVeilOpacity: Double = 0.18
    }
    // NOVEL-ANNOTATION-WAVE-V1: Small trailing symbols scale with reader text without repagination.
    public enum NovelAnnotationMark {
        public static let symbolRatio: CGFloat = 0.6
        public static let gapRatio: CGFloat = 0.06
        public static let waveOffsetRatio: CGFloat = 0.2
        public static let wavelengthRatio: CGFloat = 0.32
        public static let amplitudeRatio: CGFloat = 0.07
        public static let strokeRatio: CGFloat = 0.065
        public static let edgeInset: CGFloat = 1
        public static let hitInset: CGFloat = 3
    }

    public enum NovelUnderlineIcon {
        public static let width: CGFloat = 21
        public static let height: CGFloat = 13
        public static let wavelength: CGFloat = 7
        public static let controlAmplitude: CGFloat = 4
        public static let lineWidth: CGFloat = 1.6
    }
    // NOVEL-SELECTION-MENU-V1: Keep all five actions on one line when ruby is available.
    public enum NovelSelectionMenu {
        public static let fontSize: CGFloat = 12
        public static let compactFontSize: CGFloat = 11
        public static let labelSpacing: CGFloat = 4
        public static let compactLabelSpacing: CGFloat = 3
        public static let itemSpacing: CGFloat = 5
        public static let compactItemSpacing: CGFloat = 3
        public static let buttonHorizontalInset: CGFloat = 10
        public static let compactButtonHorizontalInset: CGFloat = 6
        public static let horizontalInset: CGFloat = 8
        public static let compactHorizontalInset: CGFloat = 6
    }
    // NOVEL-EDIT-WINDOW-V1: Compact native sheets for correction and ruby editing.
    public enum NovelSpeech {
        public static let toolbarSide: CGFloat = 38
        public static let toolbarFont: CGFloat = 16
        public static let panelWidth: CGFloat = 300
        public static let panelHeight: CGFloat = 290
        public static let speedRange: ClosedRange<Double> = 0.5...2
        public static let speedStep: Double = 0.1
        public static let defaultSpeed: Double = 1
        public static let utteranceLength = 400
        public static let startupTimeoutSeconds: Double = 12
        public static let voiceLoadTimeoutSeconds: Double = 10
    }

    public enum NovelEditWindow {
        // NOVEL-RUBY-COMPACT-V1: Compact ruby editor, independent of the square correction dialog.
        public static let rubyWidth: CGFloat = 244
        public static let rubyCompactHeight: CGFloat = 88
        public static let rubyExistingHeight: CGFloat = 132
        public static let rubyInset: CGFloat = 12
        public static let rubyCharacterSide: CGFloat = 32
        public static let rubyCharacterFont: CGFloat = 24
        public static let rubyActionHeight: CGFloat = 32
        public static let rubyFieldVerticalInset: CGFloat = 4
        public static let rubyDetailWidth: CGFloat = 184
        public static let rubyPopoverOffset: CGFloat = 44
        public static let noteQuoteLineLimit = 3
        public static let noteInputLineRange = 2...5
        public static let correctionSide: CGFloat = 300
        public static let screenInset: CGFloat = 20
        public static func backdrop(_ scheme: ColorScheme) -> Color {
            Color.black.opacity(scheme == .dark ? 0.4 : 0.18)
        }
        public static let detailWidth: CGFloat = 224
        public static let detailInset: CGFloat = 10
        public static let detailSpacing: CGFloat = 6
        public static let detailRadius: CGFloat = 14
        public static let correctionHeight: CGFloat = 300
        public static let rubyHeight: CGFloat = 190
        public static let rubyEditHeight: CGFloat = 240
        public static let cornerRadius: CGFloat = 24
        public static let contentInset: CGFloat = 20
        public static let spacing: CGFloat = 12
        public static let smallSpacing: CGFloat = 6
        public static let fieldInset: CGFloat = 12
        public static let fieldRadius: CGFloat = 12
        public static let characterSize: CGFloat = 52
        public static let characterFontSize: CGFloat = 30
        public static let fontSize: CGFloat = 16
        public static let captionFontSize: CGFloat = 12
        public static let actionHeight: CGFloat = 44
    }
    public enum NovelShareActions {
        public static let height: CGFloat = 48
        public static let iconSide: CGFloat = 48
        public static let iconSize: CGFloat = 15
        public static let fontSize: CGFloat = 14
        public static let gap: CGFloat = 8
        public static let labelGap: CGFloat = 6
        public static let inset: CGFloat = 20
        public static let bottomInset: CGFloat = 36
        public static let cornerRadius: CGFloat = 16
        public static let borderWidth: CGFloat = 1
        public static let poolStart = Color(red: 0.10, green: 0.75, blue: 0.85)
        public static let poolEnd = Color(red: 0.05, green: 0.58, blue: 0.72)
        public static let poolForeground = Color.white
    }

    public enum NovelAncientPage {
        public static let maxWidth: CGFloat = 332
        public static let margin: CGFloat = 46
        public static let inset: CGFloat = 24
        public static let spacing: CGFloat = 16
        public static let lineSpacing: CGFloat = 9
        public static let titleSize: CGFloat = 20
        public static let textSize: CGFloat = 17
        public static let noteSize: CGFloat = 14
        public static let captionSize: CGFloat = 11
        public static let actionSize: CGFloat = 12
        public static let shadowRadius: CGFloat = 10
        public static let backdropOpacity: Double = 0.28
        public static let dayPaper = Color(red: 0.97, green: 0.94, blue: 0.85)
        public static let nightPaper = Color(red: 0.18, green: 0.165, blue: 0.14)
        public static let dayInk = Color(red: 0.20, green: 0.17, blue: 0.13)
        public static let nightInk = Color(red: 0.90, green: 0.87, blue: 0.79)
        public static let daySeal = Color(red: 0.63, green: 0.24, blue: 0.20)
        public static let nightSeal = Color(red: 0.85, green: 0.48, blue: 0.40)
    }

    public enum NovelShareDeck {
        public static let dragDistance: CGFloat = 4
        public static let directionRatio: CGFloat = 1.1
        public static let commentPull: CGFloat = 24
        public static let controlsHeight: CGFloat = 156
        public static let replyBar: CGFloat = 2
        public static let swipeFraction: CGFloat = 0.27
        public static let predictionWeight: CGFloat = 0.25
        public static let rotation: Double = 8
        public static let exitDuration: Double = 0.25
        public static let stackOffset: CGFloat = 8
        public static let stackAngle: Double = 0.8
        public static let stampSize: CGFloat = 30
        public static let stampInset: CGFloat = 18
        public static let stampBorder: CGFloat = 2
    }

    // NOVEL-TEXT-THEME-V1: Text controls follow the reader's own day/night setting.
    public enum NovelTextControls {
        public static let foreground = Color.primary
        public static let separator = Color.primary.opacity(0.18)
        public static let buttonFill = Color.primary.opacity(0.07)
        public static let border = Color.primary.opacity(0.12)
        public static let shadow = Color.black.opacity(0.16)
        public static let destructive = Color.red
        public static func correction(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color(red: 1, green: 0.72, blue: 0.22) : Color(red: 0.57, green: 0.32, blue: 0.02)
        }
        public static func ruby(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color(red: 0.50, green: 0.75, blue: 1) : Color(red: 0.12, green: 0.37, blue: 0.68)
        }
        public static func share(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color(red: 0.20, green: 0.85, blue: 0.95) : Color(red: 0.02, green: 0.40, blue: 0.46)
        }
    }
    // VIDEO-MENU-PREVIEW-V4: Keep the thumbnail concentric with the selected card.
    public enum VideoGroupStyle {
        public static let initialSheetHeight: CGFloat = 388
        public static let stackTopInset: CGFloat = 12
        public static let accent = Color.teal
        public static let completed = Color.green
        public static let resume = Color.blue
        public static let badgeFill = Color.primary.opacity(0.06)
        public static let border = Color.primary.opacity(0.12)
    }

    public enum VideoGroupingDrag {
        public static let targetBorder: CGFloat = 2
        public static let namingDelay: Double = 0.3
    }

    public enum VideoCard {
        public static let contentInset: CGFloat = 6
        public static let cornerRadius: CGFloat = 15
        public static let thumbnailCornerRadius: CGFloat = 10
        public static let previewCornerRadius = cornerRadius
        public static let previewThumbnailCornerRadius = previewCornerRadius - contentInset
    }
    #if canImport(UIKit)
    // INK-POND-V2: Matte mineral pigments and natural scene dimensions.
    public enum InkPond {
        // PAINTED-POND-V3: Contact baselines measured against the transparent source canvases.
        public static let lotusBaseline: CGFloat = 0.31
        public static let frogBaseline: CGFloat = 0.362
        public static let frogWidth: CGFloat = 0.56
        public static let leafNavelX: CGFloat = 0.314
        public static let leafNavelZ: CGFloat = 0.24
        public static let paintNightMultiplier = UIColor(white: 0.80, alpha: 1)

        public static let rootDepth: Float = -0.95
        public static let stem = UIColor(red: 0.20, green: 0.30, blue: 0.18, alpha: 1)
        public static let ink = UIColor(red: 0.035, green: 0.045, blue: 0.04, alpha: 1)
        public static let pearlShade = UIColor(red: 0.60, green: 0.65, blue: 0.60, alpha: 1)
        public static let pearl = UIColor(red: 0.94, green: 0.94, blue: 0.85, alpha: 1)
        public static let goldShade = UIColor(red: 0.48, green: 0.31, blue: 0.07, alpha: 1)
        public static let gold = UIColor(red: 0.87, green: 0.66, blue: 0.19, alpha: 1)
        public static let goldLight = UIColor(red: 0.97, green: 0.87, blue: 0.50, alpha: 1)
        public static let dew = UIColor(red: 0.84, green: 0.93, blue: 0.88, alpha: 0.65)
        public static let waterline = UIColor(red: 0.67, green: 0.78, blue: 0.70, alpha: 0.60)
        public static let softHighlight = UIColor(white: 0.08, alpha: 1)
        // POND-V6: Water waves render at 35; the painted canopy always sits above them.
        public static let foliageRenderOrder = 50
        public static let foliageDetailRenderOrder = 60
        public static let insectRenderOrder = 70
        public static let fishTurnDuration: Double = 1.4
        public static let fishBodyThickness: Float = 0.13
        public static let fishTailWaveStrength: Float = 0.012
        public static let inlinePondFadeFraction: CGFloat = 0.22
        // POND-V8: Keep the submerged sheet fish-sized; enlarge only after complete clearance.
        public static let floatingPageWidth: CGFloat = 1.8
        public static let floatingPageHeight: CGFloat = 2.4
        public static let floatingPageClearance: Float = 0.04
        public static let pageFloatDuration: Double = 2.0
        public static let pageRiseDuration: Double = 0.85
        public static let pageFlightDuration: Double = 0.85
        public static let pondRevealDuration: Double = 0.3
        public static let pondTextureSide: CGFloat = 768
        public static let deliveryHoldDuration: Double = 0.25
        public static let deliveryCrumpleDuration: Double = 0.85
        public static let crumpledPaperRadius: Float = 0.32
        public static let deliveryFlightDuration: Double = 0.75
        public static let deliveryFloatDuration: Double = 0.28
        public static let deliverySinkDuration: Double = 0.85
        public static let deliveryResultDuration: Double = 0.7
        public static let deliveryCaptionWidth: CGFloat = 320
        public static let deliveryBackdropOpacity: Double = 0.12
        public static let pageTextureSize = CGSize(width: 450, height: 600)
        public static let pageTextureInset: CGFloat = 45
        public static let pageTextureFont: CGFloat = 22
        public static let pageTextureTitleFont: CGFloat = 28
        public static let floatingPagePaper = UIColor(red: 0.97, green: 0.95, blue: 0.90, alpha: 1)
        public static let paintedFishWidth: CGFloat = 1.2
        public static let paintedDragonflyWidth: CGFloat = 0.92
        public static let rippleDayPigment = SIMD3<Float>(0.25, 0.36, 0.31)
        public static let rippleNightPigment = SIMD3<Float>(0.61, 0.71, 0.65)
        public static let waterWashOpacity: CGFloat = 0.12
        public static let paperWater = UIColor(red: 0.92, green: 0.95, blue: 0.90, alpha: 1)
        public static let bedDay = UIColor(red: 0.96, green: 0.96, blue: 0.91, alpha: 1)
        public static let bedNight = UIColor(red: 0.12, green: 0.19, blue: 0.17, alpha: 1)
    }
    #endif

    // MUSIC-QUEUE-V1: Native sheet/list styling with semantic day/night colors.
    public enum MusicQueue {
        public static let artworkSide: CGFloat = 44
        public static let artworkIconSize: CGFloat = 20
        public static let stateIconSize: CGFloat = 18
        public static let stateWidth: CGFloat = 24
        public static let minimumRowHeight: CGFloat = 56
        public static let selectedOpacity: Double = 0.12
    }

    public enum VideoControls {
        // VIDEO-LANDSCAPE-STATUS-V1: A compact overlay above the existing controls.
        public static let statusFont: CGFloat = 11
        public static let statusHeight: CGFloat = 14
        public static let statusTopInset: CGFloat = 2
        public static let statusSpacing: CGFloat = 4
        public static let statusShadowRadius: CGFloat = 2
        // Media overlays retain contrast in both app appearances.
        public static let statusForeground = Color.white
        public static let statusShadow = Color.black.opacity(0.8)
        // VIDEO-CONTROL-GLASS-V3: Single-shell icons and bounded header text.
        public static let compactActionSide: CGFloat = 26
        public static let compactActionFont: CGFloat = 12
        public static let titleInset: CGFloat = 12
        public static let headerHeight: CGFloat = 38
        public static let tileRadius: CGFloat = 13
        public static let recoveryRadius: CGFloat = 14
        public static let optionRadius: CGFloat = 10
        public static let trackRadius: CGFloat = 8
    }

    // PRIVACY-ENTRY-V1: Shared policy entry touch target.
    public enum PolicyLinks {
        public static let minimumHeight: CGFloat = 44
    }

    // [READER-MEDIA-ACTIONS-V2] 正文换片菜单的尺寸统一放在设计系统。
    public enum ReaderVideoMenu {
        public static let width: CGFloat = 320
        public static let maximumListHeight: CGFloat = 360
        public static let rowHeight: CGFloat = 72
    }
    
    // APPLE-PLAYER-V1: Native text subtitle presentation tokens.
    public enum NativeVideo {
        public static let captionFontSize: CGFloat = 18
        public static let captionPadding: CGFloat = 8
        public static let captionBottomInset: CGFloat = 24
    }

    // MARK: - 颜色代号 (Color Tokens)
    public enum Colors {
        public static let accent = Color.accentColor
        public static let novelAccent = Color(red: 0.93, green: 0.65, blue: 0.35)     // 暖琥珀色
        public static let comicAccent = Color(red: 0.72, green: 0.45, blue: 0.95)     // 霓虹紫
        public static let videoAccent = Color(red: 0.20, green: 0.78, blue: 0.75)     // 极光青
        public static let musicAccent = Color(red: 0.98, green: 0.35, blue: 0.52)     // 珊瑚红
        
        #if canImport(UIKit)
        public static let background = Color(uiColor: .systemBackground)
        public static let secondaryBackground = Color(uiColor: .secondarySystemBackground)
        public static let tertiaryBackground = Color(uiColor: .tertiarySystemBackground)
        public static let tertiaryText = Color(uiColor: .tertiaryLabel)
        #elseif canImport(AppKit)
        public static let background = Color(nsColor: .windowBackgroundColor)
        public static let secondaryBackground = Color(nsColor: .controlBackgroundColor)
        public static let tertiaryBackground = Color(nsColor: .underPageBackgroundColor)
        public static let tertiaryText = Color(nsColor: .tertiaryLabelColor)
        #endif
        
        public static let primaryText = Color.primary
        public static let secondaryText = Color.secondary
        
        public static let glassBorder = Color.white.opacity(0.18)
        public static let glassHighlight = Color.white.opacity(0.25)
        
        public static let warning = Color.orange
        public static let error = Color.red
    }
    
    // MARK: - 间距规范 (Spacing Tokens)
    public enum Spacing {
        public static let xxs: CGFloat = 4
        public static let xs: CGFloat = 8
        public static let sm: CGFloat = 12
        public static let md: CGFloat = 16
        public static let lg: CGFloat = 20
        public static let xl: CGFloat = 24
        public static let xxl: CGFloat = 32
    }
    
    // MARK: - 圆角规范 (Corner Radius Tokens)
    public enum CornerRadius {
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let card: CGFloat = 18
        public static let sheet: CGFloat = 26
        public static let pill: CGFloat = 999
    }
}

// MARK: - [IPHONE-LAYOUT-V4: START] 五档逻辑尺寸；测量器仅作背景，不参与页面布局
public struct PhoneLayoutMetrics: Equatable, Sendable {
    public enum Profile: String, Sendable {
        case compact390, standard393, large402, max430, max440
    }

    public let size: CGSize
    public let safeTop: CGFloat
    public let safeBottom: CGFloat
    public let isPhone: Bool
    public let modelIdentifier: String

    public init(size: CGSize, safeTop: CGFloat, safeBottom: CGFloat,
                isPhone: Bool = true, modelIdentifier: String = PhoneLayoutMetrics.hardwareIdentifier) {
        self.size = size
        self.safeTop = safeTop
        self.safeBottom = safeBottom
        self.isPhone = isPhone
        self.modelIdentifier = modelIdentifier
    }

    public static let reference = PhoneLayoutMetrics(size: CGSize(width: 393, height: 852), safeTop: 59, safeBottom: 34)
    public var portraitSize: CGSize { CGSize(width: min(size.width, size.height), height: max(size.width, size.height)) }
    public var profile: Profile {
        switch portraitSize.width {
        case ..<392: return .compact390
        case ..<400: return .standard393
        case ..<420: return .large402
        case ..<436: return .max430
        default: return .max440
        }
    }

    private func value(_ compact: CGFloat, _ standard: CGFloat, _ large: CGFloat, _ max: CGFloat, _ largest: CGFloat) -> CGFloat {
        guard isPhone else { return standard }
        switch profile {
        case .compact390: return compact
        case .standard393: return standard
        case .large402: return large
        case .max430: return max
        case .max440: return largest
        }
    }

    public var contentInset: CGFloat { value(14, 16, 16, 18, 20) }
    public var tabInset: CGFloat { value(18, 20, 20, 22, 24) }
    public var tabHeight: CGFloat { value(56, 58, 58, 60, 60) }
    public var tabCapsuleHeight: CGFloat { tabHeight - 10 }
    public var sparklineWidth: CGFloat { value(44, 48, 48, 52, 54) }
    public var searchPillWidth: CGFloat { value(84, 88, 88, 92, 94) }
    public var floatingVideoWidth: CGFloat { min(value(180, 184, 188, 196, 202), max(portraitSize.width - 32, 1)) }
    public var floatingVideoHeight: CGFloat { floatingVideoWidth * 104 / 184 }
    public var dockedVideoHeight: CGFloat { isPhone ? min(portraitSize.width * 220 / 393, portraitSize.height * 0.30) : 220 }
    public var videoMenuWidth: CGFloat { min(DSTheme.ReaderVideoMenu.width, max(portraitSize.width - 40, 1)) }
    public var videoMenuHeight: CGFloat { min(DSTheme.ReaderVideoMenu.maximumListHeight, max((portraitSize.height - safeTop - safeBottom) * 0.48, 72)) }
    public var videoTileHeight: CGFloat { value(44, 46, 46, 48, 48) }
    public var videoTileGap: CGFloat { value(6, 7, 7, 8, 8) }
    public var musicControlGap: CGFloat { value(24, 28, 28, 32, 34) }
    public var musicPlayDiameter: CGFloat { value(68, 72, 72, 76, 78) }
    public var musicArtworkScale: CGFloat {
        let widthScale = value(0.96, 1, 1.02, 1.06, 1.08)
        let heightScale = max((size.height - safeTop - safeBottom - 440) / 270, 0.72)
        return min(widthScale, heightScale)
    }
    public var comicEdgeTapWidth: CGFloat { value(76, 80, 82, 86, 88) }
    public var verticalComicPageRatio: CGFloat { 0.95 }
    public var landscapeControlInset: CGFloat { max(safeTop + 8, 48) }
    public var videoTopInset: CGFloat { max(safeTop, 44) + 4 }
    public var videoBottomInset: CGFloat { max(safeBottom, 16) }

    // 只对已校准的传统灵动岛画贴边环。iPhone 18 新开孔及未知机型保留两侧按钮，避免套用旧尺寸。
    public var calibratedIslandSize: CGSize? {
        let identifiers: Set<String> = [
            "iPhone15,2", "iPhone15,3", "iPhone15,4", "iPhone15,5",
            "iPhone16,1", "iPhone16,2", "iPhone17,1", "iPhone17,2", "iPhone17,3", "iPhone17,4",
            "iPhone18,1", "iPhone18,2", "iPhone18,3"
        ]
        guard isPhone, identifiers.contains(modelIdentifier) else { return nil }
        return CGSize(width: 126, height: 36.67)
    }
    public var topExclusionWidth: CGFloat { calibratedIslandSize?.width ?? 180 }
    public var topAccessoryCenterY: CGFloat {
        calibratedIslandSize != nil ? (safeTop >= 62 ? 32.17 : 29.33) : max(safeTop / 2, 22)
    }

    // 这里只读取硬件标识，不读取系统灵动岛的活动状态。
    public static let hardwareIdentifier: String = {
        #if canImport(UIKit)
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        #else
        return "unknown"
        #endif
    }()
}

private struct PhoneLayoutEnvironmentKey: EnvironmentKey {
    static let defaultValue = PhoneLayoutMetrics.reference
}

public extension EnvironmentValues {
    var phoneLayout: PhoneLayoutMetrics {
        get { self[PhoneLayoutEnvironmentKey.self] }
        set { self[PhoneLayoutEnvironmentKey.self] = newValue }
    }
}

public extension View {
    func adaptPhoneLayout() -> some View {
        modifier(PhoneLayoutEnvironmentModifier())
    }
}

private struct PhoneLayoutEnvironmentModifier: ViewModifier {
    @State private var metrics = PhoneLayoutMetrics.reference

    func body(content: Content) -> some View {
        content
            .environment(\.phoneLayout, metrics)
            .background {
                #if canImport(UIKit)
                PhoneWindowMetricsReader { measured in
                    if metrics != measured { metrics = measured }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                #endif
            }
    }
}

#if canImport(UIKit)
private struct PhoneWindowMetricsReader: UIViewRepresentable {
    let onChange: (PhoneLayoutMetrics) -> Void

    func makeUIView(context: Context) -> MetricsView {
        let view = MetricsView()
        view.isUserInteractionEnabled = false
        view.onChange = onChange
        return view
    }
    func updateUIView(_ view: MetricsView, context: Context) {
        view.onChange = onChange
        view.publishIfChanged()
    }

    final class MetricsView: UIView {
        var onChange: ((PhoneLayoutMetrics) -> Void)?
        private var lastMetrics: PhoneLayoutMetrics?
        override func didMoveToWindow() { super.didMoveToWindow(); publishIfChanged() }
        override func layoutSubviews() { super.layoutSubviews(); publishIfChanged() }
        override func safeAreaInsetsDidChange() { super.safeAreaInsetsDidChange(); publishIfChanged() }

        func publishIfChanged() {
            guard let window, window.bounds.width > 0, window.bounds.height > 0 else { return }
            let insets = window.safeAreaInsets
            let measured = PhoneLayoutMetrics(size: window.bounds.size, safeTop: insets.top,
                                              safeBottom: insets.bottom, isPhone: UIDevice.current.userInterfaceIdiom == .phone)
            guard measured != lastMetrics else { return }
            lastMetrics = measured
            DispatchQueue.main.async { [weak self] in self?.onChange?(measured) }
        }
    }
}
#endif
// [IPHONE-LAYOUT-V4: END]
