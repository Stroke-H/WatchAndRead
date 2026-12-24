import SwiftUI
import PhotosUI
import Observation
import CoreDesignSystem
#if canImport(UIKit)
import UIKit
import ImageIO

// READER-BACKGROUND-V1: One persisted custom background, shared by all reading modes.
@Observable @MainActor
final class NovelReaderBackgroundStore {
    static let shared = NovelReaderBackgroundStore()
    private(set) var image: UIImage?
    private(set) var usesImage: Bool
    private(set) var color: Color
    private(set) var isDark: Bool
    private(set) var revision = UUID()

    private static var imageURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Novels/ReaderBackground/background.jpg")
    }

    private init() {
        let values = UserDefaults.standard.array(forKey: "novel_custom_background_rgba") as? [Double] ?? [0.96, 0.93, 0.86]
        let rgb = values.count >= 3 ? values : [0.96, 0.93, 0.86]
        color = Color(red: rgb[0], green: rgb[1], blue: rgb[2])
        let savedImage = UserDefaults.standard.bool(forKey: "novel_custom_background_image")
            ? UIImage(contentsOfFile: Self.imageURL.path) : nil
        image = savedImage
        usesImage = savedImage != nil
        isDark = savedImage != nil ? UserDefaults.standard.bool(forKey: "novel_custom_background_dark") : Self.dark(red: rgb[0], green: rgb[1], blue: rgb[2])
    }

    func setColor(_ value: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(value).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
        color = Color(red: r, green: g, blue: b)
        usesImage = false
        isDark = Self.dark(red: r, green: g, blue: b)
        UserDefaults.standard.set([Double(r), Double(g), Double(b)], forKey: "novel_custom_background_rgba")
        UserDefaults.standard.set(false, forKey: "novel_custom_background_image")
        revision = UUID()
    }

    func importPhoto(_ item: PhotosPickerItem) async throws {
        guard let data = try await item.loadTransferable(type: Data.self) else { throw BackgroundError.unreadable }
        let result = try await Task.detached(priority: .userInitiated) {
            try Self.prepareImage(data)
        }.value
        try Task.checkCancellation()
        let destination = Self.imageURL
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try result.data.write(to: destination, options: .atomic)
        image = UIImage(data: result.data)
        usesImage = true
        isDark = result.isDark
        UserDefaults.standard.set(true, forKey: "novel_custom_background_image")
        UserDefaults.standard.set(isDark, forKey: "novel_custom_background_dark")
        revision = UUID()
    }

    private nonisolated static func dark(red: Double, green: Double, blue: Double) -> Bool {
        red * 0.2126 + green * 0.7152 + blue * 0.0722 < 0.5
    }

    private struct PreparedImage: Sendable { let data: Data; let isDark: Bool }
    private nonisolated static func prepareImage(_ data: Data) throws -> PreparedImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: DSTheme.NovelBackground.imageMaxPixels,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary),
              let encoded = UIImage(cgImage: thumbnail).jpegData(compressionQuality: 0.9) else {
            throw BackgroundError.unreadable
        }
        var pixel: [UInt8] = [255, 255, 255, 255]
        let darkImage = pixel.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let rgb = bytes.bindMemory(to: UInt8.self)
            return Self.dark(red: Double(rgb[0]) / 255, green: Double(rgb[1]) / 255, blue: Double(rgb[2]) / 255)
        }
        return PreparedImage(data: encoded, isDark: darkImage)
    }

    private enum BackgroundError: LocalizedError {
        case unreadable
        var errorDescription: String? { "无法读取这张图片，请重新选择。" }
    }
}

