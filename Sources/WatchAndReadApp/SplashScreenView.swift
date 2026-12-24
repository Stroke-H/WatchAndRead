import SwiftUI
import CoreDesignSystem

// MARK: - 书纸 Shape
private struct SplashBookPageShape: Shape {
    var foldSize: CGFloat = 16
    var cornerRadius: CGFloat = 12
    
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = cornerRadius
        let f = foldSize
        
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - f, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + f))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

// MARK: - 饱满圆角播放三角 Shape
private struct SplashPlayPrismShape: Shape {
    var corner: CGFloat = 8
    
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let p1 = CGPoint(x: rect.minX + rect.width * 0.16, y: rect.minY + rect.height * 0.10)
        let p2 = CGPoint(x: rect.maxX - rect.width * 0.08, y: rect.midY)
        let p3 = CGPoint(x: rect.minX + rect.width * 0.16, y: rect.maxY - rect.height * 0.10)
        
        path.move(to: CGPoint(x: p1.x, y: p1.y + corner))
        path.addQuadCurve(to: CGPoint(x: p1.x + corner, y: p1.y), control: p1)
        path.addLine(to: CGPoint(x: p2.x - corner, y: p2.y - corner * 0.6))
        path.addQuadCurve(to: CGPoint(x: p2.x - corner, y: p2.y + corner * 0.6), control: p2)
        path.addLine(to: CGPoint(x: p3.x + corner, y: p3.y))
        path.addQuadCurve(to: CGPoint(x: p3.x, y: p3.y - corner), control: p3)
        path.closeSubpath()
        return path
    }
}

// MARK: - 白瓷风格徽标视图 (书页 + 液态玻璃播放键)
public struct WhiteCeramicEmblemView: View {
    public let size: CGFloat
    
    public init(size: CGFloat) {
        self.size = size
    }
    
    public var body: some View {
        let w = size
        let tint = Color(red: 0.05, green: 0.72, blue: 0.98)
        
        ZStack {
            // 1. 底层：书本一页纸 (向左微倾 -8°)
            let pw = w * 0.48
            let ph = w * 0.62
            let f = pw * 0.15
            
            ZStack {
                // 纸张主体
                SplashBookPageShape(foldSize: f, cornerRadius: pw * 0.08)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 1.00, green: 0.99, blue: 0.97),
                                Color(red: 0.98, green: 0.95, blue: 0.89)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: pw, height: ph)
                    .shadow(color: Color.black.opacity(0.12), radius: pw * 0.06, x: -pw * 0.02, y: pw * 0.04)
                
                // 右上折角反光背页
                Path { p in
                    let x0 = pw / 2
                    let y0 = -ph / 2
                    p.move(to: CGPoint(x: x0 - f, y: y0))
                    p.addLine(to: CGPoint(x: x0 - f, y: y0 + f))
                    p.addLine(to: CGPoint(x: x0, y: y0 + f))
                    p.closeSubpath()
                }
                .fill(Color(red: 0.90, green: 0.86, blue: 0.80))
                
                // 纸张上的排版横线
                VStack(alignment: .leading, spacing: pw * 0.08) {
                    Capsule().fill(Color.black.opacity(0.20)).frame(width: pw * 0.60, height: pw * 0.05)
                    Capsule().fill(Color.black.opacity(0.16)).frame(width: pw * 0.52, height: pw * 0.05)
                    Capsule().fill(Color.black.opacity(0.16)).frame(width: pw * 0.56, height: pw * 0.05)
                    Capsule().fill(Color.black.opacity(0.12)).frame(width: pw * 0.38, height: pw * 0.05)
                }
                .offset(x: -pw * 0.10, y: pw * 0.06)
            }
            .rotationEffect(.degrees(-8))
            .offset(x: -w * 0.08, y: -w * 0.01)
            