struct NovelReaderBackgroundSurface: View {
    let baseColor: Color
    var usesCustom = false
    var body: some View {
        let settings = NovelReaderBackgroundStore.shared
        GeometryReader { proxy in
            // READER-BACKGROUND-EXIT-V1: Photo and color are exclusive surfaces.
            // An unrelated saved color must never show through a fading photo.
            Group {
                if usesCustom, settings.usesImage, let image = settings.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .overlay {
                            (settings.isDark ? Color.black : Color.white)
                                .opacity(DSTheme.NovelBackground.imageVeilOpacity)
                        }
                } else {
                    baseColor
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .compositingGroup()
        .allowsHitTesting(false)
    }
}

// READER-BACKGROUND-CONTROLS-V3: Palette silhouette with five independent paint colors.
private struct NovelMulticolorPaletteIcon: View {
    var body: some View {
        Canvas { context, size in
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: x * size.width, y: y * size.height)
            }
            var palette = Path()
            palette.move(to: point(0.51, 0.04))
            palette.addCurve(to: point(0.04, 0.51), control1: point(0.25, 0.04), control2: point(0.04, 0.24))
            palette.addCurve(to: point(0.47, 0.96), control1: point(0.04, 0.78), control2: point(0.23, 0.96))
            palette.addCurve(to: point(0.65, 0.75), control1: point(0.67, 0.96), control2: point(0.68, 0.87))
            palette.addCurve(to: point(0.76, 0.59), control1: point(0.60, 0.62), control2: point(0.64, 0.57))
            palette.addCurve(to: point(0.96, 0.43), control1: point(0.91, 0.64), control2: point(0.98, 0.56))
            palette.addCurve(to: point(0.51, 0.04), control1: point(0.94, 0.20), control2: point(0.72, 0.04))
            palette.closeSubpath()
            palette.addEllipse(in: CGRect(x: size.width * 0.32, y: size.height * 0.65,
                                          width: size.width * 0.17, height: size.height * 0.17))
            context.fill(palette, with: .color(DSTheme.NovelTextControls.foreground), style: FillStyle(eoFill: true))
            let spots: [CGPoint] = [point(0.23, 0.49), point(0.28, 0.28), point(0.49, 0.20), point(0.70, 0.25), point(0.81, 0.43)]
            let diameter = size.width * 0.16
            for (index, center) in spots.enumerated() {
                let dot = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
                context.fill(Path(ellipseIn: dot), with: .color(DSTheme.NovelBackground.paintColors[index]))
            }
        }
        .accessibilityHidden(true)
    }
}

struct NovelCustomBackgroundButton: View {
    let isSelected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            NovelMulticolorPaletteIcon()
                .frame(width: DSTheme.NovelBackground.paletteIconSide, height: DSTheme.NovelBackground.paletteIconSide)
                .frame(width: DSTheme.NovelBackground.dotSide, height: DSTheme.NovelBackground.dotSide)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(isSelected ? DSTheme.Colors.novelAccent : DSTheme.NovelTextControls.separator,
                                              lineWidth: isSelected ? DSTheme.NovelBackground.selectedBorder : DSTheme.NovelBackground.border))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("自定义阅读背景")
    }
}

struct NovelCustomBackgroundSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var color = NovelReaderBackgroundStore.shared.color
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showsEyedropper = false
    let samplingImage: UIImage?
    let onApply: () -> Void

    var body: some View {
        let loading = isLoading
        NavigationStack {
            VStack(spacing: DSTheme.Spacing.md) {
                NovelBackgroundColorPalette(color: $color)
                PhotosPicker(selection: $selectedPhoto, matching: .images, photoLibrary: .shared()) {
                    HStack(spacing: DSTheme.Spacing.sm) {
                        Image(systemName: "photo")
                        Text("自定义背景")
                        Spacer()
                        if loading { ProgressView() } else { Image(systemName: "chevron.right") }
                    }
                    .padding(DSTheme.Spacing.md)
                    .foregroundStyle(DSTheme.Colors.primaryText)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.card))
                }
                .disabled(isLoading)
                .padding(.horizontal, DSTheme.Spacing.md)
                .padding(.bottom, DSTheme.Spacing.md)
            }
            .navigationTitle("自定义背景")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItemGroup(placement: .confirmationAction) {
                    Button {
                        showsEyedropper = true
                    } label: {
                        Image(systemName: "eyedropper")
                    }
                    .accessibilityLabel("从当前画面吸取颜色")
                    .disabled(isLoading || samplingImage == nil)
                    Button("完成") {
                        NovelReaderBackgroundStore.shared.setColor(color)
                        onApply()
                        dismiss()
                    }.disabled(isLoading)
                }
            }
        }
        .presentationDetents([.height(DSTheme.NovelBackground.paletteHeight)])
        .presentationDragIndicator(.visible)
        .fullScreenCover(isPresented: $showsEyedropper) {
            if let samplingImage {
                NovelBackgroundColorSampler(image: samplingImage) { sampled in
                    color = sampled
                }
            }
        }
        .task(id: selectedPhoto) {
            guard let selectedPhoto else { return }
            isLoading = true
            defer { isLoading = false }
            do {
                try await NovelReaderBackgroundStore.shared.importPhoto(selectedPhoto)
                onApply()
                dismiss()
            } catch is CancellationError {
                // Dismissing the sheet cancels an unfinished import.
            } catch {
                errorMessage = error.localizedDescription
                self.selectedPhoto = nil
            }
        }
        .alert("背景导入失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("确定", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }
}