            // 2. 顶层：晶莹剔透液态玻璃播放键 (向右微倾 +5°)
            let gw = w * 0.50
            ZStack {
                // 折射焦散光斑
                SplashPlayPrismShape(corner: gw * 0.08)
                    .fill(
                        RadialGradient(
                            colors: [
                                tint.opacity(0.20),
                                Color.white.opacity(0.25),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: gw * 0.45
                        )
                    )
                    .blur(radius: gw * 0.06)
                    .offset(x: gw * 0.02, y: gw * 0.03)
                
                // 投影
                SplashPlayPrismShape(corner: gw * 0.08)
                    .fill(Color.black.opacity(0.14))
                    .blur(radius: gw * 0.04)
                    .offset(x: gw * 0.015, y: gw * 0.035)
                
                // 玻璃基底
                SplashPlayPrismShape(corner: gw * 0.08)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.65),
                                Color.white.opacity(0.20),
                                tint.opacity(0.15),
                                Color.white.opacity(0.35)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                
                // 内部色散
                SplashPlayPrismShape(corner: gw * 0.08)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.40),
                                tint.opacity(0.30),
                                Color.clear,
                                Color(red: 0.98, green: 0.40, blue: 0.60).opacity(0.18)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .blendMode(.overlay)
                
                // 顶部水滴高光
                Path { p in
                    let pw = gw * 0.70
                    let ph = gw * 0.42
                    p.addEllipse(in: CGRect(x: gw * 0.18, y: gw * 0.14, width: pw, height: ph))
                }
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.85),
                            Color.white.opacity(0.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .blur(radius: gw * 0.02)
                .mask(SplashPlayPrismShape(corner: gw * 0.08))
                
                // 3D 倒角高光边框
                SplashPlayPrismShape(corner: gw * 0.08)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.95),
                                Color.white.opacity(0.50),
                                Color.white.opacity(0.15),
                                tint.opacity(0.70),
                                Color.white.opacity(0.40)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: max(1.5, gw * 0.024)
                    )
                
                // 内沿微晶倒角光线
                SplashPlayPrismShape(corner: gw * 0.07)
                    .stroke(Color.white.opacity(0.5), lineWidth: max(1.0, gw * 0.008))
                    .padding(gw * 0.015)
            }
            .frame(width: gw, height: gw)
            .rotationEffect(.degrees(5))
            .offset(x: w * 0.11, y: w * 0.06)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - 极简白瓷 Splash 开屏页 (展示 1.0s 后淡出)
public struct SplashScreenView: View {
    public var onFinished: () -> Void
    
    @State private var contentOpacity: Double = 0.0
    @State private var emblemScale: CGFloat = 0.94
    
    public init(onFinished: @escaping () -> Void) {
        self.onFinished = onFinished
    }
    
    public var body: some View {
        ZStack {
            // 背景底色：纯净陶瓷白
            Color(red: 0.985, green: 0.985, blue: 0.992)
                .ignoresSafeArea()
            
            // 极柔环境漫射光晕
            RadialGradient(
                colors: [
                    Color(red: 0.05, green: 0.72, blue: 0.98).opacity(0.08),
                    Color(red: 0.98, green: 0.72, blue: 0.28).opacity(0.05),
                    Color.clear
                ],
                center: .center,
                startRadius: 20,
                endRadius: 280
            )
            .blur(radius: 40)
            .ignoresSafeArea()
            
            // 内容区域
            VStack(spacing: 0) {
                Spacer()
                
                // 1. 核心白瓷徽标 (书页 + 液态玻璃播放键)
                WhiteCeramicEmblemView(size: 110)
                    .shadow(color: Color.black.opacity(0.12), radius: 20, x: 0, y: 10)
                    .scaleEffect(emblemScale)
                
                // 2. 应用品牌字标 (Apple SF Pro 字体排版)
                Text("Watch & Read")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(red: 0.12, green: 0.13, blue: 0.16))
                    .padding(.top, 24)
                
                // 3. 极简 Slogan
                Text("随心看 · 肆意读")
                    .font(.system(size: 13, weight: .medium, design: .default))
                    .foregroundStyle(Color(red: 0.50, green: 0.54, blue: 0.60))
                    .tracking(2.5)
                    .padding(.top, 8)
                
                Spacer()
                
                // 4. 底部极简版式
                Text("WATCH & READ")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(red: 0.72, green: 0.75, blue: 0.80))
                    .tracking(3.0)
                    .padding(.bottom, 48)
            }
            .opacity(contentOpacity)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            // 点击可即时跳过
            finishSplash()
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.35)) {
                contentOpacity = 1.0
                emblemScale = 1.0
            }
            
            // 默认展示 1.0 秒后自然结束进入应用主界面
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                finishSplash()
            }
        }
    }
    
    private func finishSplash() {
        guard contentOpacity > 0 else { return }
        onFinished()
    }
}