// READER-BACKGROUND-V2: Public, app-owned controls avoid modifying UIKit's private picker hierarchy.
private struct NovelBackgroundColorPalette: View {
    @Binding var color: Color
    @State private var selectedTab = 0
    private var components: (h: CGFloat, s: CGFloat, b: CGFloat) {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return (h, s, b)
    }
    var body: some View {
        VStack(spacing: DSTheme.Spacing.md) {
            Picker("选色方式", selection: $selectedTab) {
                Text("网格").tag(0)
                Text("光谱").tag(1)
                Text("滑块").tag(2)
            }
            .pickerStyle(.segmented)
            Group {
                switch selectedTab {
                case 0: colorGrid
                case 1: spectrum
                default: colorSliders
                }
            }
            .frame(height: DSTheme.NovelBackground.spectrumHeight)
            HStack {
                RoundedRectangle(cornerRadius: DSTheme.CornerRadius.sm)
                    .fill(color)
                    .frame(width: DSTheme.NovelBackground.dotSide, height: DSTheme.NovelBackground.dotSide)
                    .overlay(RoundedRectangle(cornerRadius: DSTheme.CornerRadius.sm).strokeBorder(DSTheme.NovelTextControls.separator))
                Text(hexColor)
                    .font(.system(.subheadline, design: .monospaced))
                    .foregroundStyle(DSTheme.Colors.secondaryText)
                Spacer()
            }
        }
        .padding(.horizontal, DSTheme.Spacing.md)
        .padding(.top, DSTheme.Spacing.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var colorGrid: some View {
        GeometryReader { proxy in
            let columns = DSTheme.NovelBackground.gridColumns
            let rows = DSTheme.NovelBackground.gridRows
            VStack(spacing: 0) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<columns, id: \.self) { column in
                            let swatch = gridColor(row: row, column: column)
                            Button { color = swatch } label: {
                                Rectangle().fill(swatch)
                                    .frame(width: proxy.size.width / CGFloat(columns), height: proxy.size.height / CGFloat(rows))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("颜色，\(row + 1) 行 \(column + 1) 列")
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DSTheme.CornerRadius.sm))
        }
    }

    private func gridColor(row: Int, column: Int) -> Color {
        let columnFraction = Double(column) / Double(DSTheme.NovelBackground.gridColumns - 1)
        if row == 0 { return Color(white: 1 - columnFraction) }
        let fraction = Double(row - 1) / Double(DSTheme.NovelBackground.gridRows - 2)
        return Color(hue: columnFraction, saturation: min(1, 0.2 + fraction * 1.6), brightness: min(1, 1.7 - fraction))
    }

    private var spectrum: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 1, brightness: 1) }, startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: DSTheme.CornerRadius.sm))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                color = Color(hue: min(max(value.location.x / max(proxy.size.width, 1), 0), 1),
                              saturation: min(max(value.location.y / max(proxy.size.height, 1), 0), 1), brightness: components.b)
            })
            .accessibilityLabel("光谱选色区域")
        }
        .overlay(alignment: .bottom) {
            // Brightness remains adjustable without leaving the spectrum tab.
            Slider(value: Binding(get: { Double(components.b) }, set: {
                color = Color(hue: components.h, saturation: components.s, brightness: $0)
            }), in: 0...1)
            .accessibilityLabel("亮度")
            .padding(DSTheme.Spacing.sm)
            .background(.regularMaterial)
        }
    }

    private var colorSliders: some View {
        VStack(spacing: DSTheme.Spacing.sm) {
            channelSlider("红色", index: 0)
            channelSlider("绿色", index: 1)
            channelSlider("蓝色", index: 2)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
    private var rgb: [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [Double(r), Double(g), Double(b)]
    }
    private var hexColor: String {
        String(format: "#%02X%02X%02X", Int((rgb[0] * 255).rounded()), Int((rgb[1] * 255).rounded()), Int((rgb[2] * 255).rounded()))
    }
    private func channelSlider(_ title: String, index: Int) -> some View {
        let binding = Binding<Double>(get: { rgb[index] }, set: { value in
            var channels = rgb
            channels[index] = min(max(value, 0), 1)
            color = Color(red: channels[0], green: channels[1], blue: channels[2])
        })
        return VStack(alignment: .leading, spacing: DSTheme.Spacing.xs) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(DSTheme.Colors.secondaryText)
            HStack(spacing: DSTheme.Spacing.md) {
                NativeBackgroundRGBSlider(value: binding,
                                          startColor: channelColor(index: index, value: 0),
                                          endColor: channelColor(index: index, value: 1))
                    .frame(height: DSTheme.NovelBackground.sliderSide)
                    .accessibilityLabel(title)
                TextField(title, value: Binding<Double>(get: { (binding.wrappedValue * 255).rounded() }, set: {
                    binding.wrappedValue = min(max($0, 0), 255) / 255
                }), format: .number.precision(.fractionLength(0)).grouping(.never))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .monospacedDigit()
                    .font(.body)
                    .frame(width: DSTheme.NovelBackground.channelFieldWidth, height: DSTheme.NovelBackground.sliderSide)
                    .background(DSTheme.NovelTextControls.buttonFill,
                                in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.sm))
                    .accessibilityLabel("\(title)数值，0 至 255")
            }
        }
    }

    private func channelColor(index: Int, value: Double) -> Color {
        var channels = rgb
        channels[index] = value
        return Color(red: channels[0], green: channels[1], blue: channels[2])
    }
}

// READER-PALETTE-SLIDERS-V2: Native slider thumbs and input behavior over full RGB gradients.
private struct NativeBackgroundRGBSlider: UIViewRepresentable {
    @Binding var value: Double
    let startColor: Color
    let endColor: Color

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }
    func makeUIView(context: Context) -> BackgroundGradientSlider {
        let slider = BackgroundGradientSlider()
        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return slider
    }
    func updateUIView(_ slider: BackgroundGradientSlider, context: Context) {
        context.coordinator.value = $value
        slider.value = Float(value)
        slider.setColors(start: UIColor(startColor), end: UIColor(endColor))
    }
    @MainActor final class Coordinator: NSObject {
        var value: Binding<Double>
        init(value: Binding<Double>) { self.value = value }
        @objc func changed(_ slider: UISlider) { value.wrappedValue = Double(slider.value) }
    }
}

private final class BackgroundGradientSlider: UISlider {
    private let spectrum = CAGradientLayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }
    private func configure() {
        spectrum.startPoint = CGPoint(x: 0, y: 0.5)
        spectrum.endPoint = CGPoint(x: 1, y: 0.5)
        spectrum.cornerRadius = DSTheme.NovelBackground.sliderTrackHeight / 2
        layer.insertSublayer(spectrum, at: 0)
        let clearTrack = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
        setMinimumTrackImage(clearTrack, for: .normal)
        setMaximumTrackImage(clearTrack, for: .normal)
    }
    func setColors(start: UIColor, end: UIColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spectrum.colors = [start.cgColor, end.cgColor]
        CATransaction.commit()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let track = trackRect(forBounds: bounds)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spectrum.frame = CGRect(x: track.minX, y: track.midY - DSTheme.NovelBackground.sliderTrackHeight / 2,
                                width: track.width, height: DSTheme.NovelBackground.sliderTrackHeight)
        CATransaction.commit()
    }
}

@MainActor
enum NovelBackgroundSnapshot {
    static func capture() -> UIImage? {
        guard let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
              let window = scene.windows.first(where: \.isKeyWindow) else { return nil }
        return UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
    }
}

private struct NovelBackgroundColorSampler: View {
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    let onSelect: (Color) -> Void
    @State private var location: CGPoint?
    @State private var sampled = Color.white

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Image(uiImage: image).resizable().frame(width: proxy.size.width, height: proxy.size.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        location = value.location
                        sampled = sample(at: value.location, size: proxy.size)
                    })
                if let location {
                    Image(systemName: "plus")
                        .foregroundStyle(sampled)
                        .shadow(color: DSTheme.NovelTextControls.shadow, radius: DSTheme.Spacing.xs)
                        .position(location)
                        .allowsHitTesting(false)
                    Circle().fill(sampled)
                        .frame(width: DSTheme.NovelBackground.loupeSide, height: DSTheme.NovelBackground.loupeSide)
                        .overlay(Circle().strokeBorder(DSTheme.Colors.primaryText, lineWidth: DSTheme.NovelBackground.samplerBorder))
                        .position(x: min(max(location.x, DSTheme.NovelBackground.loupeSide), proxy.size.width - DSTheme.NovelBackground.loupeSide),
                                  y: max(location.y - DSTheme.NovelBackground.loupeOffset, DSTheme.NovelBackground.loupeSide))
                        .allowsHitTesting(false)
                }
                VStack {
                    HStack {
                        Button("取消") { dismiss() }
                        Spacer()
                        Text("拖动吸取颜色").font(.subheadline)
                        Spacer()
                        Button("完成") { onSelect(sampled); dismiss() }.disabled(location == nil)
                    }
                    .padding(DSTheme.Spacing.md)
                    .background(.regularMaterial)
                    Spacer()
                }
                .padding(.top, proxy.safeAreaInsets.top)
            }
        }
        .ignoresSafeArea()
        .statusBarHidden()
    }

    private func sample(at point: CGPoint, size: CGSize) -> Color {
        guard let cgImage = image.cgImage, size.width > 0, size.height > 0 else { return sampled }
        let x = min(max(Int(point.x / size.width * CGFloat(cgImage.width)), 0), cgImage.width - 1)
        let y = min(max(Int(point.y / size.height * CGFloat(cgImage.height)), 0), cgImage.height - 1)
        guard let pixel = cgImage.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return sampled }
        var bytes = [UInt8](repeating: 0, count: 4)
        return bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return sampled }
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let rgb = buffer.bindMemory(to: UInt8.self)
            return Color(red: Double(rgb[0]) / 255, green: Double(rgb[1]) / 255, blue: Double(rgb[2]) / 255)
        }
    }
}
#endif
